/**
 * Athletes' accounts (issue #27, decisions 29–31): whether an athlete can sign
 * in, and the checks the invite route and the roster share.
 */

/** The login linked to an athlete (`athletes.profile_id`). The email lives in `profiles`, never on `athletes` (decision 30). */
export interface AthleteAccount {
  profileId: string;
  email: string;
  /** The last sign-in, ISO; `null` while the invite is unanswered. */
  lastSignInAt: string | null;
}

export type AccessStatus = "none" | "invited" | "active";

export const accessStatusLabels: Record<AccessStatus, string> = { none: "No account", invited: "Invited", active: "Active" };

/** No account; invited (linked, never signed in); or active. */
export function accessStatus(account: AthleteAccount | null | undefined): AccessStatus {
  if (!account) return "none";
  return account.lastSignInAt ? "active" : "invited";
}

// Deliberately plain: one @, something before it, a dotted domain after, no
// spaces. Supabase has the last word on delivery.
const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@.]+$/;

/** A typed address, trimmed and lower-cased, or why it can't be used. */
export function cleanInviteEmail(value: unknown): { email: string } | { problem: string } {
  const email = typeof value === "string" ? value.trim().toLowerCase() : "";
  if (!email) return { problem: "Enter the athlete’s email address." };
  if (email.length > 254 || !EMAIL.test(email)) return { problem: "That doesn’t look like an email address." };
  return { email };
}
