// A tab left open across a deploy keeps running the old JavaScript: Safari
// can bring a /menu tab back days later from its cache and only refetch
// menu.json. On 12/14 one ran the code from before #570 and failed a $0
// holiday checkout three times (error_events #4178, #4179, #4180; #613).
//
// The page says which release its JavaScript came from
// (<meta name="motzi-release">, layouts/application) and menu.json says which
// release is live. When they differ, reload the page once to get the new code.
// At most once per release (sessionStorage), so a page cached somewhere with
// an old meta tag can't reload forever. Either value blank (dev, test): never.

const STORAGE_KEY = "motzi-reloaded-for-release";

export function pageRelease(doc: Document = document): string | null {
  return (
    doc.querySelector('meta[name="motzi-release"]')?.getAttribute("content") ||
    null
  );
}

type Env = {
  doc?: Document;
  storage?: Pick<Storage, "getItem" | "setItem"> | null;
  reload?: () => void;
};

const sessionStore = (): Env["storage"] => {
  try {
    return window.sessionStorage;
  } catch {
    return null; // storage blocked (private mode, embedded browsers)
  }
};

// Returns true when it reloaded the page (the caller can stop there).
export function reloadIfStale(
  serverRelease: string | null | undefined,
  {
    doc = document,
    storage = sessionStore(),
    reload = () => window.location.reload(),
  }: Env = {}
): boolean {
  const mine = pageRelease(doc);
  if (!serverRelease || !mine || serverRelease === mine) return false;
  // without storage we can't tell a second try from the first: don't risk a loop
  if (!storage) return false;
  if (storage.getItem(STORAGE_KEY) === serverRelease) return false;

  storage.setItem(STORAGE_KEY, serverRelease);
  console.log("menu: new release, reloading", mine, "→", serverRelease);
  reload();
  return true;
}
