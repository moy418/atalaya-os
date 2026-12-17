<p><a href="remote-access.md">English</a> · <b>Español</b></p>

# Usar Atalaya fuera de casa

Atalaya no tiene servidor intermedio: el visor tiene que poder llegar al puerto TCP 47700 de la computadora. Lo más fácil
es [Tailscale](https://tailscale.com) (gratis para uso personal), o cualquier VPN que ponga los dos aparatos en una
misma red.

## Con Tailscale

1. Instala Tailscale en la computadora y en el teléfono/tableta/tele, con la misma cuenta (tailnet).
2. En el visor, **Add by address**: el nombre de Tailscale de la computadora (por ejemplo `mi-mac`) o su dirección
   `100.x.y.z`. Usa el puerto 47700, salvo que agregues `:puerto`.
3. Empareja con el código una vez, como en casa.

Opcional: los hosts pueden emparejar solos los aparatos de **tu misma** cuenta de Tailscale (lo comprueban con
`tailscale whois`). Viene **apagado**. Se prende en el panel de la barra de menús de la Mac ("Auto-pair my Tailscale
devices") o con `"trust_tailnet": true` en `~/.config/atalaya-os/config.json` en Linux.

## No hagas esto

- No abras el puerto 47700 de tu router a internet. El emparejamiento tiene código de 6 dígitos con bloqueo y todo va
  cifrado, pero no hay razón para exponer un puerto de control remoto a todo el mundo.
- No compartas tu token de MCP (host de Mac).
