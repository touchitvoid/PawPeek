function renderPulse(shadowRoot, data) {
  const doc = shadowRoot.ownerDocument;
  const svgNS = 'http://www.w3.org/2000/svg';
  const valid = n => Number.isFinite(n) && n >= 0;
  const percent = n => !valid(n) ? '—' : n >= .9995 && n < 1 ? '<100%' : (n * 100).toFixed(1) + '%';
  function tokens(n, exact = false) {
    if (!valid(n)) return '—';
    if (n >= 1e6) return (n / 1e6).toFixed(2) + 'M';
    if (exact || n < 1000) return n.toLocaleString('en-US');
    return Math.min(999.9, n / 1000).toFixed(1) + 'k';
  }
  function latency(ms) {
    if (!valid(ms)) return '—';
    if (ms < 1000) return Math.round(ms) + 'ms';
    return (ms / 1000).toFixed(ms < 10000 ? 2 : ms < 100000 ? 1 : 0) + 's';
  }

  let bar = shadowRoot.querySelector('.pulse');
  if (!data) {
    if (bar) bar.hidden = true;
    return;
  }
  if (!bar) {
    const style = doc.createElement('style');
    style.textContent = `
      :host { display:block; width:100%; min-width:0; box-sizing:border-box; }
      .meter { container-type:inline-size; min-width:0; }
      /* Fit the five faces without the transparent space above and below them. */
      .companions { display:block; position:relative; z-index:1; pointer-events:none; user-select:none;
        width:clamp(184px, 46cqi, 252px); max-width:calc(100% - 68px); aspect-ratio:4.5;
        object-fit:cover; object-position:50% 48%; margin:0 auto clamp(-4px, -.75cqi, -2px); }
      @media (max-height:600px) { .companions { width:180px; } }
      @container (max-width:275px) { .companions { width:120px; } }
      .companions:has(+ .pulse[hidden]) { display:none; }
      .pulse:not([hidden]) { display:flex; align-items:center; position:relative;
        /* Match the native working timer's leading-5, py-1.5 and border-border/80. */
        box-sizing:border-box; height:calc(var(--spacing, 4px) * 8 + 2px);
        --limit:calc(100% - clamp(24px, 10cqi, 80px));
        width:max-content; min-width:min(var(--preferred, 714px), var(--limit)); max-width:var(--limit);
        margin-inline:auto; padding:0 5px;
        border:1px solid color-mix(in oklab, var(--color-border, #f1f1f1) 80%, transparent); border-radius:10px;
        color:#606772; background:#fff; user-select:none; white-space:nowrap; direction:ltr;
        font:500 12px/1.2 -apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif; letter-spacing:0; }
      .pulse::after { content:""; position:absolute; inset:0; border:1.5px solid #a1aabb; border-radius:9px;
        pointer-events:none; opacity:.42; transition:opacity 160ms ease, border-color 160ms ease;
        mask:radial-gradient(ellipse 21px 14px at top left,#000 68%,transparent 100%),
             radial-gradient(ellipse 21px 14px at top right,#000 68%,transparent 100%),
             radial-gradient(ellipse 21px 14px at bottom left,#000 68%,transparent 100%),
             radial-gradient(ellipse 21px 14px at bottom right,#000 68%,transparent 100%); }
      :host([data-focused]) .pulse::after { border-color:#8266d3; opacity:1; }
      :host([data-focused]) .speed .mark { color:#7555c8; }
      @media (prefers-reduced-motion:reduce) { .pulse::after { transition:none; } }
      .unit { display:flex; align-items:center; justify-content:center; flex:1 1 auto; min-width:0; height:100%; pointer-events:auto;
        gap:5px; padding:0 10px; box-sizing:border-box; position:relative; }
      .unit + .unit::before { content:""; position:absolute; left:0; height:11px; width:1px; background:#e3e5e9; }
      .value { font-weight:700; font-variant-numeric:tabular-nums; color:#20252b; }
      .firstTime { min-width:4.5ch; text-align:center; }
      .good { color:#087c47; } .warn { color:#af7600; } .bad { color:#ce2e33; } .empty { color:#858a91; }
      .mark { display:block; flex:none; width:13px; height:13px; }
      .io { gap:4px; } .io .value + .mark { margin-left:4px; }
      .compact { display:none }
      @container (max-width:840px) { .pulse { --preferred:644px; } .suffix { display:none; } .unit { padding:0 8px; } }
      @container (max-width:765px) { .unit { padding:0 7px; gap:4px; } }
      @container (max-width:715px) { .pulse { --preferred:524px; } .io { display:none; } }
      @container (max-width:585px) { .pulse { --preferred:456px; } .contextCount,.dot { display:none; } }
      @container (max-width:520px) { .pulse { --preferred:404px; } .speed .mark,.full { display:none; } .compact { display:block; }
        .unit { padding:0 5px; gap:3px; } }
      @container (max-width:470px) { .pulse { --preferred:316px; } .context { display:none; } }
      @container (max-width:370px) { .pulse { --preferred:232px; } .session { display:none; } }
      @container (max-width:275px) { .pulse { --preferred:160px; } .cache { display:none; } }
      @container (max-width:205px) { .unit { padding:0 3px; font-size:11px; } .firstTime { min-width:0; } }
      @container (max-width:175px) { .rate { display:none; } }
    `;
    const box = doc.createElement('div');
    box.className = 'meter';
    bar = doc.createElement('div');
    bar.className = 'pulse';
    bar.setAttribute('role', 'group');
    bar.setAttribute('aria-label', 'Codex 用量');
    const companions = doc.createElement('img');
    companions.className = 'companions';
    companions.alt = '';
    companions.draggable = false;
    companions.onerror = () => companions.remove();
    companions.src = companionArt;
    box.append(companions, bar);
    shadowRoot.append(style, box);

    function unit(name, title) {
      const group = doc.createElement('div');
      group.className = 'unit ' + name;
      group.title = title;
      bar.append(group);
      return group;
    }
    function label(parent, text, cls = '') {
      const span = doc.createElement('span');
      span.className = cls;
      span.textContent = text;
      parent.append(span);
    }
    function icon(parent, path) {
      const svg = doc.createElementNS(svgNS, 'svg');
      svg.setAttribute('class', 'mark');
      svg.setAttribute('viewBox', '0 0 16 16');
      svg.setAttribute('aria-hidden', 'true');
      const shape = doc.createElementNS(svgNS, 'path');
      shape.setAttribute('d', path);
      shape.setAttribute('fill', 'none');
      shape.setAttribute('stroke', 'currentColor');
      shape.setAttribute('stroke-width', '1.6');
      shape.setAttribute('stroke-linejoin', 'round');
      shape.setAttribute('stroke-linecap', 'round');
      svg.append(shape);
      parent.append(svg);
    }
    const speed = unit('speed', '本轮平均 TPS = 本轮输出（含推理）÷ 总耗时，含工具等待。随用量记录更新。');
    icon(speed, 'M1 9h3l2-7 4 12 2-7 1 2h2');
    label(speed, '', 'value tps');
    label(speed, 'TPS', 'rate');
    const first = unit('first', '');
    label(first, '首字');
    label(first, '', 'value firstTime');
    const cache = unit('cache', '最近一次请求的缓存命中率');
    label(cache, '缓存', 'word');
    label(cache, '', 'value hit');
    const total = unit('session', '当前会话累计输入与输出，含缓存');
    label(total, '已用', 'word');
    label(total, '', 'value full');
    label(total, '', 'value compact');
    label(total, 'tokens', 'suffix');
    const context = unit('context', '');
    label(context, '上下文');
    label(context, '', 'value contextCount');
    label(context, '·', 'dot');
    label(context, '', 'value occupied');
    const io = unit('io', '↑ 最近输入　↓ 本轮输出');
    icon(io, 'M8 14V2m-5 5 5-5 5 5');
    label(io, '', 'value input');
    icon(io, 'M8 2v12m-5-5 5 5 5-5');
    label(io, '', 'value output');
  }

  bar.hidden = false;
  const {tps, firstReplyMs, firstTokenMs, cache, sessionTokens, context, contextTokens, input, output} = data;
  const firstGroup = bar.querySelector('.first');
  const firstHint = '本轮开始到首条可见回复开始的耗时，首段消息完成后更新。' +
    (valid(firstTokenMs) ? '模型首个 token 用时 ' + latency(firstTokenMs) + '。' : '');
  if (firstGroup.title !== firstHint) firstGroup.title = firstHint;
  const contextGroup = bar.querySelector('.context');
  const remaining = data.window > 0 && valid(contextTokens) ? Math.max(0, data.window - contextTokens) : null;
  const hint = remaining == null ? '上下文已用量与占用率' : '上下文剩余约 ' + remaining.toLocaleString('en-US') + ' tokens';
  const title = hint + '，剩余 10% 到 30% 为黄，低于 10% 为红';
  if (contextGroup.title !== title) contextGroup.title = title;
  const cacheTone = !valid(cache) ? 'empty' : cache < .5 ? 'bad' : cache < .9 ? 'warn' : 'good';
  const ctxTone = !valid(context) ? 'empty' : context > .9 ? 'bad' : context >= .7 ? 'warn' : 'good';
  function update(key, text, tone = '') {
    const node = bar.querySelector('.' + key);
    const cls = 'value ' + key + (tone ? ' ' + tone : '');
    if (node.getAttribute('class') !== cls) node.setAttribute('class', cls);
    const old = node.textContent;
    if (old === text) return;
    node.textContent = text;
    if (old && node.animate && !doc.defaultView.matchMedia('(prefers-reduced-motion: reduce)').matches) {
      node.animate([{ transform: 'translateY(3px)', opacity: .35 }, { transform: 'translateY(0)', opacity: 1 }],
        { duration: 180, easing: 'ease-out' });
    }
  }
  update('tps', valid(tps) ? tps.toFixed(1) : '—', valid(tps) ? '' : 'empty');
  update('firstTime', latency(firstReplyMs), valid(firstReplyMs) ? '' : 'empty');
  update('hit', percent(cache), cacheTone);
  update('full', tokens(sessionTokens, true), valid(sessionTokens) ? '' : 'empty');
  update('compact', tokens(sessionTokens), valid(sessionTokens) ? '' : 'empty');
  update('contextCount', tokens(contextTokens), ctxTone);
  update('occupied', percent(context), ctxTone);
  update('input', tokens(input), valid(input) ? '' : 'empty');
  update('output', tokens(output), valid(output) ? '' : 'empty');
}
