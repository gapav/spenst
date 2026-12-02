-- Röskr: athletes get accounts (issue #27, decisions 29, 30 and 31).
--
-- A coach invites an athlete from the roster through the server route
-- `app/api/athletes/invite`, which holds the secret key: it creates the auth
-- user and sets athletes.profile_id. Nothing here lets the browser link or
-- unlink an account — profile_id stays outside the column grant on athletes.
--
-- Decision 30: the athlete's email lives in auth.users / profiles, never on
-- athletes. A coach may read the profile (email and minimised name) of an
-- athlete they can access, and see whether that athlete has signed in yet,
-- so the roster can say No account / Invited / Active. Nothing else widens.
-- The route's own gate is can_manage_athlete_account (below), and a linked
-- profile's name is kept to the athlete's minimised display name.

-- True when the profile belongs to an athlete the caller can access.
create or replace function public.can_see_athlete_profile(target_profile_id uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists(
    select 1 from public.athletes athlete
    where athlete.profile_id = target_profile_id and public.can_access_athlete(athlete.id)
  )
$$;

create policy profiles_read_athlete on public.profiles for select to authenticated
  using (public.can_see_athlete_profile(id));

-- When each linked athlete the caller can access last signed in (null: invited,
-- never signed in). Reads auth.users, so it is security definer, and returns
-- nothing about an athlete the caller cannot access.
create or replace function public.athlete_sign_ins()
returns table (athlete_id uuid, last_sign_in_at timestamptz)
language sql stable security definer set search_path = public as $$
  select athlete.id, account.last_sign_in_at
  from public.athletes athlete
  join auth.users account on account.id = athlete.profile_id
  where public.can_access_athlete(athlete.id)
$$;

-- Who may invite, re-invite or remove an athlete's login: a coach on EVERY
-- team the athlete is rostered on. A login makes the athlete rostered on all
-- of them (is_rostered_on), so a coach on only one of two teams sharing an
-- athlete could otherwise invite their own mailbox and read the other team's
-- plan, or take over or remove a login the other team set up. For an athlete
-- on one team this is exactly “a coach on the athlete's team”.
create or replace function public.can_manage_athlete_account(target_athlete_id uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists(select 1 from public.team_athletes where athlete_id = target_athlete_id)
     and not exists(
       select 1 from public.team_athletes roster
       where roster.athlete_id = target_athlete_id and not public.is_team_member(roster.team_id)
     )
$$;

revoke all on function public.can_see_athlete_profile(uuid), public.athlete_sign_ins(), public.can_manage_athlete_account(uuid) from public, anon;
grant execute on function public.can_see_athlete_profile(uuid), public.athlete_sign_ins(), public.can_manage_athlete_account(uuid) to authenticated;

-- Coaches now read an athlete's profile, so its name must be the minimised
-- «Firstname L.», whatever is typed: a linked profile's full_name is always
-- the athlete's display_name (already minimised by minimize_athlete_name).
-- On the profile: an athlete renaming themselves gets their display name back.
create or replace function public.athlete_profile_name() returns trigger
language plpgsql security definer set search_path = public as $$
declare linked_name text;
begin
  select display_name into linked_name from public.athletes where profile_id = new.id;
  if linked_name is not null then new.full_name := linked_name; end if;
  return new;
end;
$$;
create trigger profiles_athlete_name before insert or update of full_name on public.profiles
  for each row execute function public.athlete_profile_name();

-- On the athlete: linking a login, or renaming the athlete, sets the name.
create or replace function public.sync_athlete_profile_name() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.profile_id is not null then
    update public.profiles set full_name = new.display_name where id = new.profile_id and full_name is distinct from new.display_name;
  end if;
  return new;
end;
$$;
create trigger athletes_sync_profile_name after insert or update of display_name, profile_id on public.athletes
  for each row execute function public.sync_athlete_profile_name();

revoke all on function public.athlete_profile_name(), public.sync_athlete_profile_name() from public, anon, authenticated;

-- No backfill: until this issue nothing linked a login to an athlete.

notify pgrst, 'reload schema';
