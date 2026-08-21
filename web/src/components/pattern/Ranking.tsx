import {
  type Accessor,
  createEffect,
  createSignal,
  flush,
  For,
  getOwner,
  runWithOwner,
  type Setter,
  Show,
  untrack,
} from "solid-js";

import { moneyAmount } from "~/format";
import {
  type CardResult,
  type PoolUsage,
  REASON_LABELS,
} from "~/pattern/analyze";
import { nativeLabel, won } from "~/pattern/format";

function poolText(p: PoolUsage): string {
  const unit = p.unit === "KRW" ? "원" : "P";
  if (p.monthsAtZero > 0 && p.avgCapacity === 0)
    return `${p.label}: 전월 실적 미달 (한도 0)`;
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

/** The one line that explains a card's position: its biggest benefit, or why
 * it earned nothing, plus any binding cap. */
export function reasonFor(c: CardResult, months: number): string {
  const exhausted = c.pools.filter(
    (p) => p.avgCapacity > 0 && p.avgUsed / p.avgCapacity >= 0.999,
  );
  const capNote = exhausted.length
    ? ` · ${exhausted.map((p) => p.label).join(", ")} 소진`
    : "";
  const best = c.ruleTotals.find((t) => (t.krw || 0) > 0);
  if (best) {
    const unit = Object.keys(best.native)[0] ?? "KRW";
    return `${best.label} ${nativeLabel(unit, moneyAmount(best.native) / Math.max(1, months))}/월${capNote}`;
  }
  // Nothing earned: say why, from the rules this pattern actually matched.
  const blocker = Object.entries(c.blockers).sort((a, b) => b[1] - a[1])[0];
  if (blocker) return `혜택 없음 — ${REASON_LABELS[blocker[0]] ?? blocker[0]}`;
  return "이 패턴에 해당하는 혜택 없음";
}

/**
 * Cards ordered by net value. Each row: rank, name, a bar with the monthly
 * net (diverging around zero when a card is negative), the value, and the
 * single biggest reason. Fees, points and pool usage stay behind one
 * "세부 내역" toggle so the comparison scans as five equal rows. A delta chip
 * shows what the last edit did to each card.
 */
export function Ranking(props: {
  cards: CardResult[];
  months: number;
  /** Changes when the pattern changed structurally; deltas reset then. */
  deltaKey: string;
  stale: boolean;
}) {
  // One stable row object per card holds that card's latest result in a
  // signal, so a re-rank reorders existing DOM nodes (identity-keyed <For>)
  // and the bars transition instead of being rebuilt. When the order
  // changes the move is wrapped in a view transition so rows glide.
  interface Row {
    id: string;
    card: Accessor<CardResult>;
    setCard: Setter<CardResult>;
  }
  const owner = getOwner();
  const rowByCard = new Map<string, Row>();
  const freshRow = (c: CardResult): Row =>
    runWithOwner(owner, () => {
      const [card, setCard] = createSignal(c);
      return { id: c.cardId, card, setCard };
    });
  const rowFor = (c: CardResult): Row => {
    let row = rowByCard.get(c.cardId);
    if (!row) {
      row = freshRow(c);
      rowByCard.set(c.cardId, row);
    }
    return row;
  };
  const [rows, setRows] = createSignal<Row[]>(
    untrack(() => props.cards).map(rowFor),
  );
  const cards = () => rows().map((r) => r.card());
  const [deltas, setDeltas] = createSignal<Record<string, number>>({});
  const [detailed, setDetailed] = createSignal(false);
  let lastKey = untrack(() => props.deltaKey);
  createEffect(
    () => [props.cards, props.deltaKey] as const,
    ([next, key]) => {
      const prev = untrack(cards);
      const prevById = new Map(prev.map((c) => [c.cardId, c.monthly]));
      const nextDeltas: Record<string, number> = {};
      if (key === lastKey)
        for (const c of next) {
          const before = prevById.get(c.cardId);
          if (
            before !== undefined &&
            Math.round(before) !== Math.round(c.monthly)
          )
            nextDeltas[c.cardId] = c.monthly - before;
        }
      lastKey = key;
      const orderChanged = orderOf(prev) !== orderOf(next);
      const apply = () => {
        setDeltas(nextDeltas);
        if (orderChanged) {
          // solid-js 2.0.0-rc.0's list reconciler can drop a node on some
          // permutations (e.g. abcde → baecd), so a re-rank rebuilds the rows
          // instead of moving them; the view transition still morphs them by
          // `view-transition-name`, and the bars settle at their new lengths.
          rowByCard.clear();
          for (const c of next) rowByCard.set(c.cardId, freshRow(c));
        } else {
          for (const c of next) rowFor(c).setCard(() => c);
        }
        setRows(next.map(rowFor));
        flush();
      };
      if (orderChanged && transitionable()) {
        const vt = (
          document as Document & {
            startViewTransition: (cb: () => void) => {
              finished?: Promise<void>;
            };
          }
        ).startViewTransition(apply);
        // A transition started while another runs is skipped (AbortError);
        // that is expected during rapid edits.
        vt.finished?.catch(() => undefined);
      } else apply();
    },
    { defer: true },
  );
  // Diverging scale: positive bars grow right from a zero baseline, negative
  // bars grow left, so a bigger loss never reads as a bigger bar.
  const posMax = () => Math.max(0, ...cards().map((c) => c.net));
  const negMax = () => Math.max(0, ...cards().map((c) => -c.net));
  const span = () => Math.max(1, posMax() + negMax());
  const baseline = () => negMax() / span();
  /** Display rank with ties ("공동 2위" when nets are equal). */
  const rankLabel = (c: CardResult) => {
    const all = cards();
    const first = all.findIndex((x) => Math.round(x.net) === Math.round(c.net));
    const tied =
      all.filter((x) => Math.round(x.net) === Math.round(c.net)).length > 1;
    return { rank: first + 1, tied };
  };
  const geometry = (net: number) => {
    const ratio = Math.abs(net) / span();
    const x = net >= 0 ? baseline() : baseline() - ratio;
    return { ratio: ratio.toFixed(4), x: `${(x * 100).toFixed(2)}%` };
  };
  return (
    <div class="ranking">
      <div class="ranking-head">
        <h3>
          카드별 순가치{" "}
          <span class="muted">(월 환산, 연회비·해외수수료 차감 후)</span>
        </h3>
        <button
          class="link-btn"
          aria-pressed={detailed() ? "true" : "false"}
          onClick={() => setDetailed((v) => !v)}
        >
          {detailed() ? "세부 내역 접기" : "세부 내역 보기"}
        </button>
      </div>
      <For each={rows()}>
        {(row) => {
          const c = row.card;
          const delta = () => deltas()[c().cardId];
          const g = () => geometry(c().net);
          return (
            <div
              class={["rank-row", { top: c().rank === 1 }]}
              data-card-row={c().cardId}
              style={{ "view-transition-name": `rank-${c().cardId}` }}
            >
              <div class="rank-name">
                <span
                  class="rank-no"
                  title={
                    rankLabel(c()).tied
                      ? `공동 ${rankLabel(c()).rank}위`
                      : `${rankLabel(c()).rank}위`
                  }
                >
                  {rankLabel(c()).tied ? "=" : ""}
                  {rankLabel(c()).rank}
                </span>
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
                <Show when={c().discontinued}>
                  <span
                    class="badge discontinued"
                    title="신규발급이 중단된 카드입니다 — 이미 보유 중이라면 비교 의미가 있습니다"
                  >
                    발급 중단
                  </span>
                </Show>
              </div>
              <div class="rank-bar" aria-hidden="true">
                <Show when={negMax() > 0}>
                  <span
                    class="baseline"
                    style={{ left: `${(baseline() * 100).toFixed(2)}%` }}
                  />
                </Show>
                <div
                  class={["bar", { neg: c().net < 0 }]}
                  style={{
                    "--ratio": g().ratio,
                    "--x": g().x,
                    background: c().color,
                  }}
                />
              </div>
              <div class="rank-value">
                <span class={["rank-net", { neg: c().net < 0 }]}>
                  월 {won(c().monthly)}
                </span>
                <Show when={delta() !== undefined && !props.stale}>
                  <span
                    class={[
                      "delta",
                      "enter-fast",
                      { up: (delta() ?? 0) > 0, down: (delta() ?? 0) < 0 },
                    ]}
                    title="마지막 변경 이후 월 환산 변화"
                  >
                    {(delta() ?? 0) > 0 ? "▲" : "▼"}{" "}
                    {won(Math.abs(delta() ?? 0))}
                  </span>
                </Show>
              </div>
              <div class="rank-reason">
                {reasonFor(c(), props.months)}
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
                    {props.months}개월 혜택 {won(c().gross)}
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
                    <Show when={c().feesWaived > 0}>
                      {" "}
                      <span class="muted">
                        (해외수수료 {won(c().feesWaived)}은 실적 조건 충족으로
                        면제)
                      </span>
                    </Show>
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
