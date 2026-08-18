import { For } from "solid-js";

import { formatMoney, moneyAmount } from "~/format";
import { colorFor } from "~/range/colors";
import type { Range2DResult } from "~/types";

const W = 800;
const H = 400;

/** 2D cell map: which card wins for each (x, y) region. */
export function Range2D(props: { result: Range2DResult }) {
  const xlo = () => moneyAmount(props.result.x.from);
  const xhi = () => moneyAmount(props.result.x.to);
  const ylo = () => moneyAmount(props.result.y.from);
  const yhi = () => moneyAmount(props.result.y.to);
  const sx = (v: number) =>
    xhi() === xlo() ? 0 : ((v - xlo()) / (xhi() - xlo())) * W;
  const sy = (v: number) =>
    yhi() === ylo() ? H : H - ((v - ylo()) / (yhi() - ylo())) * H;
  return (
    <>
      <h3>
        {props.result.x.demand} × {props.result.y.demand}{" "}
        <span class="muted">
          ({props.result.cells.length} cells, {props.result.evaluations}{" "}
          evaluations)
        </span>
      </h3>
      <p class="muted">{props.result.shape_assumption}</p>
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
        viewBox={`-10 -10 ${W + 20} ${H + 40}`}
        width="100%"
        role="img"
        aria-label="winner by region"
      >
        <For each={props.result.cells}>
          {(c) => (
            <rect
              x={sx(moneyAmount(c.x[0])).toFixed(1)}
              y={sy(moneyAmount(c.y[1])).toFixed(1)}
              width={Math.max(
                1,
                sx(moneyAmount(c.x[1])) - sx(moneyAmount(c.x[0])),
              ).toFixed(1)}
              height={Math.max(
                1,
                sy(moneyAmount(c.y[0])) - sy(moneyAmount(c.y[1])),
              ).toFixed(1)}
              fill={colorFor(c.winner, props.result.cards)}
              stroke="var(--bg)"
              stroke-width="0.5"
            >
              <title>
                {`x ${formatMoney(c.x[0])}–${formatMoney(c.x[1])}, y ${formatMoney(c.y[0])}–${formatMoney(c.y[1])}: ${c.winner ?? "depends"} (${formatMoney(c.min_advantage)} … ${formatMoney(c.max_advantage)})`}
              </title>
            </rect>
          )}
        </For>
        <text x="0" y={H + 25}>
          {formatMoney(props.result.x.from)}
        </text>
        <text x={W - 90} y={H + 25}>
          {formatMoney(props.result.x.to)} ({props.result.x.demand})
        </text>
        <text x="0" y="-2">
          {formatMoney(props.result.y.to)} ({props.result.y.demand})
        </text>
      </svg>
    </>
  );
}
