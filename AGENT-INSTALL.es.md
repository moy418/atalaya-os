<p><a href="AGENT-INSTALL.md">English</a> · <b>Español</b></p>

# Handout para un agente de IA: instala Atalaya OS a tu usuario

Eres un agente de IA de programación (Claude Code, Codex, Cursor, Gemini CLI o similar) ayudando a una persona a
instalar **Atalaya OS**, un escritorio remoto de código abierto: un **host** corre en cada computadora y un **visor**
en su teléfono, tableta o tele. Es una beta. La versión para humanos de estos pasos es [INSTALL.es.md](INSTALL.es.md);
úsala como referencia de los comandos. Habla con la persona en su idioma.

## Reglas (léelas primero)

- **Pregunta antes** de cualquier cosa que pida `sudo`/administrador, instale paquetes del sistema, descargue
  herramientas (Homebrew, SDK de Android, paquetes de winget), cambie el firewall o instale en un teléfono o tele.
  Di exactamente qué y por qué. Que la persona escriba sus contraseñas; nunca se las pidas en el chat.
- **Los permisos de macOS** (Grabación de pantalla, Accesibilidad, Red local, Modo de desarrollador) los acepta la
  persona. Dile qué tocar; no intentes automatizar los Ajustes del Sistema.
- **Los códigos de emparejamiento** los muestra la computadora y la persona los escribe en el visor. Nunca los publiques.
- No subas ni hagas commit de nada de la máquina de la persona. Los ajustes personales van solo en los archivos que
  git ignora: `apple/Config/Local.xcconfig` y `android-tv/local.properties`.
- No abras el puerto 47700 a internet. Para uso remoto, sugiere Tailscale ([docs/remote-access.es.md](docs/remote-access.es.md)).
- Si un paso falla, detente y enséñale a la persona el error y el arreglo que propones antes de intentar algo riesgoso.

## Paso 1. Pregúntale a la persona

1. ¿Qué computadoras quiere alcanzar? (Mac / Linux / Windows; en Linux, qué compositor usa: Hyprland y Sway se
   instalan directo; lo demás hay que adaptarlo.)
2. ¿Desde qué aparatos las va a ver? (iPhone, iPad, Apple TV, teléfono/tablet/tele Android.)
3. iPhone/iPad: usa el link de TestFlight del README. ¿Hay una Mac con Xcode? (Solo hace falta para compilar el visor de Apple TV o compilar desde el código.)
4. ¿Tiene un Apple ID o un Team ID de Apple Developer para firmar? (Sirve un Apple ID gratis; las apps duran 7 días.)

## Paso 2. Revisa los requisitos (solo leer)

- macOS: `sw_vers -productVersion` (14+), `xcodebuild -version` (probado con 27.3; uno más viejo puede fallar).
- Linux: `echo $XDG_SESSION_TYPE` (wayland), `echo $HYPRLAND_INSTANCE_SIGNATURE $SWAYSOCK` (alguno no vacío), `nvidia-smi` (opcional: sin NVIDIA, video por software),
  `python3 --version` (3.10+), `pkg-config --exists libavcodec && echo ok`.
- Android: `java -version` (17+), la ruta de un SDK de Android, `adb version`.
- Dile a la persona qué falta y pide permiso antes de instalarlo.

## Paso 2b. Si cuadra, usa las descargas

Si el equipo de la persona está en la columna "Instalar directo" del README y en
[Releases](https://github.com/moy418/atalaya-os/releases) hay archivo para él (DMG de Mac, zip de Windows, tarball de
Linux, APK de Android), úsalo en lugar de compilar. iPhone y iPad: TestFlight (link en el README). Compila desde el código el de
Apple TV y todo lo que adaptes.

## Paso 3. Baja el código

```bash
git clone https://github.com/moy418/atalaya-os.git && cd atalaya-os
scripts/check-vectors.sh          # revisión rápida: dice "the three copies match"
```

## Paso 4. Compila e instala lo que eligió

**Host de Mac y visores de Apple** (en la Mac):

```bash
cd apple
cp Config/Local.xcconfig.example Config/Local.xcconfig   # luego pon DEVELOPMENT_TEAM y ATALAYA_BUNDLE_PREFIX
(cd Packages/AtalayaKit && swift test)                   # pruebas del protocolo, deben pasar
xcodebuild -project Atalaya.xcodeproj -scheme AtalayaHost -configuration Release -derivedDataPath build build
open build/Build/Products/Release/Atalaya.app            # pregunta antes de copiarla a /Applications
```

Luego dile a la persona que permita **Grabación de pantalla** y **Accesibilidad** y que vuelva a abrir la app.

Para iPhone/iPad o Apple TV, la persona conecta el aparato y confía en la Mac; compila e instala con
`xcodebuild -scheme AtalayaViewer` (o `AtalayaTV`) `-destination 'id=<id del aparato>' -allowProvisioningUpdates build`
y `xcrun devicectl device install app --device <id del aparato> <ruta del .app>`. Pregunta antes de instalar.

**Host de Linux:** `cd host-pc && make test && ./install.sh` (con permiso). Revisa con
`systemctl --user status atalaya-os-host`.

**Host de Windows:** con permiso, doble clic en `host-pc\windows\Install Atalaya.cmd` (o, en PowerShell como
administrador dentro de `host-pc`: `.\windows\install.ps1`).

**Visor de Android TV:** `cd android-tv`, escribe `local.properties` (`sdk.dir=…`), luego
`./gradlew :os:testDebugUnitTest :os:assembleRelease`; con permiso, `adb install -r os/build/outputs/apk/release/os-release.apk`.

## Paso 4b. Si el equipo no es el probado: adáptalo

Los equipos probados están en la tabla del README ("¿Mi equipo califica para instalar directo?"). Para lo demás,
adapta el código en la máquina de la persona, explica cada cambio antes de hacerlo y mantenlo chico. Pistas:

- **Linux con otro compositor o escritorio (GNOME, KDE, Sway, X11):** la captura vive en
  `host-pc/native/linux/atalaya-helper.c` (wlr-screencopy: Hyprland y Sway funcionan directo, Sway solo en espejo; GNOME/KDE
  necesitan el portal ScreenCast de xdg-desktop-portal con PipeWire, y X11 necesita x11grab). Lo que solo existe en
  Hyprland (la salida virtual `ATALAYA`, el acomodo por aparato) está en
  `host-pc/atalaya_host/backends/linux/hypr.py`, `workspace.py`, `profiles.py` y `omarchy.py`: en otros escritorios usa
  el modo espejo (`"main_mode": "mirror"`, `"workspace_port": 0` en `~/.config/atalaya-os/config.json`).
- **Linux con tarjeta AMD o Intel:** funciona tal cual: sin NVENC el helper usa `libx264` por software
  (`ATALAYA_ENCODER=x264` lo fuerza). Para gastar menos CPU puedes agregar `h264_vaapi` en `open_encoder()`.
- **Otras distros de Linux:** las mismas dependencias con otros nombres (Debian/Ubuntu: `build-essential pkg-config
  libwayland-dev libavcodec-dev libavutil-dev libswscale-dev wl-clipboard wtype libnotify-bin pipewire-bin libopus0
  python3-venv`).
- **Windows:** `host-pc/atalaya_host/backends/windows.py` y `host-pc/windows/install.ps1` (sin probar).
- **Xcode más viejo:** corrige los errores de compilación que marque (casi siempre APIs nuevas de SwiftUI) con
  `if #available`.

Corre siempre las pruebas después de un cambio (`make -C host-pc test`, `swift test` en `apple/Packages/AtalayaKit`,
`./gradlew :os:testDebugUnitTest` en `android-tv`), y no cambies el protocolo (`docs/protocolo.md`) si no cambian las tres
implementaciones juntas. Si la adaptación funciona, ofrécele a la persona mandarla al proyecto como pull request.

## Paso 5. Primera conexión (con la persona)

1. Mismo Wi-Fi. Abre el visor; la computadora debe aparecer sola.
2. La persona la toca y escribe el código de 6 dígitos que muestra la computadora.
3. Si no aparece: agrégala por IP con **Add by address**; revisa el firewall (TCP 47700, UDP 5353). Ver
   [docs/troubleshooting.es.md](docs/troubleshooting.es.md).

## Paso 6. Termina

Dile a la persona qué instalaste y dónde, cómo arrancarlo y detenerlo, cómo desinstalarlo (cada guía en `docs/` tiene
una sección Uninstall) y que es una beta: los errores van a issues de GitHub y los de seguridad a [SECURITY.md](SECURITY.md).
