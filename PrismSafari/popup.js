const api = globalThis.browser ?? globalThis.chrome;

async function show() {
  const { code, last } = await api.storage.local.get(["code", "last"]);
  document.getElementById("state").textContent = code ? "Connected to Prism" : "Not connected";
  document.getElementById("status").textContent = code
    ? last?.text ?? "Open a website."
    : "In Prism, open Settings, then Website detection, and tap Connect Safari.";
}

show();
