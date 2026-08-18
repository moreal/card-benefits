import {
  createMemo,
  createSignal,
  deep,
  Errored,
  For,
  Loading,
  Show,
} from "solid-js";

import { api } from "~/api";
import { ErrorPanel } from "~/components/common/ErrorPanel";
import { Range1D } from "~/components/range/Range1D";
import { Range2D } from "~/components/range/Range2D";
import { allDemands, isOptional } from "~/scenario-edit";
import { cardRefs, useAppState, useScenario } from "~/state/app";
import type { Range2DResult, RangeResult } from "~/types";

interface RangeRequest {
  x: { demand: string; from: number; to: number };
  y: { demand: string; from: number; to: number } | null;
  resolution: number;
  shape: "current" | "best_worst";
  seq: number;
}

type RangeOutcome =
  { kind: "1d"; range: RangeResult } | { kind: "2d"; range: Range2DResult };

/** Range explorer: vary one or two demands and see who wins where. */
export function RangePage() {
  const app = useAppState();
  const scenario = useScenario();
  const demands = createMemo(() =>
    allDemands(scenario()).filter((d) => !isOptional(d)),
  );

  const [xDemand, setXDemand] = createSignal("living");
  const [xFrom, setXFrom] = createSignal(0);
  const [xTo, setXTo] = createSignal(400000);
  const [yDemand, setYDemand] = createSignal("");
  const [yFrom, setYFrom] = createSignal(0);
  const [yTo, setYTo] = createSignal(200000);
  const [resolution, setResolution] = createSignal(10000);
  const [shape, setShape] = createSignal<"current" | "best_worst">("current");
  const [request, setRequest] = createSignal<RangeRequest | null>(null);
  let seq = 0;

  const analyze = () =>
    setRequest({
      x: { demand: xDemand(), from: xFrom(), to: xTo() },
      y: yDemand() ? { demand: yDemand(), from: yFrom(), to: yTo() } : null,
      resolution: resolution() || 10000,
      shape: shape(),
      seq: ++seq,
    });

  const result = createMemo((): Promise<RangeOutcome> | null => {
    const r = request();
    if (!r) return null;
    const refs = cardRefs(deep(app.state), app.state.cards);
    const s = deep(scenario());
    return r.y
      ? api
          .range2D(refs, s, r.x, r.y, r.resolution)
          .then((range) => ({ kind: "2d", range }))
      : api
          .range1D(refs, s, r.x, r.resolution, r.shape)
          .then((range) => ({ kind: "1d", range }));
  });
  const oneD = () => {
    const r = result();
    return r?.kind === "1d" ? r : null;
  };
  const twoD = () => {
    const r = result();
    return r?.kind === "2d" ? r : null;
  };
  const number = (e: Event) =>
    Number((e.currentTarget as HTMLInputElement).value);

  return (
    <>
      <h2>Range explorer</h2>
      <p class="muted">
        Vary one demand's monthly amount (1D) or two (2D). Breakpoints come from
        the card programs; the winner is declared only where sampled points
        agree.
      </p>
      <div class="grid">
        <div class="card">
          <h3>X axis</h3>
          <label>
            Demand{" "}
            <select
              value={xDemand()}
              onChange={(e) => setXDemand(e.currentTarget.value)}
            >
              <For each={demands()}>
                {(d) => <option value={d.id}>{d.display_name ?? d.id}</option>}
              </For>
            </select>
          </label>{" "}
          <label>
            from{" "}
            <input
              type="number"
              min="0"
              step="10000"
              value={xFrom()}
              onChange={(e) => setXFrom(number(e))}
            />
          </label>{" "}
          <label>
            to{" "}
            <input
              type="number"
              min="0"
              step="10000"
              value={xTo()}
              onChange={(e) => setXTo(number(e))}
            />
          </label>
        </div>
        <div class="card">
          <h3>Y axis (optional)</h3>
          <label>
            Demand{" "}
            <select
              value={yDemand()}
              onChange={(e) => setYDemand(e.currentTarget.value)}
            >
              <option value="">— none (1D) —</option>
              <For each={demands()}>
                {(d) => <option value={d.id}>{d.display_name ?? d.id}</option>}
              </For>
            </select>
          </label>{" "}
          <label>
            from{" "}
            <input
              type="number"
              min="0"
              step="10000"
              value={yFrom()}
              onChange={(e) => setYFrom(number(e))}
            />
          </label>{" "}
          <label>
            to{" "}
            <input
              type="number"
              min="0"
              step="10000"
              value={yTo()}
              onChange={(e) => setYTo(number(e))}
            />
          </label>
        </div>
        <div class="card">
          <h3>Options</h3>
          <label>
            Resolution{" "}
            <input
              type="number"
              min="1000"
              step="1000"
              value={resolution()}
              onChange={(e) => setResolution(number(e))}
            />
          </label>{" "}
          <label>
            Shape{" "}
            <select
              value={shape()}
              onChange={(e) =>
                setShape(
                  e.currentTarget.value === "best_worst"
                    ? "best_worst"
                    : "current",
                )
              }
            >
              <option value="current">current batching</option>
              <option value="best_worst">
                best / worst over allowed batching
              </option>
            </select>
          </label>
          <p>
            <button class="primary" onClick={analyze}>
              Analyze
            </button>
          </p>
        </div>
      </div>
      <div id="range-result">
        <Errored
          fallback={(err, reset) => (
            <ErrorPanel error={err()} title="Analysis failed" onRetry={reset} />
          )}
        >
          <Loading fallback={<p class="muted">Analyzing…</p>}>
            <Show when={oneD()}>{(r) => <Range1D result={r().range} />}</Show>
            <Show when={twoD()}>{(r) => <Range2D result={r().range} />}</Show>
          </Loading>
        </Errored>
      </div>
    </>
  );
}
