import { createSignal, For, Show } from "solid-js";

import { PatternItemRow } from "~/components/pattern/PatternItemRow";
import { SettingsPanel } from "~/components/pattern/SettingsPanel";
import { GROUPS, TEMPLATES } from "~/pattern/catalog";
import { won } from "~/pattern/format";
import { monthlyTotalKrw, templateOf } from "~/pattern/model";
import { usePattern } from "~/state/pattern";
import type { CardSummary } from "~/types";

/** Settings plus the grouped list of spend items and the "add item" control. */
export function PatternEditor(props: { cards: CardSummary[] }) {
  const ps = usePattern();
  const [kindToAdd, setKindToAdd] = createSignal(
    TEMPLATES[0]?.kind ?? "living",
  );
  const itemsIn = (group: string) =>
    ps.pattern.items.filter((i) => templateOf(i).group === group);
  return (
    <>
      <SettingsPanel cards={props.cards} />
      <div class="pitems">
        <div class="pitems-head">
          <h3>소비 항목</h3>
          <span class="muted">
            월 합계 ≈ {won(monthlyTotalKrw(ps.pattern))}
          </span>
        </div>
        <Show
          when={ps.pattern.items.length > 0}
          fallback={<p class="muted">항목이 없습니다. 아래에서 추가하세요.</p>}
        >
          <For each={GROUPS}>
            {(group) => (
              <Show when={itemsIn(group).length > 0}>
                <div class="pgroup">
                  <h4>{group}</h4>
                  <For each={itemsIn(group)}>
                    {(item) => <PatternItemRow item={item} />}
                  </For>
                </div>
              </Show>
            )}
          </For>
        </Show>
        <div class="add-item">
          <select
            value={kindToAdd()}
            onChange={(e) => setKindToAdd(e.currentTarget.value)}
          >
            <For each={TEMPLATES}>
              {(t) => (
                <option value={t.kind}>
                  {t.group} · {t.label}
                </option>
              )}
            </For>
          </select>{" "}
          <button onClick={() => ps.addItem(kindToAdd())}>+ 항목 추가</button>
        </div>
      </div>
    </>
  );
}
