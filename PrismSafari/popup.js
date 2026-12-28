const api = globalThis.browser ?? globalThis.chrome;
const element = (id) => document.getElementById(id);

const SERVER = "https://prism-bridge.kenbob.workers.dev";

async function show() {
  const [tab] = await api.tabs.query({ active: true, currentWindow: true });
  if (tab?.url?.startsWith(`${SERVER}/`)) {
    element("state").textContent = "Prism page";
    element("status").textContent = "This is a Prism page, so it's ignored.";
    return;
  }
  const { code, last } = await api.storage.local.get(["code", "last"]);
  element("state").textContent = code ? "Connected to Prism" : "Not connected";
  element("status").textContent = code
    ? last?.text ?? "Open a website."
    : "In Prism, open Settings, then Website detection, and tap Connect Safari.";
}

// A switch for the site in the tab behind this popup.
async function siteSwitch() {
  const [tab] = await api.tabs.query({ active: true, currentWindow: true });
  let host = "";
  try {
    // From the tab itself, so it works on pages opened before the extension was on.
    const address = new URL(tab?.url);
    if (/^https?:$/.test(address.protocol)) host = address.hostname;
  } catch {
    return; // a start page or other page without a site
  }
  if (!host || tab.url.startsWith(`${SERVER}/`)) return;
  const name = host.replace(/^www\./, "");
  const { off = [] } = await api.storage.local.get("off");
  element("host").textContent = `Show ${name}`;
  element("show").checked = !off.includes(name);
  element("site").hidden = false;
  element("show").addEventListener("change", async () => {
    const { off = [] } = await api.storage.local.get("off");
    const rest = off.filter((other) => other !== name);
    await api.storage.local.set({ off: element("show").checked ? rest : [...rest, name] });
    await api.storage.local.remove("last");
    // Said to the background script, which knows the switch has just changed.
    api.runtime.sendMessage({ check: true }).catch(() => {});
    setTimeout(show, 1500);
  });
}

element("open").addEventListener("click", async () => {
  await api.tabs.update({ url: "prism://open" });
  window.close();
});

show();
siteSwitch();
