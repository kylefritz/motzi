import React, { useEffect, useRef, useState } from "react";
import styled from "styled-components";
import { Input } from "./ui";

// A limit that saves itself: on blur, on Enter, or 600ms after the last
// keystroke, and only once per value. Escape puts back what was saved.
// Blank means "no limit" (null); 0 is a real limit (sold out) and shows as 0.
const SAVE_AFTER_MS = 600;

type NumberFieldProps = {
  value: number | null;
  onSave: (next: number | null) => void;
  label: string;
  placeholder?: string;
  disabled?: boolean;
  /** A small box that sits inside a row of chips */
  compact?: boolean;
};

function format(value: number | null): string {
  return value === null ? "" : String(value);
}

/** null for blank, a whole number 0 or more, or undefined when it's neither */
function parseLimit(text: string): number | null | undefined {
  const trimmed = text.trim();
  if (trimmed === "") return null;
  return /^\d+$/.test(trimmed) ? parseInt(trimmed, 10) : undefined;
}

export default function NumberField({
  value,
  onSave,
  label,
  placeholder = "no limit",
  disabled,
  compact = false,
}: NumberFieldProps) {
  const [text, setText] = useState(format(value));
  const [focused, setFocused] = useState(false);
  const [seenValue, setSeenValue] = useState(value);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);

  // The saved value changed underneath (a reload, an undo): show it, unless
  // someone is typing here.
  if (seenValue !== value) {
    setSeenValue(value);
    if (!focused) setText(format(value));
  }

  function cancelTimer() {
    if (timer.current) clearTimeout(timer.current);
    timer.current = null;
  }
  useEffect(() => cancelTimer, []);

  function commit(current: string) {
    cancelTimer();
    const parsed = parseLimit(current);
    if (parsed === undefined) {
      setText(format(value));
      return;
    }
    if (parsed !== value) onSave(parsed);
  }

  return (
    <Narrow
      $compact={compact}
      type="text"
      inputMode="numeric"
      aria-label={label}
      placeholder={placeholder}
      disabled={disabled}
      value={text}
      onFocus={() => setFocused(true)}
      onChange={(event) => {
        const next = event.target.value;
        setText(next);
        cancelTimer();
        if (parseLimit(next) !== undefined) {
          timer.current = setTimeout(() => commit(next), SAVE_AFTER_MS);
        }
      }}
      onBlur={() => {
        setFocused(false);
        commit(text);
      }}
      onKeyDown={(event) => {
        if (event.key === "Enter") {
          event.preventDefault();
          commit(text);
        } else if (event.key === "Escape") {
          cancelTimer();
          setText(format(value));
        }
      }}
    />
  );
}

const Narrow = styled(Input)<{ $compact: boolean }>`
  && {
    width: ${({ $compact }) => ($compact ? "40px" : "96px")};
    text-align: center;
  }
  ${({ $compact }) =>
    $compact &&
    `
    @media (pointer: fine) and (min-width: 681px) {
      && {
        min-height: 28px;
        padding: 2px 2px;
        font-size: 14px;
      }
    }
  `}
`;
