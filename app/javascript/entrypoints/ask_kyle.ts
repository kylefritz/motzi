// "Ask Kyle to change something" (#544). shared/_ask_kyle.html.erb loads this
// for admins and pizza chefs only, on the marketing pages, /menu, /admin and
// the pizza kitchen.
import "../styles/ask_kyle.css";
import { mountAskKyle } from "../lib/askKyle";

function boot() {
  if (document.querySelector(".fb")) return;
  mountAskKyle();
}

if (document.readyState === "loading")
  document.addEventListener("DOMContentLoaded", boot);
else boot();
