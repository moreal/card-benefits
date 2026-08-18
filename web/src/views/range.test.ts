import { describe, expect, it } from "vitest";
import { colorFor, intervalAt, renderRange1D, renderRange2D } from "./range";
import type { Range2DResult, RangeResult } from "../types";

const range: RangeResult = {
  parameter: { demand: "living", from: { KRW: 0 }, to: { KRW: 400000 } },
  intervals: [
    {
      from: { KRW: 0 },
      to: { KRW: 285000 },
      winner: "shinhan-happy",
      min_advantage: { KRW: 200 },
      max_advantage: { KRW: 34224 },
      samples: [],
      note: "",
    },
    {
      from: { KRW: 285000 },
      to: { KRW: 286000 },
      winner: null,
      min_advantage: { KRW: 0 },
      max_advantage: { KRW: 0 },
      samples: [],
      note: "winner changes inside this interval (below resolution)",
    },
    {
      from: { KRW: 286000 },
      to: { KRW: 400000 },
      winner: "shinhan-simple-plan",
      min_advantage: { KRW: 100 },
      max_advantage: { KRW: 13800 },
      samples: [],
      note: "",
    },
  ],
  breakpoints: [{ KRW: 255110 }],
  other_monthly_spend: { KRW: 744890 },
  shape_assumption: "assumes living is paid in 1 transaction(s) per month",
  evaluations: 42,
  cards: ["shinhan-happy", "shinhan-simple-plan"],
};

describe("range rendering", () => {
  it("draws one band per interval and one tick per breakpoint", () => {
    const html = renderRange1D(range);
    expect((html.match(/<rect /g) ?? []).length).toBe(3);
    expect((html.match(/stroke-dasharray/g) ?? []).length).toBe(1);
    expect(html).toContain("₩744,890");
    expect(html).toContain("winner changes inside");
  });
  it("assigns stable colours per card and grey for 'depends'", () => {
    expect(colorFor("shinhan-happy", range.cards)).toBe(
      colorFor("shinhan-happy", range.cards),
    );
    expect(colorFor(null, range.cards)).toBe("var(--tie)");
    expect(colorFor("shinhan-happy", range.cards)).not.toBe(
      colorFor("shinhan-simple-plan", range.cards),
    );
  });
  it("finds the interval containing a value", () => {
    expect(intervalAt(range.intervals, 100000)?.winner).toBe("shinhan-happy");
    expect(intervalAt(range.intervals, 285500)?.winner).toBeNull();
    expect(intervalAt(range.intervals, 400000)).toBeUndefined();
  });
  it("draws one rect per 2D cell", () => {
    const r2: Range2DResult = {
      x: { demand: "living", from: { KRW: 0 }, to: { KRW: 100 } },
      y: { demand: "goods", from: { KRW: 0 }, to: { KRW: 100 } },
      cells: [
        {
          x: [{ KRW: 0 }, { KRW: 50 }],
          y: [{ KRW: 0 }, { KRW: 100 }],
          winner: "a",
          min_advantage: { KRW: 1 },
          max_advantage: { KRW: 2 },
        },
        {
          x: [{ KRW: 50 }, { KRW: 100 }],
          y: [{ KRW: 0 }, { KRW: 100 }],
          winner: null,
          min_advantage: { KRW: 0 },
          max_advantage: { KRW: 0 },
        },
      ],
      shape_assumption: "",
      evaluations: 10,
      cards: ["a", "b"],
    };
    expect((renderRange2D(r2).match(/<rect /g) ?? []).length).toBe(2);
  });
});
