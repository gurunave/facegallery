// Face Gallery for guests: faces are filters, photos arrive on their own.
// Plain script, no build step. Names always go in through textContent.
"use strict";

const PAGE = 60;
const POLL_MS = 8000;

const $ = (id) => document.getElementById(id);
// A link to one event (from the admin page's per-event QR code) stays on that event.
const FIXED_EVENT = Number(new URLSearchParams(location.search).get("event")) || null;
// A shared photo link (?photo=12) opens that photo first.
let LINK_PHOTO = Number(new URLSearchParams(location.search).get("photo")) || null;
const SLIDE_MS = 5000;
const els = {
  gate: $("gate"),
  gateTitle: $("gate-title"),
  gateText: $("gate-text"),
  gateForm: $("gate-form"),
  gatePin: $("gate-pin"),
  gateError: $("gate-error"),
  content: $("content"),
  highlights: $("highlights"),
  lede: $("lede"),
  faces: $("faces"),
  filterbar: $("filterbar"),
  filterText: $("filter-text"),
  clear: $("clear"),
  grid: $("grid"),
  sentinel: $("sentinel"),
  message: $("message"),
  messageTitle: $("message-title"),
  messageText: $("message-text"),
  messageAction: $("message-action"),
  viewer: $("viewer"),
  viewerClose: $("viewer-close"),
  viewerSave: $("viewer-save"),
  viewerShare: $("viewer-share"),
  title: $("title"),
  findButton: $("find-button"),
  findLabel: $("find-label"),
  findInput: $("find-input"),
  findNote: $("find-note"),
  downloadAll: $("download-all"),
  viewerPrev: $("viewer-prev"),
  viewerNext: $("viewer-next"),
  viewerImg: $("viewer-img"),
  viewerPeopleWrap: $("viewer-people-wrap"),
  viewerPeople: $("viewer-people"),
  viewerFav: $("viewer-fav"),
  favsFilter: $("favs-filter"),
  me: $("me"),
  meButton: $("me-button"),
  meImg: $("me-img"),
  meCount: $("me-count"),
  meBadge: $("me-badge"),
  meForget: $("me-forget"),
  nameForm: $("name-form"),
  nameInput: $("name-input"),
  nameNote: $("name-note"),
  shareLink: $("share-link"),
  shareLinkLabel: $("share-link-label"),
  shareWhatsapp: $("share-whatsapp"),
  downloadLabel: $("download-label"),
  chips: $("chips"),
  facesSection: $("faces-section"),
  facesTotal: $("faces-total"),
  facesMore: $("faces-more"),
  facesEmpty: $("faces-empty"),
  faceSearch: $("face-search"),
  faceSearchWrap: $("face-search-wrap"),
  shareSheet: $("share-sheet"),
  sheetWhatsapp: $("sheet-whatsapp"),
  sheetCopy: $("sheet-copy"),
  sheetNative: $("sheet-native"),
  toast: $("toast"),
  meSend: $("me-send"),
  friendForm: $("friend-form"),
  friendLabel: $("friend-label"),
  friendInput: $("friend-input"),
  friendNote: $("friend-note"),
  showQr: $("show-qr"),
  qrDialog: $("qr-dialog"),
  qrText: $("qr-text"),
  qrImg: $("qr-img"),
  qrNote: $("qr-note"),
  filterPlay: $("filter-play"),
  slideshowStart: $("slideshow-start"),
  viewerPlay: $("viewer-play"),
  slideProgress: $("slide-progress"),
};

const state = {
  persons: new Map(), // id -> person, in server order
  personsLoaded: false,
  selected: readSelection(),
  photos: [],
  ids: new Set(),
  total: 0,
  loading: false,
  failed: false,
  generation: 0, // bumps when the filter changes, so stale responses are dropped
  viewing: -1,
  eventId: null,
  mine: null, // the person found from this visitor's selfie
  starred: false, // showing only the highlights the host starred
  downloads: true,
  locked: false,
  favs: new Set(), // photo ids this guest hearted, kept on this phone
  favMode: false, // showing only those
  options: { guest_naming: true, favourites: true },
  facesExpanded: false, // "See all" pressed on the people strip
  query: "", // the name typed into "Find someone"
  solo: null, // a shared photo open in the viewer that isn't in the loaded list
  friends: new Map(), // person id -> photos they share with me
  friendsFor: null, // "<me>:<my photo count>" the friends were worked out for
  lastFresh: null, // new photos of me at the last check, to notice more arriving
  playing: false, // slideshow running
  publicUrl: "", // the gallery's address outside the party Wi-Fi, when the host set one
};

// ---- kept on this phone: who I am, what I've seen, my favourites -------------------------

const FAVS_MAX = 200;
function store(kind) {
  return `fg:${kind}:${state.eventId}`;
}
function readStored(kind, fallback) {
  try {
    const raw = localStorage.getItem(store(kind));
    return raw === null ? fallback : JSON.parse(raw);
  } catch {
    return fallback;
  }
}
function writeStored(kind, value) {
  try {
    if (value === null) localStorage.removeItem(store(kind));
    else localStorage.setItem(store(kind), JSON.stringify(value));
  } catch {
    // private browsing or storage full: it just isn't remembered
  }
}
function loadRemembered() {
  state.mine = readStored("me", null);
  state.favs = new Set(readStored("favs", []));
}

// ---- data -----------------------------------------------------------------

function readSelection() {
  const params = new URLSearchParams(location.search);
  return params.getAll("person").map(Number).filter((n) => Number.isInteger(n) && n > 0);
}

function writeSelection() {
  const params = new URLSearchParams();
  if (FIXED_EVENT) params.set("event", FIXED_EVENT);
  for (const id of state.selected) params.append("person", id);
  if (LINK_PHOTO) params.set("photo", LINK_PHOTO);
  const query = params.toString();
  history.replaceState(null, "", query ? `?${query}` : location.pathname);
}

function withEvent(params) {
  if (FIXED_EVENT) params.set("event", FIXED_EVENT);
  return params;
}

function filterParams(params) {
  for (const id of state.selected) params.append("person", id);
  if (state.starred) params.set("status", "starred");
  if (state.favMode) {
    params.set("ids", "true");
    for (const id of state.favs) params.append("id", id);
  }
  return params;
}

function photosUrl(offset, limit = PAGE) {
  return `/photos?${filterParams(withEvent(new URLSearchParams({ limit, offset })))}`;
}

async function getJson(url) {
  // "no-cache": always ask the server, which answers "nothing changed" when that is so.
  const res = await fetch(url, { cache: "no-cache" });
  // The host closed or locked the gallery while it was open here.
  if (res.status === 401 || res.status === 403) checkAccess();
  if (!res.ok) throw new Error(`${res.status} ${url}`);
  return { body: await res.json(), total: Number(res.headers.get("X-Total-Count") || 0) };
}

async function loadPersons() {
  const { body } = await getJson(`/persons?${withEvent(new URLSearchParams())}`);
  const fresh = new Map(body.map((p) => [p.id, p]));
  const changed =
    !state.personsLoaded ||
    fresh.size !== state.persons.size ||
    body.some((p) => {
      const old = state.persons.get(p.id);
      return !old || old.name !== p.name || old.photo_count !== p.photo_count || old.cover_url !== p.cover_url;
    });
  state.persons = fresh;
  state.personsLoaded = true;
  // A person can vanish when their only photo is deleted.
  const kept = state.selected.filter((id) => fresh.has(id));
  if (kept.length !== state.selected.length && body.length) {
    state.selected = kept;
    writeSelection();
    resetPhotos();
  }
  if (changed) renderFaces();
  renderFilter();
  renderMe();
}

/// Shows the current event's name. When the booth moves to another event,
/// starts over with that event's photos; returns true then.
async function loadEvent() {
  const { body } = await getJson(FIXED_EVENT ? `/event?id=${FIXED_EVENT}` : "/event");
  const name = body.name === "My event" ? "Face Gallery" : body.name;
  els.title.textContent = name;
  document.title = name;
  const changed = state.eventId !== null && state.eventId !== body.id;
  const first = state.eventId === null;
  state.eventId = body.id;
  if (first) {
    loadRemembered();
    renderFavs();
  }
  if (changed) {
    state.selected = [];
    state.favMode = false;
    loadRemembered();
    renderFavs();
    state.persons = new Map();
    state.personsLoaded = false;
    writeSelection();
    if (els.viewer.open) els.viewer.close();
    renderFilter();
    resetPhotos();
    await loadPersons();
  }
  return changed;
}

async function loadMore() {
  if (state.loading || state.failed) return;
  if (state.photos.length && state.photos.length >= state.total) return;
  state.loading = true;
  const generation = state.generation;
  try {
    const { body, total } = await getJson(photosUrl(state.photos.length));
    if (generation !== state.generation) return;
    state.total = total;
    appendPhotos(body);
  } catch (err) {
    if (generation !== state.generation) return;
    console.error(err);
    state.failed = true;
  } finally {
    if (generation === state.generation) {
      state.loading = false;
      renderMessage();
      // Keep filling while the sentinel is still on screen.
      if (!state.failed && state.photos.length < state.total && sentinelVisible()) loadMore();
    }
  }
}

async function poll() {
  if (document.hidden || state.locked) return;
  const generation = state.generation;
  try {
    if (await loadEvent()) return;
    await loadPersons();
    loadHighlights();
    if (generation !== state.generation || state.loading) return;
    const { body, total } = await getJson(photosUrl(0));
    if (generation !== state.generation) return;
    // Photos deleted on the server (one, a person's, or all): start over.
    const onServer = new Set(body.map((p) => p.id));
    const oldest = body.length < PAGE ? -Infinity : body[body.length - 1].id;
    if (state.photos.some((p) => p.id >= oldest && !onServer.has(p.id))) {
      if (els.viewer.open) els.viewer.close();
      resetPhotos();
      return;
    }
    const fresh = body.filter((p) => !state.ids.has(p.id));
    // Photos are newest first, so anything we haven't seen goes on top.
    if (fresh.length) prependPhotos(fresh);
    state.total = total;
    if (state.failed) {
      state.failed = false;
      loadMore();
    }
    renderMessage();
  } catch (err) {
    console.error(err);
  }
}

function resetPhotos() {
  state.generation++;
  state.photos = [];
  state.ids.clear();
  state.total = 0;
  state.loading = false;
  state.failed = false;
  els.grid.replaceChildren();
  loadMore();
}

// ---- photos ---------------------------------------------------------------

function appendPhotos(list) {
  const frag = document.createDocumentFragment();
  for (const photo of list) {
    if (state.ids.has(photo.id)) continue;
    state.ids.add(photo.id);
    state.photos.push(photo);
    frag.append(tile(photo, false));
  }
  els.grid.append(frag);
}

function prependPhotos(list) {
  const frag = document.createDocumentFragment();
  for (const photo of list) {
    state.ids.add(photo.id);
    frag.append(tile(photo, true));
  }
  state.photos.unshift(...list);
  if (state.viewing >= 0) state.viewing += list.length;
  els.grid.prepend(frag);
}

function tile(photo, arrived) {
  const li = document.createElement("li");
  li.dataset.id = photo.id;
  li.style.setProperty("--ar", `${photo.width} / ${photo.height}`);
  if (arrived) li.className = "arrived";
  if (state.favs.has(photo.id)) li.classList.add("fav");
  const button = document.createElement("button");
  button.type = "button";
  button.className = "tile";
  const img = document.createElement("img");
  img.alt = describe(photo);
  img.loading = "lazy";
  img.decoding = "async";
  img.addEventListener("load", () => img.classList.add("loaded"), { once: true });
  img.src = photo.preview_url;
  button.append(img);
  button.addEventListener("click", () => openViewer(state.photos.findIndex((p) => p.id === photo.id)));
  li.append(button);
  return li;
}

function peopleIn(photo) {
  const seen = new Set();
  const out = [];
  for (const face of photo.faces) {
    if (seen.has(face.person_id)) continue;
    seen.add(face.person_id);
    out.push({ id: face.person_id, thumb: face.thumb_url });
  }
  return out;
}

function namesOf(ids) {
  return ids.map((id) => state.persons.get(id)?.name).filter(Boolean);
}

function describe(photo) {
  const people = peopleIn(photo);
  const when = timeLabel(photo.created_at);
  if (!people.length) return `Photo taken ${when}`;
  const names = namesOf(people.map((p) => p.id));
  const others = people.length - names.length;
  let who;
  if (!names.length) who = people.length === 1 ? "one person" : `${people.length} people`;
  else who = joinNames(names, others);
  return `Photo of ${who}, taken ${when}`;
}

function joinNames(names, others) {
  const parts = [...names];
  if (others > 0) parts.push(others === 1 ? "1 more" : `${others} more`);
  if (parts.length === 1) return parts[0];
  return `${parts.slice(0, -1).join(", ")} and ${parts[parts.length - 1]}`;
}

function timeLabel(iso) {
  // The server stores UTC without a zone marker.
  const date = new Date(/[zZ]|[+-]\d\d:?\d\d$/.test(iso) ? iso : `${iso}Z`);
  if (Number.isNaN(date.getTime())) return "";
  const today = new Date();
  const time = date.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
  if (date.toDateString() === today.toDateString()) return `at ${time}`;
  return `on ${date.toLocaleDateString([], { day: "numeric", month: "short" })} at ${time}`;
}

// ---- faces and filter -----------------------------------------------------

function faceButton(id, thumb, { pressed, showCount }) {
  const person = state.persons.get(id);
  const button = document.createElement("button");
  button.type = "button";
  button.className = "face";
  button.dataset.id = id;
  if (pressed !== undefined) button.setAttribute("aria-pressed", String(pressed));

  const pic = document.createElement("span");
  pic.className = "face-img";
  const img = document.createElement("img");
  img.alt = "";
  img.loading = "lazy";
  img.src = person?.cover_url || thumb;
  pic.append(img);

  const label = document.createElement("span");
  label.className = "face-name";
  const count = person ? `${person.photo_count} ${person.photo_count === 1 ? "photo" : "photos"}` : "";
  if (person?.name) {
    label.textContent = person.name;
  } else if (id === state.mine) {
    label.textContent = "You";
  } else {
    label.classList.add("unnamed");
    label.textContent = showCount ? count : "";
  }
  button.append(pic, label);
  if (person?.name && showCount) {
    const small = document.createElement("span");
    small.className = "face-count";
    small.textContent = count;
    button.append(small);
  }
  button.setAttribute(
    "aria-label",
    person?.name ? `${person.name}, ${count}` : `Person ${id}${count ? `, ${count}` : ""}`,
  );
  return button;
}

// Search shows once there are enough people that scrolling for one gets tedious.
const SEARCH_FROM = 6;

function personLabel(id) {
  const person = state.persons.get(id);
  if (person?.name) return person.name;
  return id === state.mine ? "You" : "";
}

function matches(person, query) {
  if (!query) return true;
  const label = personLabel(person.id).toLocaleLowerCase();
  return label.includes(query) || (person.id === state.mine && "me".startsWith(query));
}

function renderFaces() {
  const query = state.query.trim().toLocaleLowerCase();
  // You first, then the people in your photos (most shared first), then everyone else
  // in the server's order (most photos first).
  const people = [...state.persons.values()];
  const rank = (p) => (p.id === state.mine ? 2 : state.friends.has(p.id) ? 1 : 0);
  people.sort((a, b) => rank(b) - rank(a) || (state.friends.get(b.id) || 0) - (state.friends.get(a.id) || 0));
  const grouped = !query && state.mine != null && state.friends.size > 0;
  const buttons = [];
  const heading = (text) => {
    const h = document.createElement("p");
    h.className = "faces-group";
    h.textContent = text;
    return h;
  };
  if (grouped) buttons.push(heading("You and the people in your photos"));
  let others = false;
  for (const person of people) {
    if (!matches(person, query)) continue;
    if (grouped && !others && rank(person) === 0) {
      others = true;
      buttons.push(heading("Everyone else"));
    }
    const b = faceButton(person.id, person.cover_url, {
      pressed: state.selected.includes(person.id),
      showCount: true,
    });
    b.addEventListener("click", () => toggle(person.id));
    buttons.push(b);
  }
  // Keep keyboard focus on the same face across re-renders.
  const focusedId = document.activeElement?.closest?.("#faces .face")?.dataset.id;
  els.faces.replaceChildren(...buttons);
  if (focusedId) els.faces.querySelector(`.face[data-id="${focusedId}"]`)?.focus();

  const count = state.persons.size;
  els.facesSection.hidden = count === 0;
  els.facesTotal.textContent = count ? String(count) : "";
  const named = people.some((p) => p.name);
  els.faceSearchWrap.hidden = !(named && count >= SEARCH_FROM) && !state.query;
  const found = buttons.filter((b) => b.classList.contains("face")).length;
  els.facesEmpty.hidden = !query || found > 0;
  if (query && !found) {
    els.facesEmpty.textContent = `No one named "${state.query.trim()}" yet. Unnamed faces only show their photo count, so try scrolling the faces instead.`;
  }
  els.lede.textContent = count
    ? "Tap a face to see their photos. Tap more faces to find photos of them together."
    : "Photos from the booth appear here as they're taken.";
  layoutFaces();
}

/// Collapsed, the faces are one swipeable row on a phone and two rows on a laptop.
/// "See all" opens them into a grid; searching always shows the grid.
function layoutFaces() {
  const open = state.facesExpanded || Boolean(state.query.trim());
  els.faces.dataset.expanded = String(open);
  els.facesMore.setAttribute("aria-expanded", String(state.facesExpanded));
  els.facesMore.textContent = state.facesExpanded ? "Show less" : `See all ${state.persons.size}`;
  const row = els.faces;
  clipToTwoRows(row, open);
  const overflows = row.scrollWidth > row.clientWidth + 1 || row.scrollHeight > row.clientHeight + 1;
  els.facesMore.hidden = Boolean(state.query.trim()) || (!state.facesExpanded && !overflows);
  row.classList.toggle("more-right", !open && row.scrollWidth - row.scrollLeft - row.clientWidth > 4);
}

/// On a laptop, collapsed faces show exactly two rows. Faces with and without a name are
/// different heights, so measure where the second row ends instead of guessing.
function clipToTwoRows(row, open) {
  if (open || !matchMedia("(min-width: 900px)").matches) {
    row.style.maxHeight = "";
    return;
  }
  const faces = [...row.querySelectorAll(":scope > .face")];
  const tops = [...new Set(faces.map((f) => f.offsetTop))].sort((a, b) => a - b);
  if (tops.length < 3) {
    row.style.maxHeight = "none";
    return;
  }
  // Cut off just where the third row starts.
  const third = faces.find((f) => f.offsetTop === tops[2]);
  row.style.maxHeight = `${Math.floor(third.getBoundingClientRect().top - row.getBoundingClientRect().top)}px`;
}

els.facesMore.addEventListener("click", () => {
  state.facesExpanded = !state.facesExpanded;
  layoutFaces();
  if (!state.facesExpanded) {
    els.facesSection.scrollIntoView({ block: "nearest" });
    revealSelected();
  }
});
els.faces.addEventListener("scroll", () => {
  els.faces.classList.toggle("more-right", els.faces.scrollWidth - els.faces.scrollLeft - els.faces.clientWidth > 4);
}, { passive: true });
new ResizeObserver(() => layoutFaces()).observe(els.faces);

els.faceSearch.addEventListener("input", () => {
  state.query = els.faceSearch.value;
  renderFaces();
});
els.faceSearch.addEventListener("keydown", (e) => {
  if (e.key === "Escape" && els.faceSearch.value) {
    e.preventDefault();
    els.faceSearch.value = "";
    state.query = "";
    renderFaces();
  }
  // Enter picks the only match.
  if (e.key === "Enter") {
    e.preventDefault();
    const only = els.faces.querySelectorAll(".face");
    if (only.length === 1) only[0].click();
  }
});
// On a laptop, "/" jumps to the name search.
document.addEventListener("keydown", (e) => {
  if (e.key !== "/" || e.metaKey || e.ctrlKey || e.altKey) return;
  if (els.faceSearchWrap.hidden || els.viewer.open) return;
  if (e.target.closest?.("input, textarea, select, [contenteditable]")) return;
  e.preventDefault();
  els.faceSearch.focus();
});

/// In the one-row strip, scroll the first chosen face into view.
function revealSelected() {
  const first = els.faces.querySelector('.face[aria-pressed="true"]');
  if (!first || els.faces.dataset.expanded === "true") return;
  const row = els.faces.getBoundingClientRect();
  const box = first.getBoundingClientRect();
  if (box.left < row.left || box.right > row.right) {
    els.faces.scrollBy({ left: box.left - row.left - 24, behavior: "smooth" });
  }
}

function toggle(id) {
  state.selected = state.selected.includes(id)
    ? state.selected.filter((x) => x !== id)
    : [...state.selected, id];
  applySelection();
}

function setSelection(ids) {
  state.selected = ids;
  applySelection();
  revealSelected();
  window.scrollTo({ top: 0, behavior: matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth" });
}

function applySelection() {
  writeSelection();
  for (const b of els.faces.querySelectorAll(".face")) {
    b.setAttribute("aria-pressed", String(state.selected.includes(Number(b.dataset.id))));
  }
  renderFilter();
  renderMe();
  resetPhotos();
}

function renderFilter() {
  const ids = state.selected;
  els.filterbar.hidden = ids.length === 0 && !state.starred && !state.favMode;
  els.highlights.setAttribute("aria-pressed", String(state.starred));
  els.favsFilter.setAttribute("aria-pressed", String(state.favMode));
  els.shareLink.hidden = ids.length === 0;
  els.shareWhatsapp.hidden = ids.length === 0;
  els.showQr.hidden = ids.length === 0;
  renderChips();
  renderFriendForm();
  if (!ids.length) {
    if (state.starred || state.favMode) {
      els.filterText.textContent = [state.favMode && "Your favourites", state.starred && "Highlights"]
        .filter(Boolean).join(" · ");
      renderDownload();
    }
    return;
  }
  const names = namesOf(ids);
  const others = ids.length - names.length;
  let text;
  if (ids.length === 1 && ids[0] === state.mine) text = "Your photos";
  else if (!names.length) text = ids.length === 1 ? "Photos of this person" : `Photos of these ${ids.length} people together`;
  else text = `Photos ${ids.length > 1 ? "with" : "of"} ${joinNames(names, others)}`;
  if (state.starred) text = `Highlights: ${text.charAt(0).toLowerCase()}${text.slice(1)}`;
  if (state.favMode) text = `Favourites: ${text.charAt(0).toLowerCase()}${text.slice(1)}`;
  els.filterText.textContent = text;
  els.shareWhatsapp.href = whatsappUrl(shareText(), selectionUrl());
  els.shareLinkLabel.textContent = navigator.share ? "Share" : "Copy link";
  renderDownload();
}

/// The chosen people as small faces at the top of the photos; tapping one takes them out.
function renderChips() {
  els.chips.replaceChildren(
    ...state.selected.map((id) => {
      const person = state.persons.get(id);
      const b = document.createElement("button");
      b.type = "button";
      b.className = "chip";
      const label = personLabel(id) || "this person";
      b.setAttribute("aria-label", `Remove ${label} from the filter`);
      b.title = `Remove ${label}`;
      const img = document.createElement("img");
      img.alt = "";
      if (person?.cover_url) img.src = person.cover_url;
      const x = document.createElement("span");
      x.className = "chip-x";
      x.setAttribute("aria-hidden", "true");
      x.textContent = "×";
      b.append(img, x);
      b.addEventListener("click", () => toggle(id));
      return b;
    }),
  );
}

function renderDownload() {
  const params = filterParams(withEvent(new URLSearchParams()));
  params.delete("ids");
  els.downloadAll.href = `/photos.zip?${params}`;
  els.downloadAll.hidden = state.total === 0 || !state.downloads;
  els.downloadLabel.textContent = state.total > 1 ? `Download all ${state.total}` : "Download";
}

// ---- messages ------------------------------------------------------------

function renderMessage() {
  renderDownload();
  els.slideshowStart.hidden = state.total < 2;
  els.filterPlay.hidden = state.total < 2;
  let title = "";
  let text = "";
  let action = null;
  if (state.failed && !state.photos.length) {
    title = "Can't reach the gallery";
    text = "Check that you're on the same Wi-Fi as the booth. We'll keep trying.";
    action = ["Try again", () => { state.failed = false; loadMore(); }];
  } else if (!state.loading && !state.photos.length) {
    if (state.favMode) {
      title = "No favourites yet";
      text = "Open a photo and tap the heart to keep it here.";
      action = ["Show all photos", () => { state.favMode = false; applySelection(); }];
    } else if (state.selected.length > 1) {
      title = "No photos of them together yet";
      text = "Try fewer faces, or come back after a few more shots.";
      action = ["Show everyone", () => setSelection([])];
    } else if (state.selected.length === 1) {
      title = "No photos here yet";
      text = "New photos appear here as they're taken.";
      action = ["Show everyone", () => setSelection([])];
    } else {
      title = "No photos yet";
      text = "Photos from the booth appear here as they're taken.";
    }
  }
  els.message.hidden = !title;
  els.messageTitle.textContent = title;
  els.messageText.textContent = text;
  els.messageAction.hidden = !action;
  if (action) {
    els.messageAction.textContent = action[0];
    els.messageAction.onclick = action[1];
  }
}

// ---- viewer --------------------------------------------------------------

function openViewer(index) {
  if (index < 0) return;
  state.viewing = index;
  showViewing();
  if (!els.viewer.open) els.viewer.showModal();
}

function currentPhoto() {
  return state.viewing >= 0 ? state.photos[state.viewing] : state.solo;
}

/// Opens a photo from a shared link, from the loaded list when it's there.
async function openLinkedPhoto(id) {
  const index = state.photos.findIndex((p) => p.id === id);
  if (index >= 0) return openViewer(index);
  try {
    const { body } = await getJson(`/photos/${id}`);
    state.solo = body;
    state.viewing = -1;
    showViewing();
    if (!els.viewer.open) els.viewer.showModal();
  } catch (err) {
    console.error(err);
    toast("That photo isn't in the gallery any more.");
  }
}

function showViewing() {
  const photo = currentPhoto();
  if (!photo) return;
  els.viewerImg.src = photo.view_url || photo.url; // the full photo is only for Save
  els.viewerImg.alt = describe(photo);
  els.viewerSave.href = `${photo.url}${photo.url.includes("?") ? "&" : "?"}download=true`;
  els.viewerSave.hidden = !state.downloads;
  els.viewerSave.setAttribute("download", `face-gallery-${photo.id}.jpg`);
  // The system share sheet needs a secure page (https); WhatsApp and Copy link work everywhere.
  closeShareSheet();
  els.viewerFav.hidden = !state.options.favourites;
  renderViewerFav(photo);
  if (state.viewing < 0) {
    els.viewerPrev.disabled = true;
    els.viewerNext.disabled = state.photos.length === 0;
  } else {
    els.viewerPrev.disabled = state.viewing === 0;
    els.viewerNext.disabled = state.viewing >= state.total - 1 && state.viewing >= state.photos.length - 1;
  }

  const people = peopleIn(photo);
  els.viewerPeopleWrap.hidden = people.length === 0;
  els.viewerPeople.replaceChildren(
    ...people.map((p) => {
      const b = faceButton(p.id, p.thumb, { showCount: false });
      b.setAttribute("aria-label", `${b.getAttribute("aria-label")}. Show their photos`);
      b.addEventListener("click", () => {
        els.viewer.close();
        setSelection([p.id]);
      });
      return b;
    }),
  );

  // Warm up the neighbours, and fetch the next page before we run out.
  for (const i of [state.viewing - 1, state.viewing + 1]) {
    if (state.photos[i]) new Image().src = state.photos[i].view_url || state.photos[i].url;
  }
  if (state.viewing >= state.photos.length - 3) loadMore();
  if (state.playing) {
    els.viewerImg.style.animation = "none";
    void els.viewerImg.offsetWidth;
    els.viewerImg.style.animation = "";
    scheduleSlide();
  }
}

function step(delta) {
  if (state.viewing < 0) {
    // From a shared photo, "next" carries on into the gallery.
    if (delta > 0 && state.photos.length) {
      state.solo = null;
      state.viewing = 0;
      showViewing();
    }
    return;
  }
  const next = state.viewing + delta;
  if (next < 0 || next >= state.photos.length) return;
  state.viewing = next;
  showViewing();
}

els.viewerClose.addEventListener("click", () => els.viewer.close());
els.viewer.addEventListener("cancel", (e) => {
  // Escape closes the share options first, then the photo.
  if (!els.shareSheet.hidden) {
    e.preventDefault();
    closeShareSheet();
  }
});
els.viewerPrev.addEventListener("click", () => step(-1));
els.viewerNext.addEventListener("click", () => step(1));
els.viewer.addEventListener("close", () => {
  const id = currentPhoto()?.id;
  state.viewing = -1;
  stopSlideshow();
  if (state.solo || LINK_PHOTO) {
    state.solo = null;
    LINK_PHOTO = null;
    writeSelection(); // drops ?photo= from the address
  }
  els.viewerImg.removeAttribute("src");
  // Return focus to the photo we ended on.
  els.grid.querySelector(`li[data-id="${id}"] .tile`)?.focus({ preventScroll: false });
});
els.viewer.addEventListener("keydown", (e) => {
  if (e.key === "ArrowLeft") { e.preventDefault(); step(-1); }
  if (e.key === "ArrowRight") { e.preventDefault(); step(1); }
  if (e.key === " " && !e.target.closest("a, button")) {
    e.preventDefault();
    if (state.playing) stopSlideshow();
    else startSlideshow();
  }
});

let swipe = null;
const stage = els.viewerImg.parentElement;
stage.addEventListener("pointerdown", (e) => {
  if (e.isPrimary) swipe = { x: e.clientX, y: e.clientY };
});
stage.addEventListener("pointerup", (e) => {
  if (!swipe || !e.isPrimary) return;
  const dx = e.clientX - swipe.x;
  const dy = e.clientY - swipe.y;
  swipe = null;
  if (Math.abs(dx) > 50 && Math.abs(dx) > Math.abs(dy) * 1.5) step(dx < 0 ? 1 : -1);
});
stage.addEventListener("pointercancel", () => { swipe = null; });

// ---- wiring --------------------------------------------------------------

function sentinelVisible() {
  const rect = els.sentinel.getBoundingClientRect();
  return rect.top < window.innerHeight + 800;
}

new IntersectionObserver(
  (entries) => { if (entries.some((e) => e.isIntersecting)) loadMore(); },
  { rootMargin: "800px 0px" },
).observe(els.sentinel);

els.clear.addEventListener("click", () => {
  state.starred = false;
  state.favMode = false;
  setSelection([]);
});
els.highlights.addEventListener("click", () => {
  state.starred = !state.starred;
  applySelection();
});

async function loadHighlights() {
  try {
    const { total } = await getJson(`/photos?${withEvent(new URLSearchParams({ limit: 1, status: "starred" }))}`);
    els.highlights.hidden = total === 0 && !state.starred;
  } catch (err) {
    console.error(err);
  }
}

// ---- sharing: WhatsApp, a copied link, or the phone's own share sheet --------------------

function whatsappUrl(text, url) {
  // wa.me opens the WhatsApp app on a phone and WhatsApp Web on a laptop, on http pages too.
  return `https://wa.me/?text=${encodeURIComponent(`${text}\n${url}`)}`;
}

function eventName() {
  return els.title.textContent || "the party";
}

/// Where shared links point: the public address when the host set one, else this one.
function linkBase() {
  return state.publicUrl || location.origin;
}

function peopleUrl(ids) {
  const params = new URLSearchParams();
  if (state.eventId) params.set("event", state.eventId);
  for (const id of ids) params.append("person", id);
  return `${linkBase()}/?${params}`;
}

function selectionUrl() {
  return peopleUrl(state.selected);
}

function shareText() {
  const ids = state.selected;
  const names = namesOf(ids);
  if (ids.length === 1 && ids[0] === state.mine && !names.length) return `My photos from ${eventName()}`;
  if (!names.length) return `Photos from ${eventName()}`;
  const others = ids.length - names.length;
  return `Photos ${ids.length > 1 ? "with" : "of"} ${joinNames(names, others)} from ${eventName()}`;
}

/// Opens the photo in the gallery, with who's in it and the rest of the party's photos.
function photoLink(photo) {
  const params = new URLSearchParams({ event: photo.event_id, photo: photo.id });
  return `${linkBase()}/?${params}`;
}

function openShareSheet() {
  const photo = currentPhoto();
  if (!photo) return;
  els.sheetWhatsapp.href = whatsappUrl(`A photo from ${eventName()}`, photoLink(photo));
  els.sheetNative.hidden = !navigator.share;
  els.shareSheet.hidden = false;
  els.viewerShare.setAttribute("aria-expanded", "true");
  els.sheetWhatsapp.focus();
}

function closeShareSheet() {
  els.shareSheet.hidden = true;
  els.viewerShare.setAttribute("aria-expanded", "false");
}

els.viewerShare.addEventListener("click", () => {
  if (els.shareSheet.hidden) openShareSheet();
  else closeShareSheet();
});
els.sheetWhatsapp.addEventListener("click", () => setTimeout(closeShareSheet, 0));
els.sheetCopy.addEventListener("click", async () => {
  const photo = currentPhoto();
  if (!photo) return;
  const link = photoLink(photo);
  closeShareSheet();
  toast((await copyText(link)) ? "Link copied. Paste it in a chat." : link, 8000);
});
els.sheetNative.addEventListener("click", async () => {
  const photo = currentPhoto();
  if (!photo) return;
  closeShareSheet();
  try {
    const blob = await (await fetch(photo.url)).blob();
    const file = new File([blob], `face-gallery-${photo.id}.jpg`, { type: "image/jpeg" });
    if (navigator.canShare?.({ files: [file] })) {
      await navigator.share({ files: [file] });
    } else {
      await navigator.share({ title: `A photo from ${eventName()}`, url: photoLink(photo) });
    }
  } catch (err) {
    if (err.name !== "AbortError") console.error(err);
  }
});
// Tapping the photo puts the share options away.
els.viewerImg.parentElement.addEventListener("click", closeShareSheet);

// ---- me: remembered after a selfie, with a badge for new photos ----------------------------

function viewingMine() {
  return state.selected.length === 1 && state.selected[0] === state.mine && !state.favMode && !state.starred;
}

function renderMe() {
  const person = state.mine != null ? state.persons.get(state.mine) : null;
  if (state.mine != null && !person && state.personsLoaded && state.persons.size) {
    // Their face was merged into someone else or deleted: a new selfie finds them again.
    state.mine = null;
    writeStored("me", null);
  }
  els.me.hidden = !person;
  if (!person) {
    els.nameForm.hidden = true;
    return;
  }
  if (els.meImg.getAttribute("src") !== person.cover_url) els.meImg.src = person.cover_url;
  const count = person.photo_count;
  els.meCount.textContent = `${count} ${count === 1 ? "photo" : "photos"}`;
  let seen = readStored("seen", null);
  if (seen === null || viewingMine() || seen > count) {
    seen = count;
    writeStored("seen", count);
  }
  const fresh = count - seen;
  // A new photo of me arrived while the page is open: say so, with a way to see it.
  if (state.lastFresh !== null && fresh > state.lastFresh && !viewingMine()) {
    const added = fresh - state.lastFresh;
    toast(`${added} new ${added === 1 ? "photo" : "photos"} of you`, 6000, ["See", () => showMine()]);
    navigator.vibrate?.(60);
  }
  state.lastFresh = fresh;
  els.meSend.href = whatsappUrl(
    person.name ? `Photos of ${person.name} from ${eventName()}` : `My photos from ${eventName()}`,
    peopleUrl([person.id]),
  );
  loadFriends(person);
  els.meBadge.hidden = fresh <= 0;
  els.meBadge.textContent = `${fresh} new`;
  els.meButton.setAttribute("aria-pressed", String(viewingMine()));
  els.meButton.setAttribute(
    "aria-label",
    `My photos, ${els.meCount.textContent}${fresh > 0 ? `, ${fresh} new` : ""}`,
  );
  els.nameForm.hidden = !state.options.guest_naming || Boolean(person.name) || Boolean(readStored(`named-${person.id}`, false));
}

els.meButton.addEventListener("click", () => {
  if (state.mine == null) return;
  if (viewingMine()) setSelection([]);
  else showMine();
});

function showMine() {
  if (state.mine == null) return;
  state.favMode = false;
  state.starred = false;
  if (els.viewer.open) els.viewer.close();
  setSelection([state.mine]);
}

/// Who appears in my photos, to put them first among the faces.
async function loadFriends(me) {
  const key = `${me.id}:${me.photo_count}`;
  if (state.friendsFor === key) return;
  state.friendsFor = key;
  try {
    const params = withEvent(new URLSearchParams({ limit: 200, offset: 0 }));
    params.append("person", me.id);
    const { body } = await getJson(`/photos?${params}`);
    const friends = new Map();
    for (const photo of body) {
      for (const p of peopleIn(photo)) {
        if (p.id !== me.id) friends.set(p.id, (friends.get(p.id) || 0) + 1);
      }
    }
    state.friends = friends;
    renderFaces();
  } catch (err) {
    state.friendsFor = null;
    console.error(err);
  }
}

els.meForget.addEventListener("click", () => {
  const wasMine = viewingMine();
  writeStored("me", null);
  writeStored("seen", null);
  state.mine = null;
  state.friends = new Map();
  state.friendsFor = null;
  state.lastFresh = null;
  findNote("Forgotten on this phone. Take a selfie to find your photos again.");
  renderFaces();
  if (wasMine) setSelection([]);
  else renderMe();
});

els.nameForm.addEventListener("submit", async (e) => {
  e.preventDefault();
  const id = state.mine;
  const name = els.nameInput.value.trim();
  if (id == null || !name) return;
  els.nameNote.classList.remove("alert");
  try {
    const res = await fetch(`/persons/${id}/name`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ name }),
    });
    if (!res.ok) {
      const data = await res.json().catch(() => ({}));
      throw new Error(typeof data.detail === "string" ? data.detail : "That didn't work. Try again.");
    }
    writeStored(`named-${id}`, true);
    els.nameInput.value = "";
    els.nameForm.hidden = true;
    toast("Thanks! Your name shows once the host approves it.");
  } catch (err) {
    els.nameNote.textContent = err.message || "That didn't work. Try again.";
    els.nameNote.classList.add("alert");
  }
});

// ---- favourites: hearts kept on this phone ---------------------------------------

function renderFavs() {
  const on = state.options.favourites;
  els.favsFilter.hidden = !on || (state.favs.size === 0 && !state.favMode);
  els.favsFilter.textContent = `♥ Favourites${state.favs.size ? ` (${state.favs.size})` : ""}`;
}

function renderViewerFav(photo) {
  const on = Boolean(photo) && state.favs.has(photo.id);
  els.viewerFav.setAttribute("aria-pressed", String(on));
  els.viewerFav.setAttribute("aria-label", on ? "Remove from favourites" : "Add to favourites");
}

function toggleFav(photo) {
  if (!photo) return;
  if (state.favs.has(photo.id)) {
    state.favs.delete(photo.id);
  } else {
    if (state.favs.size >= FAVS_MAX) {
      toast(`You can keep up to ${FAVS_MAX} favourites.`);
      return;
    }
    state.favs.add(photo.id);
    toast("Added to your favourites");
  }
  writeStored("favs", [...state.favs]);
  els.grid.querySelector(`li[data-id="${photo.id}"]`)?.classList.toggle("fav", state.favs.has(photo.id));
  renderFavs();
  renderViewerFav(photo);
}

els.viewerFav.addEventListener("click", () => toggleFav(currentPhoto()));
els.favsFilter.addEventListener("click", () => {
  state.favMode = !state.favMode;
  applySelection();
  renderFavs();
});

// ---- share a link to these people's photos -------------------------------------------

els.shareLink.addEventListener("click", async () => {
  const url = selectionUrl();
  if (navigator.share) {
    try {
      await navigator.share({ title: shareText(), url });
      return;
    } catch (err) {
      if (err.name === "AbortError") return;
    }
  }
  toast((await copyText(url)) ? "Link copied. Paste it in a chat." : url, 8000);
});

async function copyText(text) {
  try {
    if (navigator.clipboard && window.isSecureContext) {
      await navigator.clipboard.writeText(text);
      return true;
    }
  } catch {
    // fall through to the old way
  }
  const area = document.createElement("textarea");
  area.value = text;
  area.setAttribute("readonly", "");
  area.style.cssText = "position:fixed;opacity:0;top:0;left:0";
  document.body.append(area);
  area.select();
  let ok = false;
  try { ok = document.execCommand("copy"); } catch { ok = false; }
  area.remove();
  return ok;
}

let toastTimer = null;
function toast(text, ms = 2600, action = null) {
  const label = document.createElement("span");
  label.textContent = text;
  els.toast.replaceChildren(label);
  if (action) {
    const b = document.createElement("button");
    b.type = "button";
    b.className = "toast-action";
    b.textContent = action[0];
    b.addEventListener("click", () => { els.toast.hidden = true; action[1](); });
    els.toast.append(b);
  }
  els.toast.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { els.toast.hidden = true; }, ms);
}

// ---- name a friend: guests can suggest a name for any unnamed face ------------------------

function renderFriendForm() {
  const ids = state.selected;
  const person = ids.length === 1 ? state.persons.get(ids[0]) : null;
  const show =
    Boolean(person) && !person.name && person.id !== state.mine && state.options.guest_naming &&
    !readStored(`named-${person.id}`, false);
  if (els.friendForm.hidden === !show && els.friendForm.dataset.id === String(person?.id)) return;
  els.friendForm.hidden = !show;
  els.friendForm.dataset.id = person ? String(person.id) : "";
  els.friendInput.value = "";
  els.friendNote.textContent = "The host checks names before they show.";
  els.friendNote.classList.remove("alert");
}

els.friendForm.addEventListener("submit", async (e) => {
  e.preventDefault();
  const id = Number(els.friendForm.dataset.id);
  const name = els.friendInput.value.trim();
  if (!id || !name) return;
  try {
    await suggestName(id, name);
    writeStored(`named-${id}`, true);
    els.friendForm.hidden = true;
    toast(`Thanks! ${name} shows once the host approves it.`);
  } catch (err) {
    els.friendNote.textContent = err.message || "That didn't work. Try again.";
    els.friendNote.classList.add("alert");
  }
});

async function suggestName(id, name) {
  const res = await fetch(`/persons/${id}/name`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ name }),
  });
  if (!res.ok) {
    const data = await res.json().catch(() => ({}));
    throw new Error(typeof data.detail === "string" ? data.detail : "That didn't work. Try again.");
  }
}

// ---- QR code: show a friend this screen and they open the same photos ---------------------

els.showQr.addEventListener("click", () => {
  const params = new URLSearchParams();
  if (state.eventId) params.set("event", state.eventId);
  for (const id of state.selected) params.append("person", id);
  els.qrImg.src = `/gallery-qr.svg?${params}`;
  els.qrText.textContent = shareText();
  els.qrNote.textContent = state.publicUrl
    ? "Works anywhere, even off the party Wi-Fi."
    : "Your friend needs to be on the party Wi-Fi.";
  els.qrDialog.showModal();
});
els.qrDialog.addEventListener("click", (e) => { if (e.target === els.qrDialog) els.qrDialog.close(); });

// ---- slideshow: the photos on screen, one after another -----------------------------------

let slideTimer = null;
let wakeLock = null;

function startSlideshow() {
  if (!state.photos.length) return;
  if (!els.viewer.open) openViewer(0);
  state.playing = true;
  els.viewer.classList.add("playing");
  els.viewerPlay.setAttribute("aria-pressed", "true");
  els.viewerPlay.setAttribute("aria-label", "Pause slideshow");
  // Big screen on a laptop; keep a phone's screen awake (https only).
  if (matchMedia("(hover: hover)").matches) els.viewer.requestFullscreen?.().catch(() => {});
  navigator.wakeLock?.request("screen").then((lock) => { wakeLock = lock; }).catch(() => {});
  scheduleSlide();
}

function stopSlideshow() {
  if (!state.playing) return;
  state.playing = false;
  clearTimeout(slideTimer);
  els.viewer.classList.remove("playing");
  els.slideProgress.classList.remove("run");
  els.viewerPlay.setAttribute("aria-pressed", "false");
  els.viewerPlay.setAttribute("aria-label", "Play slideshow");
  wakeLock?.release().catch(() => {});
  wakeLock = null;
  if (document.fullscreenElement) document.exitFullscreen().catch(() => {});
}

function scheduleSlide() {
  clearTimeout(slideTimer);
  // Restart the progress line.
  els.slideProgress.classList.remove("run");
  void els.slideProgress.offsetWidth;
  els.slideProgress.style.setProperty("--slide-ms", `${SLIDE_MS}ms`);
  els.slideProgress.classList.add("run");
  slideTimer = setTimeout(() => {
    if (!state.playing) return;
    if (state.viewing < 0 || state.viewing >= state.photos.length - 1) {
      if (state.photos.length < state.total) { scheduleSlide(); return; } // still loading the next page
      state.solo = null;
      state.viewing = 0; // round again
      showViewing();
    } else {
      step(1);
    }
  }, SLIDE_MS);
}

els.viewerPlay.addEventListener("click", () => (state.playing ? stopSlideshow() : startSlideshow()));
els.filterPlay.addEventListener("click", startSlideshow);
els.slideshowStart.addEventListener("click", startSlideshow);
document.addEventListener("fullscreenchange", () => {
  if (!document.fullscreenElement && state.playing && matchMedia("(hover: hover)").matches) stopSlideshow();
});

// ---- find me by selfie -----------------------------------------------------

function findNote(text, alert = false) {
  els.findNote.textContent = text;
  els.findNote.classList.toggle("alert", alert);
}

els.findInput.addEventListener("change", async () => {
  const file = els.findInput.files?.[0];
  els.findInput.value = "";
  if (!file) return;
  els.findButton.classList.add("busy");
  els.findLabel.textContent = "Looking for you…";
  findNote("");
  try {
    const form = new FormData();
    form.append("file", file);
    const res = await fetch(`/search?${withEvent(new URLSearchParams())}`, { method: "POST", body: form });
    if (!res.ok) throw new Error(`${res.status}`);
    const { person_id: id, faces_found: faces } = await res.json();
    if (id != null) {
      state.mine = id;
      writeStored("me", id);
      findNote("Here are your photos. We'll remember you on this phone. Tap more faces to find photos of you with them.");
      state.favMode = false;
      setSelection([id]);
      renderMe();
    } else if (faces === 0) {
      findNote("We couldn't see a face in that photo. Try again facing the camera.", true);
    } else {
      findNote("We couldn't find you in any photos yet. Try again in good light, or tap your face below.", true);
    }
  } catch (err) {
    console.error(err);
    findNote("That didn't work. Check your connection and try again.", true);
  } finally {
    els.findButton.classList.remove("busy");
    els.findLabel.textContent = "Find my photos";
  }
});
document.addEventListener("visibilitychange", () => { if (!document.hidden) poll(); });
setInterval(poll, POLL_MS);

// ---- access: the host can close the gallery, lock it with a PIN, or let the link expire ----

let checking = null;
function checkAccess() {
  checking ??= fetch("/access", { cache: "no-store" })
    .then((res) => res.json())
    .then(applyAccess)
    .catch((err) => console.error(err))
    .finally(() => { checking = null; });
  return checking;
}

function applyAccess(access) {
  state.downloads = access.downloads;
  state.options = { guest_naming: access.guest_naming !== false, favourites: access.favourites !== false };
  if (access.theme) document.body.dataset.theme = access.theme;
  if (access.layout) document.body.dataset.layout = access.layout;
  state.publicUrl = (access.public_url || "").replace(/\/+$/, "");
  if (!state.options.favourites && state.favMode) {
    state.favMode = false;
    if (!state.locked) applySelection();
  }
  renderFavs();
  renderMe();
  const wasLocked = state.locked;
  state.locked = access.gallery !== "open";
  els.gate.hidden = !state.locked;
  els.content.hidden = state.locked;
  if (state.locked) {
    if (els.viewer.open) els.viewer.close();
    els.gateForm.hidden = access.gallery !== "pin";
    if (access.gallery === "pin") {
      els.gateTitle.textContent = "Enter the gallery PIN";
      els.gateText.textContent = "Ask the host for the PIN. You only need to enter it once on this phone.";
      els.gatePin.focus();
    } else {
      els.gateTitle.textContent = access.gallery === "expired" ? "This gallery has ended" : "Back soon";
      els.gateText.textContent = access.message;
    }
  } else if (wasLocked) {
    begin();
  }
  renderDownload();
}

els.gateForm.addEventListener("submit", async (e) => {
  e.preventDefault();
  els.gateError.textContent = "";
  try {
    const res = await fetch("/access", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ pin: els.gatePin.value, scope: "gallery" }),
    });
    if (!res.ok) {
      const data = await res.json().catch(() => ({}));
      els.gateError.textContent = typeof data.detail === "string" ? data.detail : "That didn't work. Try again.";
      return;
    }
    els.gatePin.value = "";
    await checkAccess();
  } catch (err) {
    console.error(err);
    els.gateError.textContent = "Can't reach the gallery. Check your Wi-Fi.";
  }
});

// While locked, check now and then whether the host opened the gallery again.
setInterval(() => { if (state.locked && !document.hidden) checkAccess(); }, POLL_MS * 2);

function begin() {
  renderFilter();
  loadEvent()
    .catch((err) => console.error(err))
    .finally(() => loadPersons().catch((err) => console.error(err)));
  loadHighlights();
  resetPhotos();
  if (LINK_PHOTO) openLinkedPhoto(LINK_PHOTO);
}

checkAccess().then(() => { if (!state.locked) begin(); });
