<p><a href="troubleshooting.md">English</a> · <b>Español</b></p>

# Problemas comunes

| Problema | Prueba |
|---|---|
| La computadora no aparece | ¿Mismo Wi-Fi? Algunos routers bloquean Bonjour/mDNS entre aparatos ("aislamiento de clientes"). Usa **Add by address** con la IP de la computadora. En iOS revisa Ajustes → Privacidad → Red local → Atalaya. |
| Dos hosts de Atalaya en una Mac | Sin problema: el segundo toma el siguiente puerto libre (47710+) y Bonjour se lo dice a los visores. Si lo agregas por dirección, usa `dirección:puerto` de su registro. |
| "Conexión rechazada" o no contesta | El host no está corriendo o un firewall bloquea el TCP 47700. Linux: `systemctl --user status atalaya-os-host`. Windows: revisa las reglas de firewall "Atalaya OS Host". |
| No sale el código de emparejamiento | Mac: abre el panel de la barra de menús. Linux: `~/.local/state/atalaya-os/pairing-code.txt`. Windows: `%APPDATA%\AtalayaOS\pairing-code.txt`. |
| "Emparejamiento bloqueado" | Demasiados códigos equivocados. Mac: barra de menús → Unlock pairing. Linux/Windows: `python -m atalaya_host unlock` en la carpeta del host. |
| Mac: pantalla negra o no responde al toque | Permite Grabación de pantalla y Accesibilidad, luego sal de Atalaya y ábrela otra vez. |
| Mac: macOS no deja abrir la app descargada | Ajustes del Sistema → Privacidad y seguridad → **Abrir de todos modos**. |
| Mac: un monitor se queda en negro después de usar Atalaya | Sal de Atalaya y ábrela otra vez (rehace su pantalla virtual). Apaga "Show viewers the Mac's real screen" si no lo necesitas. |
| Linux: no hay video | El host necesita Hyprland o Sway (Wayland); el video usa NVENC con NVIDIA o x264 por software con otras tarjetas. Revisa `journalctl --user -u atalaya-os-host -f`. Otro equipo: usa un agente con AGENT-INSTALL.es.md. |
| Linux: no escribe | Tu usuario necesita permiso de escritura en `/dev/uinput`. |
| Video entrecortado fuera de casa | Baja la calidad en los ajustes del visor; revisa que la conexión de Tailscale sea directa (`tailscale status`). |
| El visor vuelve a pedir el código | Cambió la identidad de la computadora (se reinstaló) o quitaste el aparato en el host. Empareja otra vez. |

¿Sigue sin jalar? Abre un issue con el registro del host y las versiones del visor y del host ([CONTRIBUTING.md](../CONTRIBUTING.md)).
