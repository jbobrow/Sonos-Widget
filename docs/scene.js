// The stage: white speakers on a seamless floor, dropped in with real physics.
//
// Three.js draws them and cannon-es moves them (both are bundled in vendor/libs.js; see
// Tools/build_site_libs.sh). The canvas is see-through and the floor only shows shadows,
// so the scene has no edges: it sits on whatever colour the page is.

import {
  BufferGeometry, CanvasTexture, CircleGeometry, DirectionalLight, Float32BufferAttribute, Group,
  HemisphereLight, Mesh, MeshBasicMaterial, MeshStandardMaterial, PerspectiveCamera, PlaneGeometry,
  Raycaster, RepeatWrapping, RingGeometry, Scene, ShadowMaterial, SRGBColorSpace, Vector2,
  Vector3, VSMShadowMap, WebGLRenderer,
  Body, Box, ContactMaterial, Material, Plane, Vec3, World,
} from "./vendor/libs.js";

// A speaker is a little taller than it is wide, with a rounded-square footprint, like the
// small Sonos ones.
const WIDTH = 1, HEIGHT = 1.4, DEPTH = 1;
const CORNER = 0.3;   // how round the footprint's corners are
const EDGE = 0.05;    // how round the top and bottom edges are
// Its weight sits below its middle, so it tends to land on its feet.
const LOW = 0.16;
const GRAVITY = 26;

const radians = (degrees) => (degrees * Math.PI) / 180;
const clamp = (value, low, high) => Math.max(low, Math.min(high, value));

/**
 * Sets up the scene inside `sceneEl` (which holds a canvas and a `.tags` layer for name
 * labels). Returns null when the browser can't draw it.
 *
 * `onLand(id)` is called the first time a speaker touches down, and `onPoke(id)` when
 * one is clicked or tapped.
 */
export function createStage(sceneEl, { onLand, onPoke }) {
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

  function applyScheme() {
    const dark = darkQuery.matches;
    floorMaterial.opacity = dark ? 0.55 : 0.2;
    sky.groundColor.set(dark ? 0x6a6a70 : 0xe6e6ea);
    rippleMaterialBase.color.set(dark ? 0xffffff : 0x000000);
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

    const speaker = { id, group, mesh, lamp, body, tag, playing: false, level: 0, landed: false, nextRipple: 0, leaving: 0, named: performance.now() + 2600 };
    speakers.set(id, speaker);
    mesh.userData.id = id;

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

  /** Lifts a speaker away: it rises, shrinks and is gone. */
  function remove(id) {
    const speaker = speakers.get(id);
    if (!speaker || speaker.leaving) return;
    speaker.leaving = performance.now();
    speaker.body.collisionResponse = false;
    speaker.body.wakeUp();
    speaker.tag.remove();
    if (calm) discard(speaker);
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

  // ---------- Poking a speaker

  const ray = new Raycaster();
  const pointer = new Vector2();
  canvas.addEventListener("click", (event) => {
    const box = canvas.getBoundingClientRect();
    pointer.set(((event.clientX - box.left) / box.width) * 2 - 1, -((event.clientY - box.top) / box.height) * 2 + 1);
    ray.setFromCamera(pointer, camera);
    const hit = ray.intersectObjects([...speakers.values()].map((speaker) => speaker.mesh))[0];
    if (!hit) return;
    const speaker = speakers.get(hit.object.userData.id);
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
        const gone = (now - speaker.leaving) / 380;
        if (gone >= 1) {
          discard(speaker);
          continue;
        }
        body.velocity.set(0, 5, 0);
        group.scale.setScalar(1 - gone * gone);
      }

      // Anything that slips out of the room is set back down in the middle.
      if (body.position.y < -3 || Math.abs(body.position.x) > reach.x + 4) {
        body.position.set(0, reach.top + 2, 0);
        body.velocity.set(0, 0, 0);
      }

      group.position.copy(body.position);
      group.quaternion.copy(body.quaternion);

      // Playing: a slight swell in time, and rings across the floor. Louder, more of both.
      const swell = speaker.playing && !calm ? 0.006 * speaker.level * Math.sin(now / 95) : 0;
      mesh.scale.set(1 + swell, 1 - swell, 1 + swell);
      if (speaker.playing && speaker.level > 0 && speaker.landed && !speaker.leaving && !calm && now > speaker.nextRipple) {
        speaker.nextRipple = now + 1050 - speaker.level * 150;
        ripple(speaker, 0.07 + speaker.level * 0.045, 1.1 + speaker.level * 0.45);
      }

      if (!speaker.leaving) {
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

  return { add, remove, set, hop, panOf };
}
