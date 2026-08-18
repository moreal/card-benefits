import { useNavigate } from "@solidjs/router";
import { For, Show } from "solid-js";

import { formatMoney } from "~/format";
import {
  allDemands,
  demandAmount,
  isOptional,
  monthlyTotal,
  setCards,
  setCurrentBatches,
  setDemandAmount,
  setFeeMode,
  setFxRate,
  setMonths,
} from "~/scenario-edit";
import { loadDefaultScenario, useAppState, useScenario } from "~/state/app";
import { useEngine } from "~/state/engine";
import type { Demand, Scenario } from "~/types";

/** Scenario editor over the app-wide working scenario (pure transforms in `~/scenario-edit`). */
export function ScenarioPage() {
  const engine = useEngine();
  const app = useAppState();
  const scenario = useScenario();
  const navigate = useNavigate();

  const update = (fn: (s: Scenario) => Scenario) =>
    app.setState((d) => {
      if (d.scenario) d.scenario = fn(d.scenario);
    });
  const rate = () => scenario().fx_quotes[0]?.rate ?? 1350;
  const number = (e: Event) =>
    Number((e.currentTarget as HTMLInputElement).value);
  const compareIds = () => app.state.cards;
  const setCompareCard = (id: string, on: boolean) => {
    const next = on
      ? [...compareIds().filter((c) => c !== id), id]
      : compareIds().filter((c) => c !== id);
    app.setState((d) => {
      d.cards = next;
      if (d.scenario)
        d.scenario = setCards(
          d.scenario,
          d.scenario.cards_owned,
          next.filter((c) => !d.scenario!.cards_owned.includes(c)),
        );
    });
  };
  const setOwnedCard = (id: string, on: boolean) => {
    app.setState((d) => {
      if (!d.scenario) return;
      const owned = on
        ? [...d.scenario.cards_owned.filter((c) => c !== id), id]
        : d.scenario.cards_owned.filter((c) => c !== id);
      d.scenario = setCards(
        d.scenario,
        owned,
        d.cards.filter((c) => !owned.includes(c)),
      );
    });
  };
  const reset = async () => {
    const s = await loadDefaultScenario();
    app.setState((d) => {
      d.scenario = s;
      d.cards = [...s.cards_owned, ...s.cards_considered];
    });
  };

  return (
    <>
      <h2>Scenario: {scenario().id ?? "custom"}</h2>
      <p class="muted">{scenario().description ?? ""}</p>
      <div class="grid">
        <div class="card">
          <h3>Horizon &amp; environment</h3>
          <div class="kv">
            <label for="months">Months</label>
            <span>
              <input
                id="months"
                type="number"
                min="1"
                max="36"
                value={scenario().horizon.months}
                onChange={(e) => update((s) => setMonths(s, number(e)))}
              />{" "}
              from {scenario().horizon.start_month} (warm-up{" "}
              {scenario().warmup_months})
            </span>
            <label for="fx">USD→KRW</label>
            <span>
              <input
                id="fx"
                type="number"
                min="1"
                step="10"
                value={rate()}
                onChange={(e) => update((s) => setFxRate(s, number(e)))}
              />{" "}
              <span class="muted">
                explicit quote; the engine never fetches rates
              </span>
            </span>
            <label for="fee">Annual fee mode</label>
            <span>
              <select
                id="fee"
                value={scenario().fee_mode}
                onChange={(e) =>
                  update((s) => setFeeMode(s, e.currentTarget.value))
                }
              >
                <option value="acquisition">
                  acquisition (charge over horizon)
                </option>
                <option value="existing_portfolio">
                  existing portfolio (sunk)
                </option>
              </select>
            </span>
          </div>
        </div>
        <div class="card">
          <h3>Cards</h3>
          <div>
            Compare:{" "}
            <For each={engine.cards()}>
              {(c) => (
                <label>
                  <input
                    type="checkbox"
                    checked={compareIds().includes(c.card_id)}
                    onChange={(e) =>
                      setCompareCard(c.card_id, e.currentTarget.checked)
                    }
                  />{" "}
                  {c.display_name}{" "}
                </label>
              )}
            </For>
          </div>
          <div style={{ "margin-top": "0.4rem" }}>
            Owned (optimizer portfolio):{" "}
            <For each={engine.cards()}>
              {(c) => (
                <label>
                  <input
                    type="checkbox"
                    checked={scenario().cards_owned.includes(c.card_id)}
                    onChange={(e) =>
                      setOwnedCard(c.card_id, e.currentTarget.checked)
                    }
                  />{" "}
                  {c.display_name}{" "}
                </label>
              )}
            </For>
          </div>
          <p class="muted">
            Monthly demand at the current quote:{" "}
            <strong>
              {formatMoney({ KRW: Math.round(monthlyTotal(scenario())) })}
            </strong>
          </p>
        </div>
      </div>
      <h3>Demands</h3>
      <table>
        <thead>
          <tr>
            <th>Demand</th>
            <th class="num">Monthly amount</th>
            <th>Batches</th>
            <th>Date window</th>
            <th>Card</th>
          </tr>
        </thead>
        <tbody>
          <For each={allDemands(scenario())}>
            {(d) => <DemandRow demand={d} update={update} />}
          </For>
        </tbody>
      </table>
      <p>
        <button class="primary" onClick={() => navigate("/compare")}>
          Compare
        </button>{" "}
        <button onClick={() => navigate("/strategy")}>
          Optimize (owned cards)
        </button>{" "}
        <button onClick={() => void reset()}>Reset to fixture</button>
      </p>
    </>
  );
}

function DemandRow(props: {
  demand: Demand;
  update: (fn: (s: Scenario) => Scenario) => void;
}) {
  const currency = () => Object.keys(props.demand.amount)[0] ?? "KRW";
  const flex = () => props.demand.flexibility;
  const alts = () =>
    props.demand.alternatives
      .map(
        (a) =>
          `${a.id}${a.default ? " (default)" : ""}: ${formatMoney(a.amount)}`,
      )
      .join(" · ");
  const number = (e: Event) =>
    Number((e.currentTarget as HTMLInputElement).value);
  return (
    <tr>
      <td>
        {props.demand.display_name ?? props.demand.id}
        <div class="muted">
          {props.demand.id} · {props.demand.merchant}
          {props.demand.category ? ` · ${props.demand.category}` : ""} ·{" "}
          {props.demand.geography}
        </div>
        <Show when={props.demand.alternatives.length > 0}>
          <div class="muted">alternatives: {alts()}</div>
        </Show>
      </td>
      <td class="num">
        <Show
          when={!isOptional(props.demand)}
          fallback={<span class="muted">optional (never spent)</span>}
        >
          <input
            type="number"
            min="0"
            step={currency() === "USD" ? "1" : "1000"}
            value={demandAmount(props.demand)}
            onChange={(e) => {
              const id = props.demand.id;
              const amount = number(e);
              props.update((s) => setDemandAmount(s, id, amount));
            }}
          />{" "}
          {currency() === "required_range" ? "KRW" : currency()}
        </Show>
      </td>
      <td>
        <Show
          when={flex().batching.allowed}
          fallback={String(flex().batching.current_batches)}
        >
          <input
            type="number"
            min={flex().batching.min_batches}
            max={Math.max(
              flex().batching.max_batches,
              flex().batching.current_batches,
            )}
            value={flex().batching.current_batches}
            onChange={(e) => {
              const id = props.demand.id;
              const n = number(e);
              props.update((s) => setCurrentBatches(s, id, n));
            }}
          />{" "}
          <span class="muted">
            now; may use {flex().batching.min_batches}–
            {flex().batching.max_batches}
          </span>
        </Show>
      </td>
      <td>
        {flex().date_window.days ? `${flex().date_window.days} days` : "—"}
      </td>
      <td>
        {flex().card_assignment.allowed
          ? "flexible"
          : (props.demand.card ?? "primary")}
      </td>
    </tr>
  );
}
