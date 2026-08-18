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

export function benefitSummary(b: SurfaceBenefit): string {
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
                <span class="muted">{JSON.stringify(p.capacity)}</span>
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
