import { describe, expect, it } from "vitest";

import { formatMoney, statusLabel } from "./format";

describe("formatMoney", () => {
  it("renders won without decimals and with separators", () => {
    expect(formatMoney({ KRW: 14500 })).toBe("₩14,500");
    expect(formatMoney({ KRW: -16252 })).toBe("-₩16,252");
    expect(formatMoney({ KRW: 0 })).toBe("₩0");
  });
  it("renders dollars with two decimals", () => {
    expect(formatMoney({ USD: 200 })).toBe("$200.00");
    expect(formatMoney({ USD: 12.34 })).toBe("$12.34");
  });
  it("renders missing money as a dash", () => {
    expect(formatMoney(null)).toBe("—");
  });
});

describe("statusLabel", () => {
  it("maps engine statuses to UI labels", () => {
    expect(statusLabel("verified")).toBe("Verified");
    expect(statusLabel("unverified_provenance")).toBe("Draft");
    expect(statusLabel("assumption_based")).toBe("Assumption-based");
    expect(statusLabel(null)).toBe("Not compiled");
  });
});

describe("formatMoney points", () => {
  it("formats point programmes as whole units", () => {
    expect(formatMoney({ "POINTS:mysh": 5000 })).toBe("5,000P");
    expect(formatMoney({ "POINTS:kal-miles": 2000 })).toBe("2,000 마일");
  });
});
