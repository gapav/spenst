"use client";

import { KeyRound, Mail } from "lucide-react";
import { useRouter, useSearchParams } from "next/navigation";
import { Suspense, useEffect, useState } from "react";
import { useSpenst } from "@/components/app-provider";
import { Logo } from "@/components/logo";
import { Button, inputClass } from "@/components/ui";
import { internalPath } from "@/lib/auth";
import { cleanCode, RESEND_AFTER_SECONDS } from "@/lib/sign-in";

function SignInForm() {
  const { requestCode, verifyCode, isDemoMode } = useSpenst();
  const router = useRouter();
  const search = useSearchParams();
  const [step, setStep] = useState<"email" | "code">("email");
  const [email, setEmail] = useState("");
  const [code, setCode] = useState("");
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  // Seconds until another code may be asked for.
  const [wait, setWait] = useState(0);
  const next = internalPath(search.get("next"));

  useEffect(() => {
    if (wait <= 0) return;
    const timer = window.setTimeout(() => setWait((seconds) => seconds - 1), 1000);
    return () => window.clearTimeout(timer);
  }, [wait]);

  async function sendCode() {
    setLoading(true); setError(null);
    try {
      await requestCode(email.trim().toLowerCase());
      // The same screen whether or not the address has an account.
      setStep("code"); setCode(""); setWait(RESEND_AFTER_SECONDS);
    } catch (caught) { setError(caught instanceof Error ? caught.message : "Couldn’t send a code. Try again."); }
    finally { setLoading(false); }
  }

  async function submit(event: React.FormEvent) {
    event.preventDefault();
    if (step === "email") { await sendCode(); return; }
    setLoading(true); setError(null);
    try { await verifyCode(email.trim().toLowerCase(), code); router.push(next); }
    catch (caught) { setError(caught instanceof Error ? caught.message : "Couldn’t sign in"); }
    finally { setLoading(false); }
  }

  return <div className="grid min-h-screen lg:grid-cols-[1.05fr_.95fr]">
    <section className="relative hidden overflow-hidden bg-[var(--chrome)] p-12 text-[var(--on-chrome)] lg:flex lg:flex-col">
      <div className="absolute -right-24 top-24 h-96 w-96 rounded-full border-[3px] border-[var(--mark)]" />
      <div className="absolute bottom-[-13rem] left-[-8rem] h-[30rem] w-[30rem] rounded-full border-[1px] border-white/20" />
      <div className="relative"><Logo /></div>
      <div className="relative mt-auto max-w-xl">
        <p className="text-xs font-black uppercase tracking-[.2em] text-[var(--on-chrome-soft)]">Made for test day</p>
        <h1 className="mt-5 text-6xl font-black leading-[.98] tracking-[-.06em]">Explosive?<br />Now you<br />know.</h1>
        <p className="mt-6 max-w-md text-lg leading-8 text-white/60">Sprints, jumps and bar speed become one power profile per athlete — and a plan for what each of them needs.</p>
      </div>
    </section>
    <main className="grid place-items-center p-5 sm:p-10"><div className="w-full max-w-md">
      <div className="mb-10 lg:hidden"><Logo /></div>
      <p className="text-xs font-black uppercase tracking-[.17em] text-[var(--accent)]">Welcome to Röskr</p>
      <h2 className="mt-3 text-4xl font-black tracking-[-.055em]">Sign in.</h2>
      {step === "email"
        ? <p className="mt-4 leading-7 text-[var(--ink-soft)]">{isDemoMode ? "Demo mode — any email and any six digits open the demo." : "We email you a six-digit code. No password needed."}</p>
        : <p role="status" className="mt-4 leading-7 text-[var(--ink-soft)]">If <strong className="text-[var(--ink)]">{email.trim().toLowerCase()}</strong> has a Röskr account, a six-digit code is on its way. Check your email.</p>}
      <form className="mt-8 grid gap-4" onSubmit={submit}>
        {step === "email"
          ? <label className="grid gap-2 text-sm font-bold">Email address<div className="relative"><Mail className="absolute left-3.5 top-3.5 text-[var(--ink-soft)]" size={18} /><input type="email" required autoComplete="email" value={email} onChange={(event) => setEmail(event.target.value)} className={`${inputClass} pl-10`} placeholder="you@club.com" autoFocus /></div></label>
          : <label className="grid gap-2 text-sm font-bold">Code<div className="relative"><KeyRound className="absolute left-3.5 top-3.5 text-[var(--ink-soft)]" size={18} /><input required inputMode="numeric" autoComplete="one-time-code" pattern="[0-9 \-]*" maxLength={9} value={code} onChange={(event) => setCode(event.target.value)} className={`${inputClass} pl-10 tracking-[.3em]`} placeholder="123456" autoFocus /></div></label>}
        {error && <p role="alert" className="rounded-xl bg-[var(--danger-bg)] px-3 py-2 text-sm font-semibold text-[var(--danger)]">{error}</p>}
        <Button size="lg" disabled={loading || (step === "code" && !cleanCode(code))}>{step === "email"
          ? loading ? "Sending …" : <><Mail size={18} />Email me a code</>
          : loading ? "Signing in …" : <><KeyRound size={18} />Sign in</>}</Button>
        {step === "code" && <div className="flex flex-wrap items-center justify-between gap-2 text-sm">
          <button type="button" className="spenst-text-link" onClick={() => { setStep("email"); setError(null); setCode(""); }}>Use another address</button>
          <button type="button" className="spenst-text-link disabled:text-[var(--ink-faint)]" disabled={wait > 0 || loading} onClick={() => void sendCode()}>{wait > 0 ? `Send a new code in ${wait} s` : "Send a new code"}</button>
        </div>}
      </form>
    </div></main>
  </div>;
}

export default function SignInPage() { return <Suspense><SignInForm /></Suspense>; }
