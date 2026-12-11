// Live screen: shows each new photo as soon as it arrives, and in between
// cycles through the latest ones: one at a time, as a wall, as prints on a pile,
// two side by side, with a filmstrip, or with a person in the spotlight now and then.
// Hidden photos never show (the server leaves them out).
"use strict";

const RECENT = 30;
const POLL_MS = 4000;
const PULSE_MS = 1000; // the booth's countdown and the photo counter
let SHOW_MS = 7000; // each photo in the rotation (set from the admin page)
const FRESH_MS = 10000; // a photo just taken stays up longer
const SINGLES_PER_WALL = 5; // "mixed" and "spotlight": a wall or a person after this many single ones
const WALL_MIN_MS = 14000;
const SWAP_MS = 2600; // one tile of the wall changes this often
const MOSAIC_MIN = 4; // fewer photos than this, and the wall waits
const PILE_MAX = 7; // prints kept on the pile
const SPOT_PHOTOS = 3; // photos next to the person in the spotlight

const $ = (id) => document.getElementById(id);
const imgs = [$("shot-a"), $("shot-b")];
const waiting = $("waiting");
const tag = $("tag");
const namesEl = $("names");
const counterEl = $("counter");
const eventEl = $("event");
const mosaicEl = $("mosaic");
const pileEl = $("pile");
const pairEl = $("pair");
const stripEl = $("strip");
const stripTrack = $("strip-track");
const spotEl = $("spot");
const SCENES = { wall: mosaicEl, pile: pileEl, pair: pairEl, spot: spotEl };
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
  frost: {
    kicker: "Season's greetings",
    title: "Winter <em>Wonderland</em>",
    lines: [
      "Snowflakes fall, memories stay",
      "Thankful for every warm smile on a cold night",
      "Grateful for the magic of the season",
      "Thank you for being here",
    ],
  },
  starlight: {
    kicker: "All is calm, all is bright",
    title: "Silent <em>Night</em>",
    lines: [
      "Grateful under the same stars",
      "Thankful for every shining moment",
      "Wishing you peace and joy",
      "Thank you for lighting up tonight",
    ],
  },
  candycane: {
    kicker: "Happy holidays",
    title: "Merry &amp; <em>Bright</em>",
    lines: [
      "Sweet moments, captured",
      "Thankful for every sweet smile",
      "Joy to all, and to all a good photo",
      "Thank you for being here",
    ],
  },
  fireside: {
    kicker: "Home for the holidays",
    title: "Warm <em>Wishes</em>",
    lines: [
      "Gathered close, grateful hearts",
      "The best gifts are the people around us",
      "Here's to cozy moments together",
      "Thank you for sharing the season",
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
  layout: "mixed", size: "normal", names: true, motion: true, counter: true, countdown: true,
};

let recent = []; // newest first
let persons = new Map(); // id -> named person ({ name, cover_url, photo_count }), for captions and the spotlight
let newestSeen = 0;
let fresh = []; // just-arrived photo ids, oldest first
let current = null;
let front = 0;
let index = -1;
let timer = null;
let mode = "none"; // what's on screen: none, single, wall, pile, pair or spot
let shown = []; // the photo ids on screen (single, pair, spot)
let singlesSinceWall = 0;
let failures = 0;
let lastLayout = null;
let lastSize = null;

function themeOf() {
  return THEMES[live.theme] || THEMES.christmas;
}

async function loadConfig() {
  live = await getJson("/live/config");
  SHOW_MS = live.interval * 1000;
  const theme = themeOf();
  document.body.className = document.body.className.replace(/\btheme-\S+/g, "").trim();
  const themeName = THEMES[live.theme] ? live.theme : "christmas";
  document.body.classList.add(`theme-${themeName}`);
  buildFx(themeName);
  document.body.classList.toggle("motion", live.motion && !reduceMotion);
  for (const size of ["large", "full"]) document.body.classList.toggle(`size-${size}`, live.size === size);
  if (live.size !== lastSize) {
    lastSize = live.size;
    requestAnimationFrame(() => updateStrip()); // the strip re-centres for the new width
  }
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
      live.names || live.layout === "spotlight" ? getJson("/persons") : Promise.resolve(null),
    ]);
    if (people) persons = new Map(people.filter((p) => p.name).map((p) => [p.id, p]));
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
    const gone = (id) => !recent.some((p) => p.id === id);
    if (live.layout === "filmstrip") updateStrip();
    if (!recent.length) {
      hideAll();
    } else if (fresh.length || layoutChanged || mode === "none" || shown.some(gone)) {
      advance(); // something new, the layout changed, or what's showing was deleted or hidden
    } else if (mode === "wall") {
      refreshWall();
    } else if (mode === "pile") {
      for (const print of [...pileEl.children]) if (gone(Number(print.dataset.id))) print.remove();
    } else if (mode === "single") {
      showNames([current], namesEl.dataset.fresh === "1");
    } else if (mode === "pair") {
      showNames(shown, false);
    }
  } catch (err) {
    console.error(err);
    setOnline(false);
  }
}

function hideAll() {
  clearTimeout(timer);
  current = null;
  setScene("none");
  tag.hidden = true;
  namesEl.hidden = true;
}

// Shows one layout and hides the others. The side decorations make way for the wide ones.
function setScene(next) {
  mode = next;
  if (next !== "single") for (const img of imgs) img.classList.remove("on");
  if (next !== "wall") { clearInterval(swapTimer); swapTimer = null; }
  if (next !== "pile") pileEl.replaceChildren();
  if (next !== "single" && next !== "pair" && next !== "spot") shown = [];
  for (const [name, el] of Object.entries(SCENES)) el.classList.toggle("on", name === next);
  const strip = next === "single" && live.layout === "filmstrip";
  stripEl.classList.toggle("on", strip);
  document.body.classList.toggle("filmstrip", strip);
  document.body.classList.toggle("walling", ["wall", "pair", "spot"].includes(next) || strip);
}

function wallWanted() {
  if (recent.length < MOSAIC_MIN) return false;
  if (live.layout === "mosaic") return true;
  return live.layout === "mixed" && singlesSinceWall >= SINGLES_PER_WALL;
}

function advance() {
  clearTimeout(timer);
  if (!recent.length) return;
  const layout = live.layout;
  if (fresh.length) {
    const id = fresh.shift();
    index = 0;
    if (layout === "polaroid") showPrint(id, true);
    else showSingle(id, true);
    timer = setTimeout(advance, FRESH_MS);
    return;
  }
  if (wallWanted()) {
    singlesSinceWall = 0;
    showWall();
    // "mosaic" keeps the wall up until a new photo arrives; "mixed" goes back to single photos.
    if (layout === "mixed") timer = setTimeout(advance, Math.max(WALL_MIN_MS, SHOW_MS * 2));
    return;
  }
  if (layout === "spotlight" && singlesSinceWall >= SINGLES_PER_WALL) {
    singlesSinceWall = 0;
    if (showSpot()) {
      timer = setTimeout(advance, Math.max(WALL_MIN_MS, SHOW_MS * 2));
      return;
    }
  }
  index = (index + 1) % recent.length;
  if (layout === "pair" && recent.length >= 2) {
    const second = (index + 1) % recent.length;
    showPair(recent[index].id, recent[second].id);
    index = second;
  } else if (layout === "polaroid") {
    showPrint(recent[index].id, false);
  } else {
    singlesSinceWall++;
    showSingle(recent[index].id, false);
  }
  timer = setTimeout(advance, SHOW_MS);
}

// ---- one photo at a time ---------------------------------------------------------------

// A photo's preview address with its ?v= tag, so the screen's browser keeps it.
function previewUrl(id, size) {
  const photo = recent.find((p) => p.id === id);
  const url = photo?.preview_url || `/photos/${id}/preview`;
  return size ? `${url}${url.includes("?") ? "&" : "?"}size=${size}` : url;
}

function showSingle(id, isFresh) {
  current = id;
  shown = [id];
  setScene("single");
  updateStrip();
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
    showNames([id], isFresh);
  };
  next.alt = isFresh ? "Photo just taken" : "Photo from the booth";
  next.src = previewUrl(id, "screen");
}

// The names of the people in these photos, when the admin page shows names.
function namesIn(ids) {
  const names = [];
  if (!live.names) return names;
  for (const id of ids) {
    const photo = recent.find((p) => p.id === id);
    for (const face of photo?.faces || []) {
      const name = persons.get(face.person_id)?.name;
      if (name && !names.includes(name)) names.push(name);
    }
  }
  return names;
}

function showNames(ids, isFresh) {
  namesEl.dataset.fresh = isFresh ? "1" : "0";
  const names = namesIn(ids);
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
  setScene("wall");
  current = null;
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
  clearInterval(swapTimer);
  swapTimer = setInterval(swapOne, SWAP_MS);
}

function placeInCell(cell, id, delay = 0, size = undefined) {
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
  img.src = previewUrl(id, size);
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

// ---- prints dropping onto a pile ------------------------------------------------------

function showPrint(id, isFresh) {
  current = id;
  if (mode !== "pile") setScene("pile");
  tag.hidden = !isFresh;
  namesEl.hidden = true; // the names go on the print instead
  const img = new Image();
  img.alt = "";
  img.decoding = "async";
  img.onload = () => {
    if (mode !== "pile" || current !== id) return;
    const spread = (n) => ((Math.random() * 2 - 1) * n).toFixed(1);
    const print = document.createElement("figure");
    print.className = "print";
    print.dataset.id = String(id);
    // A photo just taken lands near the middle; the others land a little to either side.
    print.style.setProperty("--x", `${isFresh ? spread(2) : spread(16)}vw`);
    print.style.setProperty("--y", `${spread(isFresh ? 1 : 2)}vh`);
    print.style.setProperty("--r", `${spread(isFresh ? 3 : 8)}deg`);
    const caption = document.createElement("figcaption");
    const names = namesIn([id]);
    caption.textContent = names.length ? joinNames(names) : isFresh ? "Just taken" : "";
    print.append(img, caption);
    for (const old of pileEl.children) old.classList.add("under");
    pileEl.append(print);
    while (pileEl.children.length > PILE_MAX) pileEl.firstElementChild.remove();
  };
  img.src = previewUrl(id, "screen");
}

// ---- two photos side by side -----------------------------------------------------------

function showPair(a, b) {
  current = null;
  shown = [a, b];
  setScene("pair");
  tag.hidden = true;
  const halves = [...pairEl.children];
  placeInCell(halves[0], a, 0, "screen");
  placeInCell(halves[1], b, 250, "screen");
  showNames(shown, false);
}

// ---- filmstrip: the latest photos along the bottom ---------------------------------

function updateStrip() {
  if (live.layout !== "filmstrip") return;
  const ids = recent.map((p) => p.id);
  if (stripTrack.dataset.ids !== ids.join(",")) {
    stripTrack.dataset.ids = ids.join(",");
    stripTrack.replaceChildren(...ids.map((id) => {
      const img = new Image();
      img.alt = "";
      img.decoding = "async";
      img.dataset.id = String(id);
      img.src = previewUrl(id);
      return img;
    }));
  }
  let now = null;
  for (const img of stripTrack.children) {
    const on = Number(img.dataset.id) === current;
    img.classList.toggle("now", on);
    if (on) now = img;
  }
  if (now) {
    const offset = stripEl.clientWidth / 2 - (now.offsetLeft + now.offsetWidth / 2);
    stripTrack.style.transform = `translateX(${offset}px)`;
  }
}

// ---- a person in the spotlight, with a few of their photos ------------------------------

let spotNext = 0;

function showSpot() {
  const people = [];
  for (const [id, person] of persons) {
    const photos = recent.filter((p) => p.faces.some((f) => f.person_id === id)).map((p) => p.id);
    if (photos.length >= 2) people.push({ person, photos });
  }
  if (!people.length) return false;
  const { person, photos } = people[spotNext++ % people.length];
  current = null;
  shown = photos.slice(0, SPOT_PHOTOS);
  setScene("spot");
  tag.hidden = true;
  namesEl.hidden = true;
  $("spot-face").src = person.cover_url;
  $("spot-name").textContent = person.name;
  const count = person.photo_count;
  $("spot-count").textContent = `In ${count} ${count === 1 ? "photo" : "photos"}. Scan the code to find yours.`;
  const box = $("spot-photos");
  box.style.setProperty("--n", String(shown.length));
  box.replaceChildren(...shown.map((id, i) => {
    const cell = document.createElement("div");
    cell.className = "cell";
    placeInCell(cell, id, 400 + i * 250);
    return cell;
  }));
  restartAnimation($("spot-face"));
  return true;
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

// ---- scenery for the other Christmas looks ---------------------------------------
// A few dozen absolutely placed elements, animated with CSS transforms and opacity only,
// so a TV's browser can hand the motion to its GPU. Built once per theme change.

const fxEl = $("fx");
let fxTheme = null;

function seeded(seed) {
  return () => {
    seed = (seed * 16807) % 2147483647;
    return (seed - 1) / 2147483646;
  };
}

function fxNode(cls, vars, html = "") {
  const el = document.createElement("span");
  el.className = cls;
  for (const [k, v] of Object.entries(vars)) el.style.setProperty(`--${k}`, v);
  el.innerHTML = html;
  return el;
}

const svgUse = (id) => `<svg><use href="#${id}"/></svg>`;

const FX = {
  frost(rand) {
    const out = [fxNode("aurora a", {}), fxNode("aurora b", {}), fxNode("icicles", {})];
    for (let i = 0; i < 26; i++) {
      const size = 1.6 + rand() * rand() * 5;
      out.push(fxNode("flake", {
        x: `${(rand() * 100).toFixed(1)}vw`,
        s: `${size.toFixed(2)}vmin`,
        t: `${(14 + (6 - size) * 3 + rand() * 8).toFixed(1)}s`,
        d: `${(-rand() * 30).toFixed(1)}s`,
        dx: `${((rand() - 0.5) * 16).toFixed(1)}vw`,
        o: (0.45 + size / 12).toFixed(2),
      }, svgUse("flake")));
    }
    return out;
  },
  starlight(rand) {
    const out = [];
    for (let i = 0; i < 70; i++) {
      out.push(fxNode("star", {
        x: `${(rand() * 100).toFixed(1)}vw`,
        y: `${(rand() * rand() * 95).toFixed(1)}vh`,
        s: `${(1.5 + rand() * 2.5).toFixed(1)}px`,
        t: `${(2.5 + rand() * 4).toFixed(1)}s`,
        d: `${(-rand() * 6).toFixed(1)}s`,
      }));
    }
    out.push(fxNode("guiding side", {}, `<span class="halo"></span><span class="rays">${svgUse("rays")}</span><span class="rays slow">${svgUse("rays")}</span><span class="core"></span>`));
    out.push(fxNode("shooting", { y: "14vh", d: "-3s" }), fxNode("shooting late", { y: "30vh", d: "-11s" }));
    out.push(fxNode("hills", {}));
    return out;
  },
  candycane(rand) {
    const out = [fxNode("stripe top", {}, "<i></i>"), fxNode("stripe bottom", {}, "<i></i>")];
    const mints = [
      { x: "-4vmin", y: "34vh", s: "20vmin", t: "36s" },
      { x: "7vmin", y: "64vh", s: "10vmin", t: "-24s" },
      { x: "calc(100vw - 14vmin)", y: "18vh", s: "18vmin", t: "-30s" },
      { x: "calc(100vw - 9vmin)", y: "44vh", s: "9vmin", t: "22s" },
    ];
    for (const m of mints) out.push(fxNode("mint side", m, `<span>${svgUse("peppermint")}</span>`));
    for (let i = 0; i < 22; i++) {
      out.push(fxNode("sprinkle", {
        x: `${(rand() * 100).toFixed(1)}vw`,
        c: ["#d42a3c", "#2e9e6b", "#f2b84b", "#ffffff"][i % 4],
        t: `${(16 + rand() * 12).toFixed(1)}s`,
        d: `${(-rand() * 28).toFixed(1)}s`,
        r: `${Math.round(rand() * 360)}deg`,
      }));
    }
    return out;
  },
  fireside(rand) {
    const out = [fxNode("glow", {}), fxNode("glow flicker", {})];
    const socks = [
      { x: "5vw", len: "12vh", sock: "#b3263a", d: "0s" },
      { x: "11.5vw", len: "18vh", sock: "#2f7a4f", d: "-1.6s" },
      { x: "88vw", len: "16vh", sock: "#2f7a4f", d: "-0.8s" },
      { x: "94.5vw", len: "10vh", sock: "#b3263a", d: "-2.4s" },
    ];
    for (const s of socks) out.push(fxNode("sock side", s, svgUse("stocking")));
    for (let i = 0; i < 34; i++) {
      out.push(fxNode("ember", {
        x: `${(4 + rand() * 92).toFixed(1)}vw`,
        s: `${(0.45 + rand() * 0.6).toFixed(2)}vmin`,
        t: `${(7 + rand() * 7).toFixed(1)}s`,
        d: `${(-rand() * 14).toFixed(1)}s`,
        dx: `${((rand() - 0.5) * 10).toFixed(1)}vw`,
        h: `${(40 + rand() * 40).toFixed(0)}vh`,
      }));
    }
    return out;
  },
};

function buildFx(theme) {
  if (theme === fxTheme) return;
  fxTheme = theme;
  const make = FX[theme];
  fxEl.replaceChildren(...(make ? make(seeded(20261225)) : []));
}

let resizeTimer = null;
window.addEventListener("resize", () => {
  hangLights();
  clearTimeout(resizeTimer);
  resizeTimer = setTimeout(() => { if (mode === "wall") showWall(); else updateStrip(); }, 400);
});

hangLights();
setInterval(nextThanks, THANKS_MS);
keepAwake();

poll();
setInterval(poll, POLL_MS);
setInterval(pulse, PULSE_MS);
