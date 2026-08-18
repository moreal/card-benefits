import { api } from "../api";
import { escapeHtml, formatMoney } from "../format";
import {
  allDemands,
  demandAmount,
  isOptional,
  monthlyTotal,
} from "../scenario-edit";
import type { Scenario } from "../types";

export interface ScenarioViewModel {
  scenario: Scenario;
  cardIds: string[];
  allCards: { card_id: string; display_name: string }[];
}

export async function loadDefaultScenario(): Promise<Scenario> {
  const list = await api.scenarios();
  const first =
    list.find((s) => s.scenario_id === "motivating-ai-household") ?? list[0];
  if (!first) throw new Error("no scenario fixtures available");
  return api.scenario(first.scenario_id);
}

/** Renders the editor. Interaction is wired by `bindScenarioEditor` via data-* attributes. */
export function renderScenarioEditor(vm: ScenarioViewModel): string {
  const s = vm.scenario;
  const rate = s.fx_quotes[0]?.rate ?? 1350;
  const rows = allDemands(s)
    .map((d) => {
      const currency = Object.keys(d.amount as object)[0];
      const optional = isOptional(d);
      const alts = d.alternatives.length
        ? d.alternatives
            .map(
              (a) =>
                `${a.id}${a.default ? " (default)" : ""}: ${formatMoney(a.amount)}`,
            )
            .join(" · ")
        : "";
      const flex = d.flexibility;
      const batching = flex.batching.allowed
        ? `<input type="number" min="${flex.batching.min_batches}" max="${Math.max(flex.batching.max_batches, flex.batching.current_batches)}" value="${flex.batching.current_batches}" data-batches="${escapeHtml(d.id)}" /> <span class="muted">now; may use ${flex.batching.min_batches}–${flex.batching.max_batches}</span>`
        : `${flex.batching.current_batches}`;
      return `<tr>
        <td>${escapeHtml(d.display_name ?? d.id)}<div class="muted">${escapeHtml(d.id)} · ${escapeHtml(d.merchant)}${d.category ? " · " + escapeHtml(d.category) : ""} · ${escapeHtml(d.geography)}</div>${alts ? `<div class="muted">alternatives: ${escapeHtml(alts)}</div>` : ""}</td>
        <td class="num">${optional ? `<span class="muted">optional (never spent)</span>` : `<input type="number" min="0" step="${currency === "USD" ? "1" : "1000"}" value="${demandAmount(d)}" data-amount="${escapeHtml(d.id)}" /> ${escapeHtml(currency === "required_range" ? "KRW" : currency)}`}</td>
        <td>${batching}</td>
        <td>${flex.date_window.days ? `${flex.date_window.days} days` : "—"}</td>
        <td>${flex.card_assignment.allowed ? "flexible" : (d.card ?? "primary")}</td>
      </tr>`;
    })
    .join("");
  const cardOptions = vm.allCards
    .map(
      (c) =>
        `<label><input type="checkbox" data-card="${escapeHtml(c.card_id)}" ${vm.cardIds.includes(c.card_id) ? "checked" : ""}/> ${escapeHtml(c.display_name)}</label>`,
    )
    .join(" ");
  const ownedOptions = vm.allCards
    .map(
      (c) =>
        `<label><input type="checkbox" data-owned="${escapeHtml(c.card_id)}" ${s.cards_owned.includes(c.card_id) ? "checked" : ""}/> ${escapeHtml(c.display_name)}</label>`,
    )
    .join(" ");
  return `
    <h2>Scenario: ${escapeHtml(s.id ?? "custom")}</h2>
    <p class="muted">${escapeHtml(s.description ?? "")}</p>
    <div class="grid">
      <div class="card">
        <h3>Horizon &amp; environment</h3>
        <div class="kv">
          <label for="months">Months</label><span><input id="months" type="number" min="1" max="36" value="${s.horizon.months}" data-months /> from ${escapeHtml(s.horizon.start_month)} (warm-up ${s.warmup_months})</span>
          <label for="fx">USD→KRW</label><span><input id="fx" type="number" min="1" step="10" value="${rate}" data-fx /> <span class="muted">explicit quote; the engine never fetches rates</span></span>
          <label for="fee">Annual fee mode</label><span><select id="fee" data-fee-mode><option value="acquisition" ${s.fee_mode === "acquisition" ? "selected" : ""}>acquisition (charge over horizon)</option><option value="existing_portfolio" ${s.fee_mode === "existing_portfolio" ? "selected" : ""}>existing portfolio (sunk)</option></select></span>
        </div>
      </div>
      <div class="card">
        <h3>Cards</h3>
        <div>Compare: ${cardOptions}</div>
        <div style="margin-top:0.4rem">Owned (optimizer portfolio): ${ownedOptions}</div>
        <p class="muted">Monthly demand at the current quote: <strong>${escapeHtml(formatMoney({ KRW: Math.round(monthlyTotal(s)) }))}</strong></p>
      </div>
    </div>
    <h3>Demands</h3>
    <table><thead><tr><th>Demand</th><th class="num">Monthly amount</th><th>Batches</th><th>Date window</th><th>Card</th></tr></thead><tbody>${rows}</tbody></table>
    <p>
      <button class="primary" data-action="compare">Compare</button>
      <button data-action="optimize">Optimize (owned cards)</button>
      <button data-action="reset">Reset to fixture</button>
    </p>
    <div id="scenario-result"></div>`;
}
