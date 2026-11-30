// The stage: white speakers on a seamless floor, dropped in with real physics.
//
// Three.js draws them and cannon-es moves them (both are bundled in vendor/libs.js; see
// Tools/build_site_libs.sh). The canvas is see-through and the floor only shows shadows,
// so the scene has no edges: it sits on whatever colour the page is.

import {
  BoxGeometry, BufferGeometry, CanvasTexture, CircleGeometry, DirectionalLight, Float32BufferAttribute,
  Group, HemisphereLight, Mesh, MeshBasicMaterial, MeshStandardMaterial, PerspectiveCamera,
  PlaneGeometry, Raycaster, RepeatWrapping, RingGeometry, Scene, ShadowMaterial, SphereGeometry,
  SRGBColorSpace, Vector2, Vector3, VSMShadowMap, WebGLRenderer,
  Body, Box, ContactMaterial, Material, Plane, Sphere, Vec3, World,
} from "./vendor/libs.js";

// A speaker is a little taller than it is wide, with a rounded-square footprint, like the
// small Sonos ones.
const WIDTH = 1, HEIGHT = 1.4, DEPTH = 1;
const CORNER = 0.3;   // how round the footprint's corners are
const EDGE = 0.05;    // how round the top and bottom edges are
// Its weight sits below its middle, so it tends to land on its feet.
const LOW = 0.16;
const GRAVITY = 26;
// Taking a speaker away: it winds up for this long, then bursts.
const WIND_UP = 300;

const radians = (degrees) => (degrees * Math.PI) / 180;
const clamp = (value, low, high) => Math.max(low, Math.min(high, value));

/**
 * Sets up the scene inside `sceneEl` (which holds a canvas and a `.tags` layer for name
 * labels). Returns null when the browser can't draw it.
 *
 * `onLand(id)` is called the first time a speaker touches down, and `onPoke(id)` when
 * one is clicked or tapped. `onKnock(strength, side)` is called when a speaker hits the
 * floor or another speaker, with how hard (0 to 1) and where from left (-1) to right (1).
 * `onTwinkle(side)` is called as each small piece left by a pop vanishes.
 *
 * The rings the speakers send across the floor keep a steady time of their own until
 * `follow(true)`; after that one goes out each time `beat(strength)` is called.
 */
export function createStage(sceneEl, { onLand, onPoke, onKnock = () => {}, onTwinkle = () => {} }) {
  const canvas = sceneEl.querySelector("canvas");
  const tagsEl = sceneEl.querySelector(".tags");
  const calm = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const darkQuery = window.matchMedia("(prefers-color-scheme: dark)");

  let renderer;
  try {
    renderer = new WebGLRenderer({ canvas, antialias: true, alpha: true });
  } catch {
    return null;
  }
  renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = VSMShadowMap;

  const scene = new Scene();
  const camera = new PerspectiveCamera(26, 1, 0.1, 100);

  // ---------- Light: bright and even, with one soft shadow

  const sky = new HemisphereLight(0xffffff, 0xe6e6ea, 1.7);
  scene.add(sky);
  const sun = new DirectionalLight(0xffffff, 1.5);
  sun.position.set(-3.5, 12, 5);
  sun.castShadow = true;
  // A smaller shadow map on phones, where it's cheaper and the picture is smaller anyway.
  const fine = window.innerWidth >= 560;
  sun.shadow.mapSize.set(fine ? 2048 : 1024, fine ? 2048 : 1024);
  sun.shadow.camera.left = -9;
  sun.shadow.camera.right = 9;
  sun.shadow.camera.top = 9;
  sun.shadow.camera.bottom = -9;
  sun.shadow.camera.near = 1;
  sun.shadow.camera.far = 40;
  sun.shadow.radius = 9;
  sun.shadow.blurSamples = fine ? 16 : 10;
  sun.shadow.bias = -0.0006;
  scene.add(sun);

  const floorMaterial = new ShadowMaterial({ opacity: 0.2 });
  const floor = new Mesh(new PlaneGeometry(80, 80), floorMaterial);
  floor.rotation.x = -Math.PI / 2;
  floor.receiveShadow = true;
  scene.add(floor);

  const rippleMaterialBase = new MeshBasicMaterial({ color: 0x000000, transparent: true, opacity: 0, depthWrite: false });
  // The dark pieces in a burst: black on white, grey once the page is dark, so they still show.
  const ink = new MeshStandardMaterial({ color: 0x1c1c1e, roughness: 0.5 });

  function applyScheme() {
    const dark = darkQuery.matches;
    floorMaterial.opacity = dark ? 0.55 : 0.2;
    sky.groundColor.set(dark ? 0x6a6a70 : 0xe6e6ea);
    rippleMaterialBase.color.set(dark ? 0xffffff : 0x000000);
    ink.color.set(dark ? 0x8e8e93 : 0x1c1c1e);
    ripples.forEach((ripple) => ripple.mesh.material.color.copy(rippleMaterialBase.color));
  }

  // ---------- A speaker: a white body with a grille wrapped all the way round

  const shape = speakerShape();
  const grille = new CanvasTexture(drawGrille());
  grille.colorSpace = SRGBColorSpace;
  grille.wrapS = RepeatWrapping;
  grille.anisotropy = renderer.capabilities.getMaxAnisotropy();
  const side = new MeshStandardMaterial({ color: 0xffffff, map: grille, roughness: 0.85, metalness: 0 });
  const cap = new MeshStandardMaterial({ color: 0xffffff, roughness: 0.6, metalness: 0 });
  const light = new CircleGeometry(0.032, 20);

  /** The body: a rounded square pulled up into a column, with softened top and bottom
      edges. Its sides are one continuous strip, so the grille runs round without a seam. */
  function speakerShape() {
    // The footprint's outline, as points with the direction each faces.
    const outline = [];
    const reach = WIDTH / 2 - CORNER;
    const centres = [[reach, reach], [-reach, reach], [-reach, -reach], [reach, -reach]];
    centres.forEach(([cx, cz], quarter) => {
      for (let step = 0; step <= 10; step += 1) {
        const angle = (quarter + step / 10) * (Math.PI / 2);
        const nx = Math.cos(angle), nz = Math.sin(angle);
        outline.push({ x: cx + CORNER * nx, z: cz + CORNER * nz, nx, nz });
      }
    });
    outline.push({ ...outline[0] });
    // How far round each point is, so the grille's holes are evenly spaced.
    let travelled = 0;
    outline.forEach((point, index) => {
      if (index) travelled += Math.hypot(point.x - outline[index - 1].x, point.z - outline[index - 1].z);
      point.along = travelled;
    });
    outline.forEach((point) => (point.along /= travelled));

    // Rings from bottom to top: each is the outline pulled in by `inset` at height `y`,
    // facing `out` sideways and `up` vertically.
    const rings = [];
    for (let step = 0; step <= 4; step += 1) {
      const turn = (step / 4) * (Math.PI / 2);
      rings.push({ y: -HEIGHT / 2 + EDGE * (1 - Math.cos(turn)), inset: EDGE * (1 - Math.sin(turn)), out: Math.sin(turn), up: -Math.cos(turn) });
    }
    for (let step = 0; step <= 4; step += 1) {
      const turn = (step / 4) * (Math.PI / 2);
      rings.push({ y: HEIGHT / 2 - EDGE * (1 - Math.sin(turn)), inset: EDGE * (1 - Math.cos(turn)), out: Math.cos(turn), up: Math.sin(turn) });
    }

    const positions = [], normals = [], uvs = [], indices = [];
    const perRing = outline.length;
    rings.forEach((ring) => {
      outline.forEach((point) => {
        positions.push(point.x - point.nx * ring.inset, ring.y, point.z - point.nz * ring.inset);
        normals.push(point.nx * ring.out, ring.up, point.nz * ring.out);
        uvs.push(point.along, (ring.y + HEIGHT / 2) / HEIGHT);
      });
    });
    for (let ring = 0; ring < rings.length - 1; ring += 1) {
      for (let index = 0; index < perRing - 1; index += 1) {
        const a = ring * perRing + index, b = a + 1, c = a + perRing, d = c + 1;
        indices.push(a, c, b, b, c, d);
      }
    }
    const sideCount = indices.length;

    // The flat top and bottom, each a fan round its middle.
    [[HEIGHT / 2, 1], [-HEIGHT / 2, -1]].forEach(([y, facing]) => {
      const middle = positions.length / 3;
      positions.push(0, y, 0);
      normals.push(0, facing, 0);
      uvs.push(0.5, 0.5);
      outline.forEach((point) => {
        positions.push(point.x - point.nx * EDGE, y, point.z - point.nz * EDGE);
        normals.push(0, facing, 0);
        uvs.push(0.5 + point.x, 0.5 + point.z);
      });
      for (let index = 1; index < perRing; index += 1) {
        if (facing > 0) indices.push(middle, middle + index + 1, middle + index);
        else indices.push(middle, middle + index, middle + index + 1);
      }
    });

    const geometry = new BufferGeometry();
    geometry.setIndex(indices);
    geometry.setAttribute("position", new Float32BufferAttribute(positions, 3));
    geometry.setAttribute("normal", new Float32BufferAttribute(normals, 3));
    geometry.setAttribute("uv", new Float32BufferAttribute(uvs, 2));
    geometry.addGroup(0, sideCount, 0);
    geometry.addGroup(sideCount, indices.length - sideCount, 1);
    return geometry;
  }

  /** The strip that wraps the sides: rows of small holes, a plain band at the bottom, and
      a fine groove under the top. */
  function drawGrille() {
    const board = document.createElement("canvas");
    board.width = 1024;
    board.height = 512;
    const pen = board.getContext("2d");
    pen.fillStyle = "#f8f8f8";
    pen.fillRect(0, 0, board.width, board.height);
    pen.fillStyle = "#c2c2c9";
    const columns = 64, rows = 19;
    const stepX = board.width / columns;
    const top = board.height * 0.14, bottom = board.height * 0.9;
    const stepY = (bottom - top) / (rows - 1);
    for (let row = 0; row < rows; row += 1) {
      for (let column = 0; column < columns; column += 1) {
        pen.beginPath();
        pen.arc((column + (row % 2 ? 0.75 : 0.25)) * stepX, top + row * stepY, 3, 0, Math.PI * 2);
        pen.fill();
      }
    }
    pen.fillStyle = "#d2d2d8";
    pen.fillRect(0, board.height * 0.07, board.width, 4);
    return board;
  }

  // ---------- Physics

  const world = new World({ gravity: new Vec3(0, -GRAVITY, 0) });
  world.allowSleep = true;
  world.solver.iterations = 14;
  const rubber = new Material("rubber");
  world.defaultMaterial = rubber;
  world.addContactMaterial(new ContactMaterial(rubber, rubber, { friction: 0.5, restitution: 0.24 }));

  const ground = new Body({ mass: 0, shape: new Plane(), material: rubber });
  ground.quaternion.setFromEuler(-Math.PI / 2, 0, 0);
  world.addBody(ground);

  // Four unseen walls keep the speakers where they can be seen.
  const walls = [0, 1, 2, 3].map((index) => {
    const wall = new Body({ mass: 0, shape: new Plane(), material: rubber });
    wall.quaternion.setFromEuler(0, [Math.PI / 2, -Math.PI / 2, 0, Math.PI][index], 0);
    world.addBody(wall);
    return wall;
  });
  const reach = { x: 4, z: 1.5, top: 7 };

  // ---------- Framing

  /** Sizes the picture so a speaker is about the same size in pixels on any screen, and
      so the floor's middle sits a fixed distance above the bottom of the scene. */
  function fit() {
    const width = sceneEl.clientWidth, height = sceneEl.clientHeight;
    if (!width || !height) return;
    renderer.setSize(width, height, false);

    const pixelsPerUnit = width < 560 ? 62 : 84;
    const landing = width < 560 ? 92 : 112;        // floor's middle, in pixels above the bottom
    // Looking at the floor's middle puts it at the centre of the picture. Rendering the
    // top slice of a taller picture moves it down to where it should be.
    const fullHeight = 2 * (height - landing);
    const distance = fullHeight / pixelsPerUnit / (2 * Math.tan(radians(camera.fov / 2)));
    const tilt = radians(13);
    camera.aspect = width / fullHeight;
    camera.position.set(0, 0.55 + distance * Math.sin(tilt), distance * Math.cos(tilt));
    camera.lookAt(0, 0.55, 0);
    home.copy(camera.position);
    camera.setViewOffset(width, fullHeight, 0, 0, width, height);
    camera.updateProjectionMatrix();

    reach.x = clamp(width / pixelsPerUnit / 2 - 0.8, 1.6, 4.2);
    reach.top = (height - landing) / pixelsPerUnit;
    walls[0].position.set(-reach.x - WIDTH / 2, 0, 0);
    walls[1].position.set(reach.x + WIDTH / 2, 0, 0);
    walls[2].position.set(0, 0, -reach.z - DEPTH / 2);
    walls[3].position.set(0, 0, reach.z + DEPTH / 2);
    speakers.forEach((speaker) => speaker.body.wakeUp());
  }

  // ---------- Speakers

  const speakers = new Map();

  /** Drops a speaker in. `gently` lets it down nearly straight, so it lands on its feet. */
  function add(id, name, gently = false) {
    const mesh = new Mesh(shape, [side, cap]);
    mesh.castShadow = true;
    mesh.receiveShadow = true;
    mesh.position.y = LOW;
    // A small light on top, towards the front. It's dark while the speaker plays.
    const lamp = new Mesh(light, new MeshBasicMaterial({ color: 0xcfcfd4 }));
    lamp.rotation.x = -Math.PI / 2;
    lamp.position.set(0, HEIGHT / 2 + 0.002, 0.33);
    mesh.add(lamp);
    const group = new Group();
    group.add(mesh);
    scene.add(group);

    const body = new Body({ mass: 1, material: rubber, angularDamping: 0.35, linearDamping: 0.05 });
    body.addShape(new Box(new Vec3(WIDTH / 2, HEIGHT / 2, DEPTH / 2)), new Vec3(0, LOW, 0));
    body.sleepSpeedLimit = 0.18;
    body.sleepTimeLimit = 0.6;

    const tag = document.createElement("span");
    tag.className = "tag";
    tag.textContent = name;
    tagsEl.append(tag);

    const speaker = { id, group, mesh, lamp, body, tag, playing: false, level: 0, landed: false, nextRipple: 0, nextKnock: 0, beatAt: 0, beatBy: 0, leaving: 0, named: performance.now() + 2600 };
    speakers.set(id, speaker);
    mesh.userData.id = id;

    // Every bump worth hearing is reported: landing, tipping over, meeting a neighbour.
    body.addEventListener("collide", (event) => {
      // The small pieces from a pop are too light to count.
      if (event.body.mass > 0 && event.body.mass < 0.5) return;
      // How fast the two were closing. Moving apart, as when a speaker is pushed up off
      // the floor, comes out negative and doesn't count.
      const speed = event.contact.getImpactVelocityAlongNormal();
      const now = performance.now();
      if (speed < 0.9 || now < speaker.nextKnock || speaker.leaving) return;
      speaker.nextKnock = now + 110;
      onKnock(clamp(speed / 11, 0, 1), panOf(id));
    });

    if (calm) {
      // No fall: stand it in the next free spot, working outward from the middle.
      const spots = [[-0.75, 0.3], [0.75, 0.3], [-2.25, 0.3], [2.25, 0.3], [-0.75, -1.2], [0.75, -1.2]];
      const [x, z] = spots[(speakers.size - 1) % spots.length];
      body.position.set(x, HEIGHT / 2 - LOW, z);
      world.addBody(body);
      speaker.landed = true;
      onLand(id);
      return;
    }

    const wild = gently ? 0.25 : 1;
    // The first ones come down either side of the middle; later ones anywhere.
    const x = gently ? (speakers.size % 2 ? -1 : 1) * (0.9 + Math.random() * 0.4) : (Math.random() * 2 - 1) * Math.min(reach.x, 2.6);
    body.position.set(clamp(x, -reach.x, reach.x), reach.top + 1.6 + Math.random(), (Math.random() * 2 - 1) * 0.6);
    // Mostly facing the front, a little askew.
    body.quaternion.setFromEuler((Math.random() - 0.5) * 0.3 * wild, (Math.random() - 0.5) * 0.9, (Math.random() - 0.5) * 0.3 * wild);
    body.velocity.set(0, -3, 0);
    body.angularVelocity.set((Math.random() - 0.5) * 1.2 * wild, (Math.random() - 0.5) * 2, (Math.random() - 0.5) * 1.2 * wild);
    body.addEventListener("collide", function touchdown() {
      body.removeEventListener("collide", touchdown);
      speaker.landed = true;
      speaker.named = performance.now() + 2600;
      ripple(speaker, 0.3, 1.5);
      onLand(id);
    });
    world.addBody(body);
  }

  /** Takes a speaker away with a pop: it squashes, swells and bursts into pieces.
      Returns how long until the burst, in milliseconds. */
  function remove(id) {
    const speaker = speakers.get(id);
    if (!speaker || speaker.leaving) return 0;
    speaker.tag.remove();
    if (calm) {
      discard(speaker);
      return 0;
    }
    speaker.leaving = performance.now();
    speaker.body.wakeUp();
    return WIND_UP;
  }

  function discard(speaker) {
    world.removeBody(speaker.body);
    scene.remove(speaker.group);
    speakers.delete(speaker.id);
  }

  function set(id, { playing, level }) {
    const speaker = speakers.get(id);
    if (!speaker) return;
    speaker.playing = playing;
    speaker.level = level;
    speaker.tag.classList.toggle("playing", playing);
    speaker.lamp.material.color.set(playing ? 0x111111 : 0xcfcfd4);
  }

  // Whether the page is hearing the music and calling `beat` for each note. When it
  // isn't (no sound yet, or muted), the speakers keep their own steady time.
  let following = false;
  function follow(on) {
    following = on;
  }

  /** A note has just started in the music: every playing speaker sends out a ring and
      swells for a moment. `strength` runs from 0 to 1. */
  function beat(strength) {
    if (calm) return;
    const now = performance.now();
    for (const speaker of speakers.values()) {
      if (!speaker.playing || speaker.level <= 0 || !speaker.landed || speaker.leaving) continue;
      speaker.beatAt = now;
      speaker.beatBy = strength;
      ripple(speaker, (0.05 + speaker.level * 0.04) * (0.5 + strength), 0.9 + speaker.level * 0.4 + strength * 0.5);
    }
  }

  /** A speaker's answer to a button: a hop, a bigger hop with a twirl, or a small settle. */
  function hop(id, kind = "hop") {
    const speaker = speakers.get(id);
    if (!speaker || calm || speaker.leaving) return;
    const body = speaker.body;
    body.wakeUp();
    speaker.named = performance.now() + 2600;
    if (kind === "forward" || kind === "back") {
      body.velocity.y = Math.max(body.velocity.y, 6.2);
      body.angularVelocity.y += kind === "forward" ? -9 : 9;
    } else if (kind === "settle") {
      body.velocity.y = Math.max(body.velocity.y, 2.2);
    } else {
      body.velocity.y = Math.max(body.velocity.y, 4.6);
      body.angularVelocity.y += (Math.random() - 0.5) * 2;
    }
  }

  /** Where a speaker stands from left (-1) to right (1), for placing its sound. */
  function panOf(id) {
    const speaker = speakers.get(id);
    return speaker ? clamp(speaker.body.position.x / Math.max(reach.x, 1), -1, 1) : 0;
  }

  // ---------- Sound you can see: rings spreading across the floor

  const ripples = [];
  const ring = new RingGeometry(0.76, 0.8, 72);

  function ripple(speaker, strength, spread) {
    let free = ripples.find((item) => !item.alive);
    if (!free) {
      const mesh = new Mesh(ring, rippleMaterialBase.clone());
      mesh.rotation.x = -Math.PI / 2;
      mesh.renderOrder = -1;
      scene.add(mesh);
      free = { mesh, alive: false };
      ripples.push(free);
    }
    free.alive = true;
    free.born = performance.now();
    free.strength = strength;
    free.spread = spread;
    free.mesh.position.set(speaker.body.position.x, 0.01, speaker.body.position.z);
    free.mesh.visible = true;
  }

  // ---------- The pop: a speaker bursts into a handful of small white pieces

  const ball = new SphereGeometry(1, 14, 10);
  const block = new BoxGeometry(1, 1, 1);
  const shades = [
    new MeshStandardMaterial({ color: 0xffffff, roughness: 0.6 }),
    new MeshStandardMaterial({ color: 0xffffff, roughness: 0.6 }),
    new MeshStandardMaterial({ color: 0xd4d4da, roughness: 0.7 }),
    ink,
  ];
  const pieces = [];
  const streaks = [];
  const streakShape = new PlaneGeometry(1, 0.05);
  // What a piece leaves as it vanishes: a few short lines flying apart, like a bubble
  // popping. No two are alike: five to nine lines, unevenly spaced, each its own length.
  const sprays = [];
  function sprayShape() {
    const lines = 5 + Math.floor(Math.random() * 5);
    const flat = [];
    for (let line = 0; line < lines; line += 1) {
      const angle = ((line + (Math.random() - 0.5) * 0.7) / lines) * Math.PI * 2;
      const near = 0.5 + Math.random() * 0.22, far = near + 0.12 + Math.random() * 0.4;
      const half = 0.017 + Math.random() * 0.009;
      const along = [Math.cos(angle), Math.sin(angle)], across = [-along[1] * half, along[0] * half];
      const corner = (distance, side) => [along[0] * distance + across[0] * side, along[1] * distance + across[1] * side, 0];
      flat.push(...corner(near, -1), ...corner(far, -1), ...corner(far, 1), ...corner(near, -1), ...corner(far, 1), ...corner(near, 1));
    }
    const shape = new BufferGeometry();
    shape.setAttribute("position", new Float32BufferAttribute(flat, 3));
    return shape;
  }
  let flash = null;
  const shake = { until: 0, power: 0 };
  const home = new Vector3();   // where the camera sits when nothing is shaking it

  function burst(speaker) {
    const now = performance.now();
    const centre = speaker.body.position;

    // Pieces: balls, blocks, and a few speakers in miniature. Each is a small ball as far
    // as the physics goes, thrown up and out.
    for (let index = 0; index < 26; index += 1) {
      const mini = index < 3;
      const round = !mini && index % 3 !== 0;
      const size = mini ? 0.24 : 0.07 + Math.random() * 0.09;
      const mesh = mini ? new Mesh(shape, [side, cap]) : new Mesh(round ? ball : block, shades[index % shades.length]);
      mesh.scale.setScalar(mini ? size : round ? size : size * 1.7);
      mesh.castShadow = true;
      scene.add(mesh);

      const body = new Body({ mass: 0.04, material: rubber, linearDamping: 0.2, angularDamping: 0.25 });
      body.addShape(new Sphere(mini ? size * 0.6 : size));
      const around = Math.random() * Math.PI * 2, out = 0.5 + Math.random() * 0.5;
      body.position.set(
        centre.x + Math.cos(around) * 0.3 * out,
        Math.max(0.2, centre.y + (Math.random() - 0.4) * 0.9),
        centre.z + Math.sin(around) * 0.3 * out,
      );
      const speed = 3.5 + Math.random() * 5.5;
      body.velocity.set(Math.cos(around) * speed * out, 5 + Math.random() * 8, Math.sin(around) * speed * out * 0.7);
      body.angularVelocity.set((Math.random() - 0.5) * 24, (Math.random() - 0.5) * 24, (Math.random() - 0.5) * 24);
      world.addBody(body);
      pieces.push({ mesh, body, size: mesh.scale.x, born: now, life: 1500 + Math.random() * 1100 });
    }

    // Short lines shooting out across the floor, and a ring chasing them.
    for (let index = 0; index < 9; index += 1) {
      const mesh = new Mesh(streakShape, rippleMaterialBase.clone());
      mesh.rotation.set(-Math.PI / 2, 0, (index / 9) * Math.PI * 2 + Math.random() * 0.3);
      mesh.position.set(centre.x, 0.012, centre.z);
      scene.add(mesh);
      streaks.push({ mesh, born: now, angle: mesh.rotation.z, x: centre.x, z: centre.z, reach: 1.6 + Math.random() * 1.1 });
    }
    ripple(speaker, 0.55, 3.4);

    // A puff of white where it was.
    if (flash) scene.remove(flash.mesh);
    flash = { mesh: new Mesh(ball, new MeshBasicMaterial({ color: 0xffffff, transparent: true, opacity: 0.95, depthWrite: false })), born: now };
    flash.mesh.position.set(centre.x, centre.y + 0.1, centre.z);
    scene.add(flash.mesh);

    // The others feel it: a shove away from the middle, and a little air.
    for (const other of speakers.values()) {
      if (other === speaker || other.leaving) continue;
      const dx = other.body.position.x - centre.x, dz = other.body.position.z - centre.z;
      const distance = Math.hypot(dx, dz) || 0.01;
      const push = Math.max(0, 1 - distance / 3.4);
      if (!push) continue;
      other.body.wakeUp();
      other.body.velocity.x += (dx / distance) * 5 * push;
      other.body.velocity.z += (dz / distance) * 3 * push;
      other.body.velocity.y += 4.5 * push;
      other.body.angularVelocity.set((Math.random() - 0.5) * 5 * push, (Math.random() - 0.5) * 5 * push, (Math.random() - 0.5) * 5 * push);
    }

    shake.until = now + 280;
    shake.power = 0.1;
  }

  /** Moves everything a burst left behind, and clears it away when it's done. */
  function tidy(now) {
    for (let index = pieces.length - 1; index >= 0; index -= 1) {
      const piece = pieces[index];
      const age = now - piece.born;
      const fading = clamp((age - piece.life) / 320, 0, 1);
      if (fading >= 1 || piece.body.position.y < -3) {
        world.removeBody(piece.body);
        scene.remove(piece.mesh);
        pieces.splice(index, 1);
        continue;
      }
      piece.mesh.position.copy(piece.body.position);
      piece.mesh.quaternion.copy(piece.body.quaternion);
      if (fading > 0 && !piece.gone) {
        // On its way out: a few lines flying apart where it was, and a small note.
        piece.gone = true;
        const material = rippleMaterialBase.clone();
        material.side = 2; // seen from either face
        material.depthTest = false;
        const mesh = new Mesh(sprayShape(), material);
        mesh.position.copy(piece.body.position);
        mesh.renderOrder = 2;
        scene.add(mesh);
        sprays.push({ mesh, born: now, reach: 0.2 + piece.size * 1.1, turn: Math.random() * Math.PI });
        onTwinkle(clamp(piece.body.position.x / Math.max(reach.x, 1), -1, 1));
      }
      // Pieces pop into being, and shrink away at the end.
      const grown = Math.min(1, age / 90);
      piece.mesh.scale.setScalar(piece.size * grown * (1 - fading * fading));
    }

    for (let index = sprays.length - 1; index >= 0; index -= 1) {
      const spray = sprays[index];
      const age = (now - spray.born) / 260;
      if (age >= 1) {
        scene.remove(spray.mesh);
        spray.mesh.material.dispose();
        spray.mesh.geometry.dispose();
        sprays.splice(index, 1);
        continue;
      }
      // Outward fast, then slowing, fading as they go, and always facing the camera.
      const eased = 1 - (1 - age) * (1 - age);
      spray.mesh.scale.setScalar(spray.reach * (0.45 + 0.55 * eased));
      spray.mesh.quaternion.copy(camera.quaternion);
      spray.mesh.rotateZ(spray.turn);
      spray.mesh.material.opacity = 0.4 * (1 - age);
    }

    for (let index = streaks.length - 1; index >= 0; index -= 1) {
      const streak = streaks[index];
      const age = (now - streak.born) / 420;
      if (age >= 1) {
        scene.remove(streak.mesh);
        streak.mesh.material.dispose();
        streaks.splice(index, 1);
        continue;
      }
      const eased = 1 - (1 - age) * (1 - age);
      const distance = 0.7 + eased * streak.reach;
      streak.mesh.position.set(streak.x + Math.cos(streak.angle) * distance, 0.012, streak.z - Math.sin(streak.angle) * distance);
      streak.mesh.scale.set(0.7 * (1 - age) + 0.08, 1, 1);
      streak.mesh.material.opacity = 0.5 * (1 - age);
    }

    if (flash) {
      const age = (now - flash.born) / 200;
      if (age >= 1) {
        scene.remove(flash.mesh);
        flash = null;
      } else {
        flash.mesh.scale.setScalar(0.5 + age * 1.3);
        flash.mesh.material.opacity = 0.95 * (1 - age);
      }
    }

    // A jolt of the camera that dies away.
    camera.position.copy(home);
    if (now < shake.until) {
      const left = (shake.until - now) / 280;
      camera.position.x += (Math.random() - 0.5) * shake.power * left;
      camera.position.y += (Math.random() - 0.5) * shake.power * left;
    }
  }

  // ---------- Poking a speaker

  const ray = new Raycaster();
  const pointer = new Vector2();
  /** The speaker under a point in the window, if there is one. */
  function speakerAt(x, y) {
    const box = canvas.getBoundingClientRect();
    pointer.set(((x - box.left) / box.width) * 2 - 1, -((y - box.top) / box.height) * 2 + 1);
    ray.setFromCamera(pointer, camera);
    const hit = ray.intersectObjects([...speakers.values()].map((speaker) => speaker.mesh))[0];
    return hit ? speakers.get(hit.object.userData.id) : null;
  }

  // Over a speaker the cursor becomes a pointing hand, to show it can be poked. Speakers
  // move under a still mouse, so the frame loop keeps checking where the mouse was last.
  let mouse = null;
  function showHand() {
    canvas.style.cursor = mouse && speakerAt(mouse.x, mouse.y) ? "pointer" : "";
  }
  canvas.addEventListener("pointermove", (event) => {
    if (event.pointerType !== "mouse") return;
    mouse = { x: event.clientX, y: event.clientY };
    showHand();
  });
  canvas.addEventListener("pointerleave", () => {
    mouse = null;
    showHand();
  });

  canvas.addEventListener("click", (event) => {
    const speaker = speakerAt(event.clientX, event.clientY);
    if (!speaker) return;
    speaker.named = performance.now() + 2600;
    if (!calm) {
      speaker.body.wakeUp();
      speaker.body.velocity.set((Math.random() - 0.5) * 3, 5.5, (Math.random() - 0.5) * 1.5);
      speaker.body.angularVelocity.set((Math.random() - 0.5) * 5, (Math.random() - 0.5) * 6, (Math.random() - 0.5) * 5);
    }
    onPoke(speaker.id);
  });

  // ---------- Every frame

  const anchor = new Vector3();
  let last = performance.now();
  let running = false;
  let ticks = 0;

  function frame(now) {
    if (!running) return;
    requestAnimationFrame(frame);
    const elapsed = Math.min(0.05, (now - last) / 1000);
    last = now;
    world.step(1 / 60, elapsed, 3);

    const width = sceneEl.clientWidth, height = sceneEl.clientHeight;
    for (const speaker of [...speakers.values()]) {
      const { body, group, mesh } = speaker;

      if (speaker.leaving) {
        // Winding up: a squash, then a swell, then the pop.
        const wound = (now - speaker.leaving) / WIND_UP;
        if (wound >= 1) {
          burst(speaker);
          discard(speaker);
          continue;
        }
        const squash = wound < 0.5 ? 1 - 0.16 * Math.sin((wound / 0.5) * (Math.PI / 2)) : 0.84 + 0.42 * ((wound - 0.5) / 0.5) ** 2;
        const girth = wound < 0.5 ? 2 - squash : 1 + 0.26 * ((wound - 0.5) / 0.5) ** 2;
        group.scale.set(girth, squash, girth);
      }

      // Anything that slips out of the room is set back down in the middle.
      if (body.position.y < -3 || Math.abs(body.position.x) > reach.x + 4) {
        body.position.set(0, reach.top + 2, 0);
        body.velocity.set(0, 0, 0);
      }

      group.position.copy(body.position);
      group.quaternion.copy(body.quaternion);
      // Squashing happens about the speaker's middle; keep its feet on the floor.
      if (speaker.leaving) group.position.y -= (1 - group.scale.y) * (HEIGHT / 2 - LOW);

      // Playing: a slight swell in time, and rings across the floor. Louder, more of both.
      let swell = 0;
      if (speaker.playing && !calm) {
        if (following) {
          // A quick swell on each note, gone by the next.
          const fresh = Math.max(0, 1 - (now - speaker.beatAt) / 160);
          swell = 0.012 * speaker.level * speaker.beatBy * fresh * fresh;
        } else {
          swell = 0.006 * speaker.level * Math.sin(now / 95);
        }
      }
      mesh.scale.set(1 + swell, 1 - swell, 1 + swell);
      if (!following && speaker.playing && speaker.level > 0 && speaker.landed && !speaker.leaving && !calm && now > speaker.nextRipple) {
        speaker.nextRipple = now + 1050 - speaker.level * 150;
        ripple(speaker, 0.07 + speaker.level * 0.045, 1.1 + speaker.level * 0.45);
      }

      if (!speaker.leaving) {
        group.scale.setScalar(1);
        anchor.set(body.position.x, body.position.y + 1.02, body.position.z).project(camera);
        const x = (anchor.x * 0.5 + 0.5) * width, y = (-anchor.y * 0.5 + 0.5) * height;
        speaker.tag.style.transform = `translate(${x.toFixed(1)}px, ${y.toFixed(1)}px) translate(-50%, -100%)`;
        // In a crowd, names would pile up: show only those playing or just touched.
        speaker.tag.classList.toggle("faint", speakers.size > 3 && !speaker.playing && now > speaker.named);
      }
    }

    for (const item of ripples) {
      if (!item.alive) continue;
      const age = (now - item.born) / 1500;
      if (age >= 1) {
        item.alive = false;
        item.mesh.visible = false;
        continue;
      }
      const eased = 1 - (1 - age) * (1 - age);
      item.mesh.scale.setScalar(1 + eased * item.spread);
      item.mesh.material.opacity = item.strength * (1 - age);
    }

    tidy(now);
    ticks += 1;
    if (mouse && ticks % 6 === 0) showHand();
    renderer.render(scene, camera);
  }

  function setRunning(next) {
    if (next === running) return;
    running = next;
    if (running) {
      last = performance.now();
      requestAnimationFrame(frame);
    }
  }

  // Only work while the scene can be seen.
  let onScreen = true;
  const watch = () => setRunning(onScreen && !document.hidden);
  new IntersectionObserver(([entry]) => {
    onScreen = entry.isIntersecting;
    watch();
  }).observe(sceneEl);
  document.addEventListener("visibilitychange", watch);
  new ResizeObserver(fit).observe(sceneEl);
  darkQuery.addEventListener("change", applyScheme);

  applyScheme();
  fit();
  watch();

  return { add, remove, set, hop, panOf, follow, beat };
}
