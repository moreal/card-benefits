import { createMemo, deep, For, Show } from "solid-js";

import { api } from "~/api";
import { formatMoney } from "~/format";
import { cardRefs, useAppState, useScenario } from "~/state/app";

/** Optimizer over the owned portfolio: only declared flexibility is used. */
export function StrategyPage() {
  const app = useAppState();
  const scenario = useScenario();
  const optimization = createMemo(() => {
    const s = deep(scenario());
    return api.optimize(cardRefs(deep(app.state), s.cards_owned), s);
  });
  return (
    <>
      <h2>Strategy</h2>
      <p class="muted">
        Only transformations the scenario declared flexible are considered;
        required demand is never changed.
      </p>
      <div class="card">
        <div class="kv">
          <span class="muted">Baseline net value</span>
          <span>{formatMoney(optimization().baseline.net_value)}</span>
          <span class="muted">Best plan net value</span>
          <span class="winner">
            {formatMoney(optimization().best.net_value)}
          </span>
          <span class="muted">Improvement</span>
          <span>
            {formatMoney(optimization().improvement)} (
            {formatMoney(optimization().improvement_per_month)} / month)
          </span>
          <span class="muted">Plans evaluated</span>
          <span>{optimization().plans_evaluated}</span>
          <span class="muted">Demand conserved</span>
          <span>
            <Show
              when={optimization().demand_conserved}
              fallback={<span class="badge draft">NO</span>}
            >
              <span class="badge verified">
                yes — total planned consumption unchanged
              </span>
            </Show>
          </span>
        </div>
        <ul class="explanation">
          <For each={optimization().explanation}>{(l) => <li>{l}</li>}</For>
        </ul>
        <Show when={optimization().strategy.length > 0}>
          <table>
            <thead>
              <tr>
                <th>Demand</th>
                <th>Change</th>
                <th>From</th>
                <th>To</th>
              </tr>
            </thead>
            <tbody>
              <For each={optimization().strategy}>
                {(s) => (
                  <tr>
                    <td>{s.demand}</td>
                    <td>{s.kind}</td>
                    <td>{s.from}</td>
                    <td>{s.to}</td>
                  </tr>
                )}
              </For>
            </tbody>
          </table>
        </Show>
        <details>
          <summary>Per card (best plan)</summary>
          <ul>
            <For each={optimization().best.cards}>
              {(c) => (
                <li>
                  {c.card_id}: {formatMoney(c.net_value)}
                </li>
              )}
            </For>
          </ul>
        </details>
      </div>
    </>
  );
}
