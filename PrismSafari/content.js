// Tells Prism which site is on screen: only its name, never the page or address.
(() => {
  const api = globalThis.browser ?? globalThis.chrome;
  const report = () => {
    if (document.visibilityState !== "visible" || !location.hostname) return;
    Promise.resolve(api.runtime.sendMessage({ host: location.hostname })).catch(() => {});
  };
  document.addEventListener("visibilitychange", report);
  window.addEventListener("pageshow", report);
  // The status lasts ten minutes, so keep it while the page stays open.
  setInterval(report, 4 * 60 * 1000);
  report();
})();
