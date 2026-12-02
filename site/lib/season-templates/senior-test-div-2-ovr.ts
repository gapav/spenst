import { exportedAt, legsOf, ovrMeasures, ovrRows, planImport, suggestMapping, type OvrExport, type OvrJump, type OvrMapping, type OvrRep, type OvrRow, type OvrSplit } from "../ovr-import";
import type { TestKey } from "../power-profile";
import type { AttemptDetails, Side, TestDay, TestResult } from "../types";
import { generator, seniorTestDiv2202627, uuidFactory, type SeedResult, type TeamSeed } from "./senior-test-div-2-2026-27.ts";

/**
 * Senior Test Div 2's test days as OVR Connect recorded them: the export the
 * coach would have downloaded after the autumn retest, with every rep, jump
 * and split of the three test days, and the import of it run through the
 * app's own code (`ovrMeasures`, `suggestMapping`, `legsOf`, `ovrRows`,
 * `planImport`). Every result the team seed wrote is the best attempt of the
 * export, so the import finds each value the same, and keeps its attempt
 * (decision 27).
 *
 * `scripts/team-ovr-sql.mts` turns the import into
 * `supabase/data/2026-27-senior-test-div-2-ovr.sql`, which stores the rows,
 * the mappings and the import record, and ties the results to them. Like the
 * seed, everything is deterministic.
 */

/** OVR's own name for each power test, and how the squad lifts it: fixed load, typical peak bar speed and power, range of motion. */
const VELOCITY: Record<string, { exercise: string; loadKg: number; peakVelocity: number; typicalW: number; romCm: number }> = {
  speed_squat: { exercise: "Speed Squat", loadKg: 80, peakVelocity: 1.42, typicalW: 1980, romCm: 58 },
  trap_bar_jump: { exercise: "Trap Bar Jump", loadKg: 60, peakVelocity: 2.3, typicalW: 3780, romCm: 48 },
  squat_jump: { exercise: "Squat Jump", loadKg: 40, peakVelocity: 2.6, typicalW: 2700, romCm: 45 },
  split_squat_jump: { exercise: "Split Squat Jump", loadKg: 20, peakVelocity: 2.25, typicalW: 1800, romCm: 40 },
  hang_clean: { exercise: "Hang Power Clean", loadKg: 60, peakVelocity: 2.12, typicalW: 2520, romCm: 92 },
  push_press: { exercise: "Push Press", loadKg: 50, peakVelocity: 1.85, typicalW: 1710, romCm: 46 },
  bench_throw: { exercise: "Bench Press", loadKg: 50, peakVelocity: 1.3, typicalW: 855, romCm: 38 },
};

/** 0–5–10 m off a 1 m run-in, as OVR names it (in yards), and the 505. */
export const SPRINT_EXERCISE = "1.09yd Lead-in + 5.47yd + 5.47yd";
export const COD_EXERCISE = "505";
/** The export the coach downloaded the day after the autumn retest. */
export const EXPORT_FILE_NAME = "exported_athlete_data_2026-10-07_09-14-52.xlsx";

const random = generator(0x0f2026);
/** Uniform in [-1, 1). */
const jitter = () => random() * 2 - 1;
/** Uniform in [low, high). */
const between = (low: number, high: number) => low + (high - low) * random();
const pick = (count: number) => Math.floor(random() * count);
const round = (value: number, places: number) => Math.round(value * 10 ** places) / 10 ** places;
const capitalised = (text: string) => text.charAt(0).toUpperCase() + text.slice(1);

interface Who { athlete: string; groups: string; date: string; sport: string; position: string; note: string; extra: Record<string, string> }

function velocityReps(who: Who, testKey: string, heightCm: number, best: Partial<Record<Side | "both", number>>): OvrRep[] {
  const spec = VELOCITY[testKey];
  const sided = testKey === "split_squat_jump";
  // Two-legged: two sets of three. One-legged: two sets of eight alternating reps, left foot first (reps 1, 3, 5, 7 left).
  const slots = sided
    ? [1, 2].flatMap((set) => Array.from({ length: 8 }, (_, i) => ({ set, rep: i + 1, side: (i % 2 === 0 ? "left" : "right") as Side | "both" })))
    : [1, 2].flatMap((set) => [1, 2, 3].map((rep) => ({ set, rep, side: "both" as Side | "both" })));
  const bestSlot = new Map<Side | "both", number>();
  for (const side of new Set(slots.map((slot) => slot.side))) {
    const own = slots.flatMap((slot, index) => (slot.side === side ? [index] : []));
    bestSlot.set(side, own[pick(own.length)]);
  }
  const romCm = spec.romCm * (heightCm / 188);
  return slots.flatMap(({ set, rep, side }, index): OvrRep[] => {
    const value = best[side];
    if (value === undefined) return [];
    const peakPower = bestSlot.get(side) === index ? value : Math.round(value * between(0.89, 0.985));
    const peakVelocity = round(spec.peakVelocity * Math.sqrt(peakPower / spec.typicalW) * (1 + 0.02 * jitter()), 2);
    const meanVelocity = round(peakVelocity * (0.57 + 0.03 * jitter()), 2);
    const rom = round(romCm + 2 * jitter(), 1);
    const durationS = round(rom / 100 / meanVelocity, 2);
    return [{
      ...who, exercise: spec.exercise, set, rep, loadKg: spec.loadKg,
      meanVelocity, peakVelocity, meanPower: Math.round(peakPower * (0.45 + 0.02 * jitter())), peakPower,
      durationS, eaIndex: round(16 + 4 * jitter(), 2), romCm: rom, tpvS: round(durationS * (0.58 + 0.04 * jitter()), 2),
      targetType: "Off", targetMin: null, targetMax: null,
    }];
  });
}

const split = (who: Who, exercise: string, sprint: number, splitNumber: number, distanceM: number | null, splitTime: number, totalTime: number, inBeamStart: boolean): OvrSplit => ({
  ...who, exercise, sprint, split: splitNumber, distanceM, splitTime: round(splitTime, 3), totalTime: round(totalTime, 3),
  speedKmh: distanceM === null ? null : round((distanceM / splitTime) * 3.6, 2), inBeamStart, triggerStart: false,
});

/** Three runs of 0–5–10 m; one of them gave both results, the others a few hundredths slower. */
function sprintRuns(who: Who, five: number, ten: number): OvrSplit[] {
  const fastest = pick(3);
  return [0, 1, 2].flatMap((run) => {
    const slower = run === fastest ? 0 : round(between(0.02, 0.07), 3);
    const t5 = round(five + slower * 0.5, 3);
    const t10 = round(ten + slower, 3);
    return [split(who, SPRINT_EXERCISE, run + 1, 1, 5, t5, t5, false), split(who, SPRINT_EXERCISE, run + 1, 2, 5, t10 - t5, t10, false)];
  });
}

/** Two 505s, one leg each way; the result is the faster. */
function codRuns(who: Who, best: number): OvrSplit[] {
  const fastest = pick(2);
  return [0, 1].map((run) => {
    const time = run === fastest ? best : round(best + between(0.02, 0.09), 3);
    return split(who, COD_EXERCISE, run + 1, 1, null, time, time, true);
  });
}

/** What OVR would have written for the seed's test days, athlete by athlete, as the export lists them. */
export function ovrExportFor(seed: TeamSeed): OvrExport {
  const data: OvrExport = { velocity: [], jump: [] as OvrJump[], sprint: [], skippedRows: 0 };
  for (const day of seed.testDays) {
    for (const athlete of seed.athletes) {
      const own = day.results.filter((result) => result.athleteId === athlete.id);
      if (!own.length) continue;
      const height = seed.measurements.find((row) => row.athleteId === athlete.id)?.heightCm ?? 188;
      const who: Who = { athlete: athlete.displayName, groups: seed.teamName, date: day.heldOn, sport: "Handball", position: capitalised(athlete.position), note: "", extra: {} };
      const value = (key: TestKey, side: SeedResult["side"] = "both") => own.find((result) => result.testKey === key && result.side === side)?.value;
      const five = value("sprint_5m"), ten = value("sprint_10m"), cod = value("cod_505");
      if (five !== undefined && ten !== undefined) data.sprint.push(...sprintRuns(who, five, ten));
      if (cod !== undefined) data.sprint.push(...codRuns(who, cod));
      for (const testKey of Object.keys(VELOCITY) as TestKey[]) {
        const best = testKey === "split_squat_jump" ? { left: value(testKey, "left"), right: value(testKey, "right") } : { both: value(testKey) };
        data.velocity.push(...velocityReps(who, testKey, height, Object.fromEntries(Object.entries(best).filter(([, v]) => v !== undefined))));
      }
    }
  }
  return data;
}

export interface OvrSeedImport {
  importId: string;
  teamId: string;
  fileName: string;
  /** `YYYY-MM-DD HH:MM`, as the import page reads it from the file name. */
  exportedAt: string;
  data: OvrExport;
  mappings: OvrMapping[];
  /** OVR name → athlete, remembered by the next import. */
  matches: Record<string, string>;
  rows: OvrRow[];
  results: { testDayId: string; athleteId: string; testKey: string; side: SeedResult["side"]; value: number; details: AttemptDetails }[];
}

/** The import of the export, as the import page would plan it against the seeded team. */
export function ovrImportFor(seed: TeamSeed, importId: string): OvrSeedImport {
  const data = ovrExportFor(seed);
  const mappings = ovrMeasures(data).map((measure) => suggestMapping(measure));
  const byKey = new Map(mappings.map((mapping) => [mapping.key, mapping]));
  const unmapped = mappings.filter((mapping) => !mapping.testKey);
  if (unmapped.length) throw new Error(`No test for ${unmapped.map((mapping) => mapping.key).join(", ")}`);
  const matches = Object.fromEntries(seed.athletes.map((athlete) => [athlete.displayName, athlete.id]));
  const matchMap = new Map<string, string | null>(Object.entries(matches));
  const legs = legsOf(data.velocity, byKey);
  const rows = ovrRows(data, matchMap, legs);

  const testDays: TestDay[] = seed.testDays.map((day) => ({ id: day.id, teamId: seed.teamId, heldOn: day.heldOn, title: day.title, notes: day.notes }));
  const stored: TestResult[] = seed.testDays.flatMap((day) => day.results.map((result, index) => ({
    id: `${day.id}-${index}`, testDayId: day.id, athleteId: result.athleteId, testKey: result.testKey, side: result.side === "both" ? null : result.side, value: result.value,
  })));
  const plan = planImport({ data, mappings: byKey, matches: matchMap, teamId: seed.teamId, testDays, results: stored });
  if (plan.unmatchedRows) throw new Error(`${plan.unmatchedRows} rows have no athlete`);

  const results = plan.dates.flatMap((entry) => entry.results.map((planned) => {
    if (planned.status !== "same") throw new Error(`${planned.date} ${planned.athleteId} ${planned.testKey}: the export gives ${planned.value}, the seed ${planned.existing}`);
    if (!planned.details) throw new Error(`${planned.date} ${planned.athleteId} ${planned.testKey}: no attempt gives the value`);
    return { testDayId: entry.testDayId!, athleteId: planned.athleteId, testKey: planned.testKey, side: planned.side ?? "both" as const, value: planned.value, details: planned.details };
  }));
  if (results.length !== stored.length) throw new Error(`The export reads ${results.length} results; the seed has ${stored.length}`);

  const when = exportedAt(EXPORT_FILE_NAME)!;
  return { importId, teamId: seed.teamId, fileName: EXPORT_FILE_NAME, exportedAt: `${when.date} ${when.time}`, data, mappings, matches, rows, results };
}

export const seniorTestDiv2OvrImport = ovrImportFor(seniorTestDiv2202627, uuidFactory(0x0f2027)());
