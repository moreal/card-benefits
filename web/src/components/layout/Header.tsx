import { For } from "solid-js";

import { Link } from "~/components/common/Link";

const PRIMARY = { href: "/pattern", label: "소비 패턴" };
/** Technical pages: the engine's projections for people checking the maths. */
const TOOLS: { href: string; label: string }[] = [
  { href: "/cards", label: "카드" },
  { href: "/scenario", label: "시나리오" },
  { href: "/compare", label: "비교" },
  { href: "/range", label: "구간 탐색" },
  { href: "/strategy", label: "전략" },
];

export function Header() {
  return (
    <>
      <a class="skip-link" href="#content">
        본문으로 건너뛰기
      </a>
      <header class="site-header">
        <h1>
          <span class="mark" aria-hidden="true" />
          Card Benefit Analysis
        </h1>
        <nav class="site-nav" aria-label="주요 메뉴">
          <Link href={PRIMARY.href}>{PRIMARY.label}</Link>
          <span class="nav-sep" aria-hidden="true" />
          <span class="nav-group-label">도구</span>
          <For each={TOOLS}>
            {(n) => (
              <Link href={n.href} exact={n.href !== "/cards"}>
                {n.label}
              </Link>
            )}
          </For>
        </nav>
      </header>
    </>
  );
}
