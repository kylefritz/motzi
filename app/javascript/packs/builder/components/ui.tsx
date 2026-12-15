// The builder's small kit: buttons, fields, chips. Styled to the Motzi Design
// System (theme.ts). Every rule is written `&&` so it wins over ActiveAdmin's
// own button and input styles, whatever the admin theme is doing.
import React from "react";
import styled, { css, keyframes } from "styled-components";
import { hoverable, phone, theme, touch } from "../theme";

export const focusRing = css`
  outline: 2px solid ${theme.purple};
  outline-offset: 2px;
`;

const buttonBase = css`
  && {
    display: inline-flex;
    align-items: center;
    justify-content: center;
    box-sizing: border-box;
    min-height: 32px;
    margin: 0;
    padding: 0 12px;
    border-radius: ${theme.radius};
    border: 1px solid transparent;
    background-image: none;
    box-shadow: none;
    text-shadow: none;
    font-family: ${theme.accent};
    font-size: 13px;
    font-weight: 400;
    line-height: 1.2;
    letter-spacing: 0.05rem;
    text-transform: uppercase;
    text-decoration: none;
    white-space: nowrap;
    cursor: pointer;
    transition:
      background-color 120ms ease,
      border-color 120ms ease,
      color 120ms ease;
  }
  &&:hover,
  &&:focus,
  &&:active {
    background-image: none;
    box-shadow: none;
    text-shadow: none;
  }
  &&:focus-visible {
    ${focusRing}
  }
  &&:disabled {
    cursor: not-allowed;
    opacity: 0.4;
  }
  ${touch} {
    && {
      min-height: ${theme.tap};
      font-size: 14px;
    }
  }
  ${phone} {
    && {
      min-height: ${theme.tap};
      font-size: 14px;
    }
  }
`;

type Variant = "primary" | "outline" | "danger" | "quiet";

// Each variant spells out every state. Hover only exists with a mouse
// (hoverable): on a phone a tap would otherwise leave the button looking
// hovered until the next tap somewhere else.
const variants: Record<Variant, ReturnType<typeof css>> = {
  // the main action of a form
  primary: css`
    &&,
    &&:focus {
      background-color: ${theme.purple};
      border-color: ${theme.purple};
      color: ${theme.white};
    }
    ${hoverable} {
      &&:hover:not(:disabled) {
        background-color: ${theme.purpleLift};
        border-color: ${theme.purpleLift};
        color: ${theme.white};
      }
    }
    &&:active:not(:disabled) {
      background-color: ${theme.purpleDeep};
      border-color: ${theme.purpleDeep};
      color: ${theme.white};
    }
  `,
  outline: css`
    &&,
    &&:focus {
      background-color: ${theme.white};
      border-color: ${theme.lineStrong};
      color: ${theme.purple};
    }
    ${hoverable} {
      &&:hover:not(:disabled) {
        background-color: ${theme.wheatSoft};
        border-color: ${theme.purple};
        color: ${theme.purple};
      }
    }
    &&:active:not(:disabled) {
      background-color: ${theme.wheat};
      border-color: ${theme.purple};
      color: ${theme.purple};
    }
  `,
  // red is rationed: the one destructive action
  danger: css`
    &&,
    &&:focus {
      background-color: ${theme.white};
      border-color: ${theme.lineStrong};
      color: ${theme.red};
    }
    ${hoverable} {
      &&:hover:not(:disabled) {
        background-color: ${theme.errorFill};
        border-color: ${theme.red};
        color: ${theme.redDeep};
      }
    }
    &&:active:not(:disabled) {
      background-color: ${theme.red};
      border-color: ${theme.red};
      color: ${theme.white};
    }
  `,
  quiet: css`
    &&,
    &&:focus {
      background-color: transparent;
      border-color: transparent;
      color: ${theme.purple};
      padding: 0 8px;
    }
    ${hoverable} {
      &&:hover:not(:disabled) {
        background-color: ${theme.wheatSoft};
        color: ${theme.purple};
      }
    }
    &&:active:not(:disabled) {
      background-color: ${theme.wheat};
      color: ${theme.purple};
    }
  `,
};

const StyledButton = styled.button<{ $variant: Variant }>`
  ${buttonBase}
  ${({ $variant }) => variants[$variant]}
`;

type ButtonProps = React.ButtonHTMLAttributes<HTMLButtonElement> & {
  variant?: Variant;
};

export function Button({
  variant = "outline",
  type = "button",
  ...props
}: ButtonProps) {
  return <StyledButton $variant={variant} type={type} {...props} />;
}

/** A link that reads as a word in a sentence ("Undo", "Edit item details"). */
export const TextLink = styled.a`
  && {
    color: ${theme.purple};
    font-weight: 600;
    text-decoration: underline;
    text-underline-offset: 2px;
    cursor: pointer;
  }
  ${hoverable} {
    &&:hover {
      color: ${theme.purpleDeep};
      text-decoration-thickness: 2px;
    }
  }
  &&:focus-visible {
    ${focusRing}
  }
`;

export const LinkButton = styled.button.attrs({ type: "button" })`
  && {
    margin: 0;
    padding: 0;
    border: 0;
    background: none;
    box-shadow: none;
    text-shadow: none;
    color: ${theme.purple};
    font: inherit;
    font-weight: 600;
    text-decoration: underline;
    text-underline-offset: 2px;
    cursor: pointer;
  }
  &&:hover,
  &&:active {
    background: none;
    box-shadow: none;
  }
  ${hoverable} {
    &&:hover {
      color: ${theme.purpleDeep};
      text-decoration-thickness: 2px;
    }
  }
  &&:focus-visible {
    ${focusRing}
  }
`;

const fieldBase = css`
  && {
    box-sizing: border-box;
    min-height: 34px;
    margin: 0;
    padding: 4px 10px;
    border: 1px solid ${theme.line};
    border-radius: ${theme.radius};
    background: ${theme.white};
    box-shadow: none;
    color: ${theme.ink};
    font-family: ${theme.font};
    font-size: 15px;
    line-height: 1.3;
    width: 100%;
    max-width: 100%;
  }
  &&:focus {
    outline: none;
    border-color: ${theme.purple};
    box-shadow: 0 0 0 2px rgba(53, 44, 99, 0.18);
  }
  &&[aria-invalid="true"] {
    border-color: ${theme.red};
  }
  ${touch} {
    && {
      min-height: ${theme.tap};
      /* 16px: iOS zooms the page on a smaller input */
      font-size: 16px;
    }
  }
  ${phone} {
    && {
      min-height: ${theme.tap};
      font-size: 16px;
    }
  }
`;

export const Input = styled.input`
  ${fieldBase}
`;

export const Select = styled.select`
  ${fieldBase}
`;

export const TextArea = styled.textarea`
  ${fieldBase}
  && {
    min-height: 72px;
    resize: vertical;
  }
`;

const FieldWrap = styled.div`
  display: flex;
  flex-direction: column;
  gap: 4px;
  min-width: 0;
`;

const FieldLabel = styled.label`
  && {
    display: block;
    margin: 0;
    padding: 0;
    color: ${theme.ink};
    font-family: ${theme.font};
    font-size: 14px;
    font-weight: 600;
    line-height: 1.3;
    float: none;
    width: auto;
  }
`;

/** A label above its field; hints and errors go under it as children */
export function Field({
  htmlFor,
  label,
  children,
}: {
  htmlFor: string;
  label: string;
  children: React.ReactNode;
}) {
  return (
    <FieldWrap>
      <FieldLabel htmlFor={htmlFor}>{label}</FieldLabel>
      {children}
    </FieldWrap>
  );
}

export const FieldError = styled.span.attrs({ role: "alert" })`
  color: ${theme.red};
  font-size: 14px;
  font-weight: 600;
`;

export const Hint = styled.span`
  color: ${theme.inkSoft};
  font-size: 14px;
  font-weight: 400;
`;

/** A fact: "24 items", "Thu 12/17 · orders close Wed 9p" */
export const Chip = styled.span`
  display: inline-flex;
  align-items: center;
  min-height: 28px;
  padding: 2px 10px;
  border-radius: ${theme.radius};
  background: ${theme.wheat};
  color: ${theme.ink};
  font-size: 14px;
  line-height: 1.3;
`;

/** SOLD OUT / N LEFT style stamp: "12 ORDERED" */
export const Stamp = styled.span<{ $fill?: boolean }>`
  display: inline-flex;
  align-items: center;
  padding: 1px 7px;
  border: 1px solid ${theme.purple};
  border-radius: ${theme.radius};
  background: ${({ $fill }) => ($fill ? theme.wheat : "transparent")};
  color: ${theme.purple};
  font-family: ${theme.accent};
  font-size: 12px;
  letter-spacing: 0.05rem;
  text-transform: uppercase;
  white-space: nowrap;
`;

/** A checkbox that reads as an on/off chip (audience, pickup days, filters) */
const ToggleLabel = styled.label<{
  $on: boolean;
  $small: boolean;
  $block: boolean;
}>`
  && {
    position: relative;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    box-sizing: border-box;
    min-height: ${({ $small }) => ($small ? "28px" : "32px")};
    min-width: ${({ $small }) => ($small ? "0" : "56px")};
    margin: 0;
    padding: ${({ $small }) => ($small ? "0 8px" : "0 12px")};
    border: 1px solid ${({ $on }) => ($on ? theme.purple : theme.line)};
    border-radius: ${theme.radius};
    background: ${({ $on }) => ($on ? theme.wheat : theme.white)};
    color: ${({ $on }) => ($on ? theme.purple : theme.inkSoft)};
    font-family: ${theme.font};
    font-size: ${({ $small }) => ($small ? "13px" : "14px")};
    font-weight: 600;
    line-height: 1.2;
    white-space: nowrap;
    cursor: pointer;
    /* styled-components 6 no longer adds vendor prefixes; Safari needs this one */
    -webkit-user-select: none;
    user-select: none;
    float: none;
    width: ${({ $block }) => ($block ? "100%" : "auto")};
    transition:
      background-color 120ms ease,
      border-color 120ms ease,
      color 120ms ease;
  }
  ${hoverable} {
    &&:hover {
      border-color: ${theme.purple};
      background: ${({ $on }) => ($on ? theme.wheatDeep : theme.wheatSoft)};
      color: ${theme.purple};
    }
  }
  && input {
    position: absolute;
    opacity: 0;
    width: 1px;
    height: 1px;
    margin: 0;
  }
  &&:focus-within {
    ${focusRing}
  }
  ${touch} {
    && {
      min-height: ${theme.tap};
      font-size: 15px;
    }
  }
  ${phone} {
    && {
      min-height: ${theme.tap};
      font-size: 15px;
    }
  }
`;

const ToggleMark = styled.span<{ $on: boolean }>`
  margin-right: 6px;
  font-family: ${theme.accent};
  font-size: 11px;
  letter-spacing: 0.05rem;
  text-transform: uppercase;
  color: ${({ $on }) => ($on ? theme.purple : theme.inkSoft)};
`;

type ToggleProps = {
  checked: boolean;
  onChange: (next: boolean) => void;
  children: React.ReactNode;
  type?: "checkbox" | "radio";
  /** Radios that share a name move together with the arrow keys */
  name?: string;
  title?: string;
  /** "On"/"Off" in words beside the label, so color isn't the only signal */
  showState?: boolean;
  /** A small chip for a row of controls; a check mark stands in for On/Off */
  small?: boolean;
  /** A check mark instead of On/Off, at full size */
  check?: boolean;
  /** Fill the width it's given (a row of equal switches on a phone) */
  block?: boolean;
  /** The input's accessible name, when the visible text is abbreviated */
  ariaLabel?: string;
};

export function Toggle({
  checked,
  onChange,
  children,
  type = "checkbox",
  name,
  title,
  showState = true,
  small = false,
  check = false,
  block = false,
  ariaLabel,
}: ToggleProps) {
  return (
    <ToggleLabel $on={checked} $small={small} $block={block} title={title}>
      <input
        type={type}
        name={name}
        checked={checked}
        aria-label={ariaLabel}
        onChange={(event) => onChange(event.target.checked)}
      />
      {small || check ? (
        <CheckMark aria-hidden="true">{checked ? "✓" : ""}</CheckMark>
      ) : (
        showState && (
          <ToggleMark $on={checked} aria-hidden="true">
            {checked ? "On" : "Off"}
          </ToggleMark>
        )
      )}
      {children}
    </ToggleLabel>
  );
}

const CheckMark = styled.span`
  display: inline-block;
  width: 0.9em;
  margin-right: 3px;
  font-size: 12px;
`;

/** Small uppercase Raleway section header */
export const SectionLabel = styled.h4`
  && {
    margin: 0 0 8px;
    padding: 0;
    border: 0;
    background: none;
    color: ${theme.inkSoft};
    font-family: ${theme.font};
    font-size: 12px;
    font-weight: 700;
    letter-spacing: 0.08em;
    text-transform: uppercase;
  }
`;

export const Card = styled.div`
  border: 1px solid ${theme.line};
  border-radius: ${theme.cardRadius};
  background: ${theme.white};
`;

const pulse = keyframes`
  0%, 100% { opacity: 0.45; }
  50% { opacity: 1; }
`;

const LoadingBox = styled.div`
  padding: 24px 4px;
  color: ${theme.inkSoft};
  font-family: ${theme.font};
  font-size: 16px;
  animation: ${pulse} 1.4s ease-in-out infinite;
  @media (prefers-reduced-motion: reduce) {
    animation: none;
  }
`;

export function Loading({ children }: { children: React.ReactNode }) {
  return <LoadingBox role="status">{children}</LoadingBox>;
}

/** "Remove Wed, Jan 10? [Remove] [Keep]" — a question asked in place */
export const Confirm = styled.div`
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px 12px;
  padding: 8px 12px;
  border-radius: ${theme.radius};
  background: ${theme.errorFill};
  color: ${theme.ink};
  font-size: 15px;
`;

export const visuallyHidden = css`
  position: absolute;
  width: 1px;
  height: 1px;
  overflow: hidden;
  clip: rect(0 0 0 0);
  white-space: nowrap;
`;
