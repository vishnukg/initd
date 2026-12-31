// The managed Firefox prefs; the default page zoom is separate (it lives in
// content-prefs.sqlite, see linux/setup-apps.mjs:setDefaultZoom).
// Linked into the active profile by `linux/setup-apps.mjs firefox`; read at
// startup, so it needs a Firefox restart.
//
// Toolbar text size is NOT set here: ui.textScaleFactor scales the toolbar's
// boxes and icons but barely its text (measured on 159: 100 -> 160 left
// "example.org" in the address bar almost unchanged), and the ui.font.*.size
// prefs have no effect at all. chrome/userChrome.css sets the font size
// directly instead, and pages are sized by the default zoom alone.
// Pinned at its default of 100 rather than omitted: an earlier user.js set it
// to 115 and then 130, and dropping a line never resets a pref Firefox has
// already saved to prefs.js.
user_pref("ui.textScaleFactor", 100);

// Normal UI density (0 normal, 1 compact): compact capped the address bar and
// tabs at a height that left the toolbar text (then 18px) looking cramped and small,
// so the toolbar now gets normal density's taller rows and padding. Pinned
// rather than omitted, since an earlier user.js set it to 1. compactmode.show
// keeps "Compact" offered in Customize Toolbar → Density to switch back by hand.
user_pref("browser.uidensity", 0);
user_pref("browser.compactmode.show", true);

// Load chrome/userChrome.css, which hides Firefox's own minimise/maximise/close
// buttons so Hyprland's border and rounding are the only window decoration,
// and sets the toolbar's font size.
user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);

// Pinned back to Firefox's stock Linux defaults (Fontconfig resolves generic
// families via linux/configs/fontconfig/fonts.conf): an earlier edit wrote
// custom font families, and dropping lines never resets prefs already saved in
// prefs.js.
user_pref("font.default.x-western", "serif");
user_pref("font.name.serif.x-western", "serif");
user_pref("font.name.sans-serif.x-western", "sans-serif");
user_pref("font.name.monospace.x-western", "monospace");
user_pref("font.name.serif.x-unicode", "serif");
user_pref("font.name.sans-serif.x-unicode", "sans-serif");
user_pref("font.name.monospace.x-unicode", "monospace");

// ── GPU / Wayland / Intel VA-API (120 Hz compositing) ────────────────────────
// Keep WebRender and zero-copy DMA-BUF active on Wayland, cache compiled GPU
// shaders on disk, and route video decode through Intel's VA-API driver.
user_pref("gfx.webrender.all", true);
user_pref("gfx.webrender.precache-shaders", true);
user_pref("widget.dmabuf.force-enabled", true);
user_pref("media.rdd-ffmpeg.enabled", true);
user_pref("gfx.canvas.accelerated.cache-items", 4096);
user_pref("gfx.canvas.accelerated.cache-size", 512);
user_pref("gfx.content.skia-font-cache-size", 20);

// ── Faster page rendering, networking & memory cache ─────────────────────────
// Paint immediately as bytes arrive instead of waiting 250 ms, allow more
// concurrent connections per host, keep a generous RAM cache for instant
// back/forward and tab switches, and write session restore less frequently.
user_pref("nglayout.initialpaint.delay", 0);
user_pref("nglayout.initialpaint.delay_in_oopif", 0);
user_pref("network.http.max-connections", 1800);
user_pref("network.http.max-persistent-connections-per-server", 10);
user_pref("network.http.max-urgent-start-excessive-connections-per-host", 5);
user_pref("network.http.pacing.requests.enabled", false);
user_pref("network.dnsCacheEntries", 1000);
user_pref("network.dnsCacheExpiration", 3600);
user_pref("network.ssl_tokens_cache_capacity", 10240);
user_pref("network.http.speculative-parallel-limit", 6);
user_pref("browser.cache.memory.capacity", 524288);
user_pref("image.mem.decode_bytes_at_a_time", 32768);
user_pref("browser.sessionstore.interval", 60000);

// ── Snappy 120 Hz scrolling & zero-lag fullscreen ────────────────────────────
// macOS-like spring physics for smooth 120 Hz scrolling; instant fullscreen
// video with no fade-to-black delay or overlay banner.
user_pref("general.smoothScroll.msdPhysics.enabled", true);
user_pref("general.smoothScroll.msdPhysics.continuousMotionMaxDeltaMS", 12);
user_pref("general.smoothScroll.msdPhysics.motionBeginSpringConstant", 600);
user_pref("general.smoothScroll.msdPhysics.regularSpringConstant", 650);
user_pref("general.smoothScroll.msdPhysics.slowdownMinDeltaMS", 25);
user_pref("general.smoothScroll.msdPhysics.slowdownSpringConstant", 250);
user_pref("full-screen-api.transition-duration.enter", "0 0");
user_pref("full-screen-api.transition-duration.leave", "0 0");
user_pref("full-screen-api.warning.timeout", 0);

// ── No sponsored stories or telemetry ────────────────────────────────────────
user_pref("browser.newtabpage.activity-stream.feeds.section.topstories", false);
user_pref("browser.newtabpage.activity-stream.feeds.telemetry", false);
user_pref("browser.newtabpage.activity-stream.telemetry", false);
user_pref("toolkit.telemetry.unified", false);
user_pref("toolkit.telemetry.enabled", false);
user_pref("datareporting.healthreport.uploadEnabled", false);
// The daily usage ping and studies have switches of their own.
user_pref("datareporting.usage.uploadEnabled", false);
user_pref("app.shield.optoutstudies.enabled", false);
