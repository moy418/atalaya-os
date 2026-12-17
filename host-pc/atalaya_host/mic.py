"""Micrófono del visor -> micrófono virtual de PipeWire ("Micrófono de Atalaya").

El visor manda su micrófono como MIC_AUDIO (Opus 48 kHz mono, cuadros de 20 ms). Aquí se decodifica y se toca
dentro de un nodo virtual de PipeWire de clase Audio/Source/Virtual, que las apps ven como un micrófono más.

- El nodo se crea una vez con pw-cli (object.linger: sobrevive al host; desaparece al reiniciar PipeWire,
  y el host lo vuelve a crear al ofrecer el micrófono).
- El sonido entra con pw-cat SIN autoconexión y se enlaza a mano con pw-link solo a atalaya_mic: así nunca
  puede salir por las bocinas.
- Se abre con el primer paquete y se cierra a los 2 s sin paquetes.
- Mientras el visor habla, "Micrófono de Atalaya" es el micrófono predeterminado (las apps que abran el
  micrófono lo usan sin elegirlo); al cerrarse se regresa el que estaba. El anterior se guarda en un archivo,
  así que si el host se cae a medio uso, al volver lo regresa.
"""
from __future__ import annotations

import fcntl
import logging
import os
import shutil
import subprocess
import threading
import time
from pathlib import Path
from typing import Optional

from .audio import AudioPacket, OpusDecoder, opus_available

log = logging.getLogger(__name__)

SOURCE_NAME = "atalaya_mic"
SOURCE_DESCRIPTION = "Micrófono de Atalaya"
FEED_NAME = "atalaya-mic-feed"
SAMPLE_RATE = 48000
FRAME_SAMPLES = 960
IDLE_SECONDS = 2.0
PREV_FILE = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state")) / "atalaya-os/mic-default-previo"

_NODE_PROPS = (
    "{ factory.name=support.null-audio-sink node.name=%s node.description=\"%s\" "
    "media.class=Audio/Source/Virtual audio.position=[ MONO ] audio.rate=%d "
    "object.linger=true monitor.channel-volumes=true }" % (SOURCE_NAME, SOURCE_DESCRIPTION, SAMPLE_RATE)
)


def _run(args: list[str], timeout: float = 3.0) -> subprocess.CompletedProcess:
    return subprocess.run(args, capture_output=True, text=True, timeout=timeout)


class MicSink:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._proc: Optional[subprocess.Popen] = None
        self._decoder: Optional[OpusDecoder] = None
        self._linked = False
        self._last_packet = 0.0
        self._checked_at = 0.0
        self._available = False

    # MARK: disponibilidad

    @staticmethod
    def _tools() -> bool:
        return all(shutil.which(t) for t in ("pw-cli", "pw-cat", "pw-link", "pactl")) and opus_available()

    @staticmethod
    def _source_exists() -> bool:
        try:
            out = _run(["pactl", "list", "short", "sources"]).stdout
        except (OSError, subprocess.SubprocessError):
            return False
        return any(line.split("\t")[1:2] == [SOURCE_NAME] for line in out.splitlines())

    # MARK: micrófono predeterminado

    @staticmethod
    def _default_source() -> Optional[str]:
        try:
            out = _run(["pactl", "get-default-source"]).stdout.strip()
        except (OSError, subprocess.SubprocessError):
            return None
        return out or None

    def _make_default(self) -> None:
        cur = self._default_source()
        if cur and cur != SOURCE_NAME:
            try:
                PREV_FILE.parent.mkdir(parents=True, exist_ok=True)
                PREV_FILE.write_text(cur)
            except OSError:
                pass
        try:
            _run(["pactl", "set-default-source", SOURCE_NAME])
            log.info("[Mic] %s es el micrófono predeterminado mientras hablas", SOURCE_DESCRIPTION)
        except (OSError, subprocess.SubprocessError):
            pass

    @staticmethod
    def restore_default() -> None:
        """Regresa el micrófono que estaba, si el predeterminado sigue siendo el de Atalaya."""
        try:
            prev = PREV_FILE.read_text().strip()
        except OSError:
            return
        try:
            if MicSink._default_source() == SOURCE_NAME and prev:
                _run(["pactl", "set-default-source", prev])
                log.info("[Mic] micrófono predeterminado de vuelta: %s", prev)
            PREV_FILE.unlink(missing_ok=True)
        except (OSError, subprocess.SubprocessError):
            pass

    def available(self) -> bool:
        """El micrófono virtual existe (o se pudo crear). Se revisa a lo más cada 30 s."""
        now = time.monotonic()
        if now - self._checked_at < 30:
            return self._available
        self._checked_at = now
        if self._proc is None:
            self.restore_default()      # por si el host se cayó con el micrófono abierto
        if not self._tools():
            self._available = False
            return False
        if not self._source_exists():
            try:
                r = _run(["pw-cli", "create-node", "adapter", _NODE_PROPS])
                if r.returncode != 0:
                    log.warning("[Mic] no se pudo crear el micrófono virtual: %s", r.stderr.strip())
            except (OSError, subprocess.SubprocessError) as e:
                log.warning("[Mic] no se pudo crear el micrófono virtual: %s", e)
            time.sleep(0.3)
        self._available = self._source_exists()
        if self._available:
            log.info("[Mic] micrófono virtual listo: %s", SOURCE_DESCRIPTION)
        return self._available

    # MARK: sonido

    def feed(self, packet: AudioPacket) -> None:
        if not packet.payload:
            return
        with self._lock:
            self._last_packet = time.monotonic()
            if self._proc is None and not self._open():
                return
            if not self._linked:
                return          # mientras se enlaza, se tira: no se acumula retraso en el tubo
            try:
                pcm = self._decoder.decode(packet.payload)   # type: ignore[union-attr]
            except Exception as e:   # noqa: BLE001
                log.info("[Mic] cuadro inválido: %s", e)
                return
            try:
                os.write(self._proc.stdin.fileno(), pcm)     # type: ignore[union-attr]
            except BlockingIOError:
                pass            # pw-cat va atrasado: mejor tirar el cuadro que acumular retraso
            except (BrokenPipeError, OSError):
                log.info("[Mic] pw-cat se cerró")
                self._close_locked()

    def _open(self) -> bool:
        if not self.available():
            return False
        try:
            self._decoder = OpusDecoder(sample_rate=SAMPLE_RATE, channels=1, frame_samples=FRAME_SAMPLES)
            self._proc = subprocess.Popen(
                ["pw-cat", "--playback", "--raw", "--rate", str(SAMPLE_RATE), "--channels", "1",
                 "--channel-map", "mono", "--format", "s16", "--latency", "20ms",
                 "-P", "{ node.name=%s node.autoconnect=false node.dont-reconnect=true "
                       "media.role=Communication }" % FEED_NAME, "-"],
                stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except Exception as e:   # noqa: BLE001
            log.warning("[Mic] no se pudo abrir el micrófono: %s", e)
            self._decoder = None
            self._proc = None
            return False
        fd = self._proc.stdin.fileno()   # type: ignore[union-attr]
        fcntl.fcntl(fd, fcntl.F_SETFL, fcntl.fcntl(fd, fcntl.F_GETFL) | os.O_NONBLOCK)
        self._linked = False
        proc = self._proc
        threading.Thread(target=self._link_and_watch, args=(proc,), daemon=True, name="atalaya-mic").start()
        log.info("[Mic] el visor está hablando por %s", SOURCE_DESCRIPTION)
        return True

    def _link_and_watch(self, proc: subprocess.Popen) -> None:
        # El puerto de pw-cat aparece unos milisegundos después de arrancar.
        for _ in range(40):
            if proc.poll() is not None:
                return
            try:
                r = _run(["pw-link", "%s:output_MONO" % FEED_NAME, "%s:input_MONO" % SOURCE_NAME])
                if r.returncode == 0 or "exists" in r.stderr.lower():
                    with self._lock:
                        if self._proc is not proc:
                            return
                        self._linked = True
                    self._make_default()
                    break
            except (OSError, subprocess.SubprocessError):
                pass
            time.sleep(0.05)
        else:
            log.warning("[Mic] no se pudo enlazar con %s", SOURCE_NAME)
        while True:
            time.sleep(0.5)
            with self._lock:
                if self._proc is not proc:
                    return
                if time.monotonic() - self._last_packet > IDLE_SECONDS:
                    log.info("[Mic] micrófono cerrado (sin voz)")
                    self._close_locked()
                    return

    def close(self) -> None:
        with self._lock:
            self._close_locked()

    def _close_locked(self) -> None:
        proc, self._proc = self._proc, None
        if proc is not None:
            self.restore_default()
        self._linked = False
        if self._decoder is not None:
            self._decoder.close()
            self._decoder = None
        if proc is not None:
            try:
                proc.stdin.close()   # type: ignore[union-attr]
            except OSError:
                pass
            try:
                proc.terminate()
                proc.wait(timeout=1)
            except Exception:   # noqa: BLE001
                proc.kill()
