import { Errored, For, Loading } from "solid-js";

import { Link } from "~/components/common/Link";
import { formatVersion } from "~/format-version";
import { useEngine } from "~/state/engine";

const NAV: { href: string; label: string }[] = [
  { href: "/pattern", label: "소비 패턴" },
  { href: "/cards", label: "카드" },
  { href: "/scenario", label: "시나리오" },
  { href: "/compare", label: "비교" },
  { href: "/range", label: "구간 탐색" },
  { href: "/strategy", label: "전략" },
];

export function Header() {
  const engine = useEngine();
  return (
    <header>
      <h1>Card Benefit Analysis</h1>
      <nav>
        <For each={NAV}>
          {(n) => (
            <Link href={n.href} exact={n.href !== "/cards"}>
              {n.label}
            </Link>
          )}
        </For>
      </nav>
      <span class="version">
        <Errored fallback={<>engine unavailable — start card-api</>}>
          <Loading fallback={<>…</>}>{formatVersion(engine.version())}</Loading>
        </Errored>
      </span>
    </header>
  );
}
