import { cleanup, render } from "@solidjs/testing-library";
import { afterEach, describe, expect, it } from "vitest";

import {
  approxRange,
  approxWon,
  SensitivityChart,
} from "~/components/pattern/SensitivityChart";
import { range } from "~/test/results-fixture";
import type { RangeResult } from "~/types";

const band = (
  from: number,
  to: number,
  winner: string | null,
): RangeResult["intervals"][number] => ({
  from: { KRW: from },
  to: { KRW: to },
  winner,
  min_advantage: { KRW: winner ? 100 : 0 },
  max_advantage: { KRW: winner ? 900 : 0 },
  samples: [],
  note: "",
});

function mount(result: RangeResult) {
  return render(() => (
    <SensitivityChart
      result={result}
      months={12}
      itemLabel="기타 생활비"
      order={result.cards}
      currentAmount={null}
    />
  ));
}

describe("SensitivityChart", () => {
  afterEach(cleanup);
  it("rounds sweep boundaries to what a reader can hold", () => {
    expect(approxWon(1150000)).toBe("약 115만원");
    expect(approxWon(3243750)).toBe("약 324만원");
    expect(approxWon(7500)).toBe("약 8,000원");
    expect(approxRange(1100000, 1150000)).toBe("약 110만~115만원");
    expect(approxRange(3243750, 3244000)).toBe("약 324만원");
  });

  it("folds tie bands into transitions in the conclusion", () => {
    const multi: RangeResult = {
      ...range,
      parameter: { demand: "living", from: { KRW: 0 }, to: { KRW: 3750000 } },
      cards: ["shinhan-mrlife", "shinhan-air-one", "shinhan-point-plan"],
      intervals: [
        band(0, 1100000, "shinhan-mrlife"),
        band(1100000, 1150000, null),
        band(1150000, 2350000, "shinhan-air-one"),
        band(2350000, 2400000, null),
        band(2400000, 3243750, "shinhan-point-plan"),
        band(3243750, 3328125, null),
        band(3328125, 3750000, "shinhan-air-one"),
      ],
    };
    const { container } = mount(multi);
    expect(container.querySelector(".sens-conclusion")?.textContent).toBe(
      "0원에서는 Mr.Life, 약 110만~115만원 사이에서 Air One 쪽으로, 약 235만~240만원 사이에서 Point Plan 쪽으로, 약 324만~333만원 사이에서 다시 Air One 쪽으로 승자가 바뀝니다.",
    );
    const rows = [...container.querySelectorAll(".sens-table tbody tr")];
    expect(rows.filter((r) => r.classList.contains("tie")).length).toBe(3);
    expect(rows[1]?.textContent).toContain("전환 구간");
    expect(rows[1]?.querySelectorAll("td")[2]?.textContent).toBe("—");
  });

  it("says so when the winner never changes", () => {
    const { container } = mount({
      ...range,
      intervals: [band(0, 400000, "shinhan-happy")],
    });
    expect(container.querySelector(".sens-conclusion")?.textContent).toContain(
      "어디서든 국민행복 — 이 항목만으로는 승자가 바뀌지 않습니다",
    );
  });
});
