<p><b>English</b> · <a href="remote-access.es.md">Español</a></p>

# Use Atalaya away from home

Atalaya has no relay server: the viewer must be able to reach the computer's TCP port 47700. The easiest way is
[Tailscale](https://tailscale.com) (free for personal use), or any VPN that puts both devices on one network.

## With Tailscale

1. Install Tailscale on the computer and on the phone/tablet/TV, signed in to the same tailnet.
2. On the viewer, **Add by address**: the computer's Tailscale name (for example `my-mac`) or its `100.x.y.z`
   address. Port 47700 is used unless you add `:port`.
3. Pair with the code once, like at home.

Optional: hosts can auto-pair devices that belong to **your own** Tailscale login (checked with
`tailscale whois`). It's **off** by default. Turn it on in the Mac menu bar panel ("Auto-pair my Tailscale
devices") or with `"trust_tailnet": true` in `~/.config/atalaya-os/config.json` on Linux.

## Don't

- Don't forward port 47700 on your router to the internet. Pairing is protected by a 6-digit code with a
  lockout, and traffic is encrypted, but there's no reason to expose a remote-control port to everyone.
- Don't share your MCP token (Mac host).
