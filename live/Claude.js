function rigClaude(group) {
  const classic = group === 'classic';
  const [flowerX, flowerY] = classic ? [794, 137] : [562, 82];
  const petal = new Path2D('M0 7.6C-2.2 5-6.5-1-4.6-5Q-3.3-8.1 0-7C3.8-8.4 6-5.1 5-1.2Q4.1 3.1 0 7.6Z');
  const fold = new Path2D('M0 7Q-2.1 2-1-3Q-0.9 1 0.6 3.1Q3.2 1 4.6-2Q4 2 0 7Z');

  return {
    center: classic ? [724, 224] : [497, 168],
    crown: classic ? [732, 90] : [497, 35],
    color: '#df763b',
    tempo: 1.04,
    tilt: 0.035,
    eyes: [],
    // The upper and side petals turn together while the base lags behind.
    parts: classic
      ? [
          [794, 105, 29, 31, 2.6, -0.5, 2.45, 0.9],
          [758, 132, 26, 28, 0.4, -2, 2.45, 0.9],
          [791, 150, 35, 34, -1, 0.6, 2.45, 0.45],
          [695, 138, 37, 36, 0.6, -1.4, 2.8, 0.2],
          [706, 190, 26, 19, 1.5, -1.1, 2.8, -0.5],
          [818, 247, 21, 30, 2.1, -1, 2.25, -1.2]
        ]
      : [
          [562, 50, 28, 30, 2.6, -0.5, 2.45, 0.9],
          [525, 77, 26, 27, 0.4, -2, 2.45, 0.9],
          [559, 95, 34, 33, -1, 0.6, 2.45, 0.45],
          [469, 82, 33, 36, 0.6, -1.4, 2.8, 0.2],
          [480, 133, 25, 19, 1.5, -1.1, 2.8, -0.5],
          [588, 190, 18, 29, 2.1, -1, 2.25, -1.2]
        ],
    draw(g, f) {
      if (f.sleep >= 1) return;
      const burst = f.state === 'done' ? Math.min(f.pat, f.age) : f.pat;
      for (let i = 0; i < 2; i++) {
        const p = i ? burst / 1.8 : ((f.t + 5.6) % 6.8) / 2.7;
        if (p <= 0 || p >= 1) continue;
        const wave = Math.sin(2 * Math.PI * p);
        const x = flowerX + (i ? 5 + 15 * p : -5 - 29 * p) + 4 * wave;
        const y = flowerY - 40 - (i ? 37 : 46) * Math.sin(2.1 * p);
        const size = i ? 0.83 : 1;
        g.save();
        g.globalAlpha *= (1 - f.sleep) * Math.sin(Math.PI * p) * (i ? 1 : 0.8 + 0.2 * f.hover);
        g.translate(x, y);
        g.rotate((i ? 1 : -1) * (0.35 + 2.6 * p + 0.48 * wave));
        g.scale(size * (0.77 + 0.23 * Math.cos(3 * Math.PI * p)), size);
        g.fillStyle = '#fffaf0';
        g.fill(petal);
        g.fillStyle = '#f6cea1';
        g.fill(fold);
        g.strokeStyle = '#a55d36';
        g.lineWidth = 1.45;
        g.lineJoin = 'round';
        g.stroke(petal);
        g.restore();
      }
    }
  };
}
