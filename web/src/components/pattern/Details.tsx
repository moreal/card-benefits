import { For, Show } from "solid-js";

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
    )
    .replace(/₩(-?[\d,]+)/g, "$1원")
    .replace(/\bmysh ([\d,]+)/g, "$1P")
    .replace(/\bkal-miles ([\d,]+)/g, "$1 마일")
    .replace(
      /\b(\d{4,})P\b/g,
      (_m, n: string) => `${Number(n).toLocaleString("ko-KR")}P`,
    );
}

/** Per-month cap lines that only differ by month collapse into one range. */
export function condenseLines(lines: string[]): string[] {
  const out: string[] = [];
  const groups = new Map<string, { values: string[]; index: number }>();
  for (const line of lines) {
    const m = /^(.*) 사용: (.*) \((\d{4}-\d{2})\)$/.exec(line);
    if (!m) {
      out.push(line);
      continue;
    }
    const prefix = m[1]!;
    const value = m[2]!;
    const g = groups.get(prefix);
    if (g) g.values.push(value);
    else {
      groups.set(prefix, { values: [value], index: out.length });
      out.push(line);
    }
  }
  for (const [prefix, g] of groups) {
    if (g.values.length <= 1) continue;
    const distinct = [...new Set(g.values)];
    const range =
      distinct.length === 1
        ? distinct[0]
        : `${distinct[0]} ~ ${distinct[distinct.length - 1]}`;
    out[g.index] =
      `${prefix} 사용: ${range} (월별로 다름, ${g.values.length}개월)`;
  }
  return out;
}

/** Assumption values in plain words. */
export function describeAssumption(value: unknown): string {
  if (value && typeof value === "object" && "KRW" in value)
    return `${(value as { KRW: number }).KRW.toLocaleString("ko-KR")}원`;
  if (value === "chronological") return "시간순 첫 건";
  return JSON.stringify(value);
}

/** Per-card calculation basis plus the bridge into the scenario editor. */
export function Details(props: {
  cards: CardResult[];
  onSendToScenario: () => void;
}) {
  const ps = usePattern();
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
                      {a.note ?? a.path} — {describeAssumption(a.value)}
                    </li>
                  )}
                </For>
              </ul>
            </Show>
            <ul class="explanation">
              <For
                each={condenseLines(
                  c.explanation
                    .map(localizeLine)
                    .filter((l): l is string => !!l),
                )}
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
        </button>
      </p>
    </div>
  );
}
