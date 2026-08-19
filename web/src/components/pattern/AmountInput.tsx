import { createSignal } from "solid-js";

/**
 * Money field that commits on blur/Enter (or after a pause) instead of on
 * every keystroke, allows an empty draft while typing, and shows thousands
 * separators when not focused. The slider next to it stays live.
 */
export function AmountInput(props: {
  value: number;
  step: number;
  suffix: string;
  ariaLabel: string;
  onCommit: (value: number) => void;
}) {
  const [editing, setEditing] = createSignal(false);
  // The draft only exists while the field is focused (seeded on focus); when
  // not editing the field simply shows the committed value, so no effect is
  // needed to follow the slider or presets.
  const [draft, setDraft] = createSignal("");
  let timer: number | undefined;
  const parse = (text: string) => {
    const digits = text.replace(/[^\d.]/g, "");
    return digits === "" ? null : Math.max(0, Number(digits));
  };
  const commit = () => {
    window.clearTimeout(timer);
    const v = parse(draft());
    if (v !== null && v !== props.value) props.onCommit(v);
  };
  const shown = () =>
    editing()
      ? draft()
      : props.value.toLocaleString("ko-KR", { maximumFractionDigits: 2 });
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
          setEditing(true);
          setDraft(String(props.value));
          e.currentTarget.select();
        }}
        onInput={(e) => {
          setDraft(e.currentTarget.value);
          window.clearTimeout(timer);
          timer = window.setTimeout(commit, 900);
        }}
        onKeyDown={(e) => {
          if (e.key === "Enter") {
            commit();
            e.currentTarget.blur();
          } else if (e.key === "Escape") {
            window.clearTimeout(timer);
            setDraft(String(props.value));
            e.currentTarget.blur();
          } else if (e.key === "ArrowUp" || e.key === "ArrowDown") {
            e.preventDefault();
            const cur = parse(draft()) ?? props.value;
            const next = Math.max(
              0,
              cur + (e.key === "ArrowUp" ? props.step : -props.step),
            );
            setDraft(String(next));
            props.onCommit(next);
          }
        }}
        onBlur={() => {
          commit();
          setEditing(false);
        }}
      />
      <span class="suffix">{props.suffix}</span>
    </span>
  );
}
