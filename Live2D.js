function liveActorMask(variant, disabled = 0) {
  if (!Number.isInteger(disabled) || disabled < 0 || disabled > 0xfff) disabled = 0;
  let active = 0;
  for (const group of companionGroups(variant.split(':')[0])) {
    const [members] = companionSlots(group);
    for (const bit of members) {
      // Seed shares Doujie's artwork slot and drool bit, but has a separate animation switch.
      const toggle = group === 'chinaSeed' && bit === 8 ? 11 : bit;
      if (!(disabled & (1 << toggle))) active |= 1 << bit;
    }
  }
  return active;
}

// One clock per conversation. A strip can finish decoding after its group was replaced.
function liveCompanions(shadow, variant, liveMask = 0x7ff) {
  const doc = shadow.ownerDocument, win = doc.defaultView;
  const stages = [];
  let raf, last, time = 0, disposed = false;
  let thread, previous, activity = 'idle', state = 'idle', start = 0;

  function enter(next) {
    state = next;
    start = time;
  }

  function tick(now) {
    raf = null;
    if (disposed || doc.hidden || !shadow.host.isConnected) return;
    const elapsed = last == null ? 0 : now - last;
    const quiet = state === 'idle' && stages.every(s => s.actors.every(a => a.state === 'nap' && a.age > 3 && time - a.pet > 2));
    if (last == null || elapsed >= (quiet ? 64 : 30)) {
      const dt = Math.min(0.09, elapsed / 1000);
      time += dt;
      last = now;
      if (state === 'reply' && time - start > 3.65) enter(activity);
      if (state === 'done' && time - start > 2.65) enter('idle');
      for (const stage of stages) {
        for (const a of stage.actors) {
          const idle = time - Math.max(start, a.pet, a.awake);
          const nap = state === 'idle' && !a.tracking && idle > a.delay;
          a.state = nap ? 'nap' : state;
          a.age = nap ? idle - a.delay : time - start;
          a.pat = time - a.pet;
        }
        stage.draw(time, dt);
      }
    }
    raf = win.requestAnimationFrame(tick);
  }

  function resume() {
    if (stages.length && !disposed && raf == null && !doc.hidden && shadow.host.isConnected) {
      last = null;
      raf = win.requestAnimationFrame(tick);
    }
  }

  function pause() {
    if (raf != null) win.cancelAnimationFrame(raf);
    raf = null;
    for (const stage of stages) for (const a of stage.actors) a.tracking = false;
  }

  function labels(stage) {
    const lang = shadow.host.lang || 'zh-Hans';
    if (stage.element.lang === lang) return;
    stage.element.lang = lang;
    const tr = pulseTranslator(lang);
    for (const a of stage.actors) a.button.ariaLabel = tr('摸摸 {name}', {name: tr(a.name)});
  }

  return {
    variant,
    liveMask,
    pause,
    async mount(strip, image, drool, group, members, edges, mask) {
      let dragon;
      if ((liveMask & 2) && members.includes(1)) {
        dragon = doc.createElement('img');
        dragon.src = companionArt.dragon;
        try { await dragon.decode(); } catch { dragon = null; }
      }
      if (disposed || !strip.parentNode) return;
      const stage = companionStage(doc, image, drool, dragon, group, members, edges, mask, liveMask, strip);
      if (!stage) return;
      const {element, actors} = stage;
      element.className = 'ensemble';
      element.dataset.group = group;
      for (const a of actors) {
        const button = doc.createElement('button');
        a.button = button;
        button.type = 'button';
        button.style.left = 100 * a.left / strip.width + '%';
        button.style.width = 100 * (a.right - a.left) / strip.width + '%';
        button.onpointermove = event => {
          const rect = button.getBoundingClientRect();
          a.mx = 2 * (event.clientX - rect.left) / rect.width - 1;
          a.my = 2 * (event.clientY - rect.top) / rect.height - 1;
          a.tracking = true;
        };
        button.onpointerleave = () => {
          a.awake = time;
          a.tracking = false;
        };
        button.onmousedown = event => event.preventDefault();
        button.onclick = event => {
          event.stopPropagation();
          a.pet = time;
        };
        element.append(button);
      }
      labels(stage);
      for (const a of actors) a.state = state;
      stage.draw(time, 0);
      // The original strip keeps the flex layout and remains visible until the first frame.
      strip.style.visibility = 'hidden';
      strip.parentNode.append(element);
      stages.push(stage);
      resume();
    },
    update(current, nextActivity, data) {
      for (const stage of stages) labels(stage);
      if (current !== thread) {
        thread = current;
        previous = null;
        for (const stage of stages) for (const a of stage.actors) {
          a.pet = -10;
          a.tracking = false;
        }
        enter(nextActivity);
      } else if (nextActivity !== activity) {
        enter(nextActivity === 'idle' ? 'done' : nextActivity);
      }
      activity = nextActivity;
      if (data) {
        const startedReply = previous && (previous.output != null || previous.turns != null) &&
          (data.output > (previous.output ?? 0) || (data.firstReplyMs != null && previous.firstReplyMs == null));
        if (startedReply && activity !== 'think' && state !== 'done' && state !== 'reply') enter('reply');
        previous = data;
      }
      resume();
    },
    dispose() {
      disposed = true;
      pause();
      for (const stage of stages) stage.element.remove();
      stages.length = 0;
    }
  };
}

function companionStage(doc, image, drool, dragon, group, members, edges, mask, liveMask = 0x7ff, strip = image) {
  const classic = group === 'classic', seed = group === 'chinaSeed';
  const names = ['Gemini', 'GPT', 'Claude', 'Grok', 'GLM', 'DeepSeek', 'Kimi', 'Qwen', seed ? 'Seed 娘' : '豆姐', 'MiniMax', 'MiMo'];
  const rigs = [rigGemini, null, rigClaude, rigGrok, rigGLM, rigDeepSeek, rigKimi, rigQwen, seed ? rigSeed : rigDoubao, rigMiniMax, rigMiMo];
  const element = doc.createElement('span');
  const canvas = doc.createElement('canvas');
  const base = doc.createElement('canvas');
  // Preserve the 240px drawing and 60px of space for effects. Classic includes its own padding.
  const scale = 2 / 3, top = classic ? 0 : -60;
  const w = canvas.width = base.width = image.naturalWidth * scale;
  const h = canvas.height = base.height = 300 * scale;
  const out = canvas.getContext('2d');
  const src = base.getContext('2d', {willReadFrequently: true});
  if (!out || !src) return null;
  canvas.setAttribute('aria-hidden', 'true');
  element.append(canvas);
  for (const g of [src, out]) {
    g.setTransform(scale, 0, 0, scale, 0, -top * scale);
    g.imageSmoothingQuality = 'high';
  }
  const cut = dragon && (liveMask & 2) && dragonCut(classic);
  const neighbors = (1 << (classic ? 5 : 0)) | (1 << 2);
  const gpt = cut && dragonRig(doc, dragon, drool, classic, cut, !!(mask & 2), (liveMask & neighbors) !== neighbors);
  const actors = [], bands = [];
  for (const [index, bit] of members.entries()) {
    if (!(liveMask & (1 << bit)) || (bit === 1 && !gpt)) continue;
    const a = {
      bit, name: names[bit], left: edges[index], right: edges[index + 1],
      phase: bit * 2.4, delay: bit === 1 ? 12 : 11 + (bit * 1.37) % 6,
      state: 'idle', age: 0, awake: 0, pet: -10, pat: 10, tracking: false, mx: 0, my: 0,
      nextBlink: 1.2 + (bit * 1.87) % 4, blink: 0, t: 0, hover: 0, sleep: 0, work: 0, think: 0, happy: 0,
      dx: 0, dy: 0, angle: 0, gazeX: 0, gazeY: 0
    };
    if (bit !== 1) {
      Object.assign(a, rigs[bit](group));
      const [left, right] = a.eyes;
      a.eyeAngle = right ? Math.atan2(right.iris[1] - left.iris[1], right.iris[0] - left.iris[0]) : -0.05;
      for (const eye of a.eyes) {
        eye.mask = new Path2D(eye.mask);
        eye.lid = new Path2D(eye.lid);
        const [, y, , ry] = eye.iris;
        const shade = out.createLinearGradient(0, y - ry, 0, y + ry);
        shade.addColorStop(0, eye.skin[0]);
        shade.addColorStop(1, eye.skin[1]);
        eye.shade = shade;
      }
    }
    actors.push(a);
    const left = Math.round(a.left * scale), right = Math.round(a.right * scale);
    if (bands.at(-1)?.[1] === left) bands.at(-1)[1] = right;
    else bands.push([left, right]);
  }
  if (!actors.length) return null;
  if (actors.length < members.length) {
    // Freeze the original strip, including the chosen drool faces. Adjacent wings,
    // effects and the dragon cutout must never overwrite a disabled slot.
    out.drawImage(strip, 0, 0);
    out.resetTransform();
    out.beginPath();
    for (const [left, right] of bands) out.rect(left, 0, right - left, h);
    out.clip();
    out.setTransform(scale, 0, 0, scale, 0, -top * scale);
  }

  let texture, shown;
  function paintSource(comic) {
    src.clearRect(0, top, image.naturalWidth, 300);
    src.drawImage(image, 0, 0);
    if (comic) {
      src.save();
      src.beginPath();
      members.forEach((bit, i) => {
        if (comic & (1 << bit)) src.rect(edges[i], 0, edges[i + 1] - edges[i], image.naturalHeight);
      });
      src.clip();
      src.drawImage(drool, 0, 0);
      src.restore();
    }
    if (cut) {
      src.save();
      src.clip(cut);
      src.clearRect(0, 0, image.naturalWidth, classic ? 140 : 82);
      src.restore();
    }
    texture = src.getImageData(0, 0, w, h).data;
    shown = comic;
  }

  const dragonActor = actors.find(a => a.bit === 1);
  const friends = actors.filter(a => a.bit !== 1);
  const mesh = companionMesh(friends, w, h, top, scale, bands);
  const frame = out.createImageData(w, h);
  const heart = new Path2D('M0 14C-30 -4 -11 -22 0 -10C11 -22 30 -4 0 14Z');
  const question = new Path2D('M-8 -8C-8 -18 9 -18 9 -8C9 -2 0 -2 0 3M0 14v0.1');
  const bang = new Path2D('M0 -15V3M0 14v0.1');
  const zed = new Path2D('M-8 -9H8L-8 9H8');
  const {sin, cos, PI, max, min} = Math;
  const smooth = u => (1 - cos(PI * min(1, max(0, u)))) / 2;

  function pose(a, t, dt) {
    const {phase, tempo, age, pat, state, tracking} = a;
    const loved = pat < 1.65;
    const nap = state === 'nap' && !loved;
    const joy = loved || state === 'done';
    const beat = loved ? pat : age - (a.bit % 4) * 0.072;
    const settle = 1 - Math.exp(-10 * dt);
    a.t = t * tempo;
    a.hover += ((tracking ? 1 : 0) - a.hover) * settle;
    a.sleep += ((nap ? smooth((age - 0.32) / 0.75) : 0) - a.sleep) * settle;
    a.think += ((state === 'think' && !loved ? 1 : 0) - a.think) * settle;
    a.work += ((state === 'work' || state === 'reply' ? 1 : 0) - a.work) * settle;
    a.happy = joy ? smooth(beat / 0.14) * (1 - smooth((beat - 0.97) / 0.65)) : 0;
    if (joy || nap) a.nextBlink = max(a.nextBlink, t + 0.78 + (a.bit * 1.17) % 3.1);
    if (t > a.nextBlink + 0.21) a.nextBlink = t + 2.5 + 2.7 * Math.random();
    const blink = smooth((t - a.nextBlink) / 0.085) * (1 - smooth((t - a.nextBlink - 0.105) / 0.105));
    a.blink = loved ? 0 : max(blink, smooth((a.sleep - 0.18) / 0.42));
    a.comic = !!(mask & (1 << a.bit)) && !joy && !nap && state !== 'think';
    if (a.comic) a.blink = 0;

    const sway = sin(1.65 * a.t + phase);
    const breath = a.breath = sin(a.t * 2.22 + phase);
    const lookX = a.hover * a.mx + (1 - a.hover) * (0.35 * sin(a.t * 1.31 + phase) + a.think * 0.42);
    const lookY = a.hover * a.my - (1 - a.hover) * (0.15 * breath + a.think * 0.82);
    const hop = joy ? sin(PI * smooth(beat / 0.56)) + 0.26 * sin(PI * smooth((beat - 0.59) / 0.34)) : 0;
    const nod = nap ? sin(PI * smooth(age / 0.76)) : 0;
    const awake = 1 - a.sleep;
    a.gazeX = a.comic ? 0 : 1.55 * lookX * (1 - a.blink);
    a.gazeY = a.comic ? 0 : 1.18 * lookY * (1 - a.blink);
    a.dx = awake * (1.4 * sway + 3.5 * lookX + a.think * 2.3 * sin(2.65 * a.t + phase));
    a.dy = 1.6 * breath + awake * (1.2 * lookY + 1.7 * a.work * sin(5.1 * a.t + phase)) + 3.3 * nod + 4 * a.sleep - 7.5 * hop;
    a.angle = a.tilt * (awake * (0.5 * sway + lookX + 0.54 * a.think * sin(a.t * 2.7) + 0.68 * a.happy * sin(beat * 8)) +
      (a.bit % 2 ? -1 : 1) * (1.18 * a.sleep + 0.44 * nod));
  }

  function decorate(a) {
    const [cx, cy] = a.center;
    out.save();
    out.translate(cx + a.dx, cy + a.dy);
    out.rotate(a.angle);
    out.translate(-cx, -cy);
    out.lineJoin = out.lineCap = 'round';
    // Follow the upper lash on the way down. Switch to the hand-drawn lid
    // before the last sliver of iris would be visible.
    if (a.blink > 0.08) for (const eye of a.eyes) {
      const [x, y, rx, ry] = eye.iris;
      out.save();
      out.fillStyle = eye.shade;
      out.strokeStyle = eye.ink;
      out.lineWidth = eye.width;
      if (a.blink >= 0.48) {
        out.fill(eye.mask);
        out.stroke(eye.lid);
      } else {
        out.clip(eye.mask);
        out.translate(x + Math.sign(x - cx) * 3.5, y);
        out.rotate(a.eyeAngle);
        const rim = ry * (3.8 * a.blink - 1.93);
        const lash = new Path2D();
        lash.moveTo(-2 * rx, 1);
        lash.bezierCurveTo(-rx, rim, rx, rim, 2 * rx, 1);
        const lid = new Path2D(lash);
        lid.lineTo(42, -44);
        lid.lineTo(-42, -44);
        out.fill(lid);
        out.stroke(lash);
      }
      out.restore();
    }
    if (a.happy > 0.01) for (const side of [-1, 1]) {
      out.save();
      out.translate(cx + side * 36, cy + 10 + side * 36 * a.eyeAngle);
      out.scale(1, 0.58);
      const tint = out.createRadialGradient(0, 0, 0, 0, 0, 17);
      tint.addColorStop(0, '#f7626e94');
      tint.addColorStop(1, '#f7626e00');
      out.globalAlpha = a.happy;
      out.fillStyle = tint;
      out.fillRect(-17, -17, 34, 34);
      out.restore();
    }
    a.draw(out, a);
    out.restore();

    const [x, y] = a.crown;
    const markX = max(a.left + 28, min(a.right - 28, x + a.dx + (cy - y) * sin(a.angle)));
    const markY = max(top + 27, y + a.dy - 29);
    out.save();
    out.translate(markX, markY);
    out.lineJoin = out.lineCap = 'round';
    if (a.pat < 1.5) {
      const size = 1.4 * smooth(a.pat / 0.16);
      out.translate(4 * sin(a.pat * 7), -min(12, 12 * a.pat));
      out.scale(size, size);
      out.globalAlpha = 1 - smooth((a.pat - 0.91) / 0.57);
      out.strokeStyle = '#fff';
      out.lineWidth = 4;
      out.stroke(heart);
      out.fillStyle = '#ed537e';
      out.fill(heart);
    } else if (a.state === 'think' && a.pat >= 1.65) {
      const pulse = 0.5 + 0.5 * cos(4.5 * a.age - a.phase);
      const mark = a.bit % 3 === 0 ? bang : question;
      out.rotate(0.18 * sin(a.t * 3 + a.phase));
      out.scale(0.95 + 0.17 * pulse, 0.95 + 0.17 * pulse);
      out.globalAlpha = 0.48 + 0.52 * pulse;
      out.strokeStyle = '#fff';
      out.lineWidth = 12;
      out.stroke(mark);
      out.strokeStyle = a.color;
      out.lineWidth = 7;
      out.stroke(mark);
    } else if (a.sleep > 0.5) {
      const p = (a.t / 3.2 + a.bit * 0.31) % 1;
      out.translate(9 * sin(PI * p), -16 * p);
      out.rotate(-0.26 + 0.19 * sin(2 * PI * p));
      out.globalAlpha = (2 * a.sleep - 1) * sin(PI * p);
      out.lineWidth = 9;
      out.strokeStyle = '#fff';
      out.stroke(zed);
      out.lineWidth = 5;
      out.strokeStyle = a.color;
      out.stroke(zed);
    }
    out.restore();
  }

  function draw(t, dt) {
    let comic = 0;
    for (const a of friends) {
      pose(a, t, dt);
      if (a.comic) comic |= 1 << a.bit;
    }
    if (shown !== comic) paintSource(comic);
    mesh(texture, frame.data);
    // putImageData ignores the canvas clipping path.
    for (const [left, right] of bands) out.putImageData(frame, 0, 0, left, 0, right - left, h);
    if (gpt) {
      const a = dragonActor;
      gpt.draw(t, dt, a.state, a.age, a.pat, a.tracking, a.mx, a.my);
      if (classic) out.drawImage(gpt.canvas, 407.5, -1.13, 276, 295.65);
      else out.drawImage(gpt.canvas, 200, -60);
    }
    for (const a of friends) decorate(a);
  }
  return {element, actors, draw};
}

// The painted silhouettes overlap. Blend adjacent head transforms across a single
// continuous mesh, with fixed paws and local motion for hair, ears and irises.
function companionMesh(actors, w, h, top, scale, bands = [[0, w]]) {
  const cols = w / 4 + 1;
  const offsets = new Float32Array((h / 4 + 1) * cols * 2);
  const ramp = x => x <= 0 ? 0 : x >= 1 ? 1 : x * x * (3 - 2 * x);
  const weight = (x, y, cx, cy, rx, ry) => ramp(1 - ((x - cx) / rx) ** 2 - ((y - cy) / ry) ** 2);
  const hands = top + 278;
  for (const a of actors) {
    const [cx, cy] = a.center;
    const [start, end] = bands.find(([l, r]) => cx * scale >= l && cx * scale < r);
    a.nodes = [];
    a.flex = a.parts.map(() => []);
    for (let j = 0; j <= h / 4; j++) {
      const y = j * 4 / scale + top;
      for (let i = 0; i < cols; i++) {
        const x = i * 4 / scale;
        // Taper the motion to zero one grid cell before each fixed neighbor.
        const fade = (start ? ramp((i * 4 - start - 4) / 16) : 1) * (end < w ? ramp((end - i * 4 - 4) / 16) : 1);
        if (!fade) continue;
        const slot = ramp((x - a.left + 18) / 36) * ramp((a.right - x + 18) / 36);
        const anchor = ramp(x / 21) * ramp((w / scale - x) / 21) * ramp((hands - y) / 29);
        const k = (j * cols + i) * 2;
        if (slot * anchor > 0) {
          let iris = 0;
          for (const eye of a.eyes) {
            const [ex, ey, rx, ry] = eye.iris;
            iris += weight(x, y, ex, ey, rx * 1.5, ry * 1.4);
          }
          a.nodes.push(k, (x - cx) * scale, (y - cy) * scale, slot * anchor * fade, iris * scale * fade);
        }
        for (let p = 0; p < a.parts.length; p++) {
          const [px, py, rx, ry] = a.parts[p];
          const gain = weight(x, y, px, py, rx, ry) * fade;
          if (gain > 0) a.flex[p].push(k, scale * gain);
        }
      }
    }
  }

  return (source, target) => {
    offsets.fill(0);
    for (const a of actors) {
      const m = a.nodes, sin = Math.sin(a.angle), cos = Math.cos(a.angle) - 1;
      for (let i = 0; i < m.length; i += 5) {
        const k = m[i], x = m[i + 1], y = m[i + 2], head = m[i + 3], iris = m[i + 4];
        offsets[k] += (cos * x + sin * y - a.dx * scale) * head - a.gazeX * iris;
        offsets[k + 1] += (cos * y - sin * x - a.dy * scale) * head - a.gazeY * iris;
      }
      const energy = 1 - 0.76 * a.sleep + 0.4 * a.hover + 0.58 * a.happy + 0.22 * a.work;
      for (let p = 0; p < a.parts.length; p++) {
        const [, , , , dx, dy, speed, phase] = a.parts[p];
        const motion = Math.sin(speed * a.t + phase) * energy;
        const points = a.flex[p];
        for (let i = 0; i < points.length; i += 2) {
          const k = points[i], force = motion * points[i + 1];
          offsets[k] -= dx * force;
          offsets[k + 1] -= dy * force;
        }
      }
    }

    // Leave stationary pixels intact, including the bottom row of paws.
    target.set(source);
    for (let y = 0; y < h; y++) {
      const row = (y >> 2) * cols * 2, f = (y & 3) / 4;
      for (let x = 0; x < w; x += 4) {
        const i = row + x / 2, j = i + 2 * cols;
        const u = offsets[i] + (offsets[j] - offsets[i]) * f;
        const v = offsets[i + 1] + (offsets[j + 1] - offsets[i + 1]) * f;
        const du = 1 + (offsets[i + 2] + (offsets[j + 2] - offsets[i + 2]) * f - u) / 4;
        const dv = (offsets[i + 3] + (offsets[j + 3] - offsets[i + 3]) * f - v) / 4;
        if (u === 0 && v === 0 && du === 1 && dv === 0) continue;
        let sx = x + u, sy = y + v;
        for (let b = 0, k = (y * w + x) * 4; b < 4; b++, sx += du, sy += dv, k += 4) {
          if (sx < 0 || sy < 0 || sx >= w - 1 || sy >= h - 1) {
            target[k + 3] = 0;
            continue;
          }
          const ix = sx | 0, iy = sy | 0, ox = sx - ix, oy = sy - iy;
          const p = (iy * w + ix) * 4, q = p + 4 * w;
          // Interpolate premultiplied alpha at the boundary of the painted silhouette.
          const c0 = (1 - ox) * (1 - oy) * source[p + 3], c1 = ox * (1 - oy) * source[p + 7];
          const c2 = (1 - ox) * oy * source[q + 3], c3 = ox * oy * source[q + 7];
          const alpha = c0 + c1 + c2 + c3;
          target[k + 3] = alpha;
          if (alpha > 0) for (let c = 0; c < 3; c++) {
            target[k + c] = (c0 * source[p + c] + c1 * source[p + c + 4] + c2 * source[q + c] + c3 * source[q + c + 4]) / alpha;
          }
        }
      }
    }
  };
}
