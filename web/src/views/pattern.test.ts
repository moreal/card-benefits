import { describe, expect, it } from "vitest";
import type { CardResult, MatrixRow } from "../pattern/analyze";
import { defaultPattern, newItem, updateItem } from "../pattern/model";
import type { RangeResult } from "../types";
import {
  renderEditor,
  renderItem,
  renderPatternPage,
  renderResults,
  renderSensitivityChart,
  type ResultsViewModel,
} from "./pattern";

const NOW = new Date(2026, 7, 18);

const card = (
  cardId: string,
  short: string,
  net: number,
  rank: number,
  status = "verified",
): CardResult => ({
  cardId,
  name: `신한카드 ${short}`,
  short,
  color: "#123456",
  status,
  assumptionNote: status === "verified" ? undefined : "가정 있음",
  net,
  monthly: net / 12,
  gross: net + 18000,
  cardFees: 18000,
  foreignFees: 0,
  points: [],
  pointsValue: 0,
  ruleTotals: [
    {
      ruleId: "r",
      label: "혜택 A",
      native: { KRW: net + 18000 },
      krw: net + 18000,
    },
  ],
  pools: [],
  explanation: [`${short} explanation line`],
  rank,
  gapToWinner: rank === 1 ? 0 : 1000,
  valuationConsistent: true,
});

const pattern = updateItem(defaultPattern(NOW), "living", { amount: 200000 });

const matrix: MatrixRow[] = [
  {
    itemId: "living",
    bestCardId: "shinhan-happy",
    cells: {
      "shinhan-happy": {
        krwPerMonth: 2000,
        native: {},
        rewardedTx: 12,
        totalTx: 12,
        reasons: {},
        rules: ["x"],
      },
      "shinhan-mrlife": {
        krwPerMonth: 0,
        native: {},
        rewardedTx: 0,
        totalTx: 12,
        reasons: { eligible_transaction_count_exhausted: 3 },
        rules: [],
      },
    },
  },
];

const vm: ResultsViewModel = {
  pattern,
  cards: [
    card("shinhan-happy", "국민행복", 120000, 1),
    card("shinhan-mrlife", "Mr.Life", 119000, 2),
  ],
  matrix,
  months: 12,
  winner: "shinhan-happy",
  advantage: 1000,
  stale: false,
  error: null,
  sensitivityItemId: null,
  sensitivity: null,
  sensitivityBusy: false,
};

describe("pattern page rendering", () => {
  it("renders the editor with one control set per item", () => {
    const html = renderPatternPage({ pattern, cards: [] });
    expect(html).toContain("data-editor");
    expect(html).toContain("data-results");
    expect(html).toContain('data-preset="ai-household"');
    const editor = renderEditor({ pattern, cards: [] });
    for (const item of pattern.items) {
      expect(editor).toContain(`data-amount-range="${item.id}"`);
      expect(editor).toContain(`data-count="${item.id}"`);
      expect(editor).toContain(`data-remove="${item.id}"`);
    }
    expect(editor).toContain("월 합계 ≈ 944,890원");
  });

  it("renders template toggles and the KRW equivalent of USD items", () => {
    const usd = pattern.items.find((i) => i.kind === "overseas")!;
    const html = renderItem(usd, pattern);
    expect(html).toContain("≈ 270,000원");
    expect(html).toContain("$/월");
    const online = newItem("online-shopping", []);
    expect(renderItem(online, pattern)).toContain('data-toggle-key="night"');
    expect(renderItem(online, pattern)).not.toContain('data-toggle-key="usd"');
  });

  it("renders the verdict, ranking, matrix and a close-race caveat", () => {
    const html = renderResults(vm);
    expect(html).toContain("국민행복");
    expect(html).toContain("가장 유리합니다");
    expect(html).toContain("120,000원");
    expect(html).toContain("월 1,000원 이내"); // 1,000 gap over 12 months
    expect(html).toContain('class="num best"');
    expect(html).toContain("횟수 한도");
    expect(html).toContain("data-sens-run");
    expect(html).toContain("data-send-scenario");
    expect((html.match(/rank-row/g) ?? []).length).toBe(2);
  });

  it("explains an engine error instead of a blank panel", () => {
    expect(renderResults({ ...vm, error: "HTTP 500" })).toContain("HTTP 500");
    expect(renderResults({ ...vm, cards: [] })).toContain(
      "비교할 카드가 없습니다",
    );
  });

  it("draws one line per card and one band per interval", () => {
    const range: RangeResult = {
      parameter: { demand: "living", from: { KRW: 0 }, to: { KRW: 400000 } },
      intervals: [
        {
          from: { KRW: 0 },
          to: { KRW: 200000 },
          winner: "shinhan-happy",
          min_advantage: { KRW: 100 },
          max_advantage: { KRW: 5000 },
          samples: [
            {
              x: { KRW: 0 },
              y: null,
              net: {
                "shinhan-happy": { min: { KRW: 1200 }, max: { KRW: 1200 } },
                "shinhan-mrlife": { min: { KRW: -600 }, max: { KRW: -600 } },
              },
              winner: "shinhan-happy",
            },
            {
              x: { KRW: 200000 },
              y: null,
              net: {
                "shinhan-happy": { min: { KRW: 2400 }, max: { KRW: 2400 } },
                "shinhan-mrlife": { min: { KRW: 1200 }, max: { KRW: 1200 } },
              },
              winner: "shinhan-happy",
            },
          ],
          note: "",
        },
        {
          from: { KRW: 200000 },
          to: { KRW: 400000 },
          winner: null,
          min_advantage: { KRW: 0 },
          max_advantage: { KRW: 0 },
          samples: [],
          note: "tie",
        },
      ],
      breakpoints: [],
      other_monthly_spend: { KRW: 700000 },
      shape_assumption: "assumes living is paid in 1 transaction(s) per month",
      evaluations: 8,
      cards: ["shinhan-happy", "shinhan-mrlife"],
    };
    const html = renderSensitivityChart(range, vm);
    expect((html.match(/<path /g) ?? []).length).toBe(2);
    expect((html.match(/<rect /g) ?? []).length).toBe(2);
    expect(html).toContain("월 1회 결제로 가정");
    expect(html).toContain("동률/불확실");
  });
});
