/// <reference types="vite/client" />

interface ImportMetaEnv {
  // Origin of the card-api server (no trailing slash, no `/api` suffix —
  // the API mounts its routes at the root). Unset in local dev, where the
  // Vite dev/preview server proxies `/api` to CardApi.hs's route root
  // instead (see vite.config.ts).
  readonly VITE_API_BASE_URL?: string;
}
