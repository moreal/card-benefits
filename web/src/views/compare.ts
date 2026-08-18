import { escapeHtml, formatMoney, moneyAmount } from "../format";
import type { CardComparison, ComparisonResult, RuleTrace } from "../types";

export function renderComparison(r: ComparisonResult): string {
  const rows = r.cards
    .map(
      (c) => `<tr class="${c.card_id === r.winner ? "winner" : ""}">
        <td>${escapeHtml(c.display_name)} <span class="badge ${c.verification_status === "verified" ? "verified" : "draft"}">${escapeHtml(c.verification_status)}</span></td>
        <td class="num">${formatMoney(c.gross_rewards)}</td>
        <td class="num">${formatMoney(c.card_fees)}</td>
        <td class="num">${formatMoney(c.foreign_fees)}</td>
        <td class="num">${formatMoney(c.net_value)}</td>
        <td class="num muted">${formatMoney(c.monthly_equivalent)}</td>
      </tr>`,
    )
    .join("");
  return `
    <h2>Comparison <span class="muted">(${r.months} months, ${escapeHtml(r.fee_mode)} fee mode)</span></h2>
    <table><thead><tr><th>Card</th><th class="num">Gross rewards</th><th class="num">Card fees</th><th class="num">Foreign fees</th><th class="num">Net value</th><th class="num">≈ / month</th></tr></thead><tbody>${rows}</tbody></table>
    <p>${r.explanation.map((l) => `<div class="${l.kind === "verdict" ? "winner" : ""}">${escapeHtml(l.text)}</div>`).join("")}</p>
    <div class="grid">${r.cards.map(renderCardExplanation).join("")}</div>
    ${r.cards.map(renderTrace).join("")}`;
}

function renderCardExplanation(c: CardComparison): string {
  const pts = c.evaluation.points_earned ?? {};
  const pointsLine = Object.keys(pts).length
    ? `<p class="muted">Points earned: ${Object.entries(pts)
        .map(([k, v]) => `${escapeHtml(k)} ${v.toLocaleString("en-US")}`)
        .join(
          ", ",
        )} (valued in gross rewards at each programme's declared or assumed value)</p>`
    : "";
  return `<div class="card"><h3>${escapeHtml(c.display_name)}</h3>${pointsLine}<ul class="explanation">${c.explanation.map((l) => `<li class="${escapeHtml(l.kind)}">${escapeHtml(l.text)}</li>`).join("")}</ul>
    <details><summary>Months</summary><table><thead><tr><th>Month</th><th class="num">Gross</th><th>Pools</th></tr></thead><tbody>${c.evaluation.periods
      .map(
        (p) =>
          `<tr><td>${escapeHtml(p.period)}</td><td class="num">${formatMoney(p.gross_rewards)}</td><td>${p.pools.map((u) => `${escapeHtml(u.pool_id)} ${formatMoney(u.used)} / ${formatMoney(u.capacity)}`).join("<br/>")}</td></tr>`,
      )
      .join("")}</tbody></table></details></div>`;
}

/** Trace inspector: rule outcomes per transaction, filterable by month; only matched rules are shown by default. */
export function renderTrace(c: CardComparison): string {
  const rules = c.evaluation.trace.filter(
    (e): e is RuleTrace => e.event === "rule_evaluated",
  );
  const months = [...new Set(rules.map((r) => r.period))];
  const firstMonth = months[0] ?? "";
  return `<details class="card" data-trace="${escapeHtml(c.card_id)}"><summary>Trace: ${escapeHtml(c.display_name)} <span class="muted">(${rules.length} rule evaluations, ${months.length} months)</span></summary>
    <div class="trace-filter">
      <label>Month <select data-trace-month="${escapeHtml(c.card_id)}">${months.map((m) => `<option value="${escapeHtml(m)}" ${m === firstMonth ? "selected" : ""}>${escapeHtml(m)}</option>`).join("")}</select></label>
      <label><input type="checkbox" data-trace-all="${escapeHtml(c.card_id)}" /> show non-matching rules</label>
    </div>
    <div data-trace-body="${escapeHtml(c.card_id)}">${renderTraceRows(rules, firstMonth, false)}</div>
  </details>`;
}

export function renderTraceRows(
  rules: RuleTrace[],
  month: string,
  showAll: boolean,
): string {
  const rows = rules.filter(
    (r) => r.period === month && (showAll || r.matched),
  );
  if (!rows.length)
    return `<p class="muted">No matching rules in ${escapeHtml(month)}.</p>`;
  return `<table><thead><tr><th>Transaction</th><th>Rule</th><th>Outcome</th><th class="num">Reward</th><th>Detail</th></tr></thead><tbody>${rows
    .map((r) => {
      const outcome = r.rewarded ? "rewarded" : (r.reason ?? "not_matched");
      const detail = r.reward
        ? `base ${formatMoney(r.reward.base_amount)} → raw ${formatMoney(r.reward.raw_reward)}${r.reward.pool_remaining_before ? `, pool before ${formatMoney(r.reward.pool_remaining_before)}` : ""}${r.reward.selection ? `, #${r.reward.selection.position}/${r.reward.selection.limit}` : ""}`
        : r.selection
          ? `position ${r.selection.position} of ${r.selection.limit}`
          : "";
      return `<tr><td>${escapeHtml(r.transaction_id)}</td><td>${escapeHtml(r.rule_id)}</td><td class="${r.rewarded ? "winner" : "muted"}">${escapeHtml(outcome)}</td><td class="num">${r.reward ? formatMoney(r.reward.final_reward) : ""}</td><td class="muted">${escapeHtml(detail)}</td></tr>`;
    })
    .join("")}</tbody></table>`;
}

export function totalNet(r: ComparisonResult): number {
  return r.cards.reduce((s, c) => s + moneyAmount(c.net_value), 0);
}
