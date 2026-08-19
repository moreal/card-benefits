import { createSignal, For, onSettled, Show } from "solid-js";

import { moneyAmount } from "~/format";
import { cardColor, cardShort } from "~/pattern/catalog";
import { shapeNote, won } from "~/pattern/format";
import type { RangeResult } from "~/types";

const H = 240;
const PAD_L = 64;
const PAD_R = 12;
const PAD_T = 10;
const PAD_B = 46;
/** Headroom above the highest series so the top line never hugs the frame
 * and the "현재 …" marker label has its own band. */
const HEAD = 18;

/** "약 115만원" / "약 15,000원": a sweep boundary is a bisection artefact,
 * so it is shown rounded rather than to the won. */
export function approxWon(n: number): string {
  if (n >= 100000)
    return `약 ${Math.round(n / 10000).toLocaleString("ko-KR")}만원`;
  return `약 ${won(Math.round(n / 1000) * 1000)}`;
}
/** "약 110만~115만원" for a transition band; collapses to a point when the
 * rounded ends coincide. */
export function approxRange(a: number, b: number): string {
  const lo = approxWon(a);
  const hi = approxWon(b);
  if (lo === hi) return lo;
  return `${lo.replace(/원$/, "")}~${hi.replace(/^약 /, "")}`;
}
/** Where a transition happens: the amount (kept on one line when rendered)
 * and the word after it — a band ("약 110만~115만원" + "사이에서"), or a
 * point when the band rounds to one value ("약 12만원" + "근처에서"). */
export function transitionAt(a: number, b: number): [string, string] {
  const r = approxRange(a, b);
  return [r, r.includes("~") ? "사이에서" : "근처에서"];
}
/** A sentence as text runs; `keep` runs never break across lines. */
export type Run = string | { keep: string };
/** Table boundaries in the axis unit: 만원 once the sweep reaches 100,000원
 * ("110만"; one decimal below a 1,000,000원 sweep, where bands are narrow:
 * "62.1만"), else won. */
export function boundLabel(n: number, decimals: number | null): string {
  if (decimals === null) return won(n);
  if (n === 0) return "0";
  const f = 10 ** decimals;
  const v = Math.round((n / 10000) * f) / f;
  return `${v.toLocaleString("ko-KR", { maximumFractionDigits: decimals })}만`;
}

/**
 * Monthly net value per card over the swept amount, with a winner strip
 * underneath (a projection of the engine's 1-D range analysis).
 */
export function SensitivityChart(props: {
  result: RangeResult;
  months: number;
  itemLabel: string;
  order: string[];
  currentAmount: number | null;
}) {
  // The viewBox follows the container's real width so axis text stays 11px
  // on narrow screens instead of scaling down with the drawing.
  const [W, setW] = createSignal(640);
  let host: HTMLDivElement | undefined;
  onSettled(() => {
    if (!host || typeof ResizeObserver === "undefined") return;
    let frame = 0;
    const ro = new ResizeObserver((entries) => {
      const w = Math.floor(entries[0]?.contentRect.width ?? 640);
      // Defer the write to the next frame: resizing the SVG from inside the
      // observer callback would otherwise trip "ResizeObserver loop".
      cancelAnimationFrame(frame);
      frame = requestAnimationFrame(() => {
        if (w > 0) setW(Math.max(280, w));
      });
    });
    ro.observe(host);
    return () => {
      cancelAnimationFrame(frame);
      ro.disconnect();
    };
  });
  const months = () => Math.max(1, props.months);
  const lo = () => moneyAmount(props.result.parameter.from);
  const hi = () => moneyAmount(props.result.parameter.to);
  const samples = () => props.result.intervals.flatMap((iv) => iv.samples);
  const series = () =>
    props.result.cards.map((cardId) => ({
      cardId,
      points: samples()
        .map((s) => {
          const n = s.net[cardId];
          return n
            ? { x: moneyAmount(s.x), y: moneyAmount(n.min) / months() }
            : null;
        })
        .filter((p): p is { x: number; y: number } => !!p),
    }));
  const ys = () => series().flatMap((s) => s.points.map((p) => p.y));
  const yMin = () => Math.min(0, ...ys());
  const yMax = () => Math.max(0, ...ys());
  const span = () => yMax() - yMin() || 1;
  const sx = (v: number) =>
    PAD_L +
    (hi() === lo() ? 0 : ((v - lo()) / (hi() - lo())) * (W() - PAD_L - PAD_R));
  const sy = (v: number) =>
    PAD_T + HEAD + (1 - (v - yMin()) / span()) * (H - PAD_T - HEAD - PAD_B);
  const bandY = H - PAD_B + 8;
  const path = (points: { x: number; y: number }[]) =>
    points
      .map(
        (p, i) =>
          `${i === 0 ? "M" : "L"}${sx(p.x).toFixed(1)},${sy(p.y).toFixed(1)}`,
      )
      .join(" ");
  // Round-value ticks (1·2·2.5·5 × 10ⁿ), fewer on narrow plots, all in one
  // unit (만원 once the step reaches 10,000) so labels stay short and never
  // collide on a phone; the range end gets a label when the last tick falls
  // well short of it.
  const tickStep = () => {
    const target = W() < 520 ? 3 : 5;
    const raw = Math.max(1, hi() - lo()) / target;
    const mag = 10 ** Math.floor(Math.log10(raw));
    return [1, 2, 2.5, 5, 10].map((m) => m * mag).find((c) => c >= raw) ?? mag;
  };
  const ticks = () => {
    const step = tickStep();
    const out: number[] = [];
    for (let v = Math.ceil(lo() / step) * step; v <= hi() + 1e-6; v += step)
      out.push(v);
    const last = out[out.length - 1] ?? lo();
    if (hi() - last >= step * 0.4) out.push(hi());
    return out;
  };
  const inMan = () => tickStep() >= 10000;
  const tickLabel = (v: number) => {
    if (v === 0) return "0";
    if (inMan())
      return `${(v / 10000).toLocaleString("ko-KR", { maximumFractionDigits: 1 })}만`;
    return `${v.toLocaleString("ko-KR")}원`;
  };
  const tickAnchor = (v: number) => {
    const x = sx(v);
    if (x < PAD_L + 24) return "start";
    if (x > W() - PAD_R - 24) return "end";
    return "middle";
  };
  // The live amount can leave the swept range; keep the marker on the axis.
  const outOfRange = () =>
    props.currentAmount !== null &&
    (props.currentAmount < lo() || props.currentAmount > hi());
  const markerX = () =>
    Math.min(hi(), Math.max(lo(), props.currentAmount ?? lo()));
  const markerAtEnd = () => sx(markerX()) > W() - PAD_R - 90;
  const winnerLabel = (id: string | null) =>
    id ? cardShort(id) : "동률/불확실";
  const legendCards = () => {
    const rank = new Map(props.order.map((id, i) => [id, i]));
    return [...props.result.cards].sort(
      (a, b) => (rank.get(a) ?? 99) - (rank.get(b) ?? 99),
    );
  };
  /** A tie band between two different winners is where the winner flips;
   * the table names it so instead of "동률/불확실 0원 ~ 0원". A band at an
   * end, or between the same winner, is just a close race. */
  const tieLabel = (index: number) => {
    const ivs = props.result.intervals;
    const before = ivs[index - 1]?.winner ?? null;
    const after = ivs[index + 1]?.winner ?? null;
    return before && after && before !== after ? "전환 구간" : "동률/불확실";
  };
  const boundDecimals = () => (hi() >= 1000000 ? 0 : hi() >= 100000 ? 1 : null);
  const bounds = (from: number, to: number) => {
    const d = boundDecimals();
    return `${boundLabel(from, d)}~${boundLabel(to, d)}${d === null ? "" : "원"}`;
  };
  /** One-sentence answer to the section's question, before the chart. Tie
   * bands between two winners read as the transition ("약 110만~115만원
   * 사이에서 …"), boundaries are rounded, and a winner that comes back is
   * "다시". Amounts stay on one line so "약" is never orphaned. */
  const conclusion = (): Run[] => {
    const ivs = props.result.intervals;
    const first = ivs[0]?.winner ?? null;
    const changes: Run[][] = [];
    const seen = new Set<string | null>([first]);
    let last: string | null = first;
    let tie: { from: number; to: number } | null = null;
    ivs.slice(1).forEach((iv) => {
      if (iv.winner === null) {
        tie = { from: moneyAmount(iv.from), to: moneyAmount(iv.to) };
        return;
      }
      if (iv.winner !== last) {
        const [amount, after] =
          tie && last !== null
            ? transitionAt(tie.from, tie.to)
            : [approxWon(moneyAmount(iv.from)), "부터"];
        const again = seen.has(iv.winner) ? "다시 " : "";
        changes.push([
          { keep: amount },
          ` ${after} ${again}${cardShort(iv.winner)} 쪽으로`,
        ]);
        seen.add(iv.winner);
      }
      last = iv.winner;
      tie = null;
    });
    if (changes.length === 0) {
      const ties = ivs.some((iv) => iv.winner === null);
      const only = ivs.find((iv) => iv.winner !== null)?.winner ?? null;
      return [
        `${won(lo())}부터 ${won(hi())}까지 어디서든 ${winnerLabel(only)}${ties && only ? " (일부 구간은 동률에 가까움)" : ""} — 이 항목만으로는 승자가 바뀌지 않습니다.`,
      ];
    }
    return [
      `${won(lo())}에서는 ${winnerLabel(first)}`,
      ...changes.flatMap((c) => [", ", ...c]),
      " 승자가 바뀝니다.",
    ];
  };
  return (
    <>
      <p class="sens-conclusion">
        <For each={conclusion()}>
          {(run) =>
            typeof run === "string" ? run : <span class="keep">{run.keep}</span>
          }
        </For>
      </p>
      <p class="muted">
        <b>{props.itemLabel}</b>의 월 사용액을 {won(lo())}부터 {won(hi())}까지
        바꿀 때의 카드별 월 환산 순가치. 다른 항목은 그대로 (그 외 월 지출{" "}
        {won(moneyAmount(props.result.other_monthly_spend))}).{" "}
        {shapeNote(props.result.shape_assumption, props.itemLabel)}.
      </p>
      <div class="legend">
        <For each={legendCards()}>
          {(c) => (
            <span>
              <i class="swatch" style={{ background: cardColor(c) }} />
              {cardShort(c)}
            </span>
          )}
        </For>
        <span>
          <i class="swatch" style={{ background: "var(--tie)" }} />
          동률/불확실
        </span>
      </div>
      <div ref={(el) => (host = el)}>
        <svg
          viewBox={`0 0 ${W()} ${H}`}
          width="100%"
          role="img"
          aria-label="항목 금액에 따른 카드별 순가치"
        >
          <line
            x1={PAD_L}
            y1={sy(0).toFixed(1)}
            x2={W() - PAD_R}
            y2={sy(0).toFixed(1)}
            stroke="var(--border)"
          />
          <text x={PAD_L - 6} y={(sy(yMax()) + 4).toFixed(1)} text-anchor="end">
            {won(yMax())}
          </text>
          <text x={PAD_L - 6} y={(sy(0) + 4).toFixed(1)} text-anchor="end">
            0원
          </text>
          <Show when={yMin() < 0}>
            <text
              x={PAD_L - 6}
              y={(sy(yMin()) + 4).toFixed(1)}
              text-anchor="end"
            >
              {won(yMin())}
            </text>
          </Show>
          <For each={series()}>
            {(s) => (
              <Show when={s.points.length > 0}>
                <path
                  d={path(s.points)}
                  fill="none"
                  stroke={cardColor(s.cardId)}
                  stroke-width="2"
                >
                  <title>{cardShort(s.cardId)}</title>
                </path>
              </Show>
            )}
          </For>
          <Show when={props.currentAmount !== null}>
            <line
              x1={sx(markerX()).toFixed(1)}
              y1={PAD_T}
              x2={sx(markerX()).toFixed(1)}
              y2={bandY + 10}
              stroke="var(--fg)"
              stroke-dasharray="4 3"
            >
              <title>현재 값</title>
            </line>
            <text
              class="halo"
              x={(sx(markerX()) + (markerAtEnd() ? -4 : 4)).toFixed(1)}
              y={PAD_T + 10}
              text-anchor={markerAtEnd() ? "end" : "start"}
            >
              현재 {won(props.currentAmount ?? 0)}
              {outOfRange() ? " (범위 밖)" : ""}
            </text>
          </Show>
          <For each={props.result.intervals}>
            {(iv) => (
              <rect
                x={sx(moneyAmount(iv.from)).toFixed(1)}
                y={bandY}
                width={Math.max(
                  1,
                  sx(moneyAmount(iv.to)) - sx(moneyAmount(iv.from)),
                ).toFixed(1)}
                height="10"
                fill={cardColor(iv.winner)}
              >
                <title>
                  {`${won(moneyAmount(iv.from))} – ${won(moneyAmount(iv.to))}: ${winnerLabel(iv.winner)} (${won(moneyAmount(iv.min_advantage))} … ${won(moneyAmount(iv.max_advantage))})`}
                </title>
              </rect>
            )}
          </For>
          <For each={ticks()}>
            {(v) => (
              <text x={sx(v).toFixed(1)} y={H - 4} text-anchor={tickAnchor(v)}>
                {tickLabel(v)}
              </text>
            )}
          </For>
        </svg>
      </div>
      <div class="table-wrap">
        <table class="sens-table">
          <thead>
            <tr>
              <th>
                구간 <span class="th-sub">(월 사용액)</span>
              </th>
              <th>유리한 카드</th>
              <th class="num">우위 (월)</th>
            </tr>
          </thead>
          <tbody>
            <For each={props.result.intervals}>
              {(iv, i) => (
                <tr class={{ tie: iv.winner === null }}>
                  <td class="num">
                    {bounds(moneyAmount(iv.from), moneyAmount(iv.to))}
                  </td>
                  <Show
                    when={iv.winner}
                    fallback={
                      <td title="동률/불확실">
                        <b>{tieLabel(i())}</b>
                      </td>
                    }
                  >
                    <td style={{ color: cardColor(iv.winner) }}>
                      <b>{winnerLabel(iv.winner)}</b>
                    </td>
                  </Show>
                  <td class="num">
                    <Show when={iv.winner} fallback={"—"}>
                      {Math.round(
                        moneyAmount(iv.min_advantage) / months(),
                      ).toLocaleString("ko-KR")}
                      ~{won(moneyAmount(iv.max_advantage) / months())}
                    </Show>
                  </td>
                </tr>
              )}
            </For>
          </tbody>
        </table>
      </div>
    </>
  );
}
