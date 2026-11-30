// The teaser: speakers drop onto a seamless floor, and a working copy of the widget
// controls them. The speakers are one group, as if every room had been added to the same
// music: one set of play buttons, and a volume pill for each speaker. The widget grows to
// fit them, and with none it goes grey, as the real one does away from home.
//
// scene.js draws the speakers and moves them with real physics. This file is everything
// else: the widget, what the group is doing, and the sound.
//
// The speakers really play, all the same piece as a group does, each at its own volume
// and each heard from the side its speaker is standing on.

import { createListener } from "./beat.js";
import { createStage } from "./scene.js";

// Bach's Goldberg Variations, played by Kimiko Ishizaka for the Open Goldberg Variations
// project, which released the recording into the public domain (CC0). The files are read
// straight from the Internet Archive. To serve copies from this site, put them in a folder
// here and point MUSIC at it.
const MUSIC = "https://archive.org/download/The_Open_Goldberg_Variations-11823/";
// What the widget shows as the source, where the real one says "Spotify" or a station.
const SOURCE = "Bach";
const TRACKS = [
  ["Aria", "Kimiko Ishizaka", "Kimiko_Ishizaka_-_01_-_Aria.mp3"],
  ["Variation 1", "Kimiko Ishizaka", "Kimiko_Ishizaka_-_02_-_Variatio_1_a_1_Clav.mp3"],
  ["Variation 2", "Kimiko Ishizaka", "Kimiko_Ishizaka_-_03_-_Variatio_2_a_1_Clav.mp3"],
  ["Variation 4", "Kimiko Ishizaka", "Kimiko_Ishizaka_-_05_-_Variatio_4_a_1_Clav.mp3"],
  ["Variation 5", "Kimiko Ishizaka", "Kimiko_Ishizaka_-_06_-_Variatio_5_a_1_ovvero_2_Clav.mp3"],
  ["Variation 7", "Kimiko Ishizaka", "Kimiko_Ishizaka_-_08_-_Variatio_7_a_1_ovvero_2_Clav.mp3"],
];

// Rooms arrive in this order, each at its own volume.
const ROOMS = [
  ["Kitchen", 44], ["Living Room", 24], ["Bedroom", 32], ["Office", 28], ["Dining Room", 36], ["Patio", 20],
];

const VOLUME_STEP = 4;
const BOXES = 10;
// The real widget names the track for about 15 seconds after a tap: the title, then the
// artist. Here each gets a few seconds so the whole thing can be seen quickly.
const LINE_SECONDS = 2.6;
// After a volume tap the real widget shows the level as a number for three seconds.
const NUMBER_SECONDS = 2.5;

const sceneEl = document.getElementById("scene");
const widgetEl = document.getElementById("widget");
const readoutEl = document.getElementById("readout");
const soundEl = document.getElementById("sound");
const fewerEl = document.getElementById("fewer");
const moreEl = document.getElementById("more");
const countEl = document.getElementById("count");

/** The rooms in the house right now, in the order they arrived. */
const rooms = [];

/** What the group is doing. Grouped speakers always play the same thing. */
const group = { playing: true, track: 0, line: "", timer: 0 };

// ---------- Drawing

const ICONS = {
  play: "M7 4.5v15l12.5-7.5z",
  pause: "M6.5 4.5h4v15h-4zM13.5 4.5h4v15h-4z",
  back: "M11.5 12 21 5.5v13zM2 12l9.5-6.5v13z",
  forward: "M12.5 12 3 5.5v13zM22 12l-9.5-6.5v13z",
  minus: "M4 10.25h16v3.5H4z",
  plus: "M10.25 4h3.5v6.25H20v3.5h-6.25V20h-3.5v-6.25H4v-3.5h6.25z",
  waveform: "M3 9h2v6H3zM7 5h2v14H7zM11 2h2v20h-2zM15 7h2v10h-2zM19 10h2v4h-2z",
};

const icon = (name) => `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="${ICONS[name]}"/></svg>`;

// The speaker from the app icon. It stands for a quiet room, and for the widget with
// nothing to control.
const SPEAKER = `<svg viewBox="0 0 24 36" aria-hidden="true"><path fill-rule="evenodd" d="M5.8 0h12.4A5.8 5.8 0 0 1 24 5.8v24.4a5.8 5.8 0 0 1-5.8 5.8H5.8A5.8 5.8 0 0 1 0 30.2V5.8A5.8 5.8 0 0 1 5.8 0ZM12 5.2a2.6 2.6 0 1 0 0 5.2 2.6 2.6 0 0 0 0-5.2ZM12 15a8.4 8.4 0 1 0 0 16.8A8.4 8.4 0 0 0 12 15Zm0 4.7a3.7 3.7 0 1 1 0 7.4 3.7 3.7 0 0 1 0-7.4Z"/></svg>`;

// A small speaker whose three waves light up with the volume. It sits beside the number.
const VOLUME_SYMBOL = `<svg viewBox="0 0 24 24" aria-hidden="true">
  <path d="M3 9h3.5L11 5v14l-4.5-4H3z"/>
  <path class="arc a1" d="M14 9.5a3.5 3.5 0 0 1 0 5"/>
  <path class="arc a2" d="M16.5 7a7 7 0 0 1 0 10"/>
  <path class="arc a3" d="M19 4.5a10.5 10.5 0 0 1 0 15"/>
</svg>`;

const REFRESH = `<svg class="refresh" viewBox="0 0 24 24" aria-hidden="true"><path d="M19 5v5h-5M18.4 14a7 7 0 1 1-1.5-7.2L19 10" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/></svg>`;

// The group's play buttons, with the source and, under it, the track when it's named or
// else who is in the group. On the small widget these stack: what's playing on top, the
// buttons spread across below.
const headEl = document.createElement("div");
headEl.className = "head";
headEl.innerHTML = `
  <div class="transport">
    <button type="button" data-action="back" aria-label="Back">${icon("back")}</button>
    <button type="button" class="play" data-action="toggle"></button>
    <button type="button" data-action="forward" aria-label="Forward">${icon("forward")}</button>
  </div>
  <div class="label">
    <div class="title"><span class="state"></span><span class="text"></span></div>
    <div class="sub"></div>
  </div>`;
headEl.addEventListener("click", (event) => {
  const button = event.target.closest("button");
  if (!button) return;
  // Browsers only let sound start from a press, so the first one switches it on.
  startSound();
  act(button.dataset.action);
});
const pillsEl = document.createElement("div");
pillsEl.className = "pills";
widgetEl.append(headEl, pillsEl);

/** A room's part of the widget: a pill with its name, volume down, ten boxes and volume up. */
function makePill(room) {
  const pill = document.createElement("div");
  pill.className = "pill arriving";
  pill.innerHTML = `
    <span class="mark">${SPEAKER}</span>
    <div class="name">${room.name}</div>
    <span class="number" aria-hidden="true">${VOLUME_SYMBOL}<span class="digits"></span></span>
    <button type="button" class="down" data-action="down" aria-label="Volume down, ${room.name}">${icon("minus")}</button>
    <div class="boxes" role="img">${"<span><i></i></span>".repeat(BOXES)}</div>
    <button type="button" class="up" data-action="up" aria-label="Volume up, ${room.name}">${icon("plus")}</button>`;
  pill.addEventListener("click", (event) => {
    const button = event.target.closest("button");
    if (!button) return;
    startSound();
    turn(room, button.dataset.action === "up" ? VOLUME_STEP : -VOLUME_STEP);
  });
  requestAnimationFrame(() => pill.classList.remove("arriving"));
  return pill;
}

// With nothing to control the widget shows the grey speaker, as the real one does away
// from home. Tapping it looks again, which here brings two speakers back.
const awayEl = document.createElement("button");
awayEl.type = "button";
awayEl.className = "away";
awayEl.setAttribute("aria-label", "No speakers. Tap to look again.");
awayEl.innerHTML = SPEAKER + REFRESH;
awayEl.addEventListener("click", () => {
  if (rooms.length) return;
  startSound();
  awayEl.classList.remove("spin");
  void awayEl.offsetWidth; // restart the turn if it's already running
  awayEl.classList.add("spin");
  arrive();
  setTimeout(arrive, 650);
});
widgetEl.append(awayEl);

// ---------- The stage

const stage = createStage(sceneEl, {
  // A room joins the widget the moment its speaker touches down.
  onLand(id) {
    const room = rooms.find((item) => item.id === id);
    if (room) join(room);
  },
  onPoke(id) {
    const room = rooms.find((item) => item.id === id);
    if (room) say(`${room.name} says hello.`);
  },
  // A speaker hit the floor, or another speaker.
  onKnock: (strength, side) => knock(strength, side),
  // One of the small pieces left after a pop has just vanished.
  onTwinkle: (side) => twinkle(side),
});
// Without it the page closes up the floor and the widget works on its own.
if (!stage) document.body.classList.add("flat");

/** Brings the next room into the house. */
function arrive(announce = false) {
  const free = ROOMS.findIndex(([name]) => !rooms.some((room) => room.name === name));
  if (free < 0 || rooms.length >= ROOMS.length) return;
  const [name, volume] = ROOMS[free];
  const room = { id: name.toLowerCase().replace(/\s+/g, "-"), name, volume, announce, pill: null };
  rooms.push(room);
  if (sound.started) wire(room);
  layout();

  if (stage) {
    // The two that open the show are let down gently, so they land on their feet.
    stage.add(room.id, room.name, !announce && rooms.length <= 2);
    stage.set(room.id, { playing: group.playing, level: level(room.volume) });
  } else {
    // Nothing to drop it into: it simply appears in the widget.
    join(room);
  }
}

/** Adds a room that has arrived to the widget. */
function join(room) {
  if (room.pill || !rooms.includes(room)) return;
  room.pill = makePill(room);
  // Pills stay in the order the rooms arrived, whichever lands first.
  const later = rooms.slice(rooms.indexOf(room) + 1).find((item) => item.pill);
  pillsEl.insertBefore(room.pill, later ? later.pill : null);
  render();
  layout();
  if (room.announce) say(`${room.name} joined.`);
}

/** Rooms on their way out: still in the widget until their speaker bursts. */
const departing = new Set();

/** Takes the newest room away again. Its speaker winds up and goes pop, and the room
    drops out of the widget at that moment. */
function leave() {
  const room = rooms.pop();
  if (!room) return;
  clearTimeout(room.numberTimer);
  if (room.pill) departing.add(room);
  const wait = stage ? stage.remove(room.id) : 0;
  layout();
  setTimeout(() => {
    departing.delete(room);
    unwire(room);
    if (room.pill) room.pill.remove();
    if (wait) boom();
    say(rooms.length ? `${room.name} ${wait ? "went pop" : "left"}.` : "Nobody home. Tap the widget to look again.");
    render();
    layout();
  }, wait);
}

/** Sizes the widget to fit the rooms that have landed: the small widget for one, and
    from two up a line for the play buttons and a line for each speaker. */
function layout() {
  const landed = rooms.filter((room) => room.pill).length + departing.size;
  widgetEl.className = `widget ${landed === 0 ? "empty" : landed === 1 ? "small" : "wide"}`;
  widgetEl.style.height = `${landed < 3 ? 170 : 72 + landed * 46}px`;
  awayEl.hidden = landed > 0;
  countEl.textContent = rooms.length === 1 ? "1 speaker" : `${rooms.length} speakers`;
  fewerEl.disabled = rooms.length === 0;
  moreEl.disabled = rooms.length >= ROOMS.length;
  renderHead();
}

function build() {
  fewerEl.addEventListener("click", () => {
    startSound();
    leave();
  });
  moreEl.addEventListener("click", () => {
    startSound();
    arrive(true);
  });
  // The corner button: sound on, sound off. Before anything has been pressed it shows
  // sound as off, which it is.
  soundEl.hidden = false;
  soundEl.addEventListener("click", () => {
    if (sound.started) sound.muted = !sound.muted;
    else startSound();
    tune();
    renderSound();
    say(sound.muted ? "Sound off." : "Sound on.");
  });
  renderSound();
  // Music shouldn't carry on in a tab nobody is looking at.
  document.addEventListener("visibilitychange", tune);
  // A room is heard from the side its speaker has ended up on.
  setInterval(() => {
    if (!stage) return;
    rooms.forEach((room) => {
      if (room.panner) room.panner.pan.value = stage.panOf(room.id) * 0.8;
    });
  }, 150);

  layout();
  // Two speakers to begin with, one after the other.
  setTimeout(arrive, 450);
  setTimeout(arrive, 1250);
}

// ---------- Sound

// Browsers keep a page silent until something on it is pressed. So the page opens with
// the corner button showing sound off, and the first press of any button switches it on.
//
// One player for the whole group, since grouped speakers play the same thing. Where the
// browser has Web Audio, each room taps that player through its own volume and its own
// place between left and right.
const sound = {
  started: false,
  muted: false,
  audio: null,
  /** Web Audio, when the browser has it. The small sounds are made with it. */
  context: null,
  /** The music as Web Audio hears it, when the music's host allows that. */
  source: null,
  /** Tells when a note starts in the music. Only possible when there's a `source`. */
  hear: null,
  /** Whether the speakers are moving to the notes right now. */
  following: false,
  loaded: -1,
};

/** Called on the first press of any button. */
function startSound() {
  if (sound.started) return;
  sound.started = true;
  const AudioContext = window.AudioContext || window.webkitAudioContext;
  if (AudioContext) {
    try {
      sound.context = new AudioContext();
      sound.context.resume();
    } catch {
      sound.context = null;
    }
  }
  makePlayer(Boolean(sound.context));
  keepTime();
  // Start the music inside the press itself; iPhones refuse it a moment later.
  tune();
  renderSound();
}

/** Sets up the group's player. `through` Web Audio needs the music's host to allow it;
    if it doesn't, the player is made again without. */
function makePlayer(through) {
  const audio = new Audio();
  audio.preload = "none";
  sound.audio = audio;
  sound.source = null;
  sound.hear = null;
  sound.loaded = -1;
  if (through) {
    audio.crossOrigin = "anonymous";
    sound.source = sound.context.createMediaElementSource(audio);
    // A second tap on the music, only to listen for its notes.
    const analyser = sound.context.createAnalyser();
    sound.source.connect(analyser);
    sound.hear = createListener(analyser);
  }
  rooms.forEach(wire);

  // A queue moves on by itself when a piece ends.
  audio.addEventListener("ended", () => {
    group.track = (group.track + 1) % TRACKS.length;
    tune();
  });
  audio.addEventListener("error", () => {
    if (sound.audio !== audio) return;
    rooms.forEach(unwire);
    if (through) {
      // The host wouldn't share the file with Web Audio. Play it the plain way instead.
      makePlayer(false);
      tune();
    } else {
      // No music to be had. The demo carries on without it.
      sound.audio = null;
    }
  });
}

/** Gives a room its own tap on the group's sound: its volume, and its side. */
function wire(room) {
  if (!sound.source || room.gain) return;
  const context = sound.context;
  room.gain = context.createGain();
  room.gain.gain.value = 0;
  let tail = room.gain;
  if (context.createStereoPanner) {
    room.panner = context.createStereoPanner();
    room.gain.connect(room.panner);
    tail = room.panner;
  }
  sound.source.connect(room.gain);
  tail.connect(context.destination);
}

function unwire(room) {
  if (room.gain) room.gain.disconnect();
  if (room.panner) room.panner.disconnect();
  room.gain = null;
  room.panner = null;
}

/** Brings the sound in line with what the group is doing: the right piece, playing or
    not, with each room at its volume. */
function tune() {
  const audio = sound.audio;
  if (!audio) return;

  const loudness = (room) => Math.pow(room.volume / 100, 1.5); // closer to how loudness is heard
  if (sound.source) {
    // Several speakers playing the same thing add up, so each gives a little less.
    const share = 1 / Math.sqrt(Math.max(1, rooms.length));
    rooms.forEach((room) => room.gain && room.gain.gain.setTargetAtTime(loudness(room) * share, sound.context.currentTime, 0.04));
  } else {
    // One plain player: the loudest room sets it. iPhones ignore this; there the hardware buttons rule.
    audio.volume = Math.max(0, ...rooms.map(loudness));
  }

  if (sound.loaded !== group.track) {
    sound.loaded = group.track;
    audio.src = MUSIC + TRACKS[group.track][2];
  }

  if (group.playing && rooms.length && !sound.muted && !document.hidden) {
    if (sound.context && sound.context.state === "suspended") sound.context.resume();
    audio.play().catch(() => {});
  } else {
    audio.pause();
  }
}

/** Once a frame: while the music can be heard, each note that starts in it sends the
    speakers' rings out. Otherwise the speakers keep their own time. */
function keepTime() {
  requestAnimationFrame(keepTime);
  if (!stage) return;
  const audio = sound.audio;
  const live = Boolean(sound.hear && audio && !audio.paused && !audio.ended && audio.readyState > 2);
  if (live !== sound.following) {
    sound.following = live;
    stage.follow(live);
  }
  if (!live) return;
  const strength = sound.hear(performance.now());
  if (strength) stage.beat(strength);
}

/** The corner button shows whether the page is making sound. */
function renderSound() {
  const on = sound.started && !sound.muted;
  soundEl.classList.toggle("on", on);
  soundEl.setAttribute("aria-label", on ? "Turn sound off" : "Turn sound on");
}

// The small sounds: a speaker landing, one going pop, and its pieces vanishing. Nothing is
// recorded; each is made as it's needed. They're kept soft, under the music.

/** Where the small sounds go, or nothing while the page is silent. */
function effects() {
  const context = sound.context;
  if (!context || sound.muted || document.hidden) return null;
  if (context.state === "suspended") context.resume();
  return context;
}

/** Joins `node` to the output, placed between left (-1) and right (1). */
function place(context, node, side) {
  if (!context.createStereoPanner) return node.connect(context.destination);
  const panner = context.createStereoPanner();
  panner.pan.value = Math.max(-1, Math.min(1, side)) * 0.8;
  node.connect(panner).connect(context.destination);
}

/** A tone that sets off at `from` Hz, slides to `to`, and dies away over `length` seconds. */
function tone(context, { from, to = from, length, level, side = 0, at = 0, attack = 0.008 }) {
  const start = context.currentTime + at;
  const voice = context.createOscillator();
  const gain = context.createGain();
  voice.frequency.setValueAtTime(from, start);
  if (to !== from) voice.frequency.exponentialRampToValueAtTime(to, start + length * 0.7);
  gain.gain.setValueAtTime(0.0001, start);
  gain.gain.exponentialRampToValueAtTime(level, start + attack);
  gain.gain.exponentialRampToValueAtTime(0.0001, start + length);
  voice.connect(gain);
  place(context, gain, side);
  voice.start(start);
  voice.stop(start + length + 0.02);
}

/** A speaker going pop: a soft, low boom. */
function boom() {
  const context = effects();
  if (context) tone(context, { from: 260, to: 70, length: 0.2, level: 0.3 });
}

let lastKnock = 0;
/** A speaker coming down on the floor, tipping over, or bumping its neighbour: a dull
    knock, as loud as the bump was hard (`strength` from 0 to 1). */
function knock(strength, side) {
  const context = effects();
  const now = performance.now();
  // Two speakers meeting both report it; one knock will do.
  if (!context || now - lastKnock < 45) return;
  lastKnock = now;
  // A hard landing is lower as well as louder.
  const pitch = 170 - 50 * strength + Math.random() * 20;
  tone(context, { from: pitch, to: pitch * 0.5, length: 0.1 + 0.08 * strength, level: 0.03 + 0.15 * strength, side });
  // And a faint tap on top, for the shell.
  tone(context, { from: 620 + Math.random() * 120, length: 0.035, level: 0.015 + 0.04 * strength, side });
}

// The notes the pieces go out on, low to high: G, A, B, D and E, the five that sound
// happy in any order, in the key of the music. Any higher and they sound thin.
const TWINKLES = [392, 440, 493.88, 587.33, 659.26, 783.99, 880, 987.77, 1174.66];
const twinkles = { step: 0, last: 0 };
/** A small piece vanishing: one soft, ringing note. The pieces of one pop take the notes
    in turn, up the ladder and back down, so together they make a run like a music box. */
function twinkle(side) {
  const context = effects();
  if (!context) return;
  const now = performance.now();
  // A new pop starts again from the bottom.
  if (now - twinkles.last > 700) twinkles.step = 0;
  twinkles.last = now;
  const top = TWINKLES.length - 1;
  const place = twinkles.step % (top * 2);
  const pitch = TWINKLES[place <= top ? place : top * 2 - place];
  twinkles.step += 1;
  // Long enough to ring into the next few, so the run blurs into a chord.
  const length = 0.3 + Math.random() * 0.12;
  tone(context, { from: pitch, length, level: 0.013, side, attack: 0.012 });
  // The octave above, much quieter, for a little shine.
  tone(context, { from: pitch * 2, length: length * 0.6, level: 0.003, side, attack: 0.012 });
}

// ---------- Behaviour

/** A press on one of the group's play buttons. Every speaker answers. */
function act(action) {
  const title = () => TRACKS[group.track][0];
  // Each speaker moves a moment after the one before, so the answer runs along the row.
  const everyone = (kind) => rooms.forEach((room, index) => setTimeout(() => stage && stage.hop(room.id, kind), index * 70));

  if (action === "toggle") {
    group.playing = !group.playing;
    if (group.playing) {
      nameTrack();
      say(`Playing ${title()}.`);
    } else {
      hold();
      say("Paused.");
    }
    everyone(group.playing ? "hop" : "settle");
  } else {
    group.track = (group.track + (action === "forward" ? 1 : -1) + TRACKS.length) % TRACKS.length;
    if (group.playing) {
      nameTrack();
      say(action === "forward" ? `Skipped to ${title()}.` : `Back to ${title()}.`);
    } else {
      hold();
      say(`Paused on ${title()}.`);
    }
    // A skip sends the speakers into a twirl, the way the music is going.
    everyone(action);
  }
  render();
}

/** A press on one speaker's volume buttons. Only that speaker changes. */
function turn(room, change) {
  room.volume = Math.max(0, Math.min(100, room.volume + change));
  clearTimeout(room.numberTimer);
  // The level shows as a number for a moment, then leaves the boxes to it.
  room.numbered = true;
  room.numberTimer = setTimeout(() => {
    room.numbered = false;
    render();
  }, NUMBER_SECONDS * 1000);
  say(room.volume === 0 ? `${room.name} is silent.` : `${room.name} volume ${room.volume}.`);
  if (stage && change > 0) stage.hop(room.id, "settle");
  render();
}

/** After play or a skip: the title, then the artist, then nothing. */
function nameTrack() {
  const [title, artist] = TRACKS[group.track];
  clearTimeout(group.timer);
  group.line = title;
  group.timer = setTimeout(() => {
    group.line = artist;
    render();
    group.timer = setTimeout(() => {
      group.line = "";
      render();
    }, LINE_SECONDS * 1000);
  }, LINE_SECONDS * 1000);
}

/** While paused the title stays put, because play will resume that track. */
function hold() {
  clearTimeout(group.timer);
  group.line = TRACKS[group.track][0];
}

/** How many waves a speaker shows: none when silent, up to three when loud. */
const level = (volume) => (volume === 0 ? 0 : volume <= 33 ? 1 : volume <= 66 ? 2 : 3);

/** The play buttons and the lines beside them. */
function renderHead() {
  const play = headEl.querySelector(".play");
  play.innerHTML = icon(group.playing ? "pause" : "play");
  play.setAttribute("aria-label", group.playing ? "Pause" : "Play");

  const landed = [...rooms.filter((room) => room.pill), ...departing];
  const names = landed.length === 2 ? `${landed[0].name} + ${landed[1].name}` : `${landed.length} rooms`;
  headEl.querySelector(".state").innerHTML = group.playing ? icon("waveform") : SPEAKER;
  headEl.querySelector(".label").classList.toggle("quiet", !group.playing);
  // The small widget has one line: the track when it's named, else the source. Wider, the
  // source stays and the track or the rooms go under it.
  headEl.querySelector(".text").textContent = landed.length === 1 ? group.line || SOURCE : SOURCE;
  headEl.querySelector(".sub").textContent = group.line || names;
}

function render() {
  renderHead();
  tune();

  for (const room of rooms) {
    if (stage) stage.set(room.id, { playing: group.playing, level: level(room.volume) });
    if (!room.pill) continue;

    // Ten boxes; the one the level falls in is part full, so every tap shows.
    const boxes = room.pill.querySelector(".boxes");
    boxes.setAttribute("aria-label", `Volume ${room.volume}, ${room.name}`);
    boxes.querySelectorAll("i").forEach((fill, index) => {
      const full = Math.max(0, Math.min(1, (room.volume / 100) * BOXES - index));
      fill.style.width = `${Math.round(full * 100)}%`;
    });

    const number = room.pill.querySelector(".number");
    number.classList.toggle("shown", Boolean(room.numbered));
    number.dataset.level = level(room.volume);
    number.querySelector(".digits").textContent = room.volume;
    room.pill.classList.toggle("numbered", Boolean(room.numbered));
  }
}

function say(text) {
  readoutEl.textContent = text;
}

build();
