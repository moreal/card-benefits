/**
 * "내 소비 패턴으로 카드 고르기": edit a usage pattern on the left, watch the
 * engine re-rank the cards on the right. State lives in `createPatternState`;
 * engine calls are async memos so `<Loading>` / `<Errored>` handle the rest.
 */
import { useNavigate } from "@solidjs/router";
import {
  createEffect,
  createMemo,
  createSignal,
  deep,
  Errored,
  isPending,
  Loading,
} from "solid-js";

import { api } from "~/api";
import { ErrorPanel } from "~/components/common/ErrorPanel";
import { PatternEditor } from "~/components/pattern/PatternEditor";
import { PresetChips } from "~/components/pattern/PresetChips";
import {
  type PatternResults,
  Results,
  type SensitivityState,
} from "~/components/pattern/Results";
import { ResultsSkeleton } from "~/components/pattern/ResultsSkeleton";
import { itemMatrix, summarizeCards } from "~/pattern/analyze";
import {
  itemMonthlyKrw,
  patternCardRefs,
  templateOf,
  toScenario,
} from "~/pattern/model";
import { useAppState } from "~/state/app";
import { createDebounced } from "~/state/debounce";
import { useEngine } from "~/state/engine";
import { createPatternState, PatternContext } from "~/state/pattern";
import type { CardDetail } from "~/types";

const DEBOUNCE_MS = 300;

export function PatternPage() {
  const engine = useEngine();
  const app = useAppState();
  const navigate = useNavigate();
  const ps = createPatternState();

  // Engine inputs come from a debounced snapshot so slider drags coalesce and
  // the results always describe one consistent pattern.
  const debounced = createDebounced(() => deep(ps.pattern), DEBOUNCE_MS);
  const scenario = createMemo(() => toScenario(debounced()));
  const cardRefs = createMemo(() => patternCardRefs(debounced()));
  const detailAccessors = createMemo(() =>
    ps.pattern.settings.cards.map((id) => [id, engine.cardDetail(id)] as const),
  );
  const details = createMemo(() => {
    const out: Record<string, CardDetail> = {};
    for (const [id, acc] of detailAccessors()) out[id] = acc();
    return out;
  });
  const comparison = createMemo(() => {
    const s = scenario();
    if (!s.fixed_demands.length || !s.cards_considered.length) return null;
    return api.compare(cardRefs(), s);
  });
  const results = createMemo((): PatternResults | null => {
    const c = comparison();
    if (!c) return null;
    const p = debounced();
    return {
      cards: summarizeCards(c, details(), p.settings),
      matrix: itemMatrix(c, p.items, details(), p.settings),
      months: c.months,
      winner: c.winner,
    };
  });

  // Sensitivity is an explicit action (one range analysis per click).
  const [sensitivity, setSensitivity] = createSignal<SensitivityState>({
    status: "idle",
  });
  createEffect(
    () => ps.scenario(),
    () => {
      setSensitivity({ status: "idle" });
    },
    { defer: true },
  );
  const runSensitivity = async (itemId: string) => {
    const item = ps.pattern.items.find((i) => i.id === itemId);
    if (!item) return;
    const t = templateOf(item);
    if (t.currency !== "KRW") {
      setSensitivity({
        status: "error",
        itemId,
        message:
          "USD 항목은 구간 분석을 지원하지 않습니다 (엔진의 구간 분석은 원화 금액만 훑습니다). 금액을 직접 바꿔 비교하세요.",
      });
      return;
    }
    const currentKrw = itemMonthlyKrw(item, ps.pattern.settings.fxRate);
    const to = Math.max(
      t.step * 10,
      Math.ceil((currentKrw * 2.5) / 10000) * 10000,
    );
    const resolution = Math.max(1000, Math.round(to / 40 / 1000) * 1000);
    setSensitivity({ status: "busy", itemId });
    try {
      const result = await api.range1D(
        ps.cardRefs(),
        ps.scenario(),
        { demand: itemId, from: 0, to },
        resolution,
        "current",
      );
      setSensitivity({ status: "done", itemId, result });
    } catch (err) {
      setSensitivity({
        status: "error",
        itemId,
        message: err instanceof Error ? err.message : String(err),
      });
    }
  };

  const sendToScenarioEditor = () => {
    const s = ps.scenario();
    const refs = ps.cardRefs();
    app.setState((d) => {
      d.scenario = { ...s, id: "usage-pattern", cards_owned: [] };
      d.cards = [...s.cards_considered];
      for (const ref of refs)
        if (typeof ref !== "string")
          d.assumptions[ref.card_id] = ref.assumptions;
    });
    navigate("/scenario");
  };

  return (
    <PatternContext value={ps}>
      <section class="pattern-page">
        <div class="pattern-head">
          <h2>내 소비 패턴으로 카드 고르기</h2>
          <p class="lede">
            항목별 월 사용액·결제 횟수·결제 방식을 조절하면 엔진이 카드별
            순가치를 다시 계산합니다. 예시 패턴은 저장소의 골든 시나리오(G7 AI
            구독 가구, G10 실적 경계)에서 가져왔고, 카드 규칙은 검증된 Surface
            DSL 그대로입니다.
          </p>
          <PresetChips />
        </div>
        <div class="pattern-layout">
          <div class="pattern-editor">
            <Errored
              fallback={(err, reset) => (
                <ErrorPanel error={err()} onRetry={reset} />
              )}
            >
              <Loading fallback={<p class="muted">카드 목록 불러오는 중…</p>}>
                <PatternEditor cards={engine.cards()} />
              </Loading>
            </Errored>
          </div>
          <div class="pattern-results">
            <Errored
              fallback={(err, reset) => (
                <ErrorPanel
                  error={err()}
                  title="계산할 수 없습니다"
                  onRetry={reset}
                />
              )}
            >
              <Loading fallback={<ResultsSkeleton />}>
                <Results
                  results={results()}
                  pending={isPending(() => comparison())}
                  sensitivity={sensitivity()}
                  onRunSensitivity={(id) => void runSensitivity(id)}
                  onSendToScenario={sendToScenarioEditor}
                />
              </Loading>
            </Errored>
          </div>
        </div>
      </section>
    </PatternContext>
  );
}
