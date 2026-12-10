import React, { useId, useState } from "react";
import styled from "styled-components";

import { useApi } from "../Context";
import type { PickupDayPayload } from "../Context";
import type { AdminPickupDay } from "../../../types/api";
import {
  CLOSE_ON_OPTIONS,
  CloseOn,
  DayFormErrors,
  DayFormValues,
  dayAndTime,
  describeDay,
  toPayload,
  validateDay,
  valuesForNewDay,
  valuesFromDay,
} from "../lib/shopTime";
import { phone, theme } from "../theme";
import {
  Button,
  Card,
  Confirm,
  Field,
  FieldError,
  Hint,
  Input,
  Select,
} from "./ui";

type PickupDaysProps = {
  pickupDays: AdminPickupDay[];
  leadtimeHours: number | null;
  defaultPickupDate: string;
};

function serverMessage(error: unknown, fallback: string): string {
  const data = (error as { response?: { data?: unknown } })?.response?.data as
    { error?: string; errors?: Record<string, string[] | string> } | undefined;
  if (data?.error) return data.error;
  if (data?.errors) {
    const messages = Object.entries(data.errors).map(
      ([field, message]) => `${field} ${[message].flat().join(", ")}`
    );
    if (messages.length > 0) return messages.join("; ");
  }
  return fallback;
}

export default function PickupDays({
  pickupDays,
  leadtimeHours,
  defaultPickupDate,
}: PickupDaysProps) {
  const api = useApi();
  // With no days yet the form is the first thing to fill in.
  const [adding, setAdding] = useState(pickupDays.length === 0);
  // Focus the date only when someone opened the form: on page load it would
  // scroll the page down to the builder.
  const [openedByHand, setOpenedByHand] = useState(false);

  return (
    <section aria-labelledby="builder-pickup-days">
      <Heading id="builder-pickup-days">Pickup days</Heading>
      <Rows role="list">
        {pickupDays.map((pickupDay) => (
          <Row key={pickupDay.id} role="listitem">
            {/* Keyed on the saved values so a reload with new data remounts the
                row with fresh state. A mount-time reset effect used to do this
                and could clobber an Edit click that landed before it flushed. */}
            <PickupDayRow
              key={`${pickupDay.pickupAt}|${pickupDay.orderDeadlineAt}`}
              pickupDay={pickupDay}
            />
          </Row>
        ))}
        {pickupDays.length === 0 && !adding && (
          <Empty>No pickup days yet.</Empty>
        )}
      </Rows>
      {adding ? (
        <FormCard>
          <DayForm
            title="Add a pickup day"
            focusDate={openedByHand}
            initial={() =>
              valuesForNewDay({ pickupDays, leadtimeHours, defaultPickupDate })
            }
            submitLabel="Add pickup day"
            onSubmit={(payload) =>
              api.pickupDay.add(payload).then(() => {
                setAdding(false);
                api.notify({
                  kind: "ok",
                  text: `Added ${dayAndTime(payload.pickupAt)}.`,
                });
              })
            }
            onCancel={pickupDays.length > 0 ? () => setAdding(false) : null}
          />
        </FormCard>
      ) : (
        <AddRow>
          <Button
            onClick={() => {
              setOpenedByHand(true);
              setAdding(true);
            }}
          >
            Add a pickup day
          </Button>
        </AddRow>
      )}
    </section>
  );
}

function PickupDayRow({ pickupDay }: { pickupDay: AdminPickupDay }) {
  const api = useApi();
  const [mode, setMode] = useState<"show" | "edit" | "confirm">("show");
  const [refusal, setRefusal] = useState<string | null>(null);
  const label = dayAndTime(pickupDay.pickupAt);

  function remove() {
    setMode("show");
    setRefusal(null);
    // The server refuses (422) when members have already ordered for the day.
    api.pickupDay
      .remove(pickupDay.id)
      .then(() => api.notify({ kind: "ok", text: `Removed ${label}.` }))
      .catch((error) => {
        console.error("cant remove pickupDay", error);
        setRefusal(serverMessage(error, "We couldn't remove that pickup day."));
      });
  }

  if (mode === "edit") {
    return (
      <DayForm
        title={`Edit ${label}`}
        focusDate
        initial={() => valuesFromDay(pickupDay)}
        submitLabel="Save"
        onSubmit={(payload) =>
          api.pickupDay.update(pickupDay.id, payload).then(() => {
            setMode("show");
            api.notify({
              kind: "ok",
              text: `Saved ${dayAndTime(payload.pickupAt)}.`,
            });
          })
        }
        onCancel={() => setMode("show")}
      />
    );
  }

  return (
    <>
      <RowLine>
        <RowText>
          <DayTitle>{label}</DayTitle>
          <DayMeta>
            orders close {dayAndTime(pickupDay.orderDeadlineAt)}
          </DayMeta>
        </RowText>
        <RowActions>
          <Button variant="quiet" onClick={() => setMode("edit")}>
            Edit
          </Button>
          <Button
            variant="quiet"
            onClick={() => {
              setRefusal(null);
              setMode("confirm");
            }}
          >
            Remove
          </Button>
        </RowActions>
      </RowLine>
      {mode === "confirm" && (
        <Confirm role="group" aria-label={`Remove ${label}?`}>
          <span>Remove {label}?</span>
          <Button variant="danger" onClick={remove}>
            Remove
          </Button>
          <Button onClick={() => setMode("show")}>Keep</Button>
        </Confirm>
      )}
      {refusal && <Refusal role="alert">{refusal}</Refusal>}
    </>
  );
}

type DayFormProps = {
  title: string;
  focusDate: boolean;
  initial: () => DayFormValues;
  submitLabel: string;
  onSubmit: (payload: PickupDayPayload) => Promise<unknown>;
  onCancel: (() => void) | null;
};

// A pickup day in kitchen terms: a date, when pickup starts, and when orders
// close ("9pm, the day before"). It sends the same two times the old pair of
// datetime-local inputs did.
function DayForm({
  title,
  focusDate,
  initial,
  submitLabel,
  onSubmit,
  onCancel,
}: DayFormProps) {
  const id = useId();
  const [values, setValues] = useState<DayFormValues>(initial);
  const [errors, setErrors] = useState<DayFormErrors>({});
  const [failure, setFailure] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  function set<K extends keyof DayFormValues>(key: K, value: DayFormValues[K]) {
    setValues((current) => ({ ...current, [key]: value }));
    setErrors((current) => ({ ...current, [key]: undefined }));
  }

  function handleSubmit(event: React.FormEvent) {
    event.preventDefault();
    const found = validateDay(values);
    setErrors(found);
    setFailure(null);
    if (Object.keys(found).length > 0) return;

    const payload = toPayload(values);
    console.log("pickup", payload.pickupAt, "deadline", payload.orderDeadlineAt); // prettier-ignore
    setBusy(true);
    onSubmit(payload).catch((error) => {
      console.error("cant save pickupDay", error);
      setBusy(false);
      setFailure(serverMessage(error, "We couldn't save that pickup day."));
    });
  }

  const preview = describeDay(values);

  return (
    <Form onSubmit={handleSubmit} aria-label={title} noValidate>
      <FormTitle>{title}</FormTitle>
      <FormGrid>
        <Field htmlFor={`${id}-date`} label="Date">
          <Input
            id={`${id}-date`}
            type="date"
            autoFocus={focusDate}
            data-pickup-date
            value={values.date}
            aria-invalid={Boolean(errors.date)}
            onChange={(event) => set("date", event.target.value)}
          />
          {errors.date && <FieldError>{errors.date}</FieldError>}
        </Field>
        <Field htmlFor={`${id}-pickup`} label="Pickup at">
          <Input
            id={`${id}-pickup`}
            type="time"
            step={300}
            value={values.pickupTime}
            aria-invalid={Boolean(errors.pickupTime)}
            onChange={(event) => set("pickupTime", event.target.value)}
          />
          {errors.pickupTime && <FieldError>{errors.pickupTime}</FieldError>}
        </Field>
        <Field htmlFor={`${id}-close`} label="Orders close">
          <Input
            id={`${id}-close`}
            type="time"
            step={300}
            value={values.closeTime}
            aria-invalid={Boolean(errors.closeTime)}
            onChange={(event) => set("closeTime", event.target.value)}
          />
          {errors.closeTime && <FieldError>{errors.closeTime}</FieldError>}
        </Field>
        <Field htmlFor={`${id}-close-on`} label="On">
          <Select
            id={`${id}-close-on`}
            value={values.closeOn}
            onChange={(event) => set("closeOn", event.target.value as CloseOn)}
          >
            {CLOSE_ON_OPTIONS.map((option) => (
              <option key={option.value} value={option.value}>
                {option.label}
              </option>
            ))}
          </Select>
        </Field>
        {values.closeOn === "date" && (
          <Field htmlFor={`${id}-close-date`} label="Close date">
            <Input
              id={`${id}-close-date`}
              type="date"
              value={values.closeDate}
              aria-invalid={Boolean(errors.closeDate)}
              onChange={(event) => set("closeDate", event.target.value)}
            />
            {errors.closeDate && <FieldError>{errors.closeDate}</FieldError>}
          </Field>
        )}
      </FormGrid>
      {preview && <Hint>{preview}</Hint>}
      {failure && <FieldError>{failure}</FieldError>}
      <FormActions>
        <Button type="submit" variant="primary" disabled={busy}>
          {submitLabel}
        </Button>
        {onCancel && <Button onClick={onCancel}>Cancel</Button>}
      </FormActions>
    </Form>
  );
}

export const Heading = styled.h3`
  && {
    margin: 0 0 10px;
    padding: 0;
    border: 0;
    background: none;
    box-shadow: none;
    text-shadow: none;
    color: ${theme.purple};
    font-family: ${theme.font};
    font-size: 20px;
    font-weight: 700;
    line-height: 1.2;
    text-transform: none;
  }
`;

const Rows = styled.div`
  display: flex;
  flex-direction: column;
  gap: 8px;
`;

const Row = styled(Card)`
  padding: 8px 12px;
  display: flex;
  flex-direction: column;
  gap: 8px;
`;

const RowLine = styled.div`
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px 12px;
`;

const RowText = styled.div`
  flex: 1 1 220px;
  min-width: 0;
  /* on a phone the day and its Edit / Remove share one line */
  ${phone} {
    flex-basis: 140px;
  }
`;

const DayTitle = styled.div`
  color: ${theme.ink};
  font-size: 16px;
  font-weight: 700;
`;

const DayMeta = styled.div`
  color: ${theme.inkSoft};
  font-size: 14px;
`;

const RowActions = styled.div`
  display: flex;
  gap: 4px;
  margin-left: auto;
`;

const Refusal = styled.p`
  && {
    margin: 0;
    padding: 8px 12px;
    border-radius: ${theme.radius};
    background: ${theme.errorFill};
    color: ${theme.ink};
    font-size: 15px;
  }
`;

const Empty = styled.p`
  && {
    margin: 0;
    color: ${theme.inkSoft};
    font-size: 15px;
  }
`;

const AddRow = styled.div`
  margin-top: 10px;
`;

const FormCard = styled(Card)`
  margin-top: 10px;
  padding: 12px;
`;

const Form = styled.form`
  && {
    display: flex;
    flex-direction: column;
    gap: 10px;
    margin: 0;
    padding: 0;
  }
`;

const FormTitle = styled.div`
  color: ${theme.ink};
  font-size: 16px;
  font-weight: 700;
`;

const FormGrid = styled.div`
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  gap: 10px 12px;
  align-items: start;
  ${phone} {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
`;

const FormActions = styled.div`
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
`;
