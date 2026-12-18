<p align="center"><img src="docs/assets/banner.png" alt="Atalaya OS: una atalaya cuya luz alcanza teléfonos, tablets, teles y computadoras" width="100%"></p>

<p align="center">
  <a href="https://atalaya.houseofmoy.us"><img alt="Sitio web" src="https://img.shields.io/badge/sitio%20web-atalaya.houseofmoy.us-FFB547?style=flat-square&labelColor=2A3B6E"></a>
  <a href="https://github.com/moy418/atalaya-os/releases"><img alt="Release" src="https://img.shields.io/github/v/release/moy418/atalaya-os?include_prereleases&style=flat-square&labelColor=2A3B6E&color=EDF0F6&label=versi%C3%B3n"></a>
  <a href="https://testflight.apple.com/join/Z4QnVpJd"><img alt="TestFlight" src="https://img.shields.io/badge/iPhone%20%26%20iPad-TestFlight-EDF0F6?style=flat-square&labelColor=2A3B6E"></a>
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/licencia-MIT-EDF0F6?style=flat-square&labelColor=2A3B6E"></a>
</p>

<p align="center"><a href="README.md">English</a> · <b>Español</b></p>

<p align="center"><b><a href="https://atalaya.houseofmoy.us/?lang=es">Sitio web</a></b> · <a href="https://github.com/moy418/atalaya-os/releases">Descargas</a> · <a href="INSTALL.es.md">Instalar a mano</a> · <a href="AGENT-INSTALL.es.md">Instalar con tu agente de IA</a></p>

# Atalaya OS

**Tus computadoras, en todas tus pantallas.** Ve y controla una Mac, una PC con Linux o con Windows desde un
iPhone, iPad, teléfono o tablet Android, Apple TV, Android TV u otra computadora, en casa o fuera. Código abierto, sin cuentas, sin servidores y cifrado de punta
a punta.

<p align="center"><img src="docs/assets/overview.svg" width="760" alt="Los visores en iPhone, iPad, Apple TV y Android TV se conectan directo a los hosts en Mac, Linux y Windows"></p>

- **Una pantalla a la medida del aparato.** En una Mac o una PC con Linux, cada teléfono, tableta o tele recibe su
  propia pantalla virtual de su tamaño: un iPad ve un escritorio con forma de iPad, no un espejo diminuto.
- **Control de verdad.** Toques, gestos de trackpad, teclados físicos con ⌘⌥⌃⇧, controles de tele y portapapeles en
  los dos sentidos.
- **Sonido en los dos sentidos.** Escucha la computadora en tu aparato y, si quieres, usa el micrófono de tu teléfono
  como micrófono de la computadora.
- **Agentes de IA con freno de mano.** En la Mac, un servidor MCP deja que agentes como Claude Code usen la
  computadora mientras tú miras; piden permiso antes y se pausan en cuanto tocas la pantalla.
- **Privado desde el diseño.** Los aparatos se emparejan con un código de 6 dígitos y hablan directo, cifrados. Nada
  pasa por un servidor, porque no hay.

> **Beta (v0.1).** Todavía tiene detalles. Por favor [reporta lo que encuentres](CONTRIBUTING.md#reporting-bugs).
> Problemas de seguridad: [SECURITY.md](SECURITY.md). Privacidad: [PRIVACY.md](PRIVACY.md) — Atalaya OS no recopila nada.

*Atalaya*: torre de vigilancia.

## ¿Mi equipo califica para instalar directo?

Si todo lo que usas está en la columna **"Instalar directo"**, sigue [INSTALL.es.md](INSTALL.es.md) tal cual.
Si algo está en la columna **"Con un agente de IA"**, dale [AGENT-INSTALL.es.md](AGENT-INSTALL.es.md) a un agente de
programación (Claude Code, Codex, Cursor…): revisa tu sistema y adapta lo que haga falta antes de instalar.

| | Instalar directo (probado) | Con un agente de IA que lo adapte |
|---|---|---|
| Host de Mac | macOS 14+ con el Xcode actual (probado con 27.3) | versiones de Xcode más viejas |
| Host de Linux | Hyprland (completo: pantallas virtuales) o Sway (espejo), cualquier tarjeta: NVENC en NVIDIA, si no x264 por software. Probado en Omarchy/Arch (Hyprland) y en una máquina virtual con Ubuntu 24.04 (Sway) | GNOME, KDE, X11, otros compositores |
| Host de Windows | — (escrito, sin probar) | Windows 10/11 |
| iPhone / iPad | iOS 17+: [TestFlight](https://testflight.apple.com/join/Z4QnVpJd), o compilado desde una Mac con Xcode | — |
| Apple TV | tvOS 17+, compilado desde una Mac con Xcode | — |
| Android TV | tele con Android 6+: el APK de Releases | Fire TV |
| Windows, Linux o Mac (visor) | El visor de escritorio de Releases (nuevo) | otros procesadores (Linux/Windows ARM) |
| Teléfono / tablet Android | Android 6+, el mismo APK: el toque funciona como trackpad (nuevo, aún sin probar en muchos teléfonos) | — |

## Instalar

- **Descargas listas:** en la página de [Releases](../../releases) (ver el estado de cada una abajo).
- **A mano:** [INSTALL.es.md](INSTALL.es.md), paso a paso.
- **Con tu agente de IA:** dale [AGENT-INSTALL.es.md](AGENT-INSTALL.es.md) a Claude Code, Codex, Cursor o el agente
  que uses; lo instala contigo y te pregunta antes de cualquier cosa que pida tu contraseña o una descarga.

## Míralo primero: modo demo

Los visores de iPhone, iPad y Apple TV tienen una pantalla **Demo** que no necesita computadora ni red: un escritorio
de ejemplo para probar el puntero, las ventanas y la explicación de los agentes antes de instalar un host. En
iPhone/iPad toca **Try the demo**; en Apple TV elige **Demo**.

<p align="center"><img src="docs/assets/demo-linux-host.png" width="720" alt="Un escritorio de Linux (Sway) tal como lo recibe y decodifica un visor de Atalaya"></p>
<p align="center"><sub>Un cuadro real que recibió un visor de Atalaya desde el host de Linux: Sway en Ubuntu 24.04, H.264 por software, emparejado con un código de 6 dígitos.</sub></p>

## ¿Qué instalo?

Necesitas un **host** en cada computadora que quieras ver y un **visor** en cada aparato desde el que la quieras usar.
Cualquier visor funciona con cualquier host, en la combinación que sea. Todos hablan el mismo
[protocolo](docs/protocolo.md).

| Quiero llegar a… | Instala en esa computadora |
|---|---|
| una Mac (macOS 14+) | el host de Atalaya para Mac (app de la barra de menús) |
| una PC con Linux (Hyprland, Wayland) | el host de Atalaya para Linux (servicio de Python) |
| una PC con Windows (10/11) | el host de Atalaya para Windows (**beta sin probar**) |

| Quiero usar… | Instala |
|---|---|
| iPhone o iPad (iOS 17+) | el visor de Atalaya para iOS |
| Apple TV (tvOS 17+) | el visor de Atalaya para tvOS |
| una computadora con Windows, Linux o Mac | Atalaya Viewer (escritorio), ver [docs/install-desktop-viewer.es.md](docs/install-desktop-viewer.es.md) |
| Teléfono, tablet o tele Android (Android 6+) | el APK del visor de Atalaya |

**Recomendado: teclado y mouse.** El toque funciona, pero para trabajar en serio conecta un teclado y un mouse,
Bluetooth o de cable, al aparato desde el que ves:

| Visor | Teclado | Mouse / trackpad |
|---|---|---|
| iPad | ✅ | ✅ |
| iPhone | ✅ | — (usa el toque) |
| Teléfono, tablet o tele Android | ✅ | ✅ |
| Windows, Linux o Mac (visor de escritorio) | ✅ el tuyo | ✅ el tuyo |
| Apple TV | — (usa el control) | — |

**¿Fuera de casa?** Pon la computadora y el aparato en [Tailscale](docs/remote-access.es.md) (o cualquier VPN) y
agrega la computadora por su dirección.

## Cómo funciona

- **Encontrar:** los hosts se anuncian en la red local con Bonjour/mDNS (`_atalaya._tcp`, puerto 47700) y los visores
  los muestran solos. Lo demás (Tailscale, otras redes) se agrega por nombre o IP.
- **Emparejar:** la primera vez, el host muestra un **código de 6 dígitos** y tú lo escribes en el visor. Cada lado
  recuerda la llave de identidad del otro. Si se equivocan muchas veces, el emparejamiento se bloquea un rato.
- **Transmitir:** video H.264/HEVC y audio Opus, cifrados con llaves de un saludo X25519 (ChaCha20-Poly1305). Los
  toques, el teclado, el mouse y el control regresan por el mismo camino.
- **Sin cuentas ni nube:** los aparatos hablan directo. No existe un servidor de Atalaya.

## Estado de la beta

| Pieza | Estado |
|---|---|
| Host de Mac | compila y funciona; pantallas virtuales, audio, agentes MCP |
| Visor de iPhone / iPad | compila; modo demo; pantallas casi todas en español por ahora |
| Visor de Apple TV | básico (puntero, clic, teclado); solo compilado |
| Visor de Android (tele, teléfono, tablet) | compila y pasa sus pruebas; los controles táctiles de teléfono y tablet son nuevos; falta probarlo en más aparatos |
| Host de Linux | Hyprland (pantallas virtuales) o Sway (espejo); codificación por hardware o software. Emparejamiento y video probados de punta a punta con el visor de prueba en Ubuntu 24.04 + Sway en una máquina virtual; uso diario en Omarchy (Hyprland) |
| Host de Windows | escrito, **sin probar** |
| Descargas | DMG de Mac, zip de Windows, tarball de Linux y APK de Android en [Releases](../../releases). Mientras no se agreguen las llaves de firma, la app de Mac no está notarizada (macOS pide permitirla una vez) y el APK usa una llave de prueba |
| Descargas de iPhone / iPad | Beta pública en TestFlight: [https://testflight.apple.com/join/Z4QnVpJd](https://testflight.apple.com/join/Z4QnVpJd) (Apple TV: por ahora se compila) |

Detalles técnicos y guías por plataforma (en inglés): [docs/](docs). Compilar todo: [docs/building.md](docs/building.md).

## Licencia

MIT ([LICENSE](LICENSE)), excepto [`mic-mac/`](mic-mac), que es una compilación modificada de
[BlackHole](https://github.com/ExistentialAudio/BlackHole) y se queda en **GPL-3.0**
([mic-mac/LICENSE](mic-mac/LICENSE)). El driver es un programa aparte: los hosts solo lo usan como aparato de audio y
no enlazan su código. Atalaya no está afiliado a Existential Audio.
