import { createSignal } from "solid-js";

/**
 * Money field that commits on blur/Enter/↑↓ (or after a pause) instead of on
 * every keystroke, allows an empty draft while typing, and shows thousands
 * separators when not focused. The slider next to it stays live.
 */
export function AmountInput(props: {
  value: number;
  step: number;
  /** Typed values are clamped to this (the slider's range × 10 by default). */
  max: number;
  suffix: string;
  ariaLabel: string;
  onCommit: (value: number) => void;
}) {
  const [editing, setEditing] = createSignal(false);
  // The draft only exists while the field is focused; it is seeded with the
  // formatted text (same characters the field already shows, so focusing
  // does not re-render the value and the select-all sticks).
  const [draft, setDraft] = createSignal("");
  let timer: number | undefined;
  let cancelled = false;
  const format = (v: number) =>
    v.toLocaleString("ko-KR", { maximumFractionDigits: 2 });
  const parse = (text: string) => {
    const digits = text.replace(/[^\d.]/g, "");
    if (digits === "") return null;
    return Math.min(props.max, Math.max(0, Number(digits)));
  };
  // Reads the element, not the draft signal: signal reads lag by a flush,
  // so an Enter in the same tick as the last keystroke would see stale text.
  const commit = (el: HTMLInputElement) => {
    window.clearTimeout(timer);
    const v = parse(el.value);
    if (v !== null && v !== props.value) props.onCommit(v);
  };
  const shown = () => (editing() ? draft() : format(props.value));
  return (
    <span class="field">
      <input
        type="text"
        inputmode="decimal"
        autocomplete="off"
        spellcheck={false}
        value={shown()}
        aria-label={props.ariaLabel}
        onFocus={(e) => {
          const el = e.currentTarget;
          cancelled = false;
          setDraft(format(props.value));
          setEditing(true);
          // Select after the (no-op) re-render so the selection survives.
          requestAnimationFrame(() => el.select());
        }}
        onInput={(e) => {
          const el = e.currentTarget;
          setDraft(el.value);
          window.clearTimeout(timer);
          // Idle commit: intentionally reads the latest props when it fires.
          // eslint-disable-next-line solid/reactivity
          timer = window.setTimeout(() => commit(el), 900);
        }}
        onKeyDown={(e) => {
          if (e.key === "Enter") {
            commit(e.currentTarget);
            e.currentTarget.blur();
          } else if (e.key === "Escape") {
            // Cancel: drop the draft; the blur handler must not commit it.
            cancelled = true;
            window.clearTimeout(timer);
            e.currentTarget.blur();
          } else if (e.key === "ArrowUp" || e.key === "ArrowDown") {
            e.preventDefault();
            const cur = parse(e.currentTarget.value) ?? props.value;
            const next = Math.min(
              props.max,
              Math.max(
                0,
                cur + (e.key === "ArrowUp" ? props.step : -props.step),
              ),
            );
            setDraft(String(next));
            props.onCommit(next);
          }
        }}
        onBlur={(e) => {
          window.clearTimeout(timer);
          if (!cancelled) commit(e.currentTarget);
          cancelled = false;
          setEditing(false);
        }}
      />
      <span class="suffix">{props.suffix}</span>
    </span>
  );
}
