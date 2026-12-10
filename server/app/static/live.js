// Live screen: shows each new photo as soon as it arrives, and in between
// cycles through the latest ones. Hidden photos never show (the server leaves them out).
"use strict";

const RECENT = 30;
const POLL_MS = 4000;
let SHOW_MS = 7000; // each photo in the rotation (set from the admin page)
const FRESH_MS = 10000; // a photo just taken stays up longer

const imgs = [document.getElementById("shot-a"), document.getElementById("shot-b")];
const waiting = document.getElementById("waiting");
const tag = document.getElementById("tag");
const eventEl = document.getElementById("event");
document.getElementById("url").textContent = location.host;
const waitingTitle = document.getElementById("waiting-title");
const pinForm = document.getElementById("live-pin");
const pinInput = document.getElementById("live-pin-input");
const pinError = document.getElementById("live-pin-error");
const titleEl = document.getElementById("theme-title");
const DEFAULT_TITLE = titleEl.innerHTML;
const WAITING_TEXT = waitingTitle.textContent;

// Settings from the admin page; refreshed every poll.
let live = { status: "open", interval: 7, starred_only: false, theme: "christmas", title: "", message: "" };

let recent = []; // newest first
let newestSeen = 0;
let fresh = []; // just-arrived photo ids, oldest first
let current = null;
let front = 0;
let index = -1;
let timer = null;

async function loadConfig() {
  live = await getJson("/live/config");
  SHOW_MS = live.interval * 1000;
  document.body.classList.toggle("theme-plain", live.theme === "plain");
  if (live.title) titleEl.textContent = live.title;
  else if (titleEl.textContent !== DEFAULT_TITLE) titleEl.innerHTML = DEFAULT_TITLE;
  if (live.message) {
    thanksEl.textContent = live.message;
    thanksEl.classList.remove("fade");
  }
  const blocked = live.status !== "open";
  const asking = live.status === "pin";
  document.body.classList.toggle("asking", asking);
  pinForm.hidden = !asking;
  waitingTitle.textContent = {
    off: "The live screen is off",
    closed: "The gallery is closed for now",
    pin: "Enter the PIN to start the live screen",
  }[live.status] || WAITING_TEXT;
  if (asking && document.activeElement !== pinInput) pinInput.focus();
  return !blocked;
}

pinForm.addEventListener("submit", async (e) => {
  e.preventDefault();
  pinError.textContent = "";
  const res = await fetch("/access", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ pin: pinInput.value, scope: live.pin_scope || "live" }),
  }).catch(() => null);
  if (!res || !res.ok) {
    const data = res ? await res.json().catch(() => ({})) : {};
    pinError.textContent = typeof data.detail === "string" ? data.detail : "Can't reach the server";
    return;
  }
  pinInput.value = "";
  poll();
});

async function getJson(url) {
  const res = await fetch(url, { cache: "no-store" });
  if (!res.ok) throw new Error(`${res.status} ${url}`);
  return res.json();
}

async function poll() {
  try {
    if (!(await loadConfig())) {
      recent = [];
      waiting.hidden = false;
      hideAll();
      return;
    }
    const filter = live.starred_only ? "&status=starred" : "";
    const [event, photos] = await Promise.all([getJson("/event"), getJson(`/photos?limit=${RECENT}${filter}`)]);
    eventEl.textContent = event.name === "My event" ? "Face Gallery" : event.name;
    document.title = `${eventEl.textContent} · Live`;
    const firstLoad = newestSeen === 0 && !recent.length;
    for (const p of photos.slice().reverse()) {
      if (p.id > newestSeen) {
        if (!firstLoad) fresh.push(p.id);
        newestSeen = p.id;
      }
    }
    recent = photos;
    fresh = fresh.filter((id) => recent.some((p) => p.id === id));
    waiting.hidden = recent.length > 0;
    waitingTitle.textContent = live.starred_only ? "Starred photos appear here" : WAITING_TEXT;
    if (!recent.length) {
      hideAll();
    } else if (fresh.length || !current || !recent.some((p) => p.id === current)) {
      advance(); // something new, or what's showing was deleted or hidden
    }
  } catch (err) {
    console.error(err);
  }
}

function hideAll() {
  current = null;
  for (const img of imgs) img.classList.remove("on");
  tag.hidden = true;
}

function advance() {
  clearTimeout(timer);
  if (!recent.length) return;
  let id;
  let isFresh = false;
  if (fresh.length) {
    id = fresh.shift();
    isFresh = true;
    index = 0;
  } else {
    index = (index + 1) % recent.length;
    id = recent[index].id;
  }
  show(id, isFresh);
  timer = setTimeout(advance, isFresh ? FRESH_MS : SHOW_MS);
}

function show(id, isFresh) {
  current = id;
  const next = imgs[1 - front];
  next.onload = () => {
    if (current !== id) return;
    next.classList.add("on");
    imgs[front].classList.remove("on");
    front = 1 - front;
    tag.hidden = !isFresh;
  };
  next.alt = isFresh ? "Photo just taken" : "Photo from the booth";
  next.src = `/photos/${id}/image`;
}

// ---- Christmas touches: a string of lights and rotating thank-you lines ----

const THANKS = [
  "Grateful for every smile today",
  "Thankful for the people beside us",
  "Counting blessings, not just photos",
  "Joy shared is joy doubled",
  "Thank you for being here",
  "Gratitude turns what we have into enough",
];
const THANKS_MS = 9000;
const BULB_COLOURS = ["#f5c86a", "#e0414f", "#5fbf7f", "#fff1cf", "#e88a3c"];

function hangLights() {
  const lights = document.getElementById("lights");
  const count = Math.max(12, Math.round(window.innerWidth / 70));
  lights.replaceChildren();
  for (let i = 0; i < count; i++) {
    const bulb = document.createElement("span");
    bulb.className = "bulb";
    bulb.style.setProperty("--c", BULB_COLOURS[i % BULB_COLOURS.length]);
    bulb.style.setProperty("--d", `${((i * 0.7) % 3.2).toFixed(2)}s`);
    bulb.style.marginTop = `${(Math.sin((i / count) * Math.PI * 12) * 0.9 + 1.6).toFixed(2)}vmin`;
    lights.append(bulb);
  }
}

const thanksEl = document.getElementById("thanks");
let thanksIndex = 0;
function nextThanks() {
  if (live.message) return; // the host set their own line
  thanksEl.classList.add("fade");
  setTimeout(() => {
    thanksIndex = (thanksIndex + 1) % THANKS.length;
    thanksEl.textContent = THANKS[thanksIndex];
    thanksEl.classList.remove("fade");
  }, 600);
}

hangLights();
window.addEventListener("resize", hangLights);
setInterval(nextThanks, THANKS_MS);

poll();
setInterval(poll, POLL_MS);
