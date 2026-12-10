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
      const { dataset } = container;
      const userId = parseInt(dataset.userId || "", 10);
      // data-user-picker="navigate": a member search box that opens the
      // member's page (users index, dashboard)
      const navigate = dataset.userPicker === "navigate";
      createRoot(container).render(
        <ErrorBoundary>
          <UserPicker
            name={dataset.name || "user_id"}
            inputId={dataset.inputId}
            initialUserId={Number.isNaN(userId) ? null : userId}
            onChoose={
              navigate
                ? (user) => window.location.assign(`/admin/users/${user.id}`)
                : undefined
            }
            initialQuery={dataset.query || ""}
            placeholder={dataset.placeholder}
            autoFocus={dataset.autofocus === "true"}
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
