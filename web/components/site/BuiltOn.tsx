"use client";

import { useState } from "react";
import { BUILT_ON, HONEST_LINE } from "@/lib/copy";
import styles from "./BuiltOn.module.css";

const HEIGHT = 22; // px; each logo is set by height only, so it is never stretched

function Row({ hidden }: { hidden?: boolean }) {
  return (
    <ul className={`${styles.list} ${hidden ? styles.dup : ""}`} aria-hidden={hidden ? true : undefined}>
      {BUILT_ON.map((b) => (
        <li key={b.name} className={styles.item}>
          {/* The logo carries the name; the name is text for screen readers. alt is empty so it is not read twice. */}
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img
            className={styles.logo}
            src={b.logo.src}
            alt=""
            height={b.height ?? HEIGHT}
            width={Math.round((b.logo.w / b.logo.h) * (b.height ?? HEIGHT))}
            style={b.height ? { height: b.height } : undefined}
            decoding="async"
          />
          {b.tag ? <span className={styles.tag}>{b.tag}</span> : null}
          <span className="sr">{b.name}</span>
        </li>
      ))}
    </ul>
  );
}

// An endless row, right to left. It pauses on hover and on keyboard focus (the pause button), and the button stops it for
// good. The second row is a copy for the loop and is hidden from screen readers. Under reduced motion it is one static row.
export function BuiltOn() {
  const [paused, setPaused] = useState(false);
  return (
    <section aria-label="Built on" className={styles.row}>
      <div className="wrap">
        <div className={styles.block} data-paused={paused ? "true" : "false"}>
          <div className={styles.bar}>
            <p className={styles.label}>Built on</p>
            <div className={styles.viewport}>
              <div className={styles.track}>
                <Row />
                <Row hidden />
              </div>
            </div>
            <div className={styles.ctl}>
              <button type="button" className={styles.pause} aria-pressed={paused} onClick={() => setPaused((p) => !p)}>
                {paused ? "Play" : "Pause"}
              </button>
            </div>
          </div>
        </div>
        <p className={styles.note}>Mooch is built on these. {HONEST_LINE}</p>
      </div>
    </section>
  );
}
