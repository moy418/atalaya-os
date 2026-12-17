# Protocolo de Atalaya OS (versión 1)

> Technical spec, in Spanish (the project's working language). The README and install guides are in English.

Este es el contrato entre visores (iPhone, iPad, tele) y hosts (PC, Mac). Si cambias algo aquí, cámbialo en
todas las implementaciones:
- Python: `host-pc/atalaya_host/protocol.py`, `crypto.py`, `video.py`, `audio.py`.
- Swift: `apple/Packages/AtalayaKit/Sources/AtalayaKit/{Messages,FramedConnection,Crypto,VideoPacket,AudioPacket}.swift`.
- Java: `android-tv/os/src/main/java/app/atalaya/tv/proto/`.

Los campos nuevos siempre son **opcionales**, para que un visor o host viejo siga funcionando.

**Vectores de prueba:** `host-pc/tests/vectores/protocolo-v1.json` tiene ejemplos fijos, byte por byte, del marco, el
saludo, las llaves, los mensajes cifrados, VideoPacket, AudioPacket, los JSON y la llave compartida opcional. Las llaves
son de prueba. Las tres implementaciones los validan:
- Python: `host-pc/tests/test_vectores.py`.
- Java: `android-tv/os/src/test/.../VectorsTest.java`, con una copia en `src/test/resources`.
- Swift: las pruebas de AtalayaKit (`cd apple/Packages/AtalayaKit && swift test`).

Si el protocolo cambia a propósito, corre `host-pc/tools/generar-vectores.py` y luego `scripts/sync-vectors.sh`
(copia el archivo a Android y a AtalayaKit; `scripts/check-vectors.sh` revisa que las tres copias sean iguales).

## Transporte

- TCP. Puerto 47700. En la PC con Linux, también 47701 (espacio virtual siempre). En la Mac, 47701 es otra
  cosa: el servidor MCP local del agente, solo en 127.0.0.1.
- Bonjour: servicio `_atalaya._tcp`.
- **Marco:** `u32 largo (big-endian) | u8 tipo | carga`. Máximo 32 MiB por carga.
- Solo `HELLO` (1), `HELLO_ACK` (2) y `AUTH_FAILED` (6) van en claro; todo lo demás va cifrado
  ([SECURITY.md](../SECURITY.md)).
- Las cargas JSON siguen las reglas de `JSONEncoder` de Swift:
  - `Data` se manda en base64.
  - Un enum con valores asociados se manda como `{"caso": {"etiqueta": valor}}`, y un valor sin etiqueta
    como `"_0"`.
  - Un campo nulo simplemente no se manda.

## Mensajes

| Tipo | Nombre | Dirección | Carga |
|---:|---|---|---|
| 1 | `HELLO` | visor → host | JSON, ver abajo |
| 2 | `HELLO_ACK` | host → visor | JSON, ver abajo |
| 3 | `AUTH` | visor → host | `{"signature": b64}`: firma Ed25519 del transcript |
| 5 | `SESSION_CONFIG` | host → visor | JSON, ver abajo |
| 6 | `AUTH_FAILED` | host → visor | `{"reason": texto}` y cierra |
| 10 | `VIDEO` | host → visor | `VideoPacket` binario |
| 11 | `AUDIO` | host → visor | `AudioPacket` binario |
| 12 | `REQUEST_KEYFRAME` | visor → host | vacío |
| 13 | `AUDIO_CONTROL` | visor → host | `{"enabled": bool}`: silenciar o reactivar sin reconectar |
| 14 | `MIC_AUDIO` | visor → host | `AudioPacket` binario con el micrófono del visor: Opus 48 kHz **mono**, cuadros de 20 ms (~48 kbps). Solo si `SESSION_CONFIG` trae `"micInput": true`. En la Mac sale como "Micrófono de Atalaya" (driver propio basado en BlackHole) |
| 20 | `INPUT` | visor → host | evento de entrada, ver abajo |
| 22 | `SCREEN_SIZE` | visor → host | `{"pixelWidth", "pixelHeight", "density"?}`: el visor giró o cambió de tamaño |
| 23 | `TEXT_FOCUS` | host → visor | `{"focused": bool, "y"?: número}`: un campo de texto tiene el foco (para subir el teclado) |
| 24 | `DISPLAY_SCALE` | visor → host | `{"scale": número}`: el control "Tamaño" del visor |
| 25 | `SYSTEM_ACTION` | visor → host | `{"action": …}`: gesto, ver abajo |
| 30 | `CLIPBOARD` | ambos | `{"text": texto}` |
| 31 | `CLIPBOARD_REQUEST` | visor → host | vacío; el host responde `CLIPBOARD` |
| 32 / 33 | `APP_LIST_REQUEST` / `APP_LIST` | visor ⇄ host | apps abiertas, ver abajo |
| 34 | `FOCUS_APP` | visor → host | `{"pid", "address"?}`: traer esa ventana al espacio del visor |
| 35 / 36 / 37 | `MENU_REQUEST` / `MENU_BAR` / `MENU_PICK` | visor ⇄ host | menús de la app al frente (Mac; la PC responde vacío) |
| 38 | `FRONT_APP` | host → visor | `{"bundleID", "name"}`: la app al frente cambió |
| 39 | `LOCK_STATE` | host → visor | `{"locked": bool}`: la computadora quedó bloqueada (o se desbloqueó). Solo se manda al cambiar; sin mensaje = desbloqueada. El visor muestra el aviso "computadora bloqueada" |
| 40–48 | agente | ambos | control por un agente de IA (Mac); la PC solo responde `AGENT_STATE` |
| 50 / 51 | `PING` / `PONG` | ambos | medir latencia |
| 60 / 61 | `INSTALLED_APPS_REQUEST` / `INSTALLED_APPS` | visor ⇄ host | apps instaladas para el lanzador |
| 62 | `LAUNCH_APP` | visor → host | `{"path": texto}`: abrir esa app (el `id` que vino en `INSTALLED_APPS`) en el espacio del visor |

Un tipo desconocido se descifra igual (para no desfasar el contador de cifrado) y se ignora.

### HELLO

```json
{"version": 1, "deviceName": "iPad", "ephemeralKey": "<b64 X25519>", "identityKey": "<b64 Ed25519>",
 "screenPixelWidth": 2360, "screenPixelHeight": 1640, "maxFPS": 60, "codecs": ["h264"],
 "density": 2.0, "audioCodecs": ["opus"], "deviceKind": "tablet", "householdProof": "<b64>"}
```

- `deviceKind`: `phone`, `tablet`, `tv` o `desktop`. Si falta, el host lo adivina por el nombre y la
  pantalla (`Hello.kind()`).
- `audioCodecs`: si incluye `"opus"`, el host manda audio.
- `householdProof`: prueba opcional de una llave compartida (HMAC-SHA256, ver `household.py`); con ella no se pide
  código. Las apps públicas no traen llave, así que siempre se empareja con código.

### HELLO_ACK

```json
{"version": 1, "hostName": "workstation (Linux)", "hostID": "...", "ephemeralKey": "<b64>", "identityKey": "<b64>",
 "signature": "<b64 firma del transcript>", "needsCode": false}
```

Si `needsCode` es `true`, el visor pide el código de 6 dígitos que muestra el host.

### SESSION_CONFIG

```json
{"pixelWidth": 2360, "pixelHeight": 1640, "fps": 60, "codec": "h264", "workspace": true, "displayScale": 2.0,
 "audioCodec": "opus", "audioSampleRate": 48000, "audioChannels": 2, "audioFrameMs": 20}
```

Los campos de audio solo vienen si se negoció audio. Puede llegar otra vez a mitad de la sesión, por ejemplo
si el visor gira o cambia el tamaño.

### VIDEO (`VideoPacket`)

```
u8 flags (bit 0 = keyframe) | u64 BE pts en µs | u8 n | n × (u16 BE largo, conjunto de parámetros) | NAL en AVCC
```

Códec: el visor ofrece los que sabe decodificar en `HELLO.codecs` (`["h264", "hevc"]`) y el host elige uno y lo
dice en `SESSION_CONFIG.codec`. La PC siempre usa H.264; la Mac puede usar HEVC. Los conjuntos de parámetros
(SPS y PPS, y VPS en HEVC, sin códigos de inicio) solo vienen en los keyframes. Si el visor pierde la imagen,
manda `REQUEST_KEYFRAME`.

### AUDIO (`AudioPacket`)

```
u8 flags (reservado, 0) | u32 BE seq | u64 BE pts en µs (mismo reloj que el video) | cuadro Opus
```

Opus, 48 kHz, estéreo, cuadros de 20 ms (960 muestras), unos 192 kbps.

### INPUT

Un objeto con una sola llave, que es el tipo de evento. Las coordenadas van normalizadas de 0 a 1 sobre la
pantalla transmitida.

```json
{"pointerMove": {"x": 0.5, "y": 0.5}}
{"pointerButton": {"x": 0.5, "y": 0.5, "button": "left", "down": true, "clickCount": 1}}
{"scroll": {"x": 0.5, "y": 0.5, "dx": 0, "dy": -3}}
{"key": {"code": 0, "down": true, "modifiers": 8}}
{"text": {"_0": "¡hola!"}}
{"tap": {"x": 0.5, "y": 0.5, "button": "left", "clickCount": 2}}
```

- `code` es el código de tecla de macOS. La PC lo traduce en `keymap.py`.
- `modifiers` es una suma de banderas: Shift = 1, Control = 2, Option = 4, Command = 8.

### SYSTEM_ACTION (gestos del iPad)

| `action` | Gesto en el iPad | Qué hace en la PC (Hyprland) |
|---|---|---|
| `closeWindow` | pellizco con 3 dedos | cierra la ventana enfocada |
| `nextWorkspace` / `prevWorkspace` | 3 dedos → / ← | siguiente o anterior espacio del monitor |
| `minimize` | 3 dedos ↓ | manda la ventana a `special:minimized` |
| `fullscreen` | abrir con 3 dedos | pantalla completa |
| `launcher` | toque con 4 dedos | menú de Omarchy |

En el visor, sin mensaje: 3 dedos ↑ abre el panel de apps y el pellizco con 2 dedos hace zoom local.

Una acción desconocida se anota y se ignora (un visor más nuevo que el host no debe cortar la sesión).

#### Acciones del control desde el sofá (extensión, 2026-12-02)

Mismo mensaje `SYSTEM_ACTION`, mismas reglas. Solo las entiende el host de Linux; los demás las ignoran.
No están en los vectores de prueba (esos fijan solo las seis de arriba): `protocol.COUCH_ACTIONS`.

| `action` | Qué hace en la PC |
|---|---|
| `altTab` | trae la ventana que usaste justo antes de la actual (otra vez = vuelve) |
| `volumeUp` / `volumeDown` | volumen del audio por defecto ±5 % (`wpctl`, máximo 100 %) |
| `toggleMute` | silenciar o reactivar (`wpctl`) |
| `playPause` / `nextTrack` / `prevTrack` | medios del reproductor activo (`playerctl`) |

Cerrar una app concreta no necesita acción nueva: `FOCUS_APP` (con su `pid` y `address`) y luego `closeWindow`.
Abrir una app: `INSTALLED_APPS_REQUEST` y `LAUNCH_APP`. Zoom del espacio: `DISPLAY_SCALE`. Pantalla completa:
`fullscreen`. Cambiar de escritorio: `nextWorkspace` / `prevWorkspace`.

**Escala de la tele.** El host elige la escala del espacio virtual según el ancho real que reporta el visor
(`tv_scale_for` en `backends/linux/workspace.py`): 4K → 2.0 (1920 px lógicos), 1080p → 1.25 (1536 px lógicos),
nunca menos de 1. Antes siempre era 2.0, y en una tele de 1080p eso dejaba 960×540 px lógicos (todo enorme).
El control "Tamaño" (`DISPLAY_SCALE`) sigue ganando.

### Apps

`APP_LIST` lleva `{"apps": [{"id": pid, "name", "onWorkspace": bool, "title"?, "address"?, "icon"?: b64 PNG}]}`.
`INSTALLED_APPS` lleva `{"apps": [{"id", "name", "icon"?}]}`. En la PC, el `id` es el archivo `.desktop`.
