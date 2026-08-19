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
  createEffect(
    () => {
      const swept = currentSnapshot(sensitivity())?.itemId ?? null;
      const p = deep(ps.pattern);
      const item = p.items.find((i) => i.id === swept);
      return {
        gen: ps.generation(),
        sig: signature(p, swept),
        swept,
        exists: !!item?.enabled,
        amount: item?.enabled ? item.amount : null,
      };
    },
    (v, prev) => {
      if (!prev || v.swept !== prev.swept) return;
      // Only ever move forward (done → stale, stale/changed → gone, → idle);
      // returning the same object when nothing changes keeps this from
      // re-triggering itself.
      setSensitivity((s) => {
        if (s.status === "idle" || s.status === "busy") return s;
        if (v.gen !== prev.gen) return { status: "idle" };
        const snap = currentSnapshot(s);
        if (!snap) return v.gen !== prev.gen ? { status: "idle" } : s;
        if (!v.exists)
          return s.status === "stale" && s.reason === "gone"
            ? s
            : { status: "stale", snapshot: snap, reason: "gone" };
        if (s.status === "error") return s;
        if (v.sig !== prev.sig && s.status === "done")
          return { status: "stale", snapshot: snap, reason: "changed" };
        if (s.status === "stale" && s.reason === "gone")
          return { status: "stale", snapshot: snap, reason: "changed" };
        const beyond = outOfRange(snap, v.amount);
        if (beyond && s.status === "done")
          return { status: "stale", snapshot: snap, reason: "range" };
        if (!beyond && s.status === "stale" && s.reason === "range")
          return { status: "done", snapshot: snap };
        return s;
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
      const snap: SensitivitySnapshot = {
        itemId,
        itemLabel: itemLabelText,
        amountAtRun: item.amount,
        result,
      };
      if (ps.generation() !== gen0) {
        setSensitivity({ status: "idle" });
        return;
      }
      const now = ps.pattern.items.find((i) => i.id === itemId);
      if (!now?.enabled)
        setSensitivity({ status: "stale", snapshot: snap, reason: "gone" });
      else if (signature(snapshot(ps.pattern), itemId) !== sig0)
        setSensitivity({ status: "stale", snapshot: snap, reason: "changed" });
      else if (outOfRange(snap, now.amount))
        setSensitivity({ status: "stale", snapshot: snap, reason: "range" });
      else setSensitivity({ status: "done", snapshot: snap });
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
              </Loading>
            </Errored>
          </div>
        </div>
      </section>
    </PatternContext>
  );
}
