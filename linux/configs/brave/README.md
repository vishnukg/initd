# Brave on Linux

Close Brave, then run `bash linux/hooks.sh brave` from the repository.
Full Linux bootstrap also applies these settings when Brave is installed.

`appearance.json` makes Brave's text match Firefox's (`linux/configs/firefox`,
140% zoom), measured side by side on 2026-12-31:

- `interfaceScale` (`--force-device-scale-factor`) sizes the tabs, address bar
  and menus. Brave has no CSS for them. On Wayland the flag multiplies with the
  monitor's scale rather than replacing it. 1.2 draws the tabs, which follow the
  system font, at the same size as Firefox's. The address bar is fixed at 14px
  instead, so it comes out about 7% smaller than Firefox's 18px; 1.2857 (18/14)
  matches it but makes the tabs 7% too large, and was dropped as a little big.
- `pageZoom` is the size pages end up at. The interface scale enlarges pages
  too, so the zoom written to the profile is `pageZoom / interfaceScale`, and
  Brave's own zoom menu shows about 117%.
- `fontSize`, `monospaceFontSize` and `fonts` are Firefox's defaults, with the
  families left to Fontconfig. Themes are unchanged.

One difference stays: Shields' fingerprinting protection hides `Arial`, so a page
asking for it gets its next font, where Firefox draws Liberation Sans.

Brave stores its profile in the Chromium layout (`Local State`, `Preferences`),
so the same keys Chrome used apply unchanged.

`preferences.json` is the rest of a hand-configured profile, captured on
2026-11-05 as dotted preference paths (diff a fresh profile's `Preferences`
against the configured one to add more):

- Leo (the AI assistant): toolbar button, context menu, autocomplete and tab
  organisation off; its sidebar entry hidden.
- Brave Rewards button, Wallet icon, side panel button and the new-tab page's
  background, Brave News, Rewards and Talk cards off; Brave News not opted in.
- Wide address bar showing full URLs (no elision); system title bar and
  borders instead of Brave's own frame.
- Google as the search engine in normal and private windows. The two
  dictionaries are what Brave itself wrote for that choice, minus the identifiers
  of the source profile and the values Brave resets at every start (the icon
  address, and navigation prefetch in normal windows). Page preloading needs no
  entry: it is off by default in Brave, which drops the setting from the file.

`local-state.json` turns off P3A, the daily usage ping, metrics reporting, and
background mode, and enables Memory Saver (browser-wide, in `Local State`).

Extensions are not installable from these files; sign in and add them by
hand: 1Password, uBlock Origin Lite, React Developer Tools, and the others on
the configured machine.

The setup command updates the user desktop launcher, including its new-window
and private-window actions, with `--ozone-platform-hint=auto` (native Wayland,
per-monitor scaling), the interface scale, and
`--enable-features=OverlayScrollbar:mode/overlay`, which draws scrollbars over the
page and only while it scrolls (Chromium keeps them always visible on Linux
otherwise). It is a launcher flag rather than a `brave://flags` choice because
those are saved by position in a list that changes between versions.
`whatsapp.desktop` carries the same flags, because the launcher that starts Brave
first sets them for every window. A Brave started from a terminal needs them
typed out.

Profile settings apply to Brave's last-used profile. Existing site zoom overrides
are preserved. Brave must be closed so it cannot overwrite the preferences.
Changed files are backed up beside the originals. Private Brave profile data
is never stored in this repository.
