// Motzi Design System for the Pizza tab (#489): purple headings, red only for
// the money action, Wheat for selected fills, Crust for pre-order accents,
// Ink Soft for secondary text, Oswald for buttons, prices and stamps, 44px
// tap targets, pill chips for "pick one".
import styled, { css } from "styled-components";

export const PURPLE = "#352C63";
export const RED = "#D5482C";
export const CREAM = "#FFEED6";
export const WHEAT = "#F7E4C6";
export const CRUST = "#B8793A";
export const INK = "#2E2927";
export const INK_SOFT = "#6B615B";
export const LINE = "#E9DCC6";
// the canvas's --motzi-line-strong (chip and option edges); not in the SCSS yet
export const LINE_STRONG = "#CDBB9E";
export const GREEN = "#2F6B3A";

const oswald = css`
  font-family: "Oswald", sans-serif;
  text-transform: uppercase;
  letter-spacing: 0.05rem;
`;

export const Tab = styled.div`
  display: flex;
  flex-direction: column;
  gap: 28px;
  font-family: "Raleway", sans-serif;
  font-weight: 400;
  color: ${INK};
`;

// The Pizza tab's purple banner (#489), holding the shared Title
// (variant="band"): name and pickup schedule in white
export const Band = styled.div`
  background: ${PURPLE};
  color: white;
  padding: 20px 16px;
  border-radius: 4px;
  display: flex;
  flex-direction: column;
  gap: 8px;
  h2 {
    color: white;
    margin: 0;
    font-size: 1.6rem;
  }
`;

// The week's description (the menu note) inside the purple band: white
// text with a hairline above it, links underlined and white
export const BandNote = styled.div`
  border-top: 1px solid rgba(255, 255, 255, 0.35);
  padding-top: 10px;
  margin-top: 4px;
  text-align: center;
  .bakers-note {
    color: white;
    font-size: 0.9rem;
    line-height: 1.45;
  }
  .bakers-note p:last-child {
    margin-bottom: 0;
  }
  a,
  a:hover {
    color: white;
    text-decoration: underline;
  }
`;

export const Section = styled.section`
  display: flex;
  flex-direction: column;
  gap: 14px;
`;

export const Title = styled.h3<{ $muted?: boolean }>`
  margin: 0;
  font-size: 1.35rem;
  color: ${({ $muted }) => ($muted ? INK_SOFT : PURPLE)};
  /* a little room above when a pie up top scrolls you to step 1 */
  scroll-margin-top: 40px;
  &:focus {
    outline: none;
  }
`;

export const Small = styled.p<{ $soft?: boolean }>`
  margin: 0;
  font-size: 0.9rem;
  color: ${({ $soft }) => ($soft ? INK_SOFT : INK)};
`;

export const Callout = styled.div`
  background: ${WHEAT};
  border-radius: 6px;
  padding: 16px;
  display: flex;
  flex-direction: column;
  gap: 6px;
  strong {
    color: ${PURPLE};
    font-size: 1.05rem;
  }
  p {
    margin: 0;
    font-size: 0.9rem;
  }
`;

export const Showcase = styled.div`
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 10px;
`;

// A pie in "This week's pies". With the order form open it's a button that
// takes you down to picking a time ($clickable).
export const ShowcaseCard = styled.div<{ $clickable?: boolean }>`
  border: 1px solid ${LINE};
  border-radius: 6px;
  padding: 12px;
  display: flex;
  flex-direction: column;
  gap: 6px;
  align-items: flex-start;
  background: white;
  color: ${INK};
  font: inherit;
  text-align: left;
  ${({ $clickable }) =>
    $clickable &&
    css`
      cursor: pointer;
      &:hover {
        border-color: ${CRUST};
      }
      &:focus-visible {
        outline: 2px solid ${PURPLE};
        outline-offset: 2px;
      }
    `}
  img,
  svg {
    width: 100%;
    height: 96px;
    object-fit: cover;
    border-radius: 4px;
  }
  strong {
    font-size: 1.05rem;
    line-height: 1.25;
  }
  small {
    color: ${INK_SOFT};
    font-size: 0.85rem;
  }
`;

// A pie's description in the order form: two lines, then "more"
export const Description = styled.div`
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  margin-top: -6px;
`;

export const Clamp = styled.p<{ $open: boolean }>`
  margin: 0;
  font-size: 0.9rem;
  color: ${INK_SOFT};
  ${({ $open }) =>
    !$open &&
    css`
      display: -webkit-box;
      -webkit-box-orient: vertical;
      -webkit-line-clamp: 2;
      line-clamp: 2;
      overflow: hidden;
    `}
`;

export const MoreButton = styled.button`
  border: none;
  background: none;
  padding: 4px 0;
  min-height: 32px;
  font-size: 0.9rem;
  color: ${PURPLE};
  text-decoration: underline;
  text-underline-offset: 3px;
  cursor: pointer;
`;

// The order form's steps. A little more room at the sides on a phone.
export const Steps = styled.div`
  display: flex;
  flex-direction: column;
  gap: 28px;
  @media (max-width: 576px) {
    padding: 0 8px;
  }
`;

export const Stamp = styled.span<{ $tone?: "vegan" | "sold" }>`
  ${oswald}
  display: inline-block;
  font-size: 0.75rem;
  padding: 0 6px;
  border: 2px solid ${({ $tone }) => ($tone === "vegan" ? GREEN : RED)};
  color: ${({ $tone }) => ($tone === "vegan" ? GREEN : RED)};
  transform: rotate(-6deg);
`;

export const Chips = styled.div<{ $columns?: number }>`
  display: ${({ $columns }) => ($columns ? "grid" : "flex")};
  grid-template-columns: ${({ $columns }) =>
    $columns ? `repeat(${$columns}, minmax(0, 1fr))` : "none"};
  flex-wrap: wrap;
  gap: 8px;
`;

// The ring around a selected chip or pay option: the border stays 1.5px in
// every state (only its color changes) and an inset shadow thickens it, so
// selecting never changes the box's size.
const selectedRing = css`
  border-color: ${CRUST};
  box-shadow: inset 0 0 0 1px ${CRUST};
`;
const CHIP_BORDER_WIDTH = "1.5px";

// A pill: pick one (day, time) or toggle (toppings). Its text doesn't change
// when it's picked either (chipState), so it keeps its width.
export const Chip = styled.button<{
  $on: boolean;
  $dashed?: boolean;
  $crossed?: boolean;
}>`
  min-height: 44px;
  padding: 4px 14px;
  border-radius: 999px;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  font-family: inherit;
  color: ${INK};
  cursor: pointer;
  background: ${({ $on }) => ($on ? WHEAT : "white")};
  border: ${CHIP_BORDER_WIDTH}
    ${({ $dashed }) => ($dashed ? "dashed" : "solid")} ${LINE_STRONG};
  ${({ $on }) => $on && selectedRing}
  ${({ $crossed }) =>
    $crossed &&
    css`
      text-decoration: line-through;
    `}
  &:disabled {
    cursor: default;
    opacity: 0.65;
  }
  .name {
    font-size: 0.9rem;
    line-height: 1.2;
  }
  .sub {
    ${oswald}
    font-size: 0.7rem;
    color: ${INK_SOFT};
    min-height: 1em;
  }
  .dots {
    margin-top: 4px;
  }
  .sub.warn {
    color: ${CRUST};
  }
`;

export const PieRow = styled.div`
  display: flex;
  flex-direction: column;
  gap: 10px;
  border-bottom: 1px solid ${LINE};
  padding-bottom: 12px;
  .head {
    display: flex;
    align-items: center;
    gap: 12px;
    min-height: 44px;
  }
  .name {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    font-size: 1.05rem;
  }
`;

export const PieToppings = styled.div`
  background: ${WHEAT};
  border-radius: 6px;
  padding: 10px 12px;
  display: flex;
  flex-direction: column;
  gap: 8px;
  .label {
    ${oswald}
    font-size: 0.75rem;
    color: ${INK_SOFT};
  }
`;

export const Stepper = styled.div`
  display: flex;
  align-items: center;
  gap: 4px;
  button {
    ${oswald}
    width: 44px;
    height: 44px;
    border-radius: 3px;
    border: 1.5px solid ${PURPLE};
    background: white;
    color: ${PURPLE};
    font-size: 1.2rem;
    cursor: pointer;
  }
  button:disabled {
    opacity: 0.4;
    cursor: not-allowed;
  }
  output {
    ${oswald}
    min-width: 28px;
    text-align: center;
    font-size: 1.1rem;
  }
`;

export const PayOptions = styled.div`
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 10px;
`;

export const PayOption = styled.button<{ $on: boolean }>`
  min-height: 64px;
  border-radius: 6px;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 2px;
  padding: 8px;
  font-family: inherit;
  color: ${INK};
  cursor: pointer;
  background: ${({ $on }) => ($on ? WHEAT : "white")};
  border: ${CHIP_BORDER_WIDTH} solid ${LINE_STRONG};
  ${({ $on }) => $on && selectedRing}
  .amount {
    ${oswald}
    font-size: 1.05rem;
  }
  .sub {
    font-size: 0.75rem;
    line-height: 1.3;
    color: ${INK_SOFT};
  }
  &:disabled {
    cursor: not-allowed;
    opacity: 0.6;
  }
`;

export const Bar = styled.div`
  border-top: 2px solid ${PURPLE};
  padding-top: 12px;
  display: flex;
  flex-direction: column;
  gap: 10px;
  .summary {
    display: flex;
    justify-content: space-between;
    gap: 8px;
    ${oswald}
  }
`;

export const ActionButton = styled.button`
  ${oswald}
  min-height: 48px;
  width: 100%;
  border: none;
  border-radius: 3px;
  background: ${RED};
  color: white;
  font-size: 1.05rem;
  cursor: pointer;
  &:disabled {
    background: ${LINE};
    color: ${INK_SOFT};
    cursor: not-allowed;
  }
`;

export const SecondaryButton = styled.button`
  ${oswald}
  min-height: 44px;
  padding: 0 16px;
  border-radius: 3px;
  background: white;
  color: ${PURPLE};
  border: 1.5px solid ${PURPLE};
  cursor: pointer;
`;

export const ErrorText = styled.p`
  margin: 0;
  color: ${RED};
  font-size: 0.95rem;
`;

export const Status = styled.p`
  margin: 0;
  border-left: 3px solid ${CRUST};
  background: ${WHEAT};
  padding: 10px 12px;
  border-radius: 2px;
`;

export const Booked = styled.div`
  border: 1.5px solid ${CRUST};
  border-radius: 6px;
  padding: 12px;
  display: flex;
  flex-direction: column;
  gap: 6px;
  ul {
    margin: 0;
    padding-left: 18px;
  }
  li {
    font-size: 0.9rem;
  }
`;

// Edit / Cancel under a booked order (#489)
export const BookedActions = styled.div`
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
  margin: 6px 0 4px;
`;

// A quiet action: words, no box, still a full tap target
export const TextButton = styled.button`
  ${oswald}
  min-height: 44px;
  padding: 0 4px;
  border: none;
  background: none;
  color: ${PURPLE};
  text-decoration: underline;
  cursor: pointer;
  &:disabled {
    color: ${INK_SOFT};
    cursor: not-allowed;
  }
`;

export const Field = styled.label`
  display: flex;
  flex-direction: column;
  gap: 4px;
  margin: 0;
  font-weight: 600;
  color: ${PURPLE};
  small {
    font-weight: 400;
    color: ${INK_SOFT};
  }
  textarea,
  input {
    font-weight: 400;
  }
`;
