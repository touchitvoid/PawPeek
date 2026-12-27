function rigMiMo(group) {
  if (group !== 'china' && group !== 'chinaSeed') return null;
  const seed = group === 'chinaSeed';
  const dx = seed ? 2 : 0;
  const {cos, sin, PI} = Math;
  const glint = new Path2D('M0 -6Q0.9 -1.1 5 0Q0.9 0.8 0 6Q-0.8 1 -5 0Q-0.8 -1 0 -6Z');
  const petals = [
    new Path2D('M1086 98C1084 95 1088 90 1090 92C1092 94 1089 94 1088 97Q1087 99 1086 98Z'),
    new Path2D('M1095 106C1096 103 1102 101 1103 104C1103 106 1100 105 1097 107Q1095 108 1095 106Z'),
    new Path2D('M1090 114C1090 111 1095 114 1096 118Q1096 121 1093 118Q1090 116 1090 114Z'),
    new Path2D('M1077 117C1075 115 1080 110 1082 112Q1083 113 1080 115Q1079 118 1077 117Z'),
    new Path2D('M1073 102C1071 99 1077 97 1080 101Q1081 103 1078 102Q1076 101 1073 102Z')
  ];

  return {
    center: [1054 + dx, 176],
    crown: [1050 + dx, 31],
    color: '#ee812b',
    tempo: 1.15,
    tilt: 0.035,
    eyes: [
      {
        iris: [seed ? 1027.8 : 1026, 171, 11.5, 12],
        mask: seed
          ? 'M1000 175Q1003.5 172 1003.5 167L1005.5 165L1004 162L1008 162L1010 159.5L1007 157H1014V153.5C1023 151.5 1033 152.5 1038 161Q1047 181 1030 184C1017 186 1011 182 1007.5 177.5Z'
          : 'M998 175Q1001.5 172 1001.5 167L1003.5 165L1002 162L1006 162L1008 159.5L1005.5 157H1012V153.5C1021 151.5 1031 152.5 1036 161Q1046 181 1028 184C1015 186 1009 182 1005.5 177.5Z',
        lid: seed ? 'M1007 171Q1020 182 1036 167.5M1012 174L1007 174.5' : 'M1005 171Q1018 182 1034 167.5M1010 174L1005 174.5',
        skin: ['#ffe1d6', '#ffd4ca'],
        ink: '#3d1718',
        width: 3.25
      },
      {
        iris: [seed ? 1082.9 : 1081, 159.5, 12, 12],
        mask: seed
          ? 'M1065.5 155Q1069 142 1080 140.5L1084 139.5Q1092 139.5 1099 145L1103 144L1102 148L1105 150L1110.5 150.5L1106 156Q1102 173 1083 173.3C1070 173.3 1065.5 167 1065.5 155Z'
          : 'M1064 155Q1067 142 1078 140.5L1082 139.5Q1090 139.5 1097 145L1101.5 144L1100 148L1103 150L1108.5 150.5L1104 156Q1100 173 1081 173C1068 173 1064 167 1064 155Z',
        lid: seed ? 'M1071 161Q1089 171 1102 154M1098 158L1102.5 157' : 'M1069 161Q1087 171 1100 154M1096 158L1100.5 157',
        skin: ['#ffe3d7', '#ffd4ca'],
        ink: '#3d1718',
        width: 3.25
      }
    ],
    parts: [
      // 左耳下缘与邻居相接，弹动集中在折弯处。
      [1009 + dx, 38, 32, 23, -0.65, -1.8, 4.5, 0.72],
      [990 + dx, 51, 27, 23, -1.3, -3.9, 4.5, 0.35],
      [1094 + dx, 38, 33, 24, 0.75, -2, 4.5, 2.65],
      [1127 + dx, 65, 31, 28, 1.65, -5.1, 4.5, 2.26],
      [1138 + dx, 183, 21, 29, 0.4, 1.7, 2.8, 1.2]
    ],
    draw(g, f) {
      if (f.sleep >= 1) return;
      const alpha = g.globalAlpha * (1 - f.sleep);
      const light = 0.52 + 0.2 * f.hover + 0.28 * f.happy;
      const phase = f.t * 1.9;
      const pulse = Math.max(0, cos(phase + 0.8)) ** 4;
      const tap = f.pat < 0.8 ? sin(PI * f.pat / 0.8) : 0;
      g.translate(dx, 0);
      g.fillStyle = '#fffadb';
      for (let i = 0; i < petals.length; i++) {
        const shine = Math.max(0, cos(phase - i * 2 * PI / petals.length)) ** 5;
        const flash = 1 - (f.pat * 8 - i - 1) ** 2;
        const opacity = alpha * Math.max(light * shine, flash);
        if (opacity <= 0.02) continue;
        g.globalAlpha = opacity;
        g.fill(petals[i]);
      }

      const glow = Math.max(light * pulse, tap);
      const size = 0.55 + 0.65 * glow;
      g.translate(1087.5, 107.5);
      g.rotate(-0.16 + 0.24 * sin(phase) + 0.5 * tap);
      g.scale(size, size);
      g.globalAlpha = alpha * (0.18 + 0.82 * glow);
      g.lineJoin = 'round';
      g.lineWidth = 1.8;
      g.strokeStyle = '#ed8426';
      g.stroke(glint);
      g.fill(glint);
    }
  };
}
