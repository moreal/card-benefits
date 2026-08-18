import {
  createEffect,
  createSignal,
  flush,
  For,
  Show,
  untrack,
} from "solid-js";

import { moneyAmount } from "~/format";
import type { CardResult, PoolUsage } from "~/pattern/analyze";
import { nativeLabel, won } from "~/pattern/format";

function poolText(p: PoolUsage): string {
  const unit = p.unit === "KRW" ? "원" : "P";
  if (p.monthsAtZero > 0 && p.avgCapacity === 0)
    return `${p.label}: 전월 실적 조건 미달 → 한도 0`;
  const share = p.avgCapacity > 0 ? p.avgUsed / p.avgCapacity : 0;
  return `${p.label}: 월 ${Math.round(p.avgUsed).toLocaleString("ko-KR")}/${Math.round(p.avgCapacity).toLocaleString("ko-KR")}${unit} 사용${share >= 0.999 ? " (한도 소진)" : ""}${p.monthsAtZero > 0 ? ` (${p.monthsAtZero}개월은 한도 0)` : ""}`;
}

const orderOf = (cards: CardResult[]) => cards.map((c) => c.cardId).join("|");

/** Reorders morph through the View Transitions API when available and wanted. */
function transitionable(): boolean {
  return (
    typeof document !== "undefined" &&
    "startViewTransition" in document &&
    !window.matchMedia("(prefers-reduced-motion: reduce)").matches
  );
}

/**
 * Cards ordered by net value. Each row: rank, name, a bar with the monthly
 * net, and the single biggest reason. Fees, points and pool usage stay behind
 * one "세부 내역" toggle so the comparison scans as five equal rows. A delta
 * chip shows what the last edit did to each card.
 */
export function Ranking(props: { cards: CardResult[]; months: number }) {
  // Rows are keyed by card id so a re-rank moves DOM nodes instead of
  // recreating them; when the order changes the move is wrapped in a view
  // transition so the rows glide to their new slots.
  const [cards, setCards] = createSignal<CardResult[]>(
    untrack(() => props.cards),
  );
  const [deltas, setDeltas] = createSignal<Record<string, number>>({});
  const [detailed, setDetailed] = createSignal(false);
  createEffect(
    () => props.cards,
    (next) => {
      const prev = untrack(cards);
      const prevById = new Map(prev.map((c) => [c.cardId, c.monthly]));
      const nextDeltas: Record<string, number> = {};
      for (const c of next) {
        const before = prevById.get(c.cardId);
        if (
          before !== undefined &&
          Math.round(before) !== Math.round(c.monthly)
        )
          nextDeltas[c.cardId] = c.monthly - before;
      }
      const orderChanged = orderOf(prev) !== orderOf(next);
      const apply = () => {
        setDeltas(nextDeltas);
        setCards(() => next);
        flush();
      };
      if (orderChanged && transitionable()) {
        (
          document as Document & {
            startViewTransition: (cb: () => void) => unknown;
          }
        ).startViewTransition(apply);
      } else apply();
    },
    { defer: true },
  );
  const maxAbs = () => Math.max(1, ...cards().map((c) => Math.abs(c.net)));
  const reason = (c: CardResult) => {
    const best = c.ruleTotals.find((t) => (t.krw || 0) > 0);
    if (!best) return "적용된 혜택 없음";
    const unit = Object.keys(best.native)[0] ?? "KRW";
    return `${best.label} ${nativeLabel(unit, moneyAmount(best.native) / Math.max(1, props.months))}/월`;
  };
  return (
    <div class="ranking">
      <div class="ranking-head">
        <h3>카드별 순가치 (월 환산)</h3>
        <button
          class="link-btn"
          aria-pressed={detailed() ? "true" : "false"}
          onClick={() => setDetailed((v) => !v)}
        >
          {detailed() ? "세부 내역 접기" : "세부 내역 보기"}
        </button>
      </div>
      <For each={cards()} keyed={(c) => c.cardId}>
        {(c) => {
          const delta = () => deltas()[c().cardId];
          return (
            <div
              class={["rank-row", { top: c().rank === 1 }]}
              data-card-row={c().cardId}
              style={{ "view-transition-name": `rank-${c().cardId}` }}
            >
              <div class="rank-name">
                <span class="rank-no">{c().rank}</span>
                <i class="swatch" style={{ background: c().color }} />
                <b>{c().short}</b>
                <Show
                  when={c().status === "verified"}
                  fallback={
                    <span
                      class="badge assumption"
                      title={c().assumptionNote ?? ""}
                    >
                      가정
                    </span>
                  }
                >
                  <span class="badge verified">검증</span>
                </Show>
              </div>
              <div class="rank-bar">
                <div
                  class={["bar", { neg: c().net < 0 }]}
                  style={{
                    "--ratio": (Math.abs(c().net) / maxAbs()).toFixed(4),
                    background: c().color,
                  }}
                />
                <span class="rank-net">
                  월 {won(c().monthly)}
                  <span class="muted">
                    {" "}
                    · {props.months}개월 {won(c().net)}
                  </span>
                </span>
                <Show when={delta() !== undefined}>
                  <span
                    class={[
                      "delta",
                      "enter-fast",
                      { up: (delta() ?? 0) > 0, down: (delta() ?? 0) < 0 },
                    ]}
                    title="마지막 변경 이후 월 환산 변화"
                  >
                    {(delta() ?? 0) > 0 ? "▲" : "▼"} 월{" "}
                    {won(Math.abs(delta() ?? 0))}
                  </span>
                </Show>
              </div>
              <div class="rank-reason">
                {reason(c())}
                <Show when={c().rank > 1}>
                  <span class="muted">
                    {" "}
                    · 1위와 월{" "}
                    {won(-c().gapToWinner / Math.max(1, props.months), {
                      sign: true,
                    })}
                  </span>
                </Show>
              </div>
              <Show when={detailed()}>
                <div class="rank-detail enter-fast">
                  <div>
                    혜택 {won(c().gross)}
                    <Show when={c().points.length > 0}>
                      {" "}
                      (
                      {c()
                        .points.map((p) => nativeLabel(p.unit, p.amount))
                        .join(" + ")}{" "}
                      적립 → {won(c().pointsValue)} 환산)
                    </Show>{" "}
                    − 연회비 {won(c().cardFees)} − 해외수수료{" "}
                    {won(c().foreignFees)} = 순가치 {won(c().net)}
                  </div>
                  <Show
                    when={
                      c().ruleTotals.filter((t) => (t.krw || 0) > 0).length > 1
                    }
                  >
                    <div>
                      {c()
                        .ruleTotals.filter((t) => (t.krw || 0) > 0)
                        .slice(0, 4)
                        .map(
                          (t) =>
                            `${t.label} ${nativeLabel(Object.keys(t.native)[0] ?? "KRW", moneyAmount(t.native) / Math.max(1, props.months))}/월`,
                        )
                        .join(" · ")}
                    </div>
                  </Show>
                  <Show when={c().pools.length > 0}>
                    <div class="pools">
                      {c().pools.map(poolText).join(" · ")}
                    </div>
                  </Show>
                </div>
              </Show>
            </div>
          );
        }}
      </For>
    </div>
  );
}
