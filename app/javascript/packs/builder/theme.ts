// Motzi Design System tokens for the menu builder.
//
// The admin stylesheet defines these as CSS custom properties on :root; each
// one carries its hex value as a fallback, so the builder looks the same on a
// page that doesn't define them.
export const theme = {
  purple: "var(--motzi-purple, #352C63)",
  red: "var(--motzi-red, #D5482C)",
  cream: "var(--motzi-cream, #FFEED6)",
  ink: "var(--motzi-ink, #2E2927)",
  inkSoft: "var(--motzi-ink-soft, #6B615B)",
  wheat: "var(--motzi-wheat, #F7E4C6)",
  line: "var(--motzi-line, #E9DCC6)",
  crust: "var(--motzi-crust, #B8793A)",
  white: "#fff",
  // a failed save, a refused delete: red-tinted wheat
  errorFill: "#FBE3DC",
  success: "#2F7D4F",
  tap: "44px",
  radius: "3px",
  cardRadius: "6px",
  font: '"Raleway", "Helvetica Neue", Arial, sans-serif',
  accent: '"Oswald", "Arial Narrow", Arial, sans-serif',
} as const;

// One column up to this width; below `phone` rows wrap and controls grow.
export const phone = "@media (max-width: 680px)";
export const touch = "@media (pointer: coarse)";
