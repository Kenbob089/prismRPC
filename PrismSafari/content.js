// Tells Prism which site is on screen: only its name, never the page or address.
(() => {
  const api = globalThis.browser ?? globalThis.chrome;
  const SERVER = "https://prism-bridge.kenbob.workers.dev";

  // Prism's "Connect Safari" button opens this page with the code after the #.
  async function connect() {
    const code = location.hash.slice(1);
    if (!/^\d{1,24}\.[0-9a-f-]{36}$/.test(code)) return;
    const say = (text) => {
      const note = document.getElementById("prism");
      if (note) note.textContent = text;
    };
    const saved = (await api.storage.local.get("code")).code;
    // A made-up or old link shouldn't be offered for connecting.
    try {
      const check = await fetch("/site/check", { headers: { "X-Prism-Key": code } });
      if (check.status === 403) {
        say("This link isn't valid, or you don't have access. Open Prism and tap Connect Safari.");
        return;
      }
    } catch {
      // Can't tell right now; the confirmation below still applies.
    }
    const done = () => {
      const note = document.getElementById("prism");
      if (note) note.dataset.done = "1";
    };
    // Asked here, so a link from someone else can't quietly send them your sites.
    if (saved !== code && !window.confirm(
      "Connect Safari to Prism?\n\nOnly tap OK if you just tapped Connect Safari in your own Prism app. " +
      "The sites you visit will show on that account's Discord status.")) {
      done();
      say("Not connected.");
      return;
    }
    await api.storage.local.remove("last");
    await api.storage.local.set({ code });
    history.replaceState(null, "", location.pathname);
    done();
    say("Connected. You can close this page.");
  }

  if (location.origin === SERVER) {
    if (location.pathname === "/connect") connect();
    return;
  }

  const report = () => {
    if (document.visibilityState !== "visible" || !location.hostname) return;
    Promise.resolve(api.runtime.sendMessage({ host: location.hostname })).catch(() => {});
  };
  // Said again shortly after, in case leaving another app cleared the status meanwhile.
  let again;
  const arrive = () => {
    report();
    clearTimeout(again);
    again = setTimeout(report, 8000);
  };
  // Leaving the page (another app, tab or a lock) takes the website down shortly after,
  // unless another page reports first.
  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "visible") return arrive();
    clearTimeout(again);
    if (location.hostname) Promise.resolve(api.runtime.sendMessage({ away: location.hostname })).catch(() => {});
  });
  window.addEventListener("pageshow", arrive);
  window.addEventListener("focus", arrive);
  // The status lasts ten minutes, so keep it while the page stays open.
  setInterval(report, 4 * 60 * 1000);
  arrive();
})();
