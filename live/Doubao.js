function rigDoubao(group) {
  if (group !== 'china') return null;
  const {sin, cos} = Math;
  const sheen = new Path2D('M687 77Q701 59 723 55Q705 61 687 77ZM698 86Q706 77 716 74Q705 80 698 86ZM707 101Q715 89 725 87Q716 91 707 101Z');
  const yarn = new Path2D('M-10 0C-10 -13 9 -14 10 -1C12 12 -10 14 -10 0Z');
  const winding = new Path2D('M-9 -3Q0 -3 5 8M-10 1Q-3 1 1 9M-2 -9Q5 -7 9 -2M-1 -1Q2 -5 7 -6M3 4Q6 0 10 -1');
  const light = new Path2D('M-7 -5Q-5 -8 -2 -8M-7 -1Q-3 -1 0 3M3 0Q5 -2 7 -2');
  const thread = new Path2D('M5 7C13 13 22 8 27 1C34 -9 23 -11 21 -5C16 -12 9 -5 15 1Q18 4 22 5');

  return {
    center: [752, 174],
    crown: [744, 40],
    color: '#ec4051',
    tempo: 0.92,
    tilt: 0.034,
    eyes: [
      {
        iris: [724.5, 169, 11.5, 12],
        mask: 'M704 160C708 145 726 143 734 156Q739 165 737 174C735.5 182 727 183 719 182.5Q709 182 704 173Z',
        lid: 'M705.8 168.7Q718.5 178.5 733 167',
        skin: ['#fee2d7', '#fecfc3'],
        ink: '#351c22',
        width: 3.4
      },
      {
        iris: [780.5, 158, 12, 12],
        mask: 'M762 157C758.5 145 767 134 783 136Q795 135 800 144L804 146.5V149Q802 150 801 153Q798 169 783 171Q763 171 762 157Z',
        lid: 'M767 162Q783 170 799 153',
        skin: ['#fedfd4', '#fdd0c6'],
        ink: '#351c22',
        width: 3.4
      }
    ],
    parts: [
      [741, 55, 34, 17, 1.1, -1.1, 1.55, 1.2],
      [706, 100, 22, 31, 1.25, 0.5, 1.55, 0.74],
      [695, 170, 9, 30, 1.4, 0.8, 1.55, 0.22],
      [803, 189, 6, 10, -0.75, 0.55, 1.55, 0.45],
      [711, 208, 9, 10, -0.6, 0.8, 2.25, -0.2],
      [701, 205, 11, 12, -1.45, 2.05, 2.25, -0.76]
    ],
    draw(g, f) {
      const t = f.t;
      const glow = Math.max(0, cos(0.96 * t)) ** 5;
      const warmth = (1 - f.sleep) * Math.min(1, 0.55 * glow + 0.78 * f.hover + f.happy + 0.5 * f.work);
      g.save();
      g.globalAlpha *= 0.12 + 0.25 * warmth + 0.08 * f.breath;
      g.fillStyle = '#ffdec5';
      g.fill(sheen);
      g.restore();
      if (warmth < 0.02) return;

      g.globalAlpha *= warmth;
      g.translate(699 + 2 * sin(t), 35 + 3 * sin(2 * t) - 7 * warmth);
      const size = 0.8 + 0.2 * warmth;
      g.scale(size, size);
      g.lineCap = g.lineJoin = 'round';
      g.strokeStyle = '#fff2dd';
      g.lineWidth = 4;
      g.stroke(thread);
      g.strokeStyle = '#e63a49';
      g.lineWidth = 2.4;
      g.stroke(thread);
      g.rotate(0.32 * sin(2 * t) + 0.16 * f.mx);
      g.fillStyle = '#f64451';
      g.fill(yarn);
      g.strokeStyle = '#842238';
      g.stroke(yarn);
      g.strokeStyle = '#b41835';
      g.lineWidth = 1.9;
      g.stroke(winding);
      g.strokeStyle = '#ffbc98';
      g.lineWidth = 1.7;
      g.stroke(light);
    }
  };
}
