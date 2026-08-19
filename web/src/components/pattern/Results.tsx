import { Portal } from "@solidjs/web";
import { createSignal, onSettled, Show } from "solid-js";

import { BenefitMatrix } from "~/components/pattern/BenefitMatrix";
import { Details } from "~/components/pattern/Details";
import { Ranking } from "~/components/pattern/Ranking";
import { Sensitivity } from "~/components/pattern/Sensitivity";
import { Verdict } from "~/components/pattern/Verdict";
import type { CardResult, MatrixRow } from "~/pattern/analyze";
import { won } from "~/pattern/format";
import type { RangeResult } from "~/types";

/** Engine comparison projected for display (see `~/pattern/analyze`). */
export interface PatternResults {
  cards: CardResult[];
  matrix: MatrixRow[];
  months: number;
  winner: string | null;
  /** Structural identity (preset + item ids) of the pattern behind these results. */
  key: string;
}

/** A finished sweep, self-contained so it renders even after the pattern moved on. */
export interface SensitivitySnapshot {
  itemId: string;
  itemLabel: string;
  amountAtRun: number;
  /** Everything the run depended on except the swept amount; a live pattern
   * with a different signature makes this snapshot "stale/changed". */
  signature: string;
  result: RangeResult;
}

export type SensitivityState =
  | { status: "idle" }
  | { status: "busy"; itemId: string; previous: SensitivitySnapshot | null }
  | { status: "done"; snapshot: SensitivitySnapshot }
  /** The pattern changed, the swept item left it, or its live amount left the swept range. */
  | {
      status: "stale";
      snapshot: SensitivitySnapshot;
      reason: "changed" | "gone" | "range";
    }
  | {
      status: "error";
      itemId: string;
      message: string;
      previous: SensitivitySnapshot | null;
    };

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
        <div class="empty-state enter">
          <p>
            비교할 것이 아직 없습니다 — 예시 패턴을 고르거나 소비 항목을
            추가하고, 조건에서 카드를 한 장 이상 선택하세요.
          </p>
        </div>
      }
    >
      {(r) => (
        <div class={["results", "enter", { stale: props.pending }]}>
          <div
            class={["results-status", { stale: props.pending }]}
            role="status"
            aria-live="polite"
            aria-busy={props.pending ? "true" : "false"}
          >
            <Show
              when={props.pending}
              fallback={<>{r().months}개월 기준 계산 결과</>}
            >
              <span>다시 계산 중…</span>
              <span class="progress-line" aria-hidden="true" />
            </Show>
          </div>
          <Verdict cards={r().cards} months={r().months} winner={r().winner} />
          <Ranking
            cards={r().cards}
            months={r().months}
            deltaKey={r().key}
            stale={props.pending}
          />
          <BenefitMatrix
            cards={r().cards}
            matrix={r().matrix}
            months={r().months}
          />
          <Sensitivity
            state={props.sensitivity}
            months={r().months}
            order={r().cards.map((c) => c.cardId)}
            onRun={props.onRunSensitivity}
          />
          <Details
            cards={r().cards}
            onSendToScenario={props.onSendToScenario}
          />
          <Portal mount={document.body}>
            <MobileVerdictBar cards={r().cards} pending={props.pending} />
          </Portal>
        </div>
      )}
    </Show>
  );
}

/**
 * On single-column layouts the results live below the editor, so a fixed bar
 * (portalled to <body> so no transformed ancestor can trap it) keeps the
 * answer next to the controls and jumps to the details on tap.
 */
function MobileVerdictBar(props: { cards: CardResult[]; pending: boolean }) {
  const top = () => props.cards[0];
  // The bar duplicates the verdict, so it steps aside while the verdict card
  // itself is on screen.
  const [verdictVisible, setVerdictVisible] = createSignal(false);
  onSettled(() => {
    const target = document.querySelector(".verdict");
    if (!target || typeof IntersectionObserver === "undefined") return;
    const io = new IntersectionObserver(
      (entries) => setVerdictVisible(entries.some((e) => e.isIntersecting)),
      { threshold: 0.2 },
    );
    io.observe(target);
    return () => io.disconnect();
  });
  const jump = () => {
    const reduce = window.matchMedia(
      "(prefers-reduced-motion: reduce)",
    ).matches;
    document.querySelector(".pattern-results")?.scrollIntoView({
      behavior: reduce ? "auto" : "smooth",
      block: "start",
    });
  };
  return (
    <Show when={top()}>
      {(t) => (
        <div
          class={["mobile-verdict", { hidden: verdictVisible() }]}
          role="region"
          aria-label="현재 1위 요약"
        >
          <i class="swatch" style={{ background: t().color }} />
          <span class="mv-text num">
            <b>{t().short}</b> 월 {won(t().monthly, { sign: true })}
            <Show when={props.pending}> · 계산 중…</Show>
          </span>
          <button class="primary" onClick={jump} tabindex="-1">
            결과 보기
          </button>
        </div>
      )}
    </Show>
  );
}
