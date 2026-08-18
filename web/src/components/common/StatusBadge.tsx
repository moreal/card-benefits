import { statusLabel } from "~/format";

/** Verification badge shared by the card list, card detail, and comparisons. */
export function StatusBadge(props: {
  status: string | null | undefined;
  sourceStatus?: string;
  needsAssumptions?: boolean;
}) {
  const kind = () => {
    if (props.sourceStatus === "outdated_or_missing_source") return "outdated";
    if (props.needsAssumptions) return "needs";
    if (props.status === "verified") return "verified";
    if (props.status === "assumption_based") return "assumption";
    return "draft";
  };
  const text = () => {
    switch (kind()) {
      case "outdated":
        return "Outdated source";
      case "needs":
        return "Needs assumptions";
      default:
        return statusLabel(props.status);
    }
  };
  return (
    <span
      class={[
        "badge",
        {
          verified: kind() === "verified",
          assumption: kind() === "assumption" || kind() === "needs",
          draft: kind() === "draft" || kind() === "outdated",
        },
      ]}
    >
      {text()}
    </span>
  );
}
