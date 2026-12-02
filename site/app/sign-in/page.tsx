"use client";

import { KeyRound, Mail } from "lucide-react";
import { useRouter, useSearchParams } from "next/navigation";
import { Suspense, useState } from "react";
import { useSpenst } from "@/components/app-provider";
import { Logo, LogoMark } from "@/components/logo";
import { Button, inputClass } from "@/components/ui";
import { internalPath } from "@/lib/auth";

function SignInForm() {
  const { signIn, isDemoMode } = useSpenst();
  const router = useRouter();
  const search = useSearchParams();
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const next = internalPath(search.get("next"));

  async function submit(event: React.FormEvent) {
    event.preventDefault();
    setLoading(true); setError(null);
    try { await signIn(email.trim().toLowerCase(), password); router.push(next); }
    catch (caught) { setError(caught instanceof Error ? caught.message : "Couldn’t sign in"); }
    finally { setLoading(false); }
  }

  return <div className="grid min-h-screen lg:grid-cols-[1.05fr_.95fr]">
    <section className="relative hidden overflow-hidden bg-[var(--chrome)] p-12 text-[var(--on-chrome)] lg:flex lg:flex-col">
      {/* The mark, large and cropped: the rune climbing out of the panel. */}
      <LogoMark className="pointer-events-none absolute -right-28 top-16 h-[34rem] w-[34rem] text-[var(--mark)] opacity-30" />
      <div className="relative"><Logo href={null} /></div>
      <div className="relative mt-auto max-w-xl">
        <p className="text-[length:var(--type-label)] font-bold uppercase tracking-[.08em] text-[var(--on-chrome-soft)]">Testing · power profiles · the season plan</p>
        <h1 className="mt-5 font-[family-name:var(--font-display-stack)] text-6xl font-semibold leading-[1.02] tracking-[-.035em]">Climb it,<br />step by step.</h1>
        <p className="mt-6 max-w-md text-lg leading-8 text-[var(--on-chrome-soft)]">Every test day shows where each athlete stands. The season plan sets the next step — for the whole squad, one week at a time.</p>
      </div>
    </section>
    <main className="grid place-items-center p-5 sm:p-10"><div className="w-full max-w-md">
      <div className="mb-10 lg:hidden"><Logo href={null} /></div>
      <p className="text-[length:var(--type-label)] font-bold uppercase tracking-[.08em] text-[var(--ink-soft)]">Welcome to KlyV</p>
      <h2 className="mt-3 font-[family-name:var(--font-display-stack)] text-[length:var(--type-display)] font-semibold tracking-[-.025em]">Sign in</h2>
      <p className="mt-3 leading-7 text-[var(--ink-soft)]">{isDemoMode ? "Demo mode — any email and any password open the demo." : "Use the email address and password your administrator gave you."}</p>
      <form className="mt-8 grid gap-4" onSubmit={submit}>
        <label className="grid gap-2 text-sm font-semibold">Email address<div className="relative"><Mail className="absolute left-3.5 top-3.5 text-[var(--ink-soft)]" size={18} /><input type="email" required autoComplete="username" value={email} onChange={(event) => setEmail(event.target.value)} className={`${inputClass} pl-10`} placeholder="coach@club.com" autoFocus /></div></label>
        <label className="grid gap-2 text-sm font-semibold">Password<div className="relative"><KeyRound className="absolute left-3.5 top-3.5 text-[var(--ink-soft)]" size={18} /><input type="password" required autoComplete="current-password" value={password} onChange={(event) => setPassword(event.target.value)} className={`${inputClass} pl-10`} placeholder="••••••••••" /></div></label>
        {error && <p role="alert" className="rounded-[var(--corner-md)] bg-[var(--danger-bg)] px-3 py-2 text-sm font-semibold text-[var(--danger)]">{error}</p>}
        <Button size="lg" disabled={loading}>{loading ? "Signing in …" : "Sign in"}</Button>
      </form>
    </div></main>
  </div>;
}

export default function SignInPage() { return <Suspense><SignInForm /></Suspense>; }
