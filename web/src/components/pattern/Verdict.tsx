import { For, Show } from "solid-js";

import type { CardResult } from "~/pattern/analyze";
import { josa, won } from "~/pattern/format";

/** One-paragraph answer: which card wins this pattern, by how much, with caveats. */
export function Verdict(props: {
  cards: CardResult[];
  months: number;
  winner: string | null;
}) {
  const top = () => props.cards[0];
  const second = () => props.cards[1];
  const gap = () => (second() ? top()!.net - second()!.net : 0);
  const caveats = () => {
    const out: string[] = [];
    const t = top();
    if (!t) return out;
    if (t.status !== "verified")
      out.push(
        `${t.short}의 결과는 가정을 포함합니다${t.assumptionNote ? ` — ${t.assumptionNote}` : ""}.`,
      );
    if (second() && Math.abs(gap()) < 12000)
      out.push(
        "두 카드의 차이가 월 1,000원 이내입니다 — 작은 습관 차이로 뒤집힐 수 있습니다.",
      );
    return out;
  };
  // Keyed on the outcome so a change of winner (or tie) re-enters softly.
  const outcomeKey = () => `${props.winner ?? "tie"}:${(top()?.net ?? 0) < 0}`;
  return (
    <Show when={top()}>
      {(t) => (
        <div class="card verdict" style={{ "--verdict-color": t().color }}>
          <Show when={outcomeKey()} keyed>
            <div class="verdict-head enter-fast">
              <Show
                when={props.winner}
                fallback={
                  <>
                    이 패턴에서는 <b>{t().short}</b>와{" "}
                    <b>{second()?.short ?? ""}</b>가 동률입니다.
                  </>
                }
              >
                <Show
                  when={t().net >= 0}
                  fallback={
                    <>
                      이 패턴에서는 어떤 카드도 비용을 넘어서지 못합니다 —
                      그나마 <b style={{ color: t().color }}>{t().short}</b>의
                      손실이 가장 적습니다.
                    </>
                  }
                >
                  이 패턴에서는 <b style={{ color: t().color }}>{t().short}</b>
                  {josa(t().short, "이", "가")} 가장 유리합니다.
                </Show>
              </Show>
            </div>
          </Show>
          <div class="verdict-sub">
            {props.months}개월 순가치 <b>{won(t().net)}</b> (월{" "}
            {won(t().monthly)})
            <Show when={second()}>
              {(s) => (
                <>
                  {" "}
                  — 2위 {s().short}보다 <b>{won(gap(), { sign: true })}</b> (월{" "}
                  {won(gap() / Math.max(1, props.months), { sign: true })})
                </>
              )}
            </Show>
          </div>
          <Show when={caveats().length > 0}>
            <ul class="verdict-caveats">
              <For each={caveats()}>{(c) => <li>{c}</li>}</For>
            </ul>
          </Show>
        </div>
      )}
    </Show>
  );
}
