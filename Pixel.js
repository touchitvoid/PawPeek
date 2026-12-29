const pulseMetrics = {
  tps: ['输出速度', '本轮平均', 'tok/s', 'M1 9h3l2-7 4 12 2-7 1 2h2'],
  firstReplyMs: ['首字延迟', '首条可见回复', '', 'M8 3.5a5.5 5.5 0 1 1 0 11 5.5 5.5 0 0 1 0-11ZM6 1h4M8 6v3l2 1'],
  cache: ['缓存命中率', '最近一次请求', '%', 'M14 7a6 6 0 1 0-1 4M14 3v4h-4M5.5 8l2 2 3-3.5'],
  sessionTokens: ['累计用量', '当前会话', 'tokens', 'M1.5 5 8 1.5 14.5 5 8 8.5ZM1.5 8 8 11.5 14.5 8M1.5 11 8 14.5 14.5 11'],
  contextTokens: ['上下文用量', '最近一次请求', 'tokens', 'M2 2.5h12v9H8l-4 3v-3H2ZM5 6h6M5 8.5h3'],
  context: ['上下文占用率', '当前会话', '%', 'M6 2a6 6 0 1 0 8 8H6ZM9 1.5V7h5.5A5.5 5.5 0 0 0 9 1.5Z'],
  input: ['输入量', '最近一次请求', 'tokens', 'M8 14V2m-5 5 5-5 5 5'],
  output: ['输出量', '本轮累计', 'tokens', 'M8 2v12m-5-5 5 5 5-5'],
  turns: ['对话轮数', '当前会话，含进行中和已中断的轮次', '', 'M2 5h12l-3-3M14 11H2l3 3'],
  compactions: ['上下文压缩次数', '当前会话', '', 'M2 2l4.5 4.5M2 6.5h4.5V2M14 14l-4.5-4.5M14 9.5H9.5V14']
};
const pulseFields = Object.keys(pulseMetrics);

function pulseTranslator(language) {
  const messages = typeof meterLocales === 'undefined' ? null : meterLocales[language];
  return (key, values) => {
    const text = messages?.[key] ?? key;
    return values ? text.replace(/\{(\w+)\}/g, (_, name) => values[name]) : text;
  };
}

function pulseIcon(parent, path) {
  const doc = parent.ownerDocument;
  const svgNS = 'http://www.w3.org/2000/svg';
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
  return shape;
}

function contextRing(svg, fraction) {
  if (fraction == null) {
    svg.removeAttribute('data-progress');
    return;
  }
  if (svg.dataset.progress === String(fraction)) return;
  if (!svg.querySelector('circle')) {
    const track = svg.ownerDocument.createElementNS(svg.namespaceURI, 'circle');
    track.setAttribute('cx', '8');
    track.setAttribute('cy', '8');
    track.setAttribute('r', '6.4');
    const arc = track.cloneNode();
    arc.setAttribute('pathLength', '1');
    arc.setAttribute('transform', 'rotate(-90 8 8)');
    svg.append(track, arc);
  }
  svg.dataset.progress = fraction;
  svg.lastElementChild.setAttribute('stroke-dasharray', fraction + ' 1');
}

function companionGroups(key) {
  return key === 'all' ? ['global', 'china'] : key === 'allSeed' ? ['global', 'chinaSeed'] : [key];
}

// The same character can occupy different slots in the classic and regional strips.
function companionSlots(group) {
  return group === 'classic' ? [[0, 5, 1, 2, 3], [0, 270, 466, 637, 827, 1086]] :
    group === 'global' ? [[0, 1, 2, 3], [0, 255, 415, 597, 828]] :
    [[4, 5, 6, 7, 8, 9, 10], [0, 245, 400, 529, 669, 811, 960, 1164]];
}

function companionStrip(doc, group, mask, cast) {
  const image = doc.createElement('img');
  image.alt = '';
  image.draggable = false;
  image.onerror = () => { image.hidden = true; };
  image.src = companionArt[group];
  if (!mask && !cast) return image;

  const [members, edges] = companionSlots(group);
  if (cast && !members.some(bit => cast.liveMask & (1 << bit))) cast = null;
  const overlay = members.some(bit => mask & (1 << bit));
  if (!overlay && !cast) return image;
  // The dragon also uses the drool sheet while thinking, regardless of the saved expression.
  const dragon = (cast?.liveMask & 2) && members.includes(1);
  const layer = overlay || dragon ? doc.createElement('img') : null;
  if (layer) layer.src = companionArt[group + 'Drool'];
  Promise.all([image.decode(), layer?.decode().then(() => layer, () => null)]).then(([, drool]) => {
    if (!image.parentNode) return; // A newer selection has already replaced this strip.
    const canvas = doc.createElement('canvas');
    canvas.width = image.naturalWidth;
    canvas.height = image.naturalHeight;
    canvas.setAttribute('aria-hidden', 'true');
    const ctx = canvas.getContext('2d');
    if (!ctx) return;
    ctx.drawImage(image, 0, 0);
    if (overlay && drool) {
      ctx.save();
      members.forEach((bit, i) => {
        if (mask & (1 << bit)) ctx.rect(edges[i], 0, edges[i + 1] - edges[i], canvas.height);
      });
      ctx.clip();
      ctx.drawImage(drool, 0, 0);
      ctx.restore();
    }
    image.replaceWith(canvas);
    cast?.mount(canvas, image, drool, group, members, edges, drool ? mask : 0);
  }, () => {}); // The other group can still render if this image fails.
  return image;
}

function renderPulse(shadowRoot, data, variant = 'classic', fields = pulseFields, styles = {}, cast = null, kind = 'codex') {
  const doc = shadowRoot.ownerDocument;
  const hub = kind === 'antigravity';
  const harness = kind === 'deepseek';
  const language = shadowRoot.host.lang || 'zh-Hans';
  const tr = pulseTranslator(language);
  const valid = n => Number.isFinite(n) && n >= 0;
  const awaitingRecord = data?.turnActive ? '…' : '—';
  const percent = n => !valid(n) ? '—' : n >= .9995 && n < 1 ? '<100%' : (n * 100).toFixed(1) + '%';
  function tokens(n, exact = false) {
    if (!valid(n)) return '—';
    if (n >= 1e6) return (n / 1e6).toFixed(2) + 'M';
    if (exact || n < 1000) return n.toLocaleString('en-US');
    return Math.min(999.9, n / 1000).toFixed(1) + 'k';
  }
  function latency(ms) {
    if (!valid(ms)) return awaitingRecord;
    if (ms < 1000) return Math.round(ms) + 'ms';
    return (ms / 1000).toFixed(ms < 10000 ? 2 : ms < 100000 ? 1 : 0) + 's';
  }

  let bar = shadowRoot.querySelector('.pulse');
  if (!data && fields.length) {
    if (bar) bar.parentElement.hidden = true;
    return;
  }
  if (!bar) {
    const style = doc.createElement('style');
    const dark = `
      color-scheme:dark;
      --paw-surface:#25262a; --paw-border:#494b54; --paw-corner:#969bad; --paw-divider:#484a53;
      --paw-label:#c2c5d0; --paw-value:#f5f5f8; --paw-hover:rgb(137 113 207 / 20%);
      --paw-focus:#b69aff; --paw-ring:#c9b7ff; --paw-speed:#baa4ff;
      --paw-panel:#2e2f35; --paw-panel-border:#50515c; --paw-text:#f0eff6; --paw-muted:#b6b8c5;
      --paw-shadow:#0005; --paw-shadow-small:#0003;
      --paw-good:#65dda4; --paw-warn:#ffca69; --paw-bad:#ff8589; --paw-empty:#aeb1bf; --paw-trend:#bdaaff;
      --paw-upgrade:#bdaaff; --paw-upgrade-hover:#cdbfff; --paw-upgrade-text:#241947;
    `;
    style.textContent = `
      :host { display:block; width:100%; min-width:0; box-sizing:border-box; color-scheme:light;
        --paw-good:#219b61; --paw-warn:#af7600; --paw-bad:#ce2e33; --paw-empty:#858a91; --paw-trend:#7861c9; }
      :host([data-theme="dark"]) { ${dark} }
      @media (prefers-color-scheme:dark) {
        :host(:not([data-theme="light"])) { ${dark} }
      }
      .meter { container-type:inline-size; min-width:0; --scale:var(--paw-companion-scale, 1); }
      .companions { display:flex; align-items:flex-end; position:relative; z-index:1; pointer-events:none; user-select:none;
        width:max-content; max-width:calc(58cqi * var(--scale)); margin:0 auto clamp(-4px, -.75cqi, -2px); }
      .companions > :is(img,canvas) { min-width:0; max-height:calc(58px * var(--scale)); }
      .ensemble { position:absolute; inset:0; }
      .companions[data-variant^="all"]:not(:has(img[hidden])) { --split:calc(100% * 828 / (828 + 1164)); }
      .ensemble[data-group="global"] { right:calc(100% - var(--split, 100%)); }
      .ensemble:not([data-group="global"]) { left:var(--split, 0); }
      .ensemble canvas { position:absolute; left:0; bottom:0; width:100%; height:125%; pointer-events:none; }
      .ensemble button { position:absolute; inset-block:0; padding:0; border-radius:30%; }
      /* Only the original artwork has transparent padding above and below the faces. */
      .companions[data-variant="classic"] { --width:clamp(184px, 46cqi, 252px);
        width:calc(min(var(--width), 100% - 68px) * var(--scale)); max-width:calc(100% - 24px); aspect-ratio:4.5; }
      .companions[data-variant="classic"] > :is(img,canvas) { width:100%; height:100%; object-fit:cover; object-position:50% 48%; }
      .companions[data-variant="classic"] .ensemble canvas { height:calc(100% * 300 * 4.5 / 1086); }
      @media (max-height:600px) {
        .companions > :is(img,canvas) { max-height:calc(40px * var(--scale)); }
        .companions[data-variant="classic"] { --width:180px; }
      }
      @container (max-width:275px) { .companions[data-variant="classic"] { --width:120px; } }
      .companions:not(:has(> canvas, > img:not([hidden]))), .unit[hidden] { display:none; }
      .pulse:not([hidden]) { display:flex; align-items:center; position:relative;
        /* Match the native working timer's leading-5, py-1.5 and border-border/80. */
        box-sizing:border-box; height:calc(var(--spacing, 4px) * 8 + 2px);
        --limit:calc(100% - clamp(24px, 10cqi, 80px));
        /* Keep enlarged strips on the bar. The usual art allowance includes 13px on each side. */
        --strip:min(58cqi, var(--art, 308px) - 26px);
        width:max-content; max-width:var(--limit);
        min-width:min(var(--limit), max(var(--strip) * var(--scale), min(var(--preferred, 714px), var(--content, 100%))));
        margin-inline:auto; padding:0 5px;
        border:1px solid color-mix(in oklab, var(--paw-border, var(--color-border, #f1f1f1)) 80%, transparent); border-radius:10px;
        color:var(--paw-label, #606772); background:var(--paw-surface, #fff); user-select:none; white-space:nowrap; direction:ltr;
        font:500 12px/1.2 -apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif; letter-spacing:0; }
      .pulse::after { content:""; position:absolute; inset:0; border:1.5px solid var(--paw-corner, #a1aabb); border-radius:9px;
        pointer-events:none; opacity:.42; transition:opacity 160ms ease, border-color 160ms ease;
        mask:radial-gradient(ellipse 21px 14px at top left,#000 68%,transparent 100%),
             radial-gradient(ellipse 21px 14px at top right,#000 68%,transparent 100%),
             radial-gradient(ellipse 21px 14px at bottom left,#000 68%,transparent 100%),
             radial-gradient(ellipse 21px 14px at bottom right,#000 68%,transparent 100%); }
      :host([data-focused]) .pulse::after { border-color:var(--paw-focus, #8266d3); opacity:1; }
      :host([data-focused]) .speed .mark { color:var(--paw-iconColor, var(--paw-speed, #7555c8)); }
      @media (prefers-reduced-motion:reduce) { .pulse::after { transition:none; } }
      .unit { display:flex; align-items:center; justify-content:center; flex:1 1 auto; min-width:0; height:100%; pointer-events:auto;
        gap:5px; box-sizing:border-box; position:relative; }
      .unit + .unit::before { content:""; position:absolute; left:0; height:11px; width:1px; background:var(--paw-divider, #e3e5e9); pointer-events:none; }
      /* Shrink captions before values. Units without a visible caption have no room to give up. */
      .unit:has(.no-label,.caption:empty), .context:has(button:not(.no-label,.named)) + .context:not(:has(.named)) { flex-shrink:0; }
      .value { flex:none; font-weight:700; font-variant-numeric:tabular-nums; color:var(--paw-value, #20252b); }
      .regular .value, .card.regular strong { font-weight:400; }
      .firstTime { min-width:4.5ch; text-align:center; }
      .good { color:var(--paw-good); } .warn { color:var(--paw-warn); } .bad { color:var(--paw-bad); } .empty { color:var(--paw-empty); }
      .mark { display:block; flex:none; width:var(--paw-iconSize, 13px); aspect-ratio:1; }
      .mark[data-progress], .card .mark { width:var(--paw-iconSize, 14px); }
      .unit .mark { color:var(--paw-iconColor, currentColor); }
      .unit:not(.speed,.io) button:not([data-icon]) .mark, [data-icon="none"] .mark { display:none; }
      .unit .mark[data-progress] { color:var(--paw-iconColor, var(--progress-color)); }
      .mark[data-progress] path, .mark:not([data-progress]) circle { display:none; }
      .mark circle { fill:none; stroke:currentColor; stroke-width:2.4; opacity:.2; }
      .mark circle + circle { opacity:1; stroke-linecap:round; }
      .mark[data-progress="0"] circle + circle { display:none; }
      .caption, .suffix { color:var(--paw-label, #606772); }
      .caption { min-width:0; overflow:hidden; text-overflow:ellipsis; }
      .pulse .unit button.no-label .caption, .no-label .suffix, .named .suffix, .caption:empty { display:none; }
      button { font:inherit; color:inherit; border:0; padding:0; background:none; cursor:pointer; pointer-events:auto; }
      button:focus-visible { outline:2px solid var(--paw-ring, #8671d7); outline-offset:-2px; }
      [data-metric] { display:flex; align-items:center; justify-content:center; gap:inherit;
        flex:auto; min-width:0; height:100%; overflow:hidden; padding-inline:var(--pad,8px); border:2px solid transparent;
        border-radius:10px; background-clip:padding-box; transition:background-color 140ms ease; }
      /* A translucent highlight keeps the new surface visible during theme changes. */
      [data-metric]:hover, [data-metric][aria-expanded=true] { background-color:var(--paw-hover, rgb(135 125 195 / 10%)); }
      .context button, .io button { padding-inline:5px; gap:4px; }
      .io + .io::before, .context:has(button:not(.no-label,.named)) + .context button:not(.named) .word { display:none; }
      .context + .context::before { content:"·"; height:auto; width:auto; transform:translateX(-50%); background:none; }
      .notify { position:absolute; z-index:2; top:-10px; right:-9px; width:22px; height:22px; border-radius:50%; }
      .notify::after { content:""; position:absolute; inset:6px; border:1px solid var(--paw-surface, white); border-radius:50%;
        background:#fa4953; box-shadow:0 1px 3px #ed243738; }
      .notify:hover::after,.notify[aria-expanded=true]::after { box-shadow:0 0 0 4px #f94a5421; }
      .detail { position:fixed; inset:auto; margin:0; padding:8px 12px; box-sizing:border-box;
        width:min(216px,100vw - 12px); border:1px solid var(--paw-panel-border, #e7e8ee); border-radius:13px;
        pointer-events:auto; overflow:visible; background:var(--paw-panel, white); box-shadow:0 6px 18px var(--paw-shadow, #26204314),0 1px 3px var(--paw-shadow-small, #26204309);
        font:400 12px/1.3 -apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif;
        font-variant-numeric:tabular-nums; color:var(--paw-text, #30323d); direction:ltr; }
      .detail.updating { width:min(202px,100vw - 12px); padding-block:9px; }
      .card { display:grid; grid-template-columns:minmax(0,1fr) max-content; align-items:center; gap:2px 4px;
        grid-template-rows:20px 28px 16px; }
      .card header { display:flex; align-items:center; gap:5px; font-weight:600; white-space:nowrap; }
      .detail:not(.updating) header span { overflow:hidden; text-overflow:ellipsis; }
      .card .mark { color:var(--accent); }
      .card small { color:var(--paw-muted, #797f8c); font-size:10.5px; font-weight:400; }
      .card strong { font-size:16px; font-weight:650; }
      .card .reading { white-space:nowrap; text-align:right; color:var(--accent); overflow:hidden; text-overflow:ellipsis; }
      .reading small { margin-left:3px; }
      .card .plot, .card .placeholder { grid-area:2/1/3/-1; }
      .card .plot { width:100%; height:28px; color:var(--accent); }
      .card .placeholder { justify-self:center; }
      .card .scope { grid-column:1/-1; }
      .updating .card { grid-template-columns:minmax(0,1fr) auto; grid-template-rows:auto auto; }
      .updating header { white-space:normal; overflow-wrap:anywhere; }
      .updating .scope { grid-column:1; }
      .updating .upgrade { grid-area:1/2/3/3; }
      .card progress { grid-column:1/-1; width:100%; height:6px; margin:3px 0; appearance:none;
        border:0; border-radius:6px; overflow:hidden; color:var(--paw-upgrade, #7054ca); }
      .card progress::-webkit-progress-bar { background:color-mix(in srgb, currentColor 16%, transparent); }
      .card progress::-webkit-progress-value { background:currentColor; border-radius:6px; }
      .card progress:indeterminate::-webkit-progress-bar { background:linear-gradient(currentColor 0 0) center / 33% 100% no-repeat,
        color-mix(in srgb, currentColor 16%, transparent); animation:download 1s ease-in-out infinite alternate; }
      @keyframes download { from { background-position:left; } to { background-position:right; } }
      @media (prefers-reduced-motion:reduce) { .card progress:indeterminate::-webkit-progress-bar { animation:none; } }
      .card:has(progress:not([hidden])) .scope { grid-area:1/2; color:var(--paw-upgrade, #7054ca); font-size:12px; font-weight:600; }
      .card .download-info { grid-column:1/-1; display:flex; flex-wrap:wrap; justify-content:space-between; gap:2px 5px; }
      .download-info span:last-child { margin-left:auto; }
      .card .upgrade { border-radius:7px; padding:6px 9px; background:var(--paw-upgrade, #7054ca); color:var(--paw-upgrade-text, white); font-size:11px; font-weight:600; }
      .card .upgrade:focus-visible { outline-offset:2px; }
      .card .upgrade:disabled { opacity:.55; cursor:default; }
      .card .upgrade:hover:not(:disabled) { background:var(--paw-upgrade-hover, #6043bb); }
      .card [hidden], .updating :is(.reading,.plot,.placeholder,.mark) { display:none; }
      @media (max-width:227px) { .detail { padding-inline:8px; } .card strong { font-size:14px; }
        .card header .mark { display:none; } .card .upgrade { padding-inline:7px; } }
      @media (max-width:204px) { .card header { font-size:11px; } .reading .tokens { display:none; } }
      .compact { display:none; }
      @container (max-width:840px) { .pulse { --preferred:644px; } .suffix { display:none; } .unit { --pad:6px; } }
      @container (max-width:765px) { .pulse { --preferred:524px; } .unit { --pad:5px; gap:4px; }
        .pulse:not(.custom) .io { display:none; } }
      @container (max-width:655px) { .pulse:not(.custom) .counter { display:none; } }
      @container (max-width:585px) { .pulse { --preferred:456px; }
        .pulse:not(.custom) .count { display:none; }
        .pulse:not(.custom) .context button:not([data-icon]) .mark[data-progress] { display:block; }
        .pulse:not(.custom) .context + .context::before { content:""; height:11px; width:1px; background:var(--paw-divider, #e3e5e9); }
        .pulse:not(.custom) .context + .context button:not(.no-label) .word { display:inline; } }
      @container (max-width:520px) { .pulse { --preferred:404px; } .speed button:not([data-icon]) .mark,.full { display:none; } .compact { display:block; }
        .unit { --pad:3px; gap:3px; } }
      @container (max-width:470px) { .pulse { --preferred:316px; } .pulse:not(.custom) .context { display:none; } }
      @container (max-width:370px) { .pulse { --preferred:232px; } .pulse:not(.custom) .session { display:none; } }
      @container (max-width:275px) { .pulse { --preferred:160px; } .pulse:not(.custom) .cache { display:none; } }
      @container (max-width:205px) { .unit { --pad:1px; font-size:11px; } .firstTime { min-width:0; } }
      @container (max-width:175px) { .pulse:not(.custom) .rate, .expanded:not(.custom) .first { display:none; } }
      /* Collapse low-priority fields without moving the remaining buttons. */
      .pulse.custom { --content:max(var(--art, 308px), var(--fields-width)); }
      .companions[data-variant^="all"] + .pulse { --art:min(510px, 58cqi + 26px); }
      @container (max-width:885px) { .custom [data-priority="10"] { display:none; } }
      @container (max-width:805px) { .custom [data-priority="9"] { display:none; } }
      @container (max-width:745px) { .custom [data-priority="8"] { display:none; } }
      @container (max-width:675px) { .custom [data-priority="7"] { display:none; } }
      @container (max-width:595px) { .custom [data-priority="6"] { display:none; } }
      @container (max-width:520px) { .custom .unit button { padding-inline:var(--pad); gap:3px; } }
      @container (max-width:495px) { .custom [data-priority="5"] { display:none; } }
      @container (max-width:405px) { .custom .unit { font-size:11px; } }
      @container (max-width:385px) { .custom [data-priority="4"] { display:none; } }
      @container (max-width:295px) { .custom [data-priority="3"] { display:none; } }
      @container (max-width:205px) { .custom [data-priority="2"] { display:none; } }
      @container (max-width:990px) { .expanded .unit button { padding-inline:3px; gap:3px; } .expanded .suffix { display:none; } }
      @container (max-width:845px) { .expanded .unit button { font-size:11px; padding-inline:2px; } }
    `;
    const box = doc.createElement('div');
    box.className = 'meter';
    bar = doc.createElement('div');
    bar.className = 'pulse';
    bar.setAttribute('role', 'group');
    const companions = doc.createElement('div');
    companions.className = 'companions';
    box.append(companions, bar);
    shadowRoot.append(style, box);

    function unit(name, title, key) {
      const group = doc.createElement('div');
      group.className = 'unit ' + name;
      if (title) group.dataset.hint = title;
      const button = doc.createElement('button');
      button.type = 'button';
      button.dataset.metric = key;
      button.setAttribute('aria-expanded', 'false');
      pulseIcon(button, pulseMetrics[key][3]);
      group.append(button);
      bar.append(group);
      return button;
    }
    function label(parent, text, cls = 'caption') {
      const span = doc.createElement('span');
      span.className = cls;
      span.textContent = text;
      if (span.classList.contains('caption')) span.dataset.original = text;
      parent.append(span);
    }
    const speed = unit('speed', '', 'tps');
    label(speed, '', 'value tps');
    label(speed, 'TPS', 'caption rate');
    const first = unit('first', '', 'firstReplyMs');
    label(first, '首字');
    label(first, '', 'value firstTime');
    const cache = unit('cache', '', 'cache');
    if (harness) {
      speed.parentElement.dataset.hint = '当前会话中，有计时记录的输出 token 总数除以对应的解码总时长。';
      first.parentElement.dataset.hint = '当前会话中，从模型步骤开始到首个 token 的平均用时。';
      cache.parentElement.dataset.hint = '当前会话的缓存读取量占总输入量的比例，输入量含缓存读写。';
      speed.dataset.scope = '会话平均解码速度';
      first.dataset.scope = '会话平均首个 token 延迟';
      cache.dataset.scope = '当前会话';
    } else if (hub) {
      speed.parentElement.dataset.hint = '最近一次有效模型请求的输出量（含推理）除以该次请求耗时。';
      first.parentElement.dataset.hint = '模型首个 token 的延迟，取最近一次有效记录。';
      cache.parentElement.dataset.hint = '按最近一次有输入的请求计算缓存命中率。';
      first.dataset.scope = '最近有效请求 · 首个 token';
      cache.dataset.scope = '最近一次有输入的请求';
    } else {
      speed.parentElement.dataset.hint = '本轮平均 TPS = 本轮输出（含推理）÷ 总耗时，含工具等待。随用量记录更新。';
      cache.parentElement.dataset.hint = '最近一次请求的缓存命中率';
    }
    label(cache, '缓存');
    label(cache, '', 'value hit');
    const total = unit('session', '当前会话累计输入与输出，含缓存', 'sessionTokens');
    label(total, '已用');
    label(total, '', 'value full');
    label(total, '', 'value compact');
    label(total, 'tokens', 'suffix');
    const count = unit('context count', '', 'contextTokens');
    if (harness) count.dataset.scope = '当前会话';
    label(count, '上下文', 'caption word');
    label(count, '', 'value contextCount');
    const ratio = unit('context', '', 'context');
    label(ratio, '上下文', 'caption word');
    label(ratio, '', 'value occupied');
    const incoming = unit('io', '最近输入', 'input');
    const outgoing = unit('io', harness ? '会话累计输出' : '本轮输出', 'output');
    if (harness) outgoing.dataset.scope = '会话累计输出';
    label(incoming, '');
    label(incoming, '', 'value input');
    label(outgoing, '');
    label(outgoing, '', 'value output');
    const turns = unit('counter', '对话轮数', 'turns');
    if (harness) turns.dataset.scope = '当前会话';
    label(turns, '轮次');
    label(turns, '', 'value turns');
    const compactions = unit('counter', '上下文压缩次数', 'compactions');
    label(compactions, '压缩');
    label(compactions, '', 'value compactions');
  }

  bar.parentElement.hidden = false;
  const companions = bar.previousElementSibling;
  const selection = cast ? variant + ':live:' + cast.liveMask : variant;
  if (companions.dataset.selection !== selection) {
    const [key, mask] = variant.split(':');
    const groups = companionGroups(key);
    companions.dataset.selection = selection;
    companions.dataset.variant = key;
    companions.replaceChildren(...groups.map(group => companionStrip(doc, group, Number(mask), cast)));
  }
  const order = fields.join(' ');
  if (bar.dataset.fields !== order) {
    bar.dataset.fields = order;
    const units = new Map([...bar.querySelectorAll('[data-metric]')].map(button => [button.dataset.metric, button.parentElement]));
    const selected = fields.map(key => units.get(key)).filter(Boolean);
    for (const group of units.values()) group.hidden = !selected.includes(group);
    // Moving focused buttons through a fragment fires blur and closes their popover.
    if (bar.moveBefore) {
      for (const group of selected.reverse()) bar.moveBefore(group, bar.firstChild);
    } else {
      bar.prepend(...selected);
    }
    bar.classList.toggle('custom', hub || order !== pulseFields.join(' '));
    bar.style.setProperty('--fields-width', selected.length * 90 + 'px');
    bar.hidden = !selected.length;
  }
  if (bar.hidden) return;
  if (bar.lang !== language) {
    bar.lang = language;
    bar.ariaLabel = tr('趴趴喵 · 用量栏');
    for (const button of bar.querySelectorAll('[data-metric]')) {
      const group = button.parentElement;
      if (group.dataset.hint) group.ariaDescription = tr(group.dataset.hint);
      button.ariaLabel = tr('{name}趋势', {name: tr(pulseMetrics[button.dataset.metric][0])});
    }
  }
  const {tps, firstReplyMs, firstTokenMs, cache, sessionTokens, context, contextTokens, input, output} = data;
  if (hub) {
    const speed = bar.querySelector('[data-metric="tps"]');
    const scope = data.tpsFromSwarm === 1 ? tr('Swarm 工蜂 · 最近有效请求') :
      valid(data.swarmTps) ? tr('主代理 · Swarm 最近 {tps} tok/s', {tps: data.swarmTps.toFixed(1)}) : '';
    speed.dataset.scope = scope || '最近有效请求 · 含推理';
    const hint = tr(speed.parentElement.dataset.hint);
    speed.parentElement.ariaDescription = scope ? scope + ' · ' + hint : hint;
  }
  if (kind === 'codex') {
    const firstGroup = bar.querySelector('.first');
    const firstHint = tr('本轮开始到首条可见回复开始的耗时，首段消息完成后更新。') +
      (valid(firstTokenMs) ? tr('模型首个 token 用时 {time}。', {time: latency(firstTokenMs)}) : '');
    if (firstGroup.ariaDescription !== firstHint) firstGroup.ariaDescription = firstHint;
  }
  const remaining = data.window > 0 && valid(contextTokens) ? Math.max(0, data.window - contextTokens) : null;
  const hint = remaining == null ? tr('上下文已用量与占用率') : tr('上下文剩余约 {n} tokens', {n: remaining.toLocaleString('en-US')});
  const tones = {};
  // In narrow Hub panes an empty cache reading must not displace a live page reading.
  const priority = hub ? [...fields].sort((a, b) => valid(data[b]) - valid(data[a])) : fields;
  let expanded = false;
  for (const button of bar.querySelectorAll('[data-metric]')) {
    const key = button.dataset.metric;
    const rank = String(priority.indexOf(key) + 1);
    if (button.parentElement.dataset.priority !== rank) button.parentElement.dataset.priority = rank;
    const style = styles?.[key] ?? {};
    for (const name of ['value', 'label', 'iconColor', 'empty', 'good', 'warn', 'bad']) {
      const color = style[name];
      button.style.setProperty('--paw-' + name, typeof color === 'string' && /^#[0-9a-f]{6}$/i.test(color) ? color : '');
    }
    const size = style.iconSize;
    button.style.setProperty('--paw-iconSize', Number.isInteger(size) && size >= 8 && size <= 20 ? size + 'px' : '');
    const isContext = key === 'context' || key === 'contextTokens';
    const autoRing = key === 'contextTokens' || (key === 'context' && !fields.includes('contextTokens'));
    const icon = style.icon === 'none' || pulseFields.includes(style.icon) ? style.icon : autoRing ? 'context' : '';
    if ((button.dataset.icon ?? '') !== icon) {
      if (icon) button.dataset.icon = icon;
      else delete button.dataset.icon;
      button.querySelector('.mark path').setAttribute('d', (pulseMetrics[icon] || pulseMetrics[key])[3]);
    }
    const caption = button.querySelector('.caption');
    const text = typeof style.text === 'string' ? [...style.text.trim()].slice(0, 4).join('') : '';
    const io = key === 'input' || key === 'output';
    const replaceArrow = io && icon && icon !== key;
    const label = text || tr(replaceArrow ? (key === 'input' ? '输入' : '输出') : caption.dataset.original);
    if (caption.textContent !== label) caption.textContent = label;
    button.classList.toggle('named', !!text);
    button.classList.toggle('no-label', style.hideLabel === true);
    button.classList.toggle('regular', style.regular === true);
    const addedIcon = icon && icon !== 'none' && !io;
    if (!button.parentElement.hidden && (addedIcon || (style.hideLabel !== true && (text || replaceArrow)))) expanded = true;

    const isCache = key === 'cache';
    if (!isCache && !isContext) continue;
    let {low = isCache ? 50 : 70, high = 90} = style;
    if (!Number.isInteger(low) || !Number.isInteger(high) || low < 1 || low >= high || high > 99) {
      low = isCache ? 50 : 70;
      high = 90;
    }
    if (!isCache) {
      const title = style.fixed === true ? hint : hint + tr('，占用率达到 {low}% 时预警，超过 {high}% 时告警', {low, high});
      if (button.parentElement.ariaDescription !== title) button.parentElement.ariaDescription = title;
    }
    if (!valid(data[key])) tones[key] = 'empty';
    else if (style.fixed !== true) {
      if (isCache) tones[key] = cache < low / 100 ? 'bad' : cache < high / 100 ? 'warn' : 'good';
      else if (valid(context)) tones[key] = context > high / 100 ? 'bad' : context >= low / 100 ? 'warn' : 'good';
    }
    if (isContext) {
      const mark = button.querySelector('.mark');
      const fraction = valid(context) ? Math.min(1, context) : null;
      // The default narrow layout collapses the token count and keeps just the percentage.
      const compactRing = !icon && key === 'context' && !styles?.contextTokens?.icon;
      contextRing(mark, icon === 'context' || compactRing ? fraction : null);
      const color = tones[key] ? 'var(--paw-' + tones[key] + ')' : 'var(--paw-value, #20252b)';
      mark.style.setProperty('--progress-color', color);
      const description = key === 'contextTokens' && icon === 'context' ? tr('上下文占用率 {percent}', {percent: percent(context)}) : null;
      if (button.ariaDescription !== description) button.ariaDescription = description;
    }
  }
  bar.classList.toggle('expanded', expanded);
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
  update('tps', valid(tps) ? tps.toFixed(1) : awaitingRecord, valid(tps) ? '' : 'empty');
  update('firstTime', latency(firstReplyMs), valid(firstReplyMs) ? '' : 'empty');
  update('hit', percent(cache), tones.cache);
  update('full', tokens(sessionTokens, true), valid(sessionTokens) ? '' : 'empty');
  update('compact', tokens(sessionTokens), valid(sessionTokens) ? '' : 'empty');
  update('contextCount', tokens(contextTokens), tones.contextTokens);
  update('occupied', percent(context), tones.context);
  update('input', tokens(input), valid(input) ? '' : 'empty');
  update('output', tokens(output), valid(output) ? '' : 'empty');
  for (const key of ['turns', 'compactions']) {
    const value = data[key];
    update(key, valid(value) ? String(value) : '—', valid(value) ? '' : 'empty');
  }
}

function pulseDetails(root) {
  const doc = root.ownerDocument;
  const win = doc.defaultView;
  const bar = root.querySelector('.pulse');
  function add(parent, tag, cls = '') {
    const node = doc.createElement(tag);
    node.className = cls;
    if (tag === 'button') node.type = 'button';
    parent.append(node);
    return node;
  }

  // A manual top-layer popover stays inside the isolated UI but escapes clipped footers.
  const panel = add(root, 'div', 'detail');
  panel.popover = 'manual';
  panel.setAttribute('role', 'group');
  const card = add(panel, 'div', 'card');
  const header = add(card, 'header');
  const mark = pulseIcon(header, '');
  const title = add(header, 'span');
  const reading = add(card, 'span', 'reading');
  const value = add(reading, 'strong');
  const unit = add(reading, 'small');
  const svg = doc.createElementNS('http://www.w3.org/2000/svg', 'svg');
  svg.setAttribute('class', 'plot');
  svg.setAttribute('aria-hidden', 'true');
  card.append(svg);
  const placeholder = add(card, 'small', 'placeholder');
  const note = add(card, 'small', 'scope');
  const progress = add(card, 'progress');
  const info = add(card, 'small', 'download-info');
  const release = add(info, 'span');
  const downloadSize = add(info, 'span');
  const upgrade = add(card, 'button', 'upgrade');
  const dot = add(bar, 'button', 'notify');
  dot.hidden = true;
  dot.setAttribute('aria-expanded', 'false');

  let history = new PulseHistory();
  let tr;
  let hover = true;
  let active, events, leaveTimer, version, requested;
  const resize = new ResizeObserver(position);

  function close() {
    clearTimeout(leaveTimer);
    if (!active) return;
    active.setAttribute('aria-expanded', 'false');
    active = null;
    events.abort();
    resize.disconnect();
    if (panel.matches(':popover-open')) panel.hidePopover();
  }

  function position() {
    if (!active) return;
    const box = active.getBoundingClientRect();
    if (!box.width || !panel.matches(':popover-open') || box.bottom < 0 || box.top > win.innerHeight) return close();
    const width = panel.offsetWidth, height = panel.offsetHeight;
    const x = Math.max(6, Math.min(box.left + box.width / 2 - width / 2, win.innerWidth - width - 6));
    const above = (active === dot ? box.top : bar.getBoundingClientRect().top) - height - 6;
    const y = above >= 6 ? above : Math.min(box.bottom + 6, win.innerHeight - height - 6);
    panel.style.left = Math.round(x) + 'px';
    panel.style.top = Math.max(6, Math.round(y)) + 'px';
  }

  function paint() {
    const update = active === dot;
    const downloading = update && version.busy && Number.isFinite(version.downloaded) && version.downloaded >= 0;
    upgrade.hidden = !update || downloading;
    progress.hidden = info.hidden = !downloading;
    panel.classList.toggle('updating', update);
    card.classList.toggle('regular', active.classList.contains('regular'));
    title.style.color = active.style.getPropertyValue('--paw-label');
    if (update) {
      title.textContent = downloading ? tr('正在下载') : tr('新版 {version}', {version: version.latest});
      if (!downloading) {
        note.textContent = tr('当前 v{version}', {version: version.current});
      } else {
        const { downloaded, total } = version;
        const bytes = n => n < 1000 ? n + ' B' : n < 1e6 ? Math.floor(n / 1000) + ' KB' : (n / 1e6).toFixed(1) + ' MB';
        const known = Number.isFinite(total) && total > 0;
        release.textContent = version.latest;
        downloadSize.textContent = bytes(downloaded) + (known ? ' / ' + bytes(total) : '');
        if (known) {
          progress.max = total;
          progress.value = Math.min(downloaded, total);
          note.textContent = Math.floor(progress.value * 100 / total) + '%';
        } else {
          progress.removeAttribute('value');
          note.textContent = '';
        }
      }
      upgrade.disabled = !!(version.busy || requested);
      upgrade.textContent = tr(upgrade.disabled ? '处理中…' : '立即升级');
    } else {
      const key = active.dataset.metric;
      const [name, defaultScope, suffix] = pulseMetrics[key];
      const scope = active.dataset.scope ?? defaultScope;
      const source = active.querySelector('.compact, .value:not(.full)');
      const text = source.textContent;
      const size = text.match(/(?:ms|s|%)$/)?.[0] ?? '';
      const count = history.draw(svg, key);
      const icon = active.querySelector('.mark');
      mark.setAttribute('d', icon.querySelector('path').getAttribute('d'));
      contextRing(mark.parentElement, icon.dataset.progress);
      mark.parentElement.style.display = active.dataset.icon === 'none' ? 'none' : '';
      mark.parentElement.style.color = active.style.getPropertyValue('--paw-iconColor');
      mark.parentElement.style.width = active.style.getPropertyValue('--paw-iconSize');
      title.textContent = tr(name);
      const pending = text === '…';
      note.textContent = tr(pending ? '等待下一条记录' : scope);
      placeholder.hidden = pending || count > 1;
      placeholder.textContent = tr(count ? '等待下一条记录' : '暂无数据');
      value.textContent = size ? text.slice(0, -size.length) : text;
      unit.textContent = pending || text === '—' ? '' : size || suffix;
      unit.classList.toggle('tokens', suffix === 'tokens');
      unit.hidden = suffix === 'tokens' && text.length > 7;
      const tone = ['good', 'warn', 'bad', 'empty'].find(name => source.classList.contains(name));
      const color = active.style.getPropertyValue('--paw-' + (tone || 'value'));
      const fallback = active.parentElement.matches('.cache,.context') ? 'var(--paw-value, #20252b)' :
        key === 'tps' ? 'var(--paw-good)' : 'var(--paw-trend)';
      card.style.setProperty('--accent', color || (tone ? `var(--paw-${tone})` : fallback));
    }
    position();
  }

  function open(button) {
    clearTimeout(leaveTimer);
    if (active === button) return;
    close();
    active = button;
    active.setAttribute('aria-expanded', 'true');
    panel.showPopover();
    paint();
    events = new AbortController();
    const options = { capture: true, signal: events.signal };
    doc.addEventListener('pointerdown', event => {
      if (!event.composedPath().includes(root.host)) close();
    }, options);
    doc.addEventListener('keydown', event => {
      if (event.key === 'Escape') {
        event.stopPropagation();
        if (panel.contains(root.activeElement)) active.focus({preventScroll: true});
        close();
      }
    }, options);
    doc.addEventListener('scroll', position, options);
    win.addEventListener('resize', position, options);
    win.addEventListener('blur', close, options);
    resize.observe(active);
    resize.observe(panel);
  }

  const metrics = bar.querySelectorAll('[data-metric]');
  for (const button of metrics) {
    button.addEventListener('pointerenter', event => {
      if (hover && event.pointerType === 'mouse') open(button);
    });
    button.addEventListener('click', event => {
      // Keep keyboard and touch activation available in either mode.
      if (active === button && (!hover || event.pointerType !== 'mouse')) close();
      else open(button);
    });
  }
  // Keep the editor's selection intact when clicking the meter.
  for (const element of [bar, panel]) {
    element.addEventListener('mousedown', event => event.preventDefault());
    element.addEventListener('click', event => event.stopPropagation());
  }
  function openUpdate() {
    if (version) open(dot);
  }
  dot.addEventListener('pointerenter', openUpdate);
  dot.addEventListener('click', openUpdate);
  dot.addEventListener('focus', openUpdate);
  panel.addEventListener('focusout', event => {
    if (active === dot && !root.contains(event.relatedTarget)) close();
  });
  panel.addEventListener('pointerenter', () => clearTimeout(leaveTimer));
  for (const element of [dot, panel, ...metrics]) {
    element.addEventListener('pointerleave', event => {
      if (!active || (element !== active && element !== panel)) return;
      if (active === dot || (hover && event.pointerType === 'mouse')) {
        clearTimeout(leaveTimer);
        leaveTimer = setTimeout(close, 250);
      }
    });
  }
  upgrade.addEventListener('click', event => {
    if (!event.isTrusted || active !== dot || !version || version.busy || requested) return;
    requested = version.latest;
    paint();
  });

  return {
    close,
    reset() {
      close();
      history = new PulseHistory();
      version = requested = undefined;
      dot.hidden = true;
    },
    progress(next) {
      if (version?.downloaded === next.downloaded && version?.total === next.total) return;
      version = next;
      if (active === dot) paint();
    },
    update(data, next, trigger) {
      if (panel.lang !== bar.lang) {
        panel.lang = bar.lang;
        tr = pulseTranslator(bar.lang);
        progress.ariaLabel = tr('下载进度');
        upgrade.title = tr('确认后下载并校验，再选择何时重启更新');
      }
      const nextHover = trigger !== 'click';
      if (hover !== nextHover && active !== dot) close();
      hover = nextHover;
      history.record(data);
      version = next;
      dot.hidden = !version;
      if (version) {
        const label = tr('升级 PawPeek 至 {version}', {version: version.latest});
        if (dot.ariaLabel !== label) dot.ariaLabel = label;
      }
      if (active === dot && !version) close();
      if (active) paint();
    },
    takeUpgrade() {
      const tag = requested;
      requested = undefined;
      if (tag && version?.latest === tag && !version.busy) return tag;
    }
  };
}
