import { defineConfig } from "vite";

export default defineConfig({
  server: {
    proxy: {
      // The web app is a projection of the engine; all money math happens behind /api.
      "/api": {
        target: "http://127.0.0.1:8080",
        changeOrigin: true,
        rewrite: (path) => path.replace(/^\/api/, ""),
      },
    },
  },
});
