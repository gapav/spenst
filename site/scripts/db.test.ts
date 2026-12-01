// @vitest-environment node
//
// The pure parts of scripts/db.sh (npm run db:*), which never touch a
// database: the push plan is a function of the versions on disk and in the
// project's history. Mirrors Grep's site/scripts/migrate-tooling.test.ts.
import { execFileSync } from "node:child_process";
import { mkdtempSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { describe, expect, it } from "vitest";

const script = path.join(import.meta.dirname, "db.sh");
const suite = path.join(import.meta.dirname, "../supabase/tests/rls.test.sql");

function plan(local: string[], remote: string[], tables: number) {
  const out = execFileSync("bash", ["-c", 'source "$1"; plan "$2" "$3" "$4" && rc=0 || rc=$?; echo "rc=$rc"', "_", script, local.join("\n"), remote.join("\n"), String(tables)], { encoding: "utf8" });
  const lines = out.trim().split("\n").filter(Boolean);
  const rc = Number(lines.pop()!.replace("rc=", ""));
  return { rc, lines };
}

describe("plan", () => {
  const disk = ["202610070001", "202610070002", "202610070004"];

  it("has nothing pending when the history matches the files", () => {
    expect(plan(disk, disk, 20)).toEqual({ rc: 0, lines: [] });
  });

  it("lists a file newer than the newest applied one as pending", () => {
    expect(plan([...disk, "202611130001"], disk, 20)).toEqual({ rc: 0, lines: ["PENDING 202611130001"] });
  });

  it("builds an empty project from every file", () => {
    expect(plan(disk, [], 0)).toEqual({ rc: 0, lines: disk.map((v) => `PENDING ${v}`) });
  });

  it("refuses when the history is empty but public has tables (pasted by hand: baseline first)", () => {
    expect(plan(disk, [], 20).rc).toBe(10);
  });

  it("refuses a file older than the newest applied one", () => {
    expect(plan(disk, ["202610070001", "202610070004"], 20)).toEqual({ rc: 11, lines: ["OUT_OF_ORDER 202610070002"] });
  });

  it("refuses when the project has a version this checkout lacks", () => {
    expect(plan(disk, [...disk, "202612010001"], 20)).toEqual({ rc: 12, lines: ["MISSING_LOCAL 202612010001"] });
  });
});

describe("local_versions", () => {
  it("reads the version off every migration file, oldest first", () => {
    const out = execFileSync("bash", ["-c", 'source "$1"; local_versions', "_", script], { encoding: "utf8" }).trim().split("\n");
    expect(out[0]).toBe("202610070001");
    expect(out).toEqual([...out].sort());
  });
});

describe("rolls_back (db:test refuses a file that would leave anything behind)", () => {
  const check = (sql: string) => {
    const dir = mkdtempSync(path.join(tmpdir(), "db-test-"));
    const file = path.join(dir, "suite.sql");
    writeFileSync(file, sql);
    return Number(execFileSync("bash", ["-c", 'source "$1"; rolls_back "$2" && echo 0 || echo 1', "_", script, file], { encoding: "utf8" }).trim());
  };

  it("accepts begin … rollback, with comments and plpgsql `end;` in between", () => {
    expect(check("-- header\nbegin;\nselect 1;\ndo $$ begin perform 1;\nend;\n$$;\n\nROLLBACK; -- done\n")).toBe(0);
  });

  it("refuses a file that does not end in rollback", () => {
    expect(check("begin;\nselect 1;\n")).toBe(1);
    expect(check("begin;\nselect 1;\nrollback;\nselect 2;\n")).toBe(1);
  });

  it("refuses a file that does not begin a transaction", () => {
    expect(check("select 1;\nrollback;\n")).toBe(1);
  });

  it("refuses a file that commits on the way", () => {
    expect(check("begin;\ninsert into t values (1);\ncommit;\nbegin;\nrollback;\n")).toBe(1);
    expect(check("begin;\nselect 1; end transaction;\nrollback;\n")).toBe(1);
  });

  it("refuses psql meta-commands", () => {
    expect(check("begin;\n\\! rm -rf /\nrollback;\n")).toBe(1);
  });

  it("accepts the checked-in RLS suite", () => {
    expect(execFileSync("bash", ["-c", 'source "$1"; rolls_back "$2" && echo ok', "_", script, suite], { encoding: "utf8" }).trim()).toBe("ok");
  });
});

describe("tap_verdict", () => {
  const verdict = (tap: string) => {
    const out = execFileSync("bash", ["-c", 'source "$1"; tap_verdict <<<"$2" && echo PASS || echo FAIL', "_", script, tap], { encoding: "utf8" }).trim().split("\n");
    return { summary: out[0], result: out[1] };
  };

  it("passes when every test is ok", () => {
    expect(verdict("ok 1 - a\nok 2 - b\n1..2")).toEqual({ summary: "2 tests, 0 failed, 0 todo.", result: "PASS" });
  });

  it("fails on a not ok", () => {
    expect(verdict("ok 1 - a\nnot ok 2 - b\n# Failed test 2\n1..2\n# Looks like you failed 1 test of 2")).toEqual({ summary: "2 tests, 1 failed, 0 todo.", result: "FAIL" });
  });

  it("does not fail on a not ok marked TODO", () => {
    expect(verdict("ok 1 - a\nnot ok 2 - b # TODO #29\n1..2")).toEqual({ summary: "2 tests, 0 failed, 1 todo.", result: "PASS" });
  });

  it("fails when no test ran, or the plan does not match", () => {
    expect(verdict("").result).toBe("FAIL");
    expect(verdict("ok 1 - a\n# Looks like you planned 2 tests but ran 1").result).toBe("FAIL");
  });
});

// The suite runs only against a database (npm run db:test), so these catch
// the commonest drift offline: a table a migration created that the suite does
// not list, or a listed table with a command no case exercises.
describe("the RLS suite covers every table", () => {
  const sql = readFileSync(suite, "utf8");
  const migrations = readdirSync(path.join(import.meta.dirname, "../supabase/migrations"))
    .filter((f) => f.endsWith(".sql"))
    .map((f) => readFileSync(path.join(import.meta.dirname, "../supabase/migrations", f), "utf8"))
    .join("\n");
  const created = [...migrations.matchAll(/create table (?:if not exists )?public\.(\w+)/g)].map((m) => m[1]).sort();
  const listBlock = sql.match(/insert into rls_test\.tables values([\s\S]*?);/)![1];
  const listed = [...listBlock.matchAll(/\('(\w+)'\)/g)].map((m) => m[1]).sort();

  it("lists exactly the tables the migrations create", () => {
    expect(listed).toEqual(created);
  });

  it.each(created)("has a select, insert, update and delete case for %s", (table) => {
    expect(sql).toContain(`rls_test.rows('${table}'`);
    for (const command of ["insert", "update", "delete"]) {
      expect(sql).toContain(`rls_test.try('${table}', '${command}'`);
    }
  });
});
