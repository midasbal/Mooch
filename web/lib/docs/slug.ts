/** The id of a heading: lower case, words joined by hyphens. Used by the generator (table of contents, search) and by the renderer, so they agree. */
export function slugify(s: string): string {
  return s
    .toLowerCase()
    .replace(/`/g, "")
    .replace(/&/g, " and ")
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "");
}
