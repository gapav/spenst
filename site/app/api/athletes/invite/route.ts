import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { cleanInviteEmail, type AthleteAccount } from "@/lib/athlete-access";

/**
 * Invites an athlete to sign in (POST) and removes their access (DELETE)
 * — issue #27, decisions 29–31. Ported from Grep's
 * `~/code/plannr/site/app/api/admin/auth-link/route.ts`, with the same
 * boundary: the caller's token is checked with a user-scoped client, the
 * caller must be a coach on every team the athlete is rostered on
 * (`can_manage_athlete_account`, through that client — for an athlete on one
 * team that is `can_access_athlete`; for a shared athlete it stops one team
 * opening the other's plan to a mailbox of its choosing), and only then is Röskr's one server-side
 * secret, `SUPABASE_SECRET_KEY`, used to create or delete the auth user and
 * set `athletes.profile_id` — a column no browser can write.
 *
 * POST `{ athleteId, email, resend? }`: creates the user, sends Supabase's
 * “Invite” email (its template points at `/sign-in`, where the athlete asks
 * for a code), confirms the address so the code works, and links it.
 * `resend: true` re-invites an athlete who has not signed in yet, to the
 * same or a corrected address.
 * DELETE `{ athleteId }`: unlinks the account, and deletes the auth user
 * unless it has another role.
 */

type Json = Record<string, unknown>;
const reply = (status: number, body: Json) => Response.json(body, { status });
const refuse = (status: number, error: string) => reply(status, { error });

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const serverOnly = { auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false } };

type Gate = { admin: SupabaseClient; athlete: { id: string; display_name: string; profile_id: string | null }; body: Json } | { response: Response };

/** Everything both methods check before the secret key is used. */
async function gate(request: Request): Promise<Gate> {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const publishableKey = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
  const secretKey = process.env.SUPABASE_SECRET_KEY;
  if (!url || !publishableKey) return { response: refuse(503, "Röskr isn’t connected to Supabase, so there are no accounts to invite (demo mode).") };
  if (!secretKey) return { response: refuse(503, "Inviting athletes needs SUPABASE_SECRET_KEY on the server. Add it to site/.env.local and restart.") };

  const token = request.headers.get("authorization")?.match(/^Bearer\s+(.+)$/i)?.[1]?.trim();
  if (!token) return { response: refuse(401, "Sign in first.") };
  const asCaller = createClient(url, publishableKey, { ...serverOnly, global: { headers: { Authorization: `Bearer ${token}` } } });
  const { data: caller, error: callerError } = await asCaller.auth.getUser(token);
  if (callerError || !caller.user) return { response: refuse(401, "Your session has expired. Sign in again.") };

  let body: Json;
  try { body = await request.json() as Json; } catch { return { response: refuse(400, "The request wasn’t JSON.") }; }
  if (!body || typeof body !== "object") return { response: refuse(400, "The request wasn’t JSON.") };
  const athleteId = typeof body.athleteId === "string" ? body.athleteId : "";
  if (!UUID.test(athleteId)) return { response: refuse(400, "No such athlete.") };

  // As the caller: a coach on every team the athlete is rostered on.
  const { data: allowed, error: accessError } = await asCaller.rpc("can_manage_athlete_account", { target_athlete_id: athleteId });
  if (accessError) return { response: refuse(502, "Couldn’t check your access. Try again.") };
  if (allowed !== true) return { response: refuse(403, "Only a coach on every team the athlete is on can manage their sign-in access.") };

  const admin = createClient(url, secretKey, serverOnly);
  const { data: athlete, error: athleteError } = await admin.from("athletes").select("id, display_name, profile_id").eq("id", athleteId).maybeSingle();
  if (athleteError) return { response: refuse(502, "Couldn’t read the athlete. Try again.") };
  if (!athlete) return { response: refuse(404, "No such athlete.") };
  return { admin, athlete, body };
}

/** Does this login hold a role? Decision 31: one account, one role. */
async function rolesOf(admin: SupabaseClient, profileId: string) {
  const [{ count: memberships, error: membershipError }, { count: athletes, error: athleteError }] = await Promise.all([
    admin.from("team_memberships").select("profile_id", { count: "exact", head: true }).eq("profile_id", profileId),
    admin.from("athletes").select("id", { count: "exact", head: true }).eq("profile_id", profileId),
  ]);
  if (membershipError || athleteError) throw new Error("roles");
  return { coach: (memberships ?? 0) > 0, athlete: (athletes ?? 0) > 0 };
}

export async function POST(request: Request) {
  const checked = await gate(request);
  if ("response" in checked) return checked.response;
  const { admin, athlete, body } = checked;

  const cleaned = cleanInviteEmail(body.email);
  if ("problem" in cleaned) return refuse(400, cleaned.problem);
  const { email } = cleaned;
  const resend = body.resend === true;

  // Already linked: only a re-invite of someone who has never signed in.
  let previous: string | null = null;
  if (athlete.profile_id) {
    if (!resend) return refuse(409, "This athlete already has an account.");
    const { data: linked, error } = await admin.auth.admin.getUserById(athlete.profile_id);
    if (error && error.status !== 404) return refuse(502, "Couldn’t read the athlete’s account. Try again.");
    if (linked?.user?.last_sign_in_at) return refuse(409, "This athlete has already signed in, so there is no invite to resend.");
    previous = athlete.profile_id;
  }

  // The address must be free (decision 31): not a coach's, not another athlete's.
  const { data: owner, error: ownerError } = await admin.from("profiles").select("id").eq("email", email).maybeSingle();
  if (ownerError) return refuse(502, "Couldn’t check the address. Try again.");
  if (owner && owner.id !== previous) {
    try {
      const roles = await rolesOf(admin, owner.id);
      if (roles.coach) return refuse(409, "That address belongs to a coach. An athlete needs their own.");
      if (roles.athlete) return refuse(409, "That address already belongs to another athlete.");
    } catch { return refuse(502, "Couldn’t check the address. Try again."); }
    // A login with no role — left by a deleted athlete, or a removal whose
    // delete failed — gives access to nothing: it goes, and the address is free.
    const { error } = await admin.auth.admin.deleteUser(owner.id);
    if (error && error.status !== 404) return refuse(409, "That address already has a Röskr login that couldn’t be cleared. Ask the administrator.");
  }

  // A re-invite starts over: the unanswered login goes, then a fresh one is made.
  if (previous) {
    try { if ((await rolesOf(admin, previous)).coach) return refuse(409, "This athlete’s login is also a coach’s; remove it by hand."); }
    catch { return refuse(502, "Couldn’t read the athlete’s account. Try again."); }
    const { error } = await admin.auth.admin.deleteUser(previous);
    if (error && error.status !== 404) return refuse(502, "Couldn’t replace the old invite. Try again.");
    // Deleting the user unlinked it (on delete set null); this makes sure.
    await admin.from("athletes").update({ profile_id: null }).eq("id", athlete.id).eq("profile_id", previous);
  }

  const siteUrl = (process.env.NEXT_PUBLIC_SITE_URL || new URL(request.url).origin).replace(/\/+$/, "");
  // The profile trigger takes full_name from here: the minimised «Firstname L.», never a full name.
  const { data: invited, error: inviteError } = await admin.auth.admin.inviteUserByEmail(email, { data: { full_name: athlete.display_name }, redirectTo: `${siteUrl}/sign-in` });
  if (inviteError || !invited.user) return refuse(502, `Couldn’t send the invite: ${inviteError?.message ?? "no user came back"}.`);
  const userId = invited.user.id;
  // Delete what this request made — unless a concurrent invite to the same
  // address got the same user and linked it first.
  const undo = async (status: number, message: string) => {
    const { count } = await admin.from("athletes").select("id", { count: "exact", head: true }).eq("profile_id", userId);
    if (!count) await admin.auth.admin.deleteUser(userId);
    return refuse(status, message);
  };

  // Confirmed now, so a code works at /sign-in without the invite link (email_confirm: true).
  const { error: confirmError } = await admin.auth.admin.updateUserById(userId, { email_confirm: true });
  if (confirmError) return undo(502, "Couldn’t finish the account. Try again.");

  const { data: linked, error: linkError } = await admin.from("athletes").update({ profile_id: userId }).eq("id", athlete.id).is("profile_id", null).select("id");
  if (linkError) return undo(502, "Couldn’t link the account to the athlete. Try again.");
  if (!linked?.length) return undo(409, "This athlete was given an account a moment ago. Reload.");

  const account: AthleteAccount = { profileId: userId, email, lastSignInAt: null };
  return reply(200, { account });
}

export async function DELETE(request: Request) {
  const checked = await gate(request);
  if ("response" in checked) return checked.response;
  const { admin, athlete } = checked;
  const profileId = athlete.profile_id;
  if (!profileId) return refuse(409, "This athlete has no account.");

  const { error: unlinkError } = await admin.from("athletes").update({ profile_id: null }).eq("id", athlete.id).eq("profile_id", profileId);
  if (unlinkError) return refuse(502, "Couldn’t remove the access. Try again.");

  // RLS follows the link, so access ended above. The login itself goes too
  // unless it holds another role (it should not: decision 31).
  let deleted = false;
  try {
    const roles = await rolesOf(admin, profileId);
    if (!roles.coach && !roles.athlete) {
      const { error } = await admin.auth.admin.deleteUser(profileId);
      deleted = !error || error.status === 404;
    }
  } catch { /* unlinked is what matters; the login stays, with no role */ }
  return reply(200, { removed: true, deletedLogin: deleted });
}
