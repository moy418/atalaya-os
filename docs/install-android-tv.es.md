# Visor de Atalaya para Android (teléfonos, tablets y teles)

**Requisitos:** Android 6.0 o más nuevo: un teléfono, una tablet o una tele con Android TV / Google TV (en Fire TV puede funcionar, pero no se ha probado).

## En un teléfono o tablet

1. En el teléfono, abre la página de [Releases](https://github.com/moy418/atalaya-os/releases) y descarga `Atalaya-Android-<versión>.apk`.
2. Abre el archivo descargado y, cuando Android pregunte, permite que tu navegador instale apps desconocidas. Si Play
   Protect avisa que la app es de un desarrollador desconocido, elige **Instalar de todos modos** (la beta todavía no está en la Play Store).
3. Abre **Atalaya**, elige tu computadora (en el mismo Wi-Fi) y escribe el código de 6 dígitos que muestra.

La app funciona en horizontal. En pantalla táctil, toda la pantalla funciona como el trackpad de una laptop:

| Gesto | Qué hace |
|---|---|
| Mover un dedo | Mueve el puntero |
| Tocar | Clic |
| Tocar con dos dedos | Clic derecho |
| Mover dos dedos | Desplazar |
| Mantener y mover | Arrastrar |
| Tocar con tres dedos, o el botón ⋯ | Opciones (teclado, apps, calidad, salir) |

**Consejo:** con un teclado y un mouse Bluetooth o de cable se siente como estar en la computadora, igual en teléfono, tablet o tele.

**Para actualizar:** las betas todavía no se firman con una llave permanente, así que para instalar un APK más nuevo
primero desinstala el anterior (vas a emparejar otra vez con el código de 6 dígitos).

El soporte para teléfonos y tablets es nuevo en esta beta: [reporta](../CONTRIBUTING.md#reporting-bugs) cualquier cosa rara, con el modelo de tu teléfono.

## En una tele

1. Descarga `Atalaya-Android-<versión>.apk` de [Releases](https://github.com/moy418/atalaya-os/releases), o compílalo ([INSTALL.es.md](../INSTALL.es.md#6-visor-en-android-tv--google-tv)).
2. Instálalo de alguna de estas formas:
   - **Desde una computadora con adb:** activa *Opciones de desarrollador → Depuración USB/por red* en la tele, luego
     `adb connect <ip-de-la-tele>:5555` y `adb install -r Atalaya-Android-<versión>.apk`.
   - **En la tele:** usa un administrador de archivos o "Send files to TV", y permite instalar apps desconocidas.

## Conectar

1. Instala y abre el host en tu computadora.
2. Abre **Atalaya OS**. Las computadoras de la misma red aparecen solas (Bonjour).
3. O elige **Agregar por IP** y escribe la dirección con el teclado numérico (`ip` o `ip:puerto`). Fuera de casa, usa la
   IP de Tailscale de la computadora (`100.x.y.z`): aquí no funcionan los nombres.
4. Elige la computadora y escribe el **código de 6 dígitos** que muestra.

## Control remoto de la tele

Mueve el puntero con las flechas, OK = clic. Mantén Atrás o pulsa Menú para las opciones (teclado, teclas rápidas,
modos desplazar y arrastrar, calidad, sonido, apps). También funcionan teclado y mouse USB o Bluetooth.

## Compilarlo tú

Ver [building.md](building.md#android-tv).
