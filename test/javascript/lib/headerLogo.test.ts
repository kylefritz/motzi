import { afterEach, beforeEach, expect, test } from "bun:test";
import { showHeaderLogo } from "../../../app/javascript/lib/headerLogo";

const img = () => document.getElementById("logo") as HTMLImageElement;

beforeEach(() => {
  document.body.innerHTML = `<img id="logo" src="/assets/motzi-logo.png" alt="Motzi">`;
});
afterEach(() => {
  document.body.innerHTML = "";
});

test("the Pizza tab shows the chef's logo and other tabs put Motzi's back", () => {
  showHeaderLogo({ src: "/assets/pizza-mazone-logo.png", alt: "Pizza Mazone" });
  expect(img().getAttribute("src")).toBe("/assets/pizza-mazone-logo.png");
  expect(img().alt).toBe("Pizza Mazone");
  expect(img().classList.contains("logo-guest")).toBe(true);

  showHeaderLogo(null);
  expect(img().getAttribute("src")).toBe("/assets/motzi-logo.png");
  expect(img().alt).toBe("Motzi");
  expect(img().classList.contains("logo-guest")).toBe(false);

  // switching back and forth keeps the original
  showHeaderLogo({ src: "/p.png", alt: "P" });
  showHeaderLogo({ src: "/q.png", alt: "Q" });
  showHeaderLogo(null);
  expect(img().getAttribute("src")).toBe("/assets/motzi-logo.png");
});

test("no header logo on the page is fine", () => {
  document.body.innerHTML = "";
  expect(() => showHeaderLogo(null)).not.toThrow();
});
