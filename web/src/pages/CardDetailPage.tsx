import { useParams } from "@solidjs/router";
import { createMemo, createSignal, For, Show, untrack } from "solid-js";

import { api } from "~/api";
import { Link } from "~/components/common/Link";
import { StatusBadge } from "~/components/common/StatusBadge";
import { formatMoney } from "~/format";
import { useAppState } from "~/state/app";
import { useEngine } from "~/state/engine";
import type { Assumption, SurfaceBenefit } from "~/types";

/** Turn a candidate like "{KRW: 15}" or "chronological" into a JSON value the user can edit. */
export function guessValue(u: { candidates: string[] }): unknown {
  const c = u.candidates[0];
  if (!c) return null;
  const m = /^\{\s*([A-Za-z:]+)\s*:\s*(\d+)\s*\}$/.exec(c);
  if (m) return { [m[1]!]: Number(m[2]) };
  return c;
}

const PERIOD_KO: Record<string, string> = {
  calendar_month: "월",
  calendar_day: "일",
};

function moneyLike(v: unknown): string {
  return v && typeof v === "object" ? formatMoney(v as never) : String(v);
}

/** Human summary of a Surface benefit: reward, caps, counts, pool. */
export function benefitSummary(b: SurfaceBenefit): string {
  const r = b.reward;
  let reward = "?";
  if ("percentage_off" in r) reward = `${Number(r.percentage_off) * 100}% 할인`;
  else if ("fixed_discount" in r)
    reward = `${moneyLike(r.fixed_discount)} 할인`;
  else if ("fixed_cashback" in r)
    reward = `${moneyLike(r.fixed_cashback)} 캐시백`;
  else if ("points_rate" in r) {
    const pr = r.points_rate as { points: string; rate: number };
    const pct = pr.rate * 100;
    reward = `${Number.isInteger(pct) ? pct : pct.toFixed(1)}% 적립 (${pr.points})`;
  } else if ("points_per_unit" in r) {
    const pu = r.points_per_unit as {
      points: string;
      unit: unknown;
      points_per_unit: number;
    };
    reward = `${moneyLike(pu.unit)}당 ${pu.points_per_unit}P (${pu.points})`;
  } else if ("fixed_points" in r) {
    const fp = r.fixed_points as { points: string; amount: number };
    reward = `${fp.amount.toLocaleString("ko-KR")}P 적립 (${fp.points})`;
  } else if ("points_rate_by_amount" in r) {
    const pa = r.points_rate_by_amount as {
      points: string;
      tiers: { rate: number }[];
    };
    const rates = pa.tiers.map((t) => t.rate * 100);
    reward = `건당 금액별 ${Math.min(...rates)}~${Math.max(...rates)}% 적립 (${pa.points})`;
  } else if ("percentage_off_by_amount" in r) {
    const pa = r.percentage_off_by_amount as { rate: number }[];
    const rates = pa.map((t) => t.rate * 100);
    reward = `건당 금액별 ${Math.min(...rates)}~${Math.max(...rates)}% 할인`;
  } else if ("points_rate_by_metric" in r) {
    const pm = r.points_rate_by_metric as {
      points: string;
      metric: string;
      tiers: { rate: number }[];
    };
    const rates = pm.tiers.map((t) => t.rate * 100);
    reward = `전월 실적 구간별 ${Math.min(...rates)}~${Math.max(...rates)}% 적립 (${pm.points})`;
  } else if ("percentage_off_by_metric" in r) {
    const pm = r.percentage_off_by_metric as {
      metric: string;
      tiers: { rate: number }[];
    };
    const rates = pm.tiers.map((t) => t.rate * 100);
    reward = `전월 실적 구간별 ${Math.min(...rates)}~${Math.max(...rates)}% 할인`;
  } else if ("unresolved" in r) {
    const u = r.unresolved as { reason?: string };
    reward = `약관만으로 확정 불가 (가정 필요${u.reason ? ` — ${u.reason}` : ""})`;
  }
  const parts = [reward];
  if (b.limits?.per_transaction_reward)
    parts.push(`건당 최대 ${formatMoney(b.limits.per_transaction_reward)}`);
  if (b.limits?.per_period_reward)
    parts.push(
      `${PERIOD_KO[b.limits.per_period_reward.period] ?? b.limits.per_period_reward.period} 최대 ${formatMoney(b.limits.per_period_reward.max)}`,
    );
  const sc = b.limits?.per_period_transaction_amount;
  for (const cap of Array.isArray(sc) ? sc : sc ? [sc] : []) {
    const m = cap.max;
    let capStr: string;
    if (m && typeof m === "object" && "tiered" in m) {
      const t = m as { tiered: { tiers: { value: unknown }[] } };
      capStr = `실적 구간별 ${t.tiered.tiers.map((x) => moneyLike(x.value)).join(" → ")}`;
    } else if (m && typeof m === "object" && "unresolved" in m) {
      capStr = "미확정 (가정 필요)";
    } else {
      capStr = moneyLike(m);
    }
    parts.push(`${PERIOD_KO[cap.period] ?? cap.period} 결제금액 ${capStr}까지`);
  }
  const et = b.limits?.eligible_transactions;
  const counts = (Array.isArray(et) ? et : et ? [et] : []).map((e) => {
    const n =
      typeof e.max_count === "number" ? `${e.max_count}회` : "실적별 횟수";
    const sel =
      typeof e.selection === "string" ? e.selection : "선택 기준 미정";
    return `${PERIOD_KO[e.period] ?? e.period} ${n} (${sel})`;
  });
  parts.push(...counts);
  if (b.consumes_pool) parts.push(`풀: ${b.consumes_pool}`);
  return parts.join(" · ");
}

/** Readable capacity of a shared pool (tiered by a spend metric, or flat). */
export function poolCapacity(capacity: unknown): string {
  if (!capacity || typeof capacity !== "object") return String(capacity);
  const c = capacity as {
    tiered?: {
      metric: string;
      tiers: {
        min_inclusive?: unknown;
        max_exclusive?: unknown;
        value: unknown;
      }[];
    };
  };
  if (c.tiered) {
    const tiers = c.tiered.tiers
      .map((t) => {
        const lo = t.min_inclusive ? moneyLike(t.min_inclusive) : "0";
        const hi = t.max_exclusive ? `~${moneyLike(t.max_exclusive)}` : "~";
        return `${lo}${hi}: ${moneyLike(t.value)}`;
      })
      .join(" · ");
    return `${c.tiered.metric} 기준 — ${tiers}`;
  }
  return moneyLike(capacity);
}

export function CardDetailPage() {
  const params = useParams<{ id: string }>();
  const engine = useEngine();
  const app = useAppState();
  const id = () => decodeURIComponent(params.id);
  const detail = createMemo(() => engine.cardDetail(id())());
  const versions = createMemo(() => api.cardVersions(id()).catch(() => []));
  const surface = () => detail().surface;
  const annual = () => surface().fees.find((f) => f.kind === "annual_fee");
  const foreign = () => surface().fees.filter((f) => f.kind !== "annual_fee");

  return (
    <>
      <h2>
        {surface().card.display_name}{" "}
        <StatusBadge
          status={detail().verification_status}
          sourceStatus={detail().source_status}
          needsAssumptions={detail().needs_assumptions}
        />
      </h2>
      <Show when={detail().needs_assumptions}>
        <AssumptionsEditor
          cardId={id()}
          unresolved={detail().unresolved}
          current={app.state.assumptions[id()] ?? []}
          onSave={(as) =>
            app.setState((d) => {
              d.assumptions[id()] = as;
            })
          }
        />
      </Show>
      <Show when={detail().provenance_issues.length > 0}>
        <p class="error">
          Source problems:{" "}
          {detail()
            .provenance_issues.map(
              (i) => `${i.source_id} — ${i.kind} at ${i.path}`,
            )
            .join("; ")}
          . Rules may be based on an outdated snapshot; re-verify before
          trusting results.
        </p>
      </Show>
      <div class="kv">
        <span class="muted">Issuer</span>
        <span>{surface().card.issuer ?? "—"}</span>
        <span class="muted">Annual fee</span>
        <span>{annual() ? formatMoney(annual()!.amount) : "—"}</span>
        <span class="muted">Foreign fees</span>
        <span>
          {foreign()
            .map(
              (f) =>
                `${f.display_name ?? f.id} ${(Number(f.rate) * 100).toFixed(2)}%`,
            )
            .join(", ") || "—"}
        </span>
        <span class="muted">Program version</span>
        <span class="muted">
          {detail().program?.version.card_program_version ?? "not compiled"}
        </span>
        <span class="muted">Source snapshots</span>
        <span>
          <For each={surface().sources}>
            {(src) => (
              <div>
                <a href={src.url} target="_blank" rel="noopener">
                  {src.id}
                </a>{" "}
                <span class="muted">
                  {src.fetched_at ?? "not snapshotted"}{" "}
                  {src.content_hash ? src.content_hash.slice(0, 19) + "…" : ""}
                </span>
              </div>
            )}
          </For>
        </span>
      </div>
      <h3>Benefits</h3>
      <table>
        <thead>
          <tr>
            <th>Rule</th>
            <th>Summary</th>
            <th>Provenance</th>
          </tr>
        </thead>
        <tbody>
          <For each={surface().benefits}>
            {(b) => (
              <tr>
                <td>
                  {b.display_name ?? b.id}
                  <div class="muted">{b.id}</div>
                </td>
                <td>{benefitSummary(b)}</td>
                <td>
                  <For each={b.provenance}>
                    {(p) => (
                      <details>
                        <summary>
                          {p.locator}{" "}
                          <span
                            class={[
                              "badge",
                              {
                                verified: p.status === "verified",
                                draft: p.status !== "verified",
                              },
                            ]}
                          >
                            {p.status}
                          </span>
                        </summary>
                        <blockquote class="muted">{p.excerpt ?? ""}</blockquote>
                      </details>
                    )}
                  </For>
                </td>
              </tr>
            )}
          </For>
        </tbody>
      </table>
      <Show when={surface().benefit_pools.length > 0}>
        <h3>Shared pools</h3>
        <ul>
          <For each={surface().benefit_pools}>
            {(p) => (
              <li>
                {p.display_name ?? p.id}{" "}
                <span class="muted">{poolCapacity(p.capacity)}</span>
              </li>
            )}
          </For>
        </ul>
      </Show>
      <Show when={surface().unmodeled_clauses.length > 0}>
        <h3>Not modelled (explicit)</h3>
        <ul>
          <For each={surface().unmodeled_clauses}>
            {(u) => (
              <li>
                <strong>{u.id}</strong> — {u.summary}
              </li>
            )}
          </For>
        </ul>
      </Show>
      <Show when={versions().length > 1}>
        <h3>Version history</h3>
        <table>
          <thead>
            <tr>
              <th>Program version</th>
              <th>Status</th>
              <th>Effective</th>
              <th>File</th>
            </tr>
          </thead>
          <tbody>
            <For each={versions()}>
              {(v) => (
                <tr>
                  <td>
                    <code>{v.card_program_version.slice(0, 19)}…</code>
                    <Show when={v.current}>
                      {" "}
                      <span class="badge verified">current</span>
                    </Show>
                  </td>
                  <td>{v.verification_status ?? "not compiled"}</td>
                  <td>
                    {v.effective_from ?? "?"} → {v.effective_until ?? "open"}
                  </td>
                  <td class="muted">{v.path}</td>
                </tr>
              )}
            </For>
          </tbody>
        </table>
        <p class="muted">
          Every result names the program version it was computed against; older
          versions stay addressable for reproducibility.
        </p>
      </Show>
      <Show when={detail().compile_errors.length > 0}>
        <h3>Compile errors</h3>
        <pre class="error">
          {JSON.stringify(detail().compile_errors, null, 2)}
        </pre>
      </Show>
      <details>
        <summary>Raw Surface DSL (JSON)</summary>
        <pre>{JSON.stringify(surface(), null, 2)}</pre>
      </details>
      <p>
        <Link href="/cards">← all cards</Link>
      </p>
    </>
  );
}

function AssumptionsEditor(props: {
  cardId: string;
  unresolved: { path: string; reason: string; candidates: string[] }[];
  current: Assumption[];
  onSave: (assumptions: Assumption[]) => void;
}) {
  const initial = () =>
    JSON.stringify(
      props.current.length
        ? props.current
        : props.unresolved.map((u) => ({
            path: u.path,
            value: guessValue(u),
            note: "",
          })),
      null,
      2,
    );
  // The textarea seeds once from the stored assumptions; edits live in `text`.
  const [text, setText] = createSignal(untrack(initial));
  const [status, setStatus] = createSignal("");
  const save = () => {
    try {
      const parsed = JSON.parse(text()) as unknown;
      if (!Array.isArray(parsed))
        throw new Error("expected a JSON array of {path, value}");
      props.onSave(parsed as Assumption[]);
      setStatus(
        `saved ${parsed.length} assumption(s); they are sent with every request for this card`,
      );
    } catch (err) {
      setStatus(
        `invalid JSON: ${err instanceof Error ? err.message : String(err)}`,
      );
    }
  };
  return (
    <div class="card">
      <h3>Unresolved values — supply assumptions to evaluate this card</h3>
      <ul>
        <For each={props.unresolved}>
          {(u) => (
            <li>
              <code>{u.path}</code> — {u.reason}
              <Show when={u.candidates.length > 0}>
                {" "}
                <span class="muted">
                  (candidates: {u.candidates.join(", ")})
                </span>
              </Show>
            </li>
          )}
        </For>
      </ul>
      <p class="muted">
        Assumptions are recorded in every result; the card is then{" "}
        <em>Assumption-based</em>, never Verified.
      </p>
      <textarea
        rows="6"
        style={{ width: "100%", "font-family": "monospace" }}
        value={text()}
        onInput={(e) => setText(e.currentTarget.value)}
      />
      <p>
        <button class="primary" onClick={save}>
          Save assumptions
        </button>{" "}
        <span class="muted">{status()}</span>
      </p>
    </div>
  );
}
