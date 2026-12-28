const api = globalThis.browser ?? globalThis.chrome;
const SERVER = "https://prism-bridge.kenbob.workers.dev";
const AGAIN = 5 * 1000; // a page often reports itself more than once

const messages = {
  200: (host) => (host ? `Showing ${host}` : "This site is hidden, so Discord shows just Safari."),
  403: () => "Nothing is showing. Check that Prism is on and not paused, with Website detection on.",
};

// Private tabs are never reported.
api.runtime.onMessage.addListener((message, sender) => {
  if (message?.host && !sender.tab?.incognito) send(message.host);
  if (message?.away && !sender.tab?.incognito) leave(message.away);
  if (message?.check) lookAtFront();
});

// Which tab is in front is watched here too, so switching to one that is
// already loaded counts.
function tabInFront(tab) {
  if (!tab?.active || tab.incognito || !tab.url) return;
  let address;
  try {
    address = new URL(tab.url);
  } catch {
    return;
  }
  if (!/^https?:$/.test(address.protocol) || !address.hostname || address.origin === SERVER) return;
  send(address.hostname);
}

async function lookAtFront() {
  const [tab] = await api.tabs.query({ active: true, lastFocusedWindow: true });
  tabInFront(tab);
}

api.tabs.onActivated.addListener(async ({ tabId }) => tabInFront(await api.tabs.get(tabId)));
api.tabs.onUpdated.addListener((id, change, tab) => {
  if (change.url || change.status === "complete") tabInFront(tab);
});
api.windows?.onFocusChanged.addListener((windowId) => {
  if (windowId !== api.windows.WINDOW_ID_NONE) lookAtFront();
});

// A switched-off site is shown as plain Safari, and its name is never sent.
const nameFor = (host, off) => (off.includes(host.replace(/^www\./, "")) ? null : host);

async function post(code, body) {
  return fetch(`${SERVER}/site`, {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-Prism-Key": code },
    body: JSON.stringify(body),
  });
}

async function leave(host) {
  const { code, off = [] } = await api.storage.local.get(["code", "off"]);
  if (!code) return;
  // Forgotten, so coming straight back is reported again.
  await api.storage.local.remove("last");
  try {
    await post(code, { left: nameFor(host, off) });
  } catch {
    // The server lets the website lapse by itself.
  }
}

async function send(host) {
  const { code, last, off = [] } = await api.storage.local.get(["code", "last", "off"]);
  if (!code) return;
  const shown = nameFor(host, off);
  if (last && last.ok && last.host === shown && Date.now() - last.at < AGAIN) return;
  let text;
  let ok = false;
  try {
    const response = await post(code, shown ? { host: shown } : { host: null, hidden: true });
    ok = response.ok;
    text = messages[response.status]?.(shown) ?? `The Prism server answered ${response.status}.`;
  } catch {
    text = "Couldn't reach the Prism server.";
  }
  await api.storage.local.set({ last: { host: shown, ok, text, at: Date.now() } });
}
