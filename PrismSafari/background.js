const api = globalThis.browser ?? globalThis.chrome;
const SERVER = "https://prism-bridge.kenbob.workers.dev";
const AGAIN = 5 * 1000; // a page often reports itself more than once

const messages = {
  200: (host) => (host ? `Showing ${host}` : "This site is hidden."),
  403: () => "Turn on Website detection in Prism, or tap Connect Safari again.",
};

// Private tabs are never reported.
api.runtime.onMessage.addListener((message, sender) => {
  if (message?.host && !sender.tab?.incognito) send(message.host);
});

async function send(host) {
  const { code, last, off = [] } = await api.storage.local.get(["code", "last", "off"]);
  if (!code) return;
  // A site switched off is never sent; the server is only told to drop the last one.
  const shown = off.includes(host.replace(/^www\./, "")) ? null : host;
  if (last && last.ok && last.host === shown && Date.now() - last.at < AGAIN) return;
  let text;
  let ok = false;
  try {
    const response = await fetch(`${SERVER}/site`, {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Prism-Key": code },
      body: JSON.stringify({ host: shown }),
    });
    ok = response.ok;
    text = messages[response.status]?.(shown) ?? `The Prism server answered ${response.status}.`;
  } catch {
    text = "Couldn't reach the Prism server.";
  }
  await api.storage.local.set({ last: { host: shown, ok, text, at: Date.now() } });
}
