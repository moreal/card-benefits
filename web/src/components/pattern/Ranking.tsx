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

/** Cards ordered by net value with bars, fees, and top benefit lines. */
export function Ranking(props: { cards: CardResult[]; months: number }) {
  // Rows are keyed by card id so a re-rank moves DOM nodes instead of
  // recreating them; when the order changes the move is wrapped in a view
  // transition so the rows glide to their new slots.
  const [cards, setCards] = createSignal<CardResult[]>(
    untrack(() => props.cards),
  );
  createEffect(
    () => props.cards,
    (next) => {
      const orderChanged = orderOf(untrack(cards)) !== orderOf(next);
      const apply = () => {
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
  return (
    <div class="ranking">
      <For each={cards()} keyed={(c) => c.cardId}>
        {(card) => {
          const c = card;
          const top3 = () =>
            c()
              .ruleTotals.filter((t) => (t.krw || 0) > 0)
              .slice(0, 3);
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
                      가정 포함
                    </span>
                  }
                >
                  <span class="badge verified">검증됨</span>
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
                  {won(c().net)}{" "}
                  <span class="muted">
                    / {props.months}개월 · 월 {won(c().monthly)}
                  </span>
                </span>
              </div>
              <div class="rank-detail">
                혜택 {won(c().gross)}
                <Show when={c().points.length > 0}>
                  {" "}
                  (
                  {c()
                    .points.map((p) => nativeLabel(p.unit, p.amount))
                    .join(" + ")}{" "}
                  적립 → {won(c().pointsValue)} 환산)
                </Show>{" "}
                − 연회비 {won(c().cardFees)} − 해외수수료 {won(c().foreignFees)}
                <Show when={c().rank > 1}>
                  {" "}
                  · 1위와 {won(-c().gapToWinner, { sign: true })}
                </Show>
              </div>
              <div class="rank-breakdown">
                <Show when={top3().length > 0} fallback="적용된 혜택 없음">
                  {top3()
                    .map(
                      (t) =>
                        `${t.label} ${nativeLabel(Object.keys(t.native)[0] ?? "KRW", moneyAmount(t.native) / Math.max(1, props.months))}/월`,
                    )
                    .join(" · ")}
                </Show>
                <Show when={c().pools.length > 0}>
                  <div class="pools">{c().pools.map(poolText).join(" · ")}</div>
                </Show>
              </div>
            </div>
          );
        }}
      </For>
    </div>
  );
}
