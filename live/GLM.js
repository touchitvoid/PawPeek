function rigGLM(group) {
  if (group !== 'china' && group !== 'chinaSeed') return null;
  const {sin, cos, PI} = Math;
  const glint = new Path2D('M0 -7Q1 -1 6 0Q1 1 0 7Q-1 1 -6 0Q-1 -1 0 -7Z');
  const ring = new Path2D('M-13 -3Q-15 4 -9 10M12 -6Q16 0 12 7');
  const bubble = new Path2D(
    'M-14 0a14 14 0 1 0 28 0a14 14 0 1 0 -28 0Z' +
    'M-12 17a3 3 0 1 0 6 0a3 3 0 1 0 -6 0ZM-15 23a1.5 1.5 0 1 0 3 0a1.5 1.5 0 1 0 -3 0Z'
  );
  const paw = new Path2D(
    'M-6 4C-3 -3 3 -3 6 4C8 11 2 7 0 7C-2 7 -8 11 -6 4Z' +
    'M-9 -1a2.1 3 -28 1 0 4 -2a2.1 3 -28 1 0 -4 2Z' +
    'M-5 -6a2.2 3.2 -12 1 0 4.4 -1a2.2 3.2 -12 1 0 -4.4 1Z' +
    'M1 -7a2.2 3.2 12 1 0 4.4 1a2.2 3.2 12 1 0 -4.4 -1Z' +
    'M5 -3a2.1 3 28 1 0 4 2a2.1 3 28 1 0 -4 -2Z'
  );
  const shine = new Path2D('M-11 -3Q-10 -9 -5 -10Q-9 -7 -11 -3Z');

  return {
    center: [157, 182],
    crown: [160, group === 'chinaSeed' ? 5 : 6],
    color: '#6578c7',
    tempo: 0.81,
    tilt: 0.032,
    eyes: [
      {
        iris: [127.5, 180, 12, 10],
        mask: 'M101.5 174.5Q112 169.5 133 165L136.5 165Q139 167 142.5 169.5C143 178 144 185 133 190Q125 192 113 189Q106 187 102 181Z',
        lid: 'M105.5 181Q120.5 187 137.5 174M112 182.5L109.5 185',
        skin: ['#ffdfd1', '#ffdbce'],
        ink: '#391516',
        width: 3.3
      },
      {
        iris: [181.5, 165.5, 10.5, 9.5],
        mask: 'M168 160.5L169.5 155.5Q180 151.5 195 149.5L197 149.2L201.7 151.5Q202 157 199 164Q193 176 181 176.5Q171 177 167 162Z',
        lid: 'M172 165Q187 170 198 157.5M194 161.5L197 163',
        skin: ['#ffded1', '#ffdacb'],
        ink: '#391516',
        width: 3.3
      }
    ],
    parts: [
      [53, 36, 41, 51, -3.5, 1.5, 2.35, 0.5],
      [160, 15, 29, 41, 2.8, 1.2, 2.68, 2.45],
      [114, 86, 66, 35, 0.35, 0.8, 1.45, 1.2],
      [70, 138, 25, 24, 1.5, 0.45, 2.65, 2.05],
      [25, 172, 24, 35, -1.8, 1.25, 1.9, 1.3]
    ],
    draw(g, f) {
      const tap = f.state === 'done' ? Math.min(f.age, f.pat) : f.pat;
      const flash = Math.max(0, cos(1.55 * f.t)) ** 10;
      const light = (1 - f.sleep) * Math.max(flash * 0.75, f.happy, f.hover * 0.65, 1 - tap);
      if (light > 0.01) {
        const swing = sin(2.65 * f.t + 2.05);
        g.save();
        g.translate(66 + 1.5 * swing, 133 + 0.45 * swing);
        g.globalAlpha *= light;
        g.rotate(0.32 * swing);
        g.fillStyle = '#f8fcff';
        g.fill(glint);
        g.restore();
      }
      if (tap < 0.8 && f.sleep < 1) {
        const u = tap / 0.8;
        g.save();
        g.translate(70, 138);
        g.scale(1 + 0.5 * u, 1 + 0.5 * u);
        g.globalAlpha *= (1 - f.sleep) * sin(PI * u);
        g.lineCap = 'round';
        g.lineWidth = 1.8;
        g.strokeStyle = '#d4e7ff';
        g.stroke(ring);
        g.restore();
      }
      if (f.sleep > 0.01) {
        g.save();
        g.translate(101 + 2 * sin(f.t), 15 - 3 * f.breath);
        g.rotate(-0.14 + 0.1 * sin(1.3 * f.t));
        g.globalAlpha *= 0.86 * f.sleep;
        g.lineWidth = 1.7;
        g.strokeStyle = '#59577e';
        g.fillStyle = '#d9eeff';
        g.fill(bubble);
        g.stroke(bubble);
        g.fillStyle = '#7578bb';
        g.fill(paw);
        g.fillStyle = '#ffffff';
        g.fill(shine);
        g.restore();
      }
    }
  };
}
