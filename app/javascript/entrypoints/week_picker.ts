// Turns every <select data-week-picker> on the page into the calendar week
// picker. Loaded by Ezra's New pizza week form and the admin menu form.
import { enhanceAll } from "../lib/weekPicker";

if (document.readyState === "loading") {
  document.addEventListener("DOMContentLoaded", () => enhanceAll());
} else {
  enhanceAll();
}
