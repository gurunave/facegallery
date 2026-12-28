// Live screen: shows each new photo as soon as it arrives, and in between
// shows photos from the whole event in a shuffled order: one at a time, as a wall, as prints on a pile,
// two side by side, with a filmstrip, or with a person in the spotlight now and then.
// Hidden photos never show (the server leaves them out).
"use strict";

const RECENT = 30; // the latest photos, checked every poll for new ones
const POLL_MS = 4000;
const POOL_MS = 60000; // the whole event's photos, for the rotation, are fetched this often
const POOL_MAX = 2000;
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
  elmeasure: {
    kicker: "Powering today · Preserving tomorrow",
    title: "Team <em>Elmeasure</em>",
    lines: [
      "Thank you for being part of the team",
      "Good energy, great people",
      "Every smile powers us",
      "Here's to all of us",
    ],
  },
  // Elmeasure Christmas looks (live-elx.css): the company's colours, each with its own art and frame
  "elx-snow": {
    kicker: "Season's greetings from Elmeasure",
    title: "Let it <em>snow</em>",
    lines: ["Warm smiles on a winter's day", "Snowflakes fall, memories stay", "Thank you for a wonderful year", "Merry Christmas, team"],
  },
  "elx-lights": {
    kicker: "Merry Christmas, team",
    title: "Keep the wonder <em>switched on</em>",
    lines: ["Every smile lights up the room", "Good energy, great people", "Bright moments, shared", "Thank you for lighting up the year"],
  },
  "elx-star": {
    kicker: "Merry Christmas",
    title: "Christmas, made <em>together</em>",
    lines: ["The best moments are the ones we share", "Made by all of us, for all of us", "Thank you for a year of teamwork", "Here's to us"],
  },
  "elx-pine": {
    kicker: "Season's greetings",
    title: "Joy to the <em>team</em>",
    lines: ["Evergreen memories in the making", "Grateful for the people beside us", "Thank you for a wonderful year", "Peace, joy and good company"],
  },
  "elx-baubles": {
    kicker: "Happy holidays",
    title: "Merry &amp; <em>bright</em>",
    lines: ["All dressed up and smiling", "Every smile is a decoration", "Shine on, team", "Thank you for being here"],
  },
  "elx-gift": {
    kicker: "From all of us, to all of us",
    title: "The gift of <em>being together</em>",
    lines: ["The best gifts are the people around us", "Unwrapping smiles all day", "Thank you for everything you give", "Merry Christmas, team"],
  },
  "elx-skyline": {
    kicker: "Powering today · Preserving tomorrow",
    title: "Powering a merry <em>Christmas</em>",
    lines: ["Every smile powers us", "Lighting up the season together", "Good energy, great people", "Thank you for a bright year"],
  },
  "elx-circuit": {
    kicker: "Elmeasure celebrates",
    title: "Wired for <em>joy</em>",
    lines: ["Great connections make great teams", "Full power, full smiles", "Good energy, great people", "Thank you for a brilliant year"],
  },
  "elx-white": {
    kicker: "Merry Christmas",
    title: "A white <em>Christmas</em>",
    lines: ["May your days be merry and bright", "Fresh smiles, warm hearts", "Thank you for a wonderful year", "Peace and joy to you and yours"],
  },
  "elx-wreath": {
    kicker: "Peace · Joy · Good energy",
    title: "Warm wishes, <em>bright days</em>",
    lines: ["Gathered together, grateful hearts", "Wishing you joy this season", "Thank you for a wonderful year", "Here's to all of us"],
  },
  "elx-candy": {
    kicker: "Tis the season",
    title: "Merry <em>everything</em>",
    lines: ["Sweet moments, captured", "Smiles all around", "Joy to all, and to all a good photo", "Thank you for being here"],
  },
  "elx-aurora": {
    kicker: "All is calm",
    title: "All is <em>bright</em>",
    lines: ["Under the same sky, together", "Wishing you peace and joy", "Thank you for lighting up the year", "Merry Christmas, team"],
  },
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

let recent = []; // the latest photos (starred or not), newest first: new ones always show first
let pool = []; // what the rotation shows: every photo of the event, or every starred one, newest first
let byId = new Map(); // id -> photo, for everything in `pool`
let poolKey = null;
let poolAt = 0;
let deck = []; // the rotation's shuffled order; dealt from the end, reshuffled when used up
let persons = new Map(); // id -> named person ({ name, cover_url, photo_count }), for captions and the spotlight
let newestSeen = 0;
let fresh = []; // just-arrived photo ids, oldest first
let chosen = new Set(); // ids in `fresh` that the host picked on the admin page (not "just taken")
let onlyIds = null; // the host's "only these photos": nothing else shows, new photos included
let showSeen = null; // the last pick from the admin page that was acted on
let current = null;
let front = 0;
let timer = null;
let mode = "none"; // what's on screen: none, single, wall, pile, pair or spot
let shown = []; // the photo ids on screen (single, pair, spot)
let singlesSinceWall = 0;
let failures = 0;
let lastLayout = null;
let lastSize = null;
let turn = 0; // goes up on every change of scene, so a photo that loads late doesn't show over a newer one
let loading = false; // the first photos are still loading

const veil = $("veil");
let shownTheme = null; // the look on screen; it can change by itself when the host lets looks take turns

function themeOf() {
  return THEMES[live.theme] || THEMES.christmas;
}

async function loadConfig() {
  live = await getJson("/live/config");
  SHOW_MS = live.interval * 1000;
  const theme = themeOf();
  const themeName = THEMES[live.theme] ? live.theme : "christmas";
  if (shownTheme && shownTheme !== themeName && !reduceMotion) { // a new look: dip to dark, change, come back
    veil.classList.add("on");
    await new Promise((done) => setTimeout(done, 650));
  }
  shownTheme = themeName;
  setTimeout(() => veil.classList.remove("on"), 120);
  document.body.className = document.body.className.replace(/\btheme-\S+/g, "").trim();
  document.body.classList.add(`theme-${themeName}`);
  document.body.classList.toggle("elx", themeName.startsWith("elx-"));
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
  syncMusic();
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
      pool = [];
      byId = new Map();
      deck = [];
      waiting.hidden = false;
      hideAll();
      return;
    }
    // New photos show as they're taken even with "only starred" on; the rotation in between
    // then shows only starred ones.
    const filter = live.starred_only ? "&status=starred" : "";
    const [event, photos, people] = await Promise.all([
      getJson("/event"),
      getJson(`/photos?limit=${RECENT}`),
      live.names || live.layout === "spotlight" ? getJson("/persons") : Promise.resolve(null),
    ]);
    if (people) persons = new Map(people.filter((p) => p.name).map((p) => [p.id, p]));
    eventEl.textContent = event.name === "My event" ? "Face Gallery" : event.name;
    document.title = `${eventEl.textContent} · Live`;
    const firstLoad = newestSeen === 0 && !recent.length;
    for (const p of photos.slice().reverse()) {
      if (p.id > newestSeen) {
        if (!firstLoad && !onlyIds) fresh.push(p.id);
        newestSeen = p.id;
        ready(previewUrl(p.id, "screen", photos)); // so it's ready the moment its turn comes
      }
    }
    recent = photos;
    await updatePool(event, filter, photos);
    fresh = fresh.filter((id) => chosen.has(id) || recent.some((p) => p.id === id));
    const anything = pool.length > 0 || fresh.length > 0 || (mode !== "none" && shown.length > 0);
    waiting.hidden = anything;
    waitingTitle.textContent = live.starred_only ? "Starred photos appear here" : WAITING_TEXT;
    const layoutChanged = lastLayout !== null && lastLayout !== live.layout;
    lastLayout = live.layout;
    const gone = (id) => !byId.has(id); // deleted or hidden
    if (live.layout === "filmstrip") updateStrip();
    if (!anything) {
      hideAll();
    } else if (fresh.some((id) => !chosen.has(id)) || layoutChanged || (mode === "none" && !loading) || shown.some(gone)) {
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

// Every photo of the event, so the rotation reaches back to the start of the party, not just
// the latest ones. The whole list is fetched now and then; in between, the latest photos are
// merged in, and photos missing from the latest list (deleted or hidden) are dropped.
async function allPhotos(filter) {
  const all = [];
  for (let offset = 0; offset < POOL_MAX; offset += 200) {
    const page = await getJson(`/photos?limit=200&offset=${offset}${filter}`);
    all.push(...page);
    if (page.length < 200) break;
  }
  return all;
}

async function updatePool(event, filter, latest) {
  if (onlyIds) {
    // The host picked these on the admin page: they are the whole rotation.
    const key = `only|${[...onlyIds].join(",")}`;
    pool = await getJson(`/photos?limit=200&ids=true&${[...onlyIds].map((id) => `id=${id}`).join("&")}`);
    if (key !== poolKey) deck = [];
    poolKey = key;
    byId = new Map(pool.map((p) => [p.id, p]));
    deck = deck.filter((id) => byId.has(id));
    return;
  }
  const key = `${event.id}|${filter}`;
  if (filter) {
    // Starred photos are few, and a photo can be starred or unstarred at any time:
    // fetch them all on every poll.
    pool = await allPhotos(filter);
  } else if (key !== poolKey || Date.now() - poolAt > POOL_MS) {
    pool = await allPhotos(filter);
    poolAt = Date.now();
  }
  if (key !== poolKey) deck = [];
  poolKey = key;
  if (!filter) {
    const latestIds = new Set(latest.map((p) => p.id));
    const full = latest.length === RECENT;
    const oldestLatest = full ? Math.min(...latest.map((p) => p.id)) : Infinity;
    pool = [...latest, ...pool.filter((p) => !latestIds.has(p.id) && full && p.id < oldestLatest)];
  }
  byId = new Map(pool.map((p) => [p.id, p]));
  for (const p of latest) if (!byId.has(p.id)) byId.set(p.id, p); // just-taken photos that aren't starred
  deck = deck.filter((id) => pool.some((p) => p.id === id));
}

function shuffled(list) {
  const out = list.slice();
  for (let i = out.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [out[i], out[j]] = [out[j], out[i]];
  }
  return out;
}

// The next photo of the rotation. Each photo shows once before any shows again.
function nextId() {
  if (!deck.length) {
    deck = shuffled(pool.map((p) => p.id));
    // Don't show the same photo twice in a row across a reshuffle.
    if (deck.length > 1 && deck[deck.length - 1] === current) [deck[0], deck[deck.length - 1]] = [deck[deck.length - 1], deck[0]];
  }
  return deck.pop();
}

function hideAll() {
  clearTimeout(timer);
  loading = false;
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
  if (pool.length < MOSAIC_MIN) return false;
  if (live.layout === "mosaic") return true;
  return live.layout === "mixed" && singlesSinceWall >= SINGLES_PER_WALL;
}

function advance() {
  clearTimeout(timer);
  turn++;
  if (!pool.length && !fresh.length) {
    // Nothing (starred) to show: a just-taken photo had its turn.
    hideAll();
    waiting.hidden = false;
    return;
  }
  const layout = live.layout;
  if (fresh.length) {
    const id = fresh.shift();
    // A photo the host picked stays up as long as a new one, without the "Just taken" label.
    const justTaken = !chosen.delete(id);
    if (layout === "polaroid") showPrint(id, justTaken);
    else showSingle(id, justTaken);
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
  if (layout === "pair" && pool.length >= 2) {
    const a = nextId();
    let b = nextId();
    if (b === a) b = nextId();
    showPair(a, b);
  } else if (layout === "polaroid") {
    showPrint(nextId(), false);
  } else {
    singlesSinceWall++;
    showSingle(nextId(), false);
  }
  timer = setTimeout(advance, SHOW_MS);
  prefetch();
}

// ---- photos load fully before they show ------------------------------------------------
// A frame with no photo in it looks broken, so every photo is fetched and decoded first, and
// the next ones in the rotation are fetched ahead. The browser keeps them (the addresses carry
// a ?v= tag), so showing one afterwards is instant.

const LOAD_TIMEOUT_MS = 20000;
const loads = new Map(); // address -> Promise<boolean>

function ready(url) {
  let promise = loads.get(url);
  if (promise) return promise;
  promise = new Promise((resolve) => {
    const img = new Image();
    img.decoding = "async";
    let settled = false;
    const finish = (ok) => {
      if (settled) return;
      settled = true;
      clearTimeout(giveUp);
      if (!ok) loads.delete(url); // try again next time
      resolve(ok);
    };
    const giveUp = setTimeout(() => finish(false), LOAD_TIMEOUT_MS);
    img.onload = () => (img.decode ? img.decode() : Promise.resolve()).then(() => finish(true), () => finish(true));
    img.onerror = () => finish(false);
    img.src = url;
  });
  loads.set(url, promise);
  if (loads.size > 300) loads.delete(loads.keys().next().value);
  return promise;
}

// The next photos in the rotation, so they're ready when their turn comes.
function prefetch() {
  if (!deck.length) deck = shuffled(pool.map((p) => p.id));
  for (const id of deck.slice(-2)) ready(previewUrl(id, "screen"));
}

// When a photo can't be loaded, move on rather than leave the screen waiting.
function skipSoon(my) {
  if (my !== turn) return;
  loading = false;
  clearTimeout(timer);
  timer = setTimeout(advance, 1500);
}

// ---- one photo at a time ---------------------------------------------------------------

// A photo's preview address with its ?v= tag, so the screen's browser keeps it.
function previewUrl(id, size, list = null) {
  const photo = list ? list.find((p) => p.id === id) : byId.get(id);
  const url = photo?.preview_url || `/photos/${id}/preview`;
  return size ? `${url}${url.includes("?") ? "&" : "?"}size=${size}` : url;
}

function showSingle(id, isFresh) {
  const my = turn;
  const url = previewUrl(id, "screen");
  if (mode === "none") loading = true;
  ready(url).then((ok) => {
    if (my !== turn) return;
    if (!ok) { skipSoon(my); return; }
    loading = false;
    putSingle(id, isFresh, url);
  });
}

function putSingle(id, isFresh, url) {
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
  next.src = url;
}

// The names of the people in these photos, when the admin page shows names.
function namesIn(ids) {
  const names = [];
  if (!live.names) return names;
  for (const id of ids) {
    const photo = byId.get(id);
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

function cellCount() {
  return innerWidth >= innerHeight ? 6 : 4;
}

function showWall() {
  const my = turn;
  const want = Math.min(cellCount(), pool.length);
  // A random handful from the whole event, plus a few spares in case one can't be loaded.
  const candidates = shuffled(pool.map((p) => p.id)).slice(0, want + 3);
  if (mode === "none") loading = true;
  Promise.all(candidates.map((id) => ready(previewUrl(id)).then((ok) => (ok ? id : null)))).then((results) => {
    if (my !== turn) return;
    const ids = results.filter((id) => id !== null).slice(0, want);
    if (!ids.length) { skipSoon(my); return; }
    loading = false;
    putWall(ids);
  });
}

function putWall(ids) {
  setScene("wall");
  current = null;
  tag.hidden = true;
  namesEl.hidden = true;
  const count = ids.length;
  mosaicEl.dataset.count = String(count);
  const cells = [];
  for (let i = 0; i < count; i++) {
    const cell = document.createElement("div");
    cell.className = "cell";
    cell.style.setProperty("--i", i);
    cells.push(cell);
  }
  mosaicEl.replaceChildren(...cells);
  ids.forEach((id, i) => placeInCell(cells[i], id, i * 90));
  clearInterval(swapTimer);
  swapTimer = setInterval(swapOne, SWAP_MS);
}

// Puts a photo in a cell once it has loaded; whatever the cell shows stays until then.
function placeInCell(cell, id, delay = 0, size = undefined) {
  const url = previewUrl(id, size);
  return ready(url).then((ok) => {
    if (ok && cell.isConnected) putInCell(cell, id, url, delay);
    return ok;
  });
}

function putInCell(cell, id, url, delay) {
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
  img.src = url;
}

function swapOne() {
  const cells = [...mosaicEl.children];
  if (!cells.length || pool.length <= cells.length) return;
  const showing = new Set(cells.map((c) => Number(c.dataset.id)));
  let id = null;
  for (let tries = 0; tries < 12; tries++) {
    const candidate = pool[Math.floor(Math.random() * pool.length)].id;
    if (!showing.has(candidate)) { id = candidate; break; }
  }
  if (id === null) return;
  const cell = cells[Math.floor(Math.random() * cells.length)];
  placeInCell(cell, id);
}

/// Photos on the wall that were deleted or hidden are swapped out.
function refreshWall() {
  if (pool.length < MOSAIC_MIN) { advance(); return; }
  const ids = byId;
  const cells = [...mosaicEl.children];
  if (cells.length !== Math.min(cellCount(), pool.length) && cells.length < pool.length) { showWall(); return; }
  for (const cell of cells) {
    if (!ids.has(Number(cell.dataset.id))) {
      const spare = shuffled(pool).find((p) => !cells.some((c) => Number(c.dataset.id) === p.id));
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
  const my = turn;
  const urls = [previewUrl(a, "screen"), previewUrl(b, "screen")];
  if (mode === "none") loading = true;
  Promise.all(urls.map(ready)).then(([okA, okB]) => {
    if (my !== turn) return;
    if (!okA && !okB) { skipSoon(my); return; }
    loading = false;
    if (!okA || !okB) { putSingle(okA ? a : b, false, okA ? urls[0] : urls[1]); return; }
    current = null;
    shown = [a, b];
    setScene("pair");
    tag.hidden = true;
    const halves = [...pairEl.children];
    putInCell(halves[0], a, urls[0], 0);
    putInCell(halves[1], b, urls[1], 250);
    showNames(shown, false);
  });
}

// ---- filmstrip: the latest photos along the bottom ---------------------------------

function updateStrip() {
  if (live.layout !== "filmstrip") return;
  const ids = pool.slice(0, RECENT).map((p) => p.id);
  const key = ids.join(",");
  if (stripTrack.dataset.want !== key) {
    // Load the thumbnails first, then swap the whole strip, so no empty squares show.
    stripTrack.dataset.want = key;
    Promise.all(ids.map((id) => ready(previewUrl(id)).then((ok) => (ok ? id : null)))).then((results) => {
      if (stripTrack.dataset.want !== key) return;
      buildStrip(results.filter((id) => id !== null));
      updateStrip();
    });
  }
  centreStrip();
}

function buildStrip(ids) {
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
}

function centreStrip() {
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
    const photos = shuffled(pool.filter((p) => p.faces.some((f) => f.person_id === id)).map((p) => p.id));
    if (photos.length >= 2) people.push({ person, photos });
  }
  if (!people.length) return false;
  const { person, photos } = people[spotNext++ % people.length];
  const my = turn;
  const picks = photos.slice(0, SPOT_PHOTOS);
  Promise.all([ready(person.cover_url), ...picks.map((id) => ready(previewUrl(id)))]).then(([faceOk, ...oks]) => {
    if (my !== turn) return;
    const good = picks.filter((_, i) => oks[i]);
    if (!faceOk || !good.length) { skipSoon(my); return; }
    putSpot(person, good);
  });
  return true;
}

function putSpot(person, picks) {
  current = null;
  shown = picks;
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
    putInCell(cell, id, previewUrl(id), 400 + i * 250);
    return cell;
  }));
  restartAnimation($("spot-face"));
}

// ---- the booth's countdown, and the photo counter -----------------------------------

const countdownEl = $("countdown");
const countdownNum = $("countdown-num");
let countdownSeen = null;
let countdownTick = null;

// The host picked photos on the admin page: show them next, or (only) nothing but them.
function applyPick(show) {
  if (!show) return;
  const first = showSeen === null;
  if (!first && show.id === showSeen) return;
  showSeen = show.id;
  // A page opened later doesn't replay an old "show next", but does keep to "only these".
  if (first && !show.only) return;
  const wasOnly = onlyIds !== null;
  onlyIds = show.only ? new Set(show.ids) : null;
  if (show.only || wasOnly) {
    fresh = [];
    chosen.clear();
    poolAt = 0; // fetch the rotation again
    poll().then(() => { if (!loading) advance(); });
    return;
  }
  if (!show.ids.length) return;
  for (const id of show.ids) chosen.add(id);
  fresh = [...show.ids, ...fresh.filter((id) => !show.ids.includes(id))];
  for (const id of show.ids) ready(previewUrl(id, "screen"));
  waiting.hidden = true;
  if (!loading) advance();
}

async function pulse() {
  if (live.status !== "open" || document.hidden) return;
  try {
    const data = await getJson("/live/pulse");
    if (data.total != null) {
      counterEl.textContent = `${data.total.toLocaleString()} ${data.total === 1 ? "smile" : "smiles"} captured`;
      counterEl.hidden = !live.counter || data.total === 0;
    }
    applyPick(data.show);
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

// ---- background music ---------------------------------------------------------------
// The built-in carols (carols.js, made in the browser) or the host's own music files.
// Browsers only play sound after someone has clicked or pressed a key on the page, unless
// the screen's browser is set to allow it, so the screen asks for one click when needed.

const musicNow = $("music-now");
const musicText = $("music-text");
const ANNOUNCE_MS = 7000;
let audioCtx = null;
let carols = null;
let track = null; // <audio> for the host's files
let musicMode = "off";
let musicKey = "off";
let musicBlocked = false;
let announceTimer = null;
let trackOrder = [];
let trackIndex = -1;

function musicLevel() {
  return Math.max(0, Math.min(1, (live.music_volume ?? 60) / 100));
}

function syncMusic() {
  const mode = live.status === "open" ? live.music || "off" : "off";
  const tracks = live.music_tracks || [];
  const key = mode === "carols" ? `carols|${(live.music_songs || []).join(",")}`
    : mode === "mine" ? `mine|${tracks.map((t) => t.url).join(",")}` : "off";
  if (key !== musicKey) {
    const was = musicMode;
    musicKey = key;
    musicMode = mode;
    if (mode === "mine" && was === "mine") {
      startTracks(true); // a file was added or deleted: keep the current song playing
    } else {
      stopMusic();
      if (mode === "carols") startCarols();
      else if (mode === "mine") startTracks(false);
    }
  }
  carols?.setVolume(musicLevel());
  if (track) track.volume = musicLevel() ** 1.5;
}

function stopMusic() {
  carols?.stop();
  if (track) track.pause();
  setBlocked(false);
  hideAnnounce();
}

function startCarols() {
  if (!window.Carols) return;
  const Ctx = window.AudioContext || window.webkitAudioContext;
  if (!Ctx) return;
  audioCtx ??= new Ctx();
  if (!carols) {
    carols = window.Carols.createPlayer(audioCtx, audioCtx.destination);
    carols.onSong = (song) => announce(song.title);
  }
  carols.setVolume(musicLevel());
  carols.start(live.music_songs || []);
  if (audioCtx.state !== "running") {
    audioCtx.resume().catch(() => {});
    setTimeout(() => {
      if (musicMode === "carols" && audioCtx.state !== "running") setBlocked(true);
    }, 800);
  }
}

function startTracks(keepCurrent) {
  const tracks = live.music_tracks || [];
  if (!tracks.length) {
    if (track) track.pause();
    return;
  }
  if (!track) {
    track = new Audio();
    track.preload = "auto";
    track.addEventListener("ended", nextTrack);
    track.addEventListener("error", () => setTimeout(nextTrack, 2000));
  }
  const playing = keepCurrent && !track.paused ? track.dataset.url : null;
  trackOrder = shuffled(tracks);
  const at = playing ? trackOrder.findIndex((t) => t.url === playing) : -1;
  if (at >= 0) {
    trackIndex = at;
    return;
  }
  trackIndex = -1;
  nextTrack();
}

function nextTrack() {
  if (musicMode !== "mine" || !trackOrder.length || !track) return;
  trackIndex = (trackIndex + 1) % trackOrder.length;
  if (trackIndex === 0 && trackOrder.length > 2) trackOrder = shuffled(trackOrder);
  const t = trackOrder[trackIndex];
  track.src = t.url;
  track.dataset.url = t.url;
  track.dataset.title = t.title;
  track.volume = musicLevel() ** 1.5;
  playTrack();
}

function playTrack() {
  track.play().then(() => {
    setBlocked(false);
    announce(track.dataset.title);
  }, (err) => {
    if (err.name === "NotAllowedError") setBlocked(true);
    else setTimeout(nextTrack, 2000);
  });
}

function setBlocked(on) {
  musicBlocked = on;
  musicNow.classList.toggle("ask", on);
  if (on) {
    clearTimeout(announceTimer);
    musicText.textContent = "Click or press a key to start the music";
    musicNow.hidden = false;
  } else if (musicNow.classList.contains("ask") || musicText.textContent.startsWith("Click")) {
    hideAnnounce();
  }
}

function announce(title) {
  if (musicBlocked) return;
  musicText.textContent = title;
  musicNow.hidden = false;
  restartAnimation(musicNow);
  clearTimeout(announceTimer);
  announceTimer = setTimeout(hideAnnounce, ANNOUNCE_MS);
}

function hideAnnounce() {
  clearTimeout(announceTimer);
  musicNow.hidden = true;
  musicText.textContent = "";
}

function unlockMusic() {
  if (!musicBlocked) return;
  if (musicMode === "carols" && audioCtx) {
    audioCtx.resume().then(() => {
      setBlocked(false);
      announce("Christmas carols");
    }, () => {});
  } else if (musicMode === "mine" && track) {
    playTrack();
  }
}
for (const type of ["pointerdown", "keydown", "touchstart"]) document.addEventListener(type, unlockMusic, { passive: true });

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

// ---- Elmeasure Christmas looks ("elx-..."): the art is drawn here, in the company's colours ----
const EL = { green: "#55ce77", mid: "#3fbf66", deep: "#29a35a", dark: "#1f8a4c", sky: "#39aaff", blue: "#1079d4", pale: "#b9f5c9" };
const n1 = (n) => n.toFixed(1);
const elArt = (cls, vars, svg) => fxNode(`elx-art ${cls}`, vars, svg);

// a pine bough growing from the corner (0, 0) to the right and a little down
function elBough(rand, len = 300) {
  const needles = ["", ""];
  let twigs = "";
  let k = 0;
  const branch = (x0, y0, ang, L) => {
    const cos = Math.cos(ang), sin = Math.sin(ang);
    twigs += `M${n1(x0)} ${n1(y0)}L${n1(x0 + cos * L)} ${n1(y0 + sin * L)}`;
    for (let d = 4; d < L; d += 5.5) {
      const x = x0 + cos * d, y = y0 + sin * d;
      const n = (15 + rand() * 12) * (1 - (d / L) * 0.45);
      for (const side of [-1, 1]) {
        const a = ang + side * (0.5 + rand() * 0.3);
        needles[k++ % 2] += `M${n1(x)} ${n1(y)}l${n1(Math.cos(a) * n)} ${n1(Math.sin(a) * n)}`;
      }
    }
  };
  branch(-10, -6, 0.3, len);
  branch(len * 0.18, len * 0.05, 0.95, len * 0.42);
  branch(len * 0.42, len * 0.13, -0.28, len * 0.38);
  branch(len * 0.58, len * 0.18, 0.85, len * 0.3);
  branch(len * 0.05, 0, 1.25, len * 0.3);
  let snow = "";
  for (let i = 0; i < 9; i++) {
    const d = rand() * len * 0.9;
    snow += `<circle cx="${n1(d * 0.95)}" cy="${n1(d * 0.3 - 6 + rand() * 12)}" r="${n1(2 + rand() * 2.5)}" fill="#fff" opacity=".85"/>`;
  }
  return `<svg viewBox="-20 -30 ${len + 50} ${Math.round(len * 0.5 + 70)}" preserveAspectRatio="xMinYMin meet">
    <g fill="none" stroke-linecap="round">
      <path d="${needles[0]}" stroke="${EL.dark}" stroke-width="2.6"/>
      <path d="${twigs}" stroke="#17633a" stroke-width="3.4"/>
      <path d="${needles[1]}" stroke="${EL.green}" stroke-width="2.1"/>
    </g>${snow}</svg>`;
}

function elWreath(rand) {
  let leaves = "", berries = "";
  const tones = [EL.dark, EL.deep, EL.mid, EL.green];
  for (let a = 0, i = 0; a < Math.PI * 2; a += 0.085, i++) {
    const r = 74 + (rand() - 0.5) * 22;
    const turn = (a * 180) / Math.PI + 90 + (rand() - 0.5) * 90;
    leaves += `<ellipse cx="${n1(Math.cos(a) * r)}" cy="${n1(Math.sin(a) * r)}" rx="15" ry="5.2" fill="${tones[i % 4]}" transform="rotate(${n1(turn)} ${n1(Math.cos(a) * r)} ${n1(Math.sin(a) * r)})"/>`;
  }
  for (let i = 0; i < 12; i++) {
    const a = (i / 12) * Math.PI * 2 + rand() * 0.3, r = 68 + rand() * 14;
    berries += `<circle cx="${n1(Math.cos(a) * r)}" cy="${n1(Math.sin(a) * r)}" r="${n1(3.4 + rand() * 1.6)}" fill="${i % 3 ? "#fff" : EL.sky}"/>`;
  }
  return `<svg viewBox="-100 -100 200 200">${leaves}${berries}</svg>`;
}

const elStar = (fill = "url(#elx-star-fill)") => `<svg viewBox="-50 -50 100 100">
  <defs><radialGradient id="elx-star-fill"><stop offset="0" stop-color="#eafff0"/><stop offset=".5" stop-color="${EL.green}"/><stop offset="1" stop-color="${EL.deep}"/></radialGradient></defs>
  <path fill="${fill}" d="M0-46 10.8-14.9 43.7-14.2 17.5 5.7 27 37.2 0 18.4-27 37.2-17.5 5.7-43.7-14.2-10.8-14.9z"/></svg>`;

const elBow = () => `<svg viewBox="-100 -70 200 170">
  <path fill="${EL.deep}" d="M-6 6-50 96-26 82-14 100 6 10z"/><path fill="${EL.mid}" d="M6 6 50 96 26 82 14 100-6 10z"/>
  <path fill="${EL.green}" d="M0 0C-30-58-98-62-92-20-88 14-40 16 0 0z"/><path fill="${EL.mid}" d="M0 0C30-58 98-62 92-20 88 14 40 16 0 0z"/>
  <path fill="${EL.deep}" d="M0 0C-26-32-66-38-66-18-64-2-34 6 0 0z"/><path fill="${EL.dark}" d="M0 0C26-32 66-38 66-18 64-2 34 6 0 0z"/>
  <rect x="-15" y="-15" width="30" height="30" rx="9" fill="#7be69a"/></svg>`;

// a Christmas tree drawn as circuit traces with glowing nodes
function elTree() {
  let lines = "M100 46V286M62 286H138", nodes = "";
  for (let i = 0; i < 8; i++) {
    const y = 64 + i * 27, w = 16 + i * 10.5;
    lines += `M100 ${y}H${n1(100 - w + 8)}l-8 8M100 ${y + 13}H${n1(100 + w - 8)}l8 8`;
    nodes += `<circle cx="${n1(100 - w)}" cy="${y + 8}" r="4.2"/><circle cx="${n1(100 + w)}" cy="${y + 21}" r="4.2"/>`;
  }
  return `<svg viewBox="0 0 200 300" class="elx-tree">
    <path d="${lines}" fill="none" stroke="${EL.sky}" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/>
    <g fill="${EL.green}">${nodes}</g>
    <path fill="${EL.green}" transform="translate(100 26) scale(.42)" d="M0-46 10.8-14.9 43.7-14.2 17.5 5.7 27 37.2 0 18.4-27 37.2-17.5 5.7-43.7-14.2-10.8-14.9z"/></svg>`;
}

// a snowy night skyline: offices with lit windows, and a pylon now and then
function elSkyline(rand) {
  let back = "", front = "", lit = "", snow = "", steel = "";
  for (let x = -10; x < 1600; ) {
    const w = 50 + rand() * 70, h = 70 + rand() * 110;
    back += `M${n1(x)} 240V${n1(240 - h)}H${n1(x + w)}V240z`;
    x += w + rand() * 26;
  }
  for (let x = -20, i = 0; x < 1600; i++) {
    if (i % 6 === 3) { // a pylon
      steel += `M${x + 4} 240L${x + 22} 96M${x + 60} 240L${x + 42} 96M${x + 22} 96H${x + 42}L${x + 32} 70z`
        + `M${x - 10} 118H${x + 74}M${x} 142H${x + 64}M${x + 16} 142L${x + 51} 190L${x + 9} 190L${x + 48} 142M${x + 9} 190L${x + 57} 240M${x + 51} 190L${x + 7} 240`;
      x += 90;
      continue;
    }
    const w = 46 + rand() * 60, h = 44 + rand() * 96, top = 240 - h;
    front += `M${n1(x)} 240V${n1(top)}H${n1(x + w)}V240z`;
    snow += `<rect x="${n1(x - 2)}" y="${n1(top - 3)}" width="${n1(w + 4)}" height="6" rx="3"/>`;
    for (let wy = top + 14; wy < 226; wy += 18) {
      for (let wx = x + 9; wx < x + w - 12; wx += 15) {
        if (rand() < 0.42) lit += `<rect x="${n1(wx)}" y="${n1(wy)}" width="7" height="9" fill="${rand() < 0.7 ? "#ffe2a3" : "#a8dcff"}"/>`;
      }
    }
    x += w + 3 + rand() * 10;
  }
  return `<svg viewBox="0 0 1600 240" preserveAspectRatio="xMidYMax slice">
    <path d="${back}" fill="#01305f" opacity=".75"/>
    <path d="${steel}" fill="none" stroke="#7fb4e8" stroke-width="2.2" stroke-linejoin="round" opacity=".8"/>
    <path d="${front}" fill="#011733"/>${lit}<g fill="#eaf5ff" opacity=".92">${snow}</g></svg>`;
}

const elBlades = () => `<svg viewBox="-60 -60 120 120"><g fill="#e6f1fb">
  <path id="elx-blade" d="M0 0C4-12 5-40 1-58-4-40-4-12 0 0z"/><use href="#elx-blade" transform="rotate(120)"/><use href="#elx-blade" transform="rotate(240)"/>
  <circle r="4.5"/></g></svg>`;

function elFlakes(rand, count, max = 5) {
  const out = [];
  for (let i = 0; i < count; i++) {
    const size = 1.4 + rand() * rand() * max;
    out.push(fxNode("elx-flake", {
      x: `${n1(rand() * 100)}vw`, s: `${size.toFixed(2)}vmin`,
      t: `${n1(15 + (max - size) * 3 + rand() * 9)}s`, d: `${n1(-rand() * 34)}s`,
      dx: `${n1((rand() - 0.5) * 16)}vw`, o: (0.4 + size / 12).toFixed(2),
    }, svgUse("flake")));
  }
  return out;
}

function elTwinkles(rand, count, depth = 95) {
  const out = [];
  for (let i = 0; i < count; i++) {
    out.push(fxNode("elx-twinkle", {
      x: `${n1(rand() * 100)}vw`, y: `${n1(rand() * rand() * depth)}vh`, s: `${n1(1.5 + rand() * 2.5)}px`,
      t: `${n1(2.5 + rand() * 4)}s`, d: `${n1(-rand() * 6)}s`,
    }));
  }
  return out;
}

function elBokeh(rand, count, colours, place) {
  const out = [];
  for (let i = 0; i < count; i++) {
    const [x, y] = place(rand, i);
    out.push(fxNode("elx-bokeh", {
      x: `${n1(x)}vw`, y: `${n1(y)}vh`, s: `${n1(2.5 + rand() * 7)}vmin`, c: colours[i % colours.length],
      o: (0.16 + rand() * 0.3).toFixed(2), t: `${n1(3 + rand() * 5)}s`, d: `${n1(-rand() * 8)}s`,
    }));
  }
  return out;
}

const elHang = (x, len, s, c, d, cls = "side") => fxNode(`elx-hang ${cls}`, { x, len, s, c, d });

Object.assign(FX, {
  "elx-snow"(rand) {
    return [
      elArt("turn", { r: "-7vmin", y: "-9vmin", w: "40vmin", o: 0.2, t: "140s" }, svgUse("flake")),
      elArt("turn", { r: "24vmin", y: "13vmin", w: "13vmin", o: 0.26, t: "90s" }, svgUse("flake")),
      elArt("turn side", { x: "-10vmin", y: "30vh", w: "34vmin", o: 0.16, t: "170s" }, svgUse("flake")),
      elArt("turn", { x: "21vw", y: "1.5vmin", w: "9vmin", o: 0.22, t: "70s" }, svgUse("flake")),
      fxNode("elx-drift", {}),
      ...elFlakes(rand, 30),
    ];
  },
  "elx-lights"(rand) {
    const colours = [EL.green, "#ffffff", EL.sky, EL.pale];
    let bulbs = "";
    for (let i = 0; i < 24; i++) bulbs += `<i style="--c:${colours[i % 4]};--d:${n1(-rand() * 3.2)}s"></i>`;
    return [
      ...elBokeh(rand, 26, [EL.green, EL.sky, "#ffffff", "#ffe2a3"], (r) => {
        const left = r() < 0.5;
        return [left ? r() * 20 : 80 + r() * 20, 6 + r() * 84];
      }),
      fxNode("elx-wire", {}, bulbs),
    ];
  },
  "elx-star"(rand) {
    return [
      // lights spreading down from the star, the way they fall down a tree
      ...elBokeh(rand, 30, ["#ffd98a", "#ffe9bf", EL.green, "#ffc46b"], (r) => {
        const down = r();
        return [91 - down * 14 + (r() - 0.5) * (8 + down * 26), 14 + down * 78];
      }),
      ...elBokeh(rand, 12, ["#ffd98a", EL.sky, "#ffe9bf"], (r) => [r() * 16, 18 + r() * 70]),
      ...elTwinkles(rand, 28, 60),
      fxNode("elx-topper", {}, elStar()),
    ];
  },
  "elx-pine"(rand) {
    return [
      elArt("elx-bough flip", { r: "-1vmin", y: "-1vmin", w: "62vmin", h: "38vmin" }, elBough(rand, 320)),
      elArt("elx-bough flip", { r: "-3vmin", y: "12vmin", w: "36vmin", h: "22vmin", o: 0.8 }, elBough(rand, 300)),
      elHang("calc(100vw - 13vmin)", "21vmin", "5.4vmin", EL.green, "0s", ""),
      elHang("calc(100vw - 27vmin)", "17vmin", "3.8vmin", "#f4f9ff", "-1.8s", ""),
      elHang("calc(100vw - 6vmin)", "31vmin", "3.4vmin", EL.sky, "-3.1s"),
      ...elFlakes(rand, 14, 3.5),
    ];
  },
  "elx-baubles"(rand) {
    const out = [];
    const colours = [EL.green, "#f4f9ff", EL.sky, EL.deep, EL.blue, EL.pale];
    const spots = [1.6, 4.8, 8.4, 12.2, 16.4, 83.6, 87.8, 91.6, 95.2, 98.4];
    spots.forEach((x, i) => {
      const edge = Math.min(x, 100 - x); // longer threads at the outer edges
      out.push(elHang(`${x}vw`, `${n1(10 + (17 - edge) * 2.6 + rand() * 12)}vh`, `${n1(3.4 + rand() * 3.4)}vmin`,
        colours[i % colours.length], `${n1(-rand() * 5)}s`, edge > 9 ? "" : "side"));
    });
    return [...out, ...elTwinkles(rand, 26, 70)];
  },
  "elx-gift"() {
    return [fxNode("elx-band across", {}), fxNode("elx-band down", {}), fxNode("elx-bow", {}, elBow())];
  },
  "elx-skyline"(rand) {
    const mill = (x, len, t) => fxNode("elx-mill side", { x, len, t }, `<span>${elBlades()}</span>`);
    return [
      ...elTwinkles(rand, 60, 80),
      fxNode("elx-moon", {}),
      mill("5vw", "44vh", "9s"), mill("11vw", "33vh", "12s"), mill("95.5vw", "50vh", "10s"),
      fxNode("elx-city", {}, elSkyline(rand)),
      ...elFlakes(rand, 12, 3),
    ];
  },
  "elx-circuit"() {
    return [
      elArt("side", { x: "0.5vw", b: "16vh", w: "32vmin", h: "48vmin", o: 0.85 }, elTree()),
      elArt("side", { r: "0.5vw", b: "22vh", w: "26vmin", h: "39vmin", o: 0.7 }, elTree()),
      fxNode("elx-trace l", { y: "12vmin", w: "22vw" }), fxNode("elx-trace l", { y: "15vmin", w: "15vw" }),
      fxNode("elx-trace r", { y: "9vmin", w: "24vw" }), fxNode("elx-trace r", { y: "12vmin", w: "17vw" }),
      fxNode("elx-trace r", { y: "15vmin", w: "11vw" }),
    ];
  },
  "elx-white"(rand) {
    return [
      elArt("turn", { r: "-8vmin", y: "-10vmin", w: "42vmin", o: 0.16, t: "150s" }, svgUse("flake")),
      elArt("turn side", { x: "-12vmin", b: "10vh", w: "36vmin", o: 0.12, t: "180s" }, svgUse("flake")),
      elArt("turn", { r: "27vmin", y: "12vmin", w: "11vmin", o: 0.22, t: "80s" }, svgUse("flake")),
      ...elFlakes(rand, 22, 4.5),
    ];
  },
  "elx-wreath"(rand) {
    return [
      elArt("elx-wreath turn", { r: "-15vmin", y: "-15vmin", w: "50vmin", t: "200s" }, elWreath(rand)),
      elArt("elx-wreath turn side", { x: "-19vmin", y: "34vh", w: "44vmin", t: "240s", o: 0.9 }, elWreath(rand)),
      ...elTwinkles(rand, 22, 80),
    ];
  },
  "elx-candy"(rand) {
    const out = [fxNode("elx-stripe top", {}, "<i></i>"), fxNode("elx-stripe bottom", {}, "<i></i>")];
    for (let i = 0; i < 26; i++) {
      out.push(fxNode("elx-dot", {
        x: `${n1(rand() * 100)}vw`, c: [EL.green, "#ffffff", EL.sky, EL.pale][i % 4],
        t: `${n1(15 + rand() * 12)}s`, d: `${n1(-rand() * 27)}s`, rot: `${Math.round(rand() * 360)}deg`,
      }));
    }
    return out;
  },
  "elx-aurora"(rand) {
    return [
      ...elTwinkles(rand, 70, 85),
      fxNode("elx-aurora", {}), fxNode("elx-aurora b", {}),
      fxNode("elx-hills", {}),
      ...elFlakes(rand, 10, 3),
    ];
  },
});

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
