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
  snapshot,
} from "solid-js";

import { api } from "~/api";
import { ErrorPanel } from "~/components/common/ErrorPanel";
import { PatternEditor } from "~/components/pattern/PatternEditor";
import {
  Portfolio,
  type PortfolioSnapshot,
  type PortfolioState,
} from "~/components/pattern/Portfolio";
import { PresetChips } from "~/components/pattern/PresetChips";
import {
  type PatternResults,
  Results,
  type SensitivitySnapshot,
  type SensitivityState,
} from "~/components/pattern/Results";
import { ResultsSkeleton } from "~/components/pattern/ResultsSkeleton";
import { itemMatrix, summarizeCards } from "~/pattern/analyze";
import {
  itemLabel,
  itemMonthlyKrw,
  type Pattern,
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
  const debounced = createDebounced(
    () => ({ ...deep(ps.pattern), generation: ps.generation() }),
    DEBOUNCE_MS,
  );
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
      // Structural identity of the pattern these results describe; deltas
      // between results only make sense while it is unchanged.
      key: `${p.generation}|${p.items.map((i) => i.id).join(",")}`,
    };
  });

  // Sensitivity is an explicit action (one range analysis per click). The
  // result is a self-contained snapshot; later pattern edits mark it stale
  // (a whole-pattern replacement clears it) unless the edit is the swept
  // item's own amount, which the chart already covers — until that amount
  // leaves the swept range.
  const [sensitivity, setSensitivity] = createSignal<SensitivityState>({
    status: "idle",
  });
  const currentSnapshot = (s: SensitivityState) =>
    s.status === "done" || s.status === "stale"
      ? s.snapshot
      : s.status === "busy" || s.status === "error"
        ? s.previous
        : null;
  /** What the chart depends on besides the swept item's own amount. */
  const signature = (p: Pattern, swept: string | null) =>
    JSON.stringify({
      items: p.items.map((i) => ({
        ...i,
        amount: i.id === swept ? null : i.amount,
      })),
      settings: p.settings,
    });
  const outOfRange = (snap: SensitivitySnapshot, amount: number | null) => {
    if (amount === null) return false;
    const to = Object.values(snap.result.parameter.to)[0] ?? 0;
    return amount > to;
  };
  /** Where a snapshot stands against the live pattern: still valid, or
   * stale because the pattern changed, the swept item left, or its amount
   * is outside the swept range. Pure, so the effect below and a landing
   * result agree. */
  const classify = (
    snap: SensitivitySnapshot,
    p: Pattern,
  ): SensitivityState => {
    const item = p.items.find((i) => i.id === snap.itemId);
    if (!item?.enabled)
      return { status: "stale", snapshot: snap, reason: "gone" };
    if (signature(p, snap.itemId) !== snap.signature)
      return { status: "stale", snapshot: snap, reason: "changed" };
    if (outOfRange(snap, item.amount))
      return { status: "stale", snapshot: snap, reason: "range" };
    return { status: "done", snapshot: snap };
  };
  const sameState = (a: SensitivityState, b: SensitivityState) =>
    a.status === b.status &&
    (a.status !== "stale" || b.status !== "stale" || a.reason === b.reason);
  createEffect(
    () => ({ gen: ps.generation(), pattern: deep(ps.pattern) }),
    (v, prev) => {
      if (!prev) return;
      // Reclassify the shown snapshot against the live pattern; a whole
      // pattern replacement drops it. Returning the same object when nothing
      // changes keeps this from re-triggering itself.
      setSensitivity((s) => {
        if (s.status === "idle" || s.status === "busy") return s;
        if (v.gen !== prev.gen) return { status: "idle" };
        if (s.status === "error") return s;
        const next = classify(s.snapshot, v.pattern);
        return sameState(s, next) ? s : next;
      });
    },
    { defer: true },
  );
  const runSensitivity = async (itemId: string) => {
    const item = ps.pattern.items.find((i) => i.id === itemId);
    const previous = currentSnapshot(sensitivity());
    if (!item || !item.enabled) {
      setSensitivity({
        status: "error",
        itemId,
        message:
          "이 항목이 패턴에서 빠졌습니다 — 다른 항목을 골라 구간으로 보세요.",
        previous,
      });
      return;
    }
    const t = templateOf(item);
    if (t.currency !== "KRW") {
      setSensitivity({
        status: "error",
        itemId,
        message:
          "달러 항목은 구간으로 볼 수 없습니다 (원화 금액만 훑을 수 있어요). 금액을 직접 바꿔 비교해 보세요.",
        previous,
      });
      return;
    }
    const currentKrw = itemMonthlyKrw(item, ps.pattern.settings.fxRate);
    const to = Math.max(
      t.step * 10,
      Math.ceil((currentKrw * 2.5) / 10000) * 10000,
    );
    const resolution = Math.max(1000, Math.round(to / 40 / 1000) * 1000);
    const itemLabelText = itemLabel(item, ps.pattern.items);
    // Stamp what the run is based on so a result that lands after further
    // edits is filed as stale (or dropped after a whole-pattern replacement).
    const gen0 = ps.generation();
    const sig0 = signature(snapshot(ps.pattern), itemId);
    setSensitivity({ status: "busy", itemId, previous });
    try {
      const result = await api.range1D(
        ps.cardRefs(),
        ps.scenario(),
        { demand: itemId, from: 0, to },
        resolution,
        "current",
      );
      if (ps.generation() !== gen0) {
        setSensitivity({ status: "idle" });
        return;
      }
      const snap: SensitivitySnapshot = {
        itemId,
        itemLabel: itemLabelText,
        amountAtRun: item.amount,
        signature: sig0,
        result,
      };
      setSensitivity(classify(snap, snapshot(ps.pattern)));
    } catch {
      if (ps.generation() !== gen0) {
        setSensitivity({ status: "idle" });
        return;
      }
      setSensitivity({
        status: "error",
        itemId,
        message: "구간 분석을 실행하지 못했습니다. 잠시 후 다시 시도해 주세요.",
        previous,
      });
    }
  };

  // The two-card portfolio search is an explicit action (it evaluates many
  // partial patterns server-side). Results carry the pattern signature they
  // were computed from; later edits mark them stale, a whole-pattern
  // replacement clears them.
  const [portfolioState, setPortfolioState] = createSignal<PortfolioState>({
    status: "idle",
  });
  const portfolioSignature = (p: Pattern) =>
    JSON.stringify({ items: p.items, settings: p.settings });
  createEffect(
    () => ({ gen: ps.generation(), pattern: deep(ps.pattern) }),
    (v, prev) => {
      if (!prev) return;
      setPortfolioState((s) => {
        if (s.status === "idle" || s.status === "busy" || s.status === "error")
          return v.gen !== prev.gen && s.status !== "busy"
            ? { status: "idle" }
            : s;
        if (v.gen !== prev.gen) return { status: "idle" };
        const fresh = portfolioSignature(v.pattern) === s.snapshot.signature;
        if (fresh)
          return s.status === "done"
            ? s
            : { status: "done", snapshot: s.snapshot };
        return s.status === "stale"
          ? s
          : { status: "stale", snapshot: s.snapshot };
      });
    },
    { defer: true },
  );
  const runPortfolio = async () => {
    const current = ((): PortfolioSnapshot | null => {
      const s = portfolioState();
      if (s.status === "done" || s.status === "stale") return s.snapshot;
      if (s.status === "busy" || s.status === "error") return s.previous;
      return null;
    })();
    const gen0 = ps.generation();
    const sig0 = portfolioSignature(snapshot(ps.pattern));
    setPortfolioState({ status: "busy", previous: current });
    try {
      const result = await api.portfolio(ps.cardRefs(), ps.scenario());
      if (ps.generation() !== gen0) {
        setPortfolioState({ status: "idle" });
        return;
      }
      const snap: PortfolioSnapshot = {
        result,
        months: ps.pattern.settings.months,
        signature: sig0,
      };
      setPortfolioState(
        portfolioSignature(snapshot(ps.pattern)) === sig0
          ? { status: "done", snapshot: snap }
          : { status: "stale", snapshot: snap },
      );
    } catch {
      if (ps.generation() !== gen0) {
        setPortfolioState({ status: "idle" });
        return;
      }
      setPortfolioState({
        status: "error",
        message: "조합 탐색을 실행하지 못했습니다. 잠시 후 다시 시도해 주세요.",
        previous: current,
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
            매달 어디에 얼마를 쓰는지 항목별로 넣으면, 실제 카드 약관을 그대로
            계산해 어떤 카드가 매달 얼마나 더 이득인지 보여줍니다. 예시 패턴으로
            시작해서 숫자만 바꿔 보세요.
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
                <Portfolio
                  state={portfolioState()}
                  onRun={() => void runPortfolio()}
                />
              </Loading>
            </Errored>
          </div>
        </div>
      </section>
    </PatternContext>
  );
}
