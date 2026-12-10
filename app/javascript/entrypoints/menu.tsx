// Run by adding <%= vite_typescript_tag "menu.tsx" %> to an erb page

import ErrorBoundary from "../packs/ErrorBoundary";
import App from "../packs/menu/App";
import { setupWhatsNewHighlight } from "../lib/whatsNewHighlight";

import React from "react";
import { createRoot } from "react-dom/client";

document.addEventListener("DOMContentLoaded", () => {
  const container = document.getElementById("react-menu");
  if (!container) return;

  // the week's pizza menu, when it has a Pizza tab (#489)
  const pizzaMenuId = Number(container.dataset.pizzaMenuId) || undefined;
  createRoot(container).render(
    <ErrorBoundary>
      <App pizzaMenuId={pizzaMenuId} />
    </ErrorBoundary>
  );
});

// What's New "Show me" links (?whats_new=<key>): waits for the menu to render
setupWhatsNewHighlight();
