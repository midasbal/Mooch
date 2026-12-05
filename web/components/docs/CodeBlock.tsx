import { CopyButton } from "@/components/CopyButton";
import styles from "./docs.module.css";

export function CodeBlock({ code, lang }: { code: string; lang?: string }) {
  return (
    <div className={styles.code}>
      <div className={styles.codeHead}>
        <span>{lang || "text"}</span>
        <CopyButton value={code} label="Copy" ariaLabel={`Copy this ${lang || "code"} block`} />
      </div>
      <pre tabIndex={0}>
        <code>{code}</code>
      </pre>
    </div>
  );
}
