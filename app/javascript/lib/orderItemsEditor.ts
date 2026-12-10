// The order page's items editor (app/views/admin/orders/_items_editor.html.arb)
// is a plain form; this only marks the rows that changed and says how many,
// so staff see what Save changes will do. Each control carries its saved
// value in data-original.

function controlChanged(
  control: HTMLInputElement | HTMLSelectElement
): boolean {
  const original = control.dataset.original ?? "";
  if (control.type === "checkbox")
    return (control as HTMLInputElement).checked !== (original === "1");
  return control.value !== original;
}

// Marks changed rows and returns how many there are.
export function markChangedRows(form: HTMLElement): number {
  let changed = 0;
  form
    .querySelectorAll<HTMLTableRowElement>("tr[data-order-item]")
    .forEach((row) => {
      const controls = row.querySelectorAll<
        HTMLInputElement | HTMLSelectElement
      >("[data-original]");
      const isChanged = Array.from(controls).some(controlChanged);
      const removed = Boolean(
        row.querySelector<HTMLInputElement>('input[name$="[remove]"]')?.checked
      );
      row.classList.toggle("am-oi-is-changed", isChanged);
      row.classList.toggle("am-oi-is-removed", removed);
      if (isChanged) changed += 1;
    });

  const summary = form.querySelector<HTMLElement>(".am-oi-summary");
  if (summary)
    summary.textContent =
      changed === 0
        ? ""
        : `${changed} ${changed === 1 ? "line" : "lines"} changed, not saved yet`;
  return changed;
}

export function setupOrderItemsEditor(root: ParentNode = document): void {
  root
    .querySelectorAll<HTMLFormElement>("form[data-order-items-editor]")
    .forEach((form) => {
      const update = () => markChangedRows(form);
      form.addEventListener("change", update);
      form.addEventListener("input", update);
      update();
    });
}
