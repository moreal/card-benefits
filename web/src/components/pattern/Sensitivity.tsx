import { createMemo, createSignal, For, Show } from "solid-js";

import type {
  SensitivitySnapshot,
  SensitivityState,
} from "~/components/pattern/Results";
import { SensitivityChart } from "~/components/pattern/SensitivityChart";
import { won } from "~/pattern/format";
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
  // Whatever chart there is to show: the live one, a stale one, or the
  // previous one behind a recomputation / error notice.
  const snapshot = (): SensitivitySnapshot | null => {
    const s = props.state;
    if (s.status === "done" || s.status === "stale") return s.snapshot;
    if (s.status === "busy" || s.status === "error") return s.previous;
    return null;
  };
  const stale = () => (props.state.status === "stale" ? props.state : null);
  const errored = () => (props.state.status === "error" ? props.state : null);
  const liveAmount = (id: string) =>
    ps.pattern.items.find((i) => i.id === id && i.enabled)?.amount ?? null;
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
        <div class="sens-out" aria-busy={busy() ? "true" : "false"}>
          {/* Notices sit above the chart, which stays put (dimmed) meanwhile. */}
          <Show when={busy()}>
            <p class="sens-notice" role="status">
              <span>
                {snapshot() ? "다시 계산 중…" : "구간 분석 중…"} (금액을 0부터
                현재의 2.5배까지 훑으며 카드별로 다시 계산합니다)
              </span>
              <span class="progress-line" aria-hidden="true" />
            </p>
          </Show>
          <Show when={stale()}>
            {(s) => (
              <p class="sens-notice warn" role="status">
                <Show
                  when={s().reason === "gone"}
                  fallback={
                    <>
                      <Show
                        when={s().reason === "range"}
                        fallback={
                          <>
                            패턴이 바뀌었습니다 — 이 그래프는 이전 값
                            기준입니다.
                          </>
                        }
                      >
                        현재 값 {won(liveAmount(s().snapshot.itemId) ?? 0)}
                        은(는) 분석 범위(0원–
                        {won(
                          Object.values(s().snapshot.result.parameter.to)[0] ??
                            0,
                        )}
                        ) 밖입니다.
                      </Show>{" "}
                      <button
                        class="link-btn"
                        onClick={() => props.onRun(s().snapshot.itemId)}
                      >
                        다시 보기
                      </button>
                    </>
                  }
                >
                  ‘{s().snapshot.itemLabel}’ 항목이 패턴에서 빠졌습니다 — 다른
                  항목을 골라 구간으로 보세요.
                </Show>
              </p>
            )}
          </Show>
          <Show when={errored()}>
            {(e) => (
              <p class="sens-notice warn" role="alert">
                {e().message}
              </p>
            )}
          </Show>
          <Show
            when={snapshot()}
            fallback={
              <Show when={!busy() && !errored()}>
                <p class="muted">
                  항목을 고르고 실행하면, 그 항목의 월 사용액을 0부터 지금의
                  2.5배까지 바꿔 보며 어느 구간에서 어느 카드가 유리한지
                  보여줍니다.
                </p>
              </Show>
            }
          >
            {(snap) => (
              <div
                class={[
                  "sens-result",
                  { stale: props.state.status !== "done" },
                ]}
              >
                <SensitivityChart
                  result={snap().result}
                  months={props.months}
                  itemLabel={snap().itemLabel}
                  order={props.order}
                  currentAmount={
                    liveAmount(snap().itemId) ?? snap().amountAtRun
                  }
                />
              </div>
            )}
          </Show>
        </div>
      </div>
    </Show>
  );
}
