function rigSeed(group) {
  const period = 1.6, omega = 2 * Math.PI / period;
  const bean = new Path2D('M-5.7 1.2C-5.7-2.8-2-5.9 2-5.2C5.4-4.7 6.8-1 4.6 1C3.4 2.1 2 1.4 1 3.2C-0.8 6.4-5.9 5.3-5.7 1.2Z');
  const shine = new Path2D('M-3.4-0.4Q-2.4-3 0.4-3.1');

  return {
    center: [745, 171],
    crown: [784, 19],
    color: '#756fdf',
    tempo: 1.12,
    tilt: 0.034,
    eyes: [
      {
        iris: [715, 166.5, 10.8, 11.5],
        mask: 'M691 172V167.8Q690.6 165 691.3 162L690.4 160Q691.1 158.8 693.6 157.5L692.2 154.7L695.6 154.5L697.3 152.9L696.5 149.8L700 150Q707 146.7 715.3 149Q721 151.4 723.8 156.3C728.1 160.4 730.4 168.4 727.1 173.7Q722.9 178.3 716.1 180H707C700 180 697 176.9 694.6 174.6L693 173.9V173H692V172Z',
        lid: 'M693.7 163.2Q709.4 151.1 724.4 165.4M696 166Q707.2 154.7 721.8 163.6M695 164.8Q707 152.5 722 164',
        skin: ['#fde4db', '#ffd7cd'],
        ink: '#230f16',
        width: 2.9
      }
    ],
    parts: [
      [784, 31, 47, 31, 1.9, -2.3, 2.8, 0.4],
      [813, 81, 21, 39, 1.5, -1.4, 2.8, -0.45],
      [730, 51, 24, 19, -1.1, -2.5, omega, 0.45],
      [777, 61, 24, 18, 1.2, -2.2, omega, 0.05],
      [773, 96, 30, 29, 0.45, -0.75, omega, -0.4]
    ],
    draw(g, f) {
      if (f.sleep >= 1) return;
      const active = Math.max(f.happy, 0.75 * f.work, 0.6 * f.hover, 0.35 * f.think);
      // The bow releases a pair every third bounce at rest. A tap adds a higher arc.
      for (let i = 0; i < 3; i++) {
        const tap = i === 2;
        const beat = 3 + (f.t - 0.35 - i * 0.24) / period;
        const u = tap ? f.pat / 0.82 : (beat % 1) / 0.6;
        const power = tap ? 1 : Math.max(active, beat % 3 < 1 ? 0.57 : 0);
        if (u <= 0 || u >= 1 || power < 0.01) continue;

        const arc = 4 * u * (1 - u);
        const lift = tap ? 45 : 20 + 9 * power - 4 * i;
        const size = (i === 1 ? 0.72 : 1) * Math.min(1, arc * 2);
        g.save();
        g.globalAlpha *= (1 - f.sleep) * power * Math.min(1, 3 * arc);
        g.translate(721 + 5 * i - 25 * u, 31 + 8 * u - lift * arc);
        g.rotate(0.55 - u * 2.4 + i * 0.8);
        g.scale(size, size);
        g.fillStyle = tap ? '#ffd2ef' : i === 1 ? '#a4d9ff' : '#fff0dc';
        g.strokeStyle = '#51458c';
        g.lineWidth = 1.5;
        g.fill(bean);
        g.stroke(bean);
        g.lineCap = 'round';
        g.strokeStyle = '#ffffff';
        g.stroke(shine);
        g.restore();
      }
    }
  };
}
