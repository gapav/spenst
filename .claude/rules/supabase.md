---
paths:
  - "site/supabase/**"
---

# Migrations

- **A new file for every change**: `site/supabase/migrations/YYYYMMDDNNNN_name.sql`,
  after the latest. Check the ledger in `DEPLOYMENT.md` before touching an
  existing file — `applied` ones are immutable (a hook enforces it); write a
  forward migration instead.
- **Applied with `npm run db:push`** from `site/` (decision 21), which backs
  up, dry-runs and keeps Supabase's migration history. No raw `supabase db …`
  or `psql`; `npm run db:sql` for a one-off query.
- **Every new table**: `enable row level security`, then
  `revoke all … from anon, authenticated` and grant `authenticated` only the
  verbs it needs (column-level `grant update (…)` where only some columns may
  change).
- **Policies are `to authenticated` and built from the helpers**:
  `is_team_member`, `can_access_athlete`, `can_record_result`,
  `can_see_test_day`, `has_measurement_consent` (initial migration),
  `is_own_athlete`, `is_rostered_on`, `can_see_team` (programming). Inserts
  check ownership too (`created_by = auth.uid()`). Write a new helper rather
  than inlining a membership query in a policy.
- **Helpers** are `language sql stable security definer set search_path =
  public`, with `revoke all on function … from public, anon` and
  `grant execute … to authenticated`. RPCs that should obey RLS are
  `security invoker` (`import_ovr_rows`).
- **Atomic multi-row writes are RPCs** (`create_team`, `add_athlete`), not
  several client calls.
- **Privacy triggers stay intact**: `minimize_athlete_name`,
  `enforce_minimum_age`, and the consent-withdrawn trigger that deletes
  measurements. A new table holding athlete data gets the same minimisation.
- **Mirror the shape in the app**: types in `lib/types.ts`, loading and
  mutations in `components/app-provider.tsx` (with the demo branch), demo
  rows in `lib/demo-data.ts`.
- **Every migration adds its cases to the RLS suite**,
  `site/supabase/tests/rls.test.sql` (issue #10, the gate before athletes
  sign in): a new table goes into `rls_test.tables` with a select, insert,
  update and delete case, a new policy or grant gets a case for each actor
  it lets in or keeps out (coach, other team's coach, athlete, teammate,
  no-team user), and a new RPC a case for who may call it and what it
  refuses. Run it with `npm run db:test` (rolled back; fails on any
  `not ok`) after `db:push`. A hole you cannot close in the same change is
  a `todo_start('#issue …')` around its case plus a filed issue.
- **Finish the job**: `npm run db:bootstrap`, then `npm run db:push`, which
  updates the ledger in `DEPLOYMENT.md`, then `npm run db:test`. Say what was applied; if the push
  failed, say that, with its output.
