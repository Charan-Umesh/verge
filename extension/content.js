(() => {
  const SSE_URL = "http://127.0.0.1:47621/events";
  let source = null;
  let activePlayer = null;
  let hideTimer = null;

  function findPlayer() {
    return (
      document.querySelector(".html5-video-player.playing-mode") ||
      document.querySelector("#movie_player") ||
      document.querySelector(".html5-video-player")
    );
  }

  function showPreviewAt(progress) {
    const player = findPlayer();
    if (!player) return;
    const bar = player.querySelector(".ytp-progress-bar");
    if (!bar) return;

    const rect = bar.getBoundingClientRect();
    if (rect.width <= 0 || rect.height <= 0) return;

    activePlayer = player;
    player.classList.remove("ytp-autohide");
    if (hideTimer) {
      clearTimeout(hideTimer);
      hideTimer = null;
    }

    const clamped = Math.max(0, Math.min(1, progress));
    const clientX = rect.left + rect.width * clamped;
    const clientY = rect.top + rect.height / 2;

    const opts = {
      bubbles: true,
      cancelable: true,
      view: window,
      clientX,
      clientY,
      screenX: clientX,
      screenY: clientY
    };

    bar.dispatchEvent(new MouseEvent("mouseenter", opts));
    bar.dispatchEvent(new MouseEvent("mouseover", opts));
    bar.dispatchEvent(new PointerEvent("pointermove", { ...opts, pointerType: "mouse" }));
    bar.dispatchEvent(new MouseEvent("mousemove", opts));
  }

  function hidePreview() {
    if (!activePlayer) return;
    const player = activePlayer;
    const bar = player.querySelector(".ytp-progress-bar");
    if (bar) {
      const rect = bar.getBoundingClientRect();
      const opts = { bubbles: true, cancelable: true, view: window, clientX: rect.left, clientY: rect.bottom + 20 };
      bar.dispatchEvent(new PointerEvent("pointerleave", { ...opts, pointerType: "mouse" }));
      bar.dispatchEvent(new MouseEvent("mouseleave", opts));
      bar.dispatchEvent(new MouseEvent("mouseout", opts));
    }
    hideTimer = setTimeout(() => {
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
