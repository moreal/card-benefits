/** Shared synthetic results for component tests (no engine needed). */
import type { CardResult, MatrixRow } from "~/pattern/analyze";
import type { RangeResult } from "~/types";

export const card = (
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
  discontinued: false,
  net,
  monthly: net / 12,
  gross: net + 18000,
  cardFees: 18000,
  foreignFees: 0,
  feesWaived: 0,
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
  blockers: {},
});

export const matrix: MatrixRow[] = [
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

export const range: RangeResult = {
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
      note: "winner changes inside this interval (below resolution)",
    },
  ],
  breakpoints: [{ KRW: 255110 }],
  other_monthly_spend: { KRW: 700000 },
  shape_assumption: "assumes living is paid in 1 transaction(s) per month",
  evaluations: 8,
  cards: ["shinhan-happy", "shinhan-mrlife"],
};
