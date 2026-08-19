import type { RouterHistory } from "@solidjs/router";
import { Errored, Loading, untrack } from "solid-js";

import { ErrorPanel } from "~/components/common/ErrorPanel";
import { Footer } from "~/components/layout/Footer";
import { Header } from "~/components/layout/Header";
import { createAppRouter } from "~/router";
import { AppStateProvider } from "~/state/app";
import { EngineProvider } from "~/state/engine";

export function App(props: { history?: RouterHistory }) {
  // The router is created once; the history adapter is not a reactive input.
  const Router = createAppRouter(untrack(() => props.history));
  return (
    <EngineProvider>
      <AppStateProvider>
        <Router>
          {(route) => (
            <>
              <Header />
              <main
                id="content"
                class={{ wide: route.location.pathname === "/pattern" }}
              >
                <Errored
                  fallback={(err, reset) => (
                    <ErrorPanel error={err()} onRetry={reset} />
                  )}
                >
                  <Loading fallback={<p class="muted">Loading…</p>}>
                    {route.children}
                  </Loading>
                </Errored>
              </main>
              <Footer />
            </>
          )}
        </Router>
      </AppStateProvider>
    </EngineProvider>
  );
}
