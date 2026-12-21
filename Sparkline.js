class PulseHistory {
  static charts = new WeakMap();
  static nextGradient = 0;

  constructor() {
    const keys = ['tps', 'firstReplyMs', 'cache', 'sessionTokens', 'contextTokens', 'context', 'input', 'output'];
    this.samples = new Map(keys.map(key => [key, []]));
  }

  record(data) {
    for (const [key, values] of this.samples) {
      const value = data?.[key];
      if (!Number.isFinite(value) || value < 0 || value === values.at(-1)) continue;
      this.samples.set(key, [...values.slice(-31), value]);
    }
  }

  draw(svg, key) {
    const values = this.samples.get(key);
    if (!values?.length) {
      if (svg.firstChild) svg.replaceChildren();
      PulseHistory.charts.delete(svg);
      return 0;
    }

    let chart = PulseHistory.charts.get(svg);
    if (!chart) {
      function element(tag, attrs) {
        const node = svg.ownerDocument.createElementNS('http://www.w3.org/2000/svg', tag);
        for (const [name, value] of Object.entries(attrs)) node.setAttribute(name, value);
        return node;
      }
      const id = 'paw-peek-gradient-' + ++PulseHistory.nextGradient;
      const gradient = element('linearGradient', { id, x2: 0, y2: 1 });
      gradient.append(
        element('stop', { offset: 0, 'stop-color': 'currentColor', 'stop-opacity': .18 }),
        element('stop', { offset: 1, 'stop-color': 'currentColor', 'stop-opacity': 0 })
      );
      const area = element('path', { fill: `url(#${id})` });
      const line = element('path', { fill: 'none', stroke: 'currentColor', 'stroke-width': 1.6,
        'stroke-linecap': 'round', 'stroke-linejoin': 'round' });
      const halo = element('circle', { cx: 185, r: 5, fill: 'currentColor', opacity: .14 });
      const dot = element('circle', { cx: 185, r: 2.6, fill: 'currentColor', stroke: 'var(--paw-panel, white)', 'stroke-width': 1 });
      svg.setAttribute('viewBox', '0 0 190 28');
      svg.replaceChildren(gradient, area, line, halo, dot);
      chart = { area, line, halo, dot };
      PulseHistory.charts.set(svg, chart);
    }
    if (chart.values === values) return values.length;
    chart.values = values;

    const low = Math.min(...values), high = Math.max(...values);
    const ys = values.map(value => high === low ? 14 : 23 - (value - low) / (high - low) * 18);
    // Monotone cubic interpolation keeps the curve inside each pair of readings.
    const slopes = ys.map((y, i) => {
      if (i === 0 || i === ys.length - 1) return 0;
      const a = y - ys[i - 1], b = ys[i + 1] - y;
      return a * b > 0 ? 2 * a * b / (a + b) : 0;
    });
    const step = 180 / Math.max(1, ys.length - 1);
    let path = ys.length > 1 ? `M5 ${ys[0]}` : '';
    for (let i = 1; i < ys.length; i++) {
      const x = 5 + i * step;
      path += ` C${x - 2 * step / 3} ${ys[i - 1] + slopes[i - 1] / 3}` +
        ` ${x - step / 3} ${ys[i] - slopes[i] / 3} ${x} ${ys[i]}`;
    }
    chart.line.setAttribute('d', path);
    chart.area.setAttribute('d', path ? path + ' V28 H5 Z' : '');
    chart.halo.setAttribute('cy', ys.at(-1));
    chart.dot.setAttribute('cy', ys.at(-1));
    return values.length;
  }
}
