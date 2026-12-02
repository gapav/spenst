import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

/**
 * The invite route against a mocked Supabase: one fake for the caller's
 * client (publishable key) and one for the admin client (secret key), told
 * apart by the key `createClient` is given.
 */

const ATHLETE = "20000000-0000-4000-8000-000000000001";
const OTHER = "20000000-0000-4000-8000-000000000002";

type Row = Record<string, unknown>;
const state = {
  validToken: "good-token",
  canAccess: new Set<string>([ATHLETE]),
  athletes: [] as Row[],
  profiles: [] as Row[],
  memberships: [] as Row[],
  users: new Map<string, { id: string; email: string; last_sign_in_at: string | null; confirmed: boolean; data?: Row }>(),
  invites: [] as { email: string; options: Row }[],
  deleted: [] as string[],
  nextId: 1,
};

function query(table: string) {
  const rows = () => (state as unknown as Record<string, Row[]>)[table === "team_memberships" ? "memberships" : table];
  const filters: ((row: Row) => boolean)[] = [];
  let patch: Row | null = null;
  let head = false;
  const run = () => {
    const matched = rows().filter((row) => filters.every((filter) => filter(row)));
    if (patch) matched.forEach((row) => Object.assign(row, patch));
    return matched;
  };
  const builder = {
    select(_columns?: string, options?: { head?: boolean }) { head = Boolean(options?.head); return builder; },
    update(values: Row) { patch = values; return builder; },
    eq(column: string, value: unknown) { filters.push((row) => String(row[column]).toLowerCase() === String(value).toLowerCase()); return builder; },
    is(column: string, value: unknown) { filters.push((row) => (row[column] ?? null) === value); return builder; },
    maybeSingle() { const found = run(); return Promise.resolve({ data: found[0] ?? null, error: null }); },
    then(resolve: (value: unknown) => void) {
      const found = run();
      resolve(head ? { count: found.length, error: null } : { data: found, error: null });
    },
  };
  return builder;
}

const adminClient = {
  from: query,
  auth: {
    admin: {
      async getUserById(id: string) { const user = state.users.get(id); return user ? { data: { user }, error: null } : { data: { user: null }, error: { status: 404, message: "User not found" } }; },
      async inviteUserByEmail(email: string, options: Row) {
        state.invites.push({ email, options });
        const id = `00000000-0000-4000-8000-${String(state.nextId++).padStart(12, "0")}`;
        state.users.set(id, { id, email, last_sign_in_at: null, confirmed: false, data: options.data as Row });
        state.profiles.push({ id, email, full_name: (options.data as Row).full_name });
        return { data: { user: { id } }, error: null };
      },
      async updateUserById(id: string, attributes: Row) { const user = state.users.get(id)!; if (attributes.email_confirm) user.confirmed = true; return { data: { user }, error: null }; },
      async deleteUser(id: string) {
        state.deleted.push(id); state.users.delete(id);
        state.profiles = state.profiles.filter((profile) => profile.id !== id);
        state.athletes.forEach((athlete) => { if (athlete.profile_id === id) athlete.profile_id = null; });
        return { data: {}, error: null };
      },
    },
  },
};

function callerClient(token: string | undefined) {
  return {
    auth: { async getUser(given: string) { return given === state.validToken && token === `Bearer ${given}` ? { data: { user: { id: "coach" } }, error: null } : { data: { user: null }, error: { status: 401, message: "bad jwt" } }; } },
    async rpc(name: string, args: { target_athlete_id: string }) { expect(name).toBe("can_manage_athlete_account"); return { data: state.canAccess.has(args.target_athlete_id), error: null }; },
  };
}

vi.mock("@supabase/supabase-js", () => ({
  createClient: (_url: string, key: string, options?: { global?: { headers?: Record<string, string> } }) =>
    key === "sb_secret_test" ? adminClient : callerClient(options?.global?.headers?.Authorization),
}));

const { POST, DELETE } = await import("./route");

const call = (method: "POST" | "DELETE", body: unknown, token: string | null = state.validToken) =>
  (method === "POST" ? POST : DELETE)(new Request("http://localhost:3001/api/athletes/invite", {
    method, headers: { "content-type": "application/json", ...(token ? { authorization: `Bearer ${token}` } : {}) }, body: JSON.stringify(body),
  }));

beforeEach(() => {
  vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "https://example.supabase.co");
  vi.stubEnv("NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", "sb_publishable_test");
  vi.stubEnv("SUPABASE_SECRET_KEY", "sb_secret_test");
  vi.stubEnv("NEXT_PUBLIC_SITE_URL", "https://roskr.example");
  state.canAccess = new Set([ATHLETE]);
  state.athletes = [{ id: ATHLETE, display_name: "Ida K.", profile_id: null }, { id: OTHER, display_name: "Ola N.", profile_id: null }];
  state.profiles = [{ id: "coach-profile", email: "coach@club.no" }];
  state.memberships = [{ profile_id: "coach-profile", team_id: "team-a" }];
  state.users = new Map([["coach-profile", { id: "coach-profile", email: "coach@club.no", last_sign_in_at: "2026-11-30T10:00:00Z", confirmed: true }]]);
  state.invites = []; state.deleted = []; state.nextId = 1;
});
afterEach(() => { vi.unstubAllEnvs(); });

describe("POST /api/athletes/invite", () => {
  it("refuses without a token (401)", async () => {
    const response = await call("POST", { athleteId: ATHLETE, email: "ida@club.no" }, null);
    expect(response.status).toBe(401);
    expect(state.invites).toHaveLength(0);
  });

  it("refuses an invalid token (401)", async () => {
    expect((await call("POST", { athleteId: ATHLETE, email: "ida@club.no" }, "forged")).status).toBe(401);
  });

  it("refuses a coach who is not on the athlete’s team (403)", async () => {
    const response = await call("POST", { athleteId: OTHER, email: "ola@club.no" });
    expect(response.status).toBe(403);
    expect(state.invites).toHaveLength(0);
  });

  it("refuses an athlete who already has an account (409)", async () => {
    state.athletes[0].profile_id = "linked";
    state.users.set("linked", { id: "linked", email: "ida@club.no", last_sign_in_at: null, confirmed: true });
    const response = await call("POST", { athleteId: ATHLETE, email: "new@club.no" });
    expect(response.status).toBe(409);
    expect(state.invites).toHaveLength(0);
  });

  it("refuses a coach’s email (409)", async () => {
    const response = await call("POST", { athleteId: ATHLETE, email: "Coach@Club.no" });
    expect(response.status).toBe(409);
    expect((await response.json()).error).toMatch(/coach/);
    expect(state.invites).toHaveLength(0);
  });

  it("refuses another athlete’s email (409)", async () => {
    state.profiles.push({ id: "ola-login", email: "ola@club.no" });
    state.athletes[1].profile_id = "ola-login";
    const response = await call("POST", { athleteId: ATHLETE, email: "ola@club.no" });
    expect(response.status).toBe(409);
    expect((await response.json()).error).toMatch(/another athlete/);
  });

  it("clears a login with no role and invites to that address", async () => {
    state.profiles.push({ id: "orphan", email: "ida@club.no" });
    state.users.set("orphan", { id: "orphan", email: "ida@club.no", last_sign_in_at: null, confirmed: true });
    const response = await call("POST", { athleteId: ATHLETE, email: "ida@club.no" });
    expect(response.status).toBe(200);
    expect(state.deleted).toEqual(["orphan"]);
    expect(state.athletes[0].profile_id).toBe((await response.json()).account.profileId);
  });

  it("refuses a malformed email (400)", async () => {
    expect((await call("POST", { athleteId: ATHLETE, email: "ida@club" })).status).toBe(400);
  });

  it("answers 503 with a clear message when the secret key is missing", async () => {
    vi.stubEnv("SUPABASE_SECRET_KEY", "");
    const response = await call("POST", { athleteId: ATHLETE, email: "ida@club.no" });
    expect(response.status).toBe(503);
    expect((await response.json()).error).toMatch(/SUPABASE_SECRET_KEY/);
  });

  it("creates the user, confirmed, with the minimised name, and sets profile_id", async () => {
    const response = await call("POST", { athleteId: ATHLETE, email: " Ida@Club.no " });
    expect(response.status).toBe(200);
    const { account } = await response.json();
    expect(account).toMatchObject({ email: "ida@club.no", lastSignInAt: null });
    expect(state.invites).toEqual([{ email: "ida@club.no", options: { data: { full_name: "Ida K." }, redirectTo: "https://roskr.example/sign-in" } }]);
    expect(state.users.get(account.profileId)?.confirmed).toBe(true);
    expect(state.athletes[0].profile_id).toBe(account.profileId);
  });

  it("re-invites an athlete who has not signed in, replacing the old login", async () => {
    const first = await (await call("POST", { athleteId: ATHLETE, email: "ida@club.no" })).json();
    const response = await call("POST", { athleteId: ATHLETE, email: "ida.k@club.no", resend: true });
    expect(response.status).toBe(200);
    const { account } = await response.json();
    expect(state.deleted).toEqual([first.account.profileId]);
    expect(state.athletes[0].profile_id).toBe(account.profileId);
    expect(account.email).toBe("ida.k@club.no");
  });

  it("does not resend to an athlete who has signed in (409)", async () => {
    const { account } = await (await call("POST", { athleteId: ATHLETE, email: "ida@club.no" })).json();
    state.users.get(account.profileId)!.last_sign_in_at = "2026-12-01T09:00:00Z";
    expect((await call("POST", { athleteId: ATHLETE, email: "ida@club.no", resend: true })).status).toBe(409);
    expect(state.deleted).toHaveLength(0);
  });
});

describe("DELETE /api/athletes/invite", () => {
  it("refuses a coach who is not on the athlete’s team (403)", async () => {
    state.athletes[1].profile_id = "ola-login";
    expect((await call("DELETE", { athleteId: OTHER })).status).toBe(403);
    expect(state.athletes[1].profile_id).toBe("ola-login");
  });

  it("unlinks the account and deletes the login", async () => {
    const { account } = await (await call("POST", { athleteId: ATHLETE, email: "ida@club.no" })).json();
    const response = await call("DELETE", { athleteId: ATHLETE });
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ removed: true, deletedLogin: true });
    expect(state.athletes[0].profile_id).toBeNull();
    expect(state.deleted).toEqual([account.profileId]);
  });

  it("keeps a login that also has a coach role", async () => {
    state.athletes[0].profile_id = "coach-profile";
    const response = await call("DELETE", { athleteId: ATHLETE });
    expect(await response.json()).toEqual({ removed: true, deletedLogin: false });
    expect(state.athletes[0].profile_id).toBeNull();
    expect(state.deleted).toHaveLength(0);
  });

  it("refuses an athlete with no account (409)", async () => {
    expect((await call("DELETE", { athleteId: ATHLETE })).status).toBe(409);
  });
});
