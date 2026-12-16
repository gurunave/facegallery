// Web admin for Face Gallery. Plain script, no build step.
// Changes send the PIN in the X-Admin-Pin header; images load through a
// cookie the server sets at sign-in. Names always go in through textContent.
"use strict";

const PAGE = 60;
const PIN_KEY = "facegallery.admin.pin";
const $ = (id) => document.getElementById(id);

const state = {
  pin: sessionStorage.getItem(PIN_KEY) || "",
  tab: "overview",
  config: null,
  events: [],
  photos: [],
  photoTotal: 0,
  photoStatus: "",
  photoEvent: null,
  selectedPhotos: new Set(),
  people: [],
  selectedPeople: [],
  peopleEvent: null,
  mergeEvent: null,
  mergeMode: localStorage.getItem("fg:admin:merge-mode") === "pick" ? "pick" : "suggest",
  pairs: [],
  lookPeople: {},
  pickTarget: null,
  candidates: [],
  candidateCount: 24,
  picked: [],
  team: null, // id -> team phone, for "by <name>" on photos
  highlightDevice: null,
};

// ---- talking to the server -------------------------------------------------

class SignedOut extends Error {}

async function api(path, { method = "GET", body, pin = state.pin } = {}) {
  const headers = {};
  if (pin) headers["X-Admin-Pin"] = pin;
  if (body !== undefined) headers["Content-Type"] = "application/json";
  const res = await fetch(path, {
    method,
    headers,
    body: body === undefined ? undefined : JSON.stringify(body),
    cache: "no-store",
    credentials: "same-origin",
  });
  if (res.status === 401) throw new SignedOut(await errorText(res));
  if (!res.ok) throw new Error(await errorText(res));
  if (res.status === 204) return { body: null, res };
  return { body: await res.json(), res };
}

async function errorText(res) {
  try {
    const data = await res.json();
    if (typeof data.detail === "string") return data.detail;
    if (Array.isArray(data.detail)) return data.detail.map((d) => d.msg).join(". ");
  } catch {}
  return `Something went wrong (${res.status})`;
}

function failed(err) {
  console.error(err);
  if (err instanceof SignedOut) {
    signOut("Your PIN was changed or isn't right. Sign in again.");
    return;
  }
  toast(err.message || "Something went wrong", true);
}

let toastTimer;
function toast(text, bad = false) {
  const el = $("toast");
  el.textContent = text;
  el.classList.toggle("bad", bad);
  el.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { el.hidden = true; }, bad ? 5000 : 2500);
}

function confirmAction(title, text, okLabel) {
  const dialog = $("confirm");
  $("confirm-title").textContent = title;
  $("confirm-text").textContent = text;
  $("confirm-ok").textContent = okLabel;
  dialog.returnValue = "";
  dialog.showModal();
  return new Promise((resolve) => {
    dialog.addEventListener("close", () => resolve(dialog.returnValue === "ok"), { once: true });
  });
}

// ---- sign in / out -----------------------------------------------------------

async function start() {
  let health;
  try {
    health = (await api("/health", { pin: "" })).body;
  } catch (err) {
    showSignIn("Can't reach the server.");
    return;
  }
  if (!health.pin_required) state.pin = "";
  else if (!state.pin) return showSignIn();
  try {
    await api("/admin/session", { method: "POST" });
    await enter();
    $("no-pin-banner").hidden = health.pin_required;
  } catch (err) {
    showSignIn(err instanceof SignedOut ? "" : err.message);
  }
}

function showSignIn(message = "") {
  $("app").hidden = true;
  $("signin").hidden = false;
  $("signin-error").textContent = message;
  $("signin-pin").focus();
}

$("signin-form").addEventListener("submit", async (e) => {
  e.preventDefault();
  const pin = $("signin-pin").value.trim();
  try {
    await api("/admin/session", { method: "POST", pin });
    state.pin = pin;
    sessionStorage.setItem(PIN_KEY, pin);
    $("signin-pin").value = "";
    await enter();
  } catch (err) {
    $("signin-error").textContent = err instanceof SignedOut ? "That PIN isn't right." : err.message;
  }
});

async function signOut(message = "") {
  sessionStorage.removeItem(PIN_KEY);
  state.pin = "";
  try { await fetch("/admin/session", { method: "DELETE" }); } catch {}
  showSignIn(message);
}
$("signout").addEventListener("click", () => signOut());

async function enter() {
  $("signin").hidden = true;
  $("app").hidden = false;
  await Promise.all([loadConfig(), loadEvents()]);
  // A WhatsApp request links to #team-<id>: open the Team tab with that request picked out.
  const hash = location.hash.slice(1);
  const asked = hash.match(/^team-(\d+)$/);
  if (asked) state.highlightDevice = Number(asked[1]);
  showTab(asked ? "team" : hash || "overview");
  api("/admin/stats").then(({ body: s }) => renderTeamCount(s.team_requests)).catch(() => {});
}

// ---- tabs ----------------------------------------------------------------------

const loaders = {
  overview: loadOverview,
  photos: () => loadPhotos(true),
  team: loadTeam,
  access: fillAccess,
  live: fillLive,
  events: renderEvents,
  people: loadPeople,
  merge: loadMerge,
};

function showTab(name) {
  if (!loaders[name]) name = "overview";
  state.tab = name;
  history.replaceState(null, "", `#${name}`);
  for (const b of $("tabs").querySelectorAll("button")) {
    if (b.dataset.tab === name) b.setAttribute("aria-current", "page");
    else b.removeAttribute("aria-current");
  }
  for (const p of document.querySelectorAll(".panel")) p.hidden = p.dataset.panel !== name;
  Promise.resolve(loaders[name]()).catch(failed);
}
$("tabs").addEventListener("click", (e) => {
  const b = e.target.closest("button[data-tab]");
  if (b) showTab(b.dataset.tab);
});

// ---- settings --------------------------------------------------------------------

async function loadConfig() {
  state.config = (await api("/admin/settings")).body;
  $("approval-toggle").checked = state.config.approval_required;
}

async function saveConfig(changes, form) {
  state.config = (await api("/admin/settings", { method: "PUT", body: changes })).body;
  form?.querySelector(".savebar")?.classList.remove("dirty");
  const saved = form?.querySelector(".saved");
  if (saved) {
    saved.textContent = "Saved";
    setTimeout(() => { saved.textContent = ""; }, 2000);
  }
  return state.config;
}

// ---- overview ------------------------------------------------------------------------

function bytes(n) {
  if (n == null) return "–";
  const units = ["B", "KB", "MB", "GB", "TB"];
  let i = 0;
  while (n >= 1024 && i < units.length - 1) { n /= 1024; i++; }
  return `${n.toFixed(n < 10 && i ? 1 : 0)} ${units[i]}`;
}

function when(iso) {
  if (!iso) return "–";
  const date = new Date(/[zZ]|[+-]\d\d:?\d\d$/.test(iso) ? iso : `${iso}Z`);
  return date.toLocaleString([], { day: "numeric", month: "short", hour: "numeric", minute: "2-digit" });
}

async function loadOverview() {
  const [{ body: stats }] = await Promise.all([api("/admin/stats"), loadConfig()]);
  renderPendingCount(stats.pending);
  renderTeamCount(stats.team_requests);
  const tiles = [
    ["Photos", stats.photos],
    ["Waiting for approval", stats.pending, stats.pending > 0],
    ["Hidden", stats.hidden],
    ["Starred", stats.starred],
    ["Names from guests", stats.name_suggestions, stats.name_suggestions > 0],
    ["People", stats.people],
    ["Events", stats.events],
    ["Last photo", when(stats.last_upload)],
    ["Storage used", bytes(stats.data_bytes)],
    ["Disk free", `${bytes(stats.disk_free_bytes)} of ${bytes(stats.disk_total_bytes)}`],
  ];
  $("stats").replaceChildren(
    ...tiles.map(([label, value, attention]) => {
      const div = document.createElement("div");
      div.className = `stat${attention ? " attention" : ""}`;
      const b = document.createElement("b");
      b.textContent = value;
      const span = document.createElement("span");
      span.textContent = label;
      div.append(b, span);
      return div;
    }),
  );
  const c = state.config;
  const active = state.events.find((e) => e.active);
  const gallery = !c.gallery_open
    ? "Closed"
    : c.gallery_expires_at && new Date(c.gallery_expires_at) <= new Date()
      ? "Link expired"
      : c.gallery_pin
        ? "Open with guest PIN"
        : "Open to everyone";
  const rows = [
    ["Active event", active ? active.name : "–"],
    ["Gallery", gallery],
    ["Link expires", c.gallery_expires_at ? when(c.gallery_expires_at) : "Never"],
    ["Guest downloads", c.downloads_enabled ? "On" : "Off"],
    ["New photos", c.approval_required ? "Wait for approval" : "Show straight away"],
    ["Live screen", c.live_enabled ? (c.live_pin ? "On, with PIN" : "On") : "Off"],
    ["Admin PIN", stats.pin_required ? "Set" : "Not set"],
  ];
  $("status").replaceChildren(
    ...rows.flatMap(([k, v]) => {
      const dt = document.createElement("dt");
      dt.textContent = k;
      const dd = document.createElement("dd");
      dd.textContent = v;
      return [dt, dd];
    }),
  );
}

function renderTeamCount(n) {
  const el = $("team-count");
  el.hidden = !n;
  el.textContent = n;
}

function renderPendingCount(n) {
  const el = $("pending-count");
  el.hidden = !n;
  el.textContent = n;
}

$("wipe-form").addEventListener("submit", async (e) => {
  e.preventDefault();
  if ($("wipe-confirm").value.trim() !== "everything") {
    toast("Type everything to confirm", true);
    return;
  }
  const ok = await confirmAction(
    "Delete everything?",
    "Every event, photo and person will be deleted from the server.",
    "Delete everything",
  );
  if (!ok) return;
  try {
    await api("/data?confirm=everything", { method: "DELETE" });
    $("wipe-confirm").value = "";
    toast("Everything was deleted");
    await loadEvents();
    await loadOverview();
  } catch (err) { failed(err); }
});

// ---- events (also feeds the event pickers) ---------------------------------------------

async function loadEvents() {
  state.events = (await api("/events")).body;
  const active = state.events.find((e) => e.active);
  $("top-event").textContent = active ? `Active event: ${active.name}` : "";
  for (const id of ["photo-event", "people-event", "merge-event"]) {
    const select = $(id);
    const keep = select.value;
    select.replaceChildren(
      ...state.events.map((e) => {
        const o = document.createElement("option");
        o.value = e.id;
        o.textContent = e.active ? `${e.name} (active)` : e.name;
        return o;
      }),
    );
    select.value = state.events.some((e) => String(e.id) === keep) ? keep : String(active?.id ?? "");
  }
  state.photoEvent = Number($("photo-event").value);
  state.peopleEvent = Number($("people-event").value);
  state.mergeEvent = Number($("merge-event").value);
  $("zip-all").href = `/photos.zip?include_hidden=true&event=${active?.id ?? ""}`;
}

function renderEvents() {
  $("event-list").replaceChildren(
    ...state.events.map((ev) => {
      const li = document.createElement("li");
      li.className = `row${ev.active ? " active" : ""}`;

      const main = document.createElement("div");
      main.className = "row-main";
      const name = document.createElement("input");
      name.type = "text";
      name.value = ev.name;
      name.maxLength = 120;
      name.setAttribute("aria-label", "Event name");
      name.addEventListener("change", async () => {
        const value = name.value.trim();
        if (!value) { name.value = ev.name; return; }
        try {
          await api(`/events/${ev.id}`, { method: "PATCH", body: { name: value } });
          toast("Renamed");
          await loadEvents();
        } catch (err) { failed(err); }
      });
      const meta = document.createElement("span");
      meta.className = "row-meta";
      meta.textContent = `${ev.photo_count} photos · ${ev.person_count} people · started ${when(ev.created_at)}`;
      main.append(name, meta);
      li.append(main);

      if (ev.active) {
        const pill = document.createElement("span");
        pill.className = "pill";
        pill.textContent = "Active";
        li.append(pill);
      } else {
        li.append(button("Make active", "button button-small", async () => {
          await api(`/events/${ev.id}`, { method: "PATCH", body: { active: true } });
          toast(`New photos now go to ${ev.name}`);
          await loadEvents();
          renderEvents();
        }));
      }
      li.append(
        link("QR code", `/gallery-qr.svg?event=${ev.id}`),
        link("Gallery", `/?event=${ev.id}`),
        link("ZIP", `/photos.zip?include_hidden=true&event=${ev.id}`, false),
        button("Delete", "button button-small button-danger", async () => {
          const ok = await confirmAction(
            `Delete ${ev.name}?`,
            `Its ${ev.photo_count} photos and ${ev.person_count} people will be deleted.`,
            "Delete event",
          );
          if (!ok) return;
          await api(`/events/${ev.id}`, { method: "DELETE" });
          toast("Event deleted");
          await loadEvents();
          renderEvents();
        }),
      );
      return li;
    }),
  );
}

function button(label, className, action) {
  const b = document.createElement("button");
  b.type = "button";
  b.className = className;
  b.textContent = label;
  b.addEventListener("click", () => Promise.resolve(action()).catch(failed));
  return b;
}

function link(label, href, newTab = true) {
  const a = document.createElement("a");
  a.className = "text-button";
  a.textContent = label;
  a.href = href;
  if (newTab) {
    a.target = "_blank";
    a.rel = "noopener";
  }
  return a;
}

$("event-form").addEventListener("submit", async (e) => {
  e.preventDefault();
  const name = $("event-name").value.trim();
  if (!name) return;
  try {
    await api("/events", { method: "POST", body: { name } });
    $("event-name").value = "";
    toast(`Started ${name}`);
    await loadEvents();
    renderEvents();
  } catch (err) { failed(err); }
});

// ---- photos ---------------------------------------------------------------------------------

async function loadPhotos(reset) {
  if (reset) {
    loadLivePick();
    state.photos = [];
    state.selectedPhotos.clear();
    renderBulk();
  }
  const params = new URLSearchParams({ limit: PAGE, offset: state.photos.length, include_hidden: "true" });
  if (state.photoEvent) params.set("event", state.photoEvent);
  if (state.photoStatus) params.set("status", state.photoStatus);
  if (!state.team) await loadTeamNames();
  const { body, res } = await api(`/photos?${params}`);
  state.photoTotal = Number(res.headers.get("X-Total-Count") || 0);
  state.photos.push(...body);
  // Grouped, every photo of the event is loaded, so each group is complete.
  while (photoGroup.value && body.length && state.photos.length < state.photoTotal) {
    params.set("offset", state.photos.length);
    const more = (await api(`/photos?${params}`)).body;
    if (!more.length) break;
    state.photos.push(...more);
  }
  if (photoGroup.value === "person") await loadPhotoPeople();
  renderPhotos(reset);
  api("/admin/stats").then(({ body: s }) => renderPendingCount(s.pending)).catch(() => {});
}

function renderPhotos(reset) {
  const grid = $("photo-grid");
  const grouped = Boolean(photoGroup.value);
  grid.hidden = grouped;
  $("photo-groups").hidden = !grouped;
  if (grouped) {
    renderPhotoGroups();
  } else {
    if (reset) grid.replaceChildren();
    const have = new Set([...grid.children].map((li) => Number(li.dataset.id)));
    grid.append(...state.photos.filter((p) => !have.has(p.id)).map(photoTile));
  }
  const label = { "": "", pending: " waiting for approval", hidden: " hidden", starred: " starred" }[state.photoStatus];
  $("photo-summary").textContent = state.photoTotal
    ? `${state.photoTotal} photo${state.photoTotal === 1 ? "" : "s"}${label}`
    : `No photos${label} in this event`;
  $("photo-more").hidden = state.photos.length >= state.photoTotal;
}

function photoTile(photo) {
  const li = document.createElement("li");
  li.className = "photo";
  li.dataset.id = photo.id;
  li.classList.toggle("dim", photo.hidden);
  li.classList.toggle("selected", state.selectedPhotos.has(photo.id));

  const pic = document.createElement("div");
  pic.className = "photo-pic";
  const a = document.createElement("a");
  a.href = photo.url;
  a.target = "_blank";
  a.rel = "noopener";
  const img = document.createElement("img");
  img.loading = "lazy";
  img.alt = `Photo ${photo.id}`;
  img.src = photo.preview_url;
  a.append(img);
  const pick = document.createElement("input");
  pick.type = "checkbox";
  pick.className = "photo-pick";
  pick.checked = state.selectedPhotos.has(photo.id);
  pick.setAttribute("aria-label", `Select photo ${photo.id}`);
  pick.addEventListener("change", () => {
    if (pick.checked) state.selectedPhotos.add(photo.id);
    else state.selectedPhotos.delete(photo.id);
    li.classList.toggle("selected", pick.checked);
    renderBulk();
    if (photoGroup.value) renderPhotoGroups(); // the same photo can be in several groups
  });
  const badges = document.createElement("div");
  badges.className = "badges";
  if (photo.pending) badges.append(badge("Waiting", "pending"));
  else if (photo.hidden) badges.append(badge("Hidden", ""));
  if (photo.starred) badges.append(badge("★", "star"));
  pic.append(a, pick, badges);
  // Who took it, for photos from team phones.
  const by = photo.device_id && state.team?.get(photo.device_id);
  let byLine = null;
  if (by) {
    byLine = document.createElement("p");
    byLine.className = "photo-by";
    byLine.textContent = `by ${by.name}`;
    byLine.title = by.phone;
  }

  const actions = document.createElement("div");
  actions.className = "photo-actions";
  if (photo.pending) {
    actions.append(button("Approve", "", () => patchPhoto(photo, { hidden: false })));
  } else {
    actions.append(button(photo.hidden ? "Show" : "Hide", "", () => patchPhoto(photo, { hidden: !photo.hidden })));
  }
  actions.append(
    button(photo.starred ? "Unstar" : "Star", "", () => patchPhoto(photo, { starred: !photo.starred })),
    button("Delete", "delete", async () => {
      if (!(await confirmAction("Delete this photo?", "It will be removed from the server.", "Delete"))) return;
      await api(`/photos/${photo.id}`, { method: "DELETE" });
      dropPhotos([photo.id]);
    }),
  );
  li.append(pic, ...(byLine ? [byLine] : []), actions);
  return li;
}

function badge(text, kind) {
  const s = document.createElement("span");
  s.className = `badge ${kind}`;
  s.textContent = text;
  return s;
}

async function patchPhoto(photo, changes) {
  const { body } = await api(`/photos/${photo.id}`, { method: "PATCH", body: changes });
  const i = state.photos.findIndex((p) => p.id === photo.id);
  if (!stillMatches(body)) {
    dropPhotos([photo.id]);
    return;
  }
  state.photos[i] = body;
  if (photoGroup.value) {
    renderPhotoGroups(); // the photo may move to another group
    return;
  }
  const old = $("photo-grid").querySelector(`li[data-id="${photo.id}"]`);
  old?.replaceWith(photoTile(body));
}

function stillMatches(p) {
  if (state.photoStatus === "pending") return p.pending;
  if (state.photoStatus === "hidden") return p.hidden && !p.pending;
  if (state.photoStatus === "starred") return p.starred;
  return true;
}

function dropPhotos(ids) {
  const set = new Set(ids);
  state.photos = state.photos.filter((p) => !set.has(p.id));
  state.photoTotal = Math.max(0, state.photoTotal - ids.length);
  for (const id of ids) {
    state.selectedPhotos.delete(id);
    $("photo-grid").querySelector(`li[data-id="${id}"]`)?.remove();
  }
  if (photoGroup.value) renderPhotoGroups();
  renderBulk();
  renderPhotos(false);
}

function renderBulk() {
  const n = state.selectedPhotos.size;
  $("bulkbar").hidden = n === 0;
  $("bulk-count").textContent = `${n} selected`;
}

// ---- admin PIN ----
$("pin-form").addEventListener("submit", async (e) => {
  e.preventDefault();
  const form = e.target;
  const current = form.elements.current.value;
  const next = form.elements.new.value.trim();
  if (next !== form.elements.again.value.trim()) {
    toast("The two new PINs don't match", true);
    return;
  }
  try {
    // The current PIN is sent in the form too, so a page left open can't change it.
    await api("/admin/pin", { method: "POST", body: { current, new: next }, pin: current });
    state.pin = next;
    sessionStorage.setItem(PIN_KEY, next);
    form.reset();
    toast("The admin PIN is changed");
  } catch (err) {
    toast(err instanceof SignedOut ? "The current PIN isn't right" : err.message || "Something went wrong", true);
  }
});

// ---- photos picked for the live screen ----
async function loadLivePick() {
  try {
    const { body } = await api("/live/show");
    renderLivePick(body);
  } catch (err) { /* the banner is a nicety */ }
}

function renderLivePick(pick) {
  const n = pick.only ? pick.ids.length : 0;
  $("live-only").hidden = n === 0;
  $("live-only-text").textContent = `The live screen is showing only ${n} picked photo${n === 1 ? "" : "s"}. New photos don't show until you go back.`;
}

$("bulkbar").addEventListener("click", async (e) => {
  const b = e.target.closest("button[data-live]");
  if (!b) return;
  const only = b.dataset.live === "only";
  const ids = [...state.selectedPhotos].sort((x, y) => x - y);
  if (ids.length > 100) {
    toast("Pick 100 photos or fewer for the live screen", true);
    return;
  }
  try {
    const { body } = await api("/live/show", { method: "POST", body: { ids, only } });
    renderLivePick(body);
    const n = body.ids.length;
    if (!n) toast("Hidden photos can't go on the live screen", true);
    else if (only) toast(`The live screen now shows only ${n === 1 ? "this photo" : `these ${n} photos`}`);
    else toast(`${n === 1 ? "It shows" : `${n} photos show`} on the live screen next`);
  } catch (err) { failed(err); }
});

$("live-only-clear").addEventListener("click", async () => {
  try {
    const { body } = await api("/live/show", { method: "POST", body: { ids: [], only: false } });
    renderLivePick(body);
    toast("The live screen is back to all photos");
  } catch (err) { failed(err); }
});

$("bulkbar").addEventListener("click", async (e) => {
  const b = e.target.closest("button[data-bulk]");
  if (!b) return;
  const action = b.dataset.bulk;
  const ids = [...state.selectedPhotos];
  if (action === "delete") {
    const ok = await confirmAction(
      `Delete ${ids.length} photo${ids.length === 1 ? "" : "s"}?`,
      "They will be removed from the server.",
      "Delete",
    );
    if (!ok) return;
  }
  try {
    await api("/photos/bulk", { method: "POST", body: { ids, action } });
    toast("Done");
    await loadPhotos(true);
  } catch (err) { failed(err); }
});
$("bulk-clear").addEventListener("click", () => {
  state.selectedPhotos.clear();
  for (const el of document.querySelectorAll(".photo-pick")) el.checked = false;
  for (const el of document.querySelectorAll(".photo.selected")) el.classList.remove("selected");
  renderBulk();
  if (photoGroup.value) renderPhotoGroups();
});

$("photo-filter").addEventListener("click", (e) => {
  const b = e.target.closest("button[data-status]");
  if (!b) return;
  state.photoStatus = b.dataset.status;
  for (const x of $("photo-filter").querySelectorAll("button")) x.setAttribute("aria-pressed", String(x === b));
  loadPhotos(true).catch(failed);
});
$("photo-event").addEventListener("change", () => {
  state.photoEvent = Number($("photo-event").value);
  loadPhotos(true).catch(failed);
});
$("photo-more").addEventListener("click", () => loadPhotos(false).catch(failed));

// ---- grouping the photos (kept on this computer) ----------------------------------------------

const photoGroup = $("photo-group");
{
  const saved = localStorage.getItem("fg:admin:photo-group") || "";
  photoGroup.value = [...photoGroup.options].some((o) => o.value === saved) ? saved : "";
}
photoGroup.addEventListener("change", () => {
  localStorage.setItem("fg:admin:photo-group", photoGroup.value);
  loadPhotos(true).catch(failed);
});

let photoPeople = new Map(); // person id -> name, for "Person in the photo"
async function loadPhotoPeople() {
  const params = new URLSearchParams({ include_hidden: "true" });
  if (state.photoEvent) params.set("event", state.photoEvent);
  const people = (await api(`/persons?${params}`)).body;
  photoPeople = new Map(people.map((p) => [p.id, p.name]));
}

const dayFormat = new Intl.DateTimeFormat(undefined, { weekday: "short", day: "numeric", month: "short" });
const hourFormat = new Intl.DateTimeFormat(undefined, { hour: "numeric" });
function dayLabel(date) {
  const today = new Date();
  const yesterday = new Date(today);
  yesterday.setDate(today.getDate() - 1);
  if (date.toDateString() === today.toDateString()) return "Today";
  if (date.toDateString() === yesterday.toDateString()) return "Yesterday";
  return dayFormat.format(date);
}

// For each grouping: the groups a photo belongs to, as [sort key, heading] pairs.
// Photos arrive newest first, and groups keep that order unless a key says otherwise.
const GROUPINGS = {
  hour(p) {
    const d = new Date(p.created_at);
    const start = new Date(d);
    start.setMinutes(0, 0, 0);
    const end = new Date(start.getTime() + 3600_000);
    return [[-start.getTime(), `${dayLabel(d)}, ${hourFormat.format(start)} – ${hourFormat.format(end)}`]];
  },
  day(p) {
    const d = new Date(p.created_at);
    const start = new Date(d);
    start.setHours(0, 0, 0, 0);
    return [[-start.getTime(), dayLabel(d)]];
  },
  device(p) {
    const phone = p.device_id && state.team?.get(p.device_id);
    if (phone) return [[phone.name.toLowerCase(), `${phone.name}'s phone`]];
    if (p.device_id) return [["~1", "A phone that was removed from the team"]];
    return [["~2", "Admin page or the older app"]];
  },
  person(p) {
    const ids = [...new Set(p.faces.map((f) => f.person_id).filter((id) => id != null))];
    if (!ids.length) return [["~", "No faces found"]];
    return ids.map((id) => {
      const name = photoPeople.get(id);
      return [name ? `a${name.toLowerCase()}` : `b${String(id).padStart(8, "0")}`, name || `Person ${id} (no name yet)`];
    });
  },
  count(p) {
    const n = new Set(p.faces.map((f) => f.person_id)).size;
    if (n === 0) return [[5, "No faces found"]];
    if (n === 1) return [[1, "Just one person"]];
    if (n === 2) return [[2, "Two people"]];
    if (n <= 5) return [[3, "Small group (3 to 5)"]];
    return [[4, "Big group (6 or more)"]];
  },
  status(p) {
    if (p.pending) return [[1, "Waiting for approval"]];
    if (p.hidden) return [[4, "Hidden"]];
    if (p.starred) return [[2, "Starred"]];
    return [[3, "Shown to guests"]];
  },
  shape(p) {
    const ratio = p.width / p.height;
    if (ratio < 0.9) return [[1, "Upright"]];
    if (ratio > 1.1) return [[2, "Wide"]];
    return [[3, "Square"]];
  },
  starred(p) {
    return p.starred ? [[1, "Starred"]] : [[2, "Not starred"]];
  },
};

function renderPhotoGroups() {
  const by = GROUPINGS[photoGroup.value];
  if (!by) return;
  const groups = new Map(); // heading -> { key, photos }
  for (const photo of state.photos) {
    for (const [key, heading] of by(photo)) {
      if (!groups.has(heading)) groups.set(heading, { key, photos: [] });
      groups.get(heading).photos.push(photo);
    }
  }
  // "Person in the photo" puts the most photographed people first, then by name.
  const sorted = [...groups].sort(([, a], [, b]) => {
    if (photoGroup.value === "person" && (a.key === "~") !== (b.key === "~")) return a.key === "~" ? 1 : -1;
    if (photoGroup.value === "person") return b.photos.length - a.photos.length || String(a.key).localeCompare(String(b.key));
    return a.key < b.key ? -1 : a.key > b.key ? 1 : 0;
  });
  $("photo-groups").replaceChildren(...sorted.map(([heading, { photos }]) => photoGroupSection(heading, photos)));
}

function photoGroupSection(heading, photos) {
  const section = document.createElement("section");
  section.className = "photo-group";
  const head = document.createElement("div");
  head.className = "photo-group-head";
  const title = document.createElement("h3");
  title.textContent = heading;
  const count = document.createElement("p");
  count.className = "muted";
  count.textContent = `${photos.length} photo${photos.length === 1 ? "" : "s"}`;
  const allPicked = () => photos.every((p) => state.selectedPhotos.has(p.id));
  const pick = button(allPicked() ? "Clear these" : "Select these", "text-button", () => {
    const select = !allPicked();
    for (const p of photos) {
      if (select) state.selectedPhotos.add(p.id);
      else state.selectedPhotos.delete(p.id);
    }
    renderPhotoGroups();
    renderBulk();
  });
  head.append(title, count, pick);
  const grid = document.createElement("ul");
  grid.className = "photo-grid";
  grid.append(...photos.map(photoTile));
  section.append(head, grid);
  return section;
}

// ---- team phones -----------------------------------------------------------------------------

async function loadTeamNames() {
  try {
    const team = (await api("/admin/team")).body;
    state.team = new Map(team.map((d) => [d.id, d]));
    return team;
  } catch (err) {
    if (err instanceof SignedOut) throw err;
    state.team = new Map();
    return [];
  }
}

async function loadTeam() {
  await loadConfig();
  $("team-form").elements.whatsapp_number.value = state.config.whatsapp_number || "";
  const team = await loadTeamNames();
  renderTeamCount(team.filter((d) => d.status === "waiting").length);
  $("team-empty").hidden = team.length > 0;
  $("team-list").replaceChildren(...team.map(teamRow));
  if (state.highlightDevice) {
    const row = $("team-list").querySelector(`[data-device="${state.highlightDevice}"]`);
    if (row) {
      row.classList.add("highlight");
      row.scrollIntoView({ block: "center" });
    } else {
      toast("That request isn't here any more: it was declined or removed.", true);
    }
    state.highlightDevice = null;
  }
}

function teamRow(d) {
  const li = document.createElement("li");
  li.className = "row team-row";
  li.dataset.device = d.id;
  li.classList.toggle("waiting", d.status === "waiting");

  const main = document.createElement("div");
  main.className = "row-main";
  const name = document.createElement("strong");
  name.textContent = d.name;
  const contact = document.createElement("p");
  contact.className = "row-meta";
  const code = document.createElement("span");
  code.className = "team-code";
  code.textContent = d.code;
  contact.append(`${d.phone} · code `, code);
  const meta = document.createElement("p");
  meta.className = "row-meta";
  meta.textContent = d.status === "waiting"
    ? `Asked ${when(d.created_at)}. Waiting for you.`
    : `${d.photo_count} photo${d.photo_count === 1 ? "" : "s"} · last upload ${d.last_seen ? when(d.last_seen) : "none yet"}`;
  main.append(name, contact, meta);

  const pill = document.createElement("span");
  pill.className = "pill";
  pill.textContent = d.status === "waiting" ? "Waiting" : "Approved";
  const chat = link("WhatsApp", `https://wa.me/${d.phone.replace(/\D/g, "")}`);
  chat.className = "text-button";

  const actions = d.status === "waiting"
    ? [
        button("Approve", "button button-small", async () => {
          await api(`/admin/team/${d.id}/approve`, { method: "POST" });
          toast(`${d.name} can upload photos now`);
          await loadTeam();
        }),
        button("Decline", "text-button", async () => {
          if (!(await confirmAction(`Decline ${d.name}?`, "Their request and phone number are deleted. They can ask again.", "Decline"))) return;
          await api(`/admin/team/${d.id}`, { method: "DELETE" });
          await loadTeam();
        }),
      ]
    : [
        button("Remove", "text-button", async () => {
          if (!(await confirmAction(`Remove ${d.name}'s phone?`, "It stops uploading straight away and their details are deleted. Their photos stay.", "Remove"))) return;
          await api(`/admin/team/${d.id}`, { method: "DELETE" });
          toast(`Removed ${d.name}`);
          await loadTeam();
        }),
      ];
  li.append(main, pill, chat, ...actions);
  return li;
}

$("team-form").addEventListener("submit", async (e) => {
  e.preventDefault();
  try { await saveConfig({ whatsapp_number: e.target.elements.whatsapp_number.value }, e.target); } catch (err) { failed(err); }
  $("team-form").elements.whatsapp_number.value = state.config.whatsapp_number || "";
});

// ---- upload ---------------------------------------------------------------------------------
// One photo at a time: finding faces is the slow part, and the booth may be uploading too.

let uploading = false;

async function uploadOne(file, eventId) {
  const form = new FormData();
  form.append("file", file, file.name);
  const headers = state.pin ? { "X-Admin-Pin": state.pin } : {};
  const res = await fetch(`/photos${eventId ? `?event=${eventId}` : ""}`, {
    method: "POST",
    headers,
    body: form,
    credentials: "same-origin",
  });
  if (res.status === 401) throw new SignedOut(await errorText(res));
  if (!res.ok) throw new Error(await errorText(res));
  return res.json();
}

async function uploadPhotos(files) {
  files = [...files].filter((f) => f.type.startsWith("image/") || /\.(jpe?g|png|webp|heic)$/i.test(f.name));
  if (!files.length) {
    toast("Those aren't photos", true);
    return;
  }
  if (uploading) {
    toast("Wait for the current upload to finish", true);
    return;
  }
  uploading = true;
  const eventId = state.photoEvent;
  const bar = $("upload-bar");
  const text = $("upload-text");
  $("upload-progress").hidden = false;
  $("upload-button").disabled = true;
  bar.max = files.length;
  bar.value = 0;
  let added = 0;
  let waiting = 0;
  const problems = [];
  try {
    for (const [i, file] of files.entries()) {
      text.textContent = `Uploading ${i + 1} of ${files.length}…`;
      try {
        const photo = await uploadOne(file, eventId);
        added += 1;
        if (photo.pending) waiting += 1;
      } catch (err) {
        if (err instanceof SignedOut) throw err;
        problems.push(`${file.name}: ${err.message}`);
      }
      bar.value = i + 1;
    }
  } catch (err) {
    failed(err);
  } finally {
    uploading = false;
    $("upload-button").disabled = false;
    $("upload-input").value = "";
  }
  text.textContent = `${added} of ${files.length} added`;
  let message = `${added} photo${added === 1 ? "" : "s"} added`;
  if (waiting) message += `, ${waiting} waiting for your approval`;
  if (problems.length) {
    console.warn(problems);
    message += `. ${problems.length} couldn't be added: ${problems.slice(0, 2).join("; ")}${problems.length > 2 ? "…" : ""}`;
  }
  toast(message, problems.length > 0);
  setTimeout(() => { if (!uploading) $("upload-progress").hidden = true; }, 4000);
  loadPhotos(true).catch(failed);
}

$("upload-button").addEventListener("click", () => $("upload-input").click());
$("upload-input").addEventListener("change", (e) => uploadPhotos(e.target.files));
{
  const zone = $("upload-zone");
  const panel = zone.closest(".panel");
  let depth = 0;
  panel.addEventListener("dragenter", (e) => {
    if (!e.dataTransfer?.types.includes("Files")) return;
    depth += 1;
    zone.classList.add("dragging");
  });
  panel.addEventListener("dragleave", () => {
    depth = Math.max(0, depth - 1);
    if (!depth) zone.classList.remove("dragging");
  });
  panel.addEventListener("dragover", (e) => {
    if (e.dataTransfer?.types.includes("Files")) e.preventDefault();
  });
  panel.addEventListener("drop", (e) => {
    if (!e.dataTransfer?.files.length) return;
    e.preventDefault();
    depth = 0;
    zone.classList.remove("dragging");
    uploadPhotos(e.dataTransfer.files);
  });
}
// Leaving mid-upload would stop it.
window.addEventListener("beforeunload", (e) => {
  if (uploading) e.preventDefault();
});
$("approval-toggle").addEventListener("change", async (e) => {
  try {
    await saveConfig({ approval_required: e.target.checked });
    toast(e.target.checked ? "New photos now wait for your approval" : "New photos show straight away");
  } catch (err) {
    e.target.checked = !e.target.checked;
    failed(err);
  }
});

// ---- gallery access ----------------------------------------------------------------------------

function localInput(iso) {
  if (!iso) return "";
  const d = new Date(/[zZ]|[+-]\d\d:?\d\d$/.test(iso) ? iso : `${iso}Z`);
  const pad = (n) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

async function fillAccess() {
  await loadConfig();
  const f = $("access-form").elements;
  const c = state.config;
  f.gallery_open.checked = c.gallery_open;
  f.closed_message.value = c.closed_message;
  f.gallery_pin.value = c.gallery_pin;
  f.gallery_expires_at.value = localInput(c.gallery_expires_at);
  f.downloads_enabled.checked = c.downloads_enabled;
  f.gallery_theme.value = c.gallery_theme;
  f.gallery_layout.value = c.gallery_layout;
  f.guest_naming.checked = c.guest_naming;
  f.favourites_enabled.checked = c.favourites_enabled;
  f.public_url.value = c.public_url || "";
  renderExpiryNote();
}

function renderExpiryNote() {
  const value = $("access-form").elements.gallery_expires_at.value;
  const past = value && new Date(value) <= new Date();
  $("expiry-note").textContent = past
    ? "This time has passed, so guests see an \"expired\" message now."
    : "After this time the gallery and its QR code show an \"expired\" message.";
}
$("access-form").elements.gallery_expires_at.addEventListener("input", renderExpiryNote);
$("clear-expiry").addEventListener("click", () => {
  $("access-form").elements.gallery_expires_at.value = "";
  renderExpiryNote();
});

$("access-form").addEventListener("submit", async (e) => {
  e.preventDefault();
  const f = e.target.elements;
  const expiry = f.gallery_expires_at.value;
  const changes = {
    gallery_open: f.gallery_open.checked,
    closed_message: f.closed_message.value,
    gallery_pin: f.gallery_pin.value,
    downloads_enabled: f.downloads_enabled.checked,
    gallery_theme: f.gallery_theme.value,
    gallery_layout: f.gallery_layout.value,
    guest_naming: f.guest_naming.checked,
    favourites_enabled: f.favourites_enabled.checked,
    public_url: f.public_url.value,
  };
  if (expiry) changes.gallery_expires_at = new Date(expiry).toISOString();
  else changes.clear_expiry = true;
  try { await saveConfig(changes, e.target); } catch (err) { failed(err); }
});

// ---- live screen -------------------------------------------------------------------------------------

async function fillLive() {
  await loadConfig();
  const f = $("live-form").elements;
  const c = state.config;
  f.live_enabled.checked = c.live_enabled;
  f.live_pin.value = c.live_pin;
  f.live_interval.value = c.live_interval;
  f.live_starred_only.checked = c.live_starred_only;
  f.live_theme.value = c.live_theme;
  f.live_theme_mode.value = c.live_theme_mode;
  f.live_theme_minutes.value = String(c.live_theme_minutes);
  if (!f.live_theme_minutes.value) { // a time that isn't in the list (set some other way)
    f.live_theme_minutes.add(new Option(`${c.live_theme_minutes} minutes`, String(c.live_theme_minutes)));
    f.live_theme_minutes.value = String(c.live_theme_minutes);
  }
  f.live_theme_order.value = c.live_theme_order;
  themes.turns = new Set(c.live_theme_set);
  themes.now = null;
  renderThemes();
  showThemeNow().catch(() => {});
  f.live_title.value = c.live_title;
  f.live_message.value = c.live_message;
  f.live_layout.value = c.live_layout;
  f.live_size.value = c.live_size;
  for (const key of ["live_names", "live_motion", "live_counter", "live_countdown"]) f[key].checked = c[key];
  f.live_music.value = c.live_music;
  f.live_music_volume.value = c.live_music_volume;
  for (const box of $("music-songs").querySelectorAll("input")) box.checked = c.live_music_songs.includes(box.value);
  showMusic();
  loadMusic().catch(failed);
  $("live-form").querySelector(".savebar").classList.remove("dirty");
}

// ---- live screen themes: one theme, or several taking turns ---------------------------------

// Three colours for each theme's little picture: backdrop, frame, title.
const THEME_COLOURS = {
  christmas: ["#0e2219", "#e2bd72", "#f3ecdf"], frost: ["#0b2140", "#2fe0b0", "#bfe6ff"],
  starlight: ["#0a1230", "#f5e6b3", "#ffffff"], candycane: ["#fff3f0", "#d42a3c", "#2e9e6b"],
  fireside: ["#2a1408", "#f2b866", "#f7e3c4"], elmeasure: ["#004ea2", "#55ce77", "#ffffff"],
  "elx-snow": ["#0a5ab5", "#aadcff", "#ffffff"], "elx-lights": ["#011d3f", "#55ce77", "#39aaff"],
  "elx-star": ["#011530", "#ffd98a", "#55ce77"], "elx-pine": ["#01305f", "#29a35a", "#ffffff"],
  "elx-baubles": ["#004ea2", "#55ce77", "#39aaff"], "elx-gift": ["#013a7a", "#55ce77", "#6fe08e"],
  "elx-skyline": ["#010f24", "#55ce77", "#ffe2a3"], "elx-circuit": ["#011d3f", "#39aaff", "#55ce77"],
  "elx-white": ["#eaf4ff", "#004ea2", "#29a35a"], "elx-wreath": ["#0059b8", "#29a35a", "#ffffff"],
  "elx-candy": ["#004ea2", "#55ce77", "#ffffff"], "elx-aurora": ["#010b1c", "#55ce77", "#39aaff"],
  gold: ["#121110", "#e6c378", "#f6efe1"], party: ["#1a0b2e", "#ff5fc8", "#19d3e6"],
  bright: ["#fbf7f1", "#e8614a", "#2a2622"], plain: ["#1b2420", "#5d6f63", "#c9bfae"],
};
const themes = { turns: new Set(), now: null }; // the themes that take turns; the one on the screen now

function themeForm() {
  return $("live-form").elements;
}

// The hidden <select name="live_theme"> is the list of themes; the cards are drawn from it.
function themeGroups() {
  return [...themeForm().live_theme.querySelectorAll("optgroup")].map((group) => ({
    label: group.label,
    items: [...group.querySelectorAll("option")].map((o) => {
      const [, name, note] = o.textContent.match(/^(.*?)(?:\s*\((.*)\))?$/);
      return { value: o.value, name, note: note || "" };
    }),
  }));
}

function themeLabel(value) {
  for (const group of themeGroups()) for (const item of group.items) if (item.value === value) return item.name;
  return value;
}

function renderThemes() {
  const f = themeForm();
  const turns = f.live_theme_mode.value === "rotate";
  for (const el of $("live-form").querySelectorAll("[data-theme-mode]")) el.hidden = !turns;
  $("theme-hint").textContent = turns
    ? `Tick the themes that take turns on the screen (${themes.turns.size} ticked).`
    : "Tap the theme you want on the screen.";
  const picker = $("theme-picker");
  picker.replaceChildren();
  for (const group of themeGroups()) {
    const box = document.createElement("div");
    const head = document.createElement("div");
    head.className = "theme-group-head";
    const title = document.createElement("h3");
    title.textContent = group.label;
    head.append(title);
    if (turns) {
      const all = group.items.every((item) => themes.turns.has(item.value));
      const toggle = document.createElement("button");
      toggle.type = "button";
      toggle.className = "text-button";
      toggle.textContent = all ? "Untick all" : "Tick all";
      toggle.addEventListener("click", () => {
        for (const item of group.items) if (all) themes.turns.delete(item.value); else themes.turns.add(item.value);
        themesChanged();
      });
      head.append(toggle);
    }
    const grid = document.createElement("div");
    grid.className = "theme-grid";
    for (const item of group.items) {
      const card = document.createElement("button");
      card.type = "button";
      card.className = "theme-card";
      card.dataset.theme = item.value;
      card.classList.toggle("now", themes.now === item.value);
      card.setAttribute("aria-pressed", String(turns ? themes.turns.has(item.value) : f.live_theme.value === item.value));
      const [a, b, c] = THEME_COLOURS[item.value] || ["#26332e", "#40705f", "#edf1ef"];
      const swatch = document.createElement("span");
      swatch.className = "theme-swatch";
      swatch.style.cssText = `--a:${a};--b:${b};--c:${c}`;
      const name = document.createElement("span");
      name.className = "theme-name";
      name.textContent = item.name;
      const note = document.createElement("span");
      note.className = "theme-note";
      note.textContent = item.note;
      card.append(swatch, name, note);
      card.addEventListener("click", () => {
        if (!turns) f.live_theme.value = item.value;
        else if (themes.turns.has(item.value)) themes.turns.delete(item.value);
        else themes.turns.add(item.value);
        themesChanged();
      });
      grid.append(card);
    }
    box.append(head, grid);
    picker.append(box);
  }
}

function themesChanged() {
  renderThemes();
  $("live-form").querySelector(".savebar").classList.add("dirty");
}

for (const radio of $("live-form").querySelectorAll('[name="live_theme_mode"]')) {
  radio.addEventListener("change", () => {
    // first time on "take turns": start with the group of the theme in use
    if (radio.value === "rotate" && radio.checked && !themes.turns.size) {
      const current = themeForm().live_theme.value;
      const group = themeGroups().find((g) => g.items.some((item) => item.value === current));
      for (const item of group?.items || []) themes.turns.add(item.value);
    }
    renderThemes();
  });
}

// The chosen themes in the order they are listed on the page.
function themeTurns() {
  return themeGroups().flatMap((g) => g.items.map((item) => item.value)).filter((value) => themes.turns.has(value));
}

async function showThemeNow() {
  const live = (await api("/live/config")).body;
  themes.now = live.theme;
  const c = state.config;
  let text = !c.live_enabled ? "The live screen is off." : `On the screen now: ${themeLabel(live.theme)}.`;
  if (c.live_enabled && live.theme_next_in) {
    const minutes = Math.max(1, Math.round(live.theme_next_in / 60));
    text += ` The next theme comes in about ${minutes} minute${minutes === 1 ? "" : "s"}.`;
  }
  $("live-now").textContent = text;
  renderThemes();
}

// "Not saved yet" beside the Save button as soon as something on a settings page changes.
for (const id of ["live-form", "access-form"]) {
  const form = $(id);
  const dirty = () => form.querySelector(".savebar").classList.add("dirty");
  form.addEventListener("input", dirty);
  form.addEventListener("change", dirty);
}

// ---- live screen music ------------------------------------------------------------------------

function musicForm() {
  return $("live-form").elements;
}

function chosenSongs() {
  return [...$("music-songs").querySelectorAll("input:checked")].map((box) => box.value);
}

function showMusic() {
  const f = musicForm();
  const mode = f.live_music.value;
  for (const el of $("live-form").querySelectorAll("[data-music]")) el.hidden = !el.dataset.music.split(" ").includes(mode);
  $("music-volume-out").textContent = `${f.live_music_volume.value}%`;
  if (mode !== "carols") stopPreview();
}

// One checkbox per built-in carol, from carols.js.
$("music-songs").replaceChildren(...(window.Carols?.songs || []).map((song) => {
  const label = document.createElement("label");
  const box = document.createElement("input");
  box.type = "checkbox";
  box.value = song.id;
  label.append(box, song.title);
  return label;
}));

musicForm().live_music.addEventListener("change", showMusic);
musicForm().live_music_volume.addEventListener("input", () => {
  showMusic();
  preview.player?.setVolume(Number(musicForm().live_music_volume.value) / 100);
});

// "Listen here": plays the chosen carols on this computer, to hear them before the party.
const preview = { ctx: null, player: null };
function stopPreview() {
  preview.player?.stop();
  $("music-preview").textContent = "Listen here";
}
$("music-preview").addEventListener("click", () => {
  if (preview.player?.playing) { stopPreview(); return; }
  if (!window.Carols) return;
  preview.ctx ??= new (window.AudioContext || window.webkitAudioContext)();
  preview.ctx.resume();
  if (!preview.player) {
    preview.player = window.Carols.createPlayer(preview.ctx, preview.ctx.destination);
    preview.player.onSong = (song) => { $("music-preview").textContent = `Stop (${song.title})`; };
  }
  preview.player.setVolume(Number(musicForm().live_music_volume.value) / 100);
  preview.player.start(chosenSongs());
});

function megabytes(bytes) {
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

async function loadMusic() {
  const tracks = (await api("/admin/music")).body;
  const list = $("music-list");
  if (!tracks.length) {
    const li = document.createElement("li");
    li.className = "empty";
    li.textContent = "No music files yet.";
    list.replaceChildren(li);
    return;
  }
  list.replaceChildren(...tracks.map((t) => {
    const li = document.createElement("li");
    const title = document.createElement("span");
    title.className = "title";
    title.textContent = t.title;
    title.title = t.name;
    const size = document.createElement("span");
    size.className = "size";
    size.textContent = megabytes(t.size);
    const play = document.createElement("a");
    play.className = "text-button";
    play.href = t.url;
    play.target = "_blank";
    play.rel = "noopener";
    play.textContent = "Play";
    const remove = document.createElement("button");
    remove.type = "button";
    remove.className = "text-button";
    remove.textContent = "Delete";
    remove.addEventListener("click", async () => {
      if (!confirm(`Delete "${t.title}"?`)) return;
      try {
        await api(`/admin/music/${encodeURIComponent(t.name)}`, { method: "DELETE" });
        toast("Music deleted");
        await loadMusic();
      } catch (err) { failed(err); }
    });
    li.append(title, size, play, remove);
    return li;
  }));
}

async function uploadMusic(files) {
  files = [...files];
  if (!files.length) return;
  const progress = $("music-progress");
  $("music-add").disabled = true;
  const problems = [];
  let added = 0;
  try {
    for (const [i, file] of files.entries()) {
      progress.textContent = `Adding ${i + 1} of ${files.length}…`;
      const form = new FormData();
      form.append("file", file, file.name);
      const res = await fetch("/admin/music", {
        method: "POST",
        headers: state.pin ? { "X-Admin-Pin": state.pin } : {},
        body: form,
        credentials: "same-origin",
      });
      if (res.status === 401) throw new SignedOut(await errorText(res));
      if (res.ok) added += 1;
      else problems.push(`${file.name}: ${await errorText(res)}`);
    }
  } catch (err) {
    failed(err);
  } finally {
    $("music-add").disabled = false;
    $("music-input").value = "";
    progress.textContent = "";
  }
  let message = `${added} music file${added === 1 ? "" : "s"} added`;
  if (problems.length) message += `. ${problems.length} couldn't be added: ${problems.slice(0, 2).join("; ")}`;
  toast(message, problems.length > 0);
  await loadMusic().catch(failed);
}

$("music-add").addEventListener("click", () => $("music-input").click());
$("music-input").addEventListener("change", (e) => uploadMusic(e.target.files));

$("live-form").addEventListener("submit", async (e) => {
  e.preventDefault();
  const f = e.target.elements;
  const turns = themeTurns();
  if (f.live_theme_mode.value === "rotate" && turns.length < 2) {
    toast("Tick at least two themes to take turns, or choose \"One theme\".", true);
    return;
  }
  try {
    await saveConfig(
      {
        live_enabled: f.live_enabled.checked,
        live_pin: f.live_pin.value,
        live_interval: Number(f.live_interval.value) || 7,
        live_starred_only: f.live_starred_only.checked,
        live_theme: f.live_theme.value,
        live_theme_mode: f.live_theme_mode.value,
        live_theme_set: turns,
        live_theme_minutes: Number(f.live_theme_minutes.value) || 5,
        live_theme_order: f.live_theme_order.value,
        live_title: f.live_title.value,
        live_message: f.live_message.value,
        live_layout: f.live_layout.value,
        live_size: f.live_size.value,
        live_names: f.live_names.checked,
        live_motion: f.live_motion.checked,
        live_counter: f.live_counter.checked,
        live_countdown: f.live_countdown.checked,
        live_music: f.live_music.value,
        live_music_volume: Number(f.live_music_volume.value),
        live_music_songs: chosenSongs(),
      },
      e.target,
    );
    showThemeNow().catch(() => {});
  } catch (err) { failed(err); }
});

// ---- people ---------------------------------------------------------------------------------------------

async function loadPeople() {
  const params = new URLSearchParams({ include_hidden: "true" });
  if (state.peopleEvent) params.set("event", state.peopleEvent);
  state.people = (await api(`/persons?${params}`)).body;
  state.selectedPeople = state.selectedPeople.filter((id) => state.people.some((p) => p.id === id));
  renderPeople();
  await loadSuggestions();
}

async function loadSuggestions() {
  const all = (await api("/admin/name-suggestions")).body;
  const list = all.filter((s) => !state.peopleEvent || s.event_id === state.peopleEvent);
  $("suggestions-card").hidden = list.length === 0;
  $("suggestions").replaceChildren(
    ...list.map((s) => {
      const li = document.createElement("li");
      li.className = "row suggestion";
      const img = document.createElement("img");
      img.src = s.cover_url;
      img.alt = "";
      img.className = "suggestion-face";
      const text = document.createElement("div");
      text.className = "grow";
      const name = document.createElement("strong");
      name.textContent = s.name;
      const meta = document.createElement("p");
      meta.className = "row-meta";
      meta.textContent = s.current_name ? `Now named ${s.current_name}` : `Person ${s.person_id}, no name yet`;
      text.append(name, meta);
      li.append(
        img,
        text,
        button("Approve", "button button-small", async () => {
          await api(`/admin/name-suggestions/${s.id}/approve`, { method: "POST" });
          toast(`Named ${s.name}`);
          await loadPeople();
        }),
        button("Reject", "text-button", async () => {
          await api(`/admin/name-suggestions/${s.id}`, { method: "DELETE" });
          await loadSuggestions();
        }),
      );
      return li;
    }),
  );
}

function personLabel(p) {
  return p.name || `Person ${p.id}`;
}

// How the People tab is sorted; kept on this computer.
const PEOPLE_SORTS = {
  most: (a, b) => b.photo_count - a.photo_count,
  fewest: (a, b) => a.photo_count - b.photo_count,
  newest: (a, b) => b.latest_photo_id - a.latest_photo_id,
  unnamed: (a, b) => Boolean(a.name) - Boolean(b.name) || b.photo_count - a.photo_count,
  // named people A–Z, then the ones without a name
  name: (a, b) =>
    Boolean(b.name) - Boolean(a.name) ||
    (a.name || "").localeCompare(b.name || "", undefined, { sensitivity: "base", numeric: true }) ||
    b.photo_count - a.photo_count,
};
const peopleSort = $("people-sort");
peopleSort.value = PEOPLE_SORTS[localStorage.getItem("fg:admin:people-sort")] ? localStorage.getItem("fg:admin:people-sort") : "most";
peopleSort.addEventListener("change", () => {
  localStorage.setItem("fg:admin:people-sort", peopleSort.value);
  renderPeople();
});

function renderPeople() {
  const grid = $("people-grid");
  if (!state.people.length) {
    const li = document.createElement("li");
    li.className = "muted";
    li.textContent = "No people in this event yet.";
    grid.replaceChildren(li);
  } else {
    const compare = PEOPLE_SORTS[peopleSort.value] || PEOPLE_SORTS.most;
    const sorted = [...state.people].sort((a, b) => compare(a, b) || a.id - b.id);
    grid.replaceChildren(...sorted.map(personCard));
  }
  renderMerge();
}

function personCard(p) {
  const li = document.createElement("li");
  li.className = `person${state.selectedPeople.includes(p.id) ? " selected" : ""}`;
  const img = document.createElement("img");
  img.src = p.cover_url;
  img.alt = "";
  img.loading = "lazy";
  const pick = document.createElement("input");
  pick.type = "checkbox";
  pick.className = "person-pick";
  pick.checked = state.selectedPeople.includes(p.id);
  pick.setAttribute("aria-label", `Select ${personLabel(p)} to merge`);
  pick.addEventListener("change", () => {
    state.selectedPeople = pick.checked
      ? [...state.selectedPeople, p.id]
      : state.selectedPeople.filter((id) => id !== p.id);
    li.classList.toggle("selected", pick.checked);
    renderMerge();
  });
  const name = document.createElement("input");
  name.type = "text";
  name.value = p.name || "";
  name.placeholder = "Add a name";
  name.maxLength = 80;
  name.setAttribute("aria-label", `Name for person ${p.id}`);
  name.addEventListener("change", async () => {
    try {
      await api(`/persons/${p.id}`, { method: "PATCH", body: { name: name.value.trim() || null } });
      p.name = name.value.trim() || null;
      toast("Saved");
      renderMerge();
    } catch (err) { failed(err); }
  });
  const meta = document.createElement("p");
  meta.className = "row-meta";
  meta.textContent = `${p.photo_count} photo${p.photo_count === 1 ? "" : "s"}`;
  const actions = document.createElement("div");
  actions.className = "person-actions";
  actions.append(
    link("ZIP", `/photos.zip?include_hidden=true&event=${state.peopleEvent}&person=${p.id}`, false),
    link("Gallery", `/?event=${state.peopleEvent}&person=${p.id}`),
    button("Delete", "text-button", async () => {
      const ok = await confirmAction(
        `Delete ${personLabel(p)}?`,
        `All ${p.photo_count} photos they're in are deleted too, including group photos.`,
        "Delete person and photos",
      );
      if (!ok) return;
      await api(`/persons/${p.id}`, { method: "DELETE" });
      toast("Deleted");
      await loadPeople();
    }),
  );
  li.append(img, pick, name, meta, actions);
  return li;
}

function renderMerge() {
  const chosen = state.selectedPeople.map((id) => state.people.find((p) => p.id === id)).filter(Boolean);
  $("merge-bar").hidden = chosen.length < 2;
  if (chosen.length < 2) return;
  $("merge-text").textContent = `Merge ${chosen.length} people into one`;
  const select = $("merge-into");
  const keep = select.value;
  select.replaceChildren(
    ...chosen.map((p) => {
      const o = document.createElement("option");
      o.value = p.id;
      o.textContent = personLabel(p);
      return o;
    }),
  );
  if (chosen.some((p) => String(p.id) === keep)) select.value = keep;
}

$("merge-go").addEventListener("click", async () => {
  const into = Number($("merge-into").value);
  const others = state.selectedPeople.filter((id) => id !== into);
  try {
    for (const id of others) {
      await api(`/persons/${id}/merge`, { method: "POST", body: { into } });
    }
    state.selectedPeople = [];
    toast("Merged");
    await loadPeople();
  } catch (err) { failed(err); }
});
$("merge-clear").addEventListener("click", () => {
  state.selectedPeople = [];
  renderPeople();
});
$("people-event").addEventListener("change", () => {
  state.peopleEvent = Number($("people-event").value);
  state.selectedPeople = [];
  loadPeople().catch(failed);
});

// ---- merge faces ------------------------------------------------------------------------------------------
// Look-alikes: pairs of people whose faces are alike, most alike first. Pick a person:
// everyone else, most like the chosen one first. Both merge with the existing endpoint.

function likeness(score) {
  if (score >= 0.45) return ["Very likely the same", "high"];
  if (score >= 0.35) return ["Likely the same", "mid"];
  if (score >= 0.25) return ["Maybe", "low"];
  return ["Not much alike", "none"];
}

function plural(n, word) {
  return `${n} ${word}${n === 1 ? "" : "s"}`;
}

// Who keeps the photos: the one with a name, else the one with more photos.
function keeperOf(a, b) {
  if (Boolean(a.name) !== Boolean(b.name)) return a.name ? a : b;
  if (a.photo_count !== b.photo_count) return a.photo_count > b.photo_count ? a : b;
  return a.id < b.id ? a : b;
}

function faceImg(src, className) {
  const img = document.createElement("img");
  img.src = src;
  img.alt = "";
  img.loading = "lazy";
  img.className = className;
  return img;
}

async function loadMerge() {
  showMergeMode();
  if (state.mergeMode === "pick") await loadPick();
  else await loadPairs();
}

function showMergeMode() {
  for (const b of $("merge-mode").querySelectorAll("button")) {
    b.setAttribute("aria-pressed", String(b.dataset.mode === state.mergeMode));
  }
  $("merge-suggest").hidden = state.mergeMode !== "suggest";
  $("merge-pick").hidden = state.mergeMode !== "pick";
}

$("merge-mode").addEventListener("click", (e) => {
  const b = e.target.closest("button[data-mode]");
  if (!b || b.dataset.mode === state.mergeMode) return;
  state.mergeMode = b.dataset.mode;
  localStorage.setItem("fg:admin:merge-mode", state.mergeMode);
  loadMerge().catch(failed);
});

$("merge-event").addEventListener("change", () => {
  state.mergeEvent = Number($("merge-event").value);
  state.pickTarget = null;
  state.picked = [];
  loadMerge().catch(failed);
});

$("to-merge").addEventListener("click", (e) => {
  e.preventDefault();
  if (state.peopleEvent) {
    state.mergeEvent = state.peopleEvent;
    $("merge-event").value = String(state.peopleEvent);
  }
  showTab("merge");
});

async function lookAlikes(extra = {}) {
  const params = new URLSearchParams({ event: state.mergeEvent, ...extra });
  return (await api(`/admin/look-alikes?${params}`)).body;
}

async function mergeInto(sourceIds, keeper) {
  for (const id of sourceIds) {
    await api(`/persons/${id}/merge`, { method: "POST", body: { into: keeper.id } });
  }
}

// ---- look-alike pairs

async function loadPairs() {
  const out = await lookAlikes({ limit: 30 });
  state.lookPeople = out.people;
  state.pairs = out.pairs;
  renderPairs();
}

function renderPairs() {
  const list = $("pairs");
  if (!state.pairs.length) {
    const li = document.createElement("li");
    li.className = "pairs-empty";
    const strong = document.createElement("strong");
    strong.textContent = "No look-alikes left";
    const p = document.createElement("p");
    p.className = "muted";
    p.textContent = "Everyone here looks like a different person. To check someone by hand, use Pick a person.";
    li.append(strong, p);
    list.replaceChildren(li);
    return;
  }
  list.replaceChildren(...state.pairs.map(pairCard));
}

function pairSide(p) {
  const side = document.createElement("div");
  side.className = "pair-side";
  const faces = document.createElement("div");
  faces.className = "pair-faces";
  const [first, ...rest] = p.faces;
  faces.append(faceImg(first || p.cover_url, "pair-face-main"));
  if (rest.length) {
    const small = document.createElement("div");
    small.className = "pair-face-more";
    small.append(...rest.map((src) => faceImg(src, "pair-face-small")));
    faces.append(small);
  }
  const name = document.createElement("strong");
  name.className = p.name ? "pair-name" : "pair-name unnamed";
  name.textContent = personLabel(p);
  const meta = document.createElement("a");
  meta.className = "row-meta";
  meta.href = `/?event=${state.mergeEvent}&person=${p.id}`;
  meta.target = "_blank";
  meta.rel = "noopener";
  meta.textContent = plural(p.photo_count, "photo");
  side.append(faces, name, meta);
  return side;
}

function pairCard(pair) {
  const a = state.lookPeople[pair.a];
  const b = state.lookPeople[pair.b];
  const li = document.createElement("li");
  li.className = "pair";
  const [label, level] = likeness(pair.score);
  const middle = document.createElement("div");
  middle.className = "pair-middle";
  const pill = document.createElement("span");
  pill.className = `likeness likeness-${level}`;
  pill.textContent = label;
  middle.append(pill);
  const sides = document.createElement("div");
  sides.className = "pair-sides";
  sides.append(pairSide(a), middle, pairSide(b));

  const actions = document.createElement("div");
  actions.className = "pair-actions";
  const leave = async (work, message) => {
    li.classList.add("busy");
    try {
      await work();
    } catch (err) {
      li.classList.remove("busy");
      throw err;
    }
    toast(message);
    li.classList.add("leaving");
    state.pairs = state.pairs.filter((p) => p !== pair);
    setTimeout(() => li.remove(), 220);
  };
  const merge = (keeper) =>
    leave(async () => {
      await mergeInto([keeper === a ? b.id : a.id], keeper);
      await loadPairs(); // merged faces change who looks like whom
    }, `Merged into ${personLabel(keeper)}`);
  const conflict = a.name && b.name && a.name.toLowerCase() !== b.name.toLowerCase();
  if (conflict) {
    actions.append(
      button(`Same person, keep \u201c${a.name}\u201d`, "button", () => merge(a)),
      button(`Same person, keep \u201c${b.name}\u201d`, "button", () => merge(b)),
    );
  } else {
    const yes = button("Same person, merge", "button", () => merge(keeperOf(a, b)));
    yes.dataset.key = "y";
    actions.append(yes);
  }
  const no = button("Not the same", "button button-ghost", () =>
    leave(async () => {
      await api("/admin/look-alikes/not-same", { method: "POST", body: { a: a.id, b: b.id } });
      if (!state.pairs.length || state.pairs.length < 2) await loadPairs();
    }, "Got it, they're different"),
  );
  no.dataset.key = "n";
  actions.append(no);
  li.append(sides, actions);
  return li;
}

// Y / N act on the first pair, for going through a long list quickly.
document.addEventListener("keydown", (e) => {
  if (state.tab !== "merge" || state.mergeMode !== "suggest") return;
  if (e.ctrlKey || e.metaKey || e.altKey || e.repeat) return;
  if (e.target.closest && e.target.closest("input, select, textarea, dialog")) return;
  const key = e.key.toLowerCase();
  if (key !== "y" && key !== "n") return;
  const first = $("pairs").querySelector(".pair:not(.leaving):not(.busy)");
  const b = first && first.querySelector(`button[data-key="${key}"]`);
  if (b) {
    e.preventDefault();
    b.click();
  }
});

// ---- pick a person

async function loadPick() {
  const params = new URLSearchParams({ include_hidden: "true", event: state.mergeEvent });
  state.people = (await api(`/persons?${params}`)).body;
  if (state.pickTarget && !state.people.some((p) => p.id === state.pickTarget)) state.pickTarget = null;
  renderPickPeople();
  await loadCandidates();
}

function renderPickPeople() {
  const list = $("pick-people");
  if (!state.people.length) {
    const li = document.createElement("li");
    li.className = "muted";
    li.textContent = "No people in this event yet.";
    list.replaceChildren(li);
    return;
  }
  const sorted = [...state.people].sort(PEOPLE_SORTS.name);
  list.replaceChildren(
    ...sorted.map((p) => {
      const li = document.createElement("li");
      const b = document.createElement("button");
      b.type = "button";
      b.className = "face-pick";
      b.setAttribute("aria-pressed", String(p.id === state.pickTarget));
      const name = document.createElement("span");
      name.textContent = personLabel(p);
      b.append(faceImg(p.cover_url, ""), name);
      b.addEventListener("click", () => {
        state.pickTarget = p.id === state.pickTarget ? null : p.id;
        state.picked = [];
        state.candidateCount = 24;
        renderPickPeople();
        loadCandidates()
          .then(() => { if (state.pickTarget) $("pick-panel").scrollIntoView({ behavior: "smooth", block: "start" }); })
          .catch(failed);
      });
      li.append(b);
      return li;
    }),
  );
}

async function loadCandidates() {
  $("pick-panel").hidden = !state.pickTarget;
  if (!state.pickTarget) return;
  const out = await lookAlikes({ person: state.pickTarget, limit: 500 });
  state.lookPeople = out.people;
  state.candidates = out.pairs;
  state.picked = state.picked.filter((id) => out.people[id]);
  renderCandidates();
}

function renderCandidates() {
  const target = state.people.find((p) => p.id === state.pickTarget);
  if (!target) return;
  const head = $("pick-head");
  const faces = document.createElement("div");
  faces.className = "pair-faces";
  faces.append(faceImg(target.cover_url, "pair-face-main"));
  const text = document.createElement("div");
  const h = document.createElement("h2");
  h.textContent = personLabel(target);
  const p = document.createElement("p");
  p.className = "muted";
  p.textContent = `${plural(target.photo_count, "photo")}. Who else is this? Most alike first.`;
  text.append(h, p);
  head.replaceChildren(faces, text);

  const shown = state.candidates.slice(0, state.candidateCount);
  const list = $("candidates");
  if (!shown.length) {
    const li = document.createElement("li");
    li.className = "muted";
    li.textContent = "There's nobody else in this event.";
    list.replaceChildren(li);
  } else {
    list.replaceChildren(
      ...shown.map((pair) => {
        const c = state.lookPeople[pair.b];
        const li = document.createElement("li");
        const label = document.createElement("label");
        label.className = `candidate${state.picked.includes(c.id) ? " selected" : ""}`;
        const tick = document.createElement("input");
        tick.type = "checkbox";
        tick.checked = state.picked.includes(c.id);
        tick.addEventListener("change", () => {
          state.picked = tick.checked ? [...state.picked, c.id] : state.picked.filter((id) => id !== c.id);
          label.classList.toggle("selected", tick.checked);
          renderPickBar();
        });
        const faces = document.createElement("div");
        faces.className = "candidate-faces";
        faces.append(...(c.faces.length ? c.faces.slice(0, 3) : [c.cover_url]).map((src) => faceImg(src, "")));
        const name = document.createElement("strong");
        name.textContent = personLabel(c);
        const [word, level] = likeness(pair.score);
        const meta = document.createElement("span");
        meta.className = "row-meta";
        meta.textContent = plural(c.photo_count, "photo");
        const pill = document.createElement("span");
        pill.className = `likeness likeness-${level}`;
        pill.textContent = word;
        label.append(tick, faces, name, meta, pill);
        li.append(label);
        return li;
      }),
    );
  }
  $("candidates-more").hidden = state.candidates.length <= state.candidateCount;
  renderPickBar();
}

function renderPickBar() {
  const target = state.people.find((p) => p.id === state.pickTarget);
  $("pick-bar").hidden = !target || !state.picked.length;
  if (!target || !state.picked.length) return;
  $("pick-text").textContent = `${plural(state.picked.length, "person")} ticked`;
  $("pick-go").textContent = `Merge into ${personLabel(target)}`;
}

$("candidates-more").addEventListener("click", () => {
  state.candidateCount += 48;
  renderCandidates();
});
$("pick-clear").addEventListener("click", () => {
  state.picked = [];
  renderCandidates();
});
$("pick-go").addEventListener("click", async () => {
  const target = state.people.find((p) => p.id === state.pickTarget);
  if (!target || !state.picked.length) return;
  // A named person merged into an unnamed one would hand over their name: ask first if names differ.
  const names = state.picked.map((id) => state.lookPeople[id]?.name).filter(Boolean);
  const other = names.find((n) => !target.name || n.toLowerCase() !== target.name.toLowerCase());
  if (target.name && other) {
    const ok = await confirmAction(
      `Merge into ${target.name}?`,
      `${other} is named differently. After merging, everyone is called ${target.name}.`,
      "Merge",
    );
    if (!ok) return;
  }
  try {
    const count = state.picked.length;
    await mergeInto(state.picked, target);
    state.picked = [];
    toast(`Merged ${plural(count, "person")} into ${personLabel(target)}`);
    await loadPick();
  } catch (err) { failed(err); }
});

start();
