// The teaser: speakers drop onto a seamless floor, and a working copy of the widget
// controls them. Add speakers and the widget grows the way the real one does: small for
// one, medium for two, large for more. Take them all away and it goes grey, as it does
// away from home.
//
// scene.js draws the speakers and moves them with real physics. This file is everything
// else: the widget, what each room is doing, and the sound.
//
// The speakers really play. Each has its own player, so rooms can play different pieces at
// different volumes, each heard from the side its speaker is standing on.

import { createStage } from "./scene.js";

// Bach's Goldberg Variations, played by Kimiko Ishizaka for the Open Goldberg Variations
// project, which released the recording into the public domain (CC0). The files are read
// straight from the Internet Archive. To serve copies from this site, put them in a folder
// here and point MUSIC at it.
const MUSIC = "https://archive.org/download/The_Open_Goldberg_Variations-11823/";
const TRACKS = [
  ["Bach: Aria", "Kimiko Ishizaka", "Kimiko_Ishizaka_-_01_-_Aria.mp3"],
  ["Bach: Variation 1", "Kimiko Ishizaka", "Kimiko_Ishizaka_-_02_-_Variatio_1_a_1_Clav.mp3"],
  ["Bach: Variation 2", "Kimiko Ishizaka", "Kimiko_Ishizaka_-_03_-_Variatio_2_a_1_Clav.mp3"],
  ["Bach: Variation 4", "Kimiko Ishizaka", "Kimiko_Ishizaka_-_05_-_Variatio_4_a_1_Clav.mp3"],
  ["Bach: Variation 5", "Kimiko Ishizaka", "Kimiko_Ishizaka_-_06_-_Variatio_5_a_1_ovvero_2_Clav.mp3"],
  ["Bach: Variation 7", "Kimiko Ishizaka", "Kimiko_Ishizaka_-_08_-_Variatio_7_a_1_ovvero_2_Clav.mp3"],
];

// Rooms arrive in this order, each at its own volume. Six is as many as a large widget shows.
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
const muteEl = document.getElementById("mute");
const fewerEl = document.getElementById("fewer");
const moreEl = document.getElementById("more");
const countEl = document.getElementById("count");

/** The rooms in the house right now, in the order they arrived. */
const rooms = [];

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

/** A room's part of the widget: its play buttons, and a pill with its name and volume. */
function makeRow(room) {
  const row = document.createElement("div");
  row.className = "row arriving";
  row.innerHTML = `
    <div class="label"><span class="state"></span><span class="text"></span></div>
    <div class="transport">
      <button type="button" data-action="back" aria-label="Back, ${room.name}">${icon("back")}</button>
      <button type="button" class="play" data-action="toggle"></button>
      <button type="button" data-action="forward" aria-label="Forward, ${room.name}">${icon("forward")}</button>
    </div>
    <div class="pill">
      <div class="who">
        <div class="name">${room.name}</div>
        <div class="line"></div>
      </div>
      <span class="number" aria-hidden="true">${VOLUME_SYMBOL}<span class="digits"></span></span>
      <button type="button" class="down" data-action="down" aria-label="Volume down, ${room.name}">${icon("minus")}</button>
      <div class="boxes" role="img">${"<span><i></i></span>".repeat(BOXES)}</div>
      <button type="button" class="up" data-action="up" aria-label="Volume up, ${room.name}">${icon("plus")}</button>
    </div>`;
  row.addEventListener("click", (event) => {
    const button = event.target.closest("button");
    if (!button) return;
    // Browsers only let sound start from a press, so the first one switches it on.
    startSound();
    act(room, button.dataset.action);
  });
  requestAnimationFrame(() => row.classList.remove("arriving"));
  return row;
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
    if (!room || room.row) return;
    room.row = makeRow(room);
    // Rows stay in the order the rooms arrived, whichever lands first.
    const later = rooms.slice(rooms.indexOf(room) + 1).find((item) => item.row);
    widgetEl.insertBefore(room.row, later ? later.row : null);
    render(room);
    layout();
    if (room.announce) say(`${room.name} joined.`);
  },
  onPoke(id) {
    const room = rooms.find((item) => item.id === id);
    if (room) say(`${room.name} says hello.`);
  },
});
// Without it the page closes up the floor and the widget works on its own.
if (!stage) document.body.classList.add("flat");

/** Brings the next room into the house. */
function arrive(announce = false) {
  const free = ROOMS.findIndex(([name]) => !rooms.some((room) => room.name === name));
  if (free < 0 || rooms.length >= ROOMS.length) return;
  const [name, volume] = ROOMS[free];
  const room = {
    id: name.toLowerCase().replace(/\s+/g, "-"),
    name,
    volume,
    // The first room in arrives already playing. The rest wait to be asked.
    playing: rooms.length === 0,
    track: free % TRACKS.length,
    line: "",
    announce,
    row: null,
  };
  // A paused room names what it will resume, as the real widget does.
  if (!room.playing) room.line = TRACKS[room.track][0];
  rooms.push(room);
  if (sound.started) makePlayer(room, Boolean(sound.context));
  layout();

  if (stage) {
    // The two that open the show are let down gently, so they land on their feet.
    stage.add(room.id, room.name, !announce && rooms.length <= 2);
    stage.set(room.id, { playing: room.playing, level: level(room.volume) });
  } else {
    // Nothing to drop it into: it simply appears in the widget.
    room.row = makeRow(room);
    widgetEl.append(room.row);
    render(room);
    layout();
    if (announce) say(`${room.name} joined.`);
  }
}

/** Takes the newest room away again. */
function leave() {
  const room = rooms.pop();
  if (!room) return;
  clearTimeout(room.timer);
  clearTimeout(room.numberTimer);
  if (room.audio) {
    room.audio.pause();
    room.audio.removeAttribute("src");
    room.audio = null;
  }
  if (room.row) room.row.remove();
  if (stage) stage.remove(room.id);
  say(rooms.length ? `${room.name} left.` : "Nobody home. Tap the widget to look again.");
  layout();
  renderMute();
}

/** Sizes the widget for the rooms that have landed, the way the real ones come: small for
    one room, medium for two, large for more. */
function layout() {
  const landed = rooms.filter((room) => room.row).length;
  widgetEl.className = `widget ${landed === 0 ? "empty" : landed === 1 ? "small" : landed === 2 ? "medium" : "large"}`;
  awayEl.hidden = landed > 0;
  countEl.textContent = rooms.length === 1 ? "1 speaker" : `${rooms.length} speakers`;
  fewerEl.disabled = rooms.length === 0;
  moreEl.disabled = rooms.length >= ROOMS.length;
  // The small widget's top line changes with the number of rooms.
  rooms.forEach((room) => room.row && renderLabel(room));
}

function build() {
  fewerEl.addEventListener("click", leave);
  moreEl.addEventListener("click", () => arrive(true));
  muteEl.addEventListener("click", () => {
    sound.muted = !sound.muted;
    rooms.forEach(tune);
    renderMute();
  });
  // Music shouldn't carry on in a tab nobody is looking at.
  document.addEventListener("visibilitychange", () => rooms.forEach(tune));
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

const sound = {
  started: false,
  muted: false,
  /** Shared Web Audio context, when the browser has one. It gives each room its own
      volume and side; without it the rooms still play, through plain audio elements. */
  context: null,
};

/** Called on the first press of any of the widget's buttons. */
function startSound() {
  if (sound.started) return;
  sound.started = true;
  const AudioContext = window.AudioContext || window.webkitAudioContext;
  if (AudioContext) {
    try {
      sound.context = new AudioContext();
    } catch {
      sound.context = null;
    }
  }
  rooms.forEach((room) => makePlayer(room, Boolean(sound.context)));
}

/** Gives a room its player. `wired` routes it through Web Audio for volume and panning,
    which needs the music's host to allow it; if it doesn't, the room falls back to a
    plain player. */
function makePlayer(room, wired) {
  const audio = new Audio();
  audio.preload = "none";
  room.audio = audio;
  room.gain = null;
  room.panner = null;
  room.loaded = -1;

  if (wired) {
    audio.crossOrigin = "anonymous";
    const context = sound.context;
    const gain = context.createGain();
    let tail = gain;
    if (context.createStereoPanner) {
      room.panner = context.createStereoPanner();
      gain.connect(room.panner);
      tail = room.panner;
    }
    context.createMediaElementSource(audio).connect(gain);
    tail.connect(context.destination);
    room.gain = gain;
  }

  audio.addEventListener("playing", () => {
    room.audible = true;
    renderMute();
  });
  // A queue moves on by itself when a piece ends.
  audio.addEventListener("ended", () => {
    room.track = (room.track + 1) % TRACKS.length;
    tune(room);
  });
  audio.addEventListener("error", () => {
    if (room.audio !== audio) return;
    if (wired) {
      // The host wouldn't share the file with Web Audio. Play it the plain way instead.
      makePlayer(room, false);
      tune(room);
    } else {
      // No music to be had. The demo carries on silently.
      room.audio = null;
      room.audible = false;
      renderMute();
    }
  });
}

/** Brings a room's player in line with its state: the right piece, playing or not, at
    its volume. */
function tune(room) {
  const audio = room.audio;
  if (!audio) return;

  const loudness = Math.pow(room.volume / 100, 1.5); // closer to how loudness is heard
  if (room.gain) {
    room.gain.gain.setTargetAtTime(loudness, sound.context.currentTime, 0.04);
  } else {
    audio.volume = loudness; // iPhones ignore this; there the hardware buttons rule
  }

  if (room.loaded !== room.track) {
    room.loaded = room.track;
    audio.src = MUSIC + TRACKS[room.track][2];
  }

  if (room.playing && !sound.muted && !document.hidden) {
    if (sound.context && sound.context.state === "suspended") sound.context.resume();
    audio.play().catch(() => {});
  } else {
    audio.pause();
  }
}

/** The mute button appears once there is something to mute. */
function renderMute() {
  const audible = rooms.some((room) => room.audio && room.audible);
  muteEl.classList.toggle("idle", !audible);
  muteEl.textContent = sound.muted ? "Unmute" : "Mute";
  muteEl.setAttribute("aria-pressed", String(sound.muted));
}

// ---------- Behaviour

function act(room, action) {
  const [title] = TRACKS[room.track];
  switch (action) {
    case "toggle":
      room.playing = !room.playing;
      if (room.playing) {
        nameTrack(room);
        say(`${room.name} is playing ${title}.`);
      } else {
        hold(room, title);
        say(`${room.name} is paused.`);
      }
      if (stage) stage.hop(room.id, room.playing ? "hop" : "settle");
      break;

    case "forward":
    case "back": {
      const step = action === "forward" ? 1 : -1;
      room.track = (room.track + step + TRACKS.length) % TRACKS.length;
      const next = TRACKS[room.track][0];
      if (room.playing) {
        nameTrack(room);
        say(action === "forward" ? `${room.name} skipped to ${next}.` : `${room.name} went back to ${next}.`);
      } else {
        hold(room, next);
        say(`${room.name} is paused on ${next}.`);
      }
      // A skip sends the speaker into a twirl, the way the music is going.
      if (stage) stage.hop(room.id, action);
      break;
    }

    case "up":
    case "down":
      room.volume = Math.max(0, Math.min(100, room.volume + (action === "up" ? VOLUME_STEP : -VOLUME_STEP)));
      showNumber(room);
      say(room.volume === 0 ? `${room.name} is silent.` : `${room.name} volume ${room.volume}.`);
      if (stage && action === "up") stage.hop(room.id, "settle");
      break;
  }
  render(room);
}

/** After play or a skip: the title, then the artist, then nothing. */
function nameTrack(room) {
  const [title, artist] = TRACKS[room.track];
  clearTimeout(room.timer);
  room.line = title;
  room.timer = setTimeout(() => {
    room.line = artist;
    render(room);
    room.timer = setTimeout(() => {
      room.line = "";
      render(room);
    }, LINE_SECONDS * 1000);
  }, LINE_SECONDS * 1000);
}

/** After a volume tap the level shows as a number for a moment, then leaves the boxes to it. */
function showNumber(room) {
  clearTimeout(room.numberTimer);
  room.numbered = true;
  room.numberTimer = setTimeout(() => {
    room.numbered = false;
    render(room);
  }, NUMBER_SECONDS * 1000);
}

/** While paused the title stays put, because play will resume that track. */
function hold(room, title) {
  clearTimeout(room.timer);
  room.line = title;
}

/** How many waves a speaker shows: none when silent, up to three when loud. */
const level = (volume) => (volume === 0 ? 0 : volume <= 33 ? 1 : volume <= 66 ? 2 : 3);

/** The small widget's top line: the track when it's named, else whether it's playing. */
function renderLabel(room) {
  const label = room.row.querySelector(".label");
  label.querySelector(".state").innerHTML = room.playing ? icon("waveform") : SPEAKER;
  label.querySelector(".text").textContent = room.line || (room.playing ? "Playing" : "Not playing");
  label.classList.toggle("quiet", !room.playing);
}

function render(room) {
  if (stage) stage.set(room.id, { playing: room.playing, level: level(room.volume) });
  tune(room);
  if (!room.row) return;

  const play = room.row.querySelector(".play");
  play.innerHTML = icon(room.playing ? "pause" : "play");
  play.setAttribute("aria-label", `${room.playing ? "Pause" : "Play"}, ${room.name}`);

  room.row.querySelector(".line").textContent = room.line;
  renderLabel(room);

  // Ten boxes; the one the level falls in is part full, so every tap shows.
  const boxes = room.row.querySelector(".boxes");
  boxes.setAttribute("aria-label", `Volume ${room.volume}, ${room.name}`);
  boxes.querySelectorAll("i").forEach((fill, index) => {
    const full = Math.max(0, Math.min(1, (room.volume / 100) * BOXES - index));
    fill.style.width = `${Math.round(full * 100)}%`;
  });

  const number = room.row.querySelector(".number");
  number.classList.toggle("shown", Boolean(room.numbered));
  number.dataset.level = level(room.volume);
  number.querySelector(".digits").textContent = room.volume;
  room.row.querySelector(".pill").classList.toggle("numbered", Boolean(room.numbered));
}

function say(text) {
  readoutEl.textContent = text;
}

build();
