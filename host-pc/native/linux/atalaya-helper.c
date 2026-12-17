// atalaya-helper: the native half of the Linux host.
//
//   atalaya-helper outputs
//       Prints the compositor's outputs, one per line: "name WIDTHxHEIGHT".
//
//   atalaya-helper capture --output NAME --width W --height H --fps F --bitrate BPS [--no-cursor]
//       wlr-screencopy (double-buffered shm, damage driven) -> swscale (scale + BT.709 NV12) -> h264_nvenc.
//       stdout: one record per encoded frame: u32 BE length | u8 flags (bit0 key) | u64 BE pts (µs) | Annex B.
//       stdin:  'k' = next frame is an IDR (re-encodes the last frame if the screen is still), 'q' = quit.
//
//   atalaya-helper pointer --output NAME
//       A wlr virtual pointer (buttons and scrolling act at the current cursor position). stdin lines:
//         m X Y        absolute move, normalized 0..1 on the focused monitor (unused by the host)
//         b CODE 0|1   button (evdev code: 272 left, 273 right, 274 middle)
//         s DX DY      smooth scroll in logical pixels (positive DY reveals content further down)
//         q            quit
//
// Everything else (protocol, crypto, keyboard via uinput) lives in the Python host.

#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#include <wayland-client.h>
#include "wlr-screencopy-unstable-v1-client-protocol.h"
#include "wlr-virtual-pointer-unstable-v1-client-protocol.h"

#include <libavcodec/avcodec.h>
#include <libavutil/imgutils.h>
#include <libavutil/opt.h>
#include <libswscale/swscale.h>

#define LOG(...) do { fprintf(stderr, "[helper] " __VA_ARGS__); fputc('\n', stderr); } while (0)

static uint64_t now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000ull + (uint64_t)ts.tv_nsec / 1000ull;
}

// ---------------------------------------------------------------------------------------------
// Wayland globals

struct output {
    struct wl_output *wl;
    uint32_t global_name;
    char name[64];
    int width, height;
    struct output *next;
};

static struct wl_display *display;
static struct wl_shm *shm;
static struct wl_seat *seat;
static struct zwlr_screencopy_manager_v1 *screencopy;
static struct zwlr_virtual_pointer_manager_v1 *vpointer_mgr;
static uint32_t vpointer_version;
static struct output *outputs;

static void out_geometry(void *d, struct wl_output *o, int32_t x, int32_t y, int32_t pw, int32_t ph,
                         int32_t sub, const char *make, const char *model, int32_t transform) {}
static void out_mode(void *d, struct wl_output *o, uint32_t flags, int32_t w, int32_t h, int32_t r) {
    struct output *out = d;
    if (flags & WL_OUTPUT_MODE_CURRENT) { out->width = w; out->height = h; }
}
static void out_done(void *d, struct wl_output *o) {}
static void out_scale(void *d, struct wl_output *o, int32_t s) {}
static void out_name(void *d, struct wl_output *o, const char *name) {
    struct output *out = d;
    snprintf(out->name, sizeof out->name, "%s", name);
}
static void out_description(void *d, struct wl_output *o, const char *desc) {}
static const struct wl_output_listener output_listener = {
    out_geometry, out_mode, out_done, out_scale, out_name, out_description,
};

static void reg_global(void *data, struct wl_registry *reg, uint32_t name, const char *iface, uint32_t version) {
    if (!strcmp(iface, wl_shm_interface.name)) {
        shm = wl_registry_bind(reg, name, &wl_shm_interface, 1);
    } else if (!strcmp(iface, wl_seat_interface.name) && !seat) {
        seat = wl_registry_bind(reg, name, &wl_seat_interface, 1);
    } else if (!strcmp(iface, zwlr_screencopy_manager_v1_interface.name)) {
        screencopy = wl_registry_bind(reg, name, &zwlr_screencopy_manager_v1_interface, version < 3 ? version : 3);
    } else if (!strcmp(iface, zwlr_virtual_pointer_manager_v1_interface.name)) {
        vpointer_version = version < 2 ? version : 2;
        vpointer_mgr = wl_registry_bind(reg, name, &zwlr_virtual_pointer_manager_v1_interface, vpointer_version);
    } else if (!strcmp(iface, wl_output_interface.name) && version >= 4) {
        struct output *o = calloc(1, sizeof *o);
        o->global_name = name;
        o->wl = wl_registry_bind(reg, name, &wl_output_interface, 4);
        wl_output_add_listener(o->wl, &output_listener, o);
        o->next = outputs;
        outputs = o;
    }
}
static void reg_remove(void *data, struct wl_registry *reg, uint32_t name) {
    for (struct output *o = outputs; o; o = o->next) {
        if (o->global_name == name) {
            LOG("output %s went away", o->name);
            o->name[0] = 0;
        }
    }
}
static const struct wl_registry_listener registry_listener = { reg_global, reg_remove };

static void connect_wayland(void) {
    display = wl_display_connect(NULL);
    if (!display) { LOG("cannot connect to the Wayland display (WAYLAND_DISPLAY unset?)"); exit(3); }
    struct wl_registry *reg = wl_display_get_registry(display);
    wl_registry_add_listener(reg, &registry_listener, NULL);
    wl_display_roundtrip(display);
    wl_display_roundtrip(display);   // output names and modes
}

static struct output *find_output(const char *name) {
    for (struct output *o = outputs; o; o = o->next)
        if (o->name[0] && !strcmp(o->name, name)) return o;
    return NULL;
}

// ---------------------------------------------------------------------------------------------
// stdout records

static int write_all(int fd, const void *buf, size_t len) {
    const uint8_t *p = buf;
    while (len) {
        ssize_t n = write(fd, p, len);
        if (n < 0) { if (errno == EINTR) continue; return -1; }
        p += n; len -= (size_t)n;
    }
    return 0;
}

static void put_be32(uint8_t *p, uint32_t v) { p[0] = v >> 24; p[1] = v >> 16; p[2] = v >> 8; p[3] = v; }
static void put_be64(uint8_t *p, uint64_t v) { for (int i = 7; i >= 0; i--) { p[i] = v & 0xff; v >>= 8; } }

// ---------------------------------------------------------------------------------------------
// capture

struct shm_slot {
    int fd;
    void *data;
    size_t size;
    struct wl_buffer *buffer;
    uint32_t format, w, h, stride;
    int y_invert;
};

struct capture {
    struct output *out;
    int width, height, fps;
    long bitrate;
    int cursor;

    // Double-buffered shm slots: while one slot is converted and encoded, the compositor
    // fills the other one with the next screencopy.
    struct shm_slot slots[2];
    int cap_slot;               // slot owned by the in-flight screencopy (0 or 1)
    uint32_t req_format, req_w, req_h, req_stride;
    int buf_ok;

    struct zwlr_screencopy_frame_v1 *frame;
    int frame_pending, frame_ready, frame_failed;
    uint64_t requested_at;
    int first_copy;

    // conversion and encoding
    struct SwsContext *sws;
    enum AVPixelFormat sws_src_fmt;
    uint32_t sws_src_w, sws_src_h;
    AVCodecContext *enc;
    AVFrame *last;           // last converted frame, kept for keyframe requests
    AVPacket *pkt;
    int force_key;
    uint64_t last_pts;

    // stats
    uint64_t stat_since, stat_frames, stat_bytes, stat_conv_us, stat_enc_us, stat_keys;
};

static enum AVPixelFormat shm_to_av(uint32_t f) {
    switch (f) {
    case WL_SHM_FORMAT_ARGB8888: return AV_PIX_FMT_BGRA;
    case WL_SHM_FORMAT_XRGB8888: return AV_PIX_FMT_BGR0;
    case WL_SHM_FORMAT_ABGR8888: return AV_PIX_FMT_RGBA;
    case WL_SHM_FORMAT_XBGR8888: return AV_PIX_FMT_RGB0;
    case WL_SHM_FORMAT_XRGB2101010:
    case WL_SHM_FORMAT_ARGB2101010: return AV_PIX_FMT_X2RGB10LE;
    case WL_SHM_FORMAT_XBGR2101010:
    case WL_SHM_FORMAT_ABGR2101010: return AV_PIX_FMT_X2BGR10LE;
    default: return AV_PIX_FMT_NONE;
    }
}

static int alloc_shm(struct shm_slot *s, uint32_t format, uint32_t w, uint32_t h, uint32_t stride) {
    size_t size = (size_t)stride * h;
    if (s->buffer && s->size == size && s->format == format && s->w == w && s->h == h && s->stride == stride)
        return 0;
    if (s->buffer) { wl_buffer_destroy(s->buffer); s->buffer = NULL; }
    if (s->data) { munmap(s->data, s->size); s->data = NULL; s->size = 0; }
    if (s->fd >= 0) { close(s->fd); s->fd = -1; }
    s->fd = memfd_create("atalaya-capture", MFD_CLOEXEC);
    if (s->fd < 0 || ftruncate(s->fd, (off_t)size) < 0) { LOG("memfd failed"); return -1; }
    s->data = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, s->fd, 0);
    if (s->data == MAP_FAILED) { s->data = NULL; LOG("mmap failed"); return -1; }
    s->size = size;
    s->format = format; s->w = w; s->h = h; s->stride = stride;
    struct wl_shm_pool *pool = wl_shm_create_pool(shm, s->fd, (int32_t)size);
    s->buffer = wl_shm_pool_create_buffer(pool, 0, (int32_t)w, (int32_t)h, (int32_t)stride, format);
    wl_shm_pool_destroy(pool);
    return 0;
}

static void fr_buffer(void *d, struct zwlr_screencopy_frame_v1 *f, uint32_t format, uint32_t w, uint32_t h,
                      uint32_t stride) {
    struct capture *c = d;
    if (shm_to_av(format) == AV_PIX_FMT_NONE) return;   // keep looking at the other offers
    if (c->buf_ok) return;
    c->req_format = format; c->req_w = w; c->req_h = h; c->req_stride = stride;
    c->buf_ok = 1;
}
static void fr_flags(void *d, struct zwlr_screencopy_frame_v1 *f, uint32_t flags) {
    struct capture *c = d;
    c->slots[c->cap_slot].y_invert = (flags & ZWLR_SCREENCOPY_FRAME_V1_FLAGS_Y_INVERT) != 0;
}
static void fr_ready(void *d, struct zwlr_screencopy_frame_v1 *f, uint32_t hi, uint32_t lo, uint32_t ns) {
    if (getenv("ATALAYA_DEBUG")) LOG("ready");
    struct capture *c = d;
    c->frame_ready = 1;
}
static void fr_failed(void *d, struct zwlr_screencopy_frame_v1 *f) {
    LOG("frame failed");
    struct capture *c = d;
    c->frame_failed = 1;
}
static void fr_damage(void *d, struct zwlr_screencopy_frame_v1 *f, uint32_t x, uint32_t y, uint32_t w, uint32_t h) {}
static void fr_dmabuf(void *d, struct zwlr_screencopy_frame_v1 *f, uint32_t fmt, uint32_t w, uint32_t h) {}
static void fr_buffer_done(void *d, struct zwlr_screencopy_frame_v1 *f) {
    if (getenv("ATALAYA_DEBUG")) LOG("buffer_done");
    struct capture *c = d;
    if (!c->buf_ok) { LOG("compositor offered no usable shm format"); c->frame_failed = 1; return; }
    struct shm_slot *s = &c->slots[c->cap_slot];
    if (alloc_shm(s, c->req_format, c->req_w, c->req_h, c->req_stride) < 0) { c->frame_failed = 1; return; }
    // The first copy must not wait for damage, later ones only fire when something changed.
    if (c->first_copy) { zwlr_screencopy_frame_v1_copy(f, s->buffer); c->first_copy = 0; }
    else zwlr_screencopy_frame_v1_copy_with_damage(f, s->buffer);
}
static const struct zwlr_screencopy_frame_v1_listener frame_listener = {
    fr_buffer, fr_flags, fr_ready, fr_failed, fr_damage, fr_dmabuf, fr_buffer_done,
};

static void request_frame(struct capture *c, uint64_t *next_due, uint64_t interval) {
    uint64_t now = now_us();
    c->buf_ok = 0;
    c->frame_ready = c->frame_failed = 0;
    c->slots[c->cap_slot].y_invert = 0;
    c->frame = zwlr_screencopy_manager_v1_capture_output(screencopy, c->cursor, c->out->wl);
    zwlr_screencopy_frame_v1_add_listener(c->frame, &frame_listener, c);
    c->frame_pending = 1;
    c->requested_at = now;
    // Advance without drift while streaming, re-anchoring after an idle gap (still screen).
    if (*next_due == 0 || now > *next_due + interval) *next_due = now + interval;
    else *next_due += interval;
}

// Arm the next screencopy and send its copy_with_damage before convert+encode begins, so the
// compositor's 4K shm readback overlaps with CPU/NVENC work on the already-captured slot.
static int arm_next_frame(struct capture *c, uint64_t *next_due, uint64_t interval) {
    request_frame(c, next_due, interval);
    if (wl_display_roundtrip(display) < 0) return -1;
    if (wl_display_flush(display) < 0 && errno != EAGAIN) return -1;
    return 0;
}

static int open_software_encoder(struct capture *c);

/* NVENC (NVIDIA) first; without it, software x264 (any GPU, more CPU). ATALAYA_ENCODER=x264 forces software. */
static int open_encoder(struct capture *c) {
    const char *want = getenv("ATALAYA_ENCODER");
    if (want && strcmp(want, "x264") == 0) return open_software_encoder(c);
    const AVCodec *codec = avcodec_find_encoder_by_name("h264_nvenc");
    if (!codec) { LOG("h264_nvenc not available in this libavcodec: using x264"); return open_software_encoder(c); }
    AVCodecContext *e = avcodec_alloc_context3(codec);
    e->width = c->width;
    e->height = c->height;
    e->time_base = (AVRational){1, 1000000};
    e->framerate = (AVRational){c->fps, 1};
    e->pix_fmt = AV_PIX_FMT_NV12;
    e->bit_rate = c->bitrate;
    e->rc_max_rate = c->bitrate * 3 / 2;
    e->rc_buffer_size = (int)(c->bitrate / 4);      // ~250 ms: room for sharp keyframes of a still screen
    e->gop_size = c->fps * 600;                     // keyframes on demand only
    e->max_b_frames = 0;
    e->color_range = AVCOL_RANGE_MPEG;
    e->colorspace = AVCOL_SPC_BT709;
    e->color_primaries = AVCOL_PRI_BT709;
    e->color_trc = AVCOL_TRC_BT709;
    AVDictionary *o = NULL;
    av_dict_set(&o, "preset", "p2", 0);
    av_dict_set(&o, "tune", "ull", 0);
    av_dict_set(&o, "zerolatency", "1", 0);
    av_dict_set(&o, "rc", "vbr", 0);
    av_dict_set(&o, "delay", "0", 0);
    av_dict_set(&o, "forced-idr", "1", 0);
    av_dict_set(&o, "rc-lookahead", "0", 0);
    av_dict_set(&o, "profile", "high", 0);
    av_dict_set(&o, "aud", "0", 0);
    int r = avcodec_open2(e, codec, &o);
    av_dict_free(&o);
    if (r < 0) {
        LOG("could not open h264_nvenc (%s): using x264", av_err2str(r));
        avcodec_free_context(&e);
        return open_software_encoder(c);
    }
    c->enc = e;
    c->pkt = av_packet_alloc();
    return 0;
}

/* Software H.264 (libx264): no GPU needed. Same stream shape as NVENC (no B-frames, IDR on request). */
static int open_software_encoder(struct capture *c) {
    const AVCodec *codec = avcodec_find_encoder_by_name("libx264");
    if (!codec) { LOG("libx264 not available in this libavcodec either"); return -1; }
    AVCodecContext *e = avcodec_alloc_context3(codec);
    e->width = c->width;
    e->height = c->height;
    e->time_base = (AVRational){1, 1000000};
    e->framerate = (AVRational){c->fps, 1};
    e->pix_fmt = AV_PIX_FMT_NV12;
    e->bit_rate = c->bitrate;
    e->rc_max_rate = c->bitrate * 3 / 2;
    e->rc_buffer_size = (int)(c->bitrate / 4);
    e->gop_size = c->fps * 600;
    e->max_b_frames = 0;
    e->thread_count = 0;
    e->color_range = AVCOL_RANGE_MPEG;
    e->colorspace = AVCOL_SPC_BT709;
    e->color_primaries = AVCOL_PRI_BT709;
    e->color_trc = AVCOL_TRC_BT709;
    AVDictionary *o = NULL;
    av_dict_set(&o, "preset", "ultrafast", 0);
    av_dict_set(&o, "tune", "zerolatency", 0);
    av_dict_set(&o, "forced-idr", "1", 0);
    av_dict_set(&o, "profile", "high", 0);
    int r = avcodec_open2(e, codec, &o);
    av_dict_free(&o);
    if (r < 0) { LOG("could not open libx264: %s", av_err2str(r)); avcodec_free_context(&e); return -1; }
    LOG("encoding with libx264 (software)");
    c->enc = e;
    c->pkt = av_packet_alloc();
    return 0;
}

static int ensure_sws(struct capture *c, enum AVPixelFormat src, uint32_t src_w, uint32_t src_h) {
    if (c->sws && c->sws_src_fmt == src && c->sws_src_w == src_w && c->sws_src_h == src_h) return 0;
    if (c->sws) sws_freeContext(c->sws);
    struct SwsContext *s = sws_alloc_context();
    av_opt_set_int(s, "srcw", src_w, 0);
    av_opt_set_int(s, "srch", src_h, 0);
    av_opt_set_int(s, "src_format", src, 0);
    av_opt_set_int(s, "dstw", c->width, 0);
    av_opt_set_int(s, "dsth", c->height, 0);
    av_opt_set_int(s, "dst_format", AV_PIX_FMT_NV12, 0);
    av_opt_set_int(s, "sws_flags", SWS_BILINEAR, 0);
    av_opt_set_int(s, "threads", 4, 0);
    if (sws_init_context(s, NULL, NULL) < 0) { LOG("swscale init failed"); sws_freeContext(s); c->sws = NULL; return -1; }
    // Full-range RGB in, limited-range BT.709 out (what the encoder signals in its VUI).
    int *inv, *tbl, src_range, dst_range, bri, con, sat;
    sws_getColorspaceDetails(s, &inv, &src_range, &tbl, &dst_range, &bri, &con, &sat);
    sws_setColorspaceDetails(s, sws_getCoefficients(SWS_CS_ITU709), 1, sws_getCoefficients(SWS_CS_ITU709), 0,
                             bri, con, sat);
    c->sws = s;
    c->sws_src_fmt = src;
    c->sws_src_w = src_w;
    c->sws_src_h = src_h;
    LOG("converting %ux%u %s -> %dx%d nv12", src_w, src_h, av_get_pix_fmt_name(src), c->width, c->height);
    return 0;
}

static int emit_packets(struct capture *c) {
    for (;;) {
        int r = avcodec_receive_packet(c->enc, c->pkt);
        if (r == AVERROR(EAGAIN) || r == AVERROR_EOF) return 0;
        if (r < 0) { LOG("encode error %s", av_err2str(r)); return -1; }
        uint8_t hdr[13];
        int key = (c->pkt->flags & AV_PKT_FLAG_KEY) != 0;
        put_be32(hdr, (uint32_t)c->pkt->size + 9);
        hdr[4] = key ? 1 : 0;
        put_be64(hdr + 5, (uint64_t)c->pkt->pts);
        if (write_all(1, hdr, sizeof hdr) < 0 || write_all(1, c->pkt->data, (size_t)c->pkt->size) < 0) {
            av_packet_unref(c->pkt);
            return -1;   // the host went away
        }
        c->stat_frames++;
        c->stat_bytes += (uint64_t)c->pkt->size;
        if (key) c->stat_keys++;
        av_packet_unref(c->pkt);
    }
}

static int encode(struct capture *c, AVFrame *f) {
    uint64_t t0 = now_us();
    uint64_t pts = now_us();
    if (pts <= c->last_pts) pts = c->last_pts + 1000;
    c->last_pts = pts;
    f->pts = (int64_t)pts;
    if (c->force_key) {
        f->pict_type = AV_PICTURE_TYPE_I;
        f->flags |= AV_FRAME_FLAG_KEY;
        c->force_key = 0;
    } else {
        f->pict_type = AV_PICTURE_TYPE_NONE;
        f->flags &= ~AV_FRAME_FLAG_KEY;
    }
    int r = avcodec_send_frame(c->enc, f);
    if (r < 0) { LOG("send_frame: %s", av_err2str(r)); return -1; }
    r = emit_packets(c);
    c->stat_enc_us += now_us() - t0;
    return r;
}

static int convert_and_encode(struct capture *c, const struct shm_slot *s) {
    enum AVPixelFormat src = shm_to_av(s->format);
    uint64_t t0 = now_us();
    if (ensure_sws(c, src, s->w, s->h) < 0) return -1;
    AVFrame *dst = av_frame_alloc();
    dst->width = c->width; dst->height = c->height; dst->format = AV_PIX_FMT_NV12;
    if (av_frame_get_buffer(dst, 0) < 0) { av_frame_free(&dst); return -1; }
    const uint8_t *src_data[4] = {0};
    int src_stride[4] = {0};
    if (s->y_invert) {
        src_data[0] = (uint8_t *)s->data + (size_t)s->stride * (s->h - 1);
        src_stride[0] = -(int)s->stride;
    } else {
        src_data[0] = s->data;
        src_stride[0] = (int)s->stride;
    }
    sws_scale(c->sws, src_data, src_stride, 0, (int)s->h, dst->data, dst->linesize);
    c->stat_conv_us += now_us() - t0;
    av_frame_free(&c->last);
    c->last = dst;
    AVFrame *f = av_frame_clone(dst);
    int r = encode(c, f);
    av_frame_free(&f);
    return r;
}

static void log_stats(struct capture *c) {
    uint64_t now = now_us();
    if (!c->stat_since) { c->stat_since = now; return; }
    uint64_t dt = now - c->stat_since;
    if (dt < 10000000) return;
    double secs = dt / 1e6;
    if (c->stat_frames)
        LOG("stats: %.1f fps, %.1f Mbps, convert %.1f ms, encode %.1f ms, %llu keyframes",
            c->stat_frames / secs, c->stat_bytes * 8 / secs / 1e6,
            c->stat_conv_us / 1000.0 / c->stat_frames, c->stat_enc_us / 1000.0 / c->stat_frames,
            (unsigned long long)c->stat_keys);
    c->stat_since = now;
    c->stat_frames = c->stat_bytes = c->stat_conv_us = c->stat_enc_us = c->stat_keys = 0;
}

static int run_capture(const char *name, int width, int height, int fps, long bitrate, int cursor) {
    connect_wayland();
    if (!screencopy || !shm) { LOG("compositor lacks wlr-screencopy or wl_shm"); return 3; }
    struct output *out = find_output(name);
    if (!out) { LOG("no output named %s", name); return 4; }
    struct capture c = {0};
    c.out = out; c.width = width & ~1; c.height = height & ~1; c.fps = fps > 0 ? fps : 60;
    c.bitrate = bitrate; c.cursor = cursor;
    c.slots[0].fd = -1; c.slots[1].fd = -1;
    c.first_copy = 1; c.force_key = 1;
    if (open_encoder(&c) < 0) return 5;
    LOG("capturing %s (%dx%d) -> %dx%d @ %d fps, %.1f Mbps", name, out->width, out->height,
        c.width, c.height, c.fps, bitrate / 1e6);

    const uint64_t interval = 1000000ull / (uint64_t)c.fps;
    const uint64_t slack = interval / 4;
    uint64_t next_due = 0;
    int failures = 0;
    signal(SIGPIPE, SIG_IGN);

    for (;;) {
        uint64_t now = now_us();
        if (!c.frame_pending && now >= next_due) request_frame(&c, &next_due, interval);

        while (wl_display_prepare_read(display) != 0) wl_display_dispatch_pending(display);
        wl_display_flush(display);
        int timeout = 500;
        if (c.frame_pending && (c.frame_ready || c.frame_failed)) {
            timeout = 0;
        } else if (!c.frame_pending) {
            uint64_t wait = next_due > now ? next_due - now : 0;
            timeout = (int)(wait / 1000) + 1;
        }
        struct pollfd fds[2] = {
            { .fd = wl_display_get_fd(display), .events = POLLIN },
            { .fd = 0, .events = POLLIN },
        };
        int pr = poll(fds, 2, timeout);
        if (pr > 0 && (fds[0].revents & POLLIN)) wl_display_read_events(display);
        else wl_display_cancel_read(display);
        if (wl_display_dispatch_pending(display) < 0) { LOG("Wayland connection lost"); return 6; }
        if (pr > 0 && (fds[0].revents & (POLLERR | POLLHUP))) { LOG("Wayland connection closed"); return 6; }

        if (pr > 0 && (fds[1].revents & (POLLIN | POLLHUP))) {
            char cmd[64];
            ssize_t n = read(0, cmd, sizeof cmd);
            if (n <= 0) { LOG("stdin closed, exiting"); return 0; }
            for (ssize_t i = 0; i < n; i++) {
                if (cmd[i] == 'q') return 0;
                if (cmd[i] == 'k') {
                    c.force_key = 1;
                    // A still screen produces no new frames: re-encode the last one as a keyframe.
                    if (c.last) {
                        AVFrame *f = av_frame_clone(c.last);
                        int r = encode(&c, f);
                        av_frame_free(&f);
                        if (r < 0) return 7;
                    }
                }
            }
        }

        // A freshly created output may not render for a while: until the first frame arrives, retry the
        // capture request every 1.5 s instead of waiting on it forever.
        if (c.frame_pending && !c.last && !c.frame_ready && !c.frame_failed && now_us() - c.requested_at > 1500000) {
            LOG("no first frame yet, asking again");
            zwlr_screencopy_frame_v1_destroy(c.frame);
            c.frame = NULL;
            c.frame_pending = 0;
            c.first_copy = 1;
            next_due = 0;
            continue;
        }
        if (c.frame_pending && (c.frame_ready || c.frame_failed)) {
            int ok = c.frame_ready;
            int ready_slot = c.cap_slot;
            zwlr_screencopy_frame_v1_destroy(c.frame);
            c.frame = NULL;
            c.frame_pending = 0;
            if (!out->name[0]) { LOG("output removed"); return 8; }
            if (ok) {
                failures = 0;
                c.cap_slot = 1 - ready_slot;
                // Pace by --fps (with jitter slack): a still screen waits for damage, a busy one overlaps
                // the next compositor readback with convert+encode on ready_slot.
                if (now_us() + slack >= next_due) {
                    if (arm_next_frame(&c, &next_due, interval) < 0) { LOG("Wayland connection lost"); return 6; }
                    if (!out->name[0]) { LOG("output removed"); return 8; }
                }
                if (convert_and_encode(&c, &c.slots[ready_slot]) < 0) return 7;
            } else {
                if (++failures > 50) { LOG("screencopy keeps failing"); return 9; }
                c.first_copy = 1;
                next_due = now_us() + 100000;
            }
        }
        log_stats(&c);
    }
}

// ---------------------------------------------------------------------------------------------
// pointer

static uint32_t ms_now(void) { return (uint32_t)(now_us() / 1000); }

static int run_pointer(const char *name) {
    connect_wayland();
    if (!vpointer_mgr) { LOG("compositor lacks wlr-virtual-pointer"); return 3; }
    struct output *out = find_output(name);
    if (!out) { LOG("no output named %s", name); return 4; }
    // Not bound to the output: Hyprland 0.56 ignores the binding for absolute motion (it maps to the focused
    // monitor) and a pointer bound to a headless output stalled its IPC in tests. The Python host positions the
    // cursor with Hyprland's cursor.move dispatcher instead; this device only clicks and scrolls.
    struct zwlr_virtual_pointer_v1 *p = zwlr_virtual_pointer_manager_v1_create_virtual_pointer(vpointer_mgr, seat);
    wl_display_roundtrip(display);
    printf("ready\n");
    fflush(stdout);
    const uint32_t extent = 65536;

    char line[256];
    FILE *in = stdin;
    struct pollfd fds[2] = {
        { .fd = wl_display_get_fd(display), .events = POLLIN },
        { .fd = 0, .events = POLLIN },
    };
    setvbuf(in, NULL, _IOLBF, 0);
    for (;;) {
        wl_display_flush(display);
        if (poll(fds, 2, 1000) < 0 && errno != EINTR) return 1;
        if (fds[0].revents & POLLIN) { if (wl_display_dispatch(display) < 0) return 6; }
        if (fds[0].revents & (POLLERR | POLLHUP)) return 6;
        if (!(fds[1].revents & (POLLIN | POLLHUP))) continue;
        if (!fgets(line, sizeof line, in)) return 0;
        // stdio may hold more complete lines; drain them before polling again.
        do {
            double a = 0, b = 0;
            unsigned code = 0, state = 0;
            switch (line[0]) {
            case 'm':
                if (sscanf(line + 1, "%lf %lf", &a, &b) == 2) {
                    a = a < 0 ? 0 : a > 1 ? 1 : a;
                    b = b < 0 ? 0 : b > 1 ? 1 : b;
                    zwlr_virtual_pointer_v1_motion_absolute(p, ms_now(), (uint32_t)(a * (extent - 1)),
                                                            (uint32_t)(b * (extent - 1)), extent, extent);
                    zwlr_virtual_pointer_v1_frame(p);
                }
                break;
            case 'b':
                if (sscanf(line + 1, "%u %u", &code, &state) == 2) {
                    zwlr_virtual_pointer_v1_button(p, ms_now(), code, state ? 1 : 0);
                    zwlr_virtual_pointer_v1_frame(p);
                }
                break;
            case 's':
                if (sscanf(line + 1, "%lf %lf", &a, &b) == 2) {
                    uint32_t t = ms_now();
                    zwlr_virtual_pointer_v1_axis_source(p, WL_POINTER_AXIS_SOURCE_FINGER);
                    if (b != 0) zwlr_virtual_pointer_v1_axis(p, t, WL_POINTER_AXIS_VERTICAL_SCROLL, wl_fixed_from_double(b));
                    if (a != 0) zwlr_virtual_pointer_v1_axis(p, t, WL_POINTER_AXIS_HORIZONTAL_SCROLL, wl_fixed_from_double(a));
                    zwlr_virtual_pointer_v1_frame(p);
                }
                break;
            case 'q':
                zwlr_virtual_pointer_v1_destroy(p);
                wl_display_flush(display);
                return 0;
            }
        } while (in->_IO_read_ptr < in->_IO_read_end && fgets(line, sizeof line, in));
    }
}

// ---------------------------------------------------------------------------------------------

static const char *arg(int argc, char **argv, const char *name, const char *def) {
    for (int i = 2; i + 1 < argc; i++) if (!strcmp(argv[i], name)) return argv[i + 1];
    return def;
}
static int flag(int argc, char **argv, const char *name) {
    for (int i = 2; i < argc; i++) if (!strcmp(argv[i], name)) return 1;
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: %s outputs | capture --output N --width W --height H --fps F --bitrate B | pointer --output N\n", argv[0]);
        return 2;
    }
    if (!strcmp(argv[1], "outputs")) {
        connect_wayland();
        for (struct output *o = outputs; o; o = o->next) printf("%s %dx%d\n", o->name, o->width, o->height);
        return 0;
    }
    const char *output = arg(argc, argv, "--output", NULL);
    if (!output) { LOG("--output is required"); return 2; }
    if (!strcmp(argv[1], "capture")) {
        int w = atoi(arg(argc, argv, "--width", "1920"));
        int h = atoi(arg(argc, argv, "--height", "1080"));
        int fps = atoi(arg(argc, argv, "--fps", "60"));
        long br = atol(arg(argc, argv, "--bitrate", "12000000"));
        int r = run_capture(output, w, h, fps, br, !flag(argc, argv, "--no-cursor"));
        // Skip atexit teardown: the NVIDIA driver can hang there while an encoder session is open.
        fflush(stdout);
        _exit(r);
    }
    if (!strcmp(argv[1], "pointer")) { int r = run_pointer(output); fflush(stdout); _exit(r); }
    LOG("unknown command %s", argv[1]);
    return 2;
}
