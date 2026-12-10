// Mounts the member picker into every <div data-user-picker> on the page.
// UserPickerInput (app/inputs/user_picker_input.rb) renders those divs in
// the admin credit item and order forms and adds this script.
import React from "react";
import { createRoot } from "react-dom/client";
import axios from "axios";
import ErrorBoundary from "../packs/ErrorBoundary";
import UserPicker from "../packs/userPicker/UserPicker";
import { installCsrfHeader } from "../lib/csrf";

// Admin controllers check the CSRF token (config/initializers/active_admin.rb).
// The search is a GET, but any request this island makes carries it.
installCsrfHeader(axios);

function mountAll() {
  document
    .querySelectorAll<HTMLElement>("[data-user-picker]:not([data-mounted])")
    .forEach((container) => {
      container.dataset.mounted = "true";
      const userId = parseInt(container.dataset.userId || "", 10);
      createRoot(container).render(
        <ErrorBoundary>
          <UserPicker
            name={container.dataset.name || "user_id"}
            inputId={container.dataset.inputId}
            initialUserId={Number.isNaN(userId) ? null : userId}
          />
        </ErrorBoundary>
      );
    });
}

if (document.readyState === "loading") {
  document.addEventListener("DOMContentLoaded", mountAll);
} else {
  mountAll();
}
