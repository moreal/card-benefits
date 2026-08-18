import { createSignal, For, Show } from "solid-js";

import type { CardResult } from "~/pattern/analyze";
import { usePattern } from "~/state/pattern";

/** Engine explanations per card plus the bridge into the scenario editor. */
export function Details(props: {
  cards: CardResult[];
  onSendToScenario: () => void;
}) {
  const ps = usePattern();
  const [showJson, setShowJson] = createSignal(false);
  return (
    <div class="details">
      <h3>자세히</h3>
      <For each={props.cards}>
        {(c) => (
          <details class="card">
            <summary>
              <i class="swatch" style={{ background: c.color }} />
              {c.name} — 엔진 설명
            </summary>
            <ul class="explanation">
              <For each={c.explanation}>
                {(line) => <li>{line.replace(/^- /, "")}</li>}
              </For>
            </ul>
            <Show when={!c.valuationConsistent}>
              <p class="muted">
                참고: 규칙별 합계의 원화 환산이 엔진 총액과 일치하지 않아 항목별
                표에서 이 카드의 값은 참고용입니다.
              </p>
            </Show>
          </details>
        )}
      </For>
      <p class="muted actions">
        <button onClick={() => props.onSendToScenario()}>
          이 패턴을 시나리오 편집기로 보내기
        </button>{" "}
        <button onClick={() => setShowJson((v) => !v)}>
          시나리오 JSON 보기
        </button>
      </p>
      <Show when={showJson()}>
        <pre>{JSON.stringify(ps.scenario(), null, 2)}</pre>
      </Show>
    </div>
  );
}
