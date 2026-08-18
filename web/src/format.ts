import type { Money } from "./types";

/** `{KRW: 14500}` → "₩14,500"; `{USD: 12.34}` → "$12.34". Negative amounts keep the sign in front. */
export function formatMoney(m: Money | null | undefined): string {
  if (!m) return "—";
  const [currency, amount] = Object.entries(m)[0] ?? ["KRW", 0];
  if (currency.startsWith("POINTS:")) {
    // Point programmes are whole units: "5,000P", "2,000 마일".
    const suffix = currency === "POINTS:kal-miles" ? " 마일" : "P";
    return `${amount < 0 ? "-" : ""}${Math.abs(amount).toLocaleString("en-US")}${suffix}`;
  }
  const symbol =
    currency === "KRW" ? "₩" : currency === "USD" ? "$" : `${currency} `;
  const abs = Math.abs(amount);
  const digits = currency === "KRW" ? 0 : 2;
  const body = abs.toLocaleString("en-US", {
    minimumFractionDigits: digits,
    maximumFractionDigits: digits,
  });
  return `${amount < 0 ? "-" : ""}${symbol}${body}`;
}

export function moneyAmount(m: Money | null | undefined): number {
  if (!m) return 0;
  return Object.values(m)[0] ?? 0;
}

export function krw(n: number): Money {
  return { KRW: Math.round(n) };
}

export function statusLabel(status: string | null | undefined): string {
  switch (status) {
    case "verified":
      return "Verified";
    case "assumption_based":
      return "Assumption-based";
    case "unverified_provenance":
      return "Draft";
    default:
      return status ?? "Not compiled";
  }
}

export function escapeHtml(s: unknown): string {
  return String(s).replace(
    /[&<>"']/g,
    (c) =>
      ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[
        c
      ] ?? c,
  );
}
