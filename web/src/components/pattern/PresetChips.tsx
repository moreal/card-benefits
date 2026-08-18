import { For, Show } from "solid-js";

import { PRESETS } from "~/pattern/catalog";
import { usePattern } from "~/state/pattern";

/** Example patterns (seeded from goldens) plus an empty start. */
export function PresetChips() {
  const ps = usePattern();
  const current = () => PRESETS.find((p) => p.id === ps.pattern.presetId);
  return (
    <>
      <div class="presets">
        <span class="label">예시 패턴</span>
        <For each={PRESETS}>
          {(preset) => (
            <button
              class={["chip", { active: ps.pattern.presetId === preset.id }]}
              title={preset.description}
              onClick={() => ps.loadPreset(preset.id)}
            >
              {preset.name}
            </button>
          )}
        </For>
        <button class="chip" title="항목 없이 시작" onClick={() => ps.clear()}>
          빈 패턴
        </button>
      </div>
      <Show when={current()}>
        {(preset) => (
          <p class="preset-desc enter-fast">
            {preset().description}
            <Show when={preset().source}>
              {(src) => <span class="src"> ({src()})</span>}
            </Show>
          </p>
        )}
      </Show>
    </>
  );
}
