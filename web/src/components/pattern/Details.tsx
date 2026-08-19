import { createSignal, For, Show } from "solid-js";

import type { CardResult } from "~/pattern/analyze";
import { CARD_META } from "~/pattern/catalog";
import { usePattern } from "~/state/pattern";

/** Light Korean rendering of the engine's explanation lines; raw
 * assumption dumps are dropped (assumptions are listed separately). */
export function localizeLine(line: string): string | null {
  const l = line.replace(/^- /, "");
  if (/^Assumption:/.test(l)) return null;
  return l
    .replace(
      /^(.*) received (₩[\d,]+) over (\d+) months\.$/,
      "$3개월 혜택 합계 $2 ($1)",
    )
    .replace(/^Card fees: /, "연회비: ")
    .replace(/^Foreign fees: /, "해외 수수료: ")
    .replace(/^Net card value: /, "순가치: ")
    .replace(/ used: /, " 사용: ")
    .replace(/ every month \((\d+) months\)/, " (매월, $1개월)")
    .replace(
      /(\d+) points, valued at (₩[\d,]+) \((₩[\d,]+) per point\)/,
      "$1P → $2 환산 (1P=$3)",
    );
}

/** Per-card calculation basis plus the bridge into the scenario editor. */
export function Details(props: {
  cards: CardResult[];
  onSendToScenario: () => void;
}) {
  const ps = usePattern();
  const [showJson, setShowJson] = createSignal(false);
  const assumptionsOf = (cardId: string) =>
    CARD_META[cardId]?.assumptions(ps.pattern.settings) ?? [];
  return (
    <div class="details">
      <h3>계산 근거</h3>
      <For each={props.cards}>
        {(c) => (
          <details class="card">
            <summary>
              <i class="swatch" style={{ background: c.color }} />
              {c.name}
              <Show when={assumptionsOf(c.cardId).length > 0}>
                <span class="badge assumption">
                  가정 {assumptionsOf(c.cardId).length}개
                </span>
              </Show>
            </summary>
            <Show when={assumptionsOf(c.cardId).length > 0}>
              <p class="muted small">적용된 가정</p>
              <ul class="explanation">
                <For each={assumptionsOf(c.cardId)}>
                  {(a) => (
                    <li>
                      {a.note ?? a.path} —{" "}
                      <code>{JSON.stringify(a.value)}</code>
                    </li>
                  )}
                </For>
              </ul>
            </Show>
            <ul class="explanation">
              <For
                each={c.explanation
                  .map(localizeLine)
                  .filter((l): l is string => !!l)}
              >
                {(line) => <li>{line}</li>}
              </For>
            </ul>
            <Show when={!c.valuationConsistent}>
              <p class="muted">
                참고: 규칙별 합계의 원화 환산이 총액과 일치하지 않아 항목별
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
          {showJson() ? "시나리오 JSON 닫기" : "시나리오 JSON 보기"}
        </button>
      </p>
      <Show when={showJson()}>
        <pre>{JSON.stringify(ps.scenario(), null, 2)}</pre>
      </Show>
    </div>
  );
}
