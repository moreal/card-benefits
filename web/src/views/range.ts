import { escapeHtml, formatMoney, moneyAmount } from "../format";
import type {
  Cell,
  Interval,
  Range2DResult,
  RangeResult,
  Scenario,
} from "../types";
import { allDemands, isOptional } from "../scenario-edit";

const COLORS = ["#d97706", "#2563eb", "#059669", "#7c3aed", "#db2777"];

export function colorFor(cardId: string | null, cards: string[]): string {
  if (cardId === null) return "var(--tie)";
  const i = cards.indexOf(cardId);
  return COLORS[i % COLORS.length] ?? "#888";
}

export function renderRangeForm(
  scenario: Scenario,
  defaults: { x: string; y: string },
): string {
  const options = allDemands(scenario)
    .filter((d) => !isOptional(d))
    .map(
      (d) =>
        `<option value="${escapeHtml(d.id)}">${escapeHtml(d.display_name ?? d.id)}</option>`,
    )
    .join("");
  return `
    <h2>Range explorer</h2>
    <p class="muted">Vary one demand's monthly amount (1D) or two (2D). Breakpoints come from the card programs; the winner is declared only where sampled points agree.</p>
    <div class="grid">
      <div class="card">
        <h3>X axis</h3>
        <label>Demand <select data-range-x>${options}</select></label>
        <label>from <input type="number" min="0" step="10000" value="0" data-range-x-from /></label>
        <label>to <input type="number" min="0" step="10000" value="400000" data-range-x-to /></label>
      </div>
      <div class="card">
        <h3>Y axis (optional)</h3>
        <label>Demand <select data-range-y><option value="">— none (1D) —</option>${options}</select></label>
        <label>from <input type="number" min="0" step="10000" value="0" data-range-y-from /></label>
        <label>to <input type="number" min="0" step="10000" value="200000" data-range-y-to /></label>
      </div>
      <div class="card">
        <h3>Options</h3>
        <label>Resolution <input type="number" min="1000" step="1000" value="10000" data-range-resolution /></label>
        <label>Shape <select data-range-shape><option value="current">current batching</option><option value="best_worst">best / worst over allowed batching</option></select></label>
        <p><button class="primary" data-action="analyze">Analyze</button></p>
      </div>
    </div>
    <div id="range-result"></div>
    <script type="application/json" id="range-defaults">${escapeHtml(JSON.stringify(defaults))}</script>`;
}

/** Horizontal band chart of 1D intervals (pure; unit-tested). */
export function renderRange1D(r: RangeResult): string {
  const lo = moneyAmount(r.parameter.from);
  const hi = moneyAmount(r.parameter.to);
  const width = 900;
  const scale = (v: number) => (hi === lo ? 0 : ((v - lo) / (hi - lo)) * width);
  const bands = r.intervals
    .map((iv) => {
      const x0 = scale(moneyAmount(iv.from));
      const x1 = scale(moneyAmount(iv.to));
      const title = `${formatMoney(iv.from)} – ${formatMoney(iv.to)}: ${iv.winner ?? "depends"} (${formatMoney(iv.min_advantage)} … ${formatMoney(iv.max_advantage)})`;
      return `<rect x="${x0.toFixed(1)}" y="20" width="${Math.max(1, x1 - x0).toFixed(1)}" height="40" fill="${colorFor(iv.winner, r.cards)}"><title>${escapeHtml(title)}</title></rect>`;
    })
    .join("");
  const ticks = r.breakpoints
    .map(
      (b) =>
        `<line x1="${scale(moneyAmount(b)).toFixed(1)}" y1="15" x2="${scale(moneyAmount(b)).toFixed(1)}" y2="65" stroke="var(--fg)" stroke-dasharray="3 3"><title>breakpoint ${escapeHtml(formatMoney(b))}</title></line>`,
    )
    .join("");
  const other = moneyAmount(r.other_monthly_spend);
  const legend =
    r.cards
      .map(
        (c) =>
          `<span><i class="swatch" style="background:${colorFor(c, r.cards)}"></i>${escapeHtml(c)}</span>`,
      )
      .join("") +
    `<span><i class="swatch" style="background:var(--tie)"></i>depends / tie</span>`;
  const table = r.intervals
    .map(
      (iv) =>
        `<tr><td class="num">${formatMoney(iv.from)}</td><td class="num">${formatMoney(iv.to)}</td><td class="num muted">${formatMoney({ KRW: other + moneyAmount(iv.from) })} – ${formatMoney({ KRW: other + moneyAmount(iv.to) })}</td><td style="color:${colorFor(iv.winner, r.cards)}">${escapeHtml(iv.winner ?? "depends")}</td><td class="num">${formatMoney(iv.min_advantage)}</td><td class="num">${formatMoney(iv.max_advantage)}</td><td class="muted">${escapeHtml(iv.note)}</td></tr>`,
    )
    .join("");
  return `
    <h3>${escapeHtml(r.parameter.demand)}: ${formatMoney(r.parameter.from)} → ${formatMoney(r.parameter.to)} <span class="muted">(${r.evaluations} evaluations)</span></h3>
    <p class="muted">${escapeHtml(r.shape_assumption)}. Other monthly demand: ${formatMoney(r.other_monthly_spend)} — total spend = x + that.</p>
    <div class="legend">${legend}</div>
    <svg viewBox="0 0 ${width} 80" width="100%" height="80" role="img" aria-label="winner by range">${bands}${ticks}<text x="0" y="78">${escapeHtml(formatMoney(r.parameter.from))}</text><text x="${width - 80}" y="78">${escapeHtml(formatMoney(r.parameter.to))}</text></svg>
    <table><thead><tr><th class="num">From</th><th class="num">To</th><th class="num">Total spend</th><th>Winner</th><th class="num">Min advantage</th><th class="num">Max advantage</th><th>Note</th></tr></thead><tbody>${table}</tbody></table>`;
}

/** 2D cell map (pure). */
export function renderRange2D(r: Range2DResult): string {
  const xlo = moneyAmount(r.x.from);
  const xhi = moneyAmount(r.x.to);
  const ylo = moneyAmount(r.y.from);
  const yhi = moneyAmount(r.y.to);
  const W = 800;
  const H = 400;
  const sx = (v: number) => (xhi === xlo ? 0 : ((v - xlo) / (xhi - xlo)) * W);
  const sy = (v: number) =>
    yhi === ylo ? H : H - ((v - ylo) / (yhi - ylo)) * H;
  const rects = r.cells
    .map((c: Cell) => {
      const x0 = sx(moneyAmount(c.x[0]));
      const x1 = sx(moneyAmount(c.x[1]));
      const y0 = sy(moneyAmount(c.y[1]));
      const y1 = sy(moneyAmount(c.y[0]));
      const title = `x ${formatMoney(c.x[0])}–${formatMoney(c.x[1])}, y ${formatMoney(c.y[0])}–${formatMoney(c.y[1])}: ${c.winner ?? "depends"} (${formatMoney(c.min_advantage)} … ${formatMoney(c.max_advantage)})`;
      return `<rect x="${x0.toFixed(1)}" y="${y0.toFixed(1)}" width="${Math.max(1, x1 - x0).toFixed(1)}" height="${Math.max(1, y1 - y0).toFixed(1)}" fill="${colorFor(c.winner, r.cards)}" stroke="var(--bg)" stroke-width="0.5"><title>${escapeHtml(title)}</title></rect>`;
    })
    .join("");
  const legend =
    r.cards
      .map(
        (c) =>
          `<span><i class="swatch" style="background:${colorFor(c, r.cards)}"></i>${escapeHtml(c)}</span>`,
      )
      .join("") +
    `<span><i class="swatch" style="background:var(--tie)"></i>depends / tie</span>`;
  return `
    <h3>${escapeHtml(r.x.demand)} × ${escapeHtml(r.y.demand)} <span class="muted">(${r.cells.length} cells, ${r.evaluations} evaluations)</span></h3>
    <p class="muted">${escapeHtml(r.shape_assumption)}</p>
    <div class="legend">${legend}</div>
    <svg viewBox="-10 -10 ${W + 20} ${H + 40}" width="100%" role="img" aria-label="winner by region">${rects}
      <text x="0" y="${H + 25}">${escapeHtml(formatMoney(r.x.from))}</text><text x="${W - 90}" y="${H + 25}">${escapeHtml(formatMoney(r.x.to))} (${escapeHtml(r.x.demand)})</text>
      <text x="0" y="-2">${escapeHtml(formatMoney(r.y.to))} (${escapeHtml(r.y.demand)})</text>
    </svg>`;
}

export function intervalAt(
  intervals: Interval[],
  x: number,
): Interval | undefined {
  return intervals.find(
    (iv) => moneyAmount(iv.from) <= x && x < moneyAmount(iv.to),
  );
}
