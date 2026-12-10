import React, { useEffect, useId, useState } from "react";
import styled from "styled-components";

import { useApi } from "../Context";
import type { MenuItemAddPayload } from "../Context";
import { phone, theme } from "../theme";
import { Button, Card, Field, FieldError, Hint, Input, TextArea } from "./ui";

// The same rules the server checks (Item::PHOTO_MAX_BYTES; it judges the
// type by the file's bytes, so this only turns away what's plainly not a
// picture before uploading it).
export const PHOTO_MAX_BYTES = 10 * 1024 * 1024;

type Fields = "name" | "description" | "price" | "credits" | "stock" | "photo";
type Errors = Partial<Record<Fields, string>>;

type CreateItemFormProps = {
  initialName: string;
  initialPrice: string;
  /** The audience and days from the add bar, read when the form is sent */
  addOptions: () => Omit<MenuItemAddPayload, "itemId">;
  onCreated: () => void;
  onCancel: () => void;
};

export function photoProblem(file: File): string | null {
  if (file.size > PHOTO_MAX_BYTES) {
    return "Photo is too big: 10 MB at most.";
  }
  if (file.type && !file.type.startsWith("image/")) {
    return "Photo needs to be a picture (JPEG, PNG, HEIC or WebP).";
  }
  return null;
}

// A brand-new item, made right here and put on the menu in one request (the
// pizza kitchen's "add a pizza"), instead of a trip to /admin/items/new.
export default function CreateItemForm({
  initialName,
  initialPrice,
  addOptions,
  onCreated,
  onCancel,
}: CreateItemFormProps) {
  const api = useApi();
  const id = useId();
  const [name, setName] = useState(initialName);
  const [description, setDescription] = useState("");
  const [price, setPrice] = useState(initialPrice);
  const [credits, setCredits] = useState("1");
  // how many there are across every menu (blank: not counted)
  const [stock, setStock] = useState("");
  const [photo, setPhoto] = useState<File | null>(null);
  const [preview, setPreview] = useState<string | null>(null);
  const [errors, setErrors] = useState<Errors>({});
  const [failure, setFailure] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  // free the preview's object URL when it's replaced or the form closes
  useEffect(() => {
    return () => {
      if (preview) URL.revokeObjectURL?.(preview);
    };
  }, [preview]);

  function choosePhoto(file: File | null) {
    setPhoto(file);
    setErrors((current) => ({
      ...current,
      photo: (file && photoProblem(file)) || undefined,
    }));
    setPreview(
      file && !photoProblem(file) && typeof URL.createObjectURL === "function"
        ? URL.createObjectURL(file)
        : null
    );
  }

  function check(): Errors {
    const found: Errors = {};
    if (name.trim() === "") found.name = "Name is needed.";
    if (!(Number(price) > 0)) found.price = "Price must be more than $0.";
    if (!/^\d+$/.test(credits.trim()) || Number(credits) < 1) {
      found.credits = "Credits must be 1 or more.";
    }
    if (stock.trim() !== "" && !/^\d+$/.test(stock.trim())) {
      found.stock = "Stock is a whole number, or blank.";
    }
    const problem = photo && photoProblem(photo);
    if (problem) found.photo = problem;
    return found;
  }

  function handleSubmit(event: React.FormEvent) {
    event.preventDefault();
    const found = check();
    setErrors(found);
    setFailure(null);
    if (Object.keys(found).length > 0) return;

    // Multipart field names are snake_case: olive_branch only converts JSON.
    const form = new FormData();
    const options = addOptions();
    form.append("name", name.trim());
    form.append("description", description.trim());
    form.append("price", price.trim());
    form.append("credits", credits.trim());
    if (stock.trim() !== "") form.append("stock", stock.trim());
    if (photo) form.append("image", photo);
    form.append("subscriber", String(options.subscriber));
    form.append("marketplace", String(options.marketplace));
    form.append("pay_what_you_can", String(options.payWhatYouCan));
    options.pickupDayIds.forEach((dayId) =>
      form.append("pickup_day_ids[]", String(dayId))
    );

    const created = name.trim();
    setBusy(true);
    api.menuItem
      .create(form)
      .then((menu) => {
        api.highlight(menu.addedMenuItemId ?? null);
        const added = menu.menuItems.find(
          (item) => item.menuItemId === menu.addedMenuItemId
        );
        api.notify({
          kind: "ok",
          text: `Created and added ${created}.`,
          undo: added
            ? () => {
                api.menuItem.remove(added.itemId);
                api.notify({
                  kind: "ok",
                  text: `Took ${created} back off. It's still in the item list.`,
                });
              }
            : undefined,
        });
        onCreated();
      })
      .catch((error) => {
        console.error("cant create item", error);
        setBusy(false);
        const data = error?.response?.data as
          { error?: string; errors?: Errors } | undefined;
        if (data?.errors && Object.keys(data.errors).length > 0) {
          setErrors(data.errors);
        } else {
          setFailure(data?.error || "We couldn't create that item.");
        }
      });
  }

  return (
    <FormCard>
      <Form onSubmit={handleSubmit} aria-label="Create a new item" noValidate>
        <Title>Create a new item</Title>
        <Field htmlFor={`${id}-name`} label="Name">
          <Input
            id={`${id}-name`}
            type="text"
            autoFocus
            value={name}
            aria-invalid={Boolean(errors.name)}
            onChange={(event) => setName(event.target.value)}
          />
          {errors.name && <FieldError>{errors.name}</FieldError>}
        </Field>
        <Field htmlFor={`${id}-description`} label="Description">
          <TextArea
            id={`${id}-description`}
            rows={2}
            value={description}
            onChange={(event) => setDescription(event.target.value)}
          />
        </Field>
        <Pair>
          <Field htmlFor={`${id}-price`} label="Price ($)">
            <Input
              id={`${id}-price`}
              type="text"
              inputMode="decimal"
              value={price}
              aria-invalid={Boolean(errors.price)}
              onChange={(event) => setPrice(event.target.value)}
            />
            {errors.price && <FieldError>{errors.price}</FieldError>}
          </Field>
          <Field htmlFor={`${id}-credits`} label="Credits">
            <Input
              id={`${id}-credits`}
              type="text"
              inputMode="numeric"
              value={credits}
              aria-invalid={Boolean(errors.credits)}
              onChange={(event) => setCredits(event.target.value)}
            />
            {errors.credits && <FieldError>{errors.credits}</FieldError>}
          </Field>
        </Pair>
        <Field htmlFor={`${id}-stock`} label="Stock (optional)">
          <Input
            id={`${id}-stock`}
            type="text"
            inputMode="numeric"
            placeholder="not counted"
            value={stock}
            aria-invalid={Boolean(errors.stock)}
            onChange={(event) => setStock(event.target.value)}
          />
          {errors.stock ? (
            <FieldError>{errors.stock}</FieldError>
          ) : (
            <small>
              How many you have, across every menu. Leave blank for bread.
            </small>
          )}
        </Field>
        <Field htmlFor={`${id}-photo`} label="Photo">
          <PhotoRow>
            {preview && <Preview src={preview} alt="Photo preview" />}
            <FileInput
              id={`${id}-photo`}
              type="file"
              accept="image/*"
              onChange={(event) => choosePhoto(event.target.files?.[0] ?? null)}
            />
          </PhotoRow>
          <Hint>Optional. A picture up to 10 MB.</Hint>
          {errors.photo && <FieldError>{errors.photo}</FieldError>}
        </Field>
        {failure && <FieldError>{failure}</FieldError>}
        <Actions>
          <Button type="submit" variant="primary" disabled={busy}>
            {busy ? "Creating…" : "Create and add"}
          </Button>
          <Button onClick={onCancel}>Cancel</Button>
        </Actions>
      </Form>
    </FormCard>
  );
}

const FormCard = styled(Card)`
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

const Title = styled.div`
  color: ${theme.ink};
  font-size: 16px;
  font-weight: 700;
`;

const Pair = styled.div`
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 160px));
  gap: 10px 12px;
  ${phone} {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
`;

const PhotoRow = styled.div`
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 10px;
`;

const Preview = styled.img`
  width: 64px;
  height: 64px;
  border-radius: ${theme.radius};
  object-fit: cover;
`;

const FileInput = styled.input`
  && {
    max-width: 100%;
    min-height: ${theme.tap};
    font-family: ${theme.font};
    font-size: 16px;
    font-weight: 400;
  }
`;

const Actions = styled.div`
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
`;
