import { For, Show } from "solid-js";

import type { CardResult } from "~/pattern/analyze";
import { won } from "~/pattern/format";
import { usePattern } from "~/state/pattern";

/** Opens the settings panel and focuses the field a caveat refers to. */
function focusSetting(name: string) {
  const details =
    document.querySelector<HTMLDetailsElement>("details.settings");
  if (details) details.open = true;
  const input = document.querySelector<HTMLInputElement>(
    `[data-set="${name}"]`,
  );
  const reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  input?.scrollIntoView({
    behavior: reduce ? "auto" : "smooth",
    block: "center",
  });
  input?.focus({ preventScroll: true });
}

/**
 * The answer, in reading order: which card → how much per month → versus the
 * runner-up → caveats. The monthly figure is the largest element because
 * spending habits are reasoned about monthly; the horizon total is secondary.
 */
export function Verdict(props: {
  cards: CardResult[];
  months: number;
  winner: string | null;
}) {
  const top = () => props.cards[0];
  const second = () => props.cards[1];
  const months = () => Math.max(1, props.months);
  const gap = () => (second() ? top()!.net - second()!.net : 0);
  const outcome = () =>
    !props.winner ? "tie" : (top()?.net ?? 0) < 0 ? "loss" : "win";
  const ps = usePattern();
  interface Caveat {
    text: string;
    action?: { label: string; setting: string };
  }
  const caveats = (): Caveat[] => {
    const out: Caveat[] = [];
    const t = top();
    if (!t) return out;
    const miles = t.points.find((p) => p.unit === "kal-miles")?.amount ?? 0;
    if (miles > 0) {
      // The lead depends on the mile valuation: below this value the runner-up wins.
      const mileValue = ps.pattern.settings.mileValue;
      const breakEven = second() ? mileValue - gap() / miles : null;
      out.push({
        text:
          `1마일 = ${mileValue}원 가정이 결과의 핵심입니다` +
          (breakEven !== null && breakEven > 0
            ? ` — ${Math.floor(breakEven)}원 이하로 보면 2위 ${second()!.short} 쪽이 앞섭니다.`
            : "."),
        action: { label: "가정 조정", setting: "mile" },
      });
    } else if (t.status !== "verified") {
      out.push({
        text: `${t.short}의 결과는 가정을 포함합니다${t.assumptionNote ? ` — ${t.assumptionNote}` : ""}.`,
      });
    }
    // The runner-up may be the mile card: say how small a change in the
    // valuation would flip the result the other way.
    const secondMiles =
      second()?.points.find((p) => p.unit === "kal-miles")?.amount ?? 0;
    if (miles === 0 && secondMiles > 0 && second()) {
      const mileValue = ps.pattern.settings.mileValue;
      const flipAt = mileValue + gap() / secondMiles;
      out.push({
        text: `1마일을 ${Math.ceil(flipAt)}원 이상으로 보면 2위 ${second()!.short} 쪽이 앞섭니다 (지금은 ${mileValue}원 가정).`,
        action: { label: "가정 조정", setting: "mile" },
      });
    }
    if (second() && Math.abs(gap()) / months() < 1000)
      out.push({
        text: "2위와의 차이가 월 1,000원 이내입니다 — 작은 습관 차이로 뒤집힐 수 있습니다.",
      });
    return out;
  };
  const eyebrow = () =>
    outcome() === "tie"
      ? "이 패턴에서는 두 카드가 동률입니다"
      : outcome() === "loss"
        ? "이 패턴에서는 어떤 카드도 비용을 넘어서지 못합니다 — 손실이 가장 적은 카드"
        : "이 패턴에서 가장 유리한 카드";
  // Keyed on the outcome so a change of winner re-enters softly.
  const outcomeKey = () => `${props.winner ?? "tie"}:${outcome()}`;
  return (
    <Show when={top()}>
      {(t) => (
        <section
          class="card verdict"
          style={{ "--verdict-color": t().color }}
          aria-label="판정"
        >
          <p class="verdict-eyebrow">{eyebrow()}</p>
          <Show when={outcomeKey()} keyed>
            <div class="verdict-main enter-fast">
              <div class="verdict-card">
                <i class="swatch lg" style={{ background: t().color }} />
                <span class="verdict-name">{t().short}</span>
                <Show when={outcome() === "tie" && second()}>
                  {(s) => (
                    <>
                      <span class="muted"> · </span>
                      <i class="swatch lg" style={{ background: s().color }} />
                      <span class="verdict-name">{s().short}</span>
                    </>
                  )}
                </Show>
                <Show
                  when={t().status === "verified"}
                  fallback={<span class="badge assumption">가정 포함</span>}
                >
                  <span class="badge verified">검증됨</span>
                </Show>
              </div>
              <div class="verdict-figure">
                <span class="verdict-monthly num">
                  월 {won(t().monthly, { sign: true })}
                </span>
                <span class="verdict-total num">
                  {months()}개월 {won(t().net, { sign: true })}
                </span>
              </div>
            </div>
          </Show>
          <Show when={second() && outcome() !== "tie"}>
            {(_) => (
              <p class="verdict-compare num">
                2위 <b>{second()!.short}</b>보다 월{" "}
                <b>{won(gap() / months(), { sign: true })}</b> ({months()}개월{" "}
                {won(gap(), { sign: true })})
              </p>
            )}
          </Show>
          <Show when={caveats().length > 0}>
            <ul class="verdict-caveats">
              <For each={caveats()}>
                {(c) => (
                  <li>
                    {c.text}
                    <Show when={c.action}>
                      {(a) => (
                        <>
                          {" "}
                          <button
                            class="link-btn"
                            onClick={() => focusSetting(a().setting)}
                          >
                            {a().label}
                          </button>
                        </>
                      )}
                    </Show>
                  </li>
                )}
              </For>
            </ul>
          </Show>
        </section>
      )}
    </Show>
  );
}
