import { For, Show } from "solid-js";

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

/** Cards ordered by net value with bars, fees, and top benefit lines. */
export function Ranking(props: { cards: CardResult[]; months: number }) {
  const maxAbs = () => Math.max(1, ...props.cards.map((c) => Math.abs(c.net)));
  return (
    <div class="ranking">
      <For each={props.cards}>
        {(c) => {
          const top3 = () =>
            c.ruleTotals.filter((t) => (t.krw || 0) > 0).slice(0, 3);
          return (
            <div
              class={["rank-row", { top: c.rank === 1 }]}
              data-card-row={c.cardId}
            >
              <div class="rank-name">
                <span class="rank-no">{c.rank}</span>{" "}
                <i class="swatch" style={{ background: c.color }} />
                <b>{c.short}</b>{" "}
                <Show
                  when={c.status === "verified"}
                  fallback={
                    <span
                      class="badge assumption"
                      title={c.assumptionNote ?? ""}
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
                  class={["bar", { neg: c.net < 0 }]}
                  style={{
                    width: `${((Math.abs(c.net) / maxAbs()) * 100).toFixed(1)}%`,
                    background: c.color,
                  }}
                />
                <span class="rank-net">
                  {won(c.net)}{" "}
                  <span class="muted">
                    / {props.months}개월 · 월 {won(c.monthly)}
                  </span>
                </span>
              </div>
              <div class="rank-detail muted">
                혜택 {won(c.gross)}
                <Show when={c.points.length > 0}>
                  {" "}
                  <span class="muted">
                    (
                    {c.points
                      .map((p) => nativeLabel(p.unit, p.amount))
                      .join(" + ")}{" "}
                    적립 → {won(c.pointsValue)} 환산)
                  </span>
                </Show>{" "}
                − 연회비 {won(c.cardFees)} − 해외수수료 {won(c.foreignFees)}
                <Show when={c.rank > 1}>
                  {" "}
                  · 1위와 {won(-c.gapToWinner, { sign: true })}
                </Show>
              </div>
              <div class="rank-breakdown muted">
                <Show when={top3().length > 0} fallback="적용된 혜택 없음">
                  {top3()
                    .map(
                      (t) =>
                        `${t.label} ${nativeLabel(Object.keys(t.native)[0] ?? "KRW", moneyAmount(t.native) / Math.max(1, props.months))}/월`,
                    )
                    .join(" · ")}
                </Show>
                <Show when={c.pools.length > 0}>
                  <div class="pools">{c.pools.map(poolText).join(" · ")}</div>
                </Show>
              </div>
            </div>
          );
        }}
      </For>
    </div>
  );
}
