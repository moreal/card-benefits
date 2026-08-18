import { formatVersion, type VersionInfo } from "./version";

const app = document.querySelector<HTMLElement>("#app");

async function render(): Promise<void> {
  if (!app) return;
  app.innerHTML = `<h1>Card Benefit Analysis</h1><p id="version">loading engine version…</p>`;
  const el = app.querySelector<HTMLElement>("#version");
  try {
    const res = await fetch("/api/version");
    const info = (await res.json()) as VersionInfo;
    if (el) el.textContent = formatVersion(info);
  } catch {
    if (el) el.textContent = "engine unavailable";
  }
}

void render();
