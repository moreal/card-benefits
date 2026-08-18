import { Show } from "solid-js";

import { BenefitMatrix } from "~/components/pattern/BenefitMatrix";
import { Details } from "~/components/pattern/Details";
import { Ranking } from "~/components/pattern/Ranking";
import { Sensitivity } from "~/components/pattern/Sensitivity";
import { Verdict } from "~/components/pattern/Verdict";
import type { CardResult, MatrixRow } from "~/pattern/analyze";
import type { RangeResult } from "~/types";

/** Engine comparison projected for display (see `~/pattern/analyze`). */
export interface PatternResults {
  cards: CardResult[];
  matrix: MatrixRow[];
  months: number;
  winner: string | null;
}

export type SensitivityState =
  | { status: "idle" }
  | { status: "busy"; itemId: string }
  | { status: "done"; itemId: string; result: RangeResult }
  | { status: "error"; itemId: string; message: string };

export function Results(props: {
  results: PatternResults | null;
  pending: boolean;
  sensitivity: SensitivityState;
  onRunSensitivity: (itemId: string) => void;
  onSendToScenario: () => void;
}) {
  return (
    <Show
      when={props.results}
      fallback={
        <div class="card">
          <p class="muted">
            소비 항목이 하나도 없거나 비교할 카드가 없습니다 — 항목을 추가하거나
            예시 패턴을 고르고, 조건에서 카드를 선택하세요.
          </p>
        </div>
      }
    >
      {(r) => (
        <>
          <div class={["results-status", { stale: props.pending }]}>
            {props.pending
              ? "다시 계산 중…"
              : `${r().months}개월 기준 · 엔진이 계산한 결과`}
          </div>
          <Verdict cards={r().cards} months={r().months} winner={r().winner} />
          <Ranking cards={r().cards} months={r().months} />
          <BenefitMatrix
            cards={r().cards}
            matrix={r().matrix}
            months={r().months}
          />
          <Sensitivity
            state={props.sensitivity}
            months={r().months}
            onRun={props.onRunSensitivity}
          />
          <Details
            cards={r().cards}
            onSendToScenario={props.onSendToScenario}
          />
        </>
      )}
    </Show>
  );
}
