// Live screen: shows each new photo as soon as it arrives, and in between
// cycles through the latest ones. Hidden photos never show (the server leaves them out).
"use strict";

const RECENT = 30;
const POLL_MS = 4000;
const SHOW_MS = 7000; // each photo in the rotation
const FRESH_MS = 10000; // a photo just taken stays up longer

const imgs = [document.getElementById("shot-a"), document.getElementById("shot-b")];
const waiting = document.getElementById("waiting");
const tag = document.getElementById("tag");
const eventEl = document.getElementById("event");
document.getElementById("url").textContent = location.host;

let recent = []; // newest first
let newestSeen = 0;
let fresh = []; // just-arrived photo ids, oldest first
let current = null;
let front = 0;
let index = -1;
let timer = null;

async function getJson(url) {
  const res = await fetch(url, { cache: "no-store" });
  if (!res.ok) throw new Error(`${res.status} ${url}`);
  return res.json();
}

async function poll() {
  try {
    const [event, photos] = await Promise.all([getJson("/event"), getJson(`/photos?limit=${RECENT}`)]);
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

poll();
setInterval(poll, POLL_MS);
