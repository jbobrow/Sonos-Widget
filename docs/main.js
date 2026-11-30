// The teaser: two speakers and a working copy of the medium widget.
// Press the widget's buttons and the speakers answer: sound waves while playing, more of
// them when louder, nothing when paused. No libraries; the drawings are inline SVG.
//
// The widget is drawn the way the app draws it: each speaker is a pill with its name,
// volume down, ten boxes that fill with the level, and volume up.

const TRACKS = [
  ["Golden Hour Drive", "The Night Owls"],
  ["Slow Morning", "Ada Reyes"],
  ["Paper Boats", "Low Tide Club"],
  ["Second Wind", "Marlow & June"],
];

const VOLUME_STEP = 4;
const BOXES = 10;
// After a volume tap the real widget shows the level as a number for three seconds.
const NUMBER_SECONDS = 2.5;
// The real widget names the track for about 15 seconds after a tap: the title, then the
// artist. Here each gets a few seconds so the whole thing can be seen quickly.
const LINE_SECONDS = 2.6;

const rooms = [
  { id: "kitchen", name: "Kitchen", playing: true, volume: 44, track: 0, beat: 0.56 },
  { id: "living", name: "Living Room", playing: false, volume: 24, track: 1, beat: 0.68 },
];

const speakersEl = document.getElementById("speakers");
const widgetEl = document.getElementById("widget");
const readoutEl = document.getElementById("readout");

// ---------- Drawing

const ICONS = {
  play: "M7 4.5v15l12.5-7.5z",
  pause: "M6.5 4.5h4v15h-4zM13.5 4.5h4v15h-4z",
  back: "M11.5 12 21 5.5v13zM2 12l9.5-6.5v13z",
  forward: "M12.5 12 3 5.5v13zM22 12l-9.5-6.5v13z",
  minus: "M4 10.25h16v3.5H4z",
  plus: "M10.25 4h3.5v6.25H20v3.5h-6.25V20h-3.5v-6.25H4v-3.5h6.25z",
};

const icon = (name) => `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="${ICONS[name]}"/></svg>`;

// A small speaker whose three waves light up with the volume. It sits beside the number.
const VOLUME_SYMBOL = `<svg viewBox="0 0 24 24" aria-hidden="true">
  <path d="M3 9h3.5L11 5v14l-4.5-4H3z"/>
  <path class="arc a1" d="M14 9.5a3.5 3.5 0 0 1 0 5"/>
  <path class="arc a2" d="M16.5 7a7 7 0 0 1 0 10"/>
  <path class="arc a3" d="M19 4.5a10.5 10.5 0 0 1 0 15"/>
</svg>`;

const circlePath = (cx, cy, r) => `M${cx - r} ${cy}a${r} ${r} 0 1 0 ${2 * r} 0a${r} ${r} 0 1 0 ${-2 * r} 0Z`;

/** The speaker from the app icon, with three sound waves on each side. */
function speakerSVG() {
  const cx = 150, top = 20, width = 84, height = 126, corner = 20;
  const left = cx - width / 2;
  const tweeterY = top + 27.3, wooferY = top + 81.9;
  const body =
    `M${left + corner} ${top}h${width - 2 * corner}a${corner} ${corner} 0 0 1 ${corner} ${corner}` +
    `v${height - 2 * corner}a${corner} ${corner} 0 0 1 ${-corner} ${corner}` +
    `h${-(width - 2 * corner)}a${corner} ${corner} 0 0 1 ${-corner} ${-corner}` +
    `v${-(height - 2 * corner)}a${corner} ${corner} 0 0 1 ${corner} ${-corner}Z` +
    circlePath(cx, tweeterY, 9.2) + circlePath(cx, wooferY, 29.4);

  // Waves are arcs centred on the speaker, opening to the right and to the left.
  const cy = top + height / 2;
  const spread = (26 * Math.PI) / 180;
  const waves = [70, 92, 114].map((r, i) => {
    const dx = r * Math.cos(spread), dy = r * Math.sin(spread);
    const right = `M${cx + dx} ${cy - dy}A${r} ${r} 0 0 1 ${cx + dx} ${cy + dy}`;
    const leftArc = `M${cx - dx} ${cy - dy}A${r} ${r} 0 0 0 ${cx - dx} ${cy + dy}`;
    return `<path class="wave w${i + 1}" d="${right}"/><path class="wave w${i + 1}" d="${leftArc}"/>`;
  }).join("");

  return `<svg viewBox="0 0 300 166">
    ${waves}
    <g class="unit">
      <path class="body" fill-rule="evenodd" d="${body}"/>
      <circle class="cone" cx="${cx}" cy="${wooferY}" r="13"/>
    </g>
  </svg>`;
}

function build() {
  for (const room of rooms) {
    const figure = document.createElement("figure");
    figure.className = "speaker";
    figure.style.setProperty("--beat", `${room.beat}s`);
    figure.innerHTML = `${speakerSVG()}<figcaption>${room.name}</figcaption>`;
    figure.querySelectorAll(".cone").forEach((el) => (el.style.animationDuration = `${room.beat}s`));
    figure.querySelectorAll(".wave").forEach((el) => (el.style.animationDuration = `${room.beat * 2}s`));
    speakersEl.append(figure);
    room.figure = figure;

    const row = document.createElement("div");
    row.className = "row";
    row.innerHTML = `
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
        <button type="button" data-action="down" aria-label="Volume down, ${room.name}">${icon("minus")}</button>
        <div class="boxes" role="img">${"<span><i></i></span>".repeat(BOXES)}</div>
        <button type="button" data-action="up" aria-label="Volume up, ${room.name}">${icon("plus")}</button>
      </div>`;
    row.addEventListener("click", (event) => {
      const button = event.target.closest("button");
      if (button) act(room, button.dataset.action);
    });
    widgetEl.append(row);
    room.row = row;

    // A paused speaker names what it will resume, as the real widget does.
    room.line = room.playing ? "" : TRACKS[room.track][0];
    render(room);
  }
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
      break;

    case "forward":
    case "back": {
      const step = action === "forward" ? 1 : -1;
      room.track = (room.track + step + TRACKS.length) % TRACKS.length;
      const next = TRACKS[room.track][0];
      nudge(room, action);
      if (room.playing) {
        nameTrack(room);
        say(action === "forward" ? `${room.name} skipped to ${next}.` : `${room.name} went back to ${next}.`);
      } else {
        hold(room, next);
        say(`${room.name} is paused on ${next}.`);
      }
      break;
    }

    case "up":
    case "down":
      room.volume = Math.max(0, Math.min(100, room.volume + (action === "up" ? VOLUME_STEP : -VOLUME_STEP)));
      showNumber(room);
      say(room.volume === 0 ? `${room.name} is silent.` : `${room.name} volume ${room.volume}.`);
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

function nudge(room, action) {
  const name = action === "forward" ? "skip-forward" : "skip-back";
  room.figure.classList.remove("skip-forward", "skip-back");
  void room.figure.offsetWidth; // restart the animation if it's already running
  room.figure.classList.add(name);
}

/** How many waves a speaker shows: none when silent, up to three when loud. */
const level = (volume) => (volume === 0 ? 0 : volume <= 33 ? 1 : volume <= 66 ? 2 : 3);

function render(room) {
  room.figure.classList.toggle("playing", room.playing);
  room.figure.dataset.level = level(room.volume);

  const play = room.row.querySelector(".play");
  play.innerHTML = icon(room.playing ? "pause" : "play");
  play.setAttribute("aria-label", `${room.playing ? "Pause" : "Play"}, ${room.name}`);

  room.row.querySelector(".line").textContent = room.line;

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
}

function say(text) {
  readoutEl.textContent = text;
}

build();
