<p><a href="INSTALL.md">English</a> · <b>Español</b></p>

# Instalar Atalaya OS a mano (beta)

Dos caminos, los dos a mano:

- **Descargas** (lo más rápido): baja los archivos de la página de [Releases](../../releases). Qué pide cada uno:

  | Archivo | Cómo se instala |
  |---|---|
  | `Atalaya-Mac-<versión>.dmg` (host de Mac) | Ábrelo, arrastra **Atalaya** a Aplicaciones y ábrela. Si macOS dice que no puede verificarla: Ajustes del Sistema → Privacidad y seguridad → **Abrir de todos modos**. Luego permite Grabación de pantalla y Accesibilidad (paso 1.4). |
  | `Atalaya-Windows-<versión>.zip` (host de Windows, sin probar) | Descomprime, doble clic en **Install Atalaya.cmd** y acepta el permiso de administrador. |
  | `Atalaya-Linux-<versión>.tar.gz` (host de Linux) | Descomprímelo en un lugar fijo (por ejemplo `~/atalaya-os`: el servicio corre desde ahí) y corre `./install.sh`. Primero revisa tu sistema. |
  | `Atalaya-Android-<versión>.apk` | Teléfonos y tablets: ábrelo en el aparato y permite la instalación. Teles: ver el [paso 6](#6-visor-en-android-tv--google-tv). |
  | `Atalaya-Viewer-Windows-<versión>.exe`, `-Linux-…tar.gz`, `-Mac-…zip` | Visor de escritorio: ver [docs/install-desktop-viewer.es.md](docs/install-desktop-viewer.es.md). |
  | iPhone, iPad | Beta pública en TestFlight: https://testflight.apple.com/join/Z4QnVpJd (o compílalo, paso 4). Apple TV: compílalo (paso 5). |

- **Desde el código** (todo lo de abajo): unos 30–60 minutos la primera vez.

¿Prefieres que lo haga un agente de IA? Dale [AGENT-INSTALL.es.md](AGENT-INSTALL.es.md).

## ¿Mi equipo califica para instalar directo?

Si todo lo que usas está en la columna **"Instalar directo"**, sigue esta guía tal cual. Si algo está en la columna
**"Con un agente de IA"**, dale [AGENT-INSTALL.es.md](AGENT-INSTALL.es.md) a un agente de programación (Claude Code,
Codex, Cursor…): revisa tu sistema y adapta lo necesario antes de instalar.

| | Instalar directo (probado) | Con un agente de IA que lo adapte |
|---|---|---|
| Host de Mac | macOS 14+ con el Xcode actual (probado con 27.3) | versiones de Xcode más viejas |
| Host de Linux | Hyprland (completo: pantallas virtuales) o Sway (espejo), cualquier tarjeta: NVENC en NVIDIA, si no x264 por software. Probado en Omarchy/Arch (Hyprland) y en una máquina virtual con Ubuntu 24.04 (Sway) | GNOME, KDE, X11, otros compositores |
| Host de Windows | — (escrito, sin probar) | Windows 10/11 |
| iPhone / iPad | iOS 17+: [TestFlight](https://testflight.apple.com/join/Z4QnVpJd), o compilado desde una Mac con Xcode | — |
| Apple TV | tvOS 17+, compilado desde una Mac con Xcode | — |
| Android TV, teléfono, tablet | Android 6+: el APK de Releases (teléfonos/tablets: controles táctiles nuevos) | Fire TV |

Necesitas dos piezas:

- un **host** en cada computadora que quieras ver (Mac, Linux o Windows);
- un **visor** en cada aparato desde el que la quieras usar (iPhone/iPad, Apple TV, teléfono, tablet o tele Android).

Empieza con un host y un visor. La prueba más rápida es **host de Mac + visor de iPhone o iPad**.

## 0. Baja el código

```bash
git clone https://github.com/moy418/atalaya-os.git
cd atalaya-os
```

## 1. Host en una Mac (macOS 14+)

Necesitas el Xcode actual (gratis en la Mac App Store; probado con 27.3) y un Apple ID agregado en Xcode → Settings →
Accounts (sirve uno gratis).

1. Abre `apple/Atalaya.xcodeproj` en Xcode.
2. Opcional pero recomendado, para que los permisos no se pierdan entre compilaciones:
   `cp apple/Config/Local.xcconfig.example apple/Config/Local.xcconfig` y edítalo: pon tu Team ID en
   `DEVELOPMENT_TEAM` (Xcode → Settings → Accounts → tu equipo) y algo tuyo en `ATALAYA_BUNDLE_PREFIX`, como
   `com.tunombre.atalaya`.
3. En la barra de arriba elige el esquema **AtalayaHost** y el destino **My Mac**, y dale **Run** (⌘R).
4. Aparece un ojo en la barra de menús. macOS pide **Grabación de pantalla** y **Accesibilidad**: permite las dos en
   Ajustes del Sistema → Privacidad y seguridad, sal de Atalaya desde su menú y ábrela otra vez.
5. Para dejarla instalada: Product → Show Build Folder in Finder → `Products/Debug/Atalaya.app`, y cópiala a
   `/Applications`.

Detalles y el driver opcional del micrófono: [docs/install-mac.md](docs/install-mac.md).

## 2. Host en Linux (Hyprland o Sway)

```bash
# Arch / Omarchy
sudo pacman -S --needed base-devel python wayland ffmpeg wl-clipboard wtype libnotify pipewire opus
# Ubuntu / Debian
sudo apt install build-essential pkg-config libwayland-dev libavcodec-dev libavutil-dev libswscale-dev \
  wl-clipboard wtype libnotify-bin pipewire-bin libopus0 python3-venv
cd host-pc
./install.sh    # revisa tu sistema, compila e instala el servicio "atalaya-os-host"
```

Tu usuario necesita permiso de escritura en `/dev/uinput` (por ejemplo, el grupo `input`). Detalles:
[docs/install-linux.md](docs/install-linux.md).

## 3. Host en Windows 10/11 (sin probar)

Doble clic en `host-pc\windows\Install Atalaya.cmd` y acepta el permiso de administrador. Instala Python y FFmpeg con
winget si faltan, deja el host arrancando al iniciar sesión y abre el firewall solo para tu red local y Tailscale.
Detalles: [docs/install-windows.es.md](docs/install-windows.es.md).

## 4. Visor en iPhone o iPad (iOS 17+)

1. En Xcode abre `apple/Atalaya.xcodeproj` (el mismo proyecto que el host de Mac).
2. Conecta el iPhone/iPad (o elígelo por Wi-Fi) y activa el **Modo de desarrollador** si te lo pide
   (Ajustes → Privacidad y seguridad → Modo de desarrollador).
3. Elige el esquema **AtalayaViewer** y tu aparato, y dale **Run**. Con un Apple ID gratis la app dura 7 días;
   vuelve a darle Run desde Xcode para renovarla.
4. ¿No tienes el aparato a la mano? Elige un simulador de iPhone y toca **Try the demo**.

## 5. Visor en Apple TV (tvOS 17+)

Empareja la Apple TV con Xcode (Window → Devices and Simulators; en la tele: Ajustes → Controles y dispositivos →
App Remote y dispositivos). Elige el esquema **AtalayaTV** y la Apple TV, y dale **Run**.

## 6. Visor en Android TV / Google TV

Necesitas JDK 17+ y el SDK de Android (Android Studio instala los dos).

```bash
cd android-tv
cp local.properties.example local.properties   # pon sdk.dir=/ruta/al/Android/sdk
./gradlew :os:assembleRelease                  # → os/build/outputs/apk/release/os-release.apk
adb connect <ip-de-la-tele>:5555               # en la tele: Opciones de desarrollador → Depuración por red
adb install -r os/build/outputs/apk/release/os-release.apk
```

## 7. Conectar

1. Deja la computadora y el aparato en el mismo Wi-Fi. Abre el visor: la computadora aparece sola.
2. Tócala y escribe el **código de 6 dígitos** que muestra la computadora.
3. Fuera de casa: [docs/remote-access.es.md](docs/remote-access.es.md) (Tailscale).

¿Algo no jala? [docs/troubleshooting.es.md](docs/troubleshooting.es.md). Por favor
[repórtalo](CONTRIBUTING.md#reporting-bugs).
