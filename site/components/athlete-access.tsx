"use client";

import { KeyRound, Mail, RotateCw, UserX } from "lucide-react";
import { useState } from "react";
import { useSpenst } from "./app-provider";
import { HelpTip } from "./help-tip";
import { Button, Field, inputClass, Modal, Tag, type TagTone } from "./ui";
import { accessStatus, accessStatusLabels, type AccessStatus } from "@/lib/athlete-access";
import type { Athlete } from "@/lib/types";
import { formatDay } from "@/lib/utils";

const tones: Record<AccessStatus, TagTone> = { none: "neutral", invited: "apricot", active: "green" };

const messageOf = (caught: unknown, fallback: string) => caught instanceof Error ? caught.message : fallback;

/** No account / Invited / Active, as a tag (the roster column and the card). */
export function AccessStatusTag({ athlete }: { athlete: Athlete }) {
  const status = accessStatus(athlete.account);
  return <Tag tone={tones[status]}>{accessStatusLabels[status]}</Tag>;
}

/**
 * Whether the athlete can sign in, on their profile: invite them by email,
 * resend an unanswered invite, or remove their access (issue #27).
 */
export function AthleteAccessCard({ athlete }: { athlete: Athlete }) {
  const { inviteAthlete, removeAthleteAccess, isDemoMode } = useSpenst();
  const [dialog, setDialog] = useState<"invite" | "resend" | "remove" | null>(null);
  const [email, setEmail] = useState("");
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const [sent, setSent] = useState<string | null>(null);
  const status = accessStatus(athlete.account);

  const open = (kind: "invite" | "resend" | "remove") => { setEmail(athlete.account?.email ?? ""); setProblem(null); setSent(null); setDialog(kind); };
  const close = () => { setDialog(null); setProblem(null); };
  async function attempt(action: () => Promise<void>, fallback: string) {
    setBusy(true); setProblem(null);
    try { await action(); } catch (caught) { setProblem(messageOf(caught, fallback)); } finally { setBusy(false); }
  }

  return <section className="spenst-card p-5" aria-labelledby="access-heading">
    <div className="flex items-center gap-2">
      <h2 id="access-heading" className="flex items-center gap-2 text-base font-semibold"><KeyRound size={17} />Sign-in access</h2>
      <HelpTip label="About sign-in access">
        Invite sends the athlete an email to sign in to Röskr with a code; it is <em>Invited</em> until they first sign in, then <em>Active</em>. They only ever see their own results. Resend invite replaces an unanswered invite, to the same or a corrected address. Remove access signs them out of Röskr for good and deletes their login; their results stay.
      </HelpTip>
    </div>
    <p className="mt-3 flex flex-wrap items-center gap-2"><AccessStatusTag athlete={athlete} />
      {athlete.account?.email && <span className="text-sm text-[var(--ink-soft)]">{athlete.account.email}</span>}
    </p>
    {athlete.account?.lastSignInAt && <p className="mt-2 text-sm text-[var(--ink-soft)]">Last signed in {formatDay(athlete.account.lastSignInAt.slice(0, 10), { day: "numeric", month: "short", year: "numeric" })}</p>}
    {sent && <p role="status" className="mt-2 text-sm text-[var(--ink-soft)]">{sent}</p>}
    <div className="mt-4 flex flex-wrap gap-2">
      {status === "none" && <Button variant="secondary" size="sm" onClick={() => open("invite")}><Mail size={16} />Invite</Button>}
      {status === "invited" && <Button variant="secondary" size="sm" onClick={() => open("resend")}><RotateCw size={16} />Resend invite</Button>}
      {status !== "none" && <Button variant="ghost" size="sm" onClick={() => open("remove")}><UserX size={16} />Remove access</Button>}
    </div>

    <Modal open={dialog === "invite" || dialog === "resend"} size="sm" title={dialog === "resend" ? `Resend ${athlete.displayName}’s invite` : `Invite ${athlete.displayName}`} onClose={close}>
      <form className="grid gap-4" onSubmit={(event) => {
        event.preventDefault();
        void attempt(async () => {
          await inviteAthlete(athlete.id, email, { resend: dialog === "resend" });
          setSent(isDemoMode ? "Demo mode — no email was sent." : `Invite sent to ${email.trim().toLowerCase()}.`);
          close();
        }, "The invite wasn’t sent. Try again.");
      }}>
        <Field label="Athlete’s email address">
          <input type="email" className={inputClass} value={email} onChange={(event) => setEmail(event.target.value)} required autoFocus autoComplete="off" placeholder="athlete@example.com" />
        </Field>
        {problem && <p role="alert" className="text-sm text-[var(--danger)]">{problem}</p>}
        <div className="flex flex-wrap justify-end gap-2"><Button type="button" variant="ghost" onClick={close}>Cancel</Button><Button type="submit" disabled={busy}>{busy ? "Sending …" : dialog === "resend" ? "Resend invite" : "Send invite"}</Button></div>
      </form>
    </Modal>

    <Modal open={dialog === "remove"} size="sm" title={`Remove ${athlete.displayName}’s access`} onClose={close}>
      <div className="grid gap-4">
        <p className="text-sm">{athlete.displayName} can no longer sign in, and their login ({athlete.account?.email}) is deleted. Their results stay.</p>
        {problem && <p role="alert" className="text-sm text-[var(--danger)]">{problem}</p>}
        <div className="flex flex-wrap justify-end gap-2"><Button type="button" variant="ghost" onClick={close}>Keep</Button><Button type="button" variant="danger" disabled={busy} onClick={() => void attempt(async () => { await removeAthleteAccess(athlete.id); setSent(null); close(); }, "The access wasn’t removed. Try again.")}>Remove access</Button></div>
      </div>
    </Modal>
  </section>;
}
