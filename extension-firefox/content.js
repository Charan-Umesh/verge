(() => {
  const SSE_URL = "http://127.0.0.1:47621/events";
  let source = null;
  let activeBar = null;
  let activePlayer = null;
  let hideTimer = null;

  // Ordered per-site progress-bar selectors (most specific first)
  const SITE_SELECTORS = [
    // YouTube
    { host: "youtube.com", player: ".html5-video-player.playing-mode, #movie_player, .html5-video-player", bar: ".ytp-progress-bar", revealClass: "ytp-autohide" },
    // Crunchyroll (Vilos player + embedded iframe player)
    { host: "crunchyroll.com", player: "#velocity-controls-package, [data-testid='vilos-root'], .video-player, body", bar: "[data-testid='vilos-progress_bar'], [data-testid='progress-bar'], [class*='progressBar'], [class*='seekBar'], [class*='scrubber']" },
    // Twitch
    { host: "twitch.tv", player: ".video-player__container, .video-player, body", bar: "[data-a-target='player-seekbar'], .seekbar-interaction-area, [class*='seekbar']" },
    // Netflix
    { host: "netflix.com", player: ".watch-video--player-view, .VideoContainer, body", bar: "[data-uia='timeline'], .scrubber-bar, [data-uia='timeline-bar']" },
    // Vimeo
    { host: "vimeo.com", player: ".vp-player-ui-container, .player, body", bar: ".vp-progress, [data-progress-bar]" },
    // Prime Video
    { host: "primevideo.com", player: ".webPlayerSDKContainer, body", bar: ".atvwebplayersdk-seekbar-container, [class*='seekbar']" },
    { host: "amazon.com", player: ".webPlayerSDKContainer, body", bar: ".atvwebplayersdk-seekbar-container, [class*='seekbar']" },
    // Disney+
    { host: "disneyplus.com", player: "body", bar: "progress-bar, .slider-container, [class*='progress-bar']" },
    // Plex / Jellyfin
    { host: "plex.tv", player: "body", bar: "[class*='SeekBar'], [role='slider']" },
    // Generic fallback for any HTML5 player
    { host: "", player: "body", bar: "[role='slider'][aria-label*='seek' i], [role='slider'][aria-label*='progress' i], .vjs-progress-holder, .plyr__progress, .jw-slider-time, [class*='seekbar' i], [class*='progress-bar' i]" }
  ];

  function findPlayerAndBar() {
    const host = location.hostname;
    for (const rule of SITE_SELECTORS) {
      if (rule.host && !host.includes(rule.host)) continue;
      const players = document.querySelectorAll(rule.player);
      for (const player of players) {
        const bars = player.querySelectorAll(rule.bar);
        for (const bar of bars) {
          const rect = bar.getBoundingClientRect();
          if (rect.width >= 80 && rect.height >= 2) {
            return { player, bar, revealClass: rule.revealClass };
          }
        }
      }
    }
    return null;
  }

  function dispatchPointer(el, type, clientX, clientY) {
    const opts = {
      bubbles: true,
      cancelable: true,
      view: window,
      clientX,
      clientY,
      screenX: clientX,
      screenY: clientY
    };
    if (type.startsWith("pointer")) {
      el.dispatchEvent(new PointerEvent(type, { ...opts, pointerType: "mouse" }));
    } else {
      el.dispatchEvent(new MouseEvent(type, opts));
    }
  }

  function showPreviewAt(progress) {
    const found = findPlayerAndBar();
    if (!found) return;
    const { player, bar, revealClass } = found;

    const rect = bar.getBoundingClientRect();
    if (rect.width <= 0 || rect.height <= 0) return;

    activePlayer = player;
    activeBar = bar;
    if (revealClass) {
      player.classList.remove(revealClass);
    }
    if (hideTimer) {
      clearTimeout(hideTimer);
      hideTimer = null;
    }

    const clamped = Math.max(0, Math.min(1, progress));
    const clientX = rect.left + rect.width * clamped;
    const clientY = rect.top + rect.height / 2;

    // Wake player controls on sites like Crunchyroll / Netflix / Twitch that listen on the player container
    dispatchPointer(player, "mousemove", clientX, clientY);
    dispatchPointer(bar, "pointerenter", clientX, clientY);
    dispatchPointer(bar, "mouseenter", clientX, clientY);
    dispatchPointer(bar, "mouseover", clientX, clientY);
    dispatchPointer(bar, "pointermove", clientX, clientY);
    dispatchPointer(bar, "mousemove", clientX, clientY);
  }

  function hidePreview() {
    if (activeBar) {
      const rect = activeBar.getBoundingClientRect();
      const x = rect.left;
      const y = rect.bottom + 24;
      dispatchPointer(activeBar, "pointerleave", x, y);
      dispatchPointer(activeBar, "mouseleave", x, y);
      dispatchPointer(activeBar, "mouseout", x, y);
    }
    hideTimer = setTimeout(() => {
      activeBar = null;
      activePlayer = null;
    }, 600);
  }

  function connect() {
    if (source) return;
    try {
      source = new EventSource(SSE_URL);
    } catch {
      return;
    }

    source.onmessage = (event) => {
      let msg;
      try {
        msg = JSON.parse(event.data);
      } catch {
        return;
      }
      if (msg.type === "scrub" && typeof msg.progress === "number") {
        showPreviewAt(msg.progress);
      } else if (msg.type === "end" || msg.type === "cancel") {
        hidePreview();
      }
    };

    source.onerror = () => {
      if (source) {
        source.close();
        source = null;
      }
      setTimeout(connect, 3000);
    };
  }

  connect();
})();
