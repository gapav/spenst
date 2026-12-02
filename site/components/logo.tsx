import Link from "next/link";

/**
 * Kaun, the K of the Younger Futhark — the runes of Viking-age Norway: a stave
 * with one branch rising up and forward, the climb in one stroke (decision 33).
 * Straight strokes and square cuts, because runes were cut, not drawn. In
 * `currentColor`; the classes colour it brass (`--mark`).
 *
 * At 32 px and up it sits in a thin ring. Below that the ring disappears, so
 * `plain` drops it and makes the rune heavier.
 */
export function LogoMark({ className = "spenst-logo-mark", plain = false }: { className?: string; plain?: boolean }) {
  if (plain) return <svg aria-hidden="true" viewBox="0 0 48 48" className={className}>
    <path d="M16 4 V44 M16 28 L37 7" fill="none" stroke="currentColor" strokeWidth="7" strokeLinecap="butt" strokeLinejoin="miter" />
  </svg>;
  return <svg aria-hidden="true" viewBox="0 0 48 48" className={className}>
    <circle cx="24" cy="24" r="22.5" fill="none" stroke="currentColor" strokeWidth="2" />
    <path d="M20 10 V38 M20 25 L32 13" fill="none" stroke="currentColor" strokeWidth="3.75" strokeLinecap="butt" strokeLinejoin="miter" />
  </svg>;
}

/**
 * “klyv” as the logo sets it: Inter Tight 600, lowercase, with the k and the l
 * cut at the rune’s angle (`.spenst-logo-word .cut`). In running text the name
 * is plain type.
 */
export function Wordmark() {
  return <span className="spenst-logo-word" aria-hidden="true"><span className="cut">k</span><span className="cut">l</span>yv</span>;
}

/** The lockup: the mark beside the word, 34 px to 26 px, 9 px apart. */
export function Logo({ compact = false, href = "/" }: { compact?: boolean; href?: string | null }) {
  const content = <><LogoMark />{!compact && <Wordmark />}</>;
  if (href === null) return <span className="spenst-logo" role="img" aria-label="KlyV">{content}</span>;
  return <Link href={href} className="spenst-logo" aria-label="KlyV home">{content}</Link>;
}
