# Visor de escritorio (Windows, Linux, Mac)

Ve y controla otra computadora con host de Atalaya (Mac, Linux o Windows) desde tu compu o laptop, con tu teclado y
tu mouse. Mismo protocolo, emparejamiento y cifrado que los visores de teléfono y tele.

## Descargar

De [Releases](https://github.com/moy418/atalaya-os/releases):

| Archivo | Cómo se abre |
|---|---|
| `Atalaya-Viewer-Windows-<versión>.exe` | Doble clic. Si Windows SmartScreen dice que protegió tu PC: **Más información → Ejecutar de todos modos** (la beta todavía no está firmada). |
| `Atalaya-Viewer-Linux-<versión>.tar.gz` | Descomprímelo y corre `./install.sh` dentro de la carpeta: agrega **Atalaya Viewer** a tu menú de apps (sin sudo; `./install.sh --uninstall` lo quita). O nomás corre `./Atalaya-Viewer`. x86-64; cualquier escritorio, X11 o Wayland. |
| `Atalaya-Viewer-Mac-<versión>.zip` | Descomprime y abre **Atalaya Viewer**. Si macOS dice que no puede verificarla: Ajustes del Sistema → Privacidad y seguridad → **Abrir de todos modos**. Macs con Apple silicon. |

## Usarlo

1. Prende el host de Atalaya en la computadora a la que quieres llegar.
2. Abre Atalaya Viewer (**Info** tiene una guía rápida; **Opciones** tiene idioma, sonido, Ctrl como Cmd, pantalla completa, datos de la conexión y olvidar computadoras). Las computadoras de la misma red aparecen solas; o escribe una dirección (`192.168.1.20`,
   `mi-pc.local`, un nombre de Tailscale o `100.x.y.z`, con `:puerto` si no es 47700).
3. La primera vez, escribe el código de 6 dígitos que muestra la otra computadora.

| Tecla | Qué hace |
|---|---|
| **F11** | Pantalla completa |
| **F12** o el botón **≡** (arriba a la derecha) | Menú de la sesión: datos de la conexión, pantalla completa, sonido, Ctrl como Cmd, desconectar |
| **F1** | Ayuda (en la pantalla de inicio) |
| todo lo demás | va a la otra computadora (Esc, atajos…) |

- **Controlar una Mac desde una PC:** Ctrl funciona como ⌘ (Ctrl+C copia) y la tecla de Windows como Control. Se apaga en el menú F12.
- Lo que escribes llega como texto, así que el teclado en español funciona bien (ñ, acentos, @ con AltGr).
- Portapapeles: copia algo en tu computadora, regresa a la ventana y pégalo en la otra.

**Beta:** el visor de escritorio es nuevo. Se probó de punta a punta contra el host de Linux (emparejar, video,
texto, mouse, cambiar tamaño); las versiones de Windows y Mac salen de la compilación automática y todavía no se
prueban en muchas máquinas.
