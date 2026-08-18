import { For } from "solid-js";

import { formatMoney, moneyAmount } from "~/format";
import { colorFor } from "~/range/colors";
import type { RangeResult } from "~/types";

const WIDTH = 900;

/** Horizontal band chart of 1D intervals plus the interval table. */
export function Range1D(props: { result: RangeResult }) {
  const lo = () => moneyAmount(props.result.parameter.from);
  const hi = () => moneyAmount(props.result.parameter.to);
  const scale = (v: number) =>
    hi() === lo() ? 0 : ((v - lo()) / (hi() - lo())) * WIDTH;
  const other = () => moneyAmount(props.result.other_monthly_spend);
  const title = (iv: RangeResult["intervals"][number]) =>
    `${formatMoney(iv.from)} – ${formatMoney(iv.to)}: ${iv.winner ?? "depends"} (${formatMoney(iv.min_advantage)} … ${formatMoney(iv.max_advantage)})`;
  return (
    <>
      <h3>
        {props.result.parameter.demand}:{" "}
        {formatMoney(props.result.parameter.from)} →{" "}
        {formatMoney(props.result.parameter.to)}{" "}
        <span class="muted">({props.result.evaluations} evaluations)</span>
      </h3>
      <p class="muted">
        {props.result.shape_assumption}. Other monthly demand:{" "}
        {formatMoney(props.result.other_monthly_spend)} — total spend = x +
        that.
      </p>
      <div class="legend">
        <For each={props.result.cards}>
          {(c) => (
            <span>
              <i
                class="swatch"
                style={{ background: colorFor(c, props.result.cards) }}
              />
              {c}
            </span>
          )}
        </For>
        <span>
          <i class="swatch" style={{ background: "var(--tie)" }} />
          depends / tie
        </span>
      </div>
      <svg
        viewBox={`0 0 ${WIDTH} 80`}
        width="100%"
        height="80"
        role="img"
        aria-label="winner by range"
      >
        <For each={props.result.intervals}>
          {(iv) => (
            <rect
              x={scale(moneyAmount(iv.from)).toFixed(1)}
              y="20"
              width={Math.max(
                1,
                scale(moneyAmount(iv.to)) - scale(moneyAmount(iv.from)),
              ).toFixed(1)}
              height="40"
              fill={colorFor(iv.winner, props.result.cards)}
            >
              <title>{title(iv)}</title>
            </rect>
          )}
        </For>
        <For each={props.result.breakpoints}>
          {(b) => (
            <line
              x1={scale(moneyAmount(b)).toFixed(1)}
              y1="15"
              x2={scale(moneyAmount(b)).toFixed(1)}
              y2="65"
              stroke="var(--fg)"
              stroke-dasharray="3 3"
            >
              <title>breakpoint {formatMoney(b)}</title>
            </line>
          )}
        </For>
        <text x="0" y="78">
          {formatMoney(props.result.parameter.from)}
        </text>
        <text x={WIDTH - 80} y="78">
          {formatMoney(props.result.parameter.to)}
        </text>
      </svg>
      <table>
        <thead>
          <tr>
            <th class="num">From</th>
            <th class="num">To</th>
            <th class="num">Total spend</th>
            <th>Winner</th>
            <th class="num">Min advantage</th>
            <th class="num">Max advantage</th>
            <th>Note</th>
          </tr>
        </thead>
        <tbody>
          <For each={props.result.intervals}>
            {(iv) => (
              <tr>
                <td class="num">{formatMoney(iv.from)}</td>
                <td class="num">{formatMoney(iv.to)}</td>
                <td class="num muted">
                  {formatMoney({ KRW: other() + moneyAmount(iv.from) })} –{" "}
                  {formatMoney({ KRW: other() + moneyAmount(iv.to) })}
                </td>
                <td style={{ color: colorFor(iv.winner, props.result.cards) }}>
                  {iv.winner ?? "depends"}
                </td>
                <td class="num">{formatMoney(iv.min_advantage)}</td>
                <td class="num">{formatMoney(iv.max_advantage)}</td>
                <td class="muted">{iv.note}</td>
              </tr>
            )}
          </For>
        </tbody>
      </table>
    </>
  );
}
