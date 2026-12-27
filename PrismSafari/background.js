const api = globalThis.browser ?? globalThis.chrome;
const SERVER = "https://prism-bridge.kenbob.workers.dev";
const AGAIN = 20 * 1000; // a page often reports itself more than once

const messages = {
  200: (host) => `Showing ${host}`,
  403: () => "Turn on Website detection in Prism, or tap Connect Safari again.",
  409: () => "Turn on Stay online in Prism and send a status.",
};

// Private tabs are never reported.
api.runtime.onMessage.addListener((message, sender) => {
  if (message?.host && !sender.tab?.incognito) send(message.host);
});

async function send(host) {
  const { code, last } = await api.storage.local.get(["code", "last"]);
  if (!code) return;
  if (last && last.ok && last.host === host && Date.now() - last.at < AGAIN) return;
  let text;
  let ok = false;
  try {
    const response = await fetch(`${SERVER}/site`, {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Prism-Key": code },
      body: JSON.stringify({ host }),
    });
    ok = response.ok;
    text = messages[response.status]?.(host) ?? `The Prism server answered ${response.status}.`;
  } catch {
    text = "Couldn't reach the Prism server.";
  }
  await api.storage.local.set({ last: { host, ok, text, at: Date.now() } });
}
