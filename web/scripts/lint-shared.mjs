// Shared by lint-copy.mjs and lint-output.mjs.

// Is every shadow in a box-shadow value free of blur? Lengths are: x, y, blur, spread.
export function shadowHasBlur(value) {
  const v = value.trim();
  if (/^(none|initial|inherit|unset)$/i.test(v)) return false;
  // split on top-level commas
  const parts = [];
  let depth = 0;
  let cur = "";
  for (const ch of v) {
    if (ch === "(") depth++;
    if (ch === ")") depth--;
    if (ch === "," && depth === 0) {
      parts.push(cur);
      cur = "";
    } else cur += ch;
  }
  parts.push(cur);
  for (const p of parts) {
    const stripped = p
      .replace(/inset/gi, " ")
      .replace(/(?:rgba?|hsla?|oklch|oklab|color-mix|var)\([^)]*\)/gi, " ")
      .replace(/#[0-9a-f]{3,8}\b/gi, " ");
    const lengths = stripped.match(/-?\d*\.?\d+(?:px|em|rem)?/g) || [];
    if (lengths.length >= 3 && parseFloat(lengths[2]) !== 0) return true;
  }
  return false;
}

