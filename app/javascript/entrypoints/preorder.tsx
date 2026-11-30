// Pizza night pre-orders at /pizza (#449)

import ErrorBoundary from "../packs/ErrorBoundary";
import App from "../packs/preorder/App";

import React from "react";
import { createRoot } from "react-dom/client";

document.addEventListener("DOMContentLoaded", () => {
  const container = document.getElementById("react-preorder");
  if (!container) return;

  const menuId = container.dataset.menuId;
  createRoot(container).render(
    <ErrorBoundary>
      <App menuId={menuId ? Number(menuId) : undefined} />
    </ErrorBoundary>
  );
});
