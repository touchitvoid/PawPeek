function rigMiniMax(group) {
  const seed = group === 'chinaSeed';
  const dx = seed ? 2 : 0;
  const film = new Path2D('M-22-8C-9-16 7-1 22-10V9C7 18-9 3-22 11Z');
  const edges = new Path2D('M-20-6.5C-8-12 7 1 20-6.5M-20 7.5C-8 2 7 15 20 7.5');
  const holes = [2.7, 2.6];
  const frames = [
    new Path2D('M-19-4Q-14-6-8-4.5V5Q-14 3.5-19 5.5Z'),
    new Path2D('M-5.5-4L5.5-1.5V8L-5.5 5.5Z'),
    new Path2D('M8-1Q14 0 19-3.5V6Q14 9 8 8.5Z')
  ];
  const flash = new Path2D('M0-11Q1-2 8.5 0Q1 1 0 11Q-1.5 1-8.5 0Q-1-1 0-11Z');

  return {
    center: [867 + dx, 169],
    crown: [909 + dx, 25],
    color: '#eb773d',
    tempo: 1.09,
    tilt: 0.033,
    eyes: [
      {
        iris: seed ? [839, 155.5, 10, 13] : [838, 155.5, 9.5, 13],
        // The purple curl on the Seed sheet covers the outer lashes.
        mask: seed
          ? 'M824 141Q825.2 139 826.7 137.3L829 137L832 135.6V133.6L836 134.6C846 134 852 142 852.6 151C855 164 847 170 837 169Q830 169 826.6 164Q823.6 156 824 141Z'
          : 'M821.1 146L821 141.5L824.8 140.5L824.3 137.2H828L830.8 135.9L830.5 133.6L835 135C844 135 850 141 851 151C853 164 846 170 837 169Q826 169 824 159Q820.5 155 820 151.8Q817.3 149 821.1 146Z',
        lid: seed ? 'M827 152Q835 161.5 848.5 155.5' : 'M822.5 150.7Q833 161.7 847 155.5M823.7 152Q822 152 820.7 150',
        skin: ['#ffe3d7', '#ffcec3'],
        ink: '#411719',
        width: 3.6
      },
      {
        iris: [895 + dx, 160.5, 12, 14],
        mask: seed
          ? 'M884 151Q885 143 893 141L894 139.8H899L901 139Q908 139.8 913 143L916 143.5L915.5 146.5L918 148L921.5 149L921 152Q925.2 156 925.8 163Q924 168 918 171.8Q911 177.8 901 176.4C886 176 879 166 884 151Z'
          : 'M882 151Q883 143 891 141L892 139.8H897L899 139Q906 139.8 911 143L914 143.5L913.5 146.5L916 148L919.5 149L919 152Q923.2 156 923.8 163Q922 168 916 171.8Q909 177.8 899 176.4C884 176 877 166 882 151Z',
        lid: seed ? 'M887 159Q902 169 920 157M916 159.4Q920 160.6 922 159.3' : 'M885 159Q900 169 918 157M914 159.4Q918 160.6 920 159.3',
        skin: ['#ffe6db', '#ffd0c6'],
        ink: '#411719',
        width: 3.8
      }
    ],
    parts: [
      [859 + dx, 46, 18, 19, -1.1, -1.7, 2.5, 0.3],
      [909 + dx, 34, 21, 20, 1.4, -2.3, 2.5, 0.8],
      [931 + dx, 82, 28, 25, 1.3, -1.2, 2.5, 1.4],
      [971 + dx, 96, 13, 12, 0.6, 2.1, 3.8, 0.6],
      [944 + dx, 139, 14, 17, 1.4, 0.5, 2.9, 1.8],
      [957 + dx, 190, 21, 25, 1.7, -1.1, 2.5, 2.3]
    ],
    draw(g, f) {
      if (f.sleep >= 1) return;
      const active = Math.max(f.happy, f.work, f.hover * 0.8);
      const wave = Math.sin(f.t * 2.5);
      if (active > 0.01) {
        g.save();
        g.globalAlpha *= active * (1 - f.sleep);
        g.translate(855 + dx + 2 * wave, 12 - 11 * active + 2 * f.breath);
        g.rotate(-0.21 + wave * 0.09);
        g.scale(0.75 + active * 0.25, 0.75 + active * 0.25);
        g.fillStyle = '#49333b';
        g.fill(film);
        g.strokeStyle = '#f59b59';
        g.lineWidth = 1.5;
        g.stroke(film);
        g.setLineDash(holes);
        g.strokeStyle = '#fff2cd';
        g.stroke(edges);
        const alpha = g.globalAlpha;
        g.fillStyle = '#ffce75';
        for (let i = 0; i < 3; i++) {
          g.globalAlpha = alpha * (0.73 + 0.27 * Math.cos(5 * f.t - i * 2.1));
          g.fill(frames[i]);
        }
        g.restore();
      }
      const light = Math.max(0, Math.cos(f.t * 1.4)) ** 12;
      const glint = Math.max(light, active * (0.76 + 0.24 * Math.sin(f.t * 7)));
      if (glint < 0.01) return;
      g.save();
      g.globalAlpha *= (1 - f.sleep) * glint;
      g.translate(963 + dx, 91 - 3 * glint);
      g.rotate(0.18 + 0.22 * wave);
      g.scale(glint, glint);
      g.lineJoin = 'round';
      g.strokeStyle = '#d66a2f';
      g.lineWidth = 3.5;
      g.stroke(flash);
      g.fillStyle = '#fff5b5';
      g.fill(flash);
      g.restore();
    }
  };
}
