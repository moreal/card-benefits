/**
 * Usage-pattern page rendering (pure HTML-string functions; interaction is
 * wired by `pattern-page.ts` via data-* attributes).
 */
import { escapeHtml, moneyAmount } from "../format";
import type { CardSummary, RangeResult } from "../types";
import type { CardResult, MatrixRow } from "../pattern/analyze";
import { REASON_LABELS } from "../pattern/analyze";
import {
  GROUPS,
  PRESETS,
  TEMPLATES,
  TOGGLE_LABELS,
  cardColor,
  cardShort,
} from "../pattern/catalog";
import {
  amountLabel,
  josa,
  nativeLabel,
  shapeNote,
  won,
} from "../pattern/format";
import {
  itemLabel,
  itemMonthlyKrw,
  monthlyTotalKrw,
  templateOf,
  type Pattern,
  type PatternItem,
} from "../pattern/model";

export interface PatternViewModel {
  pattern: Pattern;
  cards: CardSummary[];
}

export function renderPatternPage(vm: PatternViewModel): string {
  return `
    <section class="pattern-page">
      <div class="pattern-head">
        <h2>내 소비 패턴으로 카드 고르기</h2>
        <p class="muted">항목별 월 사용액·결제 횟수·결제 방식을 조절하면 엔진이 카드별 순가치를 다시 계산합니다.
        예시 패턴은 저장소의 골든 시나리오(G7 AI 구독 가구, G10 실적 경계)에서 가져왔고, 카드 규칙은 검증된 Surface DSL 그대로입니다.</p>
        ${renderPresets(vm.pattern)}
      </div>
      <div class="pattern-layout">
        <div class="pattern-editor" data-editor>${renderEditor(vm)}</div>
        <div class="pattern-results" data-results><p class="muted">계산 중…</p></div>
      </div>
    </section>`;
}

export function renderPresets(p: Pattern): string {
  const chips = PRESETS.map(
    (pr) =>
      `<button class="chip ${p.presetId === pr.id ? "active" : ""}" data-preset="${escapeHtml(pr.id)}" title="${escapeHtml(pr.description)}">${escapeHtml(pr.name)}</button>`,
  ).join("");
  const current = PRESETS.find((pr) => pr.id === p.presetId);
  return `<div class="presets"><span class="muted">예시 패턴:</span> ${chips} <button class="chip" data-preset="__empty" title="항목 없이 시작">빈 패턴</button></div>
    ${current ? `<p class="preset-desc muted">${escapeHtml(current.description)}${current.source ? ` <span class="src">(${escapeHtml(current.source)})</span>` : ""}</p>` : ""}`;
}

export function renderEditor(vm: PatternViewModel): string {
  const p = vm.pattern;
  const groups = GROUPS.map((g) => {
    const items = p.items.filter((i) => templateOf(i).group === g);
    if (!items.length) return "";
    return `<div class="pgroup"><h4>${escapeHtml(g)}</h4>${items.map((i) => renderItem(i, p)).join("")}</div>`;
  }).join("");
  const options = TEMPLATES.map(
    (t) =>
      `<option value="${escapeHtml(t.kind)}">${escapeHtml(t.group)} · ${escapeHtml(t.label)}</option>`,
  ).join("");
  return `
    ${renderSettings(vm)}
    <div class="pitems">
      <div class="pitems-head"><h3>소비 항목</h3><span class="muted" data-total>월 합계 ≈ ${escapeHtml(won(monthlyTotalKrw(p)))}</span></div>
      ${groups || `<p class="muted">항목이 없습니다. 아래에서 추가하세요.</p>`}
      <div class="add-item"><select data-add-kind>${options}</select> <button data-add>+ 항목 추가</button></div>
    </div>`;
}

export function renderSettings(vm: PatternViewModel): string {
  const s = vm.pattern.settings;
  const cardChecks = vm.cards
    .map((c) => {
      const checked = s.cards.includes(c.card_id) ? "checked" : "";
      const badge =
        c.verification_status === "verified"
          ? `<span class="badge verified">검증됨</span>`
          : `<span class="badge assumption">가정 포함</span>`;
      return `<label class="cardpick"><input type="checkbox" data-set-card="${escapeHtml(c.card_id)}" ${checked}/> <i class="swatch" style="background:${cardColor(c.card_id)}"></i>${escapeHtml(cardShort(c.card_id, c.display_name))} ${badge}</label>`;
    })
    .join("");
  return `
    <details class="card settings" open>
      <summary><b>조건</b> <span class="muted">— ${s.months}개월 · ${escapeHtml(s.startMonth)}부터 · 연회비 ${s.feeMode === "acquisition" ? "신규 발급 기준" : "이미 보유(매몰)"} · 1달러 ${s.fxRate.toLocaleString("ko-KR")}원 · 1마일 ${s.mileValue}원</span></summary>
      <div class="settings-grid">
        <label>분석 기간 <span><input type="number" min="1" max="36" value="${s.months}" data-set-months /> 개월</span></label>
        <label>시작 월 <span><input type="month" value="${escapeHtml(s.startMonth)}" data-set-start /></span></label>
        <label>연회비 <span><select data-set-fee><option value="acquisition" ${s.feeMode === "acquisition" ? "selected" : ""}>신규 발급 (연회비를 비용으로)</option><option value="existing_portfolio" ${s.feeMode === "existing_portfolio" ? "selected" : ""}>이미 보유 (연회비 매몰)</option></select></span></label>
        <label>환율 USD→KRW <span><input type="number" min="1" step="10" value="${s.fxRate}" data-set-fx /> 원</span></label>
        <label>대한항공 1마일 가치 <span><input type="number" min="0" step="1" value="${s.mileValue}" data-set-mile /> 원 <span class="muted">(Air One 가정)</span></span></label>
      </div>
      <div class="cardpicks">${cardChecks}</div>
    </details>`;
}

export function renderItem(item: PatternItem, p: Pattern): string {
  const t = templateOf(item);
  const id = escapeHtml(item.id);
  const per = item.count > 0 ? item.amount / item.count : item.amount;
  const toggles = t.toggles
    .map((tg) => {
      const meta = TOGGLE_LABELS[tg];
      return `<label class="toggle" title="${escapeHtml(meta.title)}"><input type="checkbox" data-toggle="${id}" data-toggle-key="${tg}" ${item.toggles[tg] ? "checked" : ""}/> ${escapeHtml(meta.label)}</label>`;
    })
    .join("");
  const unit = t.currency === "USD" ? "$" : "원";
  const krwNote =
    t.currency === "USD"
      ? ` <span class="muted">(≈ ${escapeHtml(won(itemMonthlyKrw(item, p.settings.fxRate)))})</span>`
      : "";
  return `
    <div class="pitem ${item.enabled ? "" : "disabled"}" data-item="${id}">
      <div class="pitem-head">
        <label class="pitem-title"><input type="checkbox" data-enabled="${id}" ${item.enabled ? "checked" : ""}/> <b>${escapeHtml(itemLabel(item, p.items))}</b></label>
        <span class="pitem-summary" data-summary="${id}">${escapeHtml(itemSummary(item))}${krwNote}</span>
        <button class="icon" data-remove="${id}" title="항목 삭제" aria-label="항목 삭제">✕</button>
      </div>
      <div class="pitem-controls">
        <input type="range" min="0" max="${t.max}" step="${t.step}" value="${item.amount}" data-amount-range="${id}" aria-label="월 사용액" />
        <span class="amount-input"><input type="number" min="0" step="${t.step}" value="${item.amount}" data-amount="${id}" aria-label="월 사용액" /> ${unit}/월</span>
        <label class="count">월 <input type="number" min="1" max="31" value="${item.count}" data-count="${id}" aria-label="월 결제 횟수" /> 회 <span class="muted" data-per="${id}">(건당 ${escapeHtml(amountLabel(t.currency, per))})</span></label>
        ${toggles}
      </div>
      <div class="pitem-hint muted">${escapeHtml(t.hint)}</div>
    </div>`;
}

export function itemSummary(item: PatternItem): string {
  const t = templateOf(item);
  return `월 ${amountLabel(t.currency, item.amount)} · ${item.count}회`;
}

// ── results ────────────────────────────────────────────────────────────

export interface ResultsViewModel {
  pattern: Pattern;
  cards: CardResult[];
  matrix: MatrixRow[];
  months: number;
  winner: string | null;
  advantage: number | null;
  stale: boolean;
  error: string | null;
  sensitivityItemId: string | null;
  sensitivity: RangeResult | null;
  sensitivityBusy: boolean;
}

export function renderResults(vm: ResultsViewModel): string {
  if (vm.error)
    return `<div class="card"><h3>계산할 수 없습니다</h3><pre class="error">${escapeHtml(vm.error)}</pre><p class="muted"><code>card-api</code>가 8080 포트에서 실행 중인지 확인하세요 (<code>cabal run card-api</code>).</p></div>`;
  if (!vm.cards.length)
    return `<div class="card"><p class="muted">비교할 카드가 없습니다. 조건에서 카드를 선택하세요.</p></div>`;
  return `
    <div class="results-status ${vm.stale ? "stale" : ""}" data-status>${vm.stale ? "다시 계산 중…" : `${vm.months}개월 기준 · 엔진이 계산한 결과`}</div>
    ${renderVerdict(vm)}
    ${renderRanking(vm)}
    ${renderMatrix(vm)}
    ${renderSensitivity(vm)}
    ${renderDetails(vm)}`;
}

export function renderVerdict(vm: ResultsViewModel): string {
  const top = vm.cards[0];
  const second = vm.cards[1];
  if (!top) return "";
  const monthsLabel = `${vm.months}개월`;
  const gap = second ? top.net - second.net : 0;
  const perMonth = gap / Math.max(1, vm.months);
  const tie = !vm.winner;
  const negative = top.net < 0;
  const head = tie
    ? `이 패턴에서는 <b>${escapeHtml(top.short)}</b>와 <b>${escapeHtml(second?.short ?? "")}</b>가 동률입니다.`
    : negative
      ? `이 패턴에서는 어떤 카드도 비용을 넘어서지 못합니다 — 그나마 <b style="color:${top.color}">${escapeHtml(top.short)}</b>의 손실이 가장 적습니다.`
      : `이 패턴에서는 <b style="color:${top.color}">${escapeHtml(top.short)}</b>${josa(top.short, "이", "가")} 가장 유리합니다.`;
  const sub = second
    ? `${monthsLabel} 순가치 <b>${escapeHtml(won(top.net))}</b> (월 ${escapeHtml(won(top.monthly))}) — 2위 ${escapeHtml(second.short)}보다 <b>${escapeHtml(won(gap, { sign: true }))}</b> (월 ${escapeHtml(won(perMonth, { sign: true }))})`
    : `${monthsLabel} 순가치 <b>${escapeHtml(won(top.net))}</b> (월 ${escapeHtml(won(top.monthly))})`;
  const caveats: string[] = [];
  if (top.status !== "verified")
    caveats.push(
      `${top.short}의 결과는 가정을 포함합니다${top.assumptionNote ? ` — ${top.assumptionNote}` : ""}.`,
    );
  if (second && Math.abs(gap) < 12000)
    caveats.push(
      "두 카드의 차이가 월 1,000원 이내입니다 — 작은 습관 차이로 뒤집힐 수 있습니다.",
    );
  return `<div class="card verdict">
    <div class="verdict-head">${head}</div>
    <div class="verdict-sub">${sub}</div>
    ${caveats.length ? `<ul class="verdict-caveats muted">${caveats.map((c) => `<li>${escapeHtml(c)}</li>`).join("")}</ul>` : ""}
  </div>`;
}

export function renderRanking(vm: ResultsViewModel): string {
  const maxAbs = Math.max(1, ...vm.cards.map((c) => Math.abs(c.net)));
  const rows = vm.cards
    .map((c) => {
      const width = (Math.abs(c.net) / maxAbs) * 100;
      const negative = c.net < 0;
      const top3 = c.ruleTotals.filter((t) => (t.krw || 0) > 0).slice(0, 3);
      const breakdown = top3.length
        ? top3
            .map(
              (t) =>
                `${escapeHtml(t.label)} ${escapeHtml(nativeLabel(Object.keys(t.native)[0] ?? "KRW", moneyAmount(t.native) / Math.max(1, vm.months)))}/월`,
            )
            .join(" · ")
        : "적용된 혜택 없음";
      const status =
        c.status === "verified"
          ? `<span class="badge verified">검증됨</span>`
          : `<span class="badge assumption" title="${escapeHtml(c.assumptionNote ?? "")}">가정 포함</span>`;
      const points = c.points.length
        ? ` <span class="muted">(${c.points.map((p) => escapeHtml(nativeLabel(p.unit, p.amount))).join(" + ")} 적립 → ${escapeHtml(won(c.pointsValue))} 환산)</span>`
        : "";
      return `<div class="rank-row ${c.rank === 1 ? "top" : ""}" data-card-row="${escapeHtml(c.cardId)}">
        <div class="rank-name"><span class="rank-no">${c.rank}</span> <i class="swatch" style="background:${c.color}"></i><b>${escapeHtml(c.short)}</b> ${status}</div>
        <div class="rank-bar"><div class="bar ${negative ? "neg" : ""}" style="width:${width.toFixed(1)}%;background:${c.color}"></div><span class="rank-net">${escapeHtml(won(c.net))} <span class="muted">/ ${vm.months}개월 · 월 ${escapeHtml(won(c.monthly))}</span></span></div>
        <div class="rank-detail muted">혜택 ${escapeHtml(won(c.gross))}${points} − 연회비 ${escapeHtml(won(c.cardFees))} − 해외수수료 ${escapeHtml(won(c.foreignFees))}${c.rank > 1 ? ` · 1위와 ${escapeHtml(won(-c.gapToWinner, { sign: true }))}` : ""}</div>
        <div class="rank-breakdown muted">${breakdown}${renderPools(c)}</div>
      </div>`;
    })
    .join("");
  return `<div class="ranking">${rows}</div>`;
}

function renderPools(c: CardResult): string {
  if (!c.pools.length) return "";
  const parts = c.pools.map((p) => {
    const unit = p.unit === "KRW" ? "원" : "P";
    if (p.monthsAtZero > 0 && p.avgCapacity === 0)
      return `${escapeHtml(p.label)}: 전월 실적 조건 미달 → 한도 0`;
    const share = p.avgCapacity > 0 ? p.avgUsed / p.avgCapacity : 0;
    return `${escapeHtml(p.label)}: 월 ${Math.round(p.avgUsed).toLocaleString("ko-KR")}/${Math.round(p.avgCapacity).toLocaleString("ko-KR")}${unit} 사용${share >= 0.999 ? " (한도 소진)" : ""}${p.monthsAtZero > 0 ? ` (${p.monthsAtZero}개월은 한도 0)` : ""}`;
  });
  return `<div class="pools">${parts.join(" · ")}</div>`;
}

export function renderMatrix(vm: ResultsViewModel): string {
  if (!vm.matrix.length) return "";
  const cards = vm.cards;
  const head = cards
    .map(
      (c) =>
        `<th><i class="swatch" style="background:${c.color}"></i>${escapeHtml(c.short)}</th>`,
    )
    .join("");
  const items = vm.pattern.items.filter((i) => i.enabled);
  const rows = vm.matrix
    .map((row) => {
      const item = items.find((i) => i.id === row.itemId);
      if (!item) return "";
      const t = templateOf(item);
      const cells = cards
        .map((c) => {
          const cell = row.cells[c.cardId];
          if (!cell) return `<td class="num muted">—</td>`;
          const best = row.bestCardId === c.cardId;
          const native = Object.entries(cell.native)
            .filter(([u]) => u !== "KRW")
            .map(([u, n]) => nativeLabel(u, n))
            .join(" + ");
          const value = cell.krwPerMonth > 0 ? won(cell.krwPerMonth) : "—";
          const chips = Object.entries(cell.reasons)
            .map(
              ([reason, n]) =>
                `<span class="chip-reason" title="${escapeHtml(reason)} × ${n}">${escapeHtml(REASON_LABELS[reason] ?? reason)}</span>`,
            )
            .join("");
          const rewarded =
            cell.rewardedTx > 0 && cell.rewardedTx < cell.totalTx
              ? `<span class="muted">${cell.rewardedTx}/${cell.totalTx}건</span>`
              : "";
          return `<td class="num ${best ? "best" : ""}"><div class="cell-value">${escapeHtml(value)}</div>${native ? `<div class="muted cell-native">${escapeHtml(native)}</div>` : ""}<div class="cell-meta">${rewarded}${chips}</div></td>`;
        })
        .join("");
      return `<tr><th class="item-th"><div>${escapeHtml(itemLabel(item, vm.pattern.items))}</div><div class="muted">${escapeHtml(`월 ${amountLabel(t.currency, item.amount)} · ${item.count}회`)}</div></th>${cells}</tr>`;
    })
    .join("");
  const totals = cards
    .map(
      (c) =>
        `<td class="num"><b>${escapeHtml(won(c.gross / Math.max(1, vm.months)))}</b></td>`,
    )
    .join("");
  return `<div class="matrix">
    <h3>항목별로 얼마나 돌려받나 <span class="muted">(월 평균, 원화 환산)</span></h3>
    <p class="muted">각 칸은 엔진 추적(trace)에서 해당 항목의 거래에 붙은 보상을 합한 값입니다. 포인트·마일은 카드에 선언된 값(또는 위의 가정)으로 환산했습니다. 표시된 사유는 규칙에는 해당했지만 보상이 0이 된 이유입니다.</p>
    <div class="table-wrap"><table class="matrix-table"><thead><tr><th>항목</th>${head}</tr></thead><tbody>${rows}</tbody><tfoot><tr><th>월 혜택 합계 (엔진 총액)</th>${totals}</tr></tfoot></table></div>
  </div>`;
}

export function renderSensitivity(vm: ResultsViewModel): string {
  const items = vm.pattern.items.filter((i) => i.enabled);
  if (!items.length) return "";
  const selected = vm.sensitivityItemId ?? items[0]?.id ?? "";
  const options = items
    .map(
      (i) =>
        `<option value="${escapeHtml(i.id)}" ${i.id === selected ? "selected" : ""}>${escapeHtml(itemLabel(i, vm.pattern.items))}</option>`,
    )
    .join("");
  const body = vm.sensitivityBusy
    ? `<p class="muted">구간 분석 중… (항목 금액을 0부터 현재의 2.5배까지 훑으며 카드별로 다시 계산합니다)</p>`
    : vm.sensitivity
      ? renderSensitivityChart(vm.sensitivity, vm)
      : `<p class="muted">항목을 고르고 실행하면, 그 항목의 월 사용액이 달라질 때 어느 카드가 유리한지 구간으로 보여줍니다 (엔진의 1차원 구간 분석).</p>`;
  return `<div class="sensitivity">
    <h3>이 항목을 바꾸면 승자가 바뀔까?</h3>
    <div class="sens-form"><select data-sens-item>${options}</select> <button data-sens-run ${vm.sensitivityBusy ? "disabled" : ""}>구간 분석</button></div>
    <div data-sens-out>${body}</div>
  </div>`;
}

/** Line chart of monthly net value per card over the swept amount, with a
 * winner strip underneath (pure). */
export function renderSensitivityChart(
  r: RangeResult,
  vm: ResultsViewModel,
): string {
  const W = 640;
  const H = 240;
  const padL = 64;
  const padR = 12;
  const padT = 10;
  const padB = 46;
  const months = Math.max(1, vm.months);
  const lo = moneyAmount(r.parameter.from);
  const hi = moneyAmount(r.parameter.to);
  const samples = r.intervals.flatMap((iv) => iv.samples);
  const series = r.cards.map((cardId) => ({
    cardId,
    points: samples
      .map((s) => {
        const n = s.net[cardId];
        return n
          ? { x: moneyAmount(s.x), y: moneyAmount(n.min) / months }
          : null;
      })
      .filter((p): p is { x: number; y: number } => !!p),
  }));
  const ys = series.flatMap((s) => s.points.map((p) => p.y));
  const yMin = Math.min(0, ...ys);
  const yMax = Math.max(0, ...ys);
  const span = yMax - yMin || 1;
  const sx = (v: number) =>
    padL + (hi === lo ? 0 : ((v - lo) / (hi - lo)) * (W - padL - padR));
  const sy = (v: number) => padT + (1 - (v - yMin) / span) * (H - padT - padB);
  const paths = series
    .map((s) => {
      if (!s.points.length) return "";
      const d = s.points
        .map(
          (p, i) =>
            `${i === 0 ? "M" : "L"}${sx(p.x).toFixed(1)},${sy(p.y).toFixed(1)}`,
        )
        .join(" ");
      return `<path d="${d}" fill="none" stroke="${cardColor(s.cardId)}" stroke-width="2"><title>${escapeHtml(cardShort(s.cardId))}</title></path>`;
    })
    .join("");
  const bandY = H - padB + 8;
  const bands = r.intervals
    .map((iv) => {
      const x0 = sx(moneyAmount(iv.from));
      const x1 = sx(moneyAmount(iv.to));
      const title = `${won(moneyAmount(iv.from))} – ${won(moneyAmount(iv.to))}: ${iv.winner ? cardShort(iv.winner) : "동률/불확실"} (${won(moneyAmount(iv.min_advantage))} … ${won(moneyAmount(iv.max_advantage))})`;
      return `<rect x="${x0.toFixed(1)}" y="${bandY}" width="${Math.max(1, x1 - x0).toFixed(1)}" height="10" fill="${cardColor(iv.winner)}"><title>${escapeHtml(title)}</title></rect>`;
    })
    .join("");
  const zeroY = sy(0);
  const item = vm.pattern.items.find((i) => i.id === r.parameter.demand);
  const currentX = item ? sx(item.amount) : null;
  const ticks = [0, 0.25, 0.5, 0.75, 1].map((f) => {
    const v = lo + (hi - lo) * f;
    return `<text x="${sx(v).toFixed(1)}" y="${H - 4}" text-anchor="${f === 0 ? "start" : f === 1 ? "end" : "middle"}">${escapeHtml(won(v))}</text>`;
  });
  const legend = r.cards
    .map(
      (c) =>
        `<span><i class="swatch" style="background:${cardColor(c)}"></i>${escapeHtml(cardShort(c))}</span>`,
    )
    .join("");
  const table = r.intervals
    .map(
      (iv) =>
        `<tr><td class="num">${escapeHtml(won(moneyAmount(iv.from)))} – ${escapeHtml(won(moneyAmount(iv.to)))}</td><td style="color:${cardColor(iv.winner)}"><b>${escapeHtml(iv.winner ? cardShort(iv.winner) : "동률/불확실")}</b></td><td class="num">${escapeHtml(won(moneyAmount(iv.min_advantage) / months))} ~ ${escapeHtml(won(moneyAmount(iv.max_advantage) / months))} /월</td></tr>`,
    )
    .join("");
  const label = item ? itemLabel(item, vm.pattern.items) : r.parameter.demand;
  return `
    <p class="muted"><b>${escapeHtml(label)}</b>의 월 사용액을 ${escapeHtml(won(lo))}부터 ${escapeHtml(won(hi))}까지 바꿀 때의 카드별 월 환산 순가치. 다른 항목은 그대로 (그 외 월 지출 ${escapeHtml(won(moneyAmount(r.other_monthly_spend)))}). ${escapeHtml(shapeNote(r.shape_assumption, label))}. ${r.evaluations}회 평가.</p>
    <div class="legend">${legend}<span><i class="swatch" style="background:var(--tie)"></i>동률/불확실</span></div>
    <svg viewBox="0 0 ${W} ${H}" width="100%" role="img" aria-label="항목 금액에 따른 카드별 순가치">
      <line x1="${padL}" y1="${zeroY.toFixed(1)}" x2="${W - padR}" y2="${zeroY.toFixed(1)}" stroke="var(--border)" />
      <text x="${padL - 6}" y="${(sy(yMax) + 4).toFixed(1)}" text-anchor="end">${escapeHtml(won(yMax))}</text>
      <text x="${padL - 6}" y="${(zeroY + 4).toFixed(1)}" text-anchor="end">0원</text>
      ${yMin < 0 ? `<text x="${padL - 6}" y="${(sy(yMin) + 4).toFixed(1)}" text-anchor="end">${escapeHtml(won(yMin))}</text>` : ""}
      ${paths}
      ${currentX !== null ? `<line x1="${currentX.toFixed(1)}" y1="${padT}" x2="${currentX.toFixed(1)}" y2="${bandY + 10}" stroke="var(--fg)" stroke-dasharray="4 3"><title>현재 값</title></line>` : ""}
      ${bands}
      ${ticks.join("")}
    </svg>
    <table class="sens-table"><thead><tr><th>구간 (월 사용액)</th><th>유리한 카드</th><th class="num">우위 (월)</th></tr></thead><tbody>${table}</tbody></table>`;
}

export function renderDetails(vm: ResultsViewModel): string {
  const cards = vm.cards
    .map(
      (c) =>
        `<details class="card"><summary><i class="swatch" style="background:${c.color}"></i>${escapeHtml(c.name)} — 엔진 설명</summary><ul class="explanation">${c.explanation.map((l) => `<li>${escapeHtml(l)}</li>`).join("")}</ul>${c.valuationConsistent ? "" : `<p class="muted">참고: 규칙별 합계의 원화 환산이 엔진 총액과 일치하지 않아 항목별 표에서 이 카드의 값은 참고용입니다.</p>`}</details>`,
    )
    .join("");
  return `<div class="details">
    <h3>자세히</h3>
    ${cards}
    <p class="muted actions"><button data-send-scenario>이 패턴을 시나리오 편집기로 보내기</button> <button data-show-json>시나리오 JSON 보기</button></p>
    <pre class="hidden" data-scenario-json></pre>
  </div>`;
}
