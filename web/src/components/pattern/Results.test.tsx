import { cleanup, fireEvent, render, screen } from "@solidjs/testing-library";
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
                  key: "test",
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
    const { onRun, onSend } = mount();
    fireEvent.click(screen.getByText("구간으로 보기"));
    expect(onRun).toHaveBeenCalledWith("living");
    fireEvent.click(screen.getByText("이 패턴을 시나리오 편집기로 보내기"));
    expect(onSend).toHaveBeenCalled();
  });

  it("shows the sensitivity chart and error states", () => {
    const done = mount({
      sensitivity: {
        status: "done",
        snapshot: {
          itemId: "living",
          itemLabel: "기타 생활비",
          amountAtRun: 200000,
          signature: "",
          result: range,
        },
      },
    });
    expect(done.container.querySelectorAll(".sens-out path").length).toBe(2);
    expect(done.container.querySelectorAll(".sens-out rect").length).toBe(2);
    expect(done.container.textContent).toContain("월 1회 결제로 가정");
    expect(done.container.textContent).toContain("동률/불확실");
    const errored = mount({
      sensitivity: {
        status: "error",
        itemId: "living",
        message: "boom",
        previous: null,
      },
    });
    expect(
      errored.container.querySelector(".sens-out [role=alert]")?.textContent,
    ).toBe("boom");
  });

  it("names the stale reason and keeps the chart under it", () => {
    const snapshot = {
      itemId: "living",
      itemLabel: "기타 생활비",
      amountAtRun: 200000,
      signature: "",
      result: range,
    };
    const changed = mount({
      sensitivity: { status: "stale", snapshot, reason: "changed" },
    });
    expect(
      changed.container.querySelector(".sens-notice")?.textContent,
    ).toContain("패턴이 바뀌었습니다");
    expect(
      changed.container.querySelector(".sens-result.stale"),
    ).not.toBeNull();
    fireEvent.click(screen.getByText("다시 보기"));
    expect(changed.onRun).toHaveBeenCalledWith("living");
    cleanup();
    const beyond = mount({
      sensitivity: { status: "stale", snapshot, reason: "range" },
    });
    expect(
      beyond.container.querySelector(".sens-notice")?.textContent,
    ).toContain("분석 범위(0원–400,000원) 밖입니다");
    cleanup();
    const gone = mount({
      sensitivity: { status: "stale", snapshot, reason: "gone" },
    });
    expect(gone.container.querySelector(".sens-notice")?.textContent).toContain(
      "‘기타 생활비’ 항목이 패턴에서 빠졌습니다",
    );
    expect(gone.container.querySelector(".sens-notice button")).toBeNull();
  });

  it("explains an empty result instead of a blank panel", () => {
    const { container } = mount({ results: null });
    expect(container.textContent).toContain("비교할 것이 아직 없습니다");
  });
});
