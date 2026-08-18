import { memoryHistory } from "@solidjs/router";
import { cleanup, render, screen } from "@solidjs/testing-library";
import { afterEach, describe, expect, it, vi } from "vitest";

import { App } from "~/App";

const cards = [
  {
    card_id: "shinhan-happy",
    display_name: "신한카드 국민행복",
    issuer: "신한카드",
    verification_status: "verified",
    compiled: true,
    needs_assumptions: false,
    unresolved: [],
    source_status: "current",
  },
];

/** Minimal engine stub: only what the cards page and header ask for. */
function stubFetch() {
  return vi.fn((input: RequestInfo | URL) => {
    const url =
      typeof input === "string"
        ? input
        : input instanceof URL
          ? input.href
          : input.url;
    const json = (body: unknown) =>
      Promise.resolve(
        new Response(JSON.stringify(body), {
          status: 200,
          headers: { "content-type": "application/json" },
        }),
      );
    if (url.endsWith("/api/version"))
      return json({
        engine_version: "0.1.0",
        surface_dsl_version: 1,
        core_semantics_version: 1,
        compiler_version: "0.1.0",
      });
    if (url.endsWith("/api/cards")) return json({ cards });
    return Promise.resolve(new Response("not found", { status: 404 }));
  });
}

describe("App", () => {
  afterEach(() => {
    cleanup();
    vi.unstubAllGlobals();
  });

  it("routes to the cards page and renders engine data through the providers", async () => {
    vi.stubGlobal("fetch", stubFetch());
    render(() => <App history={memoryHistory("/cards")} />);
    expect(await screen.findByText("신한카드 국민행복")).toBeTruthy();
    expect(await screen.findByText(/engine 0\.1\.0/)).toBeTruthy();
    const active = document.querySelector("nav a.active");
    expect(active?.textContent).toBe("카드");
    expect(active?.getAttribute("href")).toBe("/cards");
  });

  it("falls back to the pattern page for unknown routes", async () => {
    vi.stubGlobal("fetch", stubFetch());
    render(() => <App history={memoryHistory("/nope")} />);
    expect(
      await screen.findByText("내 소비 패턴으로 카드 고르기"),
    ).toBeTruthy();
  });
});
