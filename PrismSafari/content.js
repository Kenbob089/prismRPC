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
    // Asked here, so a link from someone else can't quietly send them your sites.
    if (saved !== code && !window.confirm(
      "Connect Safari to Prism?\n\nOnly tap OK if you just tapped Connect Safari in your own Prism app. " +
      "The sites you visit will show on that account's Discord status.")) {
      say("Not connected.");
      return;
    }
    await api.storage.local.remove("last");
    await api.storage.local.set({ code });
    history.replaceState(null, "", location.pathname);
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
  // The popup asks which site this is, and has it reported after a switch is flipped.
  api.runtime.onMessage.addListener((message, sender, reply) => {
    if (message?.ask === "host") reply(location.hostname);
    if (message?.ask === "report") report();
  });
  document.addEventListener("visibilitychange", arrive);
  window.addEventListener("pageshow", arrive);
  // The status lasts ten minutes, so keep it while the page stays open.
  setInterval(report, 4 * 60 * 1000);
  arrive();
})();
