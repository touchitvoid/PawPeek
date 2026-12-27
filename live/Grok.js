function rigGrok(group) {
  const classic = group === 'classic';
  const [rubyX, rubyY] = classic ? [962, 102.5] : [723.5, 46];
  const glint = new Path2D('M0 -8Q1 -1 6 0Q1 1 0 8Q-1 1 -6 0Q-1 -1 0 -8Z');
  const wing = new Path2D('M3 -1Q9 -11 19 -6Q15 -5 16 0Q12 -2 10 3Q7 1 4 4Z');
  const gem = new Path2D('M0 -8L6 0 0 8 -6 0Z');
  const facet = new Path2D('M-5 0L0 -7 1 0Z M1 0L5 0 0 7Z');

  return {
    center: classic ? [930, 231] : [693, 173],
    crown: classic ? [973, 64] : [734, 5],
    color: '#ce4060',
    tempo: 1.12,
    tilt: 0.038,
    eyes: [{
      iris: classic ? [964, 223, 13.5, 14] : [727.5, 165.5, 13, 13],
      mask: classic
        ? 'M945.4 216C945 207 957 201.7 968.6 202.9L975.6 203.5 976 206 982 207.6Q982.6 212.4 989.2 212.8L989 215 987.4 216.5 990.4 220.4 994.3 222.5 989 225.6 987 227.8C978.4 235.4 974 237.9 965 237.9C950 237.8 943.2 228 945.4 216Z'
        : 'M710 158Q713 147 729 146.7L733 145.8 733.5 147.5Q737 148.5 740.5 147.8L740 150 745 150.7 745 153Q748 156.5 753 157.3L753 159.5 751 159.7 753.5 163 757 166 752 169 751 171C745 179 740 181.3 729 180.2C715 179 707.5 173 710 158Z',
      lid: classic
        ? 'M949.5 221.8C957 211.6 976 214 985 222.8Q988 223 991.5 222M980 218.8L983 217.5'
        : 'M713 165.5C721 156 739 157.5 748 167Q751 167 754 166M743 163L746 161.5',
      skin: classic ? ['#ffe2d6', '#ffd0c3'] : ['#fee0d4', '#fed0c4'],
      ink: '#291418',
      width: 5
    }],
    parts: classic
      ? [
          [971, 77, 48, 46, 1.65, -1.9, 2.65, 0.2],
          [871, 111, 32, 30, -1, -2.3, 3.7, 1.6],
          [1037, 133, 33, 34, 1.3, -2.5, 3.7, 2.2],
          [1022, 202, 23, 33, 1.6, 0.65, 2.75, 3.6],
          [1056, 241, 31, 42, 1.55, -0.8, 2.35, 4.1],
          [1037, 275, 29, 22, 2.1, 1.1, 2.35, 3.15]
        ]
      : [
          [731, 20, 48, 47, 1.65, -1.9, 2.65, 0.2],
          [635, 55, 30, 30, -1, -2.3, 3.7, 1.6],
          [799, 80, 32, 34, 1.3, -2.5, 3.7, 2.2],
          [786, 148, 22, 34, 1.6, 0.65, 2.75, 3.6],
          [808, 190, 29, 44, 1.55, -0.8, 2.35, 4.1],
          [790, 223, 27, 20, 2.1, 1.1, 2.35, 3.15]
        ],
    draw(g, f) {
      if (f.sleep >= 1) return;
      const p = Math.min(f.pat, f.state === 'done' ? f.age : Infinity) / 1.85;
      const shine = Math.max(Math.max(0, Math.cos(1.53 * f.t - 0.7)) ** 12, 1 - 4 * p);
      if (shine > 0.01) {
        g.save();
        g.globalAlpha *= shine * (1 - f.sleep);
        g.translate(rubyX - 1.5, rubyY - 2);
        g.rotate(0.25 + 0.3 * shine);
        const size = 0.5 + 0.5 * shine + 0.2 * f.hover;
        g.scale(size, size);
        g.fillStyle = '#fff8ce';
        g.fill(glint);
        g.restore();
      }
      if (p <= 0 || p >= 1) return;
      g.save();
      g.globalAlpha *= Math.min(1, 7 * p, 4 * (1 - p)) * (1 - f.sleep);
      g.translate(rubyX + 59 * (1 - (1 - p) ** 3), rubyY - 75 * p - 9 * Math.sin(Math.PI * p));
      g.rotate(0.2 * Math.cos(Math.PI * p));
      const scale = 0.5 + 0.5 * Math.min(1, 4 * p);
      g.scale(scale, scale);
      g.lineJoin = 'round';
      g.strokeStyle = '#ffcf86';
      g.lineWidth = 1.4;
      g.fillStyle = '#382337';
      const flap = 0.55 * Math.sin(30 * p);
      for (let side = -1; side <= 1; side += 2) {
        g.save();
        g.scale(side, 1);
        g.rotate(flap);
        g.fill(wing);
        g.stroke(wing);
        g.restore();
      }
      g.fillStyle = '#ba2248';
      g.fill(gem);
      g.fillStyle = '#ff94a1';
      g.fill(facet);
      g.stroke(gem);
      g.restore();
    }
  };
}
