// Generates the data script that gives a seeded test team its OVR history:
// the import of the export in lib/season-templates/senior-test-div-2-ovr.ts,
// stored the way the import page stores one (components/app-provider.tsx,
// `importOvr`) — an import record, every row through the `import_ovr_rows`
// RPC, the exercise mappings, and each result tied to the import with the
// attempt it came from (decision 27). Run after the team seed, once, with
// `npm run db:sql -- -f supabase/data/<file>`, after `npm run db:backup`.
//
// Run `npm run data:team-ovr` after editing the template;
// team-ovr-sql.test.ts fails the suite if the checked-in file has drifted.
import { writeFileSync } from "node:fs";
import path from "node:path";
import { storageFileName, type ImportSummary, type OvrRow } from "../lib/ovr-import.ts";
import { seniorTestDiv2OvrImport, type OvrSeedImport } from "../lib/season-templates/senior-test-div-2-ovr.ts";
import { seniorTestDiv2202627, type TeamSeed } from "../lib/season-templates/senior-test-div-2-2026-27.ts";
import { dataDir, sqlText } from "./season-template-sql.mts";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;

function sqlUuid(value: string): string {
  if (!UUID.test(value)) throw new Error(`Not a uuid: ${value}`);
  return `'${value}'::uuid`;
}

function sqlNumber(value: number): string {
  if (!Number.isFinite(value)) throw new Error(`Not a number: ${value}`);
  return String(value);
}

/** The RPC's payload, as `ovrRowPayload` in components/app-provider.tsx sends it. */
const rowPayload = (row: OvrRow) => ({
  athlete_id: row.athleteId, sheet: row.sheet, side: row.side, row_key: row.rowKey, checksum: row.checksum, performed_on: row.performedOn, exercise: row.exercise,
  ovr_groups: row.groups, sport: row.sport, position: row.position, note: row.note, set_number: row.setNumber, rep_number: row.repNumber, sprint_number: row.sprintNumber, split_number: row.splitNumber,
  load_kg: row.loadKg, mean_velocity: row.meanVelocity, peak_velocity: row.peakVelocity, mean_power: row.meanPower, peak_power: row.peakPower, duration_s: row.durationS, ea_index: row.eaIndex, rom_cm: row.romCm, tpv_s: row.tpvS,
  target_type: row.targetType, target_min: row.targetMin, target_max: row.targetMax, jump_height_cm: row.jumpHeightCm, contact_time_s: row.contactTimeS, rsi: row.rsi, jump_type: row.jumpType,
  distance_m: row.distanceM, split_time_s: row.splitTimeS, total_time_s: row.totalTimeS, speed_kmh: row.speedKmh, in_beam_start: row.inBeamStart, trigger_start: row.triggerStart, extra: row.extra,
});

const values = (rows: string[]) => rows.map((row) => `    (${row})`).join(",\n");

export function teamOvrSql(seed: TeamSeed, ovr: OvrSeedImport, fileName: string): string {
  for (const value of [seed.teamName, ovr.fileName, fileName]) {
    if (/[\r\n]/.test(value)) throw new Error(`No line breaks in names: ${JSON.stringify(value)}`);
  }
  if (ovr.teamId !== seed.teamId) throw new Error("The import is for another team.");
  const team = sqlUuid(seed.teamId);
  const importId = sqlUuid(ovr.importId);
  const filePath = `${seed.teamId}/${ovr.importId}/${storageFileName(ovr.fileName)}`;
  const dates = [...new Set(ovr.rows.map((row) => row.performedOn))].sort();
  const summary: ImportSummary = {
    results: ovr.results.length, rowsAdded: 0, rowsChanged: 0, dates,
    createdTestDayIds: [], matches: ovr.matches, exportedAt: ovr.exportedAt,
  };
  const dayIds = seed.testDays.map((day) => sqlUuid(day.id));
  // One RPC call per test day, as the app sends rows in batches.
  const rowCalls = dates.map((date) => {
    const payload = JSON.stringify(ovr.rows.filter((row) => row.performedOn === date).map(rowPayload));
    return `  written := public.import_ovr_rows(${importId}, ${sqlText(payload)}::jsonb);
  added := added + (written ->> 'added')::integer;
  changed := changed + (written ->> 'changed')::integer;`;
  });
  const mappingRows = ovr.mappings.map((mapping) =>
    `${team}, ${sqlText(mapping.key)}, ${mapping.testKey ? sqlText(mapping.testKey) : "null"}, ${mapping.side ? sqlText(mapping.side) : "null"}, ${mapping.firstLeg ? sqlText(mapping.firstLeg) : "null"}`);
  const resultRows = ovr.results.map((result) =>
    `${sqlUuid(result.testDayId)}, ${sqlUuid(result.athleteId)}, ${sqlText(result.testKey)}, ${sqlText(result.side)}::public.result_side, ${sqlNumber(result.value)}, ${sqlText(JSON.stringify(result.details))}::jsonb`);

  return `-- ${fileName}
-- GENERATED FILE — do not edit by hand. The source is
-- lib/season-templates/senior-test-div-2-ovr.ts; run \`npm run data:team-ovr\` to regenerate.
--
-- A data script, not a migration (decision 23; see README.md here).
-- Gives ${seed.teamName} its test days as imported from OVR: the import of
-- ${ovr.fileName} (${ovr.rows.length} rows: every rep and split of
-- ${dates.join(", ")}), stored as the import page stores one — an import
-- record, the rows through public.import_ovr_rows, ${ovr.mappings.length} exercise mappings —
-- and the ${ovr.results.length} results the team seed wrote tied to the import, each with
-- the attempt it came from (decision 27). Every result is the best attempt
-- of the export, so the values do not change.
--
-- The file itself is not in Storage: the import's download will say it
-- couldn’t get the file.
--
-- Run after ${seed.teamName}'s seed (2026-27-senior-test-div-2.sql), once, after a
-- backup, from site/. Running it twice gives the same result: it does nothing
-- if the import exists.
--   npm run db:backup
--   npm run db:sql -- -f supabase/data/${fileName}

begin;

do $script$
declare
  author uuid;
  found integer;
  written jsonb;
  added integer := 0;
  changed integer := 0;
begin
  if not exists (select 1 from public.teams where id = ${team} and name = ${sqlText(seed.teamName)}) then
    raise exception 'Team % is not there; run its seed first.', ${sqlText(seed.teamName)};
  end if;

  if exists (select 1 from public.test_imports where id = ${importId}) then
    raise notice 'The OVR import for % exists already; nothing to do.', ${sqlText(seed.teamName)};
    return;
  end if;

  select count(*) into found from public.test_days where team_id = ${team} and id in (${dayIds.join(", ")});
  if found <> ${dayIds.length} then
    raise exception 'Expected the % seeded test days of %, found %.', ${dayIds.length}, ${sqlText(seed.teamName)}, found;
  end if;

  select membership.profile_id into author
  from public.team_memberships membership
  where membership.team_id = ${team} and membership.role = 'admin'
  order by membership.joined_at
  limit 1;

  if author is null then
    raise exception 'Team % has no admin to import as.', ${sqlText(seed.teamName)};
  end if;

  insert into public.test_imports (id, team_id, source, file_path, file_name, file_size, status, summary, uploaded_by)
  values (${importId}, ${team}, 'ovr', ${sqlText(filePath)}, ${sqlText(ovr.fileName)}, 0, 'uploaded', ${sqlText(JSON.stringify(summary))}::jsonb, author);

${rowCalls.join("\n\n")}

  if added <> ${ovr.rows.length} then
    raise exception 'Expected to add % OVR rows, added % (changed %).', ${ovr.rows.length}, added, changed;
  end if;

  insert into public.ovr_mappings (team_id, measure_key, test_key, side, first_leg)
  values
${values(mappingRows)}
  on conflict (team_id, measure_key) do update
    set test_key = excluded.test_key, side = excluded.side, first_leg = excluded.first_leg, updated_at = now();

  -- The seeded results, each tied to the import with its attempt. Only a
  -- result with exactly this value and no import yet is touched.
  update public.test_results result
  set import_id = ${importId}, details = attempt.details
  from (values
${values(resultRows)}
  ) as attempt (test_day_id, athlete_id, test_key, side, value, details)
  where result.test_day_id = attempt.test_day_id and result.athlete_id = attempt.athlete_id
    and result.test_key = attempt.test_key and result.side = attempt.side
    and result.value = attempt.value and result.import_id is null;

  get diagnostics found = row_count;
  if found <> ${ovr.results.length} then
    raise exception 'Expected to tie % results to the import, found %: the stored values are not the seed''s.', ${ovr.results.length}, found;
  end if;

  update public.test_imports
  set status = 'applied', applied_at = now(),
      summary = summary || jsonb_build_object('rowsAdded', added, 'rowsChanged', changed)
  where id = ${importId};
end
$script$;

commit;
`;
}

export const teamOvrScripts: { fileName: string; seed: TeamSeed; ovr: OvrSeedImport }[] = [
  { fileName: "2026-27-senior-test-div-2-ovr.sql", seed: seniorTestDiv2202627, ovr: seniorTestDiv2OvrImport },
];

if (process.argv[1] === import.meta.filename) {
  for (const { fileName, seed, ovr } of teamOvrScripts) {
    const target = path.join(dataDir, fileName);
    writeFileSync(target, teamOvrSql(seed, ovr, fileName));
    console.log(`Wrote ${path.relative(process.cwd(), target)}.`);
  }
}
