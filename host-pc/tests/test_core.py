"""Platform-independent tests: framing, JSON shapes, crypto, video packets, keymap, pairing, a full session."""
import asyncio
import json
import struct
from pathlib import Path

import pytest
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.ciphers.aead import ChaCha20Poly1305
from cryptography.hazmat.primitives.kdf.hkdf import HKDF

from atalaya_host import crypto, keymap
from atalaya_host import protocol as P
from atalaya_host.audio import (AUDIO_CHANNELS, AUDIO_FRAME_SAMPLES, AUDIO_PCM_FRAME_BYTES, AUDIO_SAMPLE_RATE,
                                AudioPacket, OpusDecoder, OpusEncoder, opus_available)
from atalaya_host.backends.base import Backend, StreamPlan, fit_size
from atalaya_host.pairing import PairingStore
from atalaya_host.protocol import MessageType as T
from atalaya_host.video import (FlvH264Demuxer, H264Packetizer, VideoPacket, avcc_to_nals, parse_avcc_config,
                                split_annexb)

ROOT = Path(__file__).resolve().parents[1]


# -- framing / JSON ----------------------------------------------------------------------------

def test_frame_roundtrip_incremental():
    data = P.encode_frame(T.HELLO, b"abc") + P.encode_frame(T.PING, b"") + P.encode_frame(99, b"x" * 1000)
    parser = P.FrameParser()
    got = []
    for i in range(0, len(data), 7):
        got += list(parser.feed(data[i:i + 7]))
    assert got == [(1, b"abc"), (50, b""), (99, b"x" * 1000)]
    assert P.encode_frame(T.HELLO, b"abc")[:5] == b"\x00\x00\x00\x03\x01"


def test_frame_limit():
    with pytest.raises(P.ProtocolError):
        list(P.FrameParser().feed(struct.pack(">IB", P.MAX_PAYLOAD + 1, 10)))


def test_swift_input_shapes():
    """The exact JSON Swift's synthesized Codable produces for InputEvent."""
    lines = [line for line in (ROOT / "tools/swift-interop/inputs.jsonl").read_text().splitlines()
             if line and not line.startswith("#")]
    events = [P.decode_input(line.encode()) for line in lines]
    assert [e.kind for e in events] == ["pointerMove", "pointerButton", "pointerButton", "scroll", "key", "key",
                                        "text", "tap"]
    assert events[4].code == 8 and events[4].modifiers == P.MOD_SHIFT | P.MOD_COMMAND and events[4].down
    assert events[6].text == "hola ñandú 👍"
    assert events[7].button == "right" and events[7].click_count == 2
    for line, e in zip(lines, events):
        assert json.loads(P.encode_input(e)) == json.loads(line)


def test_hello_and_config_json():
    h = P.Hello(1, "iPhone", b"\x01" * 32, b"\x02" * 32, 1179, 2556, 120, ["h264", "hevc"], 2.0)
    d = json.loads(h.encode())
    assert set(d) == {"version", "deviceName", "ephemeralKey", "identityKey", "screenPixelWidth",
                      "screenPixelHeight", "maxFPS", "codecs", "density"}
    assert P.Hello.decode(h.encode()) == h
    # Swift writes "\/" in base64 and may omit density.
    d.pop("density")
    raw = json.dumps(d).replace("/", "\\/").encode()
    assert P.Hello.decode(raw).density is None
    cfg = json.loads(P.SessionConfig(1178, 662, 60).encode())
    assert cfg == {"pixelWidth": 1178, "pixelHeight": 662, "fps": 60, "codec": "h264"}   # nil omitted
    assert json.loads(P.encode_agent_state()) == {"controlling": False, "paused": False}


# -- crypto -------------------------------------------------------------------------------------

def test_primitives_are_standard():
    # RFC 7539 2.8.2 ChaCha20-Poly1305 AEAD vector (what CryptoKit's ChaChaPoly implements).
    key = bytes(range(0x80, 0xA0))
    nonce = bytes.fromhex("070000004041424344454647")
    aad = bytes.fromhex("50515253c0c1c2c3c4c5c6c7")
    pt = (b"Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, "
          b"sunscreen would be it.")
    out = ChaCha20Poly1305(key).encrypt(nonce, pt, aad)
    assert out[-16:].hex() == "1ae10b594f09e26a7e902ecbd0600691"
    # RFC 5869 test case 1 (HKDF-SHA256).
    okm = HKDF(hashes.SHA256(), 42, bytes.fromhex("000102030405060708090a0b0c"),
               bytes.fromhex("f0f1f2f3f4f5f6f7f8f9")).derive(bytes.fromhex("0b" * 22))
    assert okm.hex().startswith("3cb25f25faacd57a90434f64d0362f2a")


def _handshake(code_server, code_client):
    host_id, viewer_id = crypto.Identity.generate(), crypto.Identity.generate()
    he, ve = crypto.Ephemeral(), crypto.Ephemeral()
    t = crypto.transcript(ve.public_key, he.public_key, viewer_id.public_key, host_id.public_key)
    assert t[:20] == b"atalaya-handshake-v1" and len(t) == 20 + 4 * 32
    server = crypto.channel(he, ve.public_key, t, code_server, is_server=True)
    client = crypto.channel(ve, he.public_key, t, code_client, is_server=False)
    return server, client


def test_channel_roundtrip_and_nonces():
    server, client = _handshake("123456", "123456")
    for i in range(3):
        sealed = client.seal(T.AUTH, b"hello %d" % i)
        assert len(sealed) == len(b"hello 0") + 16
        assert server.open(T.AUTH, sealed) == b"hello %d" % i
    assert server.receive_counter == 3
    assert client.open(T.VIDEO, server.seal(T.VIDEO, b"v")) == b"v"
    assert crypto.SecureChannel.nonce(1) == b"\x00" * 4 + b"\x00" * 7 + b"\x01"


def test_wrong_code_and_aad():
    server, client = _handshake("123456", "654321")
    with pytest.raises(crypto.DecryptError):
        server.open(T.AUTH, client.seal(T.AUTH, b"x"))
    server, client = _handshake(None, None)
    with pytest.raises(crypto.DecryptError):
        server.open(T.INPUT, client.seal(T.AUTH, b"x"))      # type byte is authenticated


def test_signature_and_fingerprint(tmp_path):
    ident = crypto.Identity.load_or_create(tmp_path / "id.key")
    again = crypto.Identity.load_or_create(tmp_path / "id.key")
    assert ident.public_key == again.public_key
    sig = ident.sign(b"t")
    assert len(sig) == 64 and crypto.Identity.verify(sig, b"t", ident.public_key)
    assert not crypto.Identity.verify(sig, b"u", ident.public_key)
    fp = crypto.Identity.fingerprint(ident.public_key)
    assert len(fp) == 9 and fp[4] == "-" and fp == fp.upper()
    assert (tmp_path / "id.key").stat().st_mode & 0o777 == 0o600


# -- video --------------------------------------------------------------------------------------

def test_video_packet_layout():
    p = VideoPacket(True, 0x0102030405060708, [b"\x67\xaa", b"\x68\xbb\xcc"], b"\x00\x00\x00\x01\x65")
    raw = p.encode()
    assert raw == (b"\x01" + bytes(range(1, 9)) + b"\x02" + b"\x00\x02\x67\xaa" + b"\x00\x03\x68\xbb\xcc"
                   + b"\x00\x00\x00\x01\x65")
    assert VideoPacket.decode(raw) == p
    assert VideoPacket(False, 5, [], b"x").encode() == b"\x00" + (5).to_bytes(8, "big") + b"\x00x"


def test_annexb_and_packetizer():
    sps, pps, sei, idr, slice_ = b"\x67\x64\x00\x28", b"\x68\xee\x3c\x80", b"\x06\x05\x01", b"\x65\x88\x80", b"\x41\x9a"
    au = b"\x00\x00\x00\x01\x09\xf0" + b"\x00\x00\x00\x01" + sps + b"\x00\x00\x01" + pps + b"\x00\x00\x01" + sei \
        + b"\x00\x00\x01" + idr + b"\x00"
    assert split_annexb(au) == [b"\x09\xf0", sps, pps, sei, idr]
    pk = H264Packetizer()
    key = pk.packetize(au, 10)
    assert key.is_keyframe and key.parameter_sets == [sps, pps]
    assert avcc_to_nals(key.sample_data) == [sei, idr]
    delta = pk.packetize(b"\x00\x00\x00\x01" + slice_, 20)
    assert not delta.is_keyframe and delta.parameter_sets == []
    # A forced keyframe without inline headers reuses the cached ones.
    again = pk.packetize(b"\x00\x00\x01" + idr, 30)
    assert again.is_keyframe and again.parameter_sets == [sps, pps]


def test_flv_demuxer():
    sps, pps, idr, slice_ = b"\x67\x64\x00\x28", b"\x68\xee", b"\x65\x88", b"\x41\x9a"
    avcc = bytes([1, 0x64, 0, 0x28, 0xFF, 0xE1]) + struct.pack(">H", len(sps)) + sps + b"\x01" \
        + struct.pack(">H", len(pps)) + pps
    assert parse_avcc_config(avcc) == ([sps], [pps], 4)

    def tag(body, ts):
        return bytes([9]) + len(body).to_bytes(3, "big") + (ts & 0xFFFFFF).to_bytes(3, "big") + bytes([ts >> 24]) \
            + b"\x00\x00\x00" + body + struct.pack(">I", 11 + len(body))
    stream = b"FLV\x01\x01\x00\x00\x00\x09" + b"\x00\x00\x00\x00" + tag(b"\x17\x00\x00\x00\x00" + avcc, 0) \
        + tag(b"\x17\x01\x00\x00\x00" + struct.pack(">I", 2) + idr, 0) \
        + tag(b"\x27\x01\x00\x00\x00" + struct.pack(">I", 2) + slice_, 17)
    d = FlvH264Demuxer()
    out = []
    for i in range(0, len(stream), 5):
        out += d.feed(stream[i:i + 5])
    assert [p.is_keyframe for p in out] == [True, False]
    assert out[0].parameter_sets == [sps, pps] and out[1].pts_micros == 17000


def test_fit_size():
    assert fit_size(2560, 1440, 2556, 1179) == (2096, 1178)
    assert fit_size(2560, 1440, 1179, 2556) == (1178, 662)
    assert fit_size(1920, 1080, 4000, 4000) == (1920, 1080)     # never upscales


# -- keymap -------------------------------------------------------------------------------------

def test_keymap_tables():
    for name, mac in {"a": 0, "q": 12, "z": 6, "1": 18, "0": 29, "return": 36, "escape": 53, "left": 123}.items():
        assert mac in keymap.MAC_TO_EVDEV and mac in keymap.MAC_TO_VK, name
    assert keymap.MAC_TO_EVDEV[0] == 30 and keymap.MAC_TO_EVDEV[12] == 16 and keymap.MAC_TO_EVDEV[36] == 28
    assert keymap.MAC_TO_VK[0] == ord("A") and keymap.MAC_TO_VK[29] == ord("0")
    assert len(set(keymap.MAC_TO_EVDEV.values())) == len(keymap.MAC_TO_EVDEV)


def test_command_policy():
    t = keymap.translate
    assert t(8, P.MOD_COMMAND, "ctrl") == keymap.Chord(8, frozenset({"ctrl"}))
    assert t(8, P.MOD_COMMAND, "omarchy").mods == {"super"}               # universal copy
    assert t(6, P.MOD_COMMAND, "omarchy").mods == {"ctrl"}                # undo
    assert t(123, P.MOD_COMMAND | P.MOD_SHIFT, "ctrl") == keymap.Chord(115, frozenset({"shift"}))  # select to line start
    assert t(126, P.MOD_COMMAND, "ctrl") == keymap.Chord(115, frozenset({"ctrl"}))
    assert t(123, P.MOD_OPTION, "ctrl").mods == {"ctrl"}                  # word left
    assert t(0, P.MOD_OPTION, "ctrl").mods == {"alt"}
    assert t(12, P.MOD_COMMAND, "windows") == keymap.Chord(118, frozenset({"alt"}))  # Alt+F4
    assert t(8, P.MOD_COMMAND, "super").mods == {"super"}
    assert keymap.char_to_mac_key("A") == (0, True) and keymap.char_to_mac_key("?") == (44, True)
    assert keymap.char_to_mac_key("ñ") is None


# -- pairing ------------------------------------------------------------------------------------

def test_pairing_store(tmp_path):
    s = PairingStore(tmp_path / "p.json")
    key = b"\x05" * 32
    assert not s.is_paired(key)
    s.add(key, "iPhone")
    assert PairingStore(tmp_path / "p.json").is_paired(key)
    for _ in range(3):
        s.record_failure()
    assert "Try again" in s.pairing_blocked_reason()
    for _ in range(7):
        s.record_failure()
    assert "locked" in s.pairing_blocked_reason()
    PairingStore(tmp_path / "p.json").unlock()          # the CLI, from another process
    assert s.pairing_blocked_reason() is None
    fp = crypto.Identity.fingerprint(key)
    assert [d.name for d in s.remove(fp)] == ["iPhone"] and not s.is_paired(key)


# -- a full session over TCP with a fake backend ------------------------------------------------

class FakeBackend(Backend):
    def __init__(self):
        self.inputs, self.clip, self.code, self.keyframes = [], "pc clipboard", None, 0
        self.sink = None

    def host_name(self):
        return "test"

    async def plan_stream(self, w, h, density, fps, workspace):
        return StreamPlan("FAKE", 1920, 1080, *fit_size(1920, 1080, w, h), fps)

    async def start_stream(self, plan, sink):
        self.sink = sink
        sink(VideoPacket(True, 1, [b"\x67\x01", b"\x68\x02"], b"\x00\x00\x00\x02\x65\x00"))
        for i in range(10):       # a burst: deltas beyond the in-flight limit may be dropped, never keyframes
            sink(VideoPacket(False, 2 + i, [], b"\x00\x00\x00\x02\x41\x00"))

    def request_keyframe(self):
        self.keyframes += 1

    async def stop_stream(self):
        pass

    async def handle_input(self, e):
        self.inputs.append(e)

    async def get_clipboard(self):
        return self.clip

    async def set_clipboard(self, text):
        self.clip = text

    def show_pairing_code(self, code, device):
        self.code = code


class Client:
    def __init__(self, ident):
        self.ident, self.eph = ident, crypto.Ephemeral()

    async def connect(self, port, code_for):
        self.r, self.w = await asyncio.open_connection("127.0.0.1", port)
        hello = P.Hello(1, "pytest", self.eph.public_key, self.ident.public_key, 2556, 1179, 60, ["h264"], 2.0)
        self.w.write(P.encode_frame(T.HELLO, hello.encode()))
        t, payload = await self.read(plain=True)
        if t == T.AUTH_FAILED:
            return P.loads(payload)["reason"]
        ack = P.HelloAck.decode(payload)
        tr = crypto.transcript(self.eph.public_key, ack.ephemeral_key, self.ident.public_key, ack.identity_key)
        assert crypto.Identity.verify(ack.signature, tr, ack.identity_key)
        self.ack = ack
        code = code_for() if ack.needs_code else None
        self.ch = crypto.channel(self.eph, ack.ephemeral_key, tr, code, is_server=False)
        self.send(T.AUTH, P.encode_auth(self.ident.sign(tr)))
        return ack

    def send(self, t, payload=b""):
        self.w.write(P.encode_frame(t, self.ch.seal(t, payload)))

    async def read(self, plain=False):
        n, t = P.HEADER.unpack(await asyncio.wait_for(self.r.readexactly(5), 5))
        payload = await self.r.readexactly(n)
        if not P.is_plaintext(t):
            payload = self.ch.open(t, payload)
        return t, payload


def test_full_session(tmp_path, monkeypatch):
    monkeypatch.setenv("XDG_STATE_HOME", str(tmp_path / "state"))
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path / "cfg"))
    from atalaya_host.config import Settings
    from atalaya_host.host import HostController

    async def scenario():
        backend = FakeBackend()
        settings = Settings(bind="127.0.0.1", port=0, workspace_port=0, bonjour=False)
        ctl = HostController(settings, backend, crypto.Identity.generate(), PairingStore(tmp_path / "p.json"), "HID")
        await ctl.start()
        port = ctl._servers[0].sockets[0].getsockname()[1]
        viewer = crypto.Identity.generate()

        # 1. wrong code -> authFailed "Wrong code." and a recorded failure
        c = Client(viewer)
        await c.connect(port, lambda: "000000" if backend.code != "000000" else "111111")
        t, payload = await c.read(plain=True)
        assert t == T.AUTH_FAILED and P.loads(payload)["reason"] == "Wrong code."
        assert ctl.pairing.failures == 1

        # 2. right code -> sessionConfig, agentState, video
        c = Client(viewer)
        ack = await c.connect(port, lambda: backend.code)
        assert ack.needs_code and ack.host_id == "HID"
        t, payload = await c.read()
        assert t == T.SESSION_CONFIG and P.SessionConfig.decode(payload).pixel_width == 1920
        t, _ = await c.read()
        assert t == T.AGENT_STATE
        t, payload = await c.read()
        assert t == T.VIDEO and VideoPacket.decode(payload).is_keyframe
        assert ctl.pairing.is_paired(viewer.public_key)

        c.send(T.INPUT, P.encode_input(P.InputEvent("text", text="hola")))
        c.send(T.CLIPBOARD, P.encode_clipboard("desde el iPhone"))
        c.send(T.PING, b"abc")
        c.send(T.REQUEST_KEYFRAME)
        c.send(99, b"future message type")      # unknown types are decrypted and ignored
        c.send(T.CLIPBOARD_REQUEST)
        seen = {}
        while T.CLIPBOARD not in seen:
            t, payload = await c.read()
            seen[t] = payload
        assert seen[T.PONG] == b"abc"
        assert P.decode_clipboard(seen[T.CLIPBOARD]) == "desde el iPhone"
        assert backend.inputs[0].text == "hola" and backend.keyframes >= 1

        # 3. paired device reconnects without a code and replaces the first session
        c2 = Client(viewer)
        ack = await c2.connect(port, lambda: pytest.fail("no code expected"))
        assert not ack.needs_code
        t, _ = await c2.read()
        assert t == T.SESSION_CONFIG
        await asyncio.sleep(0.1)
        assert ctl.active is not None and ctl.active.device_name == "pytest"
        await ctl.stop()

    asyncio.run(scenario())


# -- Windows backend pieces that run anywhere ---------------------------------------------------

def test_windows_ffmpeg_command_and_log_parsing():
    from atalaya_host.backends import windows as W
    plan = StreamPlan("0", 2560, 1440, 2096, 1178, 60)
    cmd = W.capture_command("ffmpeg.exe", 0, plan, gpu_scale=True)
    src = cmd[cmd.index("-i") + 1]
    assert src.startswith("ddagrab=output_idx=0:framerate=60") and "scale_d3d11=width=2096:height=1178" in src
    assert cmd[cmd.index("-c:v") + 1] == "h264_nvenc" and cmd[-3:] == ["-f", "flv", "-"]
    assert cmd[cmd.index("-bf") + 1] == "0" and cmd[cmd.index("-g") + 1] == "120"
    assert "scale_d3d11" not in " ".join(W.capture_command("f", 0, plan, gpu_scale=False))
    m = W.DDAGRAB_RE.search("[Parsed_ddagrab_0 @ 0x1] Opened dxgi output 1 with dimensions 1920x1080 (1920x1080) "
                            "at offset -1920,0")
    assert m and m.groups() == ("1", "1920", "1080", "-1920", "0")


# -- audio --------------------------------------------------------------------------------------

def test_audio_packet_layout():
    pkt = AudioPacket(flags=1, seq=0x01020304, pts_micros=0x1122334455667788, payload=b"\xaa\xbb\xcc")
    raw = pkt.encode()
    assert raw == b"\x01\x01\x02\x03\x04\x11\x22\x33\x44\x55\x66\x77\x88\xaa\xbb\xcc"
    assert AudioPacket.decode(raw) == pkt
    with pytest.raises(ValueError):
        AudioPacket.decode(b"\x00" * 12)


def test_opus_encode_decode_roundtrip():
    if not opus_available():
        pytest.skip("libopus not installed")
    import math
    enc = OpusEncoder(sample_rate=AUDIO_SAMPLE_RATE, channels=AUDIO_CHANNELS,
                      frame_samples=AUDIO_FRAME_SAMPLES, bitrate=128000, low_delay=True)
    dec = OpusDecoder(sample_rate=AUDIO_SAMPLE_RATE, channels=AUDIO_CHANNELS,
                      frame_samples=AUDIO_FRAME_SAMPLES)
    try:
        assert enc.lookahead() >= 0
        encoded_packets = []
        decoded_rms = []
        sample_idx = 0
        for _ in range(10):
            pcm = bytearray()
            for _ in range(AUDIO_FRAME_SAMPLES):
                v = int(10000 * math.sin(2 * math.pi * 440.0 * sample_idx / AUDIO_SAMPLE_RATE))
                pcm += struct.pack("<hh", v, v)
                sample_idx += 1
            op = enc.encode(bytes(pcm))
            assert 10 < len(op) < 1000
            encoded_packets.append(op)
            out = dec.decode(op)
            assert len(out) == AUDIO_PCM_FRAME_BYTES
            vals = [s for (s,) in struct.iter_unpack("<h", out)]
            decoded_rms.append(math.sqrt(sum(x * x for x in vals) / len(vals)))
        # After initial encoder/decoder warmup, RMS should match ~7071 closely.
        assert max(decoded_rms[2:]) > 4000
        # Packet loss concealment (None) produces a full 20 ms PCM frame.
        plc = dec.decode(None)
        assert len(plc) == AUDIO_PCM_FRAME_BYTES
    finally:
        enc.close()
        dec.close()


def test_hello_and_session_config_audio_compat():
    old_hello = P.Hello(1, "iPhone", b"\x01" * 32, b"\x02" * 32, 1179, 2556, 120, ["h264"], 2.0)
    assert "audioCodecs" not in json.loads(old_hello.encode())
    assert P.Hello.decode(old_hello.encode()).audio_codecs is None

    new_hello = P.Hello(1, "TV", b"\x01" * 32, b"\x02" * 32, 1920, 1080, 60, ["h264"], 1.5, ["opus"])
    d = json.loads(new_hello.encode())
    assert d["audioCodecs"] == ["opus"]
    assert P.Hello.decode(new_hello.encode()) == new_hello

    old_cfg = P.SessionConfig(1920, 1080, 60)
    assert set(json.loads(old_cfg.encode())) == {"pixelWidth", "pixelHeight", "fps", "codec"}
    new_cfg = P.SessionConfig(1920, 1080, 60, "h264", None, "opus", 48000, 2, 20)
    cd = json.loads(new_cfg.encode())
    assert cd["audioCodec"] == "opus" and cd["audioSampleRate"] == 48000
    assert cd["audioChannels"] == 2 and cd["audioFrameMs"] == 20
    assert P.SessionConfig.decode(new_cfg.encode()) == new_cfg

    ctrl = P.encode_audio_control(False)
    assert json.loads(ctrl) == {"enabled": False}
    assert P.decode_audio_control(ctrl) is False
    assert P.decode_audio_control(P.encode_audio_control(True)) is True


class FakeAudioBackend(FakeBackend):
    def __init__(self):
        super().__init__()
        self.audio_sink = None
        self.audio_starts = 0
        self.audio_stops = 0

    def supports_audio(self) -> bool:
        return True

    async def start_audio(self, sink):
        self.audio_starts += 1
        self.audio_sink = sink
        sink(AudioPacket(0, 0, 1000, b"\xf8\xff\xfe"))
        sink(AudioPacket(0, 1, 21000, b"\xf8\xff\xfe"))

    async def stop_audio(self):
        self.audio_stops += 1
        self.audio_sink = None


def test_full_session_audio(tmp_path, monkeypatch):
    monkeypatch.setenv("XDG_STATE_HOME", str(tmp_path / "state"))
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path / "cfg"))
    from atalaya_host.config import Settings
    from atalaya_host.host import HostController

    async def connect_with_audio(port, ident, audio_codecs):
        eph = crypto.Ephemeral()
        r, w = await asyncio.open_connection("127.0.0.1", port)
        hello = P.Hello(1, "viewer", eph.public_key, ident.public_key, 1920, 1080, 60, ["h264"], 1.0, audio_codecs)
        w.write(P.encode_frame(T.HELLO, hello.encode()))
        n, t = P.HEADER.unpack(await asyncio.wait_for(r.readexactly(5), 5))
        ack = P.HelloAck.decode(await r.readexactly(n))
        tr = crypto.transcript(eph.public_key, ack.ephemeral_key, ident.public_key, ack.identity_key)
        ch = crypto.channel(eph, ack.ephemeral_key, tr, None, is_server=False)
        w.write(P.encode_frame(T.AUTH, ch.seal(T.AUTH, P.encode_auth(ident.sign(tr)))))
        return r, w, ch

    async def read_enc(r, ch):
        n, t = P.HEADER.unpack(await asyncio.wait_for(r.readexactly(5), 5))
        return t, ch.open(t, await r.readexactly(n))

    async def scenario():
        backend = FakeAudioBackend()
        pairing = PairingStore(tmp_path / "p.json")
        old_id, new_id = crypto.Identity.generate(), crypto.Identity.generate()
        pairing.add(old_id.public_key, "old")
        pairing.add(new_id.public_key, "tv")
        ctl = HostController(Settings(bind="127.0.0.1", port=0, workspace_port=0, bonjour=False),
                             backend, crypto.Identity.generate(), pairing, "HID")
        await ctl.start()
        port = ctl._servers[0].sockets[0].getsockname()[1]

        # 1. Old viewer (no audioCodecs) gets no audio config and no AUDIO frames.
        r1, w1, ch1 = await connect_with_audio(port, old_id, None)
        t, p = await read_enc(r1, ch1)
        assert t == T.SESSION_CONFIG and P.SessionConfig.decode(p).audio_codec is None
        assert "audioCodec" not in json.loads(p)
        await asyncio.sleep(0.05)
        assert backend.audio_starts == 0
        w1.close()

        # 2. Audio-capable viewer receives SessionConfig with opus + AUDIO frames, and toggles AUDIO_CONTROL.
        r2, w2, ch2 = await connect_with_audio(port, new_id, ["opus"])
        t, p = await read_enc(r2, ch2)
        cfg = P.SessionConfig.decode(p)
        assert cfg.audio_codec == "opus" and cfg.audio_sample_rate == 48000 and cfg.audio_channels == 2
        audio_pkts = []
        for _ in range(20):
            t, p = await read_enc(r2, ch2)
            if t == T.AUDIO:
                audio_pkts.append(AudioPacket.decode(p))
                if len(audio_pkts) == 2:
                    break
        assert [a.seq for a in audio_pkts] == [0, 1]
        assert backend.audio_starts == 1

        w2.write(P.encode_frame(T.AUDIO_CONTROL, ch2.seal(T.AUDIO_CONTROL, P.encode_audio_control(False))))
        await asyncio.sleep(0.05)
        assert backend.audio_sink is None
        w2.write(P.encode_frame(T.AUDIO_CONTROL, ch2.seal(T.AUDIO_CONTROL, P.encode_audio_control(True))))
        await asyncio.sleep(0.05)
        assert backend.audio_starts == 2 and backend.audio_sink is not None
        w2.close()
        await asyncio.sleep(0.05)
        assert backend.audio_sink is None
        await ctl.stop()

    asyncio.run(scenario())


# -- workspace scale, pointer mapping & apps ---------------------------------------------------

def test_display_scale_and_apps_protocol():
    assert T.DISPLAY_SCALE == 24
    assert not P.is_plaintext(T.DISPLAY_SCALE)
    assert json.loads(P.encode_display_scale(1.5)) == {"scale": 1.5}
    assert P.decode_display_scale(P.encode_display_scale(1.75)) == 1.75
    for bad in (0, -1, float("nan"), float("inf")):
        with pytest.raises(P.ProtocolError):
            P.decode_display_scale(json.dumps({"scale": bad}).encode())

    old_cfg = P.SessionConfig(1920, 1080, 60)
    assert set(json.loads(old_cfg.encode())) == {"pixelWidth", "pixelHeight", "fps", "codec"}
    ws_cfg = P.SessionConfig(1920, 1080, 60, "h264", workspace=True, display_scale=1.5)
    wd = json.loads(ws_cfg.encode())
    assert wd["workspace"] is True and wd["displayScale"] == 1.5
    assert P.SessionConfig.decode(ws_cfg.encode()) == ws_cfg

    apps_raw = P.encode_app_list([
        {"id": 100, "name": "Foot", "title": "atalaya-prueba", "address": "0xabc", "icon": None, "onWorkspace": True},
        {"id": 200, "name": "Firefox", "icon": None, "onWorkspace": False},
    ])
    apps = P.loads(apps_raw)["apps"]
    assert apps[0] == {"id": 100, "name": "Foot", "onWorkspace": True, "title": "atalaya-prueba", "address": "0xabc"}
    assert apps[1] == {"id": 200, "name": "Firefox", "onWorkspace": False}

    assert P.decode_focus_app(P.encode_focus_app(42)) == (42, None)
    assert P.decode_focus_app(P.encode_focus_app(42, "0x123")) == (42, "0x123")
    assert P.decode_focus_app(b'{"pid":77}') == (77, None)


def test_clean_scale_and_pointer_mapping():
    from atalaya_host.backends.linux import LinuxBackend, clean_scale, logical_box
    from atalaya_host.config import Settings

    for w, h in ((1920, 1080), (3840, 2160)):
        for want in (1.0, 1.25, 1.5, 1.75, 2.0):
            s = clean_scale(w, h, want)
            assert 1.0 <= s <= 3.0
            assert (w * 120) % round(s * 120) == 0
            assert (h * 120) % round(s * 120) == 0

    backend = LinuxBackend.__new__(LinuxBackend)
    backend.settings = Settings()

    # Verify logical_box & global pointer mapping across scales with non-zero monitor offset
    backend.box = logical_box({"x": 4096, "y": 0, "width": 1920, "height": 1080, "scale": 1.0})
    assert backend.box == (4096, 0, 1920.0, 1080.0)
    assert backend._global(0.5, 0.5) == (4096 + int(0.5 * 1919), int(0.5 * 1079))

    backend.box = logical_box({"x": 4096, "y": 0, "width": 1920, "height": 1080, "scale": 1.5})
    assert backend.box == (4096, 0, 1280.0, 720.0)
    assert backend._global(0.5, 0.5) == (4096 + int(0.5 * 1279), int(0.5 * 719))
    assert backend._global(1.0, 1.0) == (4096 + 1279, 719)

    backend.box = logical_box({"x": 4096, "y": 0, "width": 1920, "height": 1080, "scale": 2.0})
    assert backend.box == (4096, 0, 960.0, 540.0)
    assert backend._global(0.5, 0.5) == (4096 + int(0.5 * 959), int(0.5 * 539))


def test_linux_backend_scale_and_focus_mock_hypr(monkeypatch, tmp_path):
    from atalaya_host.backends.linux import LinuxBackend
    from atalaya_host.config import Settings

    class StubHypr:
        def __init__(self):
            self.evals = []
            self.dispatches = []
            self.requests = []
            self.scale = 1.5
            self.clients = [
                {"address": "0xabc", "pid": 1234, "mapped": True, "class": "foot",
                 "title": "atalaya-prueba", "initialTitle": "atalaya-prueba",
                 "monitor": 1, "workspace": {"id": 2, "name": "2"}},
            ]

        async def request(self, cmd):
            self.requests.append(cmd)
            return "ok"

        async def eval(self, lua):
            self.evals.append(lua)
            if "scale =" in lua:
                self.scale = float(lua.split("scale = ")[1].split("}")[0].strip())
            return "ok"

        async def dispatch(self, lua):
            self.dispatches.append(lua)
            if "hl.dsp.window.move" in lua and 'monitor = "ATALAYA-PRUEBA"' in lua:
                self.clients[0]["monitor"] = 9
                self.clients[0]["workspace"] = {"id": 42, "name": "42"}
            return "ok"

        async def monitors(self, all_=False):
            return [
                {"id": 1, "name": "DP-3", "x": 0, "y": 0, "width": 2560, "height": 1440, "scale": 1.0,
                 "refreshRate": 120.0, "activeWorkspace": {"id": 2, "name": "2"}, "dpmsStatus": True},
                {"id": 9, "name": "ATALAYA-PRUEBA", "x": 2560, "y": 0, "width": 1920, "height": 1080,
                 "scale": self.scale, "refreshRate": 60.0, "activeWorkspace": {"id": 42, "name": "42"},
                 "dpmsStatus": True},
            ]

        async def json(self, what):
            if what == "clients":
                return self.clients
            if what == "monitors":
                return await self.monitors()
            return {}

    monkeypatch.setattr("atalaya_host.backends.linux.backend.Hypr", StubHypr)
    settings = Settings(workspace_output="ATALAYA-PRUEBA", workspace_scale=1.5, borrow_workspace=False)
    backend = LinuxBackend(settings)
    hypr = backend.hypr

    async def scenario():
        plan = await backend.plan_stream(1920, 1080, 2.0, 60, workspace=True)
        backend.plan = plan
        assert plan.target == "ATALAYA-PRUEBA" and plan.scale == 1.5
        assert backend.box == (2560, 0, 1280.0, 720.0)
        assert not any("workspace.move" in d for d in hypr.dispatches)

        # Live scale change updates monitor, self.box, and plan.scale
        applied = await backend.set_workspace_scale(1.0)
        assert applied == 1.0 and plan.scale == 1.0
        assert backend.box == (2560, 0, 1920.0, 1080.0)
        assert any('output = "ATALAYA-PRUEBA"' in e and "scale = 1" in e for e in hypr.evals)

        # app_list returns title & address, and focus_app moves window to ATALAYA-PRUEBA and focuses it
        apps = await backend.app_list()
        assert apps[0]["address"] == "0xabc" and apps[0]["title"] == "atalaya-prueba" and not apps[0]["onWorkspace"]
        await backend.focus_app(1234, "0xabc")
        assert len(hypr.dispatches) == 2
        assert 'hl.dsp.window.move({ monitor = "ATALAYA-PRUEBA", window = "address:0xabc" })' == hypr.dispatches[0]
        assert 'hl.dsp.focus({ window = "address:0xabc" })' == hypr.dispatches[1]
        assert (await backend.app_list())[0]["onWorkspace"] is True

        # Mirror mode focus_app only focuses without moving
        hypr.dispatches.clear()
        backend.plan = await backend.plan_stream(1920, 1080, 1.0, 60, workspace=False)
        await backend.focus_app(1234, "0xabc")
        assert hypr.dispatches == ['hl.dsp.focus({ window = "address:0xabc" })']

        await backend._remove_workspace()
        assert "output remove ATALAYA-PRUEBA" in hypr.requests

    asyncio.run(scenario())


class FakeWorkspaceBackend(FakeBackend):
    def __init__(self):
        super().__init__()
        self.scale = 1.5
        self.focused = []
        self.launched = []
        self.resets = 0

    async def plan_stream(self, w, h, density, fps, workspace):
        return StreamPlan("ATALAYA-PRUEBA" if workspace else "DP-3", 1920, 1080,
                          *fit_size(1920, 1080, w, h), fps, scale=self.scale if workspace else None)

    def reset_workspace_scale(self):
        self.resets += 1
        self.scale = 1.5

    async def set_workspace_scale(self, scale):
        self.scale = scale
        return scale

    async def app_list(self):
        return [{"id": 55, "name": "Foot", "title": "atalaya-prueba", "address": "0x55", "icon": None,
                 "onWorkspace": False}]

    async def focus_app(self, pid, address=None):
        self.focused.append((pid, address))

    async def installed_apps(self):
        return [{"id": "foot.desktop", "name": "Foot", "icon": None}]

    async def launch_app(self, app_id):
        self.launched.append(app_id)


def test_full_session_workspace_scale_and_apps(tmp_path, monkeypatch):
    monkeypatch.setenv("XDG_STATE_HOME", str(tmp_path / "state"))
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path / "cfg"))
    from atalaya_host.config import Settings
    from atalaya_host.host import HostController

    async def connect(port, ident):
        eph = crypto.Ephemeral()
        r, w = await asyncio.open_connection("127.0.0.1", port)
        hello = P.Hello(1, "tv", eph.public_key, ident.public_key, 1920, 1080, 60, ["h264"], 1.5)
        w.write(P.encode_frame(T.HELLO, hello.encode()))
        n, _ = P.HEADER.unpack(await asyncio.wait_for(r.readexactly(5), 5))
        ack = P.HelloAck.decode(await r.readexactly(n))
        tr = crypto.transcript(eph.public_key, ack.ephemeral_key, ident.public_key, ack.identity_key)
        ch = crypto.channel(eph, ack.ephemeral_key, tr, None, is_server=False)
        w.write(P.encode_frame(T.AUTH, ch.seal(T.AUTH, P.encode_auth(ident.sign(tr)))))
        return r, w, ch

    async def read_enc(r, ch):
        n, t = P.HEADER.unpack(await asyncio.wait_for(r.readexactly(5), 5))
        return t, ch.open(t, await r.readexactly(n))

    async def scenario():
        backend = FakeWorkspaceBackend()
        pairing = PairingStore(tmp_path / "p.json")
        tv_id = crypto.Identity.generate()
        pairing.add(tv_id.public_key, "tv")
        ctl = HostController(Settings(bind="127.0.0.1", port=0, workspace_port=0, bonjour=False),
                             backend, crypto.Identity.generate(), pairing, "HID")
        # Listen on both mirror and workspace ports explicitly
        await ctl.start()
        loop = asyncio.get_running_loop()
        from atalaya_host.net import HostSession
        def ws_factory():
            s = HostSession(ctl, True)
            ctl.sessions.add(s)
            return s.protocol_factory()
        ws_srv = await loop.create_server(ws_factory, "127.0.0.1", 0)
        ctl._servers.append(ws_srv)
        mirror_port = ctl._servers[0].sockets[0].getsockname()[1]
        ws_port = ws_srv.sockets[0].getsockname()[1]

        # 1. Mirror mode omits workspace/displayScale and ignores DISPLAY_SCALE
        r1, w1, ch1 = await connect(mirror_port, tv_id)
        t, p = await read_enc(r1, ch1)
        assert t == T.SESSION_CONFIG
        cfg_m = P.SessionConfig.decode(p)
        assert cfg_m.workspace is None and cfg_m.display_scale is None
        w1.write(P.encode_frame(T.DISPLAY_SCALE, ch1.seal(T.DISPLAY_SCALE, P.encode_display_scale(1.0))))
        await asyncio.sleep(0.05)
        assert backend.scale == 1.5
        w1.close()

        # 2. Workspace mode sends workspace=True & displayScale, applies DISPLAY_SCALE live, and serves Apps
        r2, w2, ch2 = await connect(ws_port, tv_id)
        t, p = await read_enc(r2, ch2)
        assert t == T.SESSION_CONFIG
        cfg_w = P.SessionConfig.decode(p)
        assert cfg_w.workspace is True and cfg_w.display_scale == 1.5

        w2.write(P.encode_frame(T.DISPLAY_SCALE, ch2.seal(T.DISPLAY_SCALE, P.encode_display_scale(1.0))))
        w2.write(P.encode_frame(T.APP_LIST_REQUEST, ch2.seal(T.APP_LIST_REQUEST, b"")))
        w2.write(P.encode_frame(T.INSTALLED_APPS_REQUEST, ch2.seal(T.INSTALLED_APPS_REQUEST, b"")))
        w2.write(P.encode_frame(T.FOCUS_APP, ch2.seal(T.FOCUS_APP, P.encode_focus_app(55, "0x55"))))
        w2.write(P.encode_frame(T.LAUNCH_APP, ch2.seal(T.LAUNCH_APP, json.dumps({"path": "foot.desktop"}).encode())))

        seen = {}
        while not {T.DISPLAY_SCALE, T.APP_LIST, T.INSTALLED_APPS} <= set(seen):
            t, p = await read_enc(r2, ch2)
            seen[t] = p
        assert P.decode_display_scale(seen[T.DISPLAY_SCALE]) == 1.0 and backend.scale == 1.0
        assert P.loads(seen[T.APP_LIST])["apps"][0]["address"] == "0x55"
        assert P.loads(seen[T.INSTALLED_APPS])["apps"][0]["id"] == "foot.desktop"
        await asyncio.sleep(0.05)
        assert backend.focused == [(55, "0x55")] and backend.launched == ["foot.desktop"]
        assert backend.resets == 2
        w2.close()
        await ctl.stop()

    asyncio.run(scenario())


def test_viewer_kind_inference():
    from atalaya_host.protocol import Hello
    def h(name, w, hgt, dens, kind=None):
        return Hello(version=1, device_name=name, ephemeral_key=b"", identity_key=b"", screen_pixel_width=w,
                     screen_pixel_height=hgt, max_fps=60, codecs=["h264"], density=dens, device_kind=kind)
    assert h("Living room TV (Atalaya TV)", 3840, 2160, 3.0).kind() == "tv"
    assert h("iPad", 2360, 1640, 2.0).kind() == "tablet"
    assert h("Alex's iPhone", 1179, 2556, 3.0).kind() == "phone"
    assert h("Sala", 3840, 2160, 3.0).kind() == "tv"
    assert h("X", 100, 100, 1.0, kind="desktop").kind() == "desktop"


def test_system_action_roundtrip():
    from atalaya_host import protocol as P
    assert P.decode_system_action(P.encode_system_action("closeWindow")) == "closeWindow"
    import pytest
    with pytest.raises(P.ProtocolError):
        P.decode_system_action(P.encode_system_action("rm -rf"))


def test_household_proofs():
    from atalaya_host import household as H
    key = bytes(range(32))
    eph, ident = b"e" * 32, b"i" * 32
    good = H.hello_proof(key, eph, ident)
    assert H.verify_hello(good, eph, ident, key=key)
    assert not H.verify_hello(good, b"x" * 32, ident, key=key)
    assert not H.verify_hello(None, eph, ident, key=key)
    assert not H.verify_hello(good, eph, ident, key=b"k" * 32)
    hdr = H.deck_proof(key, 1_000_000)
    assert H.verify_deck(hdr, key=key, now=1_000_050)
    assert not H.verify_deck(hdr, key=key, now=1_000_500)
    assert not H.verify_deck(hdr.replace(".", ".A", 1), key=key, now=1_000_000)


def test_household_vectors_match_swift():
    """Same vectors as AtalayaKit's tests (Household.swift): key = bytes 0..31."""
    from atalaya_host import household as h
    key = bytes(range(32))
    assert h.hello_proof(key, b"\x11" * 32, b"\x22" * 32).hex() == \
        "3d8e779665ecb22c37ddf8e990aba4af75612ed6b35e87eca48d3b6d4fba3e47"
    assert h.deck_proof(key, 1764400000) == "1764400000.D2GHjHLEwyLufBtkjkkq5nr8tVuKp8G6kiQWY/eQY6g="


def test_stay_awake_respects_owner_choice():
    from atalaya_host.backends.linux import omarchy
    omarchy.keep_awake(); assert omarchy.STAY_AWAKE.exists()
    omarchy.allow_idle(); assert not omarchy.STAY_AWAKE.exists()
    omarchy.STAY_AWAKE.touch()            # the owner turned it on themself
    omarchy.keep_awake(); omarchy.allow_idle()
    assert omarchy.STAY_AWAKE.exists()


def test_lock_state_message():
    from atalaya_host import protocol as P
    assert P.MessageType.LOCK_STATE == 39
    assert P.encode_lock_state(True) == b'{"locked":true}' or b'"locked"' in P.encode_lock_state(True)


def test_session_config_mic_input_roundtrip():
    cfg = P.SessionConfig(1920, 1080, 60, mic_input=True)
    assert json.loads(cfg.encode())["micInput"] is True
    assert P.SessionConfig.decode(cfg.encode()).mic_input is True
    assert "micInput" not in json.loads(P.SessionConfig(1920, 1080, 60).encode())
