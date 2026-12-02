-- Röskr: the row level security suite (issue #10, decisions 28 and 31).
--
-- Postgres is Röskr's only security boundary: the browser talks to PostgREST,
-- and RLS and grants decide what anyone sees. This file proves it for every
-- table in `public` and every RPC, as eight actors, and is the gate before a
-- real athlete signs in (decision 28).
--
-- Run it with `npm run db:test` from site/ (scripts/db.sh, decision 21). It
-- is one transaction that ends in `rollback`: the fixture users, teams and
-- rows below, the pgTAP extension and the `rls_test` schema all disappear
-- afterwards. `db:test` refuses a file that does not begin with `begin;` and
-- end with `rollback;`, and fails on any `not ok` that is not a `# TODO`.
--
-- The shape is Grep's (~/code/plannr/site/supabase/tests/rls.test.sql): one
-- transaction, pgTAP, fixture users inserted into auth.users, and each actor
-- played with `role authenticated` plus `request.jwt.claims`. Grep's file
-- could not be read where this was written, so the fixture ids here are
-- Röskr's own, in the same style.
--
-- How to add cases (every migration that adds a table, a policy or an RPC):
--   * a new table goes into `rls_test.tables` below, or the first test fails;
--   * every table needs a select (`rls_test.rows`) and an insert, update and
--     delete (`rls_test.try`) somewhere, or the coverage test at the end fails;
--   * `rls_test.try` runs a statement as the current actor and undoes it,
--     returning the rows it touched ('1', '0') or 'denied' (insufficient
--     privilege: a missing grant or a failed `with check`), or
--     '<sqlstate>: <message>' for any other error;
--   * a hole you cannot fix in the same change: wrap its test in
--     `todo_start('#issue …')` / `todo_end()` and file the issue.

begin;

set local client_min_messages = warning;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select no_plan();

-- ---------------------------------------------------------------------------
-- Helpers (rolled back with everything else)

create schema rls_test;
grant usage on schema rls_test to authenticated;

-- Every table in public. A table missing here fails the first test.
create table rls_test.tables (table_name text primary key);
insert into rls_test.tables values
  ('profiles'), ('teams'), ('team_memberships'), ('athletes'), ('team_athletes'),
  ('athlete_measurements'), ('test_days'), ('test_results'),
  ('seasons'), ('periods'), ('week_notes'), ('exercises'), ('sessions'),
  ('workouts'), ('set_logs'),
  ('test_imports'), ('ovr_mappings'), ('ovr_rows'),
  ('test_batteries'), ('matches');

-- Which table and command each assertion exercised.
create table rls_test.coverage (table_name text not null, command text not null check (command in ('select', 'insert', 'update', 'delete')));

-- Fixture ids by name, so the assertions read `rls_test.id('athlete_1')`.
create table rls_test.ids (name text primary key, id uuid not null);

grant select on rls_test.tables to authenticated;
grant select, insert on rls_test.ids to authenticated;
grant insert on rls_test.coverage to authenticated;

create function rls_test.id(fixture text) returns uuid language plpgsql stable as $$
declare found_id uuid;
begin
  select id into found_id from rls_test.ids where name = fixture;
  if found_id is null then raise exception 'rls_test: no fixture called %', fixture; end if;
  return found_id;
end;
$$;

-- Plays a fixture user: role authenticated, and the JWT claims auth.uid()
-- reads. Local to the transaction, like everything else here.
create function rls_test.act_as(fixture text) returns void language plpgsql as $$
begin
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', rls_test.id(fixture), 'role', 'authenticated')::text, true);
end;
$$;

-- How many rows of `table_name` the current actor can see.
create function rls_test.rows(table_name text, filter text default 'true') returns integer language plpgsql as $$
declare n integer;
begin
  insert into rls_test.coverage values (table_name, 'select');
  execute format('select count(*) from public.%I where %s', table_name, filter) into n;
  return n;
end;
$$;

-- Runs one statement as the current actor and undoes it (the inner block is
-- a subtransaction, ended by raising), so no assertion changes what the next
-- one sees. Returns the rows touched, 'denied', or '<sqlstate>: <message>'.
create function rls_test.try(table_name text, command text, statement text) returns text language plpgsql as $$
declare affected integer;
begin
  if table_name is not null then insert into rls_test.coverage values (table_name, command); end if;
  begin
    execute statement;
    get diagnostics affected = row_count;
    raise exception 'rls_test: undo' using errcode = 'RLSTU';
  exception
    when sqlstate 'RLSTU' then return affected::text;
    when insufficient_privilege then return 'denied';
    when others then return sqlstate || ': ' || sqlerrm;
  end;
end;
$$;

grant execute on all functions in schema rls_test to authenticated;

-- ---------------------------------------------------------------------------
-- Fixtures, inserted as the migration owner (RLS does not apply)

insert into rls_test.ids values
  -- users
  ('admin',       '00000000-0000-4000-8000-000000000001'),  -- global admin, on no team
  ('coach_a',     '00000000-0000-4000-8000-000000000002'),  -- admin of team A
  ('coach_b',     '00000000-0000-4000-8000-000000000003'),  -- admin of team B
  ('athlete_1',   '00000000-0000-4000-8000-000000000004'),  -- linked to x1, on team A
  ('athlete_2',   '00000000-0000-4000-8000-000000000005'),  -- linked to x2, on team A
  ('athlete_b',   '00000000-0000-4000-8000-000000000006'),  -- linked to xb, on team B
  ('nobody',      '00000000-0000-4000-8000-000000000007'),  -- signed in, no team, no athlete
  ('coach_a2',    '00000000-0000-4000-8000-000000000008'),  -- plain coach (not admin) of team A
  ('team_a',      '10000000-0000-4000-8000-00000000000a'),
  ('team_b',      '10000000-0000-4000-8000-00000000000b'),
  -- athletes: x1, x2 on A; xb on B; xs on both, with no login and no consent
  ('x1',          '20000000-0000-4000-8000-000000000001'),
  ('x2',          '20000000-0000-4000-8000-000000000002'),
  ('xb',          '20000000-0000-4000-8000-000000000003'),
  ('xs',          '20000000-0000-4000-8000-000000000004'),
  ('m1',          '30000000-0000-4000-8000-000000000001'),
  ('m2',          '30000000-0000-4000-8000-000000000002'),
  ('mb',          '30000000-0000-4000-8000-000000000003'),
  -- td1: x1 and x2 have results; td2: only x2; tdb: team B
  ('td1',         '40000000-0000-4000-8000-000000000001'),
  ('td2',         '40000000-0000-4000-8000-000000000002'),
  ('tdb',         '40000000-0000-4000-8000-000000000003'),
  ('r1',          '41000000-0000-4000-8000-000000000001'),
  ('r2',          '41000000-0000-4000-8000-000000000002'),
  ('r3',          '41000000-0000-4000-8000-000000000003'),
  ('rb',          '41000000-0000-4000-8000-000000000004'),
  ('rs',          '41000000-0000-4000-8000-000000000005'),  -- xs on td1: team B's coach sees td1 through it
  ('o1',          '50000000-0000-4000-8000-000000000001'),
  ('o2',          '50000000-0000-4000-8000-000000000002'),
  ('ob',          '50000000-0000-4000-8000-000000000003'),
  ('import_a',    '51000000-0000-4000-8000-000000000001'),
  ('import_b',    '51000000-0000-4000-8000-000000000002'),
  ('battery_a',   '52000000-0000-4000-8000-000000000001'),
  ('battery_b',   '52000000-0000-4000-8000-000000000002'),
  ('season_a',    '60000000-0000-4000-8000-000000000001'),
  ('season_b',    '60000000-0000-4000-8000-000000000002'),
  ('period_a',    '61000000-0000-4000-8000-000000000001'),
  ('period_b',    '61000000-0000-4000-8000-000000000002'),
  ('exercise_a',  '62000000-0000-4000-8000-000000000001'),
  ('exercise_b',  '62000000-0000-4000-8000-000000000002'),
  ('published_a', '63000000-0000-4000-8000-000000000001'),
  ('draft_a',     '63000000-0000-4000-8000-000000000002'),
  ('published_b', '63000000-0000-4000-8000-000000000003'),
  ('match_a',     '64000000-0000-4000-8000-000000000001'),
  ('match_b',     '64000000-0000-4000-8000-000000000002'),
  ('w1',          '70000000-0000-4000-8000-000000000001'),
  ('w2',          '70000000-0000-4000-8000-000000000002'),
  ('wb',          '70000000-0000-4000-8000-000000000003'),
  ('l1',          '71000000-0000-4000-8000-000000000001'),
  ('l2',          '71000000-0000-4000-8000-000000000002'),
  ('lb',          '71000000-0000-4000-8000-000000000003');

-- handle_new_user makes each profile.
insert into auth.users (id, email)
select rls_test.id(name), 'rls-' || replace(name, '_', '-') || '@example.com'
from (values ('admin'), ('coach_a'), ('coach_b'), ('athlete_1'), ('athlete_2'), ('athlete_b'), ('nobody'), ('coach_a2')) u(name);

update public.profiles set is_global_admin = true where id = rls_test.id('admin');

insert into public.teams (id, name, population, created_by) values
  (rls_test.id('team_a'), 'RLS team A', 'youth', rls_test.id('coach_a')),
  (rls_test.id('team_b'), 'RLS team B', 'youth', rls_test.id('coach_b'));
insert into public.team_memberships (team_id, profile_id, role) values
  (rls_test.id('team_a'), rls_test.id('coach_a'), 'admin'),
  (rls_test.id('team_a'), rls_test.id('coach_a2'), 'coach'),
  (rls_test.id('team_b'), rls_test.id('coach_b'), 'admin');

insert into public.athletes (id, display_name, birth_month, sex, measurement_consent, profile_id, created_by) values
  (rls_test.id('x1'), 'Rls One', '2008-03-01', 'F', true,  rls_test.id('athlete_1'), rls_test.id('coach_a')),
  (rls_test.id('x2'), 'Rls Two', '2008-04-01', 'F', true,  rls_test.id('athlete_2'), rls_test.id('coach_a')),
  (rls_test.id('xb'), 'Rls Bee', '2008-05-01', 'M', true,  rls_test.id('athlete_b'), rls_test.id('coach_b')),
  (rls_test.id('xs'), 'Rls Shared', '2008-06-01', 'M', false, null, rls_test.id('coach_a'));
insert into public.team_athletes (team_id, athlete_id) values
  (rls_test.id('team_a'), rls_test.id('x1')),
  (rls_test.id('team_a'), rls_test.id('x2')),
  (rls_test.id('team_b'), rls_test.id('xb')),
  (rls_test.id('team_a'), rls_test.id('xs')),
  (rls_test.id('team_b'), rls_test.id('xs'));

insert into public.athlete_measurements (id, athlete_id, measured_on, height_cm, body_mass_kg, recorded_by) values
  (rls_test.id('m1'), rls_test.id('x1'), '2026-10-01', 170, 60, rls_test.id('coach_a')),
  (rls_test.id('m2'), rls_test.id('x2'), '2026-10-01', 172, 62, rls_test.id('coach_a')),
  (rls_test.id('mb'), rls_test.id('xb'), '2026-10-01', 180, 70, rls_test.id('coach_b'));

insert into public.test_days (id, team_id, held_on, created_by) values
  (rls_test.id('td1'), rls_test.id('team_a'), '2026-10-01', rls_test.id('coach_a')),
  (rls_test.id('td2'), rls_test.id('team_a'), '2026-10-08', rls_test.id('coach_a')),
  (rls_test.id('tdb'), rls_test.id('team_b'), '2026-10-01', rls_test.id('coach_b'));
insert into public.test_results (id, test_day_id, athlete_id, test_key, value, recorded_by) values
  (rls_test.id('r1'), rls_test.id('td1'), rls_test.id('x1'), 'cmj', 35, rls_test.id('coach_a')),
  (rls_test.id('r2'), rls_test.id('td1'), rls_test.id('x2'), 'cmj', 40, rls_test.id('coach_a')),
  (rls_test.id('r3'), rls_test.id('td2'), rls_test.id('x2'), 'cmj', 41, rls_test.id('coach_a')),
  (rls_test.id('rb'), rls_test.id('tdb'), rls_test.id('xb'), 'cmj', 45, rls_test.id('coach_b')),
  (rls_test.id('rs'), rls_test.id('td1'), rls_test.id('xs'), 'cmj', 38, rls_test.id('coach_a'));

insert into public.test_imports (id, team_id, file_path, file_name, file_size, uploaded_by) values
  (rls_test.id('import_a'), rls_test.id('team_a'), 'rls-test/a/export.xlsx', 'export.xlsx', 1000, rls_test.id('coach_a')),
  (rls_test.id('import_b'), rls_test.id('team_b'), 'rls-test/b/export.xlsx', 'export.xlsx', 1000, rls_test.id('coach_b'));
insert into public.ovr_mappings (team_id, measure_key, test_key) values
  (rls_test.id('team_a'), 'jump|rls cmj', 'cmj'),
  (rls_test.id('team_b'), 'jump|rls cmj', 'cmj');
insert into public.ovr_rows (id, athlete_id, import_id, sheet, row_key, checksum, performed_on, exercise) values
  (rls_test.id('o1'), rls_test.id('x1'), rls_test.id('import_a'), 'jump', 'rls|o1', 'abcdef', '2026-10-01', 'CMJ'),
  (rls_test.id('o2'), rls_test.id('x2'), rls_test.id('import_a'), 'jump', 'rls|o2', 'abcdef', '2026-10-01', 'CMJ'),
  (rls_test.id('ob'), rls_test.id('xb'), rls_test.id('import_b'), 'jump', 'rls|ob', 'abcdef', '2026-10-01', 'CMJ');

insert into public.test_batteries (id, team_id, name, test_keys, created_by) values
  (rls_test.id('battery_a'), rls_test.id('team_a'), 'RLS battery A', array['cmj'], rls_test.id('coach_a')),
  (rls_test.id('battery_b'), rls_test.id('team_b'), 'RLS battery B', array['cmj'], rls_test.id('coach_b'));

insert into public.seasons (id, team_id, title, starts_on, created_by) values
  (rls_test.id('season_a'), rls_test.id('team_a'), 'RLS season A', '2026-08-03', rls_test.id('coach_a')),
  (rls_test.id('season_b'), rls_test.id('team_b'), 'RLS season B', '2026-08-03', rls_test.id('coach_b'));
insert into public.periods (id, season_id, level, title, starts_on, weeks) values
  (rls_test.id('period_a'), rls_test.id('season_a'), 'phase', 'RLS phase A', '2026-08-03', 4),
  (rls_test.id('period_b'), rls_test.id('season_b'), 'phase', 'RLS phase B', '2026-08-03', 4);
insert into public.week_notes (season_id, week_start, label) values
  (rls_test.id('season_a'), '2026-08-03', 'RLS week A'),
  (rls_test.id('season_b'), '2026-08-03', 'RLS week B');

insert into public.exercises (id, team_id, name, modality, metrics, created_by) values
  (rls_test.id('exercise_a'), rls_test.id('team_a'), 'RLS squat A', 'strength', array['reps', 'load'], rls_test.id('coach_a')),
  (rls_test.id('exercise_b'), rls_test.id('team_b'), 'RLS squat B', 'strength', array['reps', 'load'], rls_test.id('coach_b'));
insert into public.sessions (id, team_id, scheduled_on, title, status, updated_by) values
  (rls_test.id('published_a'), rls_test.id('team_a'), '2026-10-06', 'RLS published A', 'published', rls_test.id('coach_a')),
  (rls_test.id('draft_a'),     rls_test.id('team_a'), '2026-10-07', 'RLS draft A',     'draft',     rls_test.id('coach_a')),
  (rls_test.id('published_b'), rls_test.id('team_b'), '2026-10-06', 'RLS published B', 'published', rls_test.id('coach_b'));
insert into public.matches (id, team_id, played_on, opponent, created_by) values
  (rls_test.id('match_a'), rls_test.id('team_a'), '2026-10-10', 'RLS opponent', rls_test.id('coach_a')),
  (rls_test.id('match_b'), rls_test.id('team_b'), '2026-10-10', 'RLS opponent', rls_test.id('coach_b'));

insert into public.workouts (id, athlete_id, session_id, performed_on, logged_by) values
  (rls_test.id('w1'), rls_test.id('x1'), rls_test.id('published_a'), '2026-10-06', rls_test.id('athlete_1')),
  (rls_test.id('w2'), rls_test.id('x2'), rls_test.id('published_a'), '2026-10-06', rls_test.id('athlete_2')),
  (rls_test.id('wb'), rls_test.id('xb'), rls_test.id('published_b'), '2026-10-06', rls_test.id('athlete_b'));
insert into public.set_logs (id, workout_id, slot_id, exercise_key, set_index) values
  (rls_test.id('l1'), rls_test.id('w1'), '72000000-0000-4000-8000-000000000001', 'builtin:back-squat', 1),
  (rls_test.id('l2'), rls_test.id('w2'), '72000000-0000-4000-8000-000000000001', 'builtin:back-squat', 1),
  (rls_test.id('lb'), rls_test.id('wb'), '72000000-0000-4000-8000-000000000001', 'builtin:back-squat', 1);

-- ---------------------------------------------------------------------------
-- The schema: every table listed, under RLS, and nothing for anon

select set_eq(
  $$select tablename::text from pg_tables where schemaname = 'public'$$,
  $$select table_name from rls_test.tables$$,
  'schema: every table in public is listed in rls_test.tables (add a new one, with its cases)'
);

select is_empty(
  $$select c.relname::text from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity$$,
  'schema: row level security is enabled on every table in public'
);

select is_empty(
  $$select c.relname::text from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind in ('r', 'p')
      and (has_table_privilege('anon', c.oid, 'select, insert, update, delete, truncate, references, trigger')
        or has_any_column_privilege('anon', c.oid, 'select, insert, update, references'))$$,
  'schema: anon has no privilege on any table in public'
);

select is_empty(
  $$select c.relname::text from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind in ('r', 'p')
      and has_table_privilege('authenticated', c.oid, 'truncate, references, trigger')$$,
  'schema: authenticated cannot truncate, reference or trigger any table in public'
);

select is_empty(
  $$select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in ('create_team', 'add_athlete', 'delete_athlete', 'move_sessions', 'import_ovr_rows',
                        'is_global_admin', 'is_team_member', 'is_team_admin', 'shares_team', 'can_access_athlete',
                        'can_record_result', 'can_see_test_day', 'has_measurement_consent', 'is_own_athlete',
                        'is_rostered_on', 'can_see_team', 'season_team', 'can_read_workout',
                        'can_see_athlete_profile', 'athlete_sign_ins', 'can_manage_athlete_account')
      and has_function_privilege('anon', p.oid, 'execute')$$,
  'schema: anon cannot call any RPC or access helper'
);

-- ---------------------------------------------------------------------------
-- The global admin: onboards clubs, and sees no athlete they do not coach

select rls_test.act_as('admin');

select is(rls_test.rows('profiles', $$id = rls_test.id('coach_a')$$), 1, 'global admin: reads every profile');
select is(rls_test.rows('teams', $$id in (rls_test.id('team_a'), rls_test.id('team_b'))$$), 2, 'global admin: reads every team');
select is(rls_test.rows('team_memberships', $$team_id = rls_test.id('team_a')$$), 2, 'global admin: reads every team’s memberships');
select is(rls_test.rows('athletes'), 0, 'global admin: reads no athlete outside their own teams');
select is(rls_test.rows('test_results'), 0, 'global admin: reads no result outside their own teams');
select is(rls_test.try('teams', 'update', $$update public.teams set name = 'Renamed' where id = rls_test.id('team_a')$$), '0', 'global admin: cannot rename a team they are not on');
select todo_start('#30: profiles_read lets the global admin read every login’s profile, athletes’ included');
select is(rls_test.rows('profiles', $$id = rls_test.id('athlete_1')$$), 0, 'global admin: cannot read an athlete’s login profile');
select todo_end();

-- ---------------------------------------------------------------------------
-- Coach A: admin of team A

select rls_test.act_as('coach_a');

-- profiles
select is(rls_test.rows('profiles'), 4, 'coach: reads their own profile, their team’s other coach’s and their linked athletes’');
-- Decision 30 (#27): a coach reads the profile — email, minimised name — of an athlete they can access.
select is(rls_test.rows('profiles', $$id = rls_test.id('athlete_1')$$), 1, 'coach: reads the login profile of their own linked athlete');
select is(rls_test.rows('profiles', $$id = rls_test.id('athlete_b')$$), 0, 'coach: cannot read the login profile of another team’s athlete');
select is((select count(*)::int from public.athlete_sign_ins()), 2, 'athlete_sign_ins: a coach sees the sign-in state of their linked athletes only');
select is((select count(*)::int from public.athlete_sign_ins() where athlete_id = rls_test.id('xb')), 0, 'athlete_sign_ins: nothing about another team’s athlete');
select is(rls_test.try('profiles', 'update', $$update public.profiles set full_name = 'Renamed' where id = rls_test.id('athlete_1')$$), '0', 'coach: reads but cannot rename their athlete’s profile');
select is((select full_name from public.profiles where id = rls_test.id('athlete_1')), 'Rls O.', 'privacy: a linked athlete’s profile carries their minimised display name');
-- The invite route's gate (#27): a coach on every team the athlete is on.
select ok(public.can_manage_athlete_account(rls_test.id('x1')), 'can_manage_athlete_account: a coach manages the login of an athlete on their team');
select ok(not public.can_manage_athlete_account(rls_test.id('xs')), 'can_manage_athlete_account: not of an athlete also on a team they do not coach');
select ok(not public.can_manage_athlete_account(rls_test.id('xb')), 'can_manage_athlete_account: not of another team’s athlete');
select is(rls_test.try('profiles', 'insert', $$insert into public.profiles (id, email) values (gen_random_uuid(), 'x@example.com')$$), 'denied', 'coach: cannot insert a profile');
select is(rls_test.try('profiles', 'update', $$update public.profiles set full_name = 'Coach A' where id = auth.uid()$$), '1', 'coach: renames their own profile');
select is(rls_test.try('profiles', 'update', $$update public.profiles set full_name = 'Hijacked' where id = rls_test.id('coach_b')$$), '0', 'coach: cannot rename someone else’s profile');
select is(rls_test.try('profiles', 'update', $$update public.profiles set is_global_admin = true where id = auth.uid()$$), 'denied', 'coach: cannot make themselves global admin');
select is(rls_test.try('profiles', 'delete', $$delete from public.profiles where id = auth.uid()$$), 'denied', 'coach: cannot delete a profile');

-- teams
select is(rls_test.rows('teams'), 1, 'coach: reads their own team only');
select is(rls_test.try('teams', 'insert', $$insert into public.teams (name, population, created_by) values ('Self-served', 'youth', auth.uid())$$), 'denied', 'coach: cannot insert a team (create_team only)');
select is(rls_test.try('teams', 'update', $$update public.teams set name = 'Renamed', battery_key = 'builtin:spenst-7' where id = rls_test.id('team_a')$$), '1', 'coach: a team admin renames their team and picks its battery');
select is(rls_test.try('teams', 'update', $$update public.teams set name = 'Renamed' where id = rls_test.id('team_b')$$), '0', 'coach: cannot rename another team');
select is(rls_test.try('teams', 'update', $$update public.teams set created_by = auth.uid() where id = rls_test.id('team_a')$$), 'denied', 'coach: cannot change who created a team');
select is(rls_test.try('teams', 'delete', $$delete from public.teams where id = rls_test.id('team_a')$$), 'denied', 'coach: cannot delete a team');

-- team_memberships
select is(rls_test.rows('team_memberships'), 2, 'coach: reads their team’s memberships');
select is(rls_test.try('team_memberships', 'insert', $$insert into public.team_memberships (team_id, profile_id, role) values (rls_test.id('team_b'), auth.uid(), 'admin')$$), 'denied', 'coach: cannot join another team');
select is(rls_test.try('team_memberships', 'update', $$update public.team_memberships set role = 'coach' where profile_id = auth.uid()$$), 'denied', 'coach: cannot change a membership');
select is(rls_test.try('team_memberships', 'delete', $$delete from public.team_memberships where profile_id = auth.uid()$$), 'denied', 'coach: cannot delete a membership');

-- athletes
select is(rls_test.rows('athletes'), 3, 'coach: reads the athletes on their team');
select is(rls_test.rows('athletes', $$id = rls_test.id('xb')$$), 0, 'coach: cannot read an athlete on another team');
select is(rls_test.try('athletes', 'insert', $$insert into public.athletes (display_name, birth_month, sex, created_by) values ('Direct Insert', '2008-01-01', 'F', auth.uid())$$), 'denied', 'coach: cannot insert an athlete (add_athlete only)');
select is(rls_test.try('athletes', 'update', $$update public.athletes set position = 'wing' where id = rls_test.id('x1')$$), '1', 'coach: updates an athlete on their team');
select is(rls_test.try('athletes', 'update', $$update public.athletes set position = 'wing' where id = rls_test.id('xb')$$), '0', 'coach: cannot update an athlete on another team');
select is(rls_test.try('athletes', 'update', $$update public.athletes set profile_id = auth.uid() where id = rls_test.id('xs')$$), 'denied', 'coach: cannot link an athlete record to a login');
select is(rls_test.try('athletes', 'delete', $$delete from public.athletes where id = rls_test.id('x1')$$), 'denied', 'coach: cannot delete an athlete row directly (delete_athlete only)');

-- team_athletes
select is(rls_test.rows('team_athletes'), 3, 'coach: reads their team’s roster');
select is(rls_test.try('team_athletes', 'insert', $$insert into public.team_athletes (team_id, athlete_id) values (rls_test.id('team_a'), rls_test.id('xb'))$$), 'denied', 'coach: cannot roster an athlete they cannot already see');
select is(rls_test.try('team_athletes', 'insert', $$insert into public.team_athletes (team_id, athlete_id) values (rls_test.id('team_b'), rls_test.id('x1'))$$), 'denied', 'coach: cannot roster an athlete on a team they do not run');
select is(rls_test.try('team_athletes', 'update', $$update public.team_athletes set added_at = now() where team_id = rls_test.id('team_a')$$), 'denied', 'coach: cannot update a roster row');
select is(rls_test.try('team_athletes', 'delete', $$delete from public.team_athletes where team_id = rls_test.id('team_a') and athlete_id = rls_test.id('x1')$$), '1', 'coach: a team admin takes an athlete off their team');
select is(rls_test.try('team_athletes', 'delete', $$delete from public.team_athletes where team_id = rls_test.id('team_b') and athlete_id = rls_test.id('xs')$$), '0', 'coach: cannot take an athlete off another team');

-- athlete_measurements
select is(rls_test.rows('athlete_measurements'), 2, 'coach: reads their athletes’ measurements');
select is(rls_test.rows('athlete_measurements', $$athlete_id = rls_test.id('xb')$$), 0, 'coach: cannot read another team’s measurements');
select is(rls_test.try('athlete_measurements', 'insert', $$insert into public.athlete_measurements (athlete_id, measured_on, height_cm, body_mass_kg, recorded_by) values (rls_test.id('x1'), '2026-11-02', 171, 61, auth.uid())$$), '1', 'coach: records a measurement with consent');
select is(rls_test.try('athlete_measurements', 'insert', $$insert into public.athlete_measurements (athlete_id, measured_on, height_cm, body_mass_kg, recorded_by) values (rls_test.id('xs'), '2026-11-02', 171, 61, auth.uid())$$), 'denied', 'coach: cannot record a measurement without consent');
select is(rls_test.try('athlete_measurements', 'insert', $$insert into public.athlete_measurements (athlete_id, measured_on, height_cm, body_mass_kg, recorded_by) values (rls_test.id('x1'), '2026-11-02', 171, 61, rls_test.id('coach_b'))$$), 'denied', 'coach: cannot record a measurement in someone else’s name');
select is(rls_test.try('athlete_measurements', 'insert', $$insert into public.athlete_measurements (athlete_id, measured_on, height_cm, body_mass_kg, recorded_by) values (rls_test.id('xb'), '2026-11-02', 171, 61, auth.uid())$$), 'denied', 'coach: cannot record a measurement for another team’s athlete');
select is(rls_test.try('athlete_measurements', 'update', $$update public.athlete_measurements set body_mass_kg = 61 where id = rls_test.id('m1')$$), '1', 'coach: corrects a measurement');
select is(rls_test.try('athlete_measurements', 'update', $$update public.athlete_measurements set body_mass_kg = 71 where id = rls_test.id('mb')$$), '0', 'coach: cannot correct another team’s measurement');
select is(rls_test.try('athlete_measurements', 'delete', $$delete from public.athlete_measurements where id = rls_test.id('m1')$$), '1', 'coach: deletes a measurement');
select is(rls_test.try('athlete_measurements', 'delete', $$delete from public.athlete_measurements where id = rls_test.id('mb')$$), '0', 'coach: cannot delete another team’s measurement');

-- test_days
select is(rls_test.rows('test_days'), 2, 'coach: reads their team’s test days');
select is(rls_test.try('test_days', 'insert', $$insert into public.test_days (team_id, held_on, created_by) values (rls_test.id('team_a'), '2026-11-02', auth.uid())$$), '1', 'coach: adds a test day');
select is(rls_test.try('test_days', 'insert', $$insert into public.test_days (team_id, held_on, created_by) values (rls_test.id('team_b'), '2026-11-02', auth.uid())$$), 'denied', 'coach: cannot add a test day to another team');
select is(rls_test.try('test_days', 'update', $$update public.test_days set notes = 'Windy' where id = rls_test.id('td1')$$), '1', 'coach: edits a test day');
select is(rls_test.try('test_days', 'update', $$update public.test_days set notes = 'Windy' where id = rls_test.id('tdb')$$), '0', 'coach: cannot edit another team’s test day');
select is(rls_test.try('test_days', 'delete', $$delete from public.test_days where id = rls_test.id('td1')$$), '1', 'coach: a team admin deletes a test day');
select is(rls_test.try('test_days', 'delete', $$delete from public.test_days where id = rls_test.id('tdb')$$), '0', 'coach: cannot delete another team’s test day');

-- test_results
select is(rls_test.rows('test_results'), 4, 'coach: reads their athletes’ results');
select is(rls_test.try('test_results', 'insert', $$insert into public.test_results (test_day_id, athlete_id, test_key, value, recorded_by) values (rls_test.id('td1'), rls_test.id('x1'), 'sj', 30, auth.uid())$$), '1', 'coach: records a result');
select is(rls_test.try('test_results', 'insert', $$insert into public.test_results (test_day_id, athlete_id, test_key, value, recorded_by) values (rls_test.id('td1'), rls_test.id('xb'), 'sj', 30, auth.uid())$$), 'denied', 'coach: cannot record a result for an athlete not on the test day’s team');
select is(rls_test.try('test_results', 'insert', $$insert into public.test_results (test_day_id, athlete_id, test_key, value, recorded_by) values (rls_test.id('tdb'), rls_test.id('xs'), 'sj', 30, auth.uid())$$), 'denied', 'coach: cannot record a result on another team’s test day');
select is(rls_test.try('test_results', 'update', $$update public.test_results set value = 36 where id = rls_test.id('r1')$$), '1', 'coach: corrects a result');
select is(rls_test.try('test_results', 'update', $$update public.test_results set value = 46 where id = rls_test.id('rb')$$), '0', 'coach: cannot correct another team’s result');
select is(rls_test.try('test_results', 'delete', $$delete from public.test_results where id = rls_test.id('r1')$$), '1', 'coach: deletes a result');
select is(rls_test.try('test_results', 'delete', $$delete from public.test_results where id = rls_test.id('rb')$$), '0', 'coach: cannot delete another team’s result');

-- test_imports
select is(rls_test.rows('test_imports'), 1, 'coach: reads their team’s imports');
select is(rls_test.try('test_imports', 'insert', $$insert into public.test_imports (team_id, file_path, file_name, file_size, uploaded_by) values (rls_test.id('team_a'), 'rls-test/a/second.xlsx', 'second.xlsx', 1, auth.uid())$$), '1', 'coach: uploads an import');
select is(rls_test.try('test_imports', 'insert', $$insert into public.test_imports (team_id, file_path, file_name, file_size, uploaded_by) values (rls_test.id('team_b'), 'rls-test/b/second.xlsx', 'second.xlsx', 1, auth.uid())$$), 'denied', 'coach: cannot upload an import to another team');
select is(rls_test.try('test_imports', 'update', $$update public.test_imports set status = 'applied' where id = rls_test.id('import_a')$$), '1', 'coach: updates an import');
select is(rls_test.try('test_imports', 'update', $$update public.test_imports set status = 'applied' where id = rls_test.id('import_b')$$), '0', 'coach: cannot update another team’s import');
select is(rls_test.try('test_imports', 'delete', $$delete from public.test_imports where id = rls_test.id('import_a')$$), '1', 'coach: deletes an import');
select is(rls_test.try('test_imports', 'delete', $$delete from public.test_imports where id = rls_test.id('import_b')$$), '0', 'coach: cannot delete another team’s import');

-- ovr_mappings
select is(rls_test.rows('ovr_mappings'), 1, 'coach: reads their team’s OVR mappings');
select is(rls_test.try('ovr_mappings', 'insert', $$insert into public.ovr_mappings (team_id, measure_key, test_key) values (rls_test.id('team_a'), 'jump|rls sj', 'sj')$$), '1', 'coach: adds an OVR mapping');
select is(rls_test.try('ovr_mappings', 'insert', $$insert into public.ovr_mappings (team_id, measure_key, test_key) values (rls_test.id('team_b'), 'jump|rls sj', 'sj')$$), 'denied', 'coach: cannot add an OVR mapping to another team');
select is(rls_test.try('ovr_mappings', 'update', $$update public.ovr_mappings set test_key = 'sj' where team_id = rls_test.id('team_a')$$), '1', 'coach: changes an OVR mapping');
select is(rls_test.try('ovr_mappings', 'update', $$update public.ovr_mappings set test_key = 'sj' where team_id = rls_test.id('team_b')$$), '0', 'coach: cannot change another team’s OVR mapping');
select is(rls_test.try('ovr_mappings', 'delete', $$delete from public.ovr_mappings where team_id = rls_test.id('team_a')$$), '1', 'coach: deletes an OVR mapping');
select is(rls_test.try('ovr_mappings', 'delete', $$delete from public.ovr_mappings where team_id = rls_test.id('team_b')$$), '0', 'coach: cannot delete another team’s OVR mapping');

-- ovr_rows
select is(rls_test.rows('ovr_rows'), 2, 'coach: reads their athletes’ OVR rows');
select is(rls_test.try('ovr_rows', 'insert', $$insert into public.ovr_rows (athlete_id, sheet, row_key, checksum, performed_on, exercise) values (rls_test.id('x1'), 'jump', 'rls|new', 'abcdef', '2026-11-02', 'CMJ')$$), '1', 'coach: adds an OVR row');
select is(rls_test.try('ovr_rows', 'insert', $$insert into public.ovr_rows (athlete_id, sheet, row_key, checksum, performed_on, exercise) values (rls_test.id('xb'), 'jump', 'rls|new', 'abcdef', '2026-11-02', 'CMJ')$$), 'denied', 'coach: cannot add an OVR row for another team’s athlete');
select is(rls_test.try('ovr_rows', 'update', $$update public.ovr_rows set note = 'checked' where id = rls_test.id('o1')$$), '1', 'coach: updates an OVR row');
select is(rls_test.try('ovr_rows', 'update', $$update public.ovr_rows set note = 'checked' where id = rls_test.id('ob')$$), '0', 'coach: cannot update another team’s OVR row');
select is(rls_test.try('ovr_rows', 'delete', $$delete from public.ovr_rows where id = rls_test.id('o1')$$), '1', 'coach: deletes an OVR row');
select is(rls_test.try('ovr_rows', 'delete', $$delete from public.ovr_rows where id = rls_test.id('ob')$$), '0', 'coach: cannot delete another team’s OVR row');

-- test_batteries
select is(rls_test.rows('test_batteries'), 1, 'coach: reads their team’s batteries');
select is(rls_test.try('test_batteries', 'insert', $$insert into public.test_batteries (team_id, name, test_keys, created_by) values (rls_test.id('team_a'), 'Second', array['sj'], auth.uid())$$), '1', 'coach: makes a battery');
select is(rls_test.try('test_batteries', 'insert', $$insert into public.test_batteries (team_id, name, test_keys, created_by) values (rls_test.id('team_b'), 'Second', array['sj'], auth.uid())$$), 'denied', 'coach: cannot make a battery for another team');
select is(rls_test.try('test_batteries', 'update', $$update public.test_batteries set name = 'Renamed' where id = rls_test.id('battery_a')$$), '1', 'coach: renames a battery');
select is(rls_test.try('test_batteries', 'update', $$update public.test_batteries set name = 'Renamed' where id = rls_test.id('battery_b')$$), '0', 'coach: cannot rename another team’s battery');
select is(rls_test.try('test_batteries', 'delete', $$delete from public.test_batteries where id = rls_test.id('battery_a')$$), '1', 'coach: deletes a battery');
select is(rls_test.try('test_batteries', 'delete', $$delete from public.test_batteries where id = rls_test.id('battery_b')$$), '0', 'coach: cannot delete another team’s battery');

-- seasons
select is(rls_test.rows('seasons'), 1, 'coach: reads their team’s season');
select is(rls_test.try('seasons', 'insert', $$insert into public.seasons (team_id, title, starts_on, created_by) values (rls_test.id('team_a'), 'Next', '2027-08-02', auth.uid())$$), '1', 'coach: adds a season');
select is(rls_test.try('seasons', 'insert', $$insert into public.seasons (team_id, title, starts_on, created_by) values (rls_test.id('team_b'), 'Next', '2027-08-02', auth.uid())$$), 'denied', 'coach: cannot add a season to another team');
select is(rls_test.try('seasons', 'update', $$update public.seasons set throughline = 'Fast' where id = rls_test.id('season_a')$$), '1', 'coach: edits a season');
select is(rls_test.try('seasons', 'update', $$update public.seasons set throughline = 'Fast' where id = rls_test.id('season_b')$$), '0', 'coach: cannot edit another team’s season');
select is(rls_test.try('seasons', 'delete', $$delete from public.seasons where id = rls_test.id('season_a')$$), '1', 'coach: a team admin deletes a season');
select is(rls_test.try('seasons', 'delete', $$delete from public.seasons where id = rls_test.id('season_b')$$), '0', 'coach: cannot delete another team’s season');

-- periods
select is(rls_test.rows('periods'), 1, 'coach: reads their team’s periods');
select is(rls_test.try('periods', 'insert', $$insert into public.periods (season_id, level, title, starts_on, weeks) values (rls_test.id('season_a'), 'block', 'Block', '2026-08-03', 2)$$), '1', 'coach: adds a period');
select is(rls_test.try('periods', 'insert', $$insert into public.periods (season_id, level, title, starts_on, weeks) values (rls_test.id('season_b'), 'block', 'Block', '2026-08-03', 2)$$), 'denied', 'coach: cannot add a period to another team’s season');
select is(rls_test.try('periods', 'update', $$update public.periods set focus = 'Power' where id = rls_test.id('period_a')$$), '1', 'coach: edits a period');
select is(rls_test.try('periods', 'update', $$update public.periods set focus = 'Power' where id = rls_test.id('period_b')$$), '0', 'coach: cannot edit another team’s period');
select is(rls_test.try('periods', 'delete', $$delete from public.periods where id = rls_test.id('period_a')$$), '1', 'coach: deletes a period');
select is(rls_test.try('periods', 'delete', $$delete from public.periods where id = rls_test.id('period_b')$$), '0', 'coach: cannot delete another team’s period');

-- week_notes
select is(rls_test.rows('week_notes'), 1, 'coach: reads their team’s week labels');
select is(rls_test.try('week_notes', 'insert', $$insert into public.week_notes (season_id, week_start, label) values (rls_test.id('season_a'), '2026-08-31', 'Deload')$$), '1', 'coach: labels a week');
select is(rls_test.try('week_notes', 'insert', $$insert into public.week_notes (season_id, week_start, label) values (rls_test.id('season_b'), '2026-08-31', 'Deload')$$), 'denied', 'coach: cannot label another team’s week');
select is(rls_test.try('week_notes', 'update', $$update public.week_notes set label = 'Camp' where season_id = rls_test.id('season_a')$$), '1', 'coach: relabels a week');
select is(rls_test.try('week_notes', 'update', $$update public.week_notes set label = 'Camp' where season_id = rls_test.id('season_b')$$), '0', 'coach: cannot relabel another team’s week');
select is(rls_test.try('week_notes', 'delete', $$delete from public.week_notes where season_id = rls_test.id('season_a')$$), '1', 'coach: removes a week label');
select is(rls_test.try('week_notes', 'delete', $$delete from public.week_notes where season_id = rls_test.id('season_b')$$), '0', 'coach: cannot remove another team’s week label');

-- exercises (archived, never deleted)
select is(rls_test.rows('exercises'), 1, 'coach: reads their team’s exercises');
select is(rls_test.try('exercises', 'insert', $$insert into public.exercises (team_id, name, modality, metrics, created_by) values (rls_test.id('team_a'), 'RLS lunge', 'strength', array['reps'], auth.uid())$$), '1', 'coach: adds an exercise');
select is(rls_test.try('exercises', 'insert', $$insert into public.exercises (team_id, name, modality, metrics, created_by) values (rls_test.id('team_b'), 'RLS lunge', 'strength', array['reps'], auth.uid())$$), 'denied', 'coach: cannot add an exercise to another team');
select is(rls_test.try('exercises', 'update', $$update public.exercises set archived_at = now() where id = rls_test.id('exercise_a')$$), '1', 'coach: archives an exercise');
select is(rls_test.try('exercises', 'update', $$update public.exercises set archived_at = now() where id = rls_test.id('exercise_b')$$), '0', 'coach: cannot archive another team’s exercise');
select is(rls_test.try('exercises', 'delete', $$delete from public.exercises where id = rls_test.id('exercise_a')$$), 'denied', 'coach: cannot delete an exercise (archived instead)');

-- sessions
select is(rls_test.rows('sessions'), 2, 'coach: reads their team’s sessions, drafts included');
select is(rls_test.try('sessions', 'insert', $$insert into public.sessions (team_id, title, updated_by) values (rls_test.id('team_a'), 'New', auth.uid())$$), '1', 'coach: adds a session');
select is(rls_test.try('sessions', 'insert', $$insert into public.sessions (team_id, title, updated_by) values (rls_test.id('team_b'), 'New', auth.uid())$$), 'denied', 'coach: cannot add a session to another team');
select is(rls_test.try('sessions', 'update', $$update public.sessions set status = 'published', updated_by = auth.uid() where id = rls_test.id('draft_a')$$), '1', 'coach: publishes a session');
select is(rls_test.try('sessions', 'update', $$update public.sessions set title = 'Renamed', updated_by = auth.uid() where id = rls_test.id('published_b')$$), '0', 'coach: cannot edit another team’s session');
select is(rls_test.try('sessions', 'delete', $$delete from public.sessions where id = rls_test.id('draft_a')$$), '1', 'coach: deletes a session');
select is(rls_test.try('sessions', 'delete', $$delete from public.sessions where id = rls_test.id('published_b')$$), '0', 'coach: cannot delete another team’s session');

-- matches
select is(rls_test.rows('matches'), 1, 'coach: reads their team’s matches');
select is(rls_test.try('matches', 'insert', $$insert into public.matches (team_id, played_on, opponent, created_by) values (rls_test.id('team_a'), '2026-11-07', 'Rivals', auth.uid())$$), '1', 'coach: adds a match');
select is(rls_test.try('matches', 'insert', $$insert into public.matches (team_id, played_on, opponent, created_by) values (rls_test.id('team_b'), '2026-11-07', 'Rivals', auth.uid())$$), 'denied', 'coach: cannot add a match to another team');
select is(rls_test.try('matches', 'update', $$update public.matches set opponent = 'Rivals' where id = rls_test.id('match_a')$$), '1', 'coach: edits a match');
select is(rls_test.try('matches', 'update', $$update public.matches set opponent = 'Rivals' where id = rls_test.id('match_b')$$), '0', 'coach: cannot edit another team’s match');
select is(rls_test.try('matches', 'update', $$update public.matches set team_id = rls_test.id('team_b') where id = rls_test.id('match_a')$$), 'denied', 'coach: cannot move a match to another team');
select is(rls_test.try('matches', 'delete', $$delete from public.matches where id = rls_test.id('match_a')$$), '1', 'coach: deletes a match');
select is(rls_test.try('matches', 'delete', $$delete from public.matches where id = rls_test.id('match_b')$$), '0', 'coach: cannot delete another team’s match');

-- workouts and set_logs: a coach can log for their athletes
select is(rls_test.rows('workouts'), 2, 'coach: reads their athletes’ workouts');
select is(rls_test.rows('set_logs'), 2, 'coach: reads their athletes’ set logs');
select is(rls_test.try('workouts', 'insert', $$insert into public.workouts (athlete_id, performed_on, logged_by) values (rls_test.id('x1'), '2026-11-02', auth.uid())$$), '1', 'coach: logs a workout for their athlete');
select is(rls_test.try('workouts', 'insert', $$insert into public.workouts (athlete_id, performed_on, logged_by) values (rls_test.id('xb'), '2026-11-02', auth.uid())$$), 'denied', 'coach: cannot log a workout for another team’s athlete');
select is(rls_test.try('workouts', 'update', $$update public.workouts set note = 'Good' where id = rls_test.id('wb')$$), '0', 'coach: cannot edit another team’s workout');
select is(rls_test.try('set_logs', 'insert', $$insert into public.set_logs (workout_id, slot_id, exercise_key, set_index) values (rls_test.id('wb'), gen_random_uuid(), 'builtin:back-squat', 2)$$), 'denied', 'coach: cannot log a set in another team’s workout');

-- ---------------------------------------------------------------------------
-- Coach B: admin of team B, which shares athlete xs with team A

select rls_test.act_as('coach_b');

select is(rls_test.rows('athletes'), 2, 'other coach: reads their own athletes, the shared one included');
select is(rls_test.rows('athletes', $$id in (rls_test.id('x1'), rls_test.id('x2'))$$), 0, 'other coach: cannot read team A’s athletes');
select is(rls_test.rows('teams', $$id = rls_test.id('team_a')$$), 0, 'other coach: cannot read team A');
select is(rls_test.rows('team_memberships', $$team_id = rls_test.id('team_a')$$), 0, 'other coach: cannot read team A’s memberships');
select is(rls_test.rows('profiles', $$id = rls_test.id('coach_a')$$), 0, 'other coach: cannot read team A’s coach’s profile');
select is(rls_test.rows('profiles', $$id in (rls_test.id('athlete_1'), rls_test.id('athlete_2'))$$), 0, 'other coach: cannot read the login profiles of team A’s athletes');
select is(rls_test.rows('profiles', $$id = rls_test.id('athlete_b')$$), 1, 'other coach: reads the login profile of their own linked athlete');
select is((select count(*)::int from public.athlete_sign_ins() where athlete_id in (rls_test.id('x1'), rls_test.id('x2'))), 0, 'athlete_sign_ins: another team’s coach sees nothing of team A’s athletes');
select ok(not public.can_manage_athlete_account(rls_test.id('xs')), 'can_manage_athlete_account: the other team’s coach cannot manage the shared athlete’s login either');
select ok(public.can_manage_athlete_account(rls_test.id('xb')), 'can_manage_athlete_account: the other coach manages their own athlete’s login');
select is(rls_test.rows('team_athletes', $$team_id = rls_test.id('team_a')$$), 0, 'other coach: cannot read team A’s roster');
select is(rls_test.rows('athlete_measurements', $$athlete_id in (rls_test.id('x1'), rls_test.id('x2'))$$), 0, 'other coach: cannot read team A’s measurements');
select is(rls_test.rows('test_days', $$id = rls_test.id('td2')$$), 0, 'other coach: cannot read a team A test day none of their athletes has a result on');
select is(rls_test.rows('test_days', $$id = rls_test.id('td1')$$), 1, 'other coach: reads a team A test day their shared athlete has a result on');
select is(rls_test.rows('test_results', $$id = rls_test.id('rs')$$), 1, 'other coach: reads their shared athlete’s result from team A');
select is(rls_test.rows('test_results', $$athlete_id in (rls_test.id('x1'), rls_test.id('x2'))$$), 0, 'other coach: cannot read team A’s results');
select is(rls_test.rows('ovr_rows', $$athlete_id in (rls_test.id('x1'), rls_test.id('x2'))$$), 0, 'other coach: cannot read team A’s OVR rows');
select is(rls_test.rows('test_imports', $$team_id = rls_test.id('team_a')$$), 0, 'other coach: cannot read team A’s imports');
select is(rls_test.rows('ovr_mappings', $$team_id = rls_test.id('team_a')$$), 0, 'other coach: cannot read team A’s OVR mappings');
select is(rls_test.rows('test_batteries', $$team_id = rls_test.id('team_a')$$), 0, 'other coach: cannot read team A’s batteries');
select is(rls_test.rows('seasons', $$team_id = rls_test.id('team_a')$$), 0, 'other coach: cannot read team A’s season');
select is(rls_test.rows('periods', $$season_id = rls_test.id('season_a')$$), 0, 'other coach: cannot read team A’s periods');
select is(rls_test.rows('week_notes', $$season_id = rls_test.id('season_a')$$), 0, 'other coach: cannot read team A’s week labels');
select is(rls_test.rows('exercises', $$team_id = rls_test.id('team_a')$$), 0, 'other coach: cannot read team A’s exercises');
select is(rls_test.rows('sessions', $$team_id = rls_test.id('team_a')$$), 0, 'other coach: cannot read team A’s sessions');
select is(rls_test.rows('matches', $$team_id = rls_test.id('team_a')$$), 0, 'other coach: cannot read team A’s matches');
select is(rls_test.rows('workouts', $$athlete_id in (rls_test.id('x1'), rls_test.id('x2'))$$), 0, 'other coach: cannot read team A’s workouts');
select is(rls_test.rows('set_logs', $$workout_id in (rls_test.id('w1'), rls_test.id('w2'))$$), 0, 'other coach: cannot read team A’s set logs');
select is(rls_test.try('athletes', 'update', $$update public.athletes set position = 'back' where id = rls_test.id('x1')$$), '0', 'other coach: cannot update team A’s athlete');
select is(rls_test.try('test_results', 'insert', $$insert into public.test_results (test_day_id, athlete_id, test_key, value, recorded_by) values (rls_test.id('td1'), rls_test.id('x1'), 'sj', 30, auth.uid())$$), 'denied', 'other coach: cannot record a result on team A’s test day');
select is(rls_test.try('workouts', 'insert', $$insert into public.workouts (athlete_id, performed_on, logged_by) values (rls_test.id('x1'), '2026-11-02', auth.uid())$$), 'denied', 'other coach: cannot log a workout for team A’s athlete');
select is(rls_test.try('workouts', 'delete', $$delete from public.workouts where id = rls_test.id('w1')$$), '0', 'other coach: cannot delete team A’s workout');
select is(rls_test.try('set_logs', 'update', $$update public.set_logs set reps = 5 where id = rls_test.id('l1')$$), '0', 'other coach: cannot edit team A’s set log');
select is(rls_test.try('set_logs', 'delete', $$delete from public.set_logs where id = rls_test.id('l1')$$), '0', 'other coach: cannot delete team A’s set log');

-- ---------------------------------------------------------------------------
-- Coach A2: a plain coach on team A, not its admin

select rls_test.act_as('coach_a2');

select is(rls_test.rows('athletes'), 3, 'plain coach: reads the athletes on their team');
select is(rls_test.rows('profiles'), 4, 'plain coach: reads their own profile, their team’s admin’s and their linked athletes’');
select ok(public.can_manage_athlete_account(rls_test.id('x1')), 'can_manage_athlete_account: a plain coach on the athlete’s only team may manage their login');
select is(rls_test.try('test_days', 'insert', $$insert into public.test_days (team_id, held_on, created_by) values (rls_test.id('team_a'), '2026-11-02', auth.uid())$$), '1', 'plain coach: adds a test day');
select is(rls_test.try('test_days', 'delete', $$delete from public.test_days where id = rls_test.id('td1')$$), '0', 'plain coach: cannot delete a test day (admins only)');
select is(rls_test.try('seasons', 'delete', $$delete from public.seasons where id = rls_test.id('season_a')$$), '0', 'plain coach: cannot delete a season (admins only)');
select is(rls_test.try('teams', 'update', $$update public.teams set name = 'Renamed' where id = rls_test.id('team_a')$$), '0', 'plain coach: cannot rename the team (admins only)');
select is(rls_test.try('team_athletes', 'delete', $$delete from public.team_athletes where team_id = rls_test.id('team_a') and athlete_id = rls_test.id('x1')$$), '0', 'plain coach: cannot take an athlete off the team (admins only)');
select is(rls_test.try(null, null, $$select public.add_athlete(rls_test.id('team_a'), 'New Athlete', '2009-02-01', 'F')$$), 'P0001: Only a team admin can add athletes', 'add_athlete: refuses a plain coach');
select is(rls_test.try(null, null, $$select public.delete_athlete(rls_test.id('x2'))$$), 'P0001: Only an admin of every team the athlete is on can delete them', 'delete_athlete: refuses a plain coach');

-- ---------------------------------------------------------------------------
-- Athlete 2: athlete 1’s teammate, from the other side

select rls_test.act_as('athlete_2');

select is(rls_test.rows('test_days'), 2, 'teammate: reads both test days they have results on');
select is(rls_test.rows('test_results'), 2, 'teammate: reads their own two results');
select is(rls_test.rows('athletes', $$id = rls_test.id('x1')$$), 0, 'teammate: cannot read athlete 1’s row');
select is(rls_test.rows('test_results', $$athlete_id = rls_test.id('x1')$$), 0, 'teammate: cannot read athlete 1’s results');
select is(rls_test.rows('athlete_measurements', $$athlete_id = rls_test.id('x1')$$), 0, 'teammate: cannot read athlete 1’s measurements');
select is(rls_test.rows('ovr_rows', $$athlete_id = rls_test.id('x1')$$), 0, 'teammate: cannot read athlete 1’s OVR rows');
select is(rls_test.rows('workouts', $$athlete_id = rls_test.id('x1')$$), 0, 'teammate: cannot read athlete 1’s workouts');
select is(rls_test.rows('set_logs', $$workout_id = rls_test.id('w1')$$), 0, 'teammate: cannot read athlete 1’s set logs');

-- ---------------------------------------------------------------------------
-- Athlete 1: signed in, linked to x1 on team A (decision 28: no
-- leaderboards, so not even a teammate’s numbers)

select rls_test.act_as('athlete_1');

-- What they read
select is(rls_test.rows('athletes'), 1, 'athlete: reads exactly one athletes row');
select is(rls_test.rows('athletes', $$id = rls_test.id('x1')$$), 1, 'athlete: reads their own athletes row');
select is(rls_test.rows('test_results'), 1, 'athlete: reads exactly one result');
select is(rls_test.rows('test_results', $$id = rls_test.id('r1')$$), 1, 'athlete: reads their own test results');
select is(rls_test.rows('athlete_measurements'), 1, 'athlete: reads exactly one measurement');
select is(rls_test.rows('athlete_measurements', $$id = rls_test.id('m1')$$), 1, 'athlete: reads their own measurements');
select is(rls_test.rows('ovr_rows'), 1, 'athlete: reads exactly one OVR row');
select is(rls_test.rows('ovr_rows', $$id = rls_test.id('o1')$$), 1, 'athlete: reads their own OVR rows');
select is(rls_test.rows('workouts'), 1, 'athlete: reads exactly one workout');
select is(rls_test.rows('workouts', $$id = rls_test.id('w1')$$), 1, 'athlete: reads their own workouts');
select is(rls_test.rows('set_logs'), 1, 'athlete: reads exactly one set log');
select is(rls_test.rows('set_logs', $$id = rls_test.id('l1')$$), 1, 'athlete: reads their own set logs');
select is(rls_test.rows('test_days', $$id = rls_test.id('td1')$$), 1, 'athlete: reads a test day they have a result on');
select is(rls_test.rows('test_days', $$id = rls_test.id('td2')$$), 0, 'athlete: cannot read a test day of their team they have no result on');
select is(rls_test.rows('team_athletes'), 1, 'athlete: reads only their own roster row');
select is(rls_test.rows('teams'), 1, 'athlete: reads exactly one team');
select is(rls_test.rows('teams', $$id = rls_test.id('team_a')$$), 1, 'athlete: reads their team');
select is(rls_test.rows('test_batteries', $$id = rls_test.id('battery_a')$$), 1, 'athlete: reads their team’s test batteries');
select is(rls_test.rows('seasons', $$id = rls_test.id('season_a')$$), 1, 'athlete: reads their team’s seasons');
select is(rls_test.rows('periods', $$id = rls_test.id('period_a')$$), 1, 'athlete: reads their team’s periods');
select is(rls_test.rows('week_notes', $$season_id = rls_test.id('season_a')$$), 1, 'athlete: reads their team’s week notes');
select is(rls_test.rows('exercises', $$id = rls_test.id('exercise_a')$$), 1, 'athlete: reads their team’s exercises');
select is(rls_test.rows('matches', $$id = rls_test.id('match_a')$$), 1, 'athlete: reads their team’s matches');
select is(rls_test.rows('sessions', $$id = rls_test.id('published_a')$$), 1, 'athlete: reads their team’s published sessions');
select is(rls_test.rows('sessions'), 1, 'athlete: reads only published sessions');

-- What they cannot read: a teammate (x2), another team’s athlete (xb), the
-- shared athlete (xs), and anything about the coaches or the files
select is(rls_test.rows('athletes', $$id in (rls_test.id('x2'), rls_test.id('xb'), rls_test.id('xs'))$$), 0, 'athlete: cannot read another athlete’s row, a teammate’s included');
select is(rls_test.rows('test_results', $$athlete_id <> rls_test.id('x1')$$), 0, 'athlete: cannot read another athlete’s results, a teammate’s included');
select is(rls_test.rows('athlete_measurements', $$athlete_id <> rls_test.id('x1')$$), 0, 'athlete: cannot read another athlete’s measurements, a teammate’s included');
select is(rls_test.rows('ovr_rows', $$athlete_id <> rls_test.id('x1')$$), 0, 'athlete: cannot read another athlete’s OVR rows, a teammate’s included');
select is(rls_test.rows('workouts', $$athlete_id <> rls_test.id('x1')$$), 0, 'athlete: cannot read another athlete’s workouts, a teammate’s included');
select is(rls_test.rows('set_logs', $$workout_id <> rls_test.id('w1')$$), 0, 'athlete: cannot read another athlete’s set logs, a teammate’s included');
select is(rls_test.rows('team_athletes', $$athlete_id <> rls_test.id('x1')$$), 0, 'athlete: cannot read the rest of the roster');
select is(rls_test.rows('team_memberships'), 0, 'athlete: cannot read team_memberships');
select is(rls_test.rows('profiles', $$id <> auth.uid()$$), 0, 'athlete: cannot read coaches’ profiles (or anyone else’s)');
select is(rls_test.rows('sessions', $$id = rls_test.id('draft_a')$$), 0, 'athlete: cannot read draft sessions');
select is(rls_test.rows('test_imports'), 0, 'athlete: cannot read the OVR files’ import records');
select is(rls_test.rows('ovr_mappings'), 0, 'athlete: cannot read OVR mappings');
select is(rls_test.rows('teams', $$id = rls_test.id('team_b')$$), 0, 'athlete: cannot read another team');
select is(rls_test.rows('seasons', $$team_id = rls_test.id('team_b')$$), 0, 'athlete: cannot read another team’s season');

-- What they write: their own workouts and set logs, nothing else
select is(rls_test.try('workouts', 'insert', $$insert into public.workouts (athlete_id, session_id, performed_on, logged_by) values (rls_test.id('x1'), null, '2026-11-02', auth.uid())$$), '1', 'athlete: logs their own workout');
select is(rls_test.try('workouts', 'update', $$update public.workouts set status = 'completed', session_rpe = 7 where id = rls_test.id('w1')$$), '1', 'athlete: updates their own workout');
select is(rls_test.try('workouts', 'delete', $$delete from public.workouts where id = rls_test.id('w1')$$), '1', 'athlete: deletes their own workout');
select is(rls_test.try('set_logs', 'insert', $$insert into public.set_logs (workout_id, slot_id, exercise_key, set_index, reps, load_kg) values (rls_test.id('w1'), gen_random_uuid(), 'builtin:back-squat', 2, 5, 60)$$), '1', 'athlete: logs a set in their own workout');
select is(rls_test.try('set_logs', 'update', $$update public.set_logs set reps = 6 where id = rls_test.id('l1')$$), '1', 'athlete: corrects a set in their own workout');
select is(rls_test.try('set_logs', 'delete', $$delete from public.set_logs where id = rls_test.id('l1')$$), '1', 'athlete: deletes a set in their own workout');

select is(rls_test.try('workouts', 'insert', $$insert into public.workouts (athlete_id, performed_on, logged_by) values (rls_test.id('x2'), '2026-11-02', auth.uid())$$), 'denied', 'athlete: cannot log a workout for a teammate');
select is(rls_test.try('workouts', 'insert', $$insert into public.workouts (athlete_id, performed_on, logged_by) values (rls_test.id('x1'), '2026-11-02', rls_test.id('coach_a'))$$), 'denied', 'athlete: cannot log a workout in the coach’s name');
select is(rls_test.try('workouts', 'update', $$update public.workouts set note = 'x' where id = rls_test.id('w2')$$), '0', 'athlete: cannot edit a teammate’s workout');
select is(rls_test.try('workouts', 'update', $$update public.workouts set athlete_id = rls_test.id('x2') where id = rls_test.id('w1')$$), 'denied', 'athlete: cannot hand their workout to a teammate');
select is(rls_test.try('workouts', 'delete', $$delete from public.workouts where id = rls_test.id('w2')$$), '0', 'athlete: cannot delete a teammate’s workout');
select is(rls_test.try('set_logs', 'insert', $$insert into public.set_logs (workout_id, slot_id, exercise_key, set_index) values (rls_test.id('w2'), gen_random_uuid(), 'builtin:back-squat', 2)$$), 'denied', 'athlete: cannot log a set in a teammate’s workout');
select is(rls_test.try('set_logs', 'update', $$update public.set_logs set reps = 6 where id = rls_test.id('l2')$$), '0', 'athlete: cannot edit a teammate’s set');
select is(rls_test.try('set_logs', 'delete', $$delete from public.set_logs where id = rls_test.id('l2')$$), '0', 'athlete: cannot delete a teammate’s set');

select todo_start('#30: workouts_update does not pin logged_by, and neither workouts policy checks session_id');
select is(rls_test.try('workouts', 'update', $$update public.workouts set logged_by = rls_test.id('coach_a') where id = rls_test.id('w1')$$), 'denied', 'athlete: cannot pass their workout off as logged by the coach');
select is(rls_test.try('workouts', 'insert', $$insert into public.workouts (athlete_id, session_id, performed_on, logged_by) values (rls_test.id('x1'), rls_test.id('draft_a'), '2026-11-02', auth.uid())$$), 'denied', 'athlete: cannot log a workout against a draft session');
select is(rls_test.try('workouts', 'insert', $$insert into public.workouts (athlete_id, session_id, performed_on, logged_by) values (rls_test.id('x1'), rls_test.id('published_b'), '2026-11-02', auth.uid())$$), 'denied', 'athlete: cannot log a workout against another team’s session');
select todo_end();

select is(rls_test.try('athletes', 'update', $$update public.athletes set position = 'pivot' where id = rls_test.id('x1')$$), '0', 'athlete: cannot write their own athletes row');
select is(rls_test.try('athletes', 'update', $$update public.athletes set measurement_consent = false where id = rls_test.id('x1')$$), '0', 'athlete: cannot change their own measurement consent');
select is(rls_test.try('athletes', 'update', $$update public.athletes set profile_id = null where id = rls_test.id('x1')$$), 'denied', 'athlete: cannot unlink their athlete record');
select is(rls_test.try('athletes', 'update', $$update public.athletes set profile_id = auth.uid() where id = rls_test.id('xs')$$), 'denied', 'athlete: cannot link themselves to another athlete record');
select is(rls_test.try('athletes', 'update', $$update public.athletes set profile_id = auth.uid()$$), 'denied', 'athlete: cannot set profile_id on any row');
select is((select count(*)::int from public.athlete_sign_ins()), 0, 'athlete_sign_ins: an athlete sees no one’s sign-in state, their own included');
select ok(not public.can_manage_athlete_account(rls_test.id('x1')), 'can_manage_athlete_account: an athlete cannot manage their own login');
update public.profiles set full_name = 'Ida Marie Kristiansen' where id = auth.uid();
select is((select full_name from public.profiles where id = auth.uid()), 'Rls O.', 'privacy: an athlete renaming their profile keeps their minimised display name');
select is(rls_test.try('team_athletes', 'insert', $$insert into public.team_athletes (team_id, athlete_id) values (rls_test.id('team_b'), rls_test.id('x1'))$$), 'denied', 'athlete: cannot roster themselves on another team');
select is(rls_test.try('team_athletes', 'delete', $$delete from public.team_athletes where athlete_id = rls_test.id('x1')$$), '0', 'athlete: cannot take themselves off the roster');
select is(rls_test.try('team_memberships', 'insert', $$insert into public.team_memberships (team_id, profile_id, role) values (rls_test.id('team_a'), auth.uid(), 'coach')$$), 'denied', 'athlete: cannot make themselves a coach');
select is(rls_test.try('teams', 'update', $$update public.teams set name = 'Ours' where id = rls_test.id('team_a')$$), '0', 'athlete: cannot rename their team');
select is(rls_test.try('athlete_measurements', 'insert', $$insert into public.athlete_measurements (athlete_id, measured_on, height_cm, body_mass_kg, recorded_by) values (rls_test.id('x1'), '2026-11-02', 171, 61, auth.uid())$$), 'denied', 'athlete: cannot record their own measurement');
select is(rls_test.try('athlete_measurements', 'update', $$update public.athlete_measurements set body_mass_kg = 50 where id = rls_test.id('m1')$$), '0', 'athlete: cannot change their own measurement');
select is(rls_test.try('athlete_measurements', 'delete', $$delete from public.athlete_measurements where id = rls_test.id('m1')$$), '0', 'athlete: cannot delete their own measurement');
select is(rls_test.try('test_days', 'insert', $$insert into public.test_days (team_id, held_on, created_by) values (rls_test.id('team_a'), '2026-11-02', auth.uid())$$), 'denied', 'athlete: cannot add a test day');
select is(rls_test.try('test_days', 'update', $$update public.test_days set notes = 'x' where id = rls_test.id('td1')$$), '0', 'athlete: cannot edit a test day');
select is(rls_test.try('test_days', 'delete', $$delete from public.test_days where id = rls_test.id('td1')$$), '0', 'athlete: cannot delete a test day');
select is(rls_test.try('test_results', 'insert', $$insert into public.test_results (test_day_id, athlete_id, test_key, value, recorded_by) values (rls_test.id('td1'), rls_test.id('x1'), 'sj', 99, auth.uid())$$), 'denied', 'athlete: cannot record their own result');
select is(rls_test.try('test_results', 'update', $$update public.test_results set value = 99 where id = rls_test.id('r1')$$), '0', 'athlete: cannot improve their own result');
select is(rls_test.try('test_results', 'delete', $$delete from public.test_results where id = rls_test.id('r1')$$), '0', 'athlete: cannot delete their own result');
select is(rls_test.try('ovr_rows', 'insert', $$insert into public.ovr_rows (athlete_id, sheet, row_key, checksum, performed_on, exercise) values (rls_test.id('x1'), 'jump', 'rls|mine', 'abcdef', '2026-11-02', 'CMJ')$$), 'denied', 'athlete: cannot add an OVR row');
select is(rls_test.try('ovr_rows', 'update', $$update public.ovr_rows set jump_height_cm = 99 where id = rls_test.id('o1')$$), '0', 'athlete: cannot change their own OVR row');
select is(rls_test.try('ovr_rows', 'delete', $$delete from public.ovr_rows where id = rls_test.id('o1')$$), '0', 'athlete: cannot delete their own OVR row');
select is(rls_test.try('test_imports', 'insert', $$insert into public.test_imports (team_id, file_path, file_name, file_size, uploaded_by) values (rls_test.id('team_a'), 'rls-test/a/mine.xlsx', 'mine.xlsx', 1, auth.uid())$$), 'denied', 'athlete: cannot upload an import');
select is(rls_test.try('test_imports', 'update', $$update public.test_imports set status = 'undone' where id = rls_test.id('import_a')$$), '0', 'athlete: cannot change an import');
select is(rls_test.try('test_imports', 'delete', $$delete from public.test_imports where id = rls_test.id('import_a')$$), '0', 'athlete: cannot delete an import');
select is(rls_test.try('ovr_mappings', 'insert', $$insert into public.ovr_mappings (team_id, measure_key, test_key) values (rls_test.id('team_a'), 'jump|mine', 'sj')$$), 'denied', 'athlete: cannot add an OVR mapping');
select is(rls_test.try('ovr_mappings', 'update', $$update public.ovr_mappings set test_key = 'sj' where team_id = rls_test.id('team_a')$$), '0', 'athlete: cannot change an OVR mapping');
select is(rls_test.try('ovr_mappings', 'delete', $$delete from public.ovr_mappings where team_id = rls_test.id('team_a')$$), '0', 'athlete: cannot delete an OVR mapping');
select is(rls_test.try('test_batteries', 'insert', $$insert into public.test_batteries (team_id, name, test_keys, created_by) values (rls_test.id('team_a'), 'Mine', array['sj'], auth.uid())$$), 'denied', 'athlete: cannot make a battery');
select is(rls_test.try('test_batteries', 'update', $$update public.test_batteries set name = 'Mine' where id = rls_test.id('battery_a')$$), '0', 'athlete: cannot rename a battery');
select is(rls_test.try('test_batteries', 'delete', $$delete from public.test_batteries where id = rls_test.id('battery_a')$$), '0', 'athlete: cannot delete a battery');
select is(rls_test.try('seasons', 'insert', $$insert into public.seasons (team_id, title, starts_on, created_by) values (rls_test.id('team_a'), 'Mine', '2027-08-02', auth.uid())$$), 'denied', 'athlete: cannot add a season');
select is(rls_test.try('seasons', 'update', $$update public.seasons set throughline = 'x' where id = rls_test.id('season_a')$$), '0', 'athlete: cannot edit a season');
select is(rls_test.try('seasons', 'delete', $$delete from public.seasons where id = rls_test.id('season_a')$$), '0', 'athlete: cannot delete a season');
select is(rls_test.try('periods', 'insert', $$insert into public.periods (season_id, level, title, starts_on, weeks) values (rls_test.id('season_a'), 'block', 'Mine', '2026-08-03', 2)$$), 'denied', 'athlete: cannot add a period');
select is(rls_test.try('periods', 'update', $$update public.periods set focus = 'x' where id = rls_test.id('period_a')$$), '0', 'athlete: cannot edit a period');
select is(rls_test.try('periods', 'delete', $$delete from public.periods where id = rls_test.id('period_a')$$), '0', 'athlete: cannot delete a period');
select is(rls_test.try('week_notes', 'insert', $$insert into public.week_notes (season_id, week_start, label) values (rls_test.id('season_a'), '2026-08-31', 'Mine')$$), 'denied', 'athlete: cannot label a week');
select is(rls_test.try('week_notes', 'update', $$update public.week_notes set label = 'x' where season_id = rls_test.id('season_a')$$), '0', 'athlete: cannot relabel a week');
select is(rls_test.try('week_notes', 'delete', $$delete from public.week_notes where season_id = rls_test.id('season_a')$$), '0', 'athlete: cannot remove a week label');
select is(rls_test.try('exercises', 'insert', $$insert into public.exercises (team_id, name, modality, metrics, created_by) values (rls_test.id('team_a'), 'Mine', 'strength', array['reps'], auth.uid())$$), 'denied', 'athlete: cannot add an exercise');
select is(rls_test.try('exercises', 'update', $$update public.exercises set cue = 'x' where id = rls_test.id('exercise_a')$$), '0', 'athlete: cannot edit an exercise');
select is(rls_test.try('sessions', 'insert', $$insert into public.sessions (team_id, title, updated_by) values (rls_test.id('team_a'), 'Mine', auth.uid())$$), 'denied', 'athlete: cannot add a session');
select is(rls_test.try('sessions', 'update', $$update public.sessions set title = 'Mine', updated_by = auth.uid() where id = rls_test.id('published_a')$$), '0', 'athlete: cannot edit a published session');
select is(rls_test.try('sessions', 'delete', $$delete from public.sessions where id = rls_test.id('published_a')$$), '0', 'athlete: cannot delete a session');
select is(rls_test.try('matches', 'insert', $$insert into public.matches (team_id, played_on, opponent, created_by) values (rls_test.id('team_a'), '2026-11-07', 'Mine', auth.uid())$$), 'denied', 'athlete: cannot add a match');
select is(rls_test.try('matches', 'update', $$update public.matches set opponent = 'x' where id = rls_test.id('match_a')$$), '0', 'athlete: cannot edit a match');
select is(rls_test.try('matches', 'delete', $$delete from public.matches where id = rls_test.id('match_a')$$), '0', 'athlete: cannot delete a match');
select is(rls_test.try('profiles', 'update', $$update public.profiles set full_name = 'Coach' where id = rls_test.id('coach_a')$$), '0', 'athlete: cannot rename a coach’s profile');

-- profiles_update_own lets every login rename its own profile, athletes
-- included, and profiles.full_name is not minimised: an athlete could store
-- their full name there. Decided with the athlete-account issues, not here.
select todo_start('#29: an athlete’s own profile name is writable and not minimised');
select is(rls_test.try('profiles', 'update', $$update public.profiles set full_name = 'Ida Marie Kristiansen' where id = auth.uid()$$), '0', 'athlete: cannot write their own profile');
select todo_end();

-- ---------------------------------------------------------------------------
-- Athlete B: linked to xb on team B, sees nothing of team A

select rls_test.act_as('athlete_b');

select is(rls_test.rows('athletes'), 1, 'other team’s athlete: reads only their own athletes row');
select is(rls_test.rows('teams', $$id = rls_test.id('team_a')$$), 0, 'other team’s athlete: cannot read team A');
select is(rls_test.rows('test_results', $$athlete_id <> rls_test.id('xb')$$), 0, 'other team’s athlete: reads no one else’s results');
select is(rls_test.rows('athlete_measurements', $$athlete_id <> rls_test.id('xb')$$), 0, 'other team’s athlete: reads no one else’s measurements');
select is(rls_test.rows('ovr_rows', $$athlete_id <> rls_test.id('xb')$$), 0, 'other team’s athlete: reads no one else’s OVR rows');
select is(rls_test.rows('workouts', $$athlete_id <> rls_test.id('xb')$$), 0, 'other team’s athlete: reads no one else’s workouts');
select is(rls_test.rows('set_logs', $$workout_id <> rls_test.id('wb')$$), 0, 'other team’s athlete: reads no one else’s set logs');
select is(rls_test.rows('test_days', $$team_id = rls_test.id('team_a')$$), 0, 'other team’s athlete: cannot read team A’s test days');
select is(rls_test.rows('test_batteries', $$team_id = rls_test.id('team_a')$$), 0, 'other team’s athlete: cannot read team A’s batteries');
select is(rls_test.rows('seasons', $$team_id = rls_test.id('team_a')$$), 0, 'other team’s athlete: cannot read team A’s season');
select is(rls_test.rows('periods', $$season_id = rls_test.id('season_a')$$), 0, 'other team’s athlete: cannot read team A’s periods');
select is(rls_test.rows('week_notes', $$season_id = rls_test.id('season_a')$$), 0, 'other team’s athlete: cannot read team A’s week labels');
select is(rls_test.rows('exercises', $$team_id = rls_test.id('team_a')$$), 0, 'other team’s athlete: cannot read team A’s exercises');
select is(rls_test.rows('sessions', $$team_id = rls_test.id('team_a')$$), 0, 'other team’s athlete: cannot read team A’s sessions, published or not');
select is(rls_test.rows('matches', $$team_id = rls_test.id('team_a')$$), 0, 'other team’s athlete: cannot read team A’s matches');
select is(rls_test.try('workouts', 'insert', $$insert into public.workouts (athlete_id, performed_on, logged_by) values (rls_test.id('x1'), '2026-11-02', auth.uid())$$), 'denied', 'other team’s athlete: cannot log a workout for team A’s athlete');

-- ---------------------------------------------------------------------------
-- Signed in, on no team and with no athlete record: nothing but their profile

select rls_test.act_as('nobody');

select is(rls_test.rows(table_name), case when table_name = 'profiles' then 1 else 0 end,
          'no team, no athlete: sees ' || case when table_name = 'profiles' then 'only their own profile in ' else 'zero rows in ' end || table_name)
-- Sorted in a subquery: an outer `order by` would sort after the assertions
-- ran, and print their numbers out of order.
from (select table_name from rls_test.tables order by table_name) listed;

select is(rls_test.try('seasons', 'insert', $$insert into public.seasons (team_id, title, starts_on, created_by) values (rls_test.id('team_a'), 'Mine', '2027-08-02', auth.uid())$$), 'denied', 'no team: cannot add a season to a team');
select is(rls_test.try('workouts', 'insert', $$insert into public.workouts (athlete_id, performed_on, logged_by) values (rls_test.id('x1'), '2026-11-02', auth.uid())$$), 'denied', 'no team: cannot log a workout for an athlete');
select is(rls_test.try('team_memberships', 'insert', $$insert into public.team_memberships (team_id, profile_id, role) values (rls_test.id('team_a'), auth.uid(), 'admin')$$), 'denied', 'no team: cannot join a team');

-- ---------------------------------------------------------------------------
-- RPCs: who can call them, and what they refuse

-- create_team: the global admin only
select rls_test.act_as('admin');
select is(rls_test.try(null, null, $$select public.create_team('RLS new team', 'youth')$$), '1', 'create_team: the global admin creates a team');
select rls_test.act_as('coach_a');
select is(rls_test.try(null, null, $$select public.create_team('RLS new team', 'youth')$$), 'P0001: Only the system administrator can create teams', 'create_team: refuses a coach');
select rls_test.act_as('athlete_1');
select is(rls_test.try(null, null, $$select public.create_team('RLS new team', 'youth')$$), 'P0001: Only the system administrator can create teams', 'create_team: refuses an athlete');
select rls_test.act_as('nobody');
select is(rls_test.try(null, null, $$select public.create_team('RLS new team', 'youth')$$), 'P0001: Only the system administrator can create teams', 'create_team: refuses a user on no team');

-- add_athlete: an admin of the team only
select rls_test.act_as('coach_a');
select is(rls_test.try(null, null, $$select public.add_athlete(rls_test.id('team_a'), 'New Athlete', '2009-02-01', 'F')$$), '1', 'add_athlete: a team admin adds an athlete');
select rls_test.act_as('coach_b');
select is(rls_test.try(null, null, $$select public.add_athlete(rls_test.id('team_a'), 'New Athlete', '2009-02-01', 'F')$$), 'P0001: Only a team admin can add athletes', 'add_athlete: refuses another team’s coach');
select rls_test.act_as('admin');
select is(rls_test.try(null, null, $$select public.add_athlete(rls_test.id('team_a'), 'New Athlete', '2009-02-01', 'F')$$), 'P0001: Only a team admin can add athletes', 'add_athlete: refuses the global admin on a team they are not on');
select rls_test.act_as('athlete_1');
select is(rls_test.try(null, null, $$select public.add_athlete(rls_test.id('team_a'), 'New Athlete', '2009-02-01', 'F')$$), 'P0001: Only a team admin can add athletes', 'add_athlete: refuses an athlete');

-- delete_athlete: an admin of every team the athlete is on
select rls_test.act_as('coach_a');
select is(rls_test.try(null, null, $$select public.delete_athlete(rls_test.id('x2'))$$), '1', 'delete_athlete: the admin of the athlete’s only team deletes them');
select is(rls_test.try(null, null, $$select public.delete_athlete(rls_test.id('xs'))$$), 'P0001: Only an admin of every team the athlete is on can delete them', 'delete_athlete: refuses when another team still has the athlete');
select is(rls_test.try(null, null, $$select public.delete_athlete(gen_random_uuid())$$), 'P0001: No such athlete on your teams', 'delete_athlete: refuses an athlete on no team');
select rls_test.act_as('coach_b');
select is(rls_test.try(null, null, $$select public.delete_athlete(rls_test.id('x1'))$$), 'P0001: Only an admin of every team the athlete is on can delete them', 'delete_athlete: refuses another team’s coach');
select rls_test.act_as('athlete_1');
select is(rls_test.try(null, null, $$select public.delete_athlete(rls_test.id('x1'))$$), 'P0001: Only an admin of every team the athlete is on can delete them', 'delete_athlete: refuses an athlete, even for themselves');

-- import_ovr_rows: security invoker, so the ovr_rows policies decide
select rls_test.act_as('coach_a');
select is(rls_test.try(null, null, $$select public.import_ovr_rows(null, jsonb_build_array(jsonb_build_object('athlete_id', rls_test.id('x1'), 'sheet', 'jump', 'row_key', 'rls|import', 'checksum', 'abcdef', 'performed_on', '2026-11-02', 'exercise', 'CMJ')))$$), '1', 'import_ovr_rows: a coach imports rows for their athlete');
select rls_test.act_as('coach_b');
select is(rls_test.try(null, null, $$select public.import_ovr_rows(null, jsonb_build_array(jsonb_build_object('athlete_id', rls_test.id('x1'), 'sheet', 'jump', 'row_key', 'rls|import', 'checksum', 'abcdef', 'performed_on', '2026-11-02', 'exercise', 'CMJ')))$$), 'denied', 'import_ovr_rows: refuses rows for another team’s athlete');
select rls_test.act_as('athlete_1');
select is(rls_test.try(null, null, $$select public.import_ovr_rows(null, jsonb_build_array(jsonb_build_object('athlete_id', rls_test.id('x1'), 'sheet', 'jump', 'row_key', 'rls|import', 'checksum', 'abcdef', 'performed_on', '2026-11-02', 'exercise', 'CMJ')))$$), 'denied', 'import_ovr_rows: refuses an athlete, even for their own rows');

-- move_sessions: security invoker, so the sessions policies decide; a refused
-- move is not an error, it moves nothing
select rls_test.act_as('athlete_1');
select lives_ok($$select public.move_sessions(jsonb_build_array(jsonb_build_object('id', rls_test.id('published_a'), 'scheduled_on', '2027-01-04', 'slot', 'am')))$$, 'move_sessions: an athlete’s call runs');
select rls_test.act_as('coach_b');
select lives_ok($$select public.move_sessions(jsonb_build_array(jsonb_build_object('id', rls_test.id('published_a'), 'scheduled_on', '2027-01-04', 'slot', 'am')))$$, 'move_sessions: another team’s coach’s call runs');
reset role;
select is((select scheduled_on from public.sessions where id = rls_test.id('published_a')), date '2026-10-06', 'move_sessions: neither an athlete nor another team’s coach moved the session');
select rls_test.act_as('coach_a');
select lives_ok($$select public.move_sessions(jsonb_build_array(jsonb_build_object('id', rls_test.id('published_a'), 'scheduled_on', '2027-01-04', 'slot', 'am')))$$, 'move_sessions: the team’s coach’s call runs');
reset role;
select is((select scheduled_on || ' ' || slot from public.sessions where id = rls_test.id('published_a')), '2027-01-04 am', 'move_sessions: the team’s coach moved the session');

-- ---------------------------------------------------------------------------
-- The privacy triggers

select rls_test.act_as('coach_a');
insert into rls_test.ids
select 'added', public.add_athlete(rls_test.id('team_a'), '  Ida Marie   Kristiansen ', '2010-05-17', 'F', 'wing', true);

select is((select display_name from public.athletes where id = rls_test.id('added')), 'Ida K.', 'privacy: minimize_athlete_name stores «Firstname L.» from add_athlete');
select is((select birth_month from public.athletes where id = rls_test.id('added')), date '2010-05-01', 'privacy: add_athlete keeps the birth month, not the day');
update public.athletes set display_name = 'Ida Marie Kristiansen' where id = rls_test.id('added');
select is((select display_name from public.athletes where id = rls_test.id('added')), 'Ida K.', 'privacy: minimize_athlete_name minimises a rename too');
select is(left(rls_test.try(null, null, $$update public.athletes set birth_month = '2010-05-17' where id = rls_test.id('added')$$), 5), '23514', 'privacy: a birth date with a day is refused');

select is(rls_test.try(null, null, $$select public.add_athlete(rls_test.id('team_a'), 'Too Young', make_date(extract(year from current_date)::int - 13, 12, 1), 'M')$$), 'P0001: Spenst is for athletes from the year they turn 14', 'privacy: enforce_minimum_age refuses an athlete who turns 13 this year');
select is(rls_test.try(null, null, $$select public.add_athlete(rls_test.id('team_a'), 'Just Old', make_date(extract(year from current_date)::int - 14, 12, 1), 'M')$$), '1', 'privacy: enforce_minimum_age accepts an athlete who turns 14 this year');
select is(rls_test.try(null, null, $$update public.athletes set birth_month = make_date(extract(year from current_date)::int - 13, 1, 1) where id = rls_test.id('x1')$$), 'P0001: Spenst is for athletes from the year they turn 14', 'privacy: enforce_minimum_age refuses editing a birth month below the line');

insert into public.athlete_measurements (athlete_id, measured_on, height_cm, sitting_height_cm, body_mass_kg, recorded_by)
values (rls_test.id('added'), '2026-11-02', 165, 85, 55, auth.uid());
update public.athletes set measurement_consent = false where id = rls_test.id('added');
reset role;
select is((select count(*)::int from public.athlete_measurements where athlete_id = rls_test.id('added')), 0, 'privacy: withdrawing measurement_consent deletes the measurements');
select rls_test.act_as('coach_a');
select is(rls_test.try(null, null, $$insert into public.athlete_measurements (athlete_id, measured_on, height_cm, body_mass_kg, recorded_by) values (rls_test.id('added'), '2026-11-03', 165, 55, auth.uid())$$), 'denied', 'privacy: no measurement is recorded once consent is withdrawn');
update public.athletes set measurement_consent = true where id = rls_test.id('added');
select is(rls_test.rows('athlete_measurements', $$athlete_id = rls_test.id('added')$$), 0, 'privacy: giving consent again does not bring the deleted measurements back');

-- ---------------------------------------------------------------------------
-- Coverage: every table, every command

reset role;

select set_eq(
  $$select t.table_name, c.command from rls_test.tables t cross join (values ('select'), ('insert'), ('update'), ('delete')) c(command)$$,
  $$select distinct table_name, command from rls_test.coverage$$,
  'coverage: every table in public has a select, insert, update and delete case'
);

select * from finish();

rollback;
