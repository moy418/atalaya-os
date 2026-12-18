<p><b>English</b> · <a href="troubleshooting.es.md">Español</a></p>

# Troubleshooting

| Problem | Try |
|---|---|
| The computer doesn't show up | Same Wi-Fi? Some routers block Bonjour/mDNS between devices ("client isolation"). Use **Add by address** with the computer's IP. On iOS, check Settings → Privacy → Local Network → Atalaya. |
| Two Atalaya hosts on one Mac | Fine: the second one picks the next free port (47710+) and Bonjour tells viewers. When adding it by address, use `address:port` from its log. |
| "Connection refused" / times out | The host isn't running, or a firewall blocks TCP 47700. Linux: `systemctl --user status atalaya-os-host`. Windows: check the "Atalaya OS Host" firewall rules. |
| No pairing code appears | Mac: open the menu bar panel. Linux: `~/.local/state/atalaya-os/pairing-code.txt`. Windows: `%APPDATA%\AtalayaOS\pairing-code.txt`. |
| "Pairing locked" | Too many wrong codes. Mac: menu bar → Unlock pairing. Linux/Windows: `python -m atalaya_host unlock` in the host folder. |
| Mac: macOS won't open the downloaded app | System Settings → Privacy & Security → **Open Anyway**. |
| Mac: black screen or no input | Grant Screen Recording and Accessibility, then quit and reopen Atalaya. |
| Mac: a monitor stays dark after using Atalaya | Quit and reopen Atalaya (it recreates its virtual screen). Turn off "Show viewers the Mac's real screen" if you don't need it. |
| Linux: no video | The host needs Hyprland or Sway (Wayland); video uses NVENC on NVIDIA or software x264 otherwise. Other desktops: adapt with an agent ([AGENT-INSTALL.md](../AGENT-INSTALL.md)). Check `journalctl --user -u atalaya-os-host -f`. |
| Linux: typing doesn't work | Your user needs write access to `/dev/uinput`. |
| Choppy video away from home | Lower the quality in the viewer's settings; check the Tailscale connection is direct (`tailscale status`). |
| The viewer asks for the code again | The computer's identity changed (reinstalled) or you removed the device on the host. Pair again. |

Still stuck? Open an issue with the host log and the viewer and host versions ([CONTRIBUTING.md](../CONTRIBUTING.md)).
