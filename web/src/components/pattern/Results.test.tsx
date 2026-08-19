import { cleanup, fireEvent, render, screen } from "@solidjs/testing-library";
import { flush } from "solid-js";
import { afterEach, describe, expect, it, vi } from "vitest";

import { Results, type SensitivityState } from "~/components/pattern/Results";
import { defaultPattern, updateItem } from "~/pattern/model";
import { createPatternState, PatternContext } from "~/state/pattern";
import { card, matrix, range } from "~/test/results-fixture";

const NOW = new Date(2026, 7, 18);
const pattern = updateItem(defaultPattern(NOW), "living", { amount: 200000 });

function mount(
  overrides: { sensitivity?: SensitivityState; results?: null } = {},
) {
  const onRun = vi.fn();
  const onSend = vi.fn();
  const utils = render(() => {
    const ps = createPatternState(pattern);
    return (
      <PatternContext value={ps}>
        <Results
          results={
            overrides.results === null
              ? null
              : {
                  cards: [
                    card("shinhan-happy", "국민행복", 120000, 1),
                    card("shinhan-mrlife", "Mr.Life", 119000, 2),
                  ],
                  matrix,
                  months: 12,
                  winner: "shinhan-happy",
                }
          }
          pending={false}
          sensitivity={overrides.sensitivity ?? { status: "idle" }}
          onRunSensitivity={onRun}
          onSendToScenario={onSend}
        />
      </PatternContext>
    );
  });
  return { ...utils, onRun, onSend };
}

describe("Results", () => {
  afterEach(cleanup);
  it("renders the verdict, ranking, matrix and a close-race caveat", () => {
    const { container } = mount();
    expect(container.querySelector(".verdict-name")?.textContent).toBe(
      "국민행복",
    );
    expect(container.querySelector(".verdict-eyebrow")?.textContent).toContain(
      "가장 유리한 카드",
    );
    expect(container.querySelector(".verdict-monthly")?.textContent).toContain(
      "월 +10,000원",
    );
    expect(container.querySelector(".verdict-compare")?.textContent).toContain(
      "2위 Mr.Life보다 월 +83원",
    );
    expect(container.textContent).toContain("120,000원");
    expect(container.textContent).toContain("월 1,000원 이내");
    expect(container.querySelectorAll(".rank-row").length).toBe(2);
    expect(container.querySelector("td.best")?.textContent).toContain(
      "2,000원",
    );
    expect(container.textContent).toContain("횟수 한도");
    expect(container.textContent).toContain("이 항목을 바꾸면 승자가 바뀔까?");
  });

  it("wires the sensitivity and scenario actions", () => {
    const { container, onRun, onSend } = mount();
    fireEvent.click(screen.getByText("구간으로 보기"));
    expect(onRun).toHaveBeenCalledWith("living");
    fireEvent.click(screen.getByText("이 패턴을 시나리오 편집기로 보내기"));
    expect(onSend).toHaveBeenCalled();
    fireEvent.click(screen.getByText("시나리오 JSON 보기"));
    flush();
    expect(container.querySelector("pre")?.textContent).toContain(
      '"scenario_version": 1',
    );
  });

  it("shows the sensitivity chart and error states", () => {
    const done = mount({
      sensitivity: { status: "done", itemId: "living", result: range },
    });
    expect(done.container.querySelectorAll(".sens-out path").length).toBe(2);
    expect(done.container.querySelectorAll(".sens-out rect").length).toBe(2);
    expect(done.container.textContent).toContain("월 1회 결제로 가정");
    expect(done.container.textContent).toContain("동률/불확실");
    const errored = mount({
      sensitivity: { status: "error", itemId: "living", message: "boom" },
    });
    expect(
      errored.container.querySelector(".sens-out pre.error")?.textContent,
    ).toBe("boom");
  });

  it("explains an empty result instead of a blank panel", () => {
    const { container } = mount({ results: null });
    expect(container.textContent).toContain("비교할 것이 아직 없습니다");
  });
});
