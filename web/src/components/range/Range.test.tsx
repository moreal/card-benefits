import { cleanup, render } from "@solidjs/testing-library";
import { afterEach, describe, expect, it } from "vitest";

import { Range1D } from "~/components/range/Range1D";
import { Range2D } from "~/components/range/Range2D";
import { colorFor, intervalAt } from "~/range/colors";
import { range } from "~/test/results-fixture";
import type { Range2DResult } from "~/types";

describe("range components", () => {
  afterEach(cleanup);
  it("draws one band per interval and one tick per breakpoint", () => {
    const { container } = render(() => <Range1D result={range} />);
    expect(container.querySelectorAll("rect").length).toBe(2);
    expect(container.querySelectorAll("line").length).toBe(1);
    expect(container.textContent).toContain("₩700,000");
    expect(container.textContent).toContain("winner changes inside");
  });

  it("colours cards stably and finds intervals by x", () => {
    expect(colorFor("shinhan-happy", range.cards)).toBe("#d97706");
    expect(colorFor(null, range.cards)).toBe("var(--tie)");
    expect(intervalAt(range.intervals, 100000)?.winner).toBe("shinhan-happy");
    expect(intervalAt(range.intervals, 300000)?.winner).toBeNull();
    expect(intervalAt(range.intervals, 999999)).toBeUndefined();
  });

  it("draws one cell per 2D region", () => {
    const r2: Range2DResult = {
      x: { demand: "living", from: { KRW: 0 }, to: { KRW: 200000 } },
      y: { demand: "online-goods", from: { KRW: 0 }, to: { KRW: 100000 } },
      cells: [
        {
          x: [{ KRW: 0 }, { KRW: 100000 }],
          y: [{ KRW: 0 }, { KRW: 100000 }],
          winner: "shinhan-happy",
          min_advantage: { KRW: 1 },
          max_advantage: { KRW: 2 },
        },
        {
          x: [{ KRW: 100000 }, { KRW: 200000 }],
          y: [{ KRW: 0 }, { KRW: 100000 }],
          winner: null,
          min_advantage: { KRW: 0 },
          max_advantage: { KRW: 0 },
        },
      ],
      shape_assumption: "current batching",
      evaluations: 4,
      cards: ["shinhan-happy", "shinhan-simple-plan"],
    };
    const { container } = render(() => <Range2D result={r2} />);
    expect(container.querySelectorAll("rect").length).toBe(2);
    expect(container.textContent).toContain("2 cells, 4 evaluations");
  });
});
