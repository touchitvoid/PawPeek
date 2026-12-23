// The sprite sheets overlap at the hair, ears and wings. These outlines are in
// original sheet pixels, not the rectangular slots used for drooling faces.
function liveDragon(shadow, variant) {
  const doc = shadow.ownerDocument;
  const win = doc.defaultView;
  const classic = variant.startsWith('classic');
  const cut = new Path2D(
    classic
      ? 'M405 0H685V97L675 100 660 110 641 130 639 138 624 163 633 186 649 202 636 203 650 207 637 220 644 241 667 269 652 270 644 278 644 286 620 298H460L453 282 453 275 447 270 436 269 454 245 453 226 467 222 476 213 476 209 457 194 460 172 447 160 438 141 438 128 428 122 428 113 422 106 405 100Z'
      : 'M200 -35H476V38L454 43 441 48 428 57 406 103 423 134 423 149 438 150 423 168 425 180 448 216 436 217 433 220 419 220 410 224 405 232V240H270V231L266 225 260 222 243 222 236 217 228 216 244 190 238 182 240 169 240 163 229 161 239 149 246 119 246 113 234 101 229 88 230 64 223 42 207 18Z'
  );
  const button = doc.createElement('button');
  button.type = 'button';
  button.className = 'dragon';
  const width = classic ? 1086 : variant.startsWith('all') ? 828 + 1164 : 828;
  button.style.width = (100 * 172) / width + '%';
  button.style.left = (100 * (classic ? 545.5 : 338)) / width + '%';
  const art = doc.createElement('img');
  art.src = companionArt.dragon;
  let rig, raf, last, disposed = false;
  let thread, previous, activity = 'idle', state = 'idle', start = 0;
  let time = 0, pet = -10, tracking = false, mx = 0, my = 0;

  function enter(next) {
    state = next;
    start = time;
  }
  function tick(now) {
    raf = null;
    if (doc.hidden || !button.isConnected || disposed) return;
    const elapsed = last == null ? 0 : now - last;
    if (last == null || elapsed >= 30) {
      const dt = Math.min(0.055, elapsed / 1000);
      time += dt;
      last = now;
      const age = time - start;
      if (state === 'reply' && age > 3.65) enter(activity);
      if (state === 'done' && age > 2.65) enter('idle');
      if (state === 'idle' && age > 12 && !tracking) enter('nap');
      rig.draw(time, dt, state, time - start, time - pet, tracking, mx, my);
    }
    raf = win.requestAnimationFrame(tick);
  }
  function resume() {
    if (rig && !disposed && raf == null && !doc.hidden && button.isConnected) {
      last = null;
      raf = win.requestAnimationFrame(tick);
    }
  }
  function pause() {
    if (raf != null) win.cancelAnimationFrame(raf);
    raf = null;
    tracking = false;
  }
  button.onpointermove = (event) => {
    const rect = button.getBoundingClientRect();
    mx = (2 * (event.clientX - rect.left)) / rect.width - 1;
    my = (2 * (event.clientY - rect.top)) / rect.height - 1;
    tracking = true;
  };
  button.onpointerleave = () => {
    tracking = false;
  };
  button.onmousedown = (event) => event.preventDefault();
  button.onclick = (event) => {
    event.stopPropagation();
    pet = time;
    if (state === 'nap' || state === 'idle') enter('idle');
  };

  return {
    variant,
    pause,
    mount(ctx, drool, alwaysDrool) {
      const strip = ctx.canvas;
      art.decode().then(
        () => {
          if (disposed || !strip.parentNode) return;
          rig = dragonRig(doc, art, drool, classic, cut, alwaysDrool);
          rig.draw(0, 0, state, 0, time - pet, false, 0, 0);
          button.append(rig.canvas);
          // Remove the resting horns and crown. Keep the lower artwork underneath
          // the moving face so tilting away from a neighbor never exposes a seam.
          ctx.save();
          ctx.clip(cut);
          ctx.clearRect(0, 0, strip.width, classic ? 140 : 82);
          ctx.restore();
          strip.parentNode.append(button);
          resume();
        },
        () => {}
      ); // A failed animation texture must leave the static strip intact.
    },
    update(current, nextActivity, data) {
      const language = shadow.host.lang || 'zh-Hans';
      if (button.lang !== language) {
        button.lang = language;
        button.ariaLabel = pulseTranslator(button.lang)('摸摸 GPT');
      }
      if (current !== thread) {
        thread = current;
        previous = null;
        pet = -10;
        enter(nextActivity);
      } else if (nextActivity !== activity) {
        enter(nextActivity === 'idle' ? 'done' : nextActivity);
      }
      activity = nextActivity;
      // The timer also works without the metrics bar. Treat the first log read
      // as a baseline so opening an old conversation doesn't start a reply.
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
      button.remove();
    }
  };
}

// The reference drawing uses a 276 x 274 viewport at (200, -34).
// Only this local mesh moves. All other companions stay on the static strip.
function dragonRig(doc, art, drool, classic, cut, alwaysDrool) {
  const W = 276, H = 274, headroom = 26;
  let nextBlink = 1.6;
  const {sin, cos, PI, abs} = Math;
  const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
  const smooth = (v) => (1 - cos(PI * clamp(v))) / 2;
  const path = (s) => new Path2D(s);
  const eyes = [
    {
      x: 312.4,
      y: 169.4,
      cx: 306,
      cy: 166,
      side: 1,
      edge: path(
        'M-21 -5.6 Q-19 -10 -17 -12.8 L-10 -12.1 L-7 -11.6 L-7.8 -15 Q3 -15.3 9 -12.4 Q15 -6.3 21.6 -1 L20 1 Q19.5 15 12.5 16.5 Q2 17.4 -5 18 Q-14 17.8 -18.8 11 Q-20.6 5 -21 -5.6Z'
      ),
      lock: path('M-27 -6 Q-24 -4 -20 -6 L-18 4 L-21 6 Q-24 5 -29 4 L-29 1.3 Q-25 1 -27 -6Z')
    },
    {
      x: 369.4,
      y: 157,
      cx: 373,
      cy: 154,
      side: -1,
      edge: path(
        'M-19.4 -10.3 Q-15 -12 -10.4 -17.4 L-6 -15.4 L-2.4 -15.7 L-1.2 -11.8 L-.6 -16 Q10 -17 19.8 -8.3 L20.9 -3 Q18.8 -2 18.8 4 Q18 15 10 15.8 Q1 16.8 -8 16.6 Q-14 16 -17 10 Q-19.7 3 -19.4 -10.3Z'
      ),
      lock: path('M-26 -6 Q-22 -4.9 -19 -6 L-17 2 L-19.3 4.4 L-26 2 L-26 -6Z')
    }
  ];
  function layer(extraTop = 0) {
    const c = doc.createElement('canvas');
    c.width = W;
    c.height = H + extraTop;
    const g = c.getContext('2d', {willReadFrequently: true});
    g.setTransform(1, 0, 0, 1, -200, 34 + extraTop);
    return g;
  }
  // Only the output needs the extra space above the horns. Keep the face mesh unchanged.
  const out = layer(headroom);
  const original = layer(),
    skin = layer(),
    face = layer(),
    frame = out.createImageData(W, H);
  const source = (g) => g.drawImage(original.canvas, 200, -34, 276, 274);
  function prepareLids() {
    source(skin);
    for (const {cx, cy, side, edge, lock} of eyes) {
      skin.save();
      skin.translate(cx, cy);
      skin.rotate(-0.174);
      skin.scale(side, 1);
      skin.fillStyle = '#f8f2fa';
      skin.fill(lock);
      skin.strokeStyle = '#f8f2fa';
      skin.lineWidth = 1;
      skin.stroke(lock);
      const color = skin.createLinearGradient(0, -16, 0, 15);
      color.addColorStop(0, '#fcebe9');
      color.addColorStop(0.6, '#fdeeed');
      color.addColorStop(1, '#fce2e3');
      skin.fillStyle = color;
      skin.fill(edge);
      skin.save();
      skin.clip(edge);
      const blush = skin.createRadialGradient(1, 17, 1, 1, 17, 19);
      blush.addColorStop(0, '#ffd2d3');
      blush.addColorStop(1, '#ffd8dc00');
      skin.fillStyle = blush;
      skin.fillRect(-22, -10, 44, 30);
      skin.restore();
      // The original outer lashes cross the hairline.
      skin.lineWidth = 0.72;
      skin.strokeStyle = '#956979';
      skin.stroke(path(side === 1 ? 'M-21 -6 Q-20.6 5 -18.8 11' : 'M-19.4 -9 Q-19.7 3 -17 10'));
      skin.fillStyle = '#fcebe9';
      skin.fill(path(side === 1 ? 'M-9.5 -12.7 L-5.8 -13.5 L-5 -9 L-10 -9Z' : 'M-3 -15.6 H1 V-10 H-3Z'));
      const fringe = path(
        side === 1 ? 'M-10.5 -15 Q-9.1 -12 -7.2 -11.4 L-7.8 -16' : 'M-2.6 -18.1 L-1.6 -14.1 Q-.1 -16 .1 -18.5'
      );
      skin.strokeStyle = '#ad98ac';
      skin.fillStyle = '#f9f4fb';
      skin.lineWidth = 0.53;
      skin.fill(fringe);
      skin.stroke(fringe);
      skin.restore();
    }
  }
  function expression(blink, sleep, speak, delight, breath, thinking = false) {
    const amount = clamp(Math.max(blink, sleep));
    // Switch to the closed drawing before the iris would show as a thin stripe.
    const closed = amount >= 0.49,
      shut = closed ? 0.82 + 0.18 * amount : amount;
    face.clearRect(200, -34, 276, 274);
    face.drawImage(shut > 0.045 ? skin.canvas : original.canvas, 200, -34, 276, 274);
    if (shut > 0.045)
      for (const {cx, cy, side} of eyes) {
        face.save();
        face.translate(cx, cy);
        face.rotate(-0.174);
        face.scale(side, 1);
        // Both lids meet on one curve. The iris keeps its shape as the aperture closes.
        const open = 1 - shut,
          w = 14.65 + 3.05 * open;
        const base = 4.2 + side * 0.85,
          arch = 10.55 + side * 0.85;
        const top = arch * shut + (-12.1 + side * 1.5) * open;
        const bottom = arch * shut + (20.3 + side * 0.7) * open;
        const span = 8.3 + 6.5 * open,
          thick = 3.25 + 2.15 * open;
        const lid = path(
          'M' + -w + ' ' + base + ' C' + -span + ' ' + top + ' ' + span + ' ' + top + ' ' + w + ' ' + base
        );
        if (!closed) {
          const aperture = new Path2D(lid);
          aperture.bezierCurveTo(span, bottom, -span, bottom, -w, base);
          aperture.closePath();
          face.save();
          face.clip(aperture);
          face.save();
          face.setTransform(1, 0, 0, 1, -200, 34);
          source(face);
          face.restore();
          const rim = 0.75 * top + 0.25 * base;
          const shadow = face.createLinearGradient(0, rim, 0, rim + 6);
          shadow.addColorStop(0, '#3111254a');
          shadow.addColorStop(1, '#31112500');
          face.fillStyle = shadow;
          face.fill(aperture);
          face.fillStyle = '#fffaff';
          face.globalAlpha = smooth((rim + 9.1 - side * 1.2) / 3.4);
          face.beginPath();
          face.arc(5.3 - side * 0.3, Math.max(-4.6 + side * 1.3, rim + 2.15), 2.95 * Math.sqrt(open), 0, PI * 2);
          face.fill();
          face.restore();
        }
        lid.bezierCurveTo(
          span - 1.3,
          top - thick * 0.68,
          -span + 0.2,
          top - thick * 1.22,
          -w + 1.1,
          base - thick * 0.74
        );
        lid.quadraticCurveTo(-w - 1.6, base - thick * 0.88, -w - 3.2 - 2 * open, base - thick * 1.25);
        lid.quadraticCurveTo(-w - 2, base - 1.65 * shut, -w, base);
        const ink = face.createLinearGradient(-20, 0, 18, 0);
        ink.addColorStop(0, '#663140');
        ink.addColorStop(0.38, '#361e2e');
        ink.addColorStop(1, '#704052');
        face.fillStyle = ink;
        face.shadowColor = '#b06c6869';
        face.shadowBlur = 1;
        face.shadowOffsetY = 0.8;
        face.fill(lid);
        face.shadowColor = 'transparent';
        face.strokeStyle = '#58253740';
        face.lineWidth = 0.58;
        face.stroke(lid);
        const flush = face.createRadialGradient(1, 14, 1, 1, 14, 13);
        flush.addColorStop(0, '#fa888b44');
        flush.addColorStop(1, '#fa888b00');
        face.fillStyle = flush;
        face.globalAlpha = shut * 0.4;
        face.fillRect(-14, 1, 30, 26);
        face.restore();
      }
    if (sleep > 0.01 || delight > 0.01) {
      for (const {cx, cy, side} of eyes) {
        face.save();
        face.translate(cx, cy);
        face.rotate(-0.174);
        face.scale(side, 1);
        if (delight > 0.01) {
          face.save();
          face.translate(2, 5);
          face.scale(0.65, 0.65);
          face.fillStyle = '#fffbd9';
          face.globalAlpha = clamp(delight);
          face.fill(sparkle);
          face.restore();
        }
        face.translate(4 - 3 * delight, 15 + 5 * delight);
        face.scale(1, 0.51);
        const pink = face.createRadialGradient(0, 0, 2, 0, 0, 16);
        pink.addColorStop(0, '#ff8896');
        pink.addColorStop(1, '#ff829400');
        face.globalAlpha = clamp(sleep * (0.48 - 0.05 * breath) + 0.75 * delight);
        face.fillStyle = pink;
        face.fillRect(-16, -16, 32, 32);
        face.strokeStyle = '#dc6778';
        face.lineWidth = 0.9;
        face.lineCap = 'round';
        face.stroke(path('M-6 4l2.4 -8M-1 4l2.4 -8M4 4l2.4 -8'));
        face.restore();
      }
    }
    if (speak > 0.02) {
      face.save();
      face.translate(345, 183.6);
      face.rotate(-0.18);
      face.fillStyle = '#feeeec';
      face.fill(path('M-11 -4H11V4H-11Z'));
      face.scale(0.94 + delight * 0.31, 0.15 + speak * 0.83 + delight * 0.34);
      face.fillStyle = '#bf6475';
      face.strokeStyle = '#743543';
      face.lineWidth = 1.2;
      const lip = path('M-10 -1 Q-6 1 0 -2 Q6 1 10 -1 C9 12 -9 12 -10 -1Z');
      face.fill(lip);
      face.clip(lip);
      face.fillStyle = '#ffa7a1';
      face.fill(path('M-10 7Q0 1 10 7V11H-10Z'));
      face.restore();
    }
    if (thinking) {
      // The comic eyes touch the left corner of the mouth on both sheets.
      face.save();
      face.translate(345, 185);
      face.scale(0.62, 0.62);
      face.translate(-344, -184);
      face.clip(path('M316 186Q321 180 331 179L350 175L371 173V211H316Z'));
      face.drawImage(drool, xOffset + 315, yOffset + 172 * scale, 57, 40 * scale, 315, 172, 57, 40);
      face.restore();
    }
    return face.getImageData(0, 0, W, H).data;
  }
  // The chin slides behind the cuffs instead of compressing against them.
  const cuffs = path(
    'M260 211Q266 202 278 205Q289 194 304 201Q320 202 324 207Q337 208 349 207Q352 202 366 201Q383 194 395 205Q404 202 416 212V224H260Z'
  );
  const stride = 2,
    cols = W / stride + 1,
    rows = H / stride + 1,
    mesh = [];
  for (let j = 0; j < rows; j++)
    for (let i = 0; i < cols; i++) {
      const x = 200 + (i * stride + 0.5),
        y = -34 + (j * stride + 0.5);
      const side = x < 340 ? -1 : 1,
        reach = side < 0 ? 279 - x : x - 399;
      const wing = smooth((reach + 6) / 56) * smooth((y - 176) / 28);
      const head = 1 - smooth((y - 168) / 37);
      const cheek = smooth((220 - y) / 11) * smooth((78 - abs(x - 338)) / 19);
      // Keep both lips on the same rigid part of the face, above the anchored paws.
      const mouth = smooth((49 - abs(x - 344)) / 14) * smooth((211 - y) / 14);
      const paw = smooth((32 - abs(x - 314)) / 20) * smooth((y - 189) / 14) * smooth((234 - y) / 19);
      const bang = smooth((y - 65) / 64) * smooth((159 - y) / 17) * smooth((60 - abs(x - 339)) / 38);
      const curl = smooth((64 - y) / 19) * smooth((x - 304) / 14) * smooth((367 - x) / 13);
      const pendant = smooth((y - 134) / 45) * smooth((198 - y) / 16) * smooth((19 - abs(x - 410)) / 12);
      const eye = eyes[side < 0 ? 0 : 1],
        u = x - eye.x,
        v = y - eye.y + 0.17 * u;
      const iris = smooth((19 - abs(u)) / 8) * smooth((13 + v) / 9) * smooth((15 - v) / 6);
      mesh.push({x, y, side, wing, head, bang, curl, iris, pendant, cheek, mouth, paw});
    }
  function warp(pixels, dx, dy, angle, gazeX, gazeY, flap, hair, breathe, resting, snuggle, fixedMouth) {
    const ca = cos(angle),
      sa = sin(angle);
    for (const n of mesh) {
      const {x, y, wing, side, bang, curl, iris, pendant, cheek, paw} = n;
      const head = n.head + (1 - n.head) * (fixedMouth ? n.mouth : cheek * resting);
      const u = x - 340 - dx,
        v = y - 177 - dy;
      n.s =
        x -
        200 +
        head * (u * ca + v * sa - x + 340) -
        side * wing * flap * 0.12 -
        bang * hair * 0.28 -
        curl * hair * 1.15 -
        iris * gazeX -
        pendant * hair * 0.68 -
        0.5;
      n.t =
        y +
        34 +
        head * (v * ca - u * sa - y + 177) +
        wing * flap +
        head * (y - 180) * breathe +
        bang * hair * 0.17 -
        curl * hair * 0.48 -
        iris * gazeY +
        paw * 1.5 * snuggle -
        0.5;
    }
    // Bilinear sampling in premultiplied alpha avoids dark fringes along the white hair.
    const target = frame.data;
    for (let y = 0; y < H; y++) {
      const row = (y >> 1) * cols,
        f = (y % 2) * 0.5;
      for (let i = 0; i < cols - 1; i++) {
        const a = mesh[row + i],
          b = mesh[row + i + 1],
          c = mesh[row + i + cols],
          d = mesh[row + i + cols + 1];
        let sx = a.s + (c.s - a.s) * f,
          sy = a.t + (c.t - a.t) * f;
        const ds = (b.s + (d.s - b.s) * f - sx) * 0.5,
          dt = (b.t + (d.t - b.t) * f - sy) * 0.5;
        let k = (y * W + 2 * i) * 4;
        for (let z = 0; z < 2; z++, sx += ds, sy += dt, k += 4) {
          if (sx < 0 || sx >= W - 1 || sy < 0 || sy >= H - 1) {
            target[k + 3] = 0;
            continue;
          }
          const ix = sx | 0,
            iy = sy | 0,
            o = (iy * W + ix) * 4,
            r = o + 4 * W;
          const a0 = pixels[o + 3],
            a1 = pixels[o + 7],
            a2 = pixels[r + 3],
            a3 = pixels[r + 7];
          if (!(a0 | a1 | a2 | a3)) {
            target[k + 3] = 0;
            continue;
          }
          const fx = sx - ix,
            fy = sy - iy;
          const w0 = (1 - fx) * (1 - fy) * a0,
            w1 = fx * (1 - fy) * a1,
            w2 = (1 - fx) * fy * a2,
            w3 = fx * fy * a3;
          const sum = w0 + w1 + w2 + w3;
          target[k + 3] = sum;
          for (let l = 0; l < 3; l++)
            target[k + l] =
              (pixels[o + l] * w0 + pixels[o + 4 + l] * w1 + pixels[r + l] * w2 + pixels[r + 4 + l] * w3) / sum;
        }
      }
    }
    out.clearRect(200, -34 - headroom, W, headroom);
    out.putImageData(frame, 0, headroom);
    if (resting > 0.01) {
      out.save();
      out.clip(cuffs);
      source(out);
      out.restore();
    }
  }
  const sparkle = path('M0 -9Q1 -1 7 0Q1 1 0 9Q-1 1 -7 0Q-1 -1 0 -9Z');
  const heart = path('M0 11C-24 -3 -8 -17 0 -8C8 -17 24 -3 0 11Z');
  const question = path('M-8 -8C-8 -18 9 -18 9 -8C9 -2 0 -2 0 3M0 14v0.1');
  const exclamation = path('M0 -15V3M0 14v0.1');
  function effect(shape, x, y, s, color, opacity = 1, angle = 0) {
    out.save();
    out.translate(x, y);
    out.rotate(angle);
    out.scale(s, s);
    out.globalAlpha = clamp(opacity);
    out.fillStyle = color;
    out.fill(shape);
    out.restore();
  }
  const cloud = path(
    'M-21 1C-25 -5 -21 -13 -15 -13 C-13 -20 -5 -22 0 -18 C7 -23 16 -18 17 -12 C24 -9 25 0 20 5 C21 12 13 18 7 16 C2 22 -8 21 -12 16 C-20 16 -25 8 -21 1Z'
  );
  const zed = path('M-3 -4 Q0 -4.6 3.3 -4 L-3.2 4 Q0 3.4 3.4 4');
  function dream(t, a, breath, snuggle) {
    const x = 439 + 2.2 * sin(t * 1.32),
      y = 31 + 3.3 * breath - 4 * snuggle;
    out.save();
    out.globalAlpha = clamp(a);
    out.lineCap = out.lineJoin = 'round';
    out.fillStyle = '#f9fcff';
    out.strokeStyle = '#8aa1ca';
    out.lineWidth = 1;
    for (const [u, v, r] of [
      [-10, 37, 2.2],
      [-6, 27, 3.9]
    ]) {
      out.beginPath();
      out.arc(x + u, y + v, r * a, 0, PI * 2);
      out.fill();
      out.stroke();
    }
    out.translate(x, y);
    out.rotate(-0.17 + 0.085 * sin(1.75 * t));
    const s = 0.96 * a + 0.07 * snuggle;
    out.scale(s * (1 + 0.025 * breath), s * (1 - 0.04 * breath));
    const blue = out.createRadialGradient(-5, -14, 3, -2, -9, 31);
    blue.addColorStop(0, '#ffffff');
    blue.addColorStop(0.48, '#e3edff');
    blue.addColorStop(0.87, '#afc7f2');
    blue.addColorStop(1, '#89a6de');
    out.fillStyle = blue;
    out.strokeStyle = '#485b8a';
    out.lineWidth = 1.5;
    out.fill(cloud);
    out.stroke(cloud);
    const close = smooth((a - 0.64) * 3);
    for (const side of [-1, 1]) {
      out.save();
      out.scale(side, 1);
      out.translate(7, -0.9);
      out.fillStyle = '#ffabbc';
      out.beginPath();
      out.ellipse(5, 5, 3.6, 1.85, 0, 0, PI * 2);
      out.fill();
      out.strokeStyle = out.fillStyle = '#395992';
      out.lineWidth = 2.25;
      if (close < 0.82) {
        out.beginPath();
        out.ellipse(0, 0, 4.2, 5.8 * (1 - close), 0, 0, PI * 2);
        out.fill();
        out.fillStyle = '#ffffff';
        out.beginPath();
        out.arc(-side * 1.2, -2 * (1 - close), 1.5 * (1 - close), 0, PI * 2);
        out.fill();
      } else {
        out.beginPath();
        out.moveTo(-3.8, 0);
        out.quadraticCurveTo(0, 5 - 9 * snuggle, 3.8, -0.4);
        out.stroke();
      }
      out.restore();
    }
    out.restore();
    for (let i = 0; i < 2; i++) {
      const p = (t * 0.41 + i / 2) % 1,
        scale = 0.86 + 0.76 * p;
      out.save();
      out.translate(x + 11 + 15 * p, y - 20 - 28 * p);
      out.rotate(-0.2 - 0.13 * sin(p * PI));
      out.scale(scale, scale);
      out.lineCap = out.lineJoin = 'round';
      out.globalAlpha = clamp(a * sin(PI * p));
      out.strokeStyle = '#7b87c2';
      out.lineWidth = 2.25;
      out.stroke(zed);
      out.restore();
    }
    effect(sparkle, x - 24, y - 16, 0.68 + 0.18 * sin(3 * t), '#edb54d', a);
  }
  const motion = {};
  function approach(key, goal, speed, dt, drag = 0.9) {
    const p = (motion[key] ??= {x: goal, v: 0});
    const count = Math.ceil(dt * 120);
    for (let i = 0; i < count; i++) {
      p.v += (((goal - p.x) * speed * speed - 2 * drag * speed * p.v) * dt) / count;
      p.x += (p.v * dt) / count;
    }
    return p.x;
  }

  const xOffset = classic ? 207.5 : 0,
    yOffset = classic ? 58 : 0,
    scale = classic ? 0.9855 : 1;
  const outside = new Path2D(cut);
  outside.rect(0, -40, 1100, 404);
  original.imageSmoothingQuality = 'high';
  original.drawImage(art, 206, -2, art.naturalWidth * 0.21, art.naturalHeight * 0.209);
  prepareLids();
  let drooling;
  if (alwaysDrool) {
    source(face);
    face.drawImage(drool, xOffset + 270, yOffset + 124 * scale, 142, 90 * scale, 270, 124, 142, 90);
    drooling = face.getImageData(0, 0, W, H).data;
  }
  const daydream = expression(0, 0, 0, 0, 0, true);
  const still = original.getImageData(0, 0, W, H).data;
  function draw(t, dt, state, age, pat, tracking, mx, my) {
    const loved = pat < 1.65;
    const nap = state === 'nap' && !loved;
    const n = nap ? age : 0;
    const nod = sin(PI * smooth((n - 0.06) / 0.67)) + 0.92 * sin(PI * smooth((n - 0.77) / 0.78));
    const rest = approach('settle', smooth((n - 1.16) / 0.6), 14, dt, 1);
    const snuggle = approach('snuggle', pat < 1.17 ? 1 : 0, 14, dt, 1);
    const nuzzle = snuggle * sin(8.7 * pat);
    const flick = (n + 3.5) % 6.3;
    const twitch = sin(PI * clamp(flick / 0.81)) * (0.6 + 0.4 * sin(flick * 19));
    if (loved) age = pat;
    const celebrate = state === 'done' || loved;
    const sleepy = approach('sleep', nap && (n > 0.84 || (n > 0.13 && n < 0.45)) ? 1 : 0, 17, dt, 1);
    const dreaming = approach('dream', smooth((n - 1.65) / 0.78), 13, dt, 1);
    const smile = approach('happy', celebrate && age < 1.42 ? 1 : 0, 17, dt);
    const thinking = state === 'think' && !loved;
    const think = approach('think', !loved && (state === 'think' || state === 'work') ? 1 : 0, 8, dt);
    const reply = approach('reply', state === 'reply' && !loved ? 1 : 0, 12, dt);
    const hop = celebrate ? sin(PI * smooth((age - 0.06) / 0.63)) + 0.26 * sin(PI * clamp((age - 0.72) / 0.38)) : 0;
    if (celebrate) nextBlink = Math.max(nextBlink, t + 0.65);
    if (t > nextBlink + 0.21) nextBlink = t + 2.9 + Math.random() * 2.2;
    const blink = nap ? 0 : smooth((t - nextBlink) / 0.08) * (1 - smooth((t - nextBlink - 0.08) / 0.13));
    const sightX = ((tracking ? mx : 0.31 * sin(1.73 * t)) * (1 - think) + think * 0.7) * (1 - sleepy);
    const sightY = ((tracking ? my : 0.14 * cos(2 * t)) * (1 - think) - think * 0.84) * (1 - sleepy);
    const x = approach('x', sightX, 9, dt),
      y = approach('y', sightY, 9, dt);
    const gaze = celebrate ? 1 : 1 - smooth(Math.max(sleepy, blink) * 1.6);
    const gx = approach('gx', sightX, 20, dt) * 1.9 * gaze,
      gy = approach('gy', sightY, 20, dt) * 1.15 * gaze;
    const sway = sin(t * 1.52),
      breath = (1 - rest) * sin(2.12 * t) + rest * sin(1.7 * t),
      syllable = 0.54 + 0.32 * sin(15 * t + sin(4.7 * t)) + 0.14 * sin(26 * t);
    const dx = 4.15 * x + (1.26 - 0.6 * rest) * sway + think * 2.7 * sin(2.8 * t) - 2.6 * rest + 3.3 * nuzzle;
    const dy =
      (1.52 - 0.6 * rest) * breath +
      2.2 * y +
      3.7 * nod +
      4.65 * rest -
      8.2 * hop -
      2.95 * reply * syllable -
      1.3 * snuggle;
    // Release the foreground cuffs as the head lifts, before the wake-up hop.
    const resting = Math.max(smooth(n / 0.18), rest) * smooth(dy / 2);
    const angle = approach(
      'angle',
      0.047 * x +
        0.013 * sway +
        think * (0.042 * sin(t * 2.67) + 0.025) +
        smile * 0.036 * sin(7 * t) -
        nod * 0.019 -
        rest * 0.055 +
        nuzzle * 0.056,
      8,
      dt,
      0.71
    );
    const hair =
      approach('hair', (3.1 - rest * 2) * sin(2.95 * t) + dx + dy * 0.54 + twitch * 4, 9.2, dt, 0.49) - dx - dy * 0.54;
    const flap = approach(
      'wing',
      (2.35 - 1.55 * rest) * sin(t * 2.95) +
        reply * 3.2 * sin(t * 9) +
        smile * (6.4 * sin(t * 14) + 4.7) +
        hop * 5 -
        rest * 2.4 +
        twitch * 11.5,
      16,
      dt,
      0.63
    );
    const speak = reply * syllable;
    const comic = alwaysDrool && !thinking && !celebrate && sleepy < 0.49;
    let pixels = still;
    // Keep the original eyes open for both smiles, even if a blink just started.
    if (loved) pixels = expression(0, 0, Math.max(0.65, 0.92 * smile), smile, breath);
    else if (celebrate && smile > 0.01) pixels = expression(0, 0, 0.72 * smile, 0.65 * smile, breath);
    else if (thinking) pixels = blink > 0.045 ? expression(blink, 0, 0, 0, 0, true) : daydream;
    else if (comic) pixels = drooling;
    else if (Math.max(blink, sleepy, speak) > 0.008) pixels = expression(blink, sleepy, speak, 0, breath);
    const fixedMouth = comic || thinking;
    const breathe = fixedMouth ? 0 : breath * 0.005 * (1 - resting);
    warp(pixels, dx, dy, angle, comic ? 0 : gx, comic ? 0 : gy, flap, hair, breathe, resting, snuggle, fixedMouth);
    // The neighboring ears and hair overlap the sides of the dragon.
    out.save();
    out.scale(1, 1 / scale);
    out.translate(-xOffset, -yOffset);
    out.globalCompositeOperation = 'destination-out';
    out.fill(outside, 'evenodd');
    out.restore();

    for (let i = 0; i < 6; i++) {
      const phase = t * 2.1 + i * 2.7;
      effect(
        sparkle,
        338 + (i % 2 ? 1 : -1) * (118 + 12 * sin(i * 7)),
        30 + ((i * 71) % 132) + 4 * sin(phase * 0.53),
        0.52 + 0.21 * sin(phase),
        '#b6a1ef',
        0.5 + 0.32 * sin(phase)
      );
    }
    if (thinking) {
      // Follow the crown, keeping the marks upright and inside the top margin.
      const crown = clamp(340 + dx + 165 * sin(angle), 323, 353);
      for (let i = -2; i <= 2; i++) {
        const pulse = 0.5 + 0.5 * cos(4.5 * age - 2.4 * i);
        const size = (1.62 - 0.12 * abs(i)) * (0.9 + 0.1 * pulse);
        const mark = i % 2 ? exclamation : question;
        out.save();
        out.translate(crown + i * 46, -18 + 2.5 * i * i - 3 * pulse);
        out.rotate(0.21 * i + 0.08 * sin(3 * t + i));
        out.scale(size, size);
        out.globalAlpha = 0.45 + 0.55 * pulse;
        out.lineCap = out.lineJoin = 'round';
        out.strokeStyle = '#fff';
        out.lineWidth = 12;
        out.stroke(mark);
        out.strokeStyle = i % 2 ? '#f06b63' : '#8851d6';
        out.lineWidth = 7.5;
        out.stroke(mark);
        out.restore();
      }
    } else if (state === 'work' && !loved && think > 0.01) {
      for (let i = 0; i < 3; i++) {
        out.beginPath();
        out.arc(424 + 13 * i, 28 - 4 * sin(5 * t - i * 0.9), 3.7 * think, 0, 7);
        out.fillStyle = '#9971cb';
        out.fill();
      }
    }
    if (celebrate)
      for (let i = 0; i < 8; i++) {
        const a = (i - 3.5) * 0.454,
          p = clamp((age - i * 0.046) / 1.12),
          r = 90 + 54 * (1 - (1 - p) ** 3);
        effect(
          sparkle,
          338 + r * sin(a),
          125 - r * cos(a),
          (0.85 + (i % 3) * 0.35) * sin(PI * p),
          i % 2 ? '#ffb73c' : '#9860eb',
          sin(PI * p),
          p * 0.7
        );
      }
    if (loved)
      effect(
        heart,
        347 + 6 * sin(pat * 6),
        21 - pat * 23,
        1.12 * smooth(pat * 5),
        '#f67d9a',
        1 - smooth((pat - 1.02) * 1.6)
      );
    if (dreaming > 0.01) dream(t, dreaming, breath, snuggle);
  }
  return {canvas: out.canvas, draw};
}
