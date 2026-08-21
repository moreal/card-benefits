import { For, Show } from "solid-js";

import { CARD_META, cardColor, cardShort } from "~/pattern/catalog";
import { usePattern } from "~/state/pattern";
import type { CardSummary } from "~/types";

/** Horizon, fee mode, quotes, valuation assumptions, and the cards to compare. */
export function SettingsPanel(props: { cards: CardSummary[] }) {
  const ps = usePattern();
  const s = () => ps.pattern.settings;
  const number = (e: Event) =>
    Number((e.currentTarget as HTMLInputElement).value);
  const toggleCard = (id: string, on: boolean) => {
    const chosen = new Set(s().cards);
    if (on) chosen.add(id);
    else chosen.delete(id);
    // keep catalog order
    ps.updateSettings({
      cards: props.cards.map((c) => c.card_id).filter((c) => chosen.has(c)),
    });
  };
  return (
    <details class="card settings">
      <summary>
        <b>조건</b>{" "}
        <span class="sum">
          카드 {s().cards.length}장 · {s().months}개월 · 연회비{" "}
          {s().feeMode === "acquisition" ? "신규 발급 기준" : "보유 중(매몰)"} ·
          $1={s().fxRate.toLocaleString("ko-KR")}원 · 1마일={s().mileValue}원 ·
          1M포인트={s().mpointValue}원 · 기준유가 ℓ당{" "}
          {s().fuelPrice.toLocaleString("ko-KR")}원
        </span>
      </summary>
      <div class="settings-grid">
        <label>
          분석 기간
          <span>
            <input
              type="number"
              min="1"
              max="36"
              value={s().months}
              onChange={(e) =>
                ps.updateSettings({
                  months: Math.min(
                    36,
                    Math.max(1, Math.floor(number(e) || 12)),
                  ),
                })
              }
            />{" "}
            개월
          </span>
        </label>
        <label>
          시작 월
          <span>
            <input
              type="month"
              value={s().startMonth}
              onChange={(e) => {
                const v = e.currentTarget.value;
                if (/^\d{4}-\d{2}$/.test(v))
                  ps.updateSettings({ startMonth: v });
              }}
            />
          </span>
        </label>
        <label>
          연회비
          <span>
            <select
              value={s().feeMode}
              onChange={(e) =>
                ps.updateSettings({
                  feeMode:
                    e.currentTarget.value === "existing_portfolio"
                      ? "existing_portfolio"
                      : "acquisition",
                })
              }
            >
              <option value="acquisition">신규 발급 (연회비를 비용으로)</option>
              <option value="existing_portfolio">
                이미 보유 (연회비 매몰)
              </option>
            </select>
          </span>
        </label>
        <label>
          환율 USD→KRW
          <span>
            <input
              type="number"
              min="1"
              step="10"
              value={s().fxRate}
              onChange={(e) =>
                ps.updateSettings({ fxRate: Math.max(1, number(e) || 1350) })
              }
            />{" "}
            원
          </span>
        </label>
        <label>
          대한항공 1마일 가치
          <span>
            <input
              type="number"
              min="0"
              step="1"
              data-set="mile"
              value={s().mileValue}
              onChange={(e) =>
                ps.updateSettings({ mileValue: Math.max(0, number(e) || 0) })
              }
            />{" "}
            원 <span class="muted">(Air One 가정)</span>
          </span>
        </label>
        <label>
          주유 기준유가 (ℓ당)
          <span>
            <input
              type="number"
              min="1"
              step="50"
              data-set="fuel"
              value={s().fuelPrice}
              onChange={(e) =>
                ps.updateSettings({ fuelPrice: Math.max(1, number(e) || 1700) })
              }
            />{" "}
            원 <span class="muted">(Hi-Point 60P/ℓ 가정)</span>
          </span>
        </label>
        <label>
          M포인트 1점 가치
          <span>
            <input
              type="number"
              min="0"
              step="0.1"
              data-set="mpoint"
              value={s().mpointValue}
              onChange={(e) =>
                ps.updateSettings({ mpointValue: Math.max(0, number(e) || 0) })
              }
            />{" "}
            원 <span class="muted">(ZERO 포인트형 가정)</span>
          </span>
        </label>
      </div>
      <div class="cardpicks">
        <For each={props.cards}>
          {(c) => (
            <label class="cardpick">
              <input
                type="checkbox"
                checked={s().cards.includes(c.card_id)}
                onChange={(e) => toggleCard(c.card_id, e.currentTarget.checked)}
              />{" "}
              <i class="swatch" style={{ background: cardColor(c.card_id) }} />
              {cardShort(c.card_id, c.display_name)}{" "}
              <span
                class={[
                  "badge",
                  {
                    verified: c.verification_status === "verified",
                    assumption: c.verification_status !== "verified",
                  },
                ]}
              >
                {c.verification_status === "verified" ? "검증됨" : "가정 포함"}
              </span>
              <Show when={CARD_META[c.card_id]?.discontinued}>
                <span
                  class="badge discontinued"
                  title="신규발급 중단 — 보유자 비교용"
                >
                  발급 중단
                </span>
              </Show>
            </label>
          )}
        </For>
      </div>
    </details>
  );
}
