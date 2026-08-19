import { createMemo, createSignal, For, Match, Show, Switch } from "solid-js";

import type { SensitivityState } from "~/components/pattern/Results";
import { SensitivityChart } from "~/components/pattern/SensitivityChart";
import { itemLabel, templateOf } from "~/pattern/model";
import { usePattern } from "~/state/pattern";

/** "이 항목을 바꾸면 승자가 바뀔까?" — pick an item, sweep its amount. */
export function Sensitivity(props: {
  state: SensitivityState;
  months: number;
  /** Card ids in current ranking order (legend follows the ranking). */
  order: string[];
  onRun: (itemId: string) => void;
}) {
  const ps = usePattern();
  const enabled = createMemo(() => ps.pattern.items.filter((i) => i.enabled));
  // The range analysis sweeps won amounts, so USD items are listed but disabled.
  const sweepable = (i: { kind: string }) =>
    templateOf(i as never).currency === "KRW";
  const [chosen, setChosen] = createSignal<string | null>(null);
  const selected = () => {
    const id = chosen();
    if (id && enabled().some((i) => i.id === id && sweepable(i))) return id;
    return enabled().find(sweepable)?.id ?? null;
  };
  const busy = () => props.state.status === "busy";
  const errored = () => (props.state.status === "error" ? props.state : null);
  const done = () =>
    props.state.status === "done" || props.state.status === "stale"
      ? props.state
      : null;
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
            aria-label="분석할 항목"
            onChange={(e) => setChosen(e.currentTarget.value)}
          >
            <For each={enabled()}>
              {(i) => (
                <option value={i.id} disabled={!sweepable(i)}>
                  {itemLabel(i, ps.pattern.items)}
                  {sweepable(i) ? "" : " (원화 항목만 가능)"}
                </option>
              )}
            </For>
          </select>{" "}
          <button
            disabled={busy() || !selected()}
            aria-busy={busy() ? "true" : "false"}
            onClick={() => {
              const id = selected();
              if (id) props.onRun(id);
            }}
          >
            {busy() ? "분석 중…" : "구간으로 보기"}
          </button>
        </div>
        <div class="sens-out">
          <Switch
            fallback={
              <p class="muted">
                항목을 고르고 실행하면, 그 항목의 월 사용액을 0부터 지금의
                2.5배까지 바꿔 보며 어느 구간에서 어느 카드가 유리한지
                보여줍니다.
              </p>
            }
          >
            <Match when={busy()}>
              <p class="muted">
                구간 분석 중… (금액을 0부터 현재의 2.5배까지 훑으며 카드별로
                다시 계산합니다)
              </p>
            </Match>
            <Match when={errored()}>
              {(s) => (
                <p class="muted" role="alert">
                  {s().message}
                </p>
              )}
            </Match>
            <Match when={done()}>
              {(d) => (
                <div class={["sens-result", { stale: d().status === "stale" }]}>
                  <Show when={d().status === "stale"}>
                    <p class="sens-stale" role="status">
                      패턴이 바뀌었습니다 — 이 그래프는 이전 값 기준입니다.{" "}
                      <button
                        class="link-btn"
                        onClick={() => props.onRun(d().itemId)}
                      >
                        다시 보기
                      </button>
                    </p>
                  </Show>
                  <SensitivityChart
                    result={d().result}
                    months={props.months}
                    itemLabel={labelOf(d().itemId)}
                    order={props.order}
                    currentAmount={
                      ps.pattern.items.find((i) => i.id === d().itemId)
                        ?.amount ?? null
                    }
                  />
                </div>
              )}
            </Match>
          </Switch>
        </div>
      </div>
    </Show>
  );
}
