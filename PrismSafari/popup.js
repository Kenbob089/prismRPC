const api = globalThis.browser ?? globalThis.chrome;
const element = (id) => document.getElementById(id);

async function show() {
  const { code, last } = await api.storage.local.get(["code", "last"]);
  element("state").textContent = code ? "Connected to Prism" : "Not connected";
  element("status").textContent = code
    ? last?.text ?? "Open a website."
    : "In Prism, open Settings, then Website detection, and tap Connect Safari.";
}

// A switch for the site in the tab behind this popup.
async function siteSwitch() {
  const [tab] = await api.tabs.query({ active: true, currentWindow: true });
  if (!tab) return;
  let host;
  try {
    host = await api.tabs.sendMessage(tab.id, { ask: "host" });
  } catch {
    return; // a start page or other page without a site
  }
  if (!host) return;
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
    await api.tabs.sendMessage(tab.id, { ask: "report" }).catch(() => {});
    setTimeout(show, 1500);
  });
}

element("open").addEventListener("click", async () => {
  await api.tabs.update({ url: "prism://open" });
  window.close();
});

show();
siteSwitch();
