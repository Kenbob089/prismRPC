const api = globalThis.browser ?? globalThis.chrome;
const field = document.getElementById("code");
const status = document.getElementById("status");

async function show() {
  const { code, last } = await api.storage.local.get(["code", "last"]);
  field.value = code ?? "";
  status.textContent = last?.text ?? (code ? "Saved. Open a website." : "");
}

document.getElementById("save").addEventListener("click", async () => {
  const code = field.value.trim();
  await api.storage.local.remove("last");
  await api.storage.local.set({ code });
  status.textContent = code ? "Saved. Reload the page you're on." : "Removed.";
});

show();
