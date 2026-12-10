import { useSyncExternalStore } from "react";

// The same width as `phone` in theme.ts. Below it an item row is a summary
// that opens, instead of a line of switches.
export const PHONE_QUERY = "(max-width: 680px)";

function subscribe(onChange: () => void) {
  const list = window.matchMedia?.(PHONE_QUERY);
  list?.addEventListener?.("change", onChange);
  return () => list?.removeEventListener?.("change", onChange);
}

export function usePhone(): boolean {
  return useSyncExternalStore(
    subscribe,
    () => window.matchMedia?.(PHONE_QUERY).matches ?? false,
    () => false
  );
}
