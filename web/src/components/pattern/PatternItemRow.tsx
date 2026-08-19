import { createMemo, createSignal, For, Show } from "solid-js";

import { AmountInput } from "~/components/pattern/AmountInput";
import { TOGGLE_LABELS } from "~/pattern/catalog";
import { amountLabel, won } from "~/pattern/format";
import {
  itemLabel,
  itemMonthlyKrw,
  type PatternItem,
  templateOf,
} from "~/pattern/model";
import { usePattern } from "~/state/pattern";

/** One spend item: enable, amount (slider + number), count, behaviour toggles. */
export function PatternItemRow(props: { item: PatternItem }) {
  const ps = usePattern();
  const t = () => templateOf(props.item);
  const perPurchase = () =>
    props.item.count > 0
      ? props.item.amount / props.item.count
      : props.item.amount;
  const number = (e: Event) =>
    Number((e.currentTarget as HTMLInputElement).value);
  const pct = () =>
    `${Math.min(100, Math.max(0, (props.item.amount / t().max) * 100)).toFixed(2)}%`;
  const [hintOpen, setHintOpen] = createSignal(false);
  // A memo (not a raw store read) is what the typed field derives from.
  const amount = createMemo(() => props.item.amount);
  return (
    <div
      class={["pitem", "enter-fast", { disabled: !props.item.enabled }]}
      data-item={props.item.id}
    >
      <div class="pitem-head">
        <label class="pitem-title">
          <input
            type="checkbox"
            checked={props.item.enabled}
            aria-label={`${itemLabel(props.item, ps.pattern.items)} 포함`}
            onChange={(e) =>
              ps.setEnabled(props.item.id, e.currentTarget.checked)
            }
          />
          <span class="name" title={itemLabel(props.item, ps.pattern.items)}>
            {itemLabel(props.item, ps.pattern.items)}
          </span>
        </label>
        <span class="pitem-summary">
          월 {amountLabel(t().currency, props.item.amount)} · {props.item.count}
          회
          <Show when={t().currency === "USD"}>
            {" "}
            <span class="muted">
              (≈ {won(itemMonthlyKrw(props.item, ps.pattern.settings.fxRate))})
            </span>
          </Show>
        </span>
        <button
          class="icon-btn"
          title="항목 삭제"
          aria-label="항목 삭제"
          onClick={() => ps.removeItem(props.item.id)}
        >
          <svg viewBox="0 0 16 16" fill="none" aria-hidden="true">
            <path
              d="M4 4l8 8M12 4l-8 8"
              stroke="currentColor"
              stroke-width="1.5"
              stroke-linecap="round"
            />
          </svg>
        </button>
      </div>
      <input
        type="range"
        min="0"
        max={t().max}
        step={t().step}
        value={props.item.amount}
        style={{ "--pct": pct() }}
        aria-label={`${itemLabel(props.item, ps.pattern.items)} 월 사용액`}
        onInput={(e) => ps.setAmount(props.item.id, number(e))}
      />
      <div class="pitem-controls">
        <AmountInput
          value={amount()}
          step={t().step}
          max={t().max * 10}
          suffix={t().currency === "USD" ? "$/월" : "원/월"}
          ariaLabel="월 사용액"
          onCommit={(v) => ps.setAmount(props.item.id, v)}
        />
        <label class="count">
          월
          <input
            type="number"
            min="1"
            max="31"
            value={props.item.count}
            aria-label="월 결제 횟수"
            inputmode="numeric"
            onChange={(e) => ps.setCount(props.item.id, number(e) || 1)}
          />
          회
          <span class="muted">
            (건당 {amountLabel(t().currency, perPurchase())})
          </span>
        </label>
        <Show when={t().toggles.length > 0}>
          <span class="toggles">
            <For each={t().toggles}>
              {(toggle) => (
                <label class="toggle-chip" title={TOGGLE_LABELS[toggle].title}>
                  <input
                    type="checkbox"
                    checked={!!props.item.toggles[toggle]}
                    onChange={(e) =>
                      ps.setToggle(
                        props.item.id,
                        toggle,
                        e.currentTarget.checked,
                      )
                    }
                  />
                  <span class="dot" aria-hidden="true" />
                  {TOGGLE_LABELS[toggle].label}
                </label>
              )}
            </For>
          </span>
        </Show>
      </div>
      <div class={["pitem-hint", { open: hintOpen() }]}>
        <p title={t().hint}>{t().hint}</p>
        <button
          class="link-btn"
          aria-expanded={hintOpen() ? "true" : "false"}
          onClick={() => setHintOpen((v) => !v)}
        >
          {hintOpen() ? "접기" : "관련 혜택"}
        </button>
      </div>
    </div>
  );
}
