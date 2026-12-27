function rigKimi(group) {
  if (group !== 'china' && group !== 'chinaSeed') return null;
  const offset = group === 'chinaSeed' ? 1 : 0;
  const {sin, cos, PI} = Math;
  const moon = new Path2D('M5 -7C-4 -12 -13 -1 -6 6C0 12 9 7 9 1C6 6 -1 4 -2 -1C-3 -5 1 -8 5 -7Z');
  const rim = new Path2D('M-6 2Q-8 -5 0 -7Q-5 -5 -6 2Z');
  const star = new Path2D('M0 -7Q0 -1 5 0Q0 1 0 7Q0 1 -5 0Q0 -1 0 -7Z');

  function glint(g, x, y, size, light, tint) {
    if (light < 0.02) return;
    g.save();
    g.translate(x, y);
    g.scale(size, size);
    g.globalAlpha *= light;
    g.strokeStyle = tint;
    g.lineWidth = 2.4;
    g.stroke(star);
    g.fillStyle = '#fffdf0';
    g.fill(star);
    g.restore();
  }

  return {
    center: [468 + offset, 176],
    crown: [460 + offset, 43],
    color: '#9775ce',
    tempo: 0.88,
    tilt: 0.032,
    eyes: [],
    parts: [
      [462 + offset, 53, 32, 17, 1.5, -1.6, 1.5, 0],
      [400 + offset, 147, 14, 29, 1.8, 0.7, 1.7, -0.6],
      [396 + offset, 212, 14, 18, 1.6, -1.1, 1.5, -1.2],
      [525 + offset, 210, 13, 19, 1.5, 1, 1.5, -1.6],
      [522 + offset, 136, 10, 16, 0.8, -0.1, 2.25, -0.3],
      [524 + offset, 152, 9, 15, 1.5, -0.2, 2.25, -0.6]
    ],
    draw(g, f) {
      const t = f.t;
      const light = 0.72 + 0.1 * f.hover + 0.18 * f.happy - 0.42 * f.sleep;
      g.translate(offset, 0);
      g.lineJoin = 'round';

      // Stagger the reflections on the crescent and the hanging star.
      const sweep = 1.75 * t;
      glint(g, 479, 87, 1.2, light * Math.max(0, cos(sweep)) ** 4, '#ffce76');
      glint(g, 518, 110, 0.85, light * Math.max(0, cos(sweep - 1.1)) ** 4, '#ffce76');

      const moonX = 505 + 2 * sin(t);
      g.save();
      g.translate(moonX, 27 + 4 * cos(1.3 * t) - 5 * f.happy);
      g.rotate(0.18 * sin(t + 1));
      g.globalAlpha *= light;
      g.strokeStyle = '#80577e';
      g.lineWidth = 2.6;
      g.stroke(moon);
      g.fillStyle = '#ffd587';
      g.fill(moon);
      g.fillStyle = '#fff8df';
      g.fill(rim);
      g.restore();

      for (let i = 0; i < 2; i++) {
        const phase = (0.32 * t + 0.5 * i) % 1;
        const glow = sin(PI * phase);
        const x = moonX + (i ? -19 : 19) + 2 * sin(phase * PI * 2);
        glint(g, x, 47 - 39 * phase, 0.45 + 0.42 * glow, light * glow, i ? '#ae87ed' : '#efab44');
      }
    }
  };
}
