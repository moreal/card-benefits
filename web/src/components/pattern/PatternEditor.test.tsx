import { cleanup, fireEvent, render, screen } from "@solidjs/testing-library";
import { flush } from "solid-js";
import { afterEach, describe, expect, it } from "vitest";

import { PatternEditor } from "~/components/pattern/PatternEditor";
import { defaultPattern } from "~/pattern/model";
import {
  createPatternState,
  PatternContext,
  type PatternState,
} from "~/state/pattern";
import type { CardSummary } from "~/types";

const NOW = new Date(2026, 7, 18);

const cards: CardSummary[] = [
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
  {
    card_id: "shinhan-air-one",
    display_name: "신한카드 Air One",
    issuer: "신한카드",
    verification_status: null,
    compiled: false,
    needs_assumptions: true,
    unresolved: [],
    source_status: "current",
  },
];

/** Renders the editor around a fresh pattern store and hands the store back. */
function mount() {
  let ps!: PatternState;
  const utils = render(() => {
    ps = createPatternState(defaultPattern(NOW));
    return (
      <PatternContext value={ps}>
        <PatternEditor cards={cards} />
      </PatternContext>
    );
  });
  return { ...utils, ps };
}

const setValue = (
  el: HTMLInputElement,
  value: string,
  event: "input" | "change",
) => {
  el.value = value;
  fireEvent[event](el);
  flush();
};

describe("PatternEditor", () => {
  afterEach(cleanup);
  it("renders one row per item with amount, count and remove controls", () => {
    const { container, ps } = mount();
    const rows = container.querySelectorAll(".pitem");
    expect(rows.length).toBe(ps.pattern.items.length);
    for (const item of ps.pattern.items) {
      const row = container.querySelector(`[data-item="${item.id}"]`)!;
      expect(row.querySelector('input[type="range"]')).toBeTruthy();
      expect(
        row.querySelector('input[aria-label="월 결제 횟수"]'),
      ).toBeTruthy();
      expect(row.querySelector('button[aria-label="항목 삭제"]')).toBeTruthy();
    }
    expect(
      container.querySelector(".pitems-head .total")?.textContent,
    ).toContain("894,890원");
  });

  it("writes slider, number, count and toggle edits into the store", () => {
    const { container, ps } = mount();
    const row = container.querySelector('[data-item="online-shopping"]')!;
    setValue(row.querySelector('input[type="range"]')!, "200000", "input");
    expect(
      ps.pattern.items.find((i) => i.id === "online-shopping")?.amount,
    ).toBe(200000);
    // The typed field mirrors the slider and formats when not focused.
    expect(
      (
        row.querySelector(
          '.field input[aria-label="월 사용액"]',
        ) as HTMLInputElement
      ).value,
    ).toBe("200,000");
    expect(row.textContent).toContain("월 200,000원 · 4회");
    setValue(
      row.querySelector('input[aria-label="월 결제 횟수"]')!,
      "6",
      "change",
    );
    expect(
      ps.pattern.items.find((i) => i.id === "online-shopping")?.count,
    ).toBe(6);
    const night = row.querySelector(".toggle-chip input") as HTMLInputElement;
    fireEvent.click(night);
    flush();
    expect(
      ps.pattern.items.find((i) => i.id === "online-shopping")?.toggles.night,
    ).toBe(true);
    expect(ps.pattern.presetId).toBeNull();
    expect(
      ps.scenario().fixed_demands.find((d) => d.id === "online-shopping")
        ?.time_of_day,
    ).toBe("22:00");
  });

  it("adds and removes items", () => {
    const { container, ps } = mount();
    const before = ps.pattern.items.length;
    const select = container.querySelector(
      ".add-item select",
    ) as HTMLSelectElement;
    select.value = "taxi";
    fireEvent.change(select);
    flush(); // signal writes become visible after the flush, as between real events
    fireEvent.click(screen.getByText("+ 항목 추가"));
    flush();
    expect(ps.pattern.items.length).toBe(before + 1);
    expect(container.querySelector('[data-item="taxi"]')).toBeTruthy();
    fireEvent.click(
      container.querySelector(
        '[data-item="taxi"] button[aria-label="항목 삭제"]',
      )!,
    );
    flush();
    expect(ps.pattern.items.length).toBe(before);
    expect(container.querySelector('[data-item="taxi"]')).toBeNull();
  });

  it("changes settings and the compared cards", () => {
    const { container, ps } = mount();
    const mile = container.querySelector(
      'input[step="1"][min="0"]',
    ) as HTMLInputElement;
    setValue(mile, "20", "change");
    expect(ps.pattern.settings.mileValue).toBe(20);
    expect(
      ps
        .cardRefs()
        .some(
          (r) =>
            typeof r !== "string" && JSON.stringify(r).includes('"KRW":20'),
        ),
    ).toBe(true);
    const airOne = container.querySelector(
      '.cardpicks input[type="checkbox"]:nth-of-type(1)',
    );
    void airOne;
    const checks = [
      ...container.querySelectorAll('.cardpick input[type="checkbox"]'),
    ] as HTMLInputElement[];
    fireEvent.click(checks[1]!); // uncheck Air One
    flush();
    expect(ps.pattern.settings.cards).not.toContain("shinhan-air-one");
    expect(ps.scenario().cards_considered).not.toContain("shinhan-air-one");
  });
});
