import { For, Show } from "solid-js";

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
  return (
    <div
      class={["pitem", { disabled: !props.item.enabled }]}
      data-item={props.item.id}
    >
      <div class="pitem-head">
        <label class="pitem-title">
          <input
            type="checkbox"
            checked={props.item.enabled}
            onChange={(e) =>
              ps.setEnabled(props.item.id, e.currentTarget.checked)
            }
          />{" "}
          <b>{itemLabel(props.item, ps.pattern.items)}</b>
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
          class="icon"
          title="항목 삭제"
          aria-label="항목 삭제"
          onClick={() => ps.removeItem(props.item.id)}
        >
          ✕
        </button>
      </div>
      <div class="pitem-controls">
        <input
          type="range"
          min="0"
          max={t().max}
          step={t().step}
          value={props.item.amount}
          aria-label="월 사용액"
          onInput={(e) => ps.setAmount(props.item.id, number(e))}
        />
        <span class="amount-input">
          <input
            type="number"
            min="0"
            step={t().step}
            value={props.item.amount}
            aria-label="월 사용액"
            onInput={(e) =>
              ps.setAmount(props.item.id, Math.max(0, number(e) || 0))
            }
          />{" "}
          {t().currency === "USD" ? "$" : "원"}/월
        </span>
        <label class="count">
          월{" "}
          <input
            type="number"
            min="1"
            max="31"
            value={props.item.count}
            aria-label="월 결제 횟수"
            onChange={(e) => ps.setCount(props.item.id, number(e) || 1)}
          />{" "}
          회{" "}
          <span class="muted">
            (건당 {amountLabel(t().currency, perPurchase())})
          </span>
        </label>
        <For each={t().toggles}>
          {(toggle) => (
            <label class="toggle" title={TOGGLE_LABELS[toggle].title}>
              <input
                type="checkbox"
                checked={!!props.item.toggles[toggle]}
                onChange={(e) =>
                  ps.setToggle(props.item.id, toggle, e.currentTarget.checked)
                }
              />{" "}
              {TOGGLE_LABELS[toggle].label}
            </label>
          )}
        </For>
      </div>
      <div class="pitem-hint muted">{t().hint}</div>
    </div>
  );
}
