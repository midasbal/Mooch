// The app's pages. `ready` is false for pages that are not built yet: the pill shows them as disabled, so the shell has its final
// shape and nothing links to a page that does not exist.
export interface AppPage {
  key: string;
  name: string;
  path: string;
  ready: boolean;
}

export const PAGES: AppPage[] = [
  { key: "overview", name: "Overview", path: "/app/", ready: true },
  { key: "feed", name: "Activity", path: "/app/feed/", ready: true },
  { key: "positions", name: "Positions", path: "/app/positions/", ready: true },
  { key: "vault", name: "Vault", path: "/app/vault/", ready: true },
  { key: "watcher", name: "Watcher", path: "/app/watcher/", ready: true },
  { key: "leader", name: "Leader", path: "/app/leader/", ready: true },
  { key: "setup", name: "Setup", path: "/app/setup/", ready: true },
];

export function pageFor(pathname: string | null): AppPage {
  const p = pathname ?? "/app/";
  return PAGES.find((x) => x.path !== "/app/" && p.startsWith(x.path)) ?? PAGES[0];
}
