package app.atalaya.tv.net;

import app.atalaya.tv.L;
import android.os.Handler;
import android.os.Looper;
import android.util.SparseArray;

import org.json.JSONObject;

import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;

import app.atalaya.tv.proto.Keys;

/**
 * Phone companion receiver (disabled in the public beta): a phone app sends the keyboard, mouse
 * and game controllers connected to it as small JSON datagrams on UDP 48100, each with the 6-digit code "c".
 * Wire format:
 *   ping -> {"ok":true,"streaming":true} · k {vk,d,m} · u {s} · mm {x,y} · mb {b,d} · ms {v,h} · g {n,b,lt,rt,lx,ly,rx,ry,ty} · gx {n}
 * Only listens while a session is open; stop() releases the port.
 * Sink calls happen on the main thread.
 */
public final class Companion implements Runnable {
    public static final int PORT = 48100;
    private static final String TAG = "AtalayaCompanion";

    public interface Sink {
        /** macCode with Atalaya modifier bits (same bit layout as Moonlight's: shift 1, ctrl 2, alt 4, meta 8). */
        void companionKey(int macCode, boolean down, int modifiers);
        void companionText(String s);
        void companionMouseMove(int dx, int dy);
        /** 1 left, 2 middle, 3 right */
        void companionMouseButton(int button, boolean down);
        /** v in 1/120 notches; positive = wheel up (content moves down). */
        void companionScroll(int v, boolean horizontal);
        /** Stick velocities -1..1 (y positive = down) for cursor and scroll. */
        void companionSticks(int slot, float cursorX, float cursorY, float scrollX, float scrollY);
        void companionPadMenu();
        void companionActivity();
    }

    // Moonlight button flags, as TVControl.swift sends them.
    private static final int UP = 0x1, DOWN = 0x2, LEFT = 0x4, RIGHT = 0x8, MENU = 0x10, A = 0x1000, B = 0x2000;

    private final String code;
    private final Sink sink;
    private final Handler main = new Handler(Looper.getMainLooper());
    private volatile DatagramSocket socket;
    private volatile boolean running;
    private final SparseArray<int[]> padButtons = new SparseArray<>();

    public Companion(String code, Sink sink) {
        this.code = code;
        this.sink = sink;
    }

    public void start() {
        if (running) return;
        running = true;
        new Thread(this, "atalaya-companion").start();
    }

    public void stop() {
        running = false;
        DatagramSocket s = socket;
        if (s != null) s.close();
        main.post(this::releasePads);
    }

    @Override
    public void run() {
        // The port may still be held for a moment by another app that just left the foreground.
        for (int attempt = 0; running && socket == null; attempt++) {
            try {
                DatagramSocket s = new DatagramSocket(null);
                s.setReuseAddress(true);
                s.bind(new InetSocketAddress(PORT));
                socket = s;
            } catch (Exception e) {
                if (attempt % 10 == 0) L.w(TAG, "can't listen on " + PORT + " yet: " + e.getMessage());
                try { Thread.sleep(1000); } catch (InterruptedException ie) { return; }
            }
        }
        if (!running) { if (socket != null) socket.close(); return; }
        L.i(TAG, "listening on UDP " + PORT);
        byte[] buf = new byte[4096];
        while (running) {
            DatagramPacket p = new DatagramPacket(buf, buf.length);
            try {
                socket.receive(p);
            } catch (Exception e) {
                break;
            }
            try {
                JSONObject o = new JSONObject(new String(p.getData(), 0, p.getLength(), StandardCharsets.UTF_8));
                if (!code.equals(o.optString("c"))) {
                    reply(p.getAddress(), p.getPort(), "{\"ok\":false,\"error\":\"code\"}");
                    continue;
                }
                if ("ping".equals(o.optString("t"))) {
                    reply(p.getAddress(), p.getPort(), "{\"ok\":true,\"streaming\":true}");
                    continue;
                }
                main.post(() -> handle(o));
            } catch (Exception e) {
                L.w(TAG, "bad packet: " + e);
            }
        }
        DatagramSocket s = socket;
        if (s != null) s.close();
        socket = null;
        L.i(TAG, "released UDP " + PORT);
    }

    private void reply(InetAddress addr, int port, String s) {
        try {
            byte[] b = s.getBytes(StandardCharsets.UTF_8);
            socket.send(new DatagramPacket(b, b.length, addr, port));
        } catch (Exception ignored) {
        }
    }

    private void handle(JSONObject o) {
        if (!running) return;
        switch (o.optString("t")) {
            case "k": {
                int vk = o.optInt("vk") & 0xFF;
                if (vk == 0 || Keys.isWindowsModifier(vk)) break;   // modifiers travel as flags on the other keys
                int mac = Keys.fromWindowsVk(vk);
                if (mac < 0) break;
                sink.companionKey(mac, o.optInt("d") != 0, o.optInt("m") & 0x0F);
                sink.companionActivity();
                break;
            }
            case "u": {
                String s = o.optString("s");
                if (!s.isEmpty() && s.length() <= 1000) sink.companionText(s);
                sink.companionActivity();
                break;
            }
            case "mm":
                sink.companionMouseMove(o.optInt("x"), o.optInt("y"));
                break;
            case "mb": {
                int b = o.optInt("b", 1);
                if (b >= 1 && b <= 3) sink.companionMouseButton(b, o.optInt("d") != 0);
                break;
            }
            case "ms":
                sink.companionScroll(o.optInt("v"), o.optInt("h") != 0);
                break;
            case "g":
                pad(o.optInt("n"), o.optInt("b"), o.optInt("lx"), o.optInt("ly"), o.optInt("rx"), o.optInt("ry"));
                break;
            case "gx":
                pad(o.optInt("n"), 0, 0, 0, 0, 0);
                padButtons.remove(o.optInt("n"));
                break;
            default:
                break;
        }
    }

    private static float axis(int v) {
        float f = Math.max(-1f, Math.min(1f, v / 32767f));
        float dead = 0.18f;
        if (Math.abs(f) < dead) return 0;
        // Rescale past the dead zone and curve it: small tilts are precise, full tilt is fast.
        float s = (Math.abs(f) - dead) / (1 - dead);
        return Math.signum(f) * s * s;
    }

    /** Gamepad: left stick = cursor, right stick = scroll, A = click, B = right click, D-pad = arrow keys. */
    private void pad(int slot, int buttons, int lx, int ly, int rx, int ry) {
        int[] prev = padButtons.get(slot);
        int before = prev == null ? 0 : prev[0];
        padButtons.put(slot, new int[]{buttons});
        int changed = before ^ buttons;
        if ((changed & A) != 0) sink.companionMouseButton(1, (buttons & A) != 0);
        if ((changed & B) != 0) sink.companionMouseButton(3, (buttons & B) != 0);
        if ((changed & UP) != 0) sink.companionKey(Keys.UP, (buttons & UP) != 0, 0);
        if ((changed & DOWN) != 0) sink.companionKey(Keys.DOWN, (buttons & DOWN) != 0, 0);
        if ((changed & LEFT) != 0) sink.companionKey(Keys.LEFT, (buttons & LEFT) != 0, 0);
        if ((changed & RIGHT) != 0) sink.companionKey(Keys.RIGHT, (buttons & RIGHT) != 0, 0);
        if ((changed & MENU) != 0 && (buttons & MENU) != 0) sink.companionPadMenu();
        // GameController's y axis points up; the screen's points down.
        sink.companionSticks(slot, axis(lx), -axis(ly), axis(rx), -axis(ry));
        if (changed != 0) sink.companionActivity();
    }

    private void releasePads() {
        for (int i = 0; i < padButtons.size(); i++) {
            int slot = padButtons.keyAt(i);
            int b = padButtons.valueAt(i)[0];
            if ((b & A) != 0) sink.companionMouseButton(1, false);
            if ((b & B) != 0) sink.companionMouseButton(3, false);
            sink.companionSticks(slot, 0, 0, 0, 0);
        }
        padButtons.clear();
    }
}
