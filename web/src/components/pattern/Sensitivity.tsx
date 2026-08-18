import { createMemo, createSignal, For, Match, Show, Switch } from "solid-js";

import type { SensitivityState } from "~/components/pattern/Results";
import { SensitivityChart } from "~/components/pattern/SensitivityChart";
import { itemLabel } from "~/pattern/model";
import { usePattern } from "~/state/pattern";

/** "이 항목을 바꾸면 승자가 바뀔까?" — pick an item, run the engine's range analysis. */
export function Sensitivity(props: {
  state: SensitivityState;
  months: number;
  onRun: (itemId: string) => void;
}) {
  const ps = usePattern();
  const enabled = createMemo(() => ps.pattern.items.filter((i) => i.enabled));
  const [chosen, setChosen] = createSignal<string | null>(null);
  const selected = () => {
    const id = chosen();
    if (id && enabled().some((i) => i.id === id)) return id;
    return enabled()[0]?.id ?? null;
  };
  const busy = () => props.state.status === "busy";
  const errored = () => (props.state.status === "error" ? props.state : null);
  const done = () => (props.state.status === "done" ? props.state : null);
  const labelOf = (id: string) => {
    const item = ps.pattern.items.find((i) => i.id === id);
    return item ? itemLabel(item, ps.pattern.items) : id;
  };
  return (
    <Show when={enabled().length > 0}>
      <div class="sensitivity">
        <h3>이 항목을 바꾸면 승자가 바뀔까?</h3>
        <div class="sens-form">
          <select
            value={selected() ?? ""}
            onChange={(e) => setChosen(e.currentTarget.value)}
          >
            <For each={enabled()}>
              {(i) => (
                <option value={i.id}>{itemLabel(i, ps.pattern.items)}</option>
              )}
            </For>
          </select>{" "}
          <button
            disabled={busy()}
            onClick={() => {
              const id = selected();
              if (id) props.onRun(id);
            }}
          >
            {busy() ? "분석 중…" : "구간 분석"}
          </button>
        </div>
        <div class="sens-out">
          <Switch
            fallback={
              <p class="muted">
                항목을 고르고 실행하면, 그 항목의 월 사용액이 달라질 때 어느
                카드가 유리한지 구간으로 보여줍니다 (엔진의 1차원 구간 분석).
              </p>
            }
          >
            <Match when={props.state.status === "busy"}>
              <p class="muted">
                구간 분석 중… (항목 금액을 0부터 현재의 2.5배까지 훑으며
                카드별로 다시 계산합니다)
              </p>
            </Match>
            <Match when={errored()}>
              {(s) => <pre class="error">{s().message}</pre>}
            </Match>
            <Match when={done()}>
              {(d) => (
                <SensitivityChart
                  result={d().result}
                  months={props.months}
                  itemLabel={labelOf(d().itemId)}
                  currentAmount={
                    ps.pattern.items.find((i) => i.id === d().itemId)?.amount ??
                    null
                  }
                />
              )}
            </Match>
          </Switch>
        </div>
      </div>
    </Show>
  );
}
