"""The window: list of computers, pairing code, and the remote screen with keyboard and mouse."""
from __future__ import annotations

import os
import platform
import webbrowser
import sys
import time

import pygame

from . import __version__
from .discovery import Discovery
from .i18n import tr, detect_language
from .keys import mac_code, modifiers, wants_text
from .session import Session, Target
from .store import SavedHost, Store, parse_address

INK = (18, 26, 51)
SOFT = (90, 100, 130)
WHITE = (255, 255, 255)
LANTERN = (255, 154, 60)
CARD = (255, 255, 255)
LINE = (227, 230, 239)
OK_GREEN = (61, 180, 120)
SKY_TOP = (157, 182, 232)
SKY_BOTTOM = (247, 201, 169)


def is_mac_host(name: str) -> bool:
    """The Linux and Windows hosts announce themselves as "<name> (Linux)" / "<name> (Windows)"."""
    n = name.strip().lower()
    return not (n.endswith("(linux)") or n.endswith("(windows)"))


class Button:
    def __init__(self, rect: pygame.Rect, action, label: str = ""):
        self.rect, self.action, self.label = rect, action, label


class App:
    def __init__(self):
        os.environ.setdefault("SDL_VIDEO_ALLOW_SCREENSAVER", "0")
        pygame.init()
        try:
            pygame.mixer.init(frequency=48000, size=-16, channels=2, buffer=1024)
            self.audio_ok = True
        except pygame.error:
            self.audio_ok = False
        self.store = Store()
        self.lang = self.store.setting("language", None) or detect_language()
        pygame.display.set_caption("Atalaya")
        try:
            icon = pygame.image.load(os.path.join(os.path.dirname(__file__), "icon.png"))
            pygame.display.set_icon(icon)
        except (pygame.error, FileNotFoundError):
            pass
        self.screen = pygame.display.set_mode((1100, 720), pygame.RESIZABLE)
        self.clock = pygame.time.Clock()
        self.fonts = {s: self._font(s) for s in (14, 16, 18, 22, 30, 44)}
        self.discovery = Discovery()
        self.discovery.start()
        self.session: Session | None = None
        self.mode = "home"           # home | session
        self.address_text = ""
        self.address_focus = False
        self.code_text = ""
        self.buttons: list[Button] = []
        self.menu_open = False
        self.panel: str | None = None      # home screen: "options" | "info"
        self.confirm_forget = False
        self.menu_button = pygame.Rect(0, 0, 0, 0)
        self.fullscreen = False
        self.sound_on = self.store.setting("sound", True)
        self.ctrl_as_cmd_override = self.store.setting("ctrl_as_command", None)
        self.start_fullscreen = self.store.setting("start_fullscreen", False)
        self.show_stats = self.store.setting("show_stats", False)
        self.pressed: dict[int, int] = {}
        self.last_click = (0.0, 0, 0, 0)  # time, x, y, count
        self.video_rect = pygame.Rect(0, 0, 0, 0)
        self.video_surface = None
        self.video_seq = -1
        self.chip_text = ""
        self.chip_until = 0.0
        self.pending_size_at = 0.0
        self.clipboard_from_host: str | None = None
        self.last_clipboard = ""
        self.audio_buf = bytearray()
        self.notice = ""
        self._sky_cache = None

    # ------------------------------------------------------------------ helpers
    def _font(self, size: int) -> pygame.font.Font:
        for name in ("Segoe UI", "SF Pro Text", "Helvetica Neue", "Cantarell", "Noto Sans", "DejaVu Sans"):
            path = pygame.font.match_font(name)
            if path:
                return pygame.font.Font(path, size)
        return pygame.font.Font(None, size + 4)

    def t(self, key: str, **kw) -> str:
        return tr(self.lang, key, **kw)

    def text(self, s: str, size: int, color, pos, center=False, bold=False):
        f = self.fonts[size]
        f.set_bold(bold)
        img = f.render(s, True, color)
        f.set_bold(False)
        r = img.get_rect()
        if center:
            r.center = pos
        else:
            r.topleft = pos
        self.screen.blit(img, r)
        return r

    def sky(self):
        size = self.screen.get_size()
        if self._sky_cache is None or self._sky_cache.get_size() != size:
            s = pygame.Surface((1, 256))
            for y in range(256):
                k = y / 255
                s.set_at((0, y), [round(a + (b - a) * k) for a, b in zip(SKY_TOP, SKY_BOTTOM)])
            self._sky_cache = pygame.transform.smoothscale(s, size)
        self.screen.blit(self._sky_cache, (0, 0))

    def ctrl_as_command(self) -> bool:
        if self.ctrl_as_cmd_override is not None:
            return bool(self.ctrl_as_cmd_override)
        if sys.platform == "darwin" or self.session is None:
            return False
        return is_mac_host(self.session.host_name)

    def chip(self, s: str, seconds: float = 4) -> None:
        self.chip_text, self.chip_until = s, time.monotonic() + seconds

    # ------------------------------------------------------------------ connecting
    def connect(self, name: str, address: str, port: int, save: bool) -> None:
        if save:
            self.store.save_host(SavedHost(name, address, port))
        w, h = self.screen.get_size()
        device = f"{platform.node() or 'PC'} (Atalaya Viewer)"
        self.session = Session(self.store, Target(name, address, port), device, (w, h), 1.0,
                               audio=self.sound_on and self.audio_ok, on_clipboard=self._clipboard_from_host)
        self.session.start()
        self.mode = "session"
        self.code_text = ""
        self.menu_open = False
        self.video_surface = None
        self.video_seq = -1
        self.pressed.clear()
        self.panel = None
        pygame.key.start_text_input()
        if self.start_fullscreen and not self.fullscreen:
            self.toggle_fullscreen()

    def disconnect(self) -> None:
        if self.session:
            self.session.close()
        self.session = None
        self.mode = "home"
        self.menu_open = False
        if self.fullscreen:
            self.toggle_fullscreen()
        if self.audio_ok:
            pygame.mixer.stop()

    def _clipboard_from_host(self, text: str) -> None:
        self.clipboard_from_host = text

    # ------------------------------------------------------------------ main loop
    def run(self) -> int:
        running = True
        while running:
            for e in pygame.event.get():
                if e.type == pygame.QUIT:
                    running = False
                else:
                    self.handle(e)
            self.tick()
            self.draw()
            pygame.display.flip()
            self.clock.tick(120 if self.mode == "session" else 30)
        if self.session:
            self.session.close()
        self.discovery.stop()
        pygame.quit()
        return 0

    def tick(self) -> None:
        s = self.session
        if s is None:
            return
        if self.clipboard_from_host is not None:
            text, self.clipboard_from_host = self.clipboard_from_host, None
            try:
                pygame.scrap.put_text(text)
                self.last_clipboard = text
            except pygame.error:
                pass
        if s.state == Session.STREAMING:
            if self.pending_size_at and time.monotonic() >= self.pending_size_at:
                self.pending_size_at = 0.0
                s.send_screen_size(*self.screen.get_size())
            if self.audio_ok and self.sound_on:
                self._pump_audio(s)

    def _pump_audio(self, s: Session) -> None:
        for chunk in s.take_audio():
            self.audio_buf += chunk
        max_bytes = 48000 * 4 // 3  # keep at most ~0.33 s queued: low latency beats perfect audio
        if len(self.audio_buf) > max_bytes:
            del self.audio_buf[: len(self.audio_buf) - max_bytes]
        ch = pygame.mixer.Channel(0)
        if len(self.audio_buf) >= 48000 * 4 // 25 and ch.get_queue() is None:  # >= 40 ms
            snd = pygame.mixer.Sound(buffer=bytes(self.audio_buf))
            self.audio_buf.clear()
            if ch.get_busy():
                ch.queue(snd)
            else:
                ch.play(snd)

    # ------------------------------------------------------------------ events
    def handle(self, e) -> None:
        if e.type == pygame.KEYDOWN and e.key == pygame.K_F11:
            self.toggle_fullscreen()
            return
        if e.type == pygame.VIDEORESIZE or e.type == pygame.WINDOWSIZECHANGED:
            self._sky_cache = None
            if self.session and self.session.state == Session.STREAMING:
                self.pending_size_at = time.monotonic() + 0.4
            return
        if e.type == pygame.WINDOWFOCUSGAINED and self.session and self.session.state == Session.STREAMING:
            try:
                text = pygame.scrap.get_text()
            except pygame.error:
                text = ""
            if text and text != self.last_clipboard:
                self.last_clipboard = text
                self.session.send_clipboard(text)
            return
        if e.type == pygame.WINDOWFOCUSLOST:
            self._release_all_keys()
            return
        if self.mode == "home":
            self.handle_home(e)
        else:
            self.handle_session(e)

    def toggle_fullscreen(self) -> None:
        self.fullscreen = not self.fullscreen
        pygame.display.toggle_fullscreen()
        self._sky_cache = None
        if self.session and self.session.state == Session.STREAMING:
            self.pending_size_at = time.monotonic() + 0.4

    def click_buttons(self, pos) -> bool:
        for b in reversed(self.buttons):
            if b.rect.collidepoint(pos):
                b.action()
                return True
        return False

    def handle_home(self, e) -> None:
        if self.panel:
            if e.type == pygame.MOUSEBUTTONDOWN and e.button == 1:
                if not self.click_buttons(e.pos):
                    self.panel = None
            elif e.type == pygame.KEYDOWN and e.key == pygame.K_ESCAPE:
                self.panel = None
            return
        if e.type == pygame.KEYDOWN and e.key == pygame.K_F1:
            self.panel = "info"
            return
        if e.type == pygame.MOUSEBUTTONDOWN and e.button == 1:
            self.address_focus = False
            self.click_buttons(e.pos)
        elif e.type == pygame.KEYDOWN and self.address_focus:
            if e.key in (pygame.K_RETURN, pygame.K_KP_ENTER):
                self.connect_typed()
            elif e.key == pygame.K_BACKSPACE:
                self.address_text = self.address_text[:-1]
            elif e.key == pygame.K_ESCAPE:
                self.address_focus = False
            elif e.key == pygame.K_v and (e.mod & (pygame.KMOD_CTRL | pygame.KMOD_META)):
                try:
                    self.address_text += (pygame.scrap.get_text() or "").strip()
                except pygame.error:
                    pass
        elif e.type == pygame.TEXTINPUT and self.address_focus:
            if len(self.address_text) < 80:
                self.address_text += e.text

    def connect_typed(self) -> None:
        parsed = parse_address(self.address_text)
        if not parsed:
            self.notice = self.t("bad_address")
            return
        self.notice = ""
        host, port = parsed
        self.connect(host, host, port, save=True)
        self.address_text = ""

    def handle_session(self, e) -> None:
        s = self.session
        if s is None:
            return
        if s.state == Session.NEEDS_CODE:
            self.handle_code(e)
            return
        if s.state in (Session.FAILED, Session.CLOSED):
            if e.type == pygame.KEYDOWN and e.key in (pygame.K_RETURN, pygame.K_ESCAPE, pygame.K_KP_ENTER):
                self.disconnect()
            elif e.type == pygame.MOUSEBUTTONDOWN and e.button == 1:
                self.click_buttons(e.pos)
            return
        if s.state != Session.STREAMING:
            if e.type == pygame.KEYDOWN and e.key == pygame.K_ESCAPE:
                self.disconnect()
            return
        if e.type == pygame.KEYDOWN and e.key == pygame.K_F12:
            self.menu_open = not self.menu_open
            if self.menu_open:
                self._release_all_keys()
            return
        if (not self.menu_open and e.type == pygame.MOUSEBUTTONDOWN and e.button == 1
                and self.menu_button.collidepoint(e.pos)):
            self.menu_open = True
            self._release_all_keys()
            return
        if not self.menu_open and e.type == pygame.MOUSEBUTTONUP and self.menu_button.collidepoint(e.pos):
            return
        if self.menu_open:
            if e.type == pygame.MOUSEBUTTONDOWN and e.button == 1:
                if not self.click_buttons(e.pos):
                    self.menu_open = False
            elif e.type == pygame.KEYDOWN and e.key == pygame.K_ESCAPE:
                self.menu_open = False
            return
        self.forward_input(e)

    def handle_code(self, e) -> None:
        if e.type == pygame.TEXTINPUT:
            for ch in e.text:
                if ch.isdigit() and len(self.code_text) < 6:
                    self.code_text += ch
            if len(self.code_text) == 6:
                self.session.submit_code(self.code_text)
        elif e.type == pygame.KEYDOWN:
            if e.key == pygame.K_BACKSPACE:
                self.code_text = self.code_text[:-1]
            elif e.key == pygame.K_ESCAPE:
                self.disconnect()
        elif e.type == pygame.MOUSEBUTTONDOWN and e.button == 1:
            self.click_buttons(e.pos)

    # ------------------------------------------------------------------ input forwarding
    def norm(self, pos) -> tuple[float, float] | None:
        r = self.video_rect
        if r.width <= 0 or r.height <= 0:
            return None
        x = (pos[0] - r.x) / r.width
        y = (pos[1] - r.y) / r.height
        return min(1.0, max(0.0, x)), min(1.0, max(0.0, y))

    def forward_input(self, e) -> None:
        s = self.session
        if e.type == pygame.MOUSEMOTION:
            p = self.norm(e.pos)
            if p:
                s.send_input({"pointerMove": {"x": p[0], "y": p[1]}})
        elif e.type in (pygame.MOUSEBUTTONDOWN, pygame.MOUSEBUTTONUP) and e.button in (1, 2, 3):
            p = self.norm(e.pos)
            if not p:
                return
            button = {1: "left", 2: "middle", 3: "right"}[e.button]
            down = e.type == pygame.MOUSEBUTTONDOWN
            count = 1
            if button == "left":
                t0, x0, y0, c0 = self.last_click
                now = time.monotonic()
                if down:
                    near = abs(e.pos[0] - x0) < 6 and abs(e.pos[1] - y0) < 6
                    count = c0 + 1 if (now - t0 < 0.4 and near) else 1
                    self.last_click = (now, e.pos[0], e.pos[1], count)
                else:
                    count = c0
            s.send_input({"pointerButton": {"x": p[0], "y": p[1], "button": button, "down": down,
                                            "clickCount": max(1, count)}})
        elif e.type == pygame.MOUSEWHEEL:
            p = self.norm(pygame.mouse.get_pos()) or (0.5, 0.5)
            dx = float(getattr(e, "precise_x", e.x)) * 0.04
            dy = -float(getattr(e, "precise_y", e.y)) * 0.04
            if getattr(e, "flipped", False):
                dx, dy = -dx, -dy
            s.send_input({"scroll": {"x": p[0], "y": p[1], "dx": dx, "dy": dy}})
        elif e.type == pygame.TEXTINPUT:
            if e.text:
                s.send_input({"text": {"_0": e.text}})
        elif e.type == pygame.KEYDOWN:
            mods = pygame.key.get_mods()
            ctrl, alt = bool(mods & pygame.KMOD_CTRL), bool(mods & pygame.KMOD_ALT)
            gui, shift = bool(mods & pygame.KMOD_GUI), bool(mods & pygame.KMOD_SHIFT)
            if wants_text(e.scancode, e.unicode, ctrl, alt, gui):
                return
            cac = self.ctrl_as_command()
            code = mac_code(e.scancode, cac)
            if code is None:
                return
            m = modifiers(ctrl, shift, alt, gui, cac)
            self.pressed[e.scancode] = code
            s.send_input({"key": {"code": code, "down": True, "modifiers": m}})
        elif e.type == pygame.KEYUP:
            code = self.pressed.pop(e.scancode, None)
            if code is None:
                return
            mods = pygame.key.get_mods()
            m = modifiers(bool(mods & pygame.KMOD_CTRL), bool(mods & pygame.KMOD_SHIFT),
                          bool(mods & pygame.KMOD_ALT), bool(mods & pygame.KMOD_GUI), self.ctrl_as_command())
            s.send_input({"key": {"code": code, "down": False, "modifiers": m}})

    def _release_all_keys(self) -> None:
        if self.session and self.session.state == Session.STREAMING:
            for code in self.pressed.values():
                self.session.send_input({"key": {"code": code, "down": False, "modifiers": 0}})
        self.pressed.clear()

    # ------------------------------------------------------------------ drawing
    def draw(self) -> None:
        self.buttons = []
        if self.mode == "home":
            self.draw_home()
            return
        s = self.session
        if s is None:
            return
        if s.state == Session.STREAMING:
            self.draw_video()
            if self.show_stats and not self.menu_open:
                self.draw_stats()
            if not self.menu_open:
                self.draw_menu_button()
            if self.menu_open:
                self.draw_menu()
            elif time.monotonic() < self.chip_until:
                self.draw_chip(self.chip_text)
            if s.locked:
                self.draw_chip(self.t("locked"), top=False)
        else:
            self.sky()
            if s.state == Session.NEEDS_CODE:
                self.draw_code()
            elif s.state in (Session.FAILED, Session.CLOSED):
                self.draw_failed()
            else:
                w, h = self.screen.get_size()
                self.text(self.t("connecting", name=s.target.name), 22, INK, (w // 2, h // 2 - 10), center=True)
                self.text(self.t("esc_cancel"), 16, SOFT, (w // 2, h // 2 + 26), center=True)

    def card(self, rect: pygame.Rect, color=CARD, radius=16) -> None:
        shadow = rect.move(0, 3)
        pygame.draw.rect(self.screen, (200, 205, 220), shadow, border_radius=radius)
        pygame.draw.rect(self.screen, color, rect, border_radius=radius)

    def pill(self, rect: pygame.Rect, label: str, action, dark=True) -> None:
        pygame.draw.rect(self.screen, INK if dark else WHITE, rect, border_radius=rect.height // 2)
        if not dark:
            pygame.draw.rect(self.screen, LINE, rect, width=1, border_radius=rect.height // 2)
        self.text(label, 16, WHITE if dark else INK, rect.center, center=True, bold=True)
        self.buttons.append(Button(rect, action, label))

    def draw_home(self) -> None:
        self.sky()
        w, h = self.screen.get_size()
        x0 = max(32, (w - 760) // 2)
        cw = min(760, w - 64)
        self.text("Atalaya", 44, INK, (x0, 40), bold=True)
        self.text(self.t("tagline"), 18, (46, 56, 88), (x0, 100))

        y = 150
        self.text(self.t("on_network"), 16, (46, 56, 88), (x0, y), bold=True)
        y += 30
        rows: list[tuple[str, str, int, bool]] = []
        seen = set()
        for f in self.discovery.hosts():
            rows.append((f.name, f.address, f.port, True))
            seen.add((f.address, f.port))
        saved = [h for h in self.store.saved_hosts() if (h.address, h.port) not in seen]
        if not rows:
            self.card(pygame.Rect(x0, y, cw, 64))
            self.text(self.t("searching"), 16, SOFT, (x0 + 20, y + 22))
            y += 80
        for name, addr, port, live in rows[:5]:
            y = self.host_row(x0, y, cw, name, addr, port, live)
        if saved:
            self.text(self.t("added_by_address"), 16, (46, 56, 88), (x0, y + 6), bold=True)
            y += 36
            for hs in saved[:4]:
                y = self.host_row(x0, y, cw, hs.name, hs.address, hs.port, False, removable=True)

        # add by address
        y += 10
        self.text(self.t("add_by_address"), 16, (46, 56, 88), (x0, y), bold=True)
        y += 28
        field = pygame.Rect(x0, y, cw - 150, 46)
        pygame.draw.rect(self.screen, WHITE, field, border_radius=12)
        pygame.draw.rect(self.screen, LANTERN if self.address_focus else LINE, field, width=2, border_radius=12)
        shown = self.address_text or self.t("address_placeholder")
        color = INK if self.address_text else (150, 156, 175)
        self.text(shown + ("|" if self.address_focus and int(time.monotonic() * 2) % 2 == 0 else ""), 18, color,
                  (field.x + 14, field.y + 11))
        self.buttons.append(Button(field, self.focus_address))
        self.pill(pygame.Rect(field.right + 12, y, 138, 46), self.t("connect"), self.connect_typed)
        y += 56
        if self.notice:
            self.text(self.notice, 16, (190, 60, 50), (x0, y))
            y += 26
        self.text(self.t("address_hint"), 14, (60, 70, 100), (x0, y))
        self.text(f"Atalaya Viewer {__version__} · F11 {self.t('fullscreen').lower()} · F12 {self.t('menu').lower()}",
                  14, (60, 70, 100), (x0, h - 30))
        self.pill(pygame.Rect(w - 250, 28, 104, 38), self.t("info"), lambda: self.open_panel("info"), dark=False)
        self.pill(pygame.Rect(w - 136, 28, 112, 38), self.t("options"), lambda: self.open_panel("options"), dark=False)
        if self.panel == "options":
            self.draw_options()
        elif self.panel == "info":
            self.draw_info()

    def focus_address(self) -> None:
        self.address_focus = True
        self.notice = ""

    def toggle_language(self) -> None:
        self.lang = "en" if self.lang == "es" else "es"
        self.store.set_setting("language", self.lang)

    def host_row(self, x, y, w, name, addr, port, live, removable=False) -> int:
        r = pygame.Rect(x, y, w, 64)
        self.card(r)
        icon = pygame.Rect(x + 14, y + 12, 40, 40)
        pygame.draw.rect(self.screen, INK, icon, border_radius=10)
        self.text((name[:1] or "?").upper(), 18, WHITE, icon.center, center=True, bold=True)
        self.text(name[:48], 18, INK, (x + 68, y + 10), bold=True)
        sub = f"{addr}:{port}" if port != 47700 else addr
        self.text(sub, 14, SOFT, (x + 68, y + 36))
        if live:
            pygame.draw.circle(self.screen, OK_GREEN, (x + w - 150, y + 32), 5)
        self.pill(pygame.Rect(x + w - 126, y + 13, 110, 38), self.t("connect"),
                  lambda n=name, a=addr, p=port, l=live: self.connect(n, a, p, save=not l))
        if removable:
            rr = pygame.Rect(x + w - 176, y + 20, 24, 24)
            self.text("×", 22, SOFT, rr.center, center=True)
            self.buttons.append(Button(rr, lambda a=addr, p=port: self.store.remove_host(a, p)))
        return y + 76

    def draw_code(self) -> None:
        w, h = self.screen.get_size()
        s = self.session
        self.text(self.t("type_code", name=s.host_name), 22, INK, (w // 2, h // 2 - 90), center=True, bold=True)
        self.text(self.t("code_hint"), 16, (46, 56, 88), (w // 2, h // 2 - 56), center=True)
        bw, gap = 56, 10
        total = bw * 6 + gap * 5 + 16
        x = w // 2 - total // 2
        for i in range(6):
            if i == 3:
                x += 16
            r = pygame.Rect(x, h // 2 - 20, bw, 70)
            pygame.draw.rect(self.screen, WHITE, r, border_radius=12)
            pygame.draw.rect(self.screen, LANTERN if i == len(self.code_text) else LINE, r, width=2, border_radius=12)
            if i < len(self.code_text):
                self.text(self.code_text[i], 30, INK, r.center, center=True, bold=True)
            x += bw + gap
        self.pill(pygame.Rect(w // 2 - 60, h // 2 + 80, 120, 42), self.t("cancel"), self.disconnect, dark=False)

    def draw_failed(self) -> None:
        w, h = self.screen.get_size()
        s = self.session
        msg = self.t("err_" + s.error) if self.t("err_" + s.error) != "err_" + s.error else s.error or self.t("err_closed")
        self.text(self.t("couldnt_connect", name=s.target.name), 22, INK, (w // 2, h // 2 - 60), center=True, bold=True)
        lines = wrap(msg, self.fonts[16], min(640, w - 80))
        for i, line in enumerate(lines):
            self.text(line, 16, (46, 56, 88), (w // 2, h // 2 - 20 + i * 24), center=True)
        y = h // 2 + 20 + len(lines) * 24
        self.pill(pygame.Rect(w // 2 - 130, y, 120, 42), self.t("back"), self.disconnect, dark=False)
        target = s.target
        self.pill(pygame.Rect(w // 2 + 10, y, 120, 42), self.t("retry"),
                  lambda: (self.disconnect(), self.connect(target.name, target.address, target.port, save=False)))
        if s.error == "key-changed" and s.host_id:
            def forget():
                self.store.forget_pin(s.host_id)
                self.disconnect()
                self.connect(target.name, target.address, target.port, save=False)
            self.pill(pygame.Rect(w // 2 - 150, y + 56, 300, 42), self.t("forget_and_pair"), forget)

    def draw_video(self) -> None:
        s = self.session
        w, h = self.screen.get_size()
        self.screen.fill((0, 0, 0))
        frame, seq = s.latest_frame()
        if frame is None:
            self.text(self.t("waiting_video"), 18, (200, 205, 220), (w // 2, h // 2), center=True)
            return
        fw, fh = frame.width, frame.height
        scale = min(w / fw, h / fh)
        vw, vh = max(1, int(fw * scale)), max(1, int(fh * scale))
        self.video_rect = pygame.Rect((w - vw) // 2, (h - vh) // 2, vw, vh)
        if seq != self.video_seq or self.video_surface is None or self.video_surface.get_size() != (vw, vh):
            rgb = frame.reformat(width=vw, height=vh, format="rgb24")
            plane = rgb.planes[0]
            self._video_bytes = bytes(plane)
            self.video_surface = pygame.image.frombuffer(self._video_bytes, (vw, vh), "RGB", plane.line_size)
            self.video_seq = seq
            if seq <= 2:
                self.chip(self.t("connected", name=s.host_name), 5)
        self.screen.blit(self.video_surface, self.video_rect.topleft)

    def draw_chip(self, text: str, top=True) -> None:
        w, h = self.screen.get_size()
        f = self.fonts[16]
        img = f.render(text, True, WHITE)
        r = img.get_rect()
        box = r.inflate(28, 16)
        box.midtop = (w // 2, 16) if top else (w // 2, h - box.height - 16)
        surf = pygame.Surface(box.size, pygame.SRCALPHA)
        pygame.draw.rect(surf, (16, 22, 42, 210), surf.get_rect(), border_radius=box.height // 2)
        self.screen.blit(surf, box)
        r.center = box.center
        self.screen.blit(img, r)

    def open_panel(self, name: str) -> None:
        self.panel = name
        self.confirm_forget = False
        self.address_focus = False

    def modal(self, width: int, height: int) -> pygame.Rect:
        w, h = self.screen.get_size()
        shade = pygame.Surface((w, h), pygame.SRCALPHA)
        shade.fill((10, 14, 30, 140))
        self.screen.blit(shade, (0, 0))
        panel = pygame.Rect(0, 0, min(width, w - 32), min(height, h - 32))
        panel.center = (w // 2, h // 2)
        pygame.draw.rect(self.screen, (245, 246, 250), panel, border_radius=20)
        close = pygame.Rect(panel.right - 44, panel.y + 14, 30, 30)
        self.text("×", 30, SOFT, close.center, center=True)
        self.buttons.append(Button(panel, lambda: None))          # clicks inside don't close it
        self.buttons.append(Button(close, self.close_overlays))
        return panel

    def close_overlays(self) -> None:
        self.panel = None
        self.menu_open = False

    def option_row(self, panel: pygame.Rect, y: int, label: str, value: str, action, hint: str = "") -> int:
        r = pygame.Rect(panel.x + 20, y, panel.width - 40, 50 if not hint else 64)
        pygame.draw.rect(self.screen, WHITE, r, border_radius=12)
        pygame.draw.rect(self.screen, LINE, r, width=1, border_radius=12)
        self.text(label, 16, INK, (r.x + 16, r.y + (15 if not hint else 10)), bold=True)
        if hint:
            self.text(hint, 14, SOFT, (r.x + 16, r.y + 36))
        if value:
            f = self.fonts[14]
            vw = max(70, f.size(value)[0] + 28)
            vr = pygame.Rect(r.right - vw - 12, r.centery - 15, vw, 30)
            pygame.draw.rect(self.screen, (236, 238, 244), vr, border_radius=15)
            self.text(value, 14, INK, vr.center, center=True, bold=True)
        self.buttons.append(Button(r, action))
        return r.bottom + 8

    def ctrl_mode_label(self) -> str:
        if self.ctrl_as_cmd_override is None:
            return self.t("auto")
        return self.t("yes") if self.ctrl_as_cmd_override else self.t("no")

    def cycle_ctrl_mode(self) -> None:
        self._release_all_keys()
        order = [None, True, False]
        self.ctrl_as_cmd_override = order[(order.index(self.ctrl_as_cmd_override) + 1) % 3]
        self.store.set_setting("ctrl_as_command", self.ctrl_as_cmd_override)

    def toggle_setting(self, attr: str, key: str) -> None:
        setattr(self, attr, not getattr(self, attr))
        self.store.set_setting(key, getattr(self, attr))

    def forget_all(self) -> None:
        if not self.confirm_forget:
            self.confirm_forget = True
            return
        self.store.forget_all_pins()
        self.confirm_forget = False
        self.notice = self.t("forgot_all")
        self.panel = None

    def draw_options(self) -> None:
        panel = self.modal(560, 470)
        self.text(self.t("options"), 22, INK, (panel.x + 24, panel.y + 20), bold=True)
        y = panel.y + 66
        y = self.option_row(panel, y, self.t("language"), "Español" if self.lang == "es" else "English", self.toggle_language)
        y = self.option_row(panel, y, self.t("sound_label"), self.t("yes") if self.sound_on else self.t("no"), self.toggle_sound)
        y = self.option_row(panel, y, self.t("ctrl_label"), self.ctrl_mode_label(), self.cycle_ctrl_mode,
                            hint=self.t("ctrl_hint"))
        y = self.option_row(panel, y, self.t("start_fullscreen"), self.t("yes") if self.start_fullscreen else self.t("no"),
                            lambda: self.toggle_setting("start_fullscreen", "start_fullscreen"))
        y = self.option_row(panel, y, self.t("show_stats"), self.t("yes") if self.show_stats else self.t("no"),
                            lambda: self.toggle_setting("show_stats", "show_stats"))
        y = self.option_row(panel, y, self.t("forget_all"), self.t("confirm") if self.confirm_forget else "",
                            self.forget_all, hint=self.t("forget_all_hint"))
        self.text(self.t("settings_saved"), 14, SOFT, (panel.x + 24, panel.bottom - 34))

    def draw_info(self) -> None:
        panel = self.modal(620, 540)
        x = panel.x + 24
        self.text("Atalaya Viewer", 22, INK, (x, panel.y + 20), bold=True)
        self.text(self.t("version", v=__version__), 14, SOFT, (x, panel.y + 52))
        y = panel.y + 84
        for i, step in enumerate((self.t("step1"), self.t("step2"), self.t("step3")), 1):
            badge = pygame.Rect(x, y, 26, 26)
            pygame.draw.circle(self.screen, INK, badge.center, 13)
            self.text(str(i), 14, WHITE, badge.center, center=True, bold=True)
            lines = wrap(step, self.fonts[16], panel.width - 100)
            for j, line in enumerate(lines):
                self.text(line, 16, INK, (x + 40, y + 3 + j * 22))
            y += max(34, 22 * len(lines) + 12)
        y += 6
        self.text(self.t("shortcuts"), 16, INK, (x, y), bold=True)
        y += 28
        for key, what in (("F11", self.t("fullscreen")), ("F12", self.t("menu_shortcut")), ("F1", self.t("info_shortcut")),
                          ("Ctrl", self.t("ctrl_short"))):
            kr = pygame.Rect(x, y, 56, 26)
            pygame.draw.rect(self.screen, WHITE, kr, border_radius=6)
            pygame.draw.rect(self.screen, LINE, kr, width=1, border_radius=6)
            self.text(key, 14, INK, kr.center, center=True, bold=True)
            self.text(what, 14, (46, 56, 88), (x + 68, y + 5))
            y += 32
        y += 6
        for line in wrap(self.t("privacy_line"), self.fonts[14], panel.width - 48):
            self.text(line, 14, SOFT, (x, y))
            y += 20
        by = panel.bottom - 60
        self.pill(pygame.Rect(x, by, 150, 40), self.t("website"),
                  lambda: webbrowser.open("https://atalaya.houseofmoy.us" + ("/?lang=es" if self.lang == "es" else "")))
        self.pill(pygame.Rect(x + 160, by, 190, 40), self.t("report_problem"),
                  lambda: webbrowser.open("https://github.com/moy418/atalaya-os/issues"), dark=False)
        self.pill(pygame.Rect(x + 360, by, 110, 40), "GitHub",
                  lambda: webbrowser.open("https://github.com/moy418/atalaya-os"), dark=False)

    def draw_menu_button(self) -> None:
        w, _ = self.screen.get_size()
        self.menu_button = pygame.Rect(w - 54, 12, 40, 40)
        near = self.menu_button.inflate(120, 80).collidepoint(pygame.mouse.get_pos())
        surf = pygame.Surface(self.menu_button.size, pygame.SRCALPHA)
        pygame.draw.circle(surf, (16, 22, 42, 220 if near else 110), (20, 20), 20)
        for dy in (-6, 0, 6):
            pygame.draw.line(surf, (255, 255, 255, 255 if near else 170), (12, 20 + dy), (28, 20 + dy), 2)
        self.screen.blit(surf, self.menu_button)

    def draw_stats(self) -> None:
        s = self.session
        f, _ = s.latest_frame()
        parts = [f"{s.fps:.0f} fps"]
        if s.rtt_ms is not None:
            parts.append(f"{s.rtt_ms:.0f} ms")
        if f is not None:
            parts.append(f"{f.width}×{f.height}")
        img = self.fonts[14].render("  ·  ".join(parts), True, WHITE)
        box = img.get_rect().inflate(20, 10)
        box.topleft = (12, 12)
        surf = pygame.Surface(box.size, pygame.SRCALPHA)
        pygame.draw.rect(surf, (16, 22, 42, 170), surf.get_rect(), border_radius=box.height // 2)
        self.screen.blit(surf, box)
        self.screen.blit(img, img.get_rect(center=box.center))

    def draw_menu(self) -> None:
        s = self.session
        panel = self.modal(560, 456)
        x = panel.x + 24
        self.text(s.host_name[:40], 22, INK, (x, panel.y + 20), bold=True)
        f, _ = s.latest_frame()
        info = [f"{s.target.address}:{s.target.port}", f"{s.fps:.0f} fps"]
        if s.rtt_ms is not None:
            info.append(f"{s.rtt_ms:.0f} ms")
        if f is not None:
            info.append(f"{f.width}×{f.height}")
        info.append(self.t("encrypted"))
        self.text("  ·  ".join(info), 14, SOFT, (x, panel.y + 52))
        y = panel.y + 84
        y = self.option_row(panel, y, self.t("fullscreen"), "F11", self.toggle_fullscreen)
        y = self.option_row(panel, y, self.t("sound_label"), self.t("yes") if self.sound_on else self.t("no"), self.toggle_sound)
        y = self.option_row(panel, y, self.t("ctrl_label"), self.t("yes") if self.ctrl_as_command() else self.t("no"),
                            self.toggle_ctrl_cmd, hint=self.t("ctrl_hint"))
        y = self.option_row(panel, y, self.t("show_stats"), self.t("yes") if self.show_stats else self.t("no"),
                            lambda: self.toggle_setting("show_stats", "show_stats"))
        y = self.option_row(panel, y, self.t("back_to_remote"), "F12", lambda: setattr(self, "menu_open", False))
        r = pygame.Rect(panel.x + 20, y + 4, panel.width - 40, 48)
        pygame.draw.rect(self.screen, (190, 60, 50), r, border_radius=12)
        self.text(self.t("disconnect"), 16, WHITE, r.center, center=True, bold=True)
        self.buttons.append(Button(r, self.disconnect))

    def toggle_ctrl_cmd(self) -> None:
        self._release_all_keys()
        self.ctrl_as_cmd_override = not self.ctrl_as_command()
        self.store.set_setting("ctrl_as_command", self.ctrl_as_cmd_override)

    def toggle_sound(self) -> None:
        self.sound_on = not self.sound_on
        self.store.set_setting("sound", self.sound_on)
        if self.session:
            self.session.send_audio_enabled(self.sound_on and self.audio_ok)
        if not self.sound_on and self.audio_ok:
            pygame.mixer.stop()
            self.audio_buf.clear()


def wrap(text: str, font: pygame.font.Font, width: int) -> list[str]:
    words, lines, cur = text.split(), [], ""
    for wd in words:
        trial = (cur + " " + wd).strip()
        if font.size(trial)[0] <= width:
            cur = trial
        else:
            if cur:
                lines.append(cur)
            cur = wd
    if cur:
        lines.append(cur)
    return lines or [""]
