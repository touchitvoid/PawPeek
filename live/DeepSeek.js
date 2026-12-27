function rigDeepSeek(group) {
  if (group === 'global') return null;
  const classic = group === 'classic';
  const offset = group === 'chinaSeed' ? 0.5 : 0;
  const [tailX, tailY] = classic ? [262, 99] : [239 + offset, 36];
  const drop = new Path2D('M0 9C-1 6-6 1-5-4C-4-10 4-10 5-4C6 1 1 6 0 9Z');
  const shine = new Path2D('M-2.5-2Q-2.5-4.5-1-5');
  const bubble = new Path2D('M0-7A7 7 0 1 0 0 7A7 7 0 1 0 0-7Z');
  const glint = new Path2D('M-4.4-0.5Q-4-3.9-1-4.4M2.8 3.4L3.6 2.6');

  return {
    center: classic ? [390, 229] : [335 + offset, 170],
    crown: classic ? [380, 92] : [326 + offset, 38],
    color: '#368edf',
    tempo: 0.94,
    tilt: 0.032,
    eyes: [
      {
        iris: classic ? [360, 223.5, 14, 14] : [304 + offset, 165.5, 13.5, 13.5],
        mask: classic
          ? 'M333.6 224L334.5 220L333.5 218L335.5 217Q338 213.5 341 211Q349 204.5 356 204.5L358 203Q368 204 373.5 212C379.5 221 378 232 368 235.5Q350 244 340 234Q334 230 333.6 224Z'
          : 'M280 166L280.5 161L279.8 159.5L282 158Q284 154 287 152L287 150.6L290 150Q295 146 302 145.7L303 144.8Q309 145 313.5 147.5Q322.5 154 322.5 165Q322.5 177 306 180Q291 181 285.5 174Q281 170 280 166Z',
        lid: classic ? 'M339 224Q356 236 372 217M343 226.5L338.5 227.5' : 'M285 166Q300 177 317 160M289 168.4L284.5 169.5',
        skin: ['#ffe1d5', '#fcd2c6'], ink: '#3b1921', width: 3.4
      },
      {
        iris: classic ? [415.5, 210, 10.5, 13] : [360 + offset, 151.5, 11, 13],
        mask: classic
          ? 'M403 203Q404 193 418 190.6Q421 188 421.5 191.8L425 192.5Q432 193 435.8 200L435 206L434 208Q433 219 424 222.5C416 225.5 409 225 405.5 219Q402 214 403 203Z'
          : 'M347.5 145Q349 132.5 363 130.8Q366 130.4 369 132.6Q375 131.5 378 137.5L381 140.5Q379 145 379 151Q378 162 365 165Q350 167 347 155Q346 150 347.5 145Z',
        lid: classic ? 'M407 210Q421 221 431 204.5M428 208.5L432 208' : 'M351 153Q365 159 376 143M373 146.8L377 146.5',
        skin: ['#ffdfd2', '#fbd3c7'], ink: '#3b1921', width: 3.2
      }
    ],
    parts: classic
      ? [
          [237, 96, 25, 39, 1.6, -4, 1.65, 0.3],
          [302, 81, 33, 33, 2.2, 4.6, 1.65, 0.6],
          [261, 116, 43, 37, 2.4, 0.7, 1.65, -0.4],
          [267, 233, 29, 17, -1.2, 2.5, 2.1, 1.2],
          [459, 212, 13, 8, 0.6, 1.3, 2.1, 1.6],
          [286, 191, 27, 21, 1.1, 1.6, 2.1, 0.4]
        ]
      : [
          [211, 30, 26, 39, 1.6, -4, 1.65, 0.3],
          [278, 20, 34, 32, 2.2, 4.6, 1.65, 0.6],
          [239, 52, 42, 37, 2.4, 0.7, 1.65, -0.4],
          [225, 175, 26, 15, -1.2, 2.5, 2.1, 1.2],
          [237, 135, 25, 19, 1.1, 1.6, 2.1, 0.4]
        ],
    draw(g, f) {
      const cycle = f.t % 3.8;
      const splash = Math.min(cycle, f.pat, f.state === 'done' ? f.age : Infinity);
      const energy = 0.4 * f.hover + 0.6 * f.happy + 0.3 * f.work;
      for (let i = 0; i < 3; i++) {
        const foam = i === 0;
        const p = foam ? (cycle - 0.5) / 3.2 : (splash - 0.16 * (i - 1)) / 1.12;
        if (p <= 0 || p >= 1) continue;
        const side = i === 1 ? -1 : 1;
        const lift = Math.sin(Math.PI * p);
        const x = foam ? 7 * Math.sin(6 * p) : side * (6 + 20 * p);
        const y = foam ? 10 + 55 * p : 11 + (i === 1 ? 23 : 16) * lift + 7 * energy * lift;
        const size = (foam ? 1 : i === 1 ? 0.87 : 0.65) * (0.7 + 0.3 * lift);
        g.save();
        g.globalAlpha *= lift * (foam ? 0.82 - 0.5 * f.sleep : 0.9 * (1 - f.sleep));
        g.translate(tailX + x, tailY - y);
        g.scale(size, size);
        if (!foam) g.rotate(side * (0.26 + 1.5 * p));
        g.lineJoin = g.lineCap = 'round';
        g.fillStyle = foam ? 'rgba(150,228,255,0.48)' : '#7cdbff';
        g.strokeStyle = '#2886cb';
        g.lineWidth = 2;
        g.fill(foam ? bubble : drop);
        g.stroke(foam ? bubble : drop);
        g.strokeStyle = '#f6ffff';
        g.stroke(foam ? glint : shine);
        g.restore();
      }
    }
  };
}
