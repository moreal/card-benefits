import { createSignal, For, Show, snapshot } from "solid-js";

import { PatternItemRow } from "~/components/pattern/PatternItemRow";
import { SettingsPanel } from "~/components/pattern/SettingsPanel";
import { GROUPS, PRESETS, TEMPLATES } from "~/pattern/catalog";
import { won } from "~/pattern/format";
import { monthlyTotalKrw, templateOf } from "~/pattern/model";
import { shareUrl, usePattern } from "~/state/pattern";
import type { CardSummary } from "~/types";

/** Settings plus the grouped list of spend items and the "add item" control. */
export function PatternEditor(props: { cards: CardSummary[] }) {
  const ps = usePattern();
  const [kindToAdd, setKindToAdd] = createSignal(
    TEMPLATES[0]?.kind ?? "living",
  );
  const [copied, setCopied] = createSignal(false);
  let copiedTimer: ReturnType<typeof setTimeout> | undefined;
  const copyShare = async () => {
    const url = shareUrl(snapshot(ps.pattern));
    try {
      await navigator.clipboard.writeText(url);
    } catch {
      // clipboard may be unavailable (permissions, http): fall back to prompt
      window.prompt("이 링크를 복사하세요", url);
    }
    setCopied(true);
    clearTimeout(copiedTimer);
    copiedTimer = setTimeout(() => setCopied(false), 2000);
  };
  const itemsIn = (group: string) =>
    ps.pattern.items.filter((i) => templateOf(i).group === group);
  const firstPreset = PRESETS[0];
  return (
    <>
      <div class="pitems">
        <div class="pitems-head">
          <h3>내 월 지출</h3>
          <span class="total num">
            월 합계 ≈ <b>{won(monthlyTotalKrw(ps.pattern))}</b>
          </span>
          <button
            type="button"
            class="share-btn"
            title="지금 패턴(항목·금액·조건)을 URL로 복사합니다 — 링크를 연 사람은 같은 계산을 그대로 봅니다"
            onClick={() => void copyShare()}
          >
            {copied() ? "복사됨 ✓" : "패턴 공유"}
          </button>
        </div>
        <Show
          when={ps.pattern.items.length > 0}
          fallback={
            <div class="empty-state enter">
              <p>
                아직 소비 항목이 없습니다. 예시 패턴으로 시작하거나 항목을 하나
                추가해 보세요.
              </p>
              <div class="actions" style={{ "justify-content": "center" }}>
                <Show when={firstPreset}>
                  {(preset) => (
                    <button
                      class="primary"
                      onClick={() => ps.loadPreset(preset().id)}
                    >
                      {preset().name} 불러오기
                    </button>
                  )}
                </Show>
                <button onClick={() => ps.addItem(kindToAdd())}>
                  + 항목 추가
                </button>
              </div>
            </div>
          }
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
            aria-label="추가할 항목"
            onChange={(e) => setKindToAdd(e.currentTarget.value)}
          >
            <For each={TEMPLATES}>
              {(t) => (
                <option value={t.kind}>
                  {t.group} · {t.label}
                </option>
              )}
            </For>
          </select>
          <button onClick={() => ps.addItem(kindToAdd())}>+ 항목 추가</button>
        </div>
      </div>
      <SettingsPanel cards={props.cards} />
    </>
  );
}
