// "Ask Kyle to change something" (#544): a button for admins and pizza chefs
// on the marketing pages, /menu, /admin and the pizza kitchen. Tap things to
// drop numbered pins, or circle a spot with the pen, write what should
// change and Send. The request goes to ChangeRequestsController with a
// picture of the marks; Kyle's reply shows under it in "Earlier requests".
//
// Adapted from Kyle's feedback skill (github.com/kylefritz/feedback-skill,
// example/public/comments.js), in TypeScript and with the 2D page adapter
// built in. Its rules still hold:
//   - The panel never covers the page: a right-hand sidebar on a wide
//     screen, a foldable bottom sheet (40% of the height at most) on a phone.
//   - The ink canvas sits under the panel, or the pen eats the tap on Send.
//   - The tool isn't reset after sending.
//   - The ink canvas is sized from its own box, not innerWidth/innerHeight.
import { csrfToken } from "./csrf";

const INK = "#D5482C";
const TAP_SLOP_PX = 6;
const MAX_PICTURE_PX = 1600;
const MAX_IMAGE_CHARS = 1_400_000;

export type Pin = {
  x: number;
  y: number;
  id: string | null;
  label: string | null;
};
type LivePin = Pin & {
  node: Element | null;
  fx: number;
  fy: number;
  dot: HTMLElement;
};

export type EarlierRequest = {
  id: number;
  created: string;
  author: string;
  mine: boolean;
  body: string;
  view: string | null;
  pins: { n: number; label: string | null }[];
  status: string;
  reply: string | null;
  // the PR or issue that resolved it
  resolvedByUrl?: string | null;
  resolvedByLabel?: string | null;
  hasImage: boolean;
};

const STATUS_WORDS: Record<string, string> = {
  open: "Sent",
  done: "Done",
  wontfix: "Not doing",
};

export const esc = (s: unknown) =>
  String(s ?? "").replace(
    /[&<>"]/g,
    (ch) =>
      ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[ch] ?? ch
  );

const cssEscape = (s: string) =>
  typeof CSS !== "undefined" && CSS.escape ? CSS.escape(s) : s;

// A CSS selector for the thing that was tapped, so whoever reads the request
// can find it in the page: data-comment-id beats id beats a short path.
export function selectorOf(node: Element): string {
  const el = node as HTMLElement;
  if (el.dataset?.commentId)
    return `[data-comment-id="${el.dataset.commentId}"]`;
  if (el.id) return `#${cssEscape(el.id)}`;
  const path: string[] = [];
  for (
    let e: Element | null = el;
    e && e !== document.body && path.length < 5;
    e = e.parentElement
  ) {
    if (e.id) {
      path.unshift(`#${cssEscape(e.id)}`);
      break;
    }
    const tag = e.tagName;
    const same = Array.from(e.parentElement?.children ?? []).filter(
      (s) => s.tagName === tag
    );
    path.unshift(
      tag.toLowerCase() +
        (same.length > 1 ? `:nth-of-type(${same.indexOf(e) + 1})` : "")
    );
  }
  return path.join(" > ");
}

export const snippet = (el: Element) =>
  (
    el.getAttribute("aria-label") ||
    (el as HTMLImageElement).alt ||
    el.textContent ||
    ""
  )
    .replace(/\s+/g, " ")
    .trim()
    .slice(0, 60);

// One earlier request, with Kyle's reply under it
export function requestHtml(r: EarlierRequest, api: string): string {
  const day = new Date(r.created).toLocaleDateString(undefined, {
    month: "short",
    day: "numeric",
  });
  const pins = r.pins.length
    ? `<div class="fb-meta">${r.pins.map((p) => `${p.n}: ${esc(p.label || "a spot")}`).join(" · ")}</div>`
    : "";
  // the PR or issue that resolved it, under the reply (only a GitHub link is ever shown as one)
  const resolved =
    r.resolvedByUrl && /^https:\/\/github\.com\//.test(r.resolvedByUrl)
      ? ` <a class="fb-resolved" href="${esc(r.resolvedByUrl)}" target="_blank" rel="noopener">${esc(r.resolvedByLabel || "See the change")}</a>`
      : "";
  const reply =
    r.reply || resolved
      ? `<div class="fb-reply"><b>Kyle:</b> ${esc(r.reply ?? "")}${resolved}</div>`
      : "";
  const picture = r.hasImage
    ? `<a href="${api}/${r.id}/picture" target="_blank" rel="noopener">Picture</a>`
    : "";
  return `<li>
<div class="fb-meta">${esc(r.mine ? "You" : r.author)} · ${day} · <span class="fb-status" data-status="${esc(r.status)}">${esc(STATUS_WORDS[r.status] ?? r.status)}</span></div>
${esc(r.body) || "<i>(drawing only)</i>"}
${pins}${reply}
<div class="fb-acts"><button type="button" data-view="${esc(r.view ?? "")}">Go there</button>${picture}</div></li>`;
}

export function mountAskKyle({
  api = "/change_requests",
  page = window.location.pathname,
} = {}) {
  let open = false;
  let tool: "point" | "pen" = "point";
  let pins: LivePin[] = [];
  let strokes: [number, number][][] = [];
  let undo: ("pin" | "stroke")[] = [];
  let live: [number, number][] | null = null;
  let press: { x: number; y: number } | null = null;
  let toastTimer: ReturnType<typeof setTimeout> | undefined;

  const root = document.createElement("div");
  root.className = "fb";
  root.innerHTML = `
<canvas class="fb-ink" aria-hidden="true"></canvas><div class="fb-pins" aria-hidden="true"></div>
<section class="fb-panel" hidden aria-label="Ask Kyle to change something">
  <div class="fb-head"><b>Ask Kyle to change something</b><button type="button" data-act="fold" aria-expanded="true" aria-label="Fold this panel">▾</button><button type="button" data-act="close" aria-label="Close">×</button></div>
  <div class="fb-row"><div class="fb-tools" role="group" aria-label="Mark"><button type="button" data-tool="point">Point at things</button><button type="button" data-tool="pen">Circle a spot</button></div><button type="button" class="fb-plain" data-act="undo">Undo</button></div>
  <p class="fb-hint"></p>
  <textarea rows="3" maxlength="4000" placeholder="What should change? Or tell Kyle what you think."></textarea>
  <div class="fb-row fb-send-row"><span class="fb-who">Goes to Kyle. Only you and the bakery's admins see it.</span><button type="button" class="fb-plain" data-act="cancel">Cancel</button><button type="button" class="fb-send" data-act="send">Send</button></div>
  <details class="fb-list"><summary>Earlier requests</summary><ol></ol></details>
</section>
<button type="button" class="fb-button" data-whats-new="ask-kyle">Ask Kyle</button>
<div class="fb-toast" role="status" hidden></div>`;
  document.body.append(root);
  const $ = <T extends HTMLElement>(s: string) => root.querySelector(s) as T;
  const ink = $<HTMLCanvasElement>(".fb-ink");
  const g = ink.getContext("2d");
  const panel = $(".fb-panel");
  const layer = $(".fb-pins");
  const note = $<HTMLTextAreaElement>("textarea");
  const send = $<HTMLButtonElement>("[data-act=send]");
  const button = $<HTMLButtonElement>(".fb-button");

  function toast(msg: string) {
    const t = $(".fb-toast");
    t.textContent = msg;
    t.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => {
      t.hidden = true;
    }, 2800);
  }

  // Ink lives in client pixels on a full-window canvas, sized and drawn from
  // its own on-screen box: on a phone the fixed box and innerHeight differ
  // while the address bar shows or hides.
  let box = {
    left: 0,
    top: 0,
    width: window.innerWidth,
    height: window.innerHeight,
  };
  function sizeInk() {
    const b = ink.getBoundingClientRect();
    box =
      b.width && b.height
        ? b
        : {
            left: 0,
            top: 0,
            width: window.innerWidth,
            height: window.innerHeight,
          };
    const r = Math.min(window.devicePixelRatio || 1, 2);
    ink.width = Math.round(box.width * r);
    ink.height = Math.round(box.height * r);
    drawInk();
  }
  function paint(ctx: CanvasRenderingContext2D) {
    ctx.lineCap = ctx.lineJoin = "round";
    ctx.lineWidth = 4;
    ctx.strokeStyle = INK;
    for (const st of strokes) {
      ctx.beginPath();
      st.forEach(([x, y], i) => (i ? ctx.lineTo(x, y) : ctx.moveTo(x, y)));
      if (st.length === 1) ctx.lineTo(st[0][0] + 0.1, st[0][1]);
      ctx.stroke();
    }
  }
  function drawInk() {
    if (!g) return;
    const r = ink.width / box.width;
    g.setTransform(1, 0, 0, 1, 0, 0);
    g.clearRect(0, 0, ink.width, ink.height);
    g.setTransform(r, 0, 0, r, -box.left * r, -box.top * r); // strokes are in client pixels
    paint(g);
  }

  // The page holds still while there is ink on it: the ink is on the screen,
  // not on the things.
  function sync() {
    document.documentElement.style.overflow =
      open && (tool === "pen" || strokes.length > 0) ? "hidden" : "";
    root.classList.toggle("fb-inking", open && tool === "pen");
    $(".fb-hint").textContent =
      tool === "pen"
        ? "Draw on the page. It holds still while there is drawing on it; Undo to free it."
        : strokes.length
          ? "Tap things to number them. The page holds still while there is drawing on it."
          : "Tap things to number them. Scroll to move around; the numbers stay put.";
    root.querySelectorAll<HTMLElement>("[data-tool]").forEach((b) => {
      const on = b.dataset.tool === tool;
      b.classList.toggle("on", on);
      b.setAttribute("aria-pressed", String(on));
    });
    $<HTMLButtonElement>("[data-act=undo]").disabled = !undo.length;
  }

  function project(p: LivePin): [number, number] {
    if (p.node?.isConnected) {
      const b = p.node.getBoundingClientRect();
      return [b.left + p.fx * b.width, b.top + p.fy * b.height];
    }
    return [p.x - window.scrollX, p.y - window.scrollY];
  }

  function tick() {
    for (const p of pins) {
      p.dot.hidden = !open;
      if (!open) continue;
      const [x, y] = project(p);
      p.dot.style.left = `${x}px`;
      p.dot.style.top = `${y}px`;
    }
  }

  function addPin(x: number, y: number) {
    const hit = document.elementFromPoint(x, y);
    if (!hit || hit === document.body || hit === document.documentElement)
      return;
    const target = hit.closest("[data-comment-id]") || hit;
    const b = target.getBoundingClientRect();
    const dot = document.createElement("div");
    dot.className = "fb-pin";
    dot.textContent = String(pins.length + 1);
    layer.append(dot);
    const label =
      [(target as HTMLElement).dataset?.commentLabel, snippet(hit)]
        .filter(Boolean)
        .join(": ") || null;
    pins.push({
      x: Math.round(x + window.scrollX),
      y: Math.round(y + window.scrollY),
      id: selectorOf(target),
      label,
      node: target,
      fx: (x - b.left) / (b.width || 1),
      fy: (y - b.top) / (b.height || 1),
      dot,
    });
    undo.push("pin");
    if (label) toast(`${pins.length}: ${label}`);
    tick();
    sync();
  }

  function clear() {
    for (const p of pins) p.dot.remove();
    pins = [];
    strokes = [];
    undo = [];
    drawInk();
  }

  function fold(on: boolean) {
    panel.classList.toggle("fb-folded", on);
    const b = $("[data-act=fold]");
    b.textContent = on ? "▴" : "▾";
    b.setAttribute("aria-expanded", String(!on));
  }

  function setOpen(on: boolean) {
    open = on;
    panel.hidden = !on;
    button.hidden = on;
    fold(false);
    document.body.classList.toggle("fb-noting", on);
    if (on) {
      tool = "point";
      sizeInk();
      refresh();
    } else clear();
    sync();
    tick();
  }

  // Taps (not drags: a drag still scrolls) on the page become pins.
  const inside = (e: Event) =>
    e.target instanceof Node && root.contains(e.target);
  document.addEventListener("pointerdown", (e) => {
    press =
      open && tool === "point" && e.isPrimary && !inside(e)
        ? { x: e.clientX, y: e.clientY }
        : null;
  });
  document.addEventListener("pointerup", (e) => {
    if (!press) return;
    const moved =
      Math.hypot(e.clientX - press.x, e.clientY - press.y) > TAP_SLOP_PX;
    press = null;
    if (!moved) addPin(e.clientX, e.clientY);
  });
  document.addEventListener("pointercancel", () => {
    press = null;
  });
  // While the panel is open a tap marks a thing; it doesn't follow the link
  // or press the button.
  document.addEventListener(
    "click",
    (e) => {
      if (open && !inside(e)) {
        e.preventDefault();
        e.stopPropagation();
      }
    },
    true
  );

  ink.addEventListener("pointerdown", (e) => {
    if (tool !== "pen") return;
    const b = ink.getBoundingClientRect();
    if (
      Math.abs(b.height - box.height) > 0.5 ||
      Math.abs(b.top - box.top) > 0.5
    )
      sizeInk(); // the bar moved since
    ink.setPointerCapture(e.pointerId);
    live = [[e.clientX, e.clientY]];
    strokes.push(live);
    undo.push("stroke");
    drawInk();
    sync();
  });
  ink.addEventListener("pointermove", (e) => {
    if (live && ink.hasPointerCapture(e.pointerId)) {
      live.push([e.clientX, e.clientY]);
      drawInk();
    }
  });
  ink.addEventListener("pointerup", () => {
    live = null;
  });
  ink.addEventListener("pointercancel", () => {
    live = null;
  });

  root.querySelectorAll<HTMLElement>("[data-tool]").forEach((b) => {
    b.onclick = () => {
      tool = b.dataset.tool === "pen" ? "pen" : "point";
      sync();
    };
  });
  $("[data-act=undo]").onclick = () => {
    const last = undo.pop();
    if (last === "pin") pins.pop()?.dot.remove();
    else if (last === "stroke") {
      strokes.pop();
      drawInk();
    }
    sync();
  };
  $("[data-act=cancel]").onclick = () => setOpen(false);
  $("[data-act=close]").onclick = () => setOpen(false);
  $("[data-act=fold]").onclick = () =>
    fold(!panel.classList.contains("fb-folded"));
  button.addEventListener("click", () => setOpen(true));
  window.addEventListener("keydown", (e) => {
    if (e.key === "Escape" && open) setOpen(false);
  });
  const resized = () => {
    if (open) sizeInk();
    tick();
  };
  window.addEventListener("resize", resized);
  window.visualViewport?.addEventListener("resize", resized);
  window.addEventListener("scroll", tick, { capture: true, passive: true });

  // The picture: the ink and the numbered pins on white, the size of the
  // window. A page's DOM can't be snapshotted like a canvas, so whoever reads
  // the request lays this over a screenshot of `link` at `viewport`
  // (bin/change-requests show does it). Pen marks exist only here.
  function snapshot(quality: number): string | null {
    sizeInk();
    const r = Math.min(window.devicePixelRatio || 1, 2);
    const w = Math.round(Math.min(MAX_PICTURE_PX, box.width * r));
    const s = w / box.width;
    const h = Math.round(box.height * s);
    const out = document.createElement("canvas");
    out.width = w;
    out.height = h;
    const c = out.getContext("2d");
    if (!c) return null;
    c.fillStyle = "#fff";
    c.fillRect(0, 0, w, h);
    c.setTransform(s, 0, 0, s, -box.left * s, -box.top * s);
    paint(c);
    c.setTransform(1, 0, 0, 1, 0, 0);
    tick();
    for (const p of pins) {
      const x = (parseFloat(p.dot.style.left) - box.left) * s;
      const y = (parseFloat(p.dot.style.top) - box.top) * s;
      const rad = 13 * s;
      c.fillStyle = "#fff";
      c.beginPath();
      c.arc(x, y, rad + 2 * s, 0, 7);
      c.fill();
      c.fillStyle = INK;
      c.beginPath();
      c.arc(x, y, rad, 0, 7);
      c.fill();
      c.fillStyle = "#fff";
      c.font = `600 ${13 * s}px system-ui, sans-serif`;
      c.textAlign = "center";
      c.textBaseline = "middle";
      c.fillText(p.dot.textContent ?? "", x, y + 0.5);
    }
    return out.toDataURL("image/jpeg", quality);
  }
  function picture(): string | null {
    if (!pins.length && !strokes.length) return null;
    for (const q of [0.82, 0.65, 0.45]) {
      const img = snapshot(q);
      if (img && img.length <= MAX_IMAGE_CHARS) return img;
    }
    return null;
  }

  const headers = () => ({
    "Content-Type": "application/json",
    Accept: "application/json",
    "X-CSRF-Token": csrfToken() ?? "",
  });

  send.onclick = async () => {
    const body = note.value.trim();
    if (!body && !pins.length && !strokes.length) {
      toast("Write a note, tap something, or draw first");
      return;
    }
    const payload = {
      page,
      body,
      link: `${window.location.origin}${window.location.pathname}${window.location.search}#y=${Math.round(window.scrollY)}`,
      view: `${Math.round(window.scrollX)},${Math.round(window.scrollY)}`,
      viewport: `${window.innerWidth}x${window.innerHeight}`,
      pins: pins.map(({ x, y, id, label }) => ({ x, y, id, label })),
      strokes: strokes.length,
      image: picture(),
    };
    send.disabled = true;
    try {
      const r = await fetch(api, {
        method: "POST",
        headers: headers(),
        body: JSON.stringify(payload),
      });
      if (!r.ok)
        throw new Error(
          (await r.json().catch(() => ({}))).error || String(r.status)
        );
      // Keep the tool they were using: resetting it turns their next circle into a scroll.
      note.value = "";
      clear();
      sync();
      toast("Sent to Kyle. Thanks!");
      refresh(true);
    } catch (e) {
      console.error(e);
      toast("That didn’t send. Try again in a moment.");
    } finally {
      send.disabled = false;
    }
  };

  // Earlier requests from this page, with Kyle's replies.
  async function refresh(openList = false) {
    const list = $<HTMLDetailsElement>(".fb-list");
    const ol = list.querySelector("ol") as HTMLOListElement;
    const summary = list.querySelector("summary") as HTMLElement;
    try {
      const r = await fetch(`${api}?page=${encodeURIComponent(page)}`, {
        cache: "no-store",
        headers: { Accept: "application/json" },
      });
      if (!r.ok) throw new Error(String(r.status));
      const { requests } = (await r.json()) as { requests: EarlierRequest[] };
      summary.textContent = `Earlier requests on this page (${requests.length})`;
      if (openList || requests.some((q) => q.reply)) list.open = true;
      ol.innerHTML =
        requests.map((q) => requestHtml(q, api)).join("") ||
        '<li class="fb-meta">Nothing yet.</li>';
      ol.querySelectorAll<HTMLElement>("[data-view]").forEach((b) => {
        b.onclick = () => {
          const [x, y] = String(b.dataset.view).split(",").map(Number);
          window.scrollTo(x || 0, y || 0);
          tick();
        };
      });
    } catch (e) {
      console.error(e);
      summary.textContent = "Earlier requests (couldn’t load)";
    }
  }

  const m = window.location.hash.match(/[#&]y=(\d+)/);
  if (m)
    window.addEventListener("load", () => window.scrollTo(0, Number(m[1])));

  sync();
  return {
    open: () => setOpen(true),
    close: () => setOpen(false),
    isOpen: () => open,
    refresh,
  };
}
