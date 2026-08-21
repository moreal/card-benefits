import { createMemo, For, Show } from "solid-js";

import { cardColor, cardShort } from "~/pattern/catalog";
import { won } from "~/pattern/format";
import { itemLabel } from "~/pattern/model";
import { usePattern } from "~/state/pattern";
import type { PortfolioOptionResult, PortfolioResult } from "~/types";

export interface PortfolioSnapshot {
  result: PortfolioResult;
  months: number;
  signature: string;
}

export type PortfolioState =
  | { status: "idle" }
  | { status: "busy"; previous: PortfolioSnapshot | null }
  | { status: "done"; snapshot: PortfolioSnapshot }
  | { status: "stale"; snapshot: PortfolioSnapshot }
  | { status: "error"; message: string; previous: PortfolioSnapshot | null };

function amount(m: Record<string, number>): number {
  return Object.values(m)[0] ?? 0;
}

/** "카드 2장 조합": explicit search over pairs + per-item routing. */
export function Portfolio(props: { state: PortfolioState; onRun: () => void }) {
  const ps = usePattern();
  const busy = () => props.state.status === "busy";
  const snapshot = (): PortfolioSnapshot | null => {
    const s = props.state;
    if (s.status === "done" || s.status === "stale") return s.snapshot;
    if (s.status === "busy" || s.status === "error") return s.previous;
    return null;
  };
  const stale = () => props.state.status === "stale";
  const errored = () =>
    props.state.status === "error" ? props.state.message : null;
  const perMonth = (n: number, months: number) =>
    Math.round(n / Math.max(1, months));
  const label = (demandId: string) => {
    const item = ps.pattern.items.find((i) => i.id === demandId);
    return item ? itemLabel(item, ps.pattern.items) : demandId;
  };
  const routedTo = (o: PortfolioOptionResult, cardId: string) =>
    o.assignment.filter((a) => a.card_id === cardId).map((a) => a.demand);
  const better = createMemo(() => {
    const snap = snapshot();
    return snap ? amount(snap.result.improvement) > 0 : false;
  });
  return (
    <div class="portfolio">
      <h3>카드를 2장으로 나누면 더 이득일까?</h3>
      <p class="muted portfolio-lede">
        항목별로 어느 카드로 결제할지 나눠 보며 가장 유리한 2장 조합을 찾습니다.
        나눠 쓰면 각 카드의 전월 실적도 같이 줄어드는 효과까지 그대로
        계산합니다.
      </p>
      <div class="portfolio-run">
        <button
          class="primary"
          disabled={busy() || ps.pattern.items.every((i) => !i.enabled)}
          onClick={() => props.onRun()}
        >
          {busy() ? "조합 탐색 중… (십수 초 걸릴 수 있어요)" : "조합 찾기"}
        </button>
        <Show when={stale()}>
          <span class="stale-note">
            패턴이 바뀌었어요 — 아래 결과는 이전 패턴 기준입니다.
          </span>
        </Show>
        <Show when={errored()}>
          {(msg) => <span class="stale-note">{msg()}</span>}
        </Show>
      </div>
      <Show when={snapshot()}>
        {(snap) => {
          const r = () => snap().result;
          const months = () => snap().months;
          const monthlyGain = () => perMonth(amount(r().improvement), months());
          return (
            <div class={`portfolio-result${stale() ? " stale" : ""}`}>
              <Show
                when={better()}
                fallback={
                  <p class="portfolio-verdict">
                    이 패턴에서는 <strong>1장이 낫습니다</strong> — 어떤 2장
                    조합도 1위 카드(
                    {cardShort(r().single_best.cards[0]?.card_id ?? "")})를
                    이기지 못했어요. 두 번째 카드의 연회비와 실적 분산이 더
                    큽니다.
                  </p>
                }
              >
                <p class="portfolio-verdict">
                  <For each={r().best.cards}>
                    {(c, i) => (
                      <>
                        <Show when={i() > 0}> + </Show>
                        <span class="portfolio-chip">
                          <i
                            class="swatch"
                            style={{ background: cardColor(c.card_id) }}
                          />
                          {cardShort(c.card_id)}
                        </span>
                      </>
                    )}
                  </For>{" "}
                  조합이 1장 최고보다{" "}
                  <strong>월 {won(monthlyGain(), { sign: true })}</strong> 더
                  이득입니다 ({months()}개월{" "}
                  {won(amount(r().improvement), { sign: true })}).
                </p>
              </Show>
              <div class="portfolio-split">
                <For each={r().best.cards}>
                  {(c) => (
                    <div class="portfolio-card">
                      <div class="portfolio-card-head">
                        <i
                          class="swatch"
                          style={{ background: cardColor(c.card_id) }}
                        />
                        <strong>{cardShort(c.card_id)}</strong>
                        <span class="num">
                          월 {won(perMonth(amount(c.net_value), months()))}
                        </span>
                      </div>
                      <ul class="portfolio-items">
                        <For each={routedTo(r().best, c.card_id)}>
                          {(d) => <li>{label(d)}</li>}
                        </For>
                        <Show when={routedTo(r().best, c.card_id).length === 0}>
                          <li class="muted">
                            결제 없음 (연회비만 부담하는 조합)
                          </li>
                        </Show>
                      </ul>
                    </div>
                  )}
                </For>
              </div>
              <p class="muted portfolio-note">
                탐색 범위: 1장 성적 상위 카드끼리의 조합 ·{" "}
                {r().best.exhaustive
                  ? "이 조합의 모든 항목 배분을 전수 계산"
                  : "항목 배분은 탐욕 탐색(국소 최적일 수 있음)"}{" "}
                · 조합 {r().pairs_evaluated}개, 부분 패턴 {r().evaluations}회
                평가 · 연회비·해외수수료 차감 후 기준.
              </p>
            </div>
          );
        }}
      </Show>
    </div>
  );
}
