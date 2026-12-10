// Live screen: shows each new photo as soon as it arrives, and in between
// cycles through the latest ones, one at a time or as a wall of photos.
// Hidden photos never show (the server leaves them out).
"use strict";

const RECENT = 30;
const POLL_MS = 4000;
const PULSE_MS = 1000; // the booth's countdown and the photo counter
let SHOW_MS = 7000; // each photo in the rotation (set from the admin page)
const FRESH_MS = 10000; // a photo just taken stays up longer
const SINGLES_PER_WALL = 5; // "mixed": a wall of photos after this many single ones
const WALL_MIN_MS = 14000;
const SWAP_MS = 2600; // one tile of the wall changes this often
const MOSAIC_MIN = 4; // fewer photos than this, and the wall waits

const $ = (id) => document.getElementById(id);
const imgs = [$("shot-a"), $("shot-b")];
const waiting = $("waiting");
const tag = $("tag");
const namesEl = $("names");
const counterEl = $("counter");
const eventEl = $("event");
const mosaicEl = $("mosaic");
const thanksEl = $("thanks");
$("url").textContent = location.host;
const waitingTitle = $("waiting-title");
const pinForm = $("live-pin");
const pinInput = $("live-pin-input");
const pinError = $("live-pin-error");
const titleEl = $("theme-title");
const kickerText = $("kicker-text");
const WAITING_TEXT = waitingTitle.textContent;
const reduceMotion = matchMedia("(prefers-reduced-motion: reduce)").matches;

// Each look has its own heading, kicker and rotating lines; the admin page can override the title and line.
const THEMES = {
  christmas: {
    kicker: "Merry Christmas",
    title: "Attitude of <em>Gratitude</em>",
    lines: [
      "Grateful for every smile today",
      "Thankful for the people beside us",
      "Counting blessings, not just photos",
      "Joy shared is joy doubled",
      "Thank you for being here",
      "Gratitude turns what we have into enough",
    ],
  },
  plain: { kicker: "", title: "Attitude of <em>Gratitude</em>", lines: ["Thank you for being here", "Every smile counts"] },
  gold: {
    kicker: "Welcome",
    title: "A night to <em>remember</em>",
    lines: ["Thank you for celebrating with us", "Here's to good company", "Every moment, kept", "Cheers to tonight"],
  },
  party: {
    kicker: "Strike a pose",
    title: "Let's <em>party</em>",
    lines: ["Turn it up!", "Best night ever", "Squad goals, captured", "Dance like nobody's watching (we are)"],
  },
  bright: {
    kicker: "Say cheese",
    title: "Smiles <em>all around</em>",
    lines: ["So happy you're here", "Making memories together", "Every smile tells a story", "Thanks for the good vibes"],
  },
};

// Settings from the admin page; refreshed every poll.
let live = {
  status: "open", interval: 7, starred_only: false, theme: "christmas", title: "", message: "",
  layout: "mixed", names: true, motion: true, counter: true, countdown: true,
};

let recent = []; // newest first
let persons = new Map(); // id -> name, for the caption
let newestSeen = 0;
let fresh = []; // just-arrived photo ids, oldest first
let current = null;
let front = 0;
let index = -1;
let timer = null;
let mode = "none"; // what's on screen: none, single or wall
let singlesSinceWall = 0;
let failures = 0;
let lastLayout = null;

function themeOf() {
  return THEMES[live.theme] || THEMES.christmas;
}

async function loadConfig() {
  live = await getJson("/live/config");
  SHOW_MS = live.interval * 1000;
  const theme = themeOf();
  document.body.className = document.body.className.replace(/\btheme-\S+/g, "").trim();
  document.body.classList.add(`theme-${THEMES[live.theme] ? live.theme : "christmas"}`);
  document.body.classList.toggle("motion", live.motion && !reduceMotion);
  kickerText.textContent = theme.kicker;
  if (live.title) titleEl.textContent = live.title;
  else if (titleEl.innerHTML !== theme.title) titleEl.innerHTML = theme.title;
  if (live.message) {
    thanksEl.textContent = live.message;
    thanksEl.classList.remove("fade");
  } else if (!theme.lines.includes(thanksEl.textContent)) {
    thanksEl.textContent = theme.lines[0];
  }
  counterEl.hidden = !live.counter || !counterEl.textContent;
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
    const open = await loadConfig();
    setOnline(true);
    if (!open) {
      recent = [];
      waiting.hidden = false;
      hideAll();
      return;
    }
    const filter = live.starred_only ? "&status=starred" : "";
    const [event, photos, people] = await Promise.all([
      getJson("/event"),
      getJson(`/photos?limit=${RECENT}${filter}`),
      live.names ? getJson("/persons") : Promise.resolve(null),
    ]);
    if (people) persons = new Map(people.filter((p) => p.name).map((p) => [p.id, p.name]));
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
    const layoutChanged = lastLayout !== null && lastLayout !== live.layout;
    lastLayout = live.layout;
    if (!recent.length) {
      hideAll();
    } else if (
      fresh.length ||
      layoutChanged ||
      mode === "none" ||
      (mode === "single" && !recent.some((p) => p.id === current))
    ) {
      advance(); // something new, the layout changed, or what's showing was deleted or hidden
    } else if (mode === "wall") {
      refreshWall();
    } else if (mode === "single") {
      showNames(current, namesEl.dataset.fresh === "1");
    }
  } catch (err) {
    console.error(err);
    setOnline(false);
  }
}

function hideAll() {
  clearTimeout(timer);
  current = null;
  mode = "none";
  for (const img of imgs) img.classList.remove("on");
  hideWall();
  tag.hidden = true;
  namesEl.hidden = true;
}

function wallWanted() {
  if (recent.length < MOSAIC_MIN) return false;
  if (live.layout === "mosaic") return true;
  return live.layout === "mixed" && singlesSinceWall >= SINGLES_PER_WALL;
}

function advance() {
  clearTimeout(timer);
  if (!recent.length) return;
  if (fresh.length) {
    const id = fresh.shift();
    index = 0;
    showSingle(id, true);
    timer = setTimeout(advance, FRESH_MS);
    return;
  }
  if (wallWanted()) {
    singlesSinceWall = 0;
    showWall();
    // "mosaic" keeps the wall up until a new photo arrives; "mixed" goes back to single photos.
    if (live.layout === "mixed") timer = setTimeout(advance, Math.max(WALL_MIN_MS, SHOW_MS * 2));
    return;
  }
  index = (index + 1) % recent.length;
  singlesSinceWall++;
  showSingle(recent[index].id, false);
  timer = setTimeout(advance, SHOW_MS);
}

// ---- one photo at a time ---------------------------------------------------------------

function showSingle(id, isFresh) {
  current = id;
  mode = "single";
  hideWall();
  const next = imgs[1 - front];
  next.onload = () => {
    if (current !== id || mode !== "single") return;
    next.style.setProperty("--show", `${(isFresh ? FRESH_MS : SHOW_MS) + 1500}ms`);
    next.dataset.drift = String(id % 4);
    next.classList.remove("on");
    void next.offsetWidth; // restart the slow zoom
    next.classList.add("on");
    imgs[front].classList.remove("on");
    front = 1 - front;
    tag.hidden = !isFresh;
    showNames(id, isFresh);
  };
  next.alt = isFresh ? "Photo just taken" : "Photo from the booth";
  next.src = `/photos/${id}/preview?size=screen`;
}

function showNames(id, isFresh) {
  namesEl.dataset.fresh = isFresh ? "1" : "0";
  const photo = recent.find((p) => p.id === id);
  const names = [];
  if (live.names && photo) {
    for (const face of photo.faces) {
      const name = persons.get(face.person_id);
      if (name && !names.includes(name)) names.push(name);
    }
  }
  namesEl.hidden = names.length === 0;
  namesEl.textContent = names.length ? joinNames(names) : "";
}

function joinNames(names) {
  if (names.length === 1) return names[0];
  if (names.length > 4) return `${names.slice(0, 3).join(", ")} and ${names.length - 3} more`;
  return `${names.slice(0, -1).join(", ")} and ${names[names.length - 1]}`;
}

// ---- a wall of photos --------------------------------------------------------------------

let swapTimer = null;
let wallNext = 0; // where in `recent` the next swapped-in photo comes from

function cellCount() {
  return innerWidth >= innerHeight ? 6 : 4;
}

function showWall() {
  mode = "wall";
  current = null;
  for (const img of imgs) img.classList.remove("on");
  tag.hidden = true;
  namesEl.hidden = true;
  const count = Math.min(cellCount(), recent.length);
  mosaicEl.dataset.count = String(count);
  const cells = [];
  for (let i = 0; i < count; i++) {
    const cell = document.createElement("div");
    cell.className = "cell";
    cell.style.setProperty("--i", i);
    cells.push(cell);
    placeInCell(cell, recent[i].id, i * 90);
  }
  mosaicEl.replaceChildren(...cells);
  wallNext = count % recent.length;
  mosaicEl.classList.add("on");
  document.body.classList.add("walling");
  clearInterval(swapTimer);
  swapTimer = setInterval(swapOne, SWAP_MS);
}

function hideWall() {
  clearInterval(swapTimer);
  swapTimer = null;
  mosaicEl.classList.remove("on");
  document.body.classList.remove("walling");
}

function placeInCell(cell, id, delay = 0) {
  const img = new Image();
  img.alt = "";
  img.decoding = "async";
  img.onload = () => {
    cell.dataset.id = String(id);
    setTimeout(() => {
      img.classList.add("on");
      // Drop the photo underneath once the new one has faded in.
      setTimeout(() => { for (const old of [...cell.children]) if (old !== img) old.remove(); }, 1200);
    }, delay);
  };
  cell.append(img);
  img.src = `/photos/${id}/preview`;
}

function swapOne() {
  const cells = [...mosaicEl.children];
  if (!cells.length || recent.length <= cells.length) return;
  const showing = new Set(cells.map((c) => Number(c.dataset.id)));
  let id = null;
  for (let tries = 0; tries < recent.length; tries++) {
    const candidate = recent[wallNext].id;
    wallNext = (wallNext + 1) % recent.length;
    if (!showing.has(candidate)) { id = candidate; break; }
  }
  if (id === null) return;
  const cell = cells[Math.floor(Math.random() * cells.length)];
  placeInCell(cell, id);
}

/// Photos on the wall that were deleted or hidden are swapped out.
function refreshWall() {
  if (recent.length < MOSAIC_MIN) { advance(); return; }
  const ids = new Set(recent.map((p) => p.id));
  const cells = [...mosaicEl.children];
  if (cells.length !== Math.min(cellCount(), recent.length) && cells.length < recent.length) { showWall(); return; }
  for (const cell of cells) {
    if (!ids.has(Number(cell.dataset.id))) {
      const spare = recent.find((p) => !cells.some((c) => Number(c.dataset.id) === p.id));
      if (spare) placeInCell(cell, spare.id);
    }
  }
}

// ---- the booth's countdown, and the photo counter -----------------------------------

const countdownEl = $("countdown");
const countdownNum = $("countdown-num");
let countdownSeen = null;
let countdownTick = null;

async function pulse() {
  if (live.status !== "open" || document.hidden) return;
  try {
    const data = await getJson("/live/pulse");
    if (data.total != null) {
      counterEl.textContent = `${data.total.toLocaleString()} ${data.total === 1 ? "smile" : "smiles"} captured`;
      counterEl.hidden = !live.counter || data.total === 0;
    }
    const c = data.countdown;
    if (countdownSeen === null) {
      countdownSeen = c ? c.id : 0; // don't replay a countdown that was already running before this page opened
      if (c && c.ends_in_ms > 0) startCountdown(c);
      return;
    }
    if (c && c.id !== countdownSeen) {
      countdownSeen = c.id;
      startCountdown(c);
    }
  } catch (err) {
    console.error(err);
  }
}

function startCountdown(c) {
  const ends = performance.now() + c.ends_in_ms;
  clearInterval(countdownTick);
  countdownEl.hidden = false;
  const render = () => {
    const left = ends - performance.now();
    if (left > 0) {
      const n = String(Math.ceil(left / 1000));
      if (countdownNum.textContent !== n) {
        countdownNum.textContent = n;
        countdownEl.classList.remove("smile");
        restartAnimation(countdownNum);
      }
    } else if (left > -1600) {
      if (!countdownEl.classList.contains("smile")) {
        countdownNum.textContent = "Smile!";
        countdownEl.classList.add("smile");
        restartAnimation(countdownNum);
      }
    } else {
      clearInterval(countdownTick);
      countdownEl.hidden = true;
      countdownEl.classList.remove("smile");
    }
  };
  render();
  countdownTick = setInterval(render, 100);
}

function restartAnimation(el) {
  el.style.animation = "none";
  void el.offsetWidth;
  el.style.animation = "";
}

// ---- kiosk: stay awake, full screen, hide the cursor, say when offline -------------

const offlineEl = $("offline");
function setOnline(ok) {
  failures = ok ? 0 : failures + 1;
  offlineEl.hidden = failures < 2;
}

let wakeLock = null;
async function keepAwake() {
  // Needs https; on a plain-http booth network the TV's own sleep setting applies.
  if (!("wakeLock" in navigator) || document.hidden || wakeLock) return;
  try {
    wakeLock = await navigator.wakeLock.request("screen");
    wakeLock.addEventListener("release", () => { wakeLock = null; });
  } catch (err) {
    console.warn("Screen wake lock not available", err);
  }
}
document.addEventListener("visibilitychange", () => {
  if (!document.hidden) { keepAwake(); pulse(); }
});

const fullscreenButton = $("fullscreen");
function toggleFullscreen() {
  if (document.fullscreenElement) document.exitFullscreen?.();
  else document.documentElement.requestFullscreen?.().catch(() => {});
}
fullscreenButton.addEventListener("click", toggleFullscreen);
fullscreenButton.hidden = !document.documentElement.requestFullscreen;
document.addEventListener("fullscreenchange", () => {
  fullscreenButton.setAttribute("aria-label", document.fullscreenElement ? "Leave full screen" : "Full screen");
});
document.addEventListener("dblclick", (e) => { if (!e.target.closest("form")) toggleFullscreen(); });
document.addEventListener("keydown", (e) => {
  if (e.target.closest?.("input")) return;
  if (e.key === "f" || e.key === "F") toggleFullscreen();
});

// The cursor and the full-screen button show only while the mouse moves.
let idleTimer = null;
document.addEventListener("pointermove", () => {
  document.body.classList.add("awake");
  clearTimeout(idleTimer);
  idleTimer = setTimeout(() => document.body.classList.remove("awake"), 2500);
});

// ---- Christmas touches: a string of lights and rotating lines ---------------------

const THANKS_MS = 9000;
const BULB_COLOURS = ["#f5c86a", "#e0414f", "#5fbf7f", "#fff1cf", "#e88a3c"];

function hangLights() {
  const lights = $("lights");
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

let thanksIndex = 0;
function nextThanks() {
  if (live.message) return; // the host set their own line
  const lines = themeOf().lines;
  thanksEl.classList.add("fade");
  setTimeout(() => {
    thanksIndex = (thanksIndex + 1) % lines.length;
    thanksEl.textContent = lines[thanksIndex];
    thanksEl.classList.remove("fade");
  }, 600);
}

let resizeTimer = null;
window.addEventListener("resize", () => {
  hangLights();
  clearTimeout(resizeTimer);
  resizeTimer = setTimeout(() => { if (mode === "wall") showWall(); }, 400);
});

hangLights();
setInterval(nextThanks, THANKS_MS);
keepAwake();

poll();
setInterval(poll, POLL_MS);
setInterval(pulse, PULSE_MS);
