import { api } from "../api";
import { escapeHtml, formatMoney, statusLabel } from "../format";
import type { CardDetail, SurfaceBenefit } from "../types";

function statusBadge(
  status: string | null | undefined,
  sourceStatus?: string,
  needsAssumptions?: boolean,
): string {
  if (sourceStatus === "outdated_or_missing_source")
    return `<span class="badge draft">Outdated source</span>`;
  if (needsAssumptions)
    return `<span class="badge assumption">Needs assumptions</span>`;
  const cls =
    status === "verified"
      ? "verified"
      : status === "assumption_based"
        ? "assumption"
        : "draft";
  return `<span class="badge ${cls}">${escapeHtml(statusLabel(status))}</span>`;
}

/** Turn a candidate like "{KRW: 15}" or "chronological" into a JSON value the user can edit. */
export function guessValue(u: { candidates: string[] }): unknown {
  const c = u.candidates[0];
  if (!c) return null;
  const m = /^\{\s*([A-Za-z:]+)\s*:\s*(\d+)\s*\}$/.exec(c);
  if (m) return { [m[1]!]: Number(m[2]) };
  return c;
}

function benefitSummary(b: SurfaceBenefit): string {
  const reward =
    "percentage_off" in b.reward
      ? `${Number(b.reward.percentage_off) * 100}% off`
      : "fixed_discount" in b.reward
        ? `${formatMoney(b.reward.fixed_discount as never)} off`
        : "fixed_cashback" in b.reward
          ? `${formatMoney(b.reward.fixed_cashback as never)} cashback`
          : "?";
  const cap = b.limits?.per_transaction_reward
    ? `, max ${formatMoney(b.limits.per_transaction_reward)}/tx`
    : "";
  const count = b.limits?.eligible_transactions
    ? `, ${b.limits.eligible_transactions.max_count}×/month (${b.limits.eligible_transactions.selection})`
    : "";
  const pool = b.consumes_pool ? `, pool ${b.consumes_pool}` : "";
  return `${reward}${cap}${count}${pool}`;
}

export async function renderCardList(): Promise<string> {
  const cards = await api.cards();
  return `
    <h2>Cards</h2>
    <p class="muted">Every card shows its verification status. Only <em>Verified</em> cards are evaluated in verified mode.</p>
    <table><thead><tr><th>Card</th><th>Issuer</th><th>Status</th><th></th></tr></thead><tbody>
      ${cards
        .map(
          (c) =>
            `<tr><td><a href="#/cards/${encodeURIComponent(c.card_id)}">${escapeHtml(c.display_name)}</a></td><td>${escapeHtml(c.issuer ?? "")}</td><td>${statusBadge(c.verification_status, c.source_status, c.needs_assumptions)}</td><td class="muted">${escapeHtml(c.card_id)}</td></tr>`,
        )
        .join("")}
    </tbody></table>`;
}

export async function renderCardDetail(
  id: string,
  currentAssumptions: unknown[] = [],
): Promise<string> {
  const d: CardDetail = await api.card(id);
  const versions = await api.cardVersions(id).catch(() => []);
  const s = d.surface;
  const annual = s.fees.find((f) => f.kind === "annual_fee");
  const foreign = s.fees.filter((f) => f.kind !== "annual_fee");
  return `
    <h2>${escapeHtml(s.card.display_name)} ${statusBadge(d.verification_status, d.source_status, d.needs_assumptions)}</h2>
    ${
      d.needs_assumptions
        ? `<div class="card"><h3>Unresolved values — supply assumptions to evaluate this card</h3>
      <ul>${d.unresolved.map((u) => `<li><code>${escapeHtml(u.path)}</code> — ${escapeHtml(u.reason)}${u.candidates.length ? ` <span class="muted">(candidates: ${escapeHtml(u.candidates.join(", "))})</span>` : ""}</li>`).join("")}</ul>
      <p class="muted">Assumptions are recorded in every result; the card is then <em>Assumption-based</em>, never Verified.</p>
      <textarea data-assumptions="${escapeHtml(id)}" rows="6" style="width:100%;font-family:monospace">${escapeHtml(JSON.stringify(currentAssumptions.length ? currentAssumptions : d.unresolved.map((u) => ({ path: u.path, value: guessValue(u), note: "" })), null, 2))}</textarea>
      <p><button class="primary" data-action="save-assumptions">Save assumptions</button> <span data-assumptions-status class="muted"></span></p></div>`
        : ""
    }
    ${d.provenance_issues.length ? `<p class="error">Source problems: ${d.provenance_issues.map((i) => `${escapeHtml(i.source_id)} — ${escapeHtml(i.kind)} at ${escapeHtml(i.path)}`).join("; ")}. Rules may be based on an outdated snapshot; re-verify before trusting results.</p>` : ""}
    <div class="kv">
      <span class="muted">Issuer</span><span>${escapeHtml(s.card.issuer ?? "—")}</span>
      <span class="muted">Annual fee</span><span>${annual ? formatMoney(annual.amount) : "—"}</span>
      <span class="muted">Foreign fees</span><span>${foreign.map((f) => `${escapeHtml(f.display_name ?? f.id)} ${(Number(f.rate) * 100).toFixed(2)}%`).join(", ") || "—"}</span>
      <span class="muted">Program version</span><span class="muted">${escapeHtml(d.program?.version.card_program_version ?? "not compiled")}</span>
      <span class="muted">Source snapshots</span><span>${s.sources.map((src) => `<div><a href="${escapeHtml(src.url)}" target="_blank" rel="noopener">${escapeHtml(src.id)}</a> <span class="muted">${escapeHtml(src.fetched_at ?? "not snapshotted")} ${escapeHtml(src.content_hash ? src.content_hash.slice(0, 19) + "…" : "")}</span></div>`).join("")}</span>
    </div>
    <h3>Benefits</h3>
    <table><thead><tr><th>Rule</th><th>Summary</th><th>Provenance</th></tr></thead><tbody>
      ${s.benefits
        .map(
          (b) =>
            `<tr><td>${escapeHtml(b.display_name ?? b.id)}<div class="muted">${escapeHtml(b.id)}</div></td><td>${escapeHtml(benefitSummary(b))}</td><td>${b.provenance
              .map(
                (p) =>
                  `<details><summary>${escapeHtml(p.locator)} <span class="badge ${p.status === "verified" ? "verified" : "draft"}">${escapeHtml(p.status)}</span></summary><blockquote class="muted">${escapeHtml(p.excerpt ?? "")}</blockquote></details>`,
              )
              .join("")}</td></tr>`,
        )
        .join("")}
    </tbody></table>
    ${s.benefit_pools.length ? `<h3>Shared pools</h3><ul>${s.benefit_pools.map((p) => `<li>${escapeHtml(p.display_name ?? p.id)} <span class="muted">${escapeHtml(JSON.stringify(p.capacity))}</span></li>`).join("")}</ul>` : ""}
    ${s.unmodeled_clauses.length ? `<h3>Not modelled (explicit)</h3><ul>${s.unmodeled_clauses.map((u) => `<li><strong>${escapeHtml(u.id)}</strong> — ${escapeHtml(u.summary)}</li>`).join("")}</ul>` : ""}
    ${
      versions.length > 1
        ? `<h3>Version history</h3><table><thead><tr><th>Program version</th><th>Status</th><th>Effective</th><th>File</th></tr></thead><tbody>${versions
            .map(
              (v) =>
                `<tr><td><code>${escapeHtml(v.card_program_version.slice(0, 19))}…</code>${v.current ? ' <span class="badge verified">current</span>' : ""}</td><td>${escapeHtml(v.verification_status ?? "not compiled")}</td><td>${escapeHtml(v.effective_from ?? "?")} → ${escapeHtml(v.effective_until ?? "open")}</td><td class="muted">${escapeHtml(v.path)}</td></tr>`,
            )
            .join(
              "",
            )}</tbody></table><p class="muted">Every result names the program version it was computed against; older versions stay addressable for reproducibility.</p>`
        : ""
    }
    ${d.compile_errors.length ? `<h3>Compile errors</h3><pre class="error">${escapeHtml(JSON.stringify(d.compile_errors, null, 2))}</pre>` : ""}
    <details><summary>Raw Surface DSL (JSON)</summary><pre>${escapeHtml(JSON.stringify(s, null, 2))}</pre></details>
    <p><a href="#/cards">← all cards</a></p>`;
}
