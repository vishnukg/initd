# Ghostty SSH typing latency investigation

> Working note created from the `videv` VM (2026-12-23) to hand off client-side
> checks to the Mac. Remove or fold findings into `docs/terminals.md` /
> `docs/remote-dev-box.md` once resolved.

## Symptom

Typing over SSH in Ghostty (`ssh dev` → `videv.exe.xyz`, region `syd`) feels
slightly laggy / not smooth despite the server not being far away.

## Already configured (confirmed in repo)

- **SSH keystroke pacing:** `ObscureKeystrokeTiming no` is set for
  `Host exe.dev *.exe.xyz dev` in `shared/configs/ssh/.ssh/config`
  (previously measured 21–41 ms → 19–20 ms).
- **Ghostty visuals:** opaque background, no blur, no cursor-trail shader
  (`shared/configs/ghostty/.config/ghostty/config`,
  `linux/configs/ghostty/linux.conf`).
- **tmux:** `escape-time 0` (`shared/configs/tmux/.config/tmux/tmux.conf`).
- **Remote terminfo:** `xterm-ghostty` terminfo is installed on `videv`
  (verified with `infocmp xterm-ghostty`), so `shared/configs/ghostty/dev-box.conf`
  bypassing fish's `TERM=xterm-256color ssh` wrapper is fine.
- **Linux Wi-Fi power save:** off on AC, intentionally on on battery
  (`linux/configs/networkmanager/90-initd-wifi-powersave`).

## Suspects to check on the Mac

1. **`IPQoS` is unset in `shared/configs/ssh/.ssh/config`**
   - OpenSSH 10.1+ changed default interactive `IPQoS` from `af21` to `ef`
     (DSCP 46), which some routers/APs/ISPs police or jitter.
   - With `ControlMaster auto` + `ControlPersist 10m`, any non-interactive
     channel sharing `~/.ssh/cm-%C` (e.g., `ssh dev <cmd>`, `scp`, background
     commands) causes OpenSSH to dynamically downgrade the shared TCP socket's
     QoS to `cs1` (lowest-priority background queue). Concurrent output from
     another Ghostty window also shares the same TCP stream (head-of-line
     blocking).
2. **Effective `~/.ssh/config` resolution on the client**
   - `shared/configs/ssh/.ssh/config` has `Include ~/.colima/ssh_config` at the
     top. OpenSSH uses first-match-wins: verify `~/.ssh/config` is actually
     linked and nothing in `~/.colima/ssh_config` or `/etc/ssh/ssh_config`
     overrides `ObscureKeystrokeTiming` or other options.
3. **Network RTT and jitter**
   - High jitter (`stddev`) feels choppier than steady ~20 ms RTT, especially
     over Wi-Fi (or macOS AWDL / AirDrop / router WMM).
4. **Ghostty vs. kitty client-side rendering / input pacing**
   - `kitty.conf` sets `repaint_delay 6` (for 120 Hz) and `wayland_enable_ime no`.
   - Ghostty defaults to `window-vsync = true`. On a 60 Hz external monitor,
     vsync quantizes ~19 ms SSH echo to 16.7 ms frame boundaries (~33–50 ms
     total), which feels uneven compared to local typing or 120 Hz. (Note:
     Ghostty docs warn against `window-vsync = false` on macOS 14.4+ /
     DisplayLink due to stability issues, so check refresh rate and compare
     against kitty first.)
   - Check Ghostty version, whether macOS Secure Keyboard Entry is active, and
     whether `window-colorspace = display-p3` or `font-thicken = true` makes any
     measurable difference.
5. **tmux `sync` (DEC mode 2026) and remote shell/TUI overhead**
   - `tmux.conf` enables `xterm-ghostty:RGB:extkeys:sync`. Usually fine, but
     split TCP packets over lossy Wi-Fi delay frame flush until `\e[?2026l`.
   - Compare typing in raw `cat` vs `fish` (autosuggestions + syntax
     highlighting per keystroke) vs inside `tmux` vs bypassing `tmux`
     (`INITD_TMUX_AUTO_ATTACH=0`).

*(Minor unrelated cleanup noted: `shared/configs/ghostty/.config/ghostty/config`
sets `shell-integration = fish`, whereas `dev-box.conf` runs
`command = sh -c '... ssh dev ...'`; `shell-integration = detect` is cleaner.)*

## Diagnostic commands to run on the Mac

```bash
# 1. Environment & versions
sw_vers
ssh -V
ghostty --version
ls -la ~/.ssh/config ~/.config/ghostty ~/.config/ghostty-dev-box.conf

# 2. Verify effective SSH options for `dev`
ssh -G dev | grep -Ei '^(hostname|obscurekeystroketiming|ipqos|control|compression|ciphers|kexalgorithms|serveralive)'

# 3. Check if a ControlMaster socket is active and what's sharing it
ls -la ~/.ssh/cm-* 2>/dev/null
ssh -O check dev 2>&1

# 4. Measure network RTT & jitter to the dev box
ping -c 20 videv.exe.xyz

# 5. A/B tests (interactive feel):
#    a) Bypass ControlMaster + clear IPQoS DSCP markings:
ssh -S none -o ControlMaster=no -o IPQoS=none dev
#    b) Try explicit lowdelay vs af21 vs none if IPQoS makes a difference:
ssh -S none -o ControlMaster=no -o IPQoS=af21,cs1 dev
#    c) Run the exact same command in kitty vs Ghostty to separate
#       terminal rendering/input latency from SSH/network latency.
#    d) Inside the session, compare raw `cat` (no fish/tmux redraw) vs fish.
```
