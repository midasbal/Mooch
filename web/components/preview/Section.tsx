import type { ReactNode } from "react";

export function Section({
  id,
  n,
  title,
  lede,
  children,
}: {
  id: string;
  n: string;
  title: string;
  lede?: string;
  children: ReactNode;
}) {
  return (
    <section id={id} className="section" aria-labelledby={`${id}-title`}>
      <div className="wrap">
        <p className="eyebrow">{n.padStart(2, "0")}</p>
        <h2 id={`${id}-title`} className="h2">
          {title}
        </h2>
        {lede ? <p className="lede">{lede}</p> : null}
        {children}
      </div>
    </section>
  );
}
