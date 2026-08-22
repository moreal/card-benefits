import solid from "@solidjs/vite-plugin";
import { defineConfig } from "vitest/config";

// The web app is a projection of the engine; all money math happens behind /api.
const apiProxy = {
  "/api": {
    target: "http://127.0.0.1:8080",
    changeOrigin: true,
    rewrite: (path: string) => path.replace(/^\/api/, ""),
  },
};

export default defineConfig({
  // Default base is "/" (local dev/preview). GitHub Pages project sites
  // serve from /<repo>/ instead; deploy-web.yml builds with `--base` to
  // override this without needing Node types here.
  plugins: [solid()],
  resolve: {
    // Mirrors tsconfig `paths`: `~/x` → `src/x`.
    alias: { "~": "/src" },
  },
  server: { proxy: apiProxy },
  preview: { proxy: apiProxy },
  test: {
    environment: "jsdom",
    include: ["src/**/*.test.{ts,tsx}"],
    server: {
      // The router ships `.jsx` sources under the `solid` export condition;
      // inline it so Vite compiles it (the pnpm linker stores it as
      // `@solidjs-router-…`, hence the loose match).
      deps: { inline: [/@solidjs[\\/-]router/] },
    },
  },
});
