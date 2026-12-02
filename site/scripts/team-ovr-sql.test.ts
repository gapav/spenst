import { readFileSync } from "node:fs";
import path from "node:path";
import { describe, expect, it } from "vitest";
import { seniorTestDiv2202627 as seed } from "../lib/season-templates/senior-test-div-2-2026-27";
import { seniorTestDiv2OvrImport as ovr } from "../lib/season-templates/senior-test-div-2-ovr";
import { dataDir } from "./season-template-sql.mts";
import { teamOvrSql, teamOvrScripts } from "./team-ovr-sql.mts";

describe("teamOvrSql", () => {
  const sql = teamOvrSql(seed, ovr, "ovr.sql");

  it("runs in one transaction and does nothing when the import exists", () => {
    expect(sql).toMatch(/^begin;$/m);
    expect(sql).toMatch(/^commit;$/m);
    expect(sql).toContain("exists already; nothing to do.");
  });

  it("stores the rows through the import RPC, one call per test day", () => {
    expect(sql.match(/public\.import_ovr_rows\(/g)).toHaveLength(seed.testDays.length);
  });

  it("ties every seeded result to the import, and deletes nothing", () => {
    expect(sql.match(/::public\.result_side/g)).toHaveLength(seed.testDays.reduce((sum, day) => sum + day.results.length, 0));
    expect(sql).not.toMatch(/^\s*(delete|truncate)\b/im);
  });

  it("refuses an import for another team", () => {
    expect(() => teamOvrSql({ ...seed, teamId: "00000000-0000-4000-8000-000000000000" }, ovr, "ovr.sql")).toThrow();
  });
});

describe("checked-in team OVR scripts", () => {
  it.each(teamOvrScripts)("$fileName matches its template", ({ fileName, seed: template, ovr: imported }) => {
    expect(readFileSync(path.join(dataDir, fileName), "utf8")).toBe(teamOvrSql(template, imported, fileName));
  });
});
