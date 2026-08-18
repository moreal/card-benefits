import { useHref, useLocation } from "@solidjs/router";
import type { ParentProps } from "solid-js";

/**
 * Router-aware anchor: resolves `href` through the active history (so hash
 * routing renders `#/path`) and marks the link active on its own path.
 */
export function Link(
  props: ParentProps<{ href: string; class?: string; exact?: boolean }>,
) {
  const href = useHref(() => props.href);
  const location = useLocation();
  const active = () =>
    props.exact === false
      ? location.pathname.startsWith(props.href)
      : location.pathname === props.href;
  return (
    <a
      href={href()}
      class={[props.class, { active: active() }]}
      aria-current={active() ? "page" : undefined}
    >
      {props.children}
    </a>
  );
}
