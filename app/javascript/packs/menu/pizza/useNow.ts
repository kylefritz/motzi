// The time now, ticking every `ms` while `active` (a countdown, or pickup
// times closing during service). Still otherwise, so nothing re-renders.
import { useEffect, useState } from "react";

export default function useNow(active: boolean, ms = 1000) {
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    if (!active) return;
    const timer = setInterval(() => setNow(Date.now()), ms);
    return () => clearInterval(timer);
  }, [active, ms]);
  return now;
}
