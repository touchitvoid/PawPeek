function rigQwen(group) {
  if (group !== 'china' && group !== 'chinaSeed') return null;
  const offset = group === 'chinaSeed' ? 1 : 0;
  const {sin, cos, PI} = Math;
  const glaze = new Path2D('M594 43Q603 58 625 67Q603 61 594 43Z');
  const stem = new Path2D('M0 0C-8 -4 -5 -19 -22 -21M-8 -11Q-16 -15 -23 -8');
  const leaves = new Path2D('M-9 -13Q-12 -24 -6 -28Q-3 -21 -9 -13ZM-18 -12Q-26 -15 -33 -7Q-24 -6 -18 -12Z');
  const flower = new Path2D('M-3 -4C-6 -12 6 -12 3 -4C11 -9 14 2 5 2C12 8 1 14 0 5C-1 14 -12 8 -5 2C-14 2 -11 -9 -3 -4Z');
  const veins = new Path2D('M0 0V-6M0 0L6 -2M0 0L4 5M0 0L-4 5M0 0L-6 -2');

  return {
    center: [599.5 + offset, 170.5],
    crown: [619 + offset, 25],
    color: '#8275db',
    tempo: 0.86,
    tilt: 0.031,
    eyes: [
      {
        iris: [569.1 + offset, 164.7, 10.5, 11.2],
        mask: offset
          ? 'M545.6 162.7Q546.3 158.5 548.5 155.7L547.8 153.4L550.4 153.4L553.5 151.6L552.2 149L557.6 149.3Q567.7 146.7 574.3 151.5C580 155.7 583.1 162.2 582.3 168.9Q581.2 176.4 570.5 177C560 177.5 556.4 175.6 552 172L547.7 168.6Z'
          : 'M544.4 162.7Q545 158.5 547.5 155.7L546.8 153.4L549.4 153.4L552.5 151.6L551.2 149L556.6 149.3Q566.6 146.7 573.3 151.5C578.9 155.7 582 162.2 581.2 168.9Q580.1 176.4 569.5 177C559 177.5 555.4 175.6 551 172L546.6 168.6Z',
        lid: offset ? 'M549.5 164Q560 175.5 578 163.1M554.5 167.6L550.5 168.3' : 'M548.5 164Q559 175.5 577 163.1M553.5 167.6L549.5 168.3',
        skin: ['#fde2d6', '#fbd7cd'],
        ink: '#2c1420',
        width: 3.4
      },
      {
        iris: [626.6 + offset, 153.1, 11.5, 11.7],
        mask: offset
          ? 'M606.7 150Q606.4 146.6 609.4 143.8Q616 135.7 625.9 135.4L627.5 134.7L629.2 135.3Q635.3 135.2 639 137.8L643.3 137.8L642.5 140.6L646.4 142.2L647.2 143.9L649.8 145.4L647.1 148.7Q644 159.7 636.2 163Q630 166.5 620.5 164.8Q607.1 162.6 606.7 150Z'
          : 'M605.8 150Q605.4 146.6 608.4 143.8Q615 135.7 624.9 135.4L626.5 134.7L628.2 135.3Q634.3 135.2 638 137.8L642.3 137.8L641.5 140.6L645.4 142.2L646.2 143.9L648.4 145.4L646.1 148.7Q643 159.7 635.2 163Q629 166.5 619.5 164.8Q606.1 162.6 605.8 150Z',
        lid: offset ? 'M612 156.7Q629 162 643 148M640 150.8L644.2 150.2' : 'M611 156.7Q628 162 642 148M639 150.8L643.2 150.2',
        skin: ['#fde1d6', '#fcd6cb'],
        ink: '#2c1420',
        width: 3.5
      }
    ],
    parts: [
      [564 + offset, 51, 25, 24, 0.9, -0.7, 1.53, 1.12],
      [577 + offset, 111, 24, 31, 0.95, 0.42, 1.53, 0.68],
      [667 + offset, 222 + offset, 12, 12, 1.35, -0.4, 1.53, 0.17],
      // 绳结、坠珠、流苏共用摆动周期，越靠近穗尖越迟跟上。
      [647 + offset, 73, 19, 20, 0.56, 0.22, 2.06, 1.1],
      [651 + offset, 97, 14, 27, 1.22, -0.16, 2.06, 0.75],
      [657 + offset, 125, 13, 18, 2.55, -0.32, 2.06, 0.37]
    ],
    draw(g, f) {
      const t = f.t;
      const pat = f.pat < 1.4 ? sin(PI * f.pat / 1.4) : 0;
      const pulse = Math.max(0, cos(0.84 * t - 2.2)) ** 3;
      const bloom = (1 - f.sleep) * Math.min(1, 0.48 * pulse + 0.5 * f.hover + 0.6 * f.think + 0.42 * f.work + 0.8 * f.happy + pat);
      const shine = 0.55 * (1 - f.sleep) * Math.max(0, sin(1.6 * t)) ** 6 + 0.4 * bloom;
      if (shine > 0.02) {
        g.save();
        g.translate(offset, 0);
        g.globalAlpha *= shine;
        g.fillStyle = '#fff9e3';
        g.fill(glaze);
        g.restore();
      }
      if (bloom < 0.02) return;

      // 让帽顶的青花纹沿帽沿舒展，枝根始终贴着瓷帽。
      g.translate(591 + offset, 40);
      g.rotate(0.07 * sin(1.9 * t) + 0.08 * f.breath);
      const scale = 0.66 + 0.34 * bloom;
      g.scale(scale, scale);
      g.globalAlpha *= bloom;
      g.lineCap = g.lineJoin = 'round';
      g.strokeStyle = '#5856b3';
      g.lineWidth = 2;
      g.stroke(stem);
      g.fillStyle = '#929de9';
      g.fill(leaves);
      g.stroke(leaves);
      g.translate(-22, -21);
      g.rotate(0.28 * sin(1.9 * t - 0.7) + 0.45 * pat);
      g.fillStyle = '#f3f4ff';
      g.fill(flower);
      g.stroke(flower);
      g.lineWidth = 1.6;
      g.strokeStyle = '#8492de';
      g.stroke(veins);
      g.beginPath();
      g.arc(0, 0, 2.4, 0, 2 * PI);
      g.fillStyle = '#f4be6c';
      g.fill();
    }
  };
}
