import { Portal } from "@solidjs/web";
import { createEffect, For, Show } from "solid-js";

import { PRESETS } from "~/pattern/catalog";
import { usePattern } from "~/state/pattern";

const UNDO_MS = 8000;

/** Example patterns (seeded from goldens) plus an empty start, with undo. */
export function PresetChips() {
  const ps = usePattern();
  const source = () => PRESETS.find((p) => p.id === ps.sourcePresetId());
  // Auto-dismiss the undo affordance; a new replacement restarts the timer.
  createEffect(
    () => ps.replaced(),
    (r) => {
      if (!r) return;
      const id = window.setTimeout(() => ps.dismissReplaced(), UNDO_MS);
      return () => window.clearTimeout(id);
    },
    { defer: true },
  );
  return (
    <>
      <div class="presets" role="group" aria-label="예시 패턴">
        <span class="label">예시 패턴</span>
        <For each={PRESETS}>
          {(preset) => (
            <button
              class={["chip", { active: ps.pattern.presetId === preset.id }]}
              title={preset.description}
              aria-pressed={
                ps.pattern.presetId === preset.id ? "true" : "false"
              }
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
      {/* Reserved height: the description must not push the layout when it changes. */}
      <div class="preset-desc-slot">
        <Show when={source()}>
          {(preset) => (
            <p class="preset-desc enter-fast">
              {preset().description}
              <Show when={ps.modified()}>
                <span class="src"> — 수정됨</span>
              </Show>
            </p>
          )}
        </Show>
      </div>
      <Show when={ps.replaced()}>
        <Portal mount={document.body}>
          <div class="toast enter-fast" role="status">
            <span>
              {ps.replaced()?.reason === "clear"
                ? "편집하던 패턴을 비웠습니다."
                : "편집하던 패턴을 예시로 교체했습니다."}
            </span>
            <button class="link-btn" onClick={() => ps.undoReplace()}>
              되돌리기
            </button>
            <button
              class="icon-btn"
              aria-label="닫기"
              onClick={() => ps.dismissReplaced()}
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
        </Portal>
      </Show>
    </>
  );
}
