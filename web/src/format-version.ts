/** Shape of `GET /version` from the API. Mirrors ARCHITECTURE.md §48. */
export interface VersionInfo {
  engine_version: string;
  surface_dsl_version: number;
  core_semantics_version: number;
  compiler_version: string;
}

export function formatVersion(v: VersionInfo): string {
  return `engine ${v.engine_version} · surface DSL v${v.surface_dsl_version} · core semantics v${v.core_semantics_version}`;
}

export { escapeHtml } from "./format";
