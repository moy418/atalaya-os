"""English and Spanish strings. The language follows the system; the home screen has a switch."""
from __future__ import annotations

import locale
import os
import sys

STRINGS = {
    "tagline": ("See and control your other computers.", "Ve y controla tus otras computadoras."),
    "on_network": ("On this network", "En esta red"),
    "searching": ("Looking for computers with Atalaya… (same Wi-Fi or network)",
                  "Buscando computadoras con Atalaya… (mismo Wi-Fi o red)"),
    "added_by_address": ("Added by address", "Agregadas por dirección"),
    "add_by_address": ("Add by address", "Agregar por dirección"),
    "address_placeholder": ("192.168.1.20, my-pc.local or 100.x.y.z:47710", "192.168.1.20, mi-pc.local o 100.x.y.z:47710"),
    "address_hint": ("Away from home, use the computer's Tailscale name or IP. Port 47700 unless you add :port.",
                     "Fuera de casa, usa el nombre o la IP de Tailscale de la computadora. Puerto 47700 si no agregas :puerto."),
    "bad_address": ("That doesn't look like an address. Try 192.168.1.20 or my-pc.local.",
                    "Eso no parece una dirección. Prueba 192.168.1.20 o mi-pc.local."),
    "connect": ("Connect", "Conectar"),
    "connecting": ("Connecting to {name}…", "Conectando con {name}…"),
    "esc_cancel": ("Esc to cancel", "Esc para cancelar"),
    "type_code": ("Type the code shown on {name}", "Escribe el código que muestra {name}"),
    "code_hint": ("Six digits, only the first time you connect this computer.",
                  "Seis dígitos, solo la primera vez que conectas esta computadora."),
    "cancel": ("Cancel", "Cancelar"),
    "back": ("Back", "Volver"),
    "retry": ("Retry", "Reintentar"),
    "couldnt_connect": ("Couldn't connect to {name}", "No se pudo conectar con {name}"),
    "forget_and_pair": ("Forget this computer and pair again", "Olvidar esta computadora y emparejar otra vez"),
    "err_connect": ("It didn't answer. Check that the Atalaya host is running on it, that you're on the same network "
                    "(or Tailscale), and the address and port.",
                    "No respondió. Revisa que el host de Atalaya esté corriendo, que estén en la misma red (o en "
                    "Tailscale), y la dirección y el puerto."),
    "err_timeout": ("The connection stopped answering.", "La conexión dejó de responder."),
    "err_closed": ("The computer closed the connection.", "La computadora cerró la conexión."),
    "err_signature": ("The computer's identity couldn't be verified.", "No se pudo verificar la identidad de la computadora."),
    "err_key-changed": ("This computer's identity changed since you paired with it. If you reinstalled Atalaya on it, "
                        "forget it and pair again; if not, don't connect.",
                        "La identidad de esta computadora cambió desde que la emparejaste. Si reinstalaste Atalaya en "
                        "ella, olvídala y emparéjala otra vez; si no, no te conectes."),
    "err_protocol": ("The computer speaks a different Atalaya version. Update both.",
                     "La computadora usa otra versión de Atalaya. Actualiza las dos."),
    "waiting_video": ("Waiting for the picture…", "Esperando la imagen…"),
    "connected": ("Connected to {name} · F12 for the menu", "Conectado a {name} · F12 para el menú"),
    "locked": ("The computer is locked: type its password to unlock it", "La computadora está bloqueada: escribe su contraseña"),
    "fullscreen": ("Full screen", "Pantalla completa"),
    "menu": ("Menu", "Menú"),
    "ctrl_cmd_on": ("Ctrl works as Cmd (for a Mac): on", "Ctrl funciona como Cmd (para Mac): sí"),
    "ctrl_cmd_off": ("Ctrl works as Cmd (for a Mac): off", "Ctrl funciona como Cmd (para Mac): no"),
    "sound_on": ("Sound: on", "Sonido: sí"),
    "sound_off": ("Sound: off", "Sonido: no"),
    "back_to_remote": ("Back to the computer", "Volver a la computadora"),
    "disconnect": ("Disconnect", "Desconectar"),
    "info": ("Info", "Info"),
    "options": ("Options", "Opciones"),
    "auto": ("Auto", "Auto"),
    "yes": ("On", "Sí"),
    "no": ("Off", "No"),
    "confirm": ("Click again", "Otro clic"),
    "language": ("Language", "Idioma"),
    "sound_label": ("Sound from the other computer", "Sonido de la otra computadora"),
    "ctrl_label": ("Ctrl works as Cmd", "Ctrl funciona como Cmd"),
    "ctrl_hint": ("Controlling a Mac from a PC: Ctrl+C copies", "Al controlar una Mac desde una PC: Ctrl+C copia"),
    "start_fullscreen": ("Open sessions in full screen", "Abrir las sesiones en pantalla completa"),
    "show_stats": ("Show connection info", "Mostrar datos de la conexión"),
    "forget_all": ("Forget paired computers", "Olvidar computadoras emparejadas"),
    "forget_all_hint": ("They'll ask for the 6-digit code again.", "Te volverán a pedir el código de 6 dígitos."),
    "forgot_all": ("Done: every computer will ask for its code again.", "Listo: cada computadora te pedirá su código otra vez."),
    "settings_saved": ("Changes are saved automatically.", "Los cambios se guardan solos."),
    "version": ("Version {v} · public beta · open source (MIT)", "Versión {v} · beta pública · código abierto (MIT)"),
    "step1": ("Install the Atalaya host on the computer you want to reach (Mac, Linux or Windows).",
              "Instala el host de Atalaya en la computadora a la que quieres llegar (Mac, Linux o Windows)."),
    "step2": ("Pick it from the list (same network) or add it by address, then Connect.",
              "Elígela de la lista (misma red) o agrégala por dirección, y dale Conectar."),
    "step3": ("The first time, type the 6-digit code it shows. After that it just connects.",
              "La primera vez, escribe el código de 6 dígitos que muestra. Después se conecta sola."),
    "shortcuts": ("Shortcuts", "Atajos"),
    "menu_shortcut": ("Menu during a session (or the ≡ button, top right)", "Menú durante la sesión (o el botón ≡, arriba a la derecha)"),
    "info_shortcut": ("This information", "Esta información"),
    "ctrl_short": ("Works as Cmd when you control a Mac (change it in Options)", "Funciona como Cmd al controlar una Mac (se cambia en Opciones)"),
    "privacy_line": ("Your screen, keys and sound travel only between your own devices, encrypted. No accounts, no servers.",
                     "Tu pantalla, tus teclas y tu sonido viajan solo entre tus aparatos, cifrados. Sin cuentas ni servidores."),
    "website": ("Website", "Página web"),
    "report_problem": ("Report a problem", "Reportar un problema"),
    "encrypted": ("encrypted", "cifrado"),
}


def tr(lang: str, key: str, **kw) -> str:
    pair = STRINGS.get(key)
    if pair is None:
        return key
    s = pair[1] if lang == "es" else pair[0]
    return s.format(**kw) if kw else s


def detect_language() -> str:
    for var in ("LANGUAGE", "LC_ALL", "LC_MESSAGES", "LANG"):
        v = os.environ.get(var, "")
        if v:
            return "es" if v.lower().startswith("es") else "en"
    if sys.platform == "win32":
        try:
            import ctypes
            return "es" if (ctypes.windll.kernel32.GetUserDefaultUILanguage() & 0x3FF) == 0x0A else "en"
        except Exception:  # noqa: BLE001
            pass
    if sys.platform == "darwin":
        try:
            import subprocess
            out = subprocess.run(["defaults", "read", "-g", "AppleLanguages"], capture_output=True, text=True,
                                 timeout=2).stdout
            first = out.replace("(", "").replace('"', "").split(",")[0].strip().lower()
            return "es" if first.startswith("es") else "en"
        except Exception:  # noqa: BLE001
            pass
    try:
        loc = locale.getlocale()[0] or ""
    except ValueError:
        loc = ""
    return "es" if loc.lower().startswith("es") else "en"
