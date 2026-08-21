import { createMemo, createSignal, deep, For, Show } from "solid-js";

import { api } from "~/api";
import { Link } from "~/components/common/Link";
import { formatMoney } from "~/format";
import { cardRefs, useAppState, useScenario } from "~/state/app";
import type { CardComparison, RuleTrace } from "~/types";

export function ComparePage() {
  const app = useAppState();
  const scenario = useScenario();
  const comparison = createMemo(() =>
    api.compare(cardRefs(deep(app.state), app.state.cards), deep(scenario())),
  );
  // fresh state: nothing selected yet — guide instead of surfacing no_cards
  const emptyState = (
    <div class="empty-state enter">
      <h2>비교할 카드가 없습니다</h2>
      <p>
        <Link href="/cards">카드</Link> 페이지에서 비교함에 담거나,{" "}
        <Link href="/pattern">소비 패턴</Link> 페이지에서 시작하면 선택한
        카드·가정이 이 도구로 넘어옵니다.
      </p>
    </div>
  );
  return (
    <Show when={app.state.cards.length > 0} fallback={emptyState}>
      <h2>
        Comparison{" "}
        <span class="muted">
          ({comparison().months} months, {comparison().fee_mode} fee mode)
        </span>
      </h2>
      <table>
        <thead>
          <tr>
            <th>Card</th>
            <th class="num">Gross rewards</th>
            <th class="num">Card fees</th>
            <th class="num">Foreign fees</th>
            <th class="num">Net value</th>
            <th class="num">≈ / month</th>
          </tr>
        </thead>
        <tbody>
          <For each={comparison().cards}>
            {(c) => (
              <tr class={{ winner: c.card_id === comparison().winner }}>
                <td>
                  {c.display_name}{" "}
                  <span
                    class={[
                      "badge",
                      {
                        verified: c.verification_status === "verified",
                        draft: c.verification_status !== "verified",
                      },
                    ]}
                  >
                    {c.verification_status}
                  </span>
                </td>
                <td class="num">{formatMoney(c.gross_rewards)}</td>
                <td class="num">{formatMoney(c.card_fees)}</td>
                <td class="num">{formatMoney(c.foreign_fees)}</td>
                <td class="num">{formatMoney(c.net_value)}</td>
                <td class="num muted">{formatMoney(c.monthly_equivalent)}</td>
              </tr>
            )}
          </For>
        </tbody>
      </table>
      <p>
        <For each={comparison().explanation}>
          {(l) => <div class={{ winner: l.kind === "verdict" }}>{l.text}</div>}
        </For>
      </p>
      <div class="grid">
        <For each={comparison().cards}>
          {(c) => <CardExplanation card={c} />}
        </For>
      </div>
      <For each={comparison().cards}>{(c) => <TraceInspector card={c} />}</For>
    </Show>
  );
}

function CardExplanation(props: { card: CardComparison }) {
  const points = () =>
    Object.entries(props.card.evaluation.points_earned ?? {});
  return (
    <div class="card">
      <h3>{props.card.display_name}</h3>
      <Show when={points().length > 0}>
        <p class="muted">
          Points earned:{" "}
          {points()
            .map(([k, v]) => `${k} ${v.toLocaleString("en-US")}`)
            .join(", ")}{" "}
          (valued in gross rewards at each programme's declared or assumed
          value)
        </p>
      </Show>
      <ul class="explanation">
        <For each={props.card.explanation}>
          {(l) => <li class={l.kind}>{l.text.replace(/^- /, "")}</li>}
        </For>
      </ul>
      <details>
        <summary>Months</summary>
        <table>
          <thead>
            <tr>
              <th>Month</th>
              <th class="num">Gross</th>
              <th>Pools</th>
            </tr>
          </thead>
          <tbody>
            <For each={props.card.evaluation.periods}>
              {(p) => (
                <tr>
                  <td>{p.period}</td>
                  <td class="num">{formatMoney(p.gross_rewards)}</td>
                  <td>
                    <For each={p.pools}>
                      {(u) => (
                        <div>
                          {u.pool_id} {formatMoney(u.used)} /{" "}
                          {formatMoney(u.capacity)}
                        </div>
                      )}
                    </For>
                  </td>
                </tr>
              )}
            </For>
          </tbody>
        </table>
      </details>
    </div>
  );
}

/** Trace inspector: rule outcomes per transaction, filterable by month; only matched rules by default. */
export function TraceInspector(props: { card: CardComparison }) {
  const rules = createMemo(() =>
    props.card.evaluation.trace.filter(
      (e): e is RuleTrace => e.event === "rule_evaluated",
    ),
  );
  const months = createMemo(() => [...new Set(rules().map((r) => r.period))]);
  const [month, setMonth] = createSignal<string | null>(null);
  const [showAll, setShowAll] = createSignal(false);
  const selectedMonth = () => month() ?? months()[0] ?? "";
  const rows = createMemo(() =>
    rules().filter(
      (r) => r.period === selectedMonth() && (showAll() || r.matched),
    ),
  );
  return (
    <details class="card">
      <summary>
        Trace: {props.card.display_name}{" "}
        <span class="muted">
          ({rules().length} rule evaluations, {months().length} months)
        </span>
      </summary>
      <div class="trace-filter">
        <label>
          Month{" "}
          <select
            value={selectedMonth()}
            onChange={(e) => setMonth(e.currentTarget.value)}
          >
            <For each={months()}>{(m) => <option value={m}>{m}</option>}</For>
          </select>
        </label>
        <label>
          <input
            type="checkbox"
            checked={showAll()}
            onChange={(e) => setShowAll(e.currentTarget.checked)}
          />{" "}
          show non-matching rules
        </label>
      </div>
      <Show
        when={rows().length > 0}
        fallback={<p class="muted">No matching rules in {selectedMonth()}.</p>}
      >
        <table>
          <thead>
            <tr>
              <th>Transaction</th>
              <th>Rule</th>
              <th>Outcome</th>
              <th class="num">Reward</th>
              <th>Detail</th>
            </tr>
          </thead>
          <tbody>
            <For each={rows()}>
              {(r) => (
                <tr>
                  <td>{r.transaction_id}</td>
                  <td>{r.rule_id}</td>
                  <td class={{ winner: r.rewarded, muted: !r.rewarded }}>
                    {r.rewarded ? "rewarded" : (r.reason ?? "not_matched")}
                  </td>
                  <td class="num">
                    {r.reward ? formatMoney(r.reward.final_reward) : ""}
                  </td>
                  <td class="muted">{traceDetail(r)}</td>
                </tr>
              )}
            </For>
          </tbody>
        </table>
      </Show>
    </details>
  );
}

export function traceDetail(r: RuleTrace): string {
  if (r.reward)
    return `base ${formatMoney(r.reward.base_amount)} → raw ${formatMoney(r.reward.raw_reward)}${r.reward.pool_remaining_before ? `, pool before ${formatMoney(r.reward.pool_remaining_before)}` : ""}${r.reward.selection ? `, #${r.reward.selection.position}/${r.reward.selection.limit}` : ""}`;
  if (r.selection)
    return `position ${r.selection.position} of ${r.selection.limit}`;
  return "";
}
