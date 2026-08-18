import { createRoot, createSignal, flush } from "solid-js";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { createDebounced } from "~/state/debounce";

describe("createDebounced", () => {
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => vi.useRealTimers());

  it("takes the initial value synchronously and coalesces later writes", () => {
    // Primitives need an owner; writes happen outside the owned scope (as
    // event handlers would) so the dev-mode owned-write guard stays quiet.
    const { n, setN, d, dispose } = createRoot((dispose) => {
      const [n, setN] = createSignal(1);
      const d = createDebounced(n, 300);
      return { n, setN, d, dispose };
    });
    expect(d()).toBe(1);
    setN(2);
    flush();
    expect(n()).toBe(2);
    expect(d()).toBe(1);
    vi.advanceTimersByTime(200);
    setN(3);
    flush();
    vi.advanceTimersByTime(200);
    flush();
    expect(d()).toBe(1); // still within the quiet window since the last write
    vi.advanceTimersByTime(150);
    flush();
    expect(d()).toBe(3);
    dispose();
  });
});
