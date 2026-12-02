import type { ReactNode } from "react";
import { HelpTip } from "./help-tip";

/**
 * Every page opens the same way: the team as a label, the title, at most one
 * line of status, and the page's actions on the right. How the page works goes
 * in `help`, behind a question mark beside the title — never in the
 * description.
 */
export function PageHeading({ eyebrow, title, description, help, actions }: { eyebrow?: ReactNode; title: string; description?: ReactNode; help?: ReactNode; actions?: ReactNode }) {
  return <header className="spenst-page-heading">
    <div className="spenst-heading-copy">
      {eyebrow && <p className="spenst-eyebrow">{eyebrow}</p>}
      <h1>{title}{help && <HelpTip label={`About ${title}`}>{help}</HelpTip>}</h1>
      {description && <p className="spenst-page-description">{description}</p>}
    </div>
    {actions && <div className="spenst-page-actions">{actions}</div>}
  </header>;
}
