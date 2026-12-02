import { describe, expect, it } from "vitest";
import { detailsForResults, testAttempts } from "../ovr-data";
import { TESTS } from "../power-profile";
import { seniorTestDiv2202627 as seed } from "./senior-test-div-2-2026-27";
import { seniorTestDiv2OvrImport as ovr } from "./senior-test-div-2-ovr";

const seeded = seed.testDays.flatMap((day) => day.results.map((result) => ({ ...result, date: day.heldOn, testDayId: day.id })));
const mappingFor = (key: string) => ovr.mappings.find((mapping) => mapping.key === key) ?? null;

describe("Senior Test Div 2's OVR export", () => {
  it("maps every exercise to a test of the team's battery", () => {
    for (const mapping of ovr.mappings) expect(mapping.testKey).not.toBeNull();
    expect(new Set(ovr.mappings.map((mapping) => mapping.testKey))).toEqual(new Set(seeded.map((result) => result.testKey)));
  });

  it("reads back every seeded result, unchanged, with the attempt it came from", () => {
    expect(ovr.results).toHaveLength(seeded.length);
    for (const result of seeded) {
      const read = ovr.results.find((entry) => entry.testDayId === result.testDayId && entry.athleteId === result.athleteId && entry.testKey === result.testKey && entry.side === result.side);
      expect(read?.value).toBe(result.value);
      expect(read?.details.attempts).toBeGreaterThan(1);
    }
  });

  it("makes each result the one best attempt, the way the test day scores it", () => {
    const details = detailsForResults(seeded.map((result) => ({ ...result, side: result.side === "both" ? null : result.side })), ovr.rows, mappingFor);
    expect(details.every(Boolean)).toBe(true);
    for (const day of seed.testDays) {
      for (const athlete of seed.athletes) {
        const rows = ovr.rows.filter((row) => row.athleteId === athlete.id && row.performedOn === day.heldOn);
        for (const result of day.results.filter((entry) => entry.athleteId === athlete.id)) {
          const { attempts } = testAttempts(rows, result.testKey, mappingFor);
          const own = attempts.filter((attempt) => (attempt.side ?? "both") === result.side);
          const scored = own.map((attempt) => (attempt.values.peakPower ?? attempt.values.time) as number);
          const lower = TESTS[result.testKey].direction === "lower";
          expect(lower ? Math.min(...scored) : Math.max(...scored)).toBe(result.value);
          expect(scored.filter((value) => value === result.value)).toHaveLength(1);
        }
      }
    }
  });

  it("runs the split squat jump as alternating sets of eight, left foot first", () => {
    const reps = ovr.rows.filter((row) => row.exercise === "Split Squat Jump" && row.setNumber === 1 && row.athleteId === seed.athletes[0].id && row.performedOn === seed.testDays[1].heldOn);
    expect(reps.map((row) => row.side)).toEqual(["left", "right", "left", "right", "left", "right", "left", "right"]);
  });

  it("keeps no row for an athlete who missed a test day", () => {
    const missed = seed.athletes.filter((athlete) => !seed.testDays[2].results.some((result) => result.athleteId === athlete.id));
    expect(missed.length).toBeGreaterThan(0);
    for (const athlete of missed) expect(ovr.rows.some((row) => row.athleteId === athlete.id && row.performedOn === seed.testDays[2].heldOn)).toBe(false);
  });
});
