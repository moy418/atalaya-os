package app.atalaya.tv.ui;

import android.app.Activity;
import android.os.Build;
import android.content.Context;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.PointerIcon;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.view.WindowManager;
import android.content.pm.PackageManager;
import android.graphics.drawable.GradientDrawable;
import android.util.TypedValue;
import android.widget.FrameLayout;
import android.widget.TextView;

import java.util.List;

import app.atalaya.tv.L;
import app.atalaya.tv.R;
import app.atalaya.tv.audio.SessionAudio;
import app.atalaya.tv.net.Companion;
import app.atalaya.tv.net.HostConnection;
import app.atalaya.tv.net.HostStore;
import app.atalaya.tv.proto.Keys;
import app.atalaya.tv.proto.Proto;
import app.atalaya.tv.video.VideoDecoder;

/**
 * Coordinates an active computer session: connection lifecycle, H.264 video surface,
 * Opus audio, pointer/keyboard/mouse/companion input, options overlay, and Apps panel.
 */
public final class SessionActivity extends Activity implements SurfaceHolder.Callback,
        VideoDecoder.Callback, Companion.Sink {
    @Override protected void attachBaseContext(Context base) {
        super.attachBaseContext(ScreenFit.wrap(base));
    }

    public static final String EXTRA_HOST = "host";
    private static final String TAG = "AtalayaSession";

    private final Handler main = new Handler(Looper.getMainLooper());
    private HostStore store;
    private SessionAudio audio;
    private SessionConnection session;
    private VideoDecoder decoder;
    private Companion companion;
    private SurfaceHolder surfaceHolder;
    private boolean companionSeen;
    private boolean textFocused;

    private FrameLayout root;
    private SurfaceView surface;
    private SkyView sky;
    private CursorView cursor;
    private SessionStatusView statusView;
    private SessionOverlay overlay;
    private AppsPanel appsPanel;
    private SessionKeyboard keyboard;
    private PointerController pointer;
    private final AbsoluteMouseHandler mouse = new AbsoluteMouseHandler();
    private TouchpadHandler touchpad;
    private TextView menuButton;
    private boolean touchDevice;

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        store = HostStore.get(this);
        HostStore.Host host = store.find(getIntent().getStringExtra(EXTRA_HOST));
        if (host == null) { finish(); return; }

        PackageManager pm = getPackageManager();
        touchDevice = pm.hasSystemFeature(PackageManager.FEATURE_TOUCHSCREEN)
                && !pm.hasSystemFeature(PackageManager.FEATURE_LEANBACK);
        audio = new SessionAudio();
        session = new SessionConnection(main, store, host, audio, connectionCallbacks);
        buildViews();
    }

    @Override protected void onStart() {
        super.onStart();
        if (session == null) return;
        session.start();
    }

    @Override protected void onStop() {
        if (session != null) session.stop();
        stopCompanion();
        if (pointer != null) pointer.releaseInput();
        if (keyboard != null) keyboard.hide();
        super.onStop();
    }

    private final SessionConnection.Callbacks connectionCallbacks = new SessionConnection.Callbacks() {
        @Override public WindowManager windowManager() { return getWindowManager(); }
        @Override public VideoDecoder decoder() { return decoder; }
        @Override public void setPhase(SessionConnection.Phase phase) { SessionActivity.this.setPhase(phase); }
        @Override public void onNeedsCode(String hostName) { statusView.preparePairing(hostName); }

        @Override public void onStreamingStarted(String hostName, boolean firstStream) {
            layoutVideo();
            startCompanion();
            pointer.sendPointer();
            if (firstStream) {
                statusView.showChip("Conectado a " + hostName + (touchDevice
                        ? "\nUn dedo mueve · toca para clic · dos dedos desplazan · mantén y mueve para arrastrar · ⋯ opciones"
                        : "\nMantén Atrás o pulsa Menú para ver opciones"), touchDevice ? 9000 : 7000);
            }
        }

        @Override public void onTextFocus(boolean focused) {
            textFocused = focused;
            if (focused && !overlay.isVisible() && !keyboard.isVisible() && !appsPanel.isVisible()) {
                statusView.showChip(touchDevice ? "Campo de texto: toca ⋯ y elige Teclado"
                        : "Campo de texto: mantén Atrás y elige Teclado", 4000);
            }
        }

        @Override public void onLockState(boolean locked) {
            statusView.setLocked(locked);
        }

        @Override public void onDisplayScaleApplied() {
            if (overlay.isVisible()) refreshOverlay();
        }

        @Override public void onAppList(List<HostConnection.OpenApp> apps) { appsPanel.setOpenApps(apps); }
        @Override public void onInstalledApps(List<HostConnection.InstalledApp> apps) { appsPanel.setInstalledApps(apps); }

        @Override public void onConnectionDropped() {
            stopCompanion();
            pointer.releaseInput();
        }

        @Override public void onClosedToFail(String reason) {
            statusView.setStatusBody(reason);
            setPhase(SessionConnection.Phase.FAILED);
        }

        @Override public void onShowSky() { showSky(); }
        @Override public void onHideDim() { statusView.hideDim(); }
        @Override public void onBeforeReconnect() { statusView.setStatusTitle("Cambiando la calidad…"); }

        @Override public void onSwitchReset() {
            appsPanel.clearData();
        }

        @Override public void onStatsUpdated(String statsText, boolean visible, boolean refresh) {
            if (statsText != null) statusView.setStatsText(statsText);
            statusView.setStatsVisible(visible);
            if (refresh && overlay.isVisible()) overlay.view().post(SessionActivity.this::refreshOverlay);
        }
    };

    private void setPhase(SessionConnection.Phase p) {
        session.setPhaseState(p);
        boolean streaming = p == SessionConnection.Phase.STREAMING;
        cursor.setVisibility(streaming ? View.VISIBLE : View.GONE);
        if (menuButton != null) menuButton.setVisibility(streaming ? View.VISIBLE : View.GONE);
        if (!streaming) {
            statusView.setLocked(false);
            overlay.hide(false);
            appsPanel.hide(false);
            keyboard.hide();
            pointer.setScrollMode(false);
            pointer.setDragMode(false);
        }
        if (!streaming && !(p == SessionConnection.Phase.RECONNECTING && session.everStreamed())) showSky();
        boolean overVideo = !streaming && sky.getVisibility() != View.VISIBLE;
        statusView.updatePhase(p, session.host(), overVideo);
        if (streaming) root.requestFocus();
        updatePointerIcon();
    }

    private void showSky() {
        sky.setVisibility(View.VISIBLE);
        VideoDecoder d = decoder;
        if (d != null) d.expectFirstFrame();
    }

    @Override public void needKeyframe() {
        main.post(() -> session.requestKeyframe(false));
    }

    @Override public void onFirstFrame() {
        main.post(() -> {
            sky.setVisibility(View.INVISIBLE);
            statusView.hideDim();
            L.i(TAG, "first frame on screen (" + (decoder != null ? decoder.decoderName() : "?") + ")");
        });
    }

    // MARK: Surface + decoder

    @Override public void surfaceCreated(SurfaceHolder h) {
        surfaceHolder = h;
        startDecoder();
    }

    @Override public void surfaceChanged(SurfaceHolder h, int format, int w, int hgt) {}

    @Override public void surfaceDestroyed(SurfaceHolder h) {
        surfaceHolder = null;
        stopDecoder();
    }

    private void startDecoder() {
        if (decoder != null || surfaceHolder == null) return;
        decoder = new VideoDecoder(surfaceHolder.getSurface(), this);
        decoder.start();
        session.requestKeyframe(true);
    }

    private void stopDecoder() {
        VideoDecoder d = decoder;
        decoder = null;
        if (d != null) d.stop();
    }

    private void layoutVideo() {
        int w = root.getWidth(), h = root.getHeight();
        if (w == 0 || h == 0) { root.post(this::layoutVideo); return; }
        int[] fit = SessionConnection.computeVideoFit(w, h, session.streamW(), session.streamH());
        int vw = fit[0], vh = fit[1];
        FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams) surface.getLayoutParams();
        if (lp.width != vw || lp.height != vh) {
            lp.width = vw;
            lp.height = vh;
            lp.gravity = Gravity.CENTER;
            surface.setLayoutParams(lp);
        }
        float l = (w - vw) / 2f, t = (h - vh) / 2f;
        cursor.setVideoRect(l, t, l + vw, t + vh);
    }

    // MARK: Companion (iPhone)

    /** Phone companion (port 48100): off in the public beta until a phone app speaks its protocol. */
    private static final boolean COMPANION_ENABLED = false;

    private void startCompanion() {
        if (!COMPANION_ENABLED || companion != null) return;
        companion = new Companion(store.companionCode(), this);
        companion.start();
    }

    private void stopCompanion() {
        Companion c = companion;
        companion = null;
        if (c != null) c.stop();
    }

    @Override public void companionKey(int macCode, boolean down, int modifiers) {
        session.sendInput(Proto.key(macCode, down, modifiers));
    }

    @Override public void companionText(String s) { session.sendInput(Proto.text(s)); }
    @Override public void companionMouseMove(int dx, int dy) { pointer.companionMouseMove(dx, dy); }
    @Override public void companionMouseButton(int b, boolean isDown) { pointer.companionMouseButton(b, isDown); }
    @Override public void companionScroll(int v, boolean horizontal) { pointer.companionScroll(v, horizontal); }

    @Override public void companionSticks(int slot, float cx, float cy, float sx, float sy) {
        pointer.companionSticks(cx, cy, sx, sy);
    }

    @Override public void companionPadMenu() {
        if (!session.isStreaming()) return;
        if (appsPanel.isVisible()) { appsPanel.hide(true); return; }
        if (overlay.isVisible()) overlay.hide(true); else showOverlay();
    }

    @Override public void companionActivity() {
        if (!companionSeen) {
            companionSeen = true;
            statusView.showChip("iPhone conectado: su teclado, mouse y controles llegan a " + session.host().name, 3500);
        }
    }

    // MARK: Input dispatch

    private void tapKey(int mac, int mods) {
        if (mac < 0) return;
        session.sendInput(Proto.key(mac, true, mods));
        session.sendInput(Proto.key(mac, false, mods));
    }

    private boolean pointerOverVideo() {
        return session.isStreaming() && !overlay.isVisible() && !keyboard.isVisible() && !appsPanel.isVisible();
    }

    private void updatePointerIcon() {
        if (Build.VERSION.SDK_INT < 24 || root == null) return;
        root.setPointerIcon(pointerOverVideo()
                ? PointerIcon.getSystemIcon(this, PointerIcon.TYPE_NULL) : null);
    }

    @Override public boolean dispatchKeyEvent(KeyEvent e) {
        int k = e.getKeyCode();
        boolean isDown = e.getAction() == KeyEvent.ACTION_DOWN;
        if (k == KeyEvent.KEYCODE_VOLUME_UP || k == KeyEvent.KEYCODE_VOLUME_DOWN || k == KeyEvent.KEYCODE_VOLUME_MUTE
                || k == KeyEvent.KEYCODE_HOME || k == KeyEvent.KEYCODE_POWER) {
            return super.dispatchKeyEvent(e);
        }

        if (session.phase() == SessionConnection.Phase.PAIRING) {
            return statusView.pairingKey(e) || super.dispatchKeyEvent(e);
        }

        if (!session.isStreaming()) {
            if (k == KeyEvent.KEYCODE_BACK) {
                if (!isDown) leave();
                return true;
            }
            return super.dispatchKeyEvent(e);
        }

        if (keyboard.isVisible()) return super.dispatchKeyEvent(e);

        if (appsPanel.isVisible()) {
            return appsPanel.handleKeyEvent(e) || super.dispatchKeyEvent(e);
        }

        if (overlay.isVisible()) {
            return overlay.handleKeyEvent(e) || super.dispatchKeyEvent(e);
        }

        // Streaming, pointer mode.
        if (keyboard.handlePhysicalKey(e)) return true;
        if (pointer.handleStreamingKey(e)) return true;
        return super.dispatchKeyEvent(e);
    }

    @Override public boolean dispatchGenericMotionEvent(MotionEvent e) {
        if (mouse.handle(e, surface, pointerOverVideo(), pointer, cursor, session::sendInput)) return true;
        return super.dispatchGenericMotionEvent(e);
    }

    @Override public boolean dispatchTouchEvent(MotionEvent e) {
        if (mouse.handle(e, surface, pointerOverVideo(), pointer, cursor, session::sendInput)) return true;
        if (touchpad != null && !hitsMenuButton(e) && touchpad.handle(e, root)) return true;
        return super.dispatchTouchEvent(e);
    }

    private boolean hitsMenuButton(MotionEvent e) {
        if (menuButton == null || menuButton.getVisibility() != View.VISIBLE
                || e.getActionMasked() != MotionEvent.ACTION_DOWN) return false;
        int[] loc = new int[2];
        menuButton.getLocationOnScreen(loc);
        float x = e.getRawX(), y = e.getRawY();
        return x >= loc[0] && x <= loc[0] + menuButton.getWidth() && y >= loc[1] && y <= loc[1] + menuButton.getHeight();
    }

    private float dp(float v) {
        return TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, getResources().getDisplayMetrics());
    }

    /** Phones and tablets: a trackpad over the whole screen and a small options button. */
    private void buildTouchControls() {
        touchpad = new TouchpadHandler(main, getResources().getDisplayMetrics().density, new TouchpadHandler.Host() {
            @Override public boolean active() { return pointerOverVideo(); }
            @Override public PointerController pointer() { return pointer; }
            @Override public void sendInput(String json) { session.sendInput(json); }
            @Override public void showOptions() { showOverlay(); }
        });
        menuButton = new TextView(this);
        menuButton.setText("⋯");
        menuButton.setTextColor(0xFFFFFFFF);
        menuButton.setTextSize(TypedValue.COMPLEX_UNIT_SP, 22);
        menuButton.setGravity(Gravity.CENTER);
        menuButton.setContentDescription("Opciones");
        GradientDrawable bg = new GradientDrawable();
        bg.setShape(GradientDrawable.OVAL);
        bg.setColor(0x99101A33);
        bg.setStroke(Math.round(dp(1)), 0x55FFFFFF);
        menuButton.setBackground(bg);
        menuButton.setOnClickListener(v -> showOverlay());
        int size = Math.round(dp(46));
        FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(size, size, Gravity.TOP | Gravity.END);
        lp.topMargin = Math.round(dp(14));
        lp.rightMargin = Math.round(dp(18));
        menuButton.setVisibility(View.GONE);
        root.addView(menuButton, lp);
    }

    private void showOverlay() {
        if (!session.isStreaming() || overlay.isVisible()) return;
        pointer.releaseInput();
        overlay.show(session.overlayState(pointer.isScrollMode(), pointer.isDragMode()), textFocused);
        statusView.hideChipNow();
    }

    private void refreshOverlay() {
        overlay.refresh(session.overlayState(pointer.isScrollMode(), pointer.isDragMode()));
    }

    private void leave() {
        session.close();
        finish();
        overridePendingTransition(R.anim.back_enter, R.anim.back_exit);
    }

    // MARK: Views

    private void buildViews() {
        root = new FrameLayout(this) {
            @Override protected void onSizeChanged(int w, int h, int ow, int oh) {
                super.onSizeChanged(w, h, ow, oh);
                post(SessionActivity.this::layoutVideo);
            }
        };
        root.setBackgroundColor(0xFF000000);
        root.setFocusable(true);
        root.setFocusableInTouchMode(true);
        root.setClipChildren(false);

        FrameLayout videoFrame = new FrameLayout(this);
        surface = new SurfaceView(this);
        surface.getHolder().addCallback(this);
        videoFrame.addView(surface, new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER));
        root.addView(videoFrame, new FrameLayout.LayoutParams(-1, -1));

        sky = new SkyView(this);
        float hour = getIntent().getFloatExtra("hour", -1);
        if (hour >= 0) sky.setHour(hour);
        root.addView(sky, new FrameLayout.LayoutParams(-1, -1));


        cursor = new CursorView(this);
        root.addView(cursor, new FrameLayout.LayoutParams(-1, -1));
        if (touchDevice) buildTouchControls();

        statusView = new SessionStatusView(this, main, sky, new SessionStatusView.Callbacks() {
            @Override public void onRetry() { session.retry(); }
            @Override public void onLeave() { leave(); }
            @Override public void onSubmitCode(String code) { session.submitCode(code); }
        });
        statusView.attachTo(root);

        pointer = new PointerController(main, cursor, new PointerController.Host() {
            @Override public boolean isStreaming() { return session.isStreaming(); }
            @Override public void sendInput(String json) { session.sendInput(json); }
            @Override public void onShowOverlay() { showOverlay(); }
            @Override public void onModeChanged(boolean scrollMode, boolean dragMode) {
                statusView.updateModeChip(scrollMode, dragMode);
            }
            @Override public void tapKey(int macCode, int modifiers) { SessionActivity.this.tapKey(macCode, modifiers); }
        });

        overlay = new SessionOverlay(this, store, new SessionOverlay.Callbacks() {
            @Override public void onOpenApps() {
                if (!session.isStreaming()) return;
                overlay.hide(false);
                pointer.releaseInput();
                appsPanel.open(session.host().name);
            }

            @Override public void onShowKeyboard() {
                overlay.hide(true);
                keyboard.show();
            }

            @Override public void onEnableScroll() {
                pointer.setDragMode(false);
                pointer.setScrollMode(true);
            }

            @Override public void onEnableDrag() {
                pointer.setScrollMode(false);
                pointer.setDragMode(true);
            }

            @Override public void onRightClick() { pointer.click("right"); }
            @Override public void onTapKey(int macCode, int modifiers) { tapKey(macCode, modifiers); }
            @Override public void onCycleTextSize() { session.cycleTextSize(); refreshOverlay(); }
            @Override public void onCycleWorkspaceScale() { session.cycleWorkspaceScale(); refreshOverlay(); }

            @Override public void onCycleQuality() {
                refreshOverlay();
                overlay.hide(true);
                session.cycleQuality();
            }

            @Override public void onToggleSound() { session.toggleSound(); refreshOverlay(); }


            @Override public void onToggleStats() {
                store.setShowStats(!store.showStats());
                L.loud = store.showStats();
                refreshOverlay();
                statusView.setStatsVisible(store.showStats());
            }

            @Override public void onSwitchHost(HostStore.Host host) {
                overlay.hide(true);
                appsPanel.hide(false);
                stopCompanion();
                session.switchTo(host);
            }

            @Override public void onLeaveSession() { leave(); }

            @Override public void onVisibilityChanged(boolean restoreFocus) {
                if (restoreFocus) root.requestFocus();
                updatePointerIcon();
            }
        });
        root.addView(overlay.view(), overlay.layoutParams());

        appsPanel = new AppsPanel(this, new AppsPanel.Callbacks() {
            @Override public void onRequestLists() { session.requestAppLists(); }

            @Override public void onFocusApp(HostConnection.OpenApp app) {
                session.focusApp(app.pid, app.address);
                statusView.showChip("Mostrando " + app.name, 2500);
            }

            @Override public void onLaunchApp(HostConnection.InstalledApp app) {
                session.launchApp(app.id);
                statusView.showChip("Abriendo " + app.name + "…", 2800);
            }

            @Override public void onHidden(boolean restoreFocus) {
                if (restoreFocus) root.requestFocus();
                updatePointerIcon();
            }
        });
        root.addView(appsPanel.view(), appsPanel.layoutParams());

        keyboard = new SessionKeyboard(this, main, new SessionKeyboard.Sink() {
            @Override public void sendInput(String json) { session.sendInput(json); }
            @Override public void tapKey(int macCode, int modifiers) { SessionActivity.this.tapKey(macCode, modifiers); }
            @Override public void onHidden() { root.requestFocus(); }
        });
        root.addView(keyboard.view(), keyboard.layoutParams());

        setContentView(root);
        setPhase(SessionConnection.Phase.CONNECTING);
    }
}
