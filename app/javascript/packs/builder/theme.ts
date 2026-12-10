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
  // a pickup day an item isn't on: there, but out of the way
  faint: "#B5A892",
  white: "#fff",
  // pressed and hovered shades of the tokens above
  purpleLift: "#463A83",
  purpleDeep: "#2A2350",
  redDeep: "#B23A22",
  wheatSoft: "#FCF3E3",
  wheatDeep: "#F2D9B2",
  // a control's edge: a touch darker than a hairline so a white button
  // reads as a button on a white card
  lineStrong: "#D9C8AA",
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
// Hover styles only where there's a pointer that hovers: a tap on a phone
// would leave them stuck on.
export const hoverable = "@media (hover: hover)";
