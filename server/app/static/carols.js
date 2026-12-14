// Christmas carols played in the browser: a soft music box with bass, chords and (for
// Jingle Bells) sleigh bells, made with the Web Audio API. No music files, nothing to license:
// the tunes are traditional and long out of copyright, and the sound is made here.
// Used by the live screen (background music) and the admin page (to listen first).
"use strict";

(() => {
  const NOTE = { C: 0, D: 2, E: 4, F: 5, G: 7, A: 9, B: 11 };
  function midi(name) {
    const m = /^([A-G])(#|b)?(\d)$/.exec(name);
    return 12 * (Number(m[3]) + 1) + NOTE[m[1]] + (m[2] === "#" ? 1 : m[2] === "b" ? -1 : 0);
  }
  // Chord notes, in semitones above C.
  const CHORDS = {
    C: [0, 4, 7], F: [5, 9, 12], G: [7, 11, 14], G7: [7, 11, 14, 17], D: [2, 6, 9], D7: [2, 6, 9, 12],
    Am: [9, 12, 16], E7: [4, 8, 11, 14],
  };

  // Each song: tempo (beats a minute), beats in a bar, a pickup before the first bar, how far
  // to lift the tune (12 = an octave, so the music box sparkles), the sound, and its parts:
  // [tune as "note:beats" ("r" is a rest), chords one per bar].
  const JINGLE_CHORUS = "E4:1 E4:1 E4:2 E4:1 E4:1 E4:2 E4:1 G4:1 C4:1.5 D4:.5 E4:4";
  const DECK_LINE = "G4:1.5 F4:.5 E4:1 D4:1 C4:1 D4:1 E4:1 C4:1 D4:.5 E4:.5 F4:.5 D4:.5 E4:1.5 D4:.5 C4:1 B3:1 C4:2";
  const SONGS = [
    {
      id: "jingle", title: "Jingle Bells", bpm: 132, bar: 4, pickup: 0, lift: 12, voice: "box", bells: true,
      parts: [
        ["G3:1 E4:1 D4:1 C4:1 G3:3 G3:.5 G3:.5 G3:1 E4:1 D4:1 C4:1 A3:4 A3:1 F4:1 E4:1 D4:1 B3:4 G4:1 G4:1 F4:1 D4:1 E4:4 " +
          "G3:1 E4:1 D4:1 C4:1 G3:4 G3:1 E4:1 D4:1 C4:1 A3:3 A3:1 A3:1 F4:1 E4:1 D4:1 G4:1 G4:1 G4:1 G4:1 A4:1 G4:1 F4:1 D4:1 C4:2 G4:2",
          "C C C Am F G G7 C C C C Am F G G7 C"],
        [`${JINGLE_CHORUS} F4:1 F4:1 F4:1.5 F4:.5 F4:1 E4:1 E4:1 E4:.5 E4:.5 E4:1 D4:1 D4:1 E4:1 D4:2 G4:2`, "C C C C F C D7 G7"],
        [`${JINGLE_CHORUS} F4:1 F4:1 F4:1 F4:1 F4:1 E4:1 E4:1 E4:.5 E4:.5 G4:1 G4:1 F4:1 D4:1 C4:4`, "C C C C F C G7 C"],
      ],
    },
    {
      id: "deck", title: "Deck the Halls", bpm: 116, bar: 4, pickup: 0, lift: 12, voice: "box",
      parts: [
        [DECK_LINE, "C C G7 C"],
        [DECK_LINE, "C C G7 C"],
        ["D4:1.5 E4:.5 F4:1 D4:1 E4:1.5 F4:.5 G4:1 D4:1 E4:.5 F#4:.5 G4:1 A4:.5 B4:.5 C5:1 B4:1 A4:1 G4:2", "G7 C G G"],
        ["G4:1.5 F4:.5 E4:1 D4:1 C4:1 D4:1 E4:1 C4:1 A4:.5 A4:.5 A4:.5 A4:.5 G4:1.5 F4:.5 E4:1 D4:1 C4:2", "C C F C"],
      ],
    },
    {
      id: "wish", title: "We Wish You a Merry Christmas", bpm: 150, bar: 3, pickup: 1, lift: 0, voice: "box",
      parts: [
        ["G4:1 C5:1 C5:.5 D5:.5 C5:.5 B4:.5 A4:1 A4:1 A4:1 D5:1 D5:.5 E5:.5 D5:.5 C5:.5 B4:1 G4:1 G4:1 " +
          "E5:1 E5:.5 F5:.5 E5:.5 D5:.5 C5:1 A4:1 G4:.5 G4:.5 A4:1 D5:1 B4:1 C5:2 G4:1 " +
          "C5:1 C5:1 C5:1 B4:2 B4:1 C5:1 B4:1 A4:1 G4:2 D5:1 E5:1 D5:1 C5:1 G5:1 G4:1 G4:.5 G4:.5 A4:1 D5:1 B4:1 C5:3",
          "C F D7 G E7 Am G C C G Am G C C G C"],
      ],
    },
    {
      // Counted in eighth notes (6 to a bar), slow and calm, with bells.
      id: "silent", title: "Silent Night", bpm: 132, bar: 6, pickup: 0, lift: 12, voice: "bell",
      parts: [
        ["G4:3 A4:1 G4:2 E4:6 G4:3 A4:1 G4:2 E4:6 D5:4 D5:2 B4:6 C5:4 C5:2 G4:6 " +
          "A4:4 A4:2 C5:3 B4:1 A4:2 G4:3 A4:1 G4:2 E4:6 A4:4 A4:2 C5:3 B4:1 A4:2 G4:3 A4:1 G4:2 E4:6 " +
          "D5:4 D5:2 F5:3 D5:1 B4:2 C5:6 E5:6 C5:2 G4:2 E4:2 G4:3 F4:1 D4:2 C4:12",
          "C C C C G7 G7 C C F F C C F F C C G7 G7 C C C G7 C C"],
      ],
    },
  ];

  // Turns a song into timed notes (in beats) and its length.
  function score(song) {
    const tune = [];
    const chords = [];
    let t = 0;
    for (const [notes, harmony] of song.parts) {
      const start = t;
      for (const token of notes.trim().split(/\s+/)) {
        const [name, beats] = token.split(":");
        const d = Number(beats);
        if (name !== "r") tune.push({ t, d, m: midi(name) + song.lift });
        t += d;
      }
      // Chords start after the pickup of the first part.
      let c = start + (start === 0 ? song.pickup : 0);
      for (const name of harmony.trim().split(/\s+/)) {
        chords.push({ t: c, d: song.bar, notes: CHORDS[name] });
        c += song.bar;
      }
    }
    return { tune, chords, beats: t };
  }

  const hz = (m) => 440 * 2 ** ((m - 69) / 12);

  function makeReverb(ctx) {
    const seconds = 2.8;
    const length = Math.floor(ctx.sampleRate * seconds);
    const impulse = ctx.createBuffer(2, length, ctx.sampleRate);
    for (let ch = 0; ch < 2; ch++) {
      const data = impulse.getChannelData(ch);
      for (let i = 0; i < length; i++) data[i] = (Math.random() * 2 - 1) * (1 - i / length) ** 3;
    }
    const node = ctx.createConvolver();
    node.buffer = impulse;
    return node;
  }

  function noiseBuffer(ctx) {
    const buffer = ctx.createBuffer(1, ctx.sampleRate * 0.3, ctx.sampleRate);
    const data = buffer.getChannelData(0);
    for (let i = 0; i < data.length; i++) data[i] = Math.random() * 2 - 1;
    return buffer;
  }

  // A player of the songs whose ids are given (all when empty), one after another, forever.
  function createPlayer(ctx, destination) {
    const master = ctx.createGain();
    master.gain.value = 0;
    const comp = ctx.createDynamicsCompressor();
    comp.threshold.value = -18;
    comp.ratio.value = 3;
    const dry = ctx.createGain();
    const wet = ctx.createGain();
    wet.gain.value = 0.32;
    const reverb = makeReverb(ctx);
    dry.connect(comp);
    wet.connect(reverb).connect(comp);
    comp.connect(master).connect(destination);
    const noise = noiseBuffer(ctx);

    let volume = 0.6;
    let order = [];
    let songIndex = -1;
    let queue = []; // notes still to schedule: { at (seconds), play() }
    let songEnds = 0;
    let ticker = null;
    let onSong = () => {};

    function send(node, reverbAmount = 1) {
      node.connect(dry);
      if (reverbAmount) {
        const g = ctx.createGain();
        g.gain.value = reverbAmount;
        node.connect(g).connect(wet);
      }
    }

    function tone(type, freq, at, gain, attack, decay, end = at + decay) {
      const osc = ctx.createOscillator();
      const env = ctx.createGain();
      osc.type = type;
      osc.frequency.value = freq;
      env.gain.setValueAtTime(0, at);
      env.gain.linearRampToValueAtTime(gain, at + attack);
      env.gain.setTargetAtTime(0, at + attack, decay / 4);
      osc.connect(env);
      osc.start(at);
      osc.stop(end + decay);
      return env;
    }

    function musicBox(m, at, length) {
      const f = hz(m);
      const ring = Math.min(2.2, Math.max(0.9, length * 0.9 + 0.6)) * (m < 72 ? 1.3 : 1);
      const out = ctx.createGain();
      out.gain.value = 0.16;
      tone("sine", f, at, 1, 0.004, ring).connect(out);
      tone("sine", f * 2, at, 0.32, 0.003, ring * 0.6).connect(out);
      tone("sine", f * 3.01, at, 0.1, 0.002, ring * 0.35).connect(out);
      tone("sine", f * 5.43, at, 0.05, 0.001, 0.25).connect(out);
      send(out, 0.9);
    }

    function bell(m, at, length) {
      const f = hz(m);
      const ring = Math.max(2.2, length * 1.1);
      const out = ctx.createGain();
      out.gain.value = 0.13;
      tone("sine", f, at, 1, 0.006, ring).connect(out);
      tone("sine", f * 2.76, at, 0.22, 0.004, ring * 0.45).connect(out);
      tone("sine", f * 5.4, at, 0.08, 0.002, ring * 0.2).connect(out);
      tone("sine", f * 0.5, at, 0.18, 0.02, ring * 0.8).connect(out);
      send(out, 1.2);
    }

    function bass(root, at, length) {
      const out = ctx.createGain();
      out.gain.value = 0.2;
      const lp = ctx.createBiquadFilter();
      lp.type = "lowpass";
      lp.frequency.value = 520;
      tone("triangle", hz(36 + root), at, 1, 0.02, Math.min(1.6, length * 0.8)).connect(lp).connect(out);
      send(out, 0.4);
    }

    function pad(notes, at, length) {
      const out = ctx.createGain();
      out.gain.setValueAtTime(0, at);
      out.gain.linearRampToValueAtTime(0.035, at + 0.35);
      out.gain.setValueAtTime(0.035, at + Math.max(0.4, length - 0.3));
      out.gain.linearRampToValueAtTime(0, at + length + 0.4);
      const lp = ctx.createBiquadFilter();
      lp.type = "lowpass";
      lp.frequency.value = 1100;
      for (const n of notes) {
        for (const detune of [-6, 6]) {
          const osc = ctx.createOscillator();
          osc.type = "triangle";
          osc.frequency.value = hz(55 + ((n + 5) % 12));
          osc.detune.value = detune;
          osc.connect(lp);
          osc.start(at);
          osc.stop(at + length + 0.5);
        }
      }
      lp.connect(out);
      send(out, 1);
    }

    function sleigh(at, accent) {
      const src = ctx.createBufferSource();
      src.buffer = noise;
      const hp = ctx.createBiquadFilter();
      hp.type = "highpass";
      hp.frequency.value = 7000;
      const env = ctx.createGain();
      env.gain.setValueAtTime(accent ? 0.07 : 0.04, at);
      env.gain.exponentialRampToValueAtTime(0.0005, at + 0.16);
      src.connect(hp).connect(env);
      src.start(at);
      src.stop(at + 0.2);
      send(env, 0.3);
    }

    function queueSong(song, at) {
      const s = score(song);
      const sec = 60 / song.bpm;
      const voice = song.voice === "bell" ? bell : musicBox;
      const items = [];
      for (const n of s.tune) items.push({ at: at + n.t * sec, play: (when) => voice(n.m, when, n.d * sec) });
      for (const c of s.chords) {
        items.push({ at: at + c.t * sec, play: (when) => { bass(c.notes[0], when, c.d * sec); pad(c.notes, when, c.d * sec); } });
      }
      if (song.bells) {
        for (let b = 0; b < s.beats; b++) items.push({ at: at + b * sec, play: (when) => sleigh(when, b % 2 === 0) });
      }
      items.sort((a, b) => a.at - b.at);
      queue.push(...items);
      songEnds = at + s.beats * sec + 1.5;
      onSong(song);
    }

    function nextSong(at) {
      if (!order.length) return;
      songIndex = (songIndex + 1) % order.length;
      queueSong(order[songIndex], at);
    }

    // Schedules a little ahead, so a busy page or a slow timer doesn't make the music stumble.
    function tick() {
      const now = ctx.currentTime;
      const horizon = now + 1.2;
      while (queue.length && queue[0].at < horizon) {
        const item = queue.shift();
        if (item.at >= now - 0.05) item.play(Math.max(item.at, now));
      }
      if (!queue.length && now > songEnds - 1.2) nextSong(Math.max(now + 0.1, songEnds + 2));
    }

    function level() {
      return volume * volume * 1.6;
    }

    return {
      start(ids = []) {
        const wanted = SONGS.filter((s) => !ids.length || ids.includes(s.id));
        order = wanted.length ? wanted : SONGS.slice();
        songIndex = Math.floor(Math.random() * order.length) - 1;
        queue = [];
        songEnds = 0;
        master.gain.cancelScheduledValues(ctx.currentTime);
        master.gain.setTargetAtTime(level(), ctx.currentTime, 0.4);
        nextSong(ctx.currentTime + 0.3);
        clearInterval(ticker);
        ticker = setInterval(tick, 100);
        tick();
      },
      stop() {
        clearInterval(ticker);
        ticker = null;
        queue = [];
        master.gain.cancelScheduledValues(ctx.currentTime);
        master.gain.setTargetAtTime(0, ctx.currentTime, 0.3);
      },
      setVolume(v) {
        volume = Math.max(0, Math.min(1, v));
        if (ticker) master.gain.setTargetAtTime(level(), ctx.currentTime, 0.3);
      },
      get playing() { return ticker !== null; },
      set onSong(fn) { onSong = fn; },
      dispose() {
        this.stop();
        setTimeout(() => master.disconnect(), 1500);
      },
    };
  }

  window.Carols = { songs: SONGS.map((s) => ({ id: s.id, title: s.title })), createPlayer, score };
})();
