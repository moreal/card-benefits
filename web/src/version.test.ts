import { describe, expect, it } from "vitest";

import { formatVersion } from "./format-version";

describe("formatVersion", () => {
  it("renders all version components", () => {
    expect(
      formatVersion({
        engine_version: "0.1.0",
        surface_dsl_version: 1,
        core_semantics_version: 1,
        compiler_version: "0.1.0",
      }),
    ).toBe("engine 0.1.0 · surface DSL v1 · core semantics v1");
  });
});
