import { escapeHtml, formatMoney } from "../format";
import type { OptimizationResult } from "../types";

export function renderOptimization(o: OptimizationResult): string {
  return `
    <h2>Strategy</h2>
    <p class="muted">Only transformations the scenario declared flexible are considered; required demand is never changed.</p>
    <div class="card">
      <div class="kv">
        <span class="muted">Baseline net value</span><span>${formatMoney(o.baseline.net_value)}</span>
        <span class="muted">Best plan net value</span><span class="winner">${formatMoney(o.best.net_value)}</span>
        <span class="muted">Improvement</span><span>${formatMoney(o.improvement)} (${formatMoney(o.improvement_per_month)} / month)</span>
        <span class="muted">Plans evaluated</span><span>${o.plans_evaluated}</span>
        <span class="muted">Demand conserved</span><span>${o.demand_conserved ? '<span class="badge verified">yes — total planned consumption unchanged</span>' : '<span class="badge draft">NO</span>'}</span>
      </div>
      <ul class="explanation">${o.explanation.map((l) => `<li>${escapeHtml(l)}</li>`).join("")}</ul>
      ${o.strategy.length ? `<table><thead><tr><th>Demand</th><th>Change</th><th>From</th><th>To</th></tr></thead><tbody>${o.strategy.map((s) => `<tr><td>${escapeHtml(s.demand)}</td><td>${escapeHtml(s.kind)}</td><td>${escapeHtml(s.from)}</td><td>${escapeHtml(s.to)}</td></tr>`).join("")}</tbody></table>` : ""}
      <details><summary>Per card (best plan)</summary><ul>${o.best.cards.map((c) => `<li>${escapeHtml(c.card_id)}: ${formatMoney(c.net_value)}</li>`).join("")}</ul></details>
    </div>`;
}
