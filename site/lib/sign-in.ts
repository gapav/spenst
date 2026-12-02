/**
 * Signing in with a six-digit code sent by email (decision 29). Pure helpers
 * for `/sign-in` and the provider's `requestCode` / `verifyCode`.
 */

export const CODE_LENGTH = 6;
/** Seconds before another code may be requested. */
export const RESEND_AFTER_SECONDS = 60;

/** `" 123 456 "` → `"123456"`; `null` until it is six digits. */
export function cleanCode(value: string): string | null {
  const digits = value.replace(/[\s-]/g, "");
  return new RegExp(`^\\d{${CODE_LENGTH}}$`).test(digits) ? digits : null;
}

type AuthError = { status?: number; code?: string; message?: string } | null | undefined;

/**
 * What asking for a code tells the person. An address with no account gets
 * the same “check your email” as one with (sign-ups are closed, so Supabase
 * refuses it with a 4xx): nobody can learn who has an account. Only a rate
 * limit, a lost connection or a server fault is said out loud.
 */
export function codeRequestProblem(error: AuthError): string | null {
  if (!error) return null;
  if (error.status === 429 || error.code === "over_email_send_rate_limit" || error.code === "over_request_rate_limit") return "Too many codes asked for. Wait a minute and try again.";
  if (!error.status) return "Lost the connection. Check the network and try again.";
  if (error.status >= 500) return "Couldn’t send a code just now. Try again in a moment.";
  return null;
}

/** Why a code was refused. Supabase does not tell a wrong code from an expired one. */
export function verifyProblem(error: AuthError): string {
  if (!error) return "";
  if (error.status === 429 || error.code === "over_request_rate_limit") return "Too many tries. Wait a minute, then ask for a new code.";
  if (!error.status) return "Lost the connection. Check the network and try again.";
  if (error.code === "otp_expired") return "That code has expired or is wrong. Ask for a new one.";
  return "That code is wrong or has expired. Check it, or ask for a new one.";
}
