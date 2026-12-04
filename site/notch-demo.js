/* Tomatail notch demo: the app's notch, working in the browser, on a fisheye close-up of a
   MacBook's top edge. Ported from the app (Sources/Gecko/Notch, GeckoCore/Pomodoro):
   peek → open spring, the panel's header, room, dial, presets, pips and controls, the
   compact Live-Activity view, the banner, settings in three tabs and the file tray.

   Pets are drawn only through window.TomatailPets (pets.js). To change how pets look,
   replace pets.js with any file that offers the same mount() interface.

   Markup: <div class="nd" data-notch-demo></div>  (this script fills it) */
(() => {
const root = document.querySelector('[data-notch-demo]');
if (!root) return;
const Pets = window.TomatailPets;
const SPEED = 60;                         /* demo time: one real second is a minute on the timer */
const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches;
const touchOnly = matchMedia('(hover: none)').matches;
const clamp = (x, a, b) => Math.max(a, Math.min(b, x));
const TINT = { focus: '#ff9f0a', shortBreak: '#30d158', longBreak: '#64d2ff' };
const PET_TINT = { focus: 'focus', shortBreak: 'break', longBreak: 'long' };

/* ---------- icons (SF Symbols look-alikes) ---------- */
const svg = (d, extra = '') => `<svg viewBox="0 0 16 16" aria-hidden="true" ${extra}>${d}</svg>`;
const I = {
  play: svg('<path fill="currentColor" d="M4.6 2.7v10.6c0 .7.7 1 1.2.7l8-5.3c.5-.3.5-1 0-1.4l-8-5.3c-.5-.3-1.2 0-1.2.7z"/>'),
  pause: svg('<rect fill="currentColor" x="3.6" y="2.6" width="3.1" height="10.8" rx="1"/><rect fill="currentColor" x="9.3" y="2.6" width="3.1" height="10.8" rx="1"/>'),
  stop: svg('<rect fill="currentColor" x="3.2" y="3.2" width="9.6" height="9.6" rx="2"/>'),
  reset: svg('<path d="M3.4 6.3a5 5 0 1 1-.3 3.3" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/><path d="M2.5 2.6v4.2h4.2" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>'),
  skip: svg('<path fill="currentColor" d="M2.6 3.1v9.8c0 .7.7 1 1.2.7l7-4.9c.5-.3.5-1 0-1.4l-7-4.9c-.5-.3-1.2 0-1.2.7z"/><rect fill="currentColor" x="11.7" y="2.7" width="2.5" height="10.6" rx="1"/>'),
  sliders: svg('<g fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round"><path d="M2 4h12M2 8h12M2 12h12"/></g><g fill="#2b2b2b" stroke="currentColor" stroke-width="1.6"><circle cx="10.6" cy="4" r="1.9"/><circle cx="5.2" cy="8" r="1.9"/><circle cx="9" cy="12" r="1.9"/></g>'),
  x: svg('<path d="M4 4l8 8M12 4l-8 8" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"/>'),
  out: svg('<path d="M5 11l6-6M6 4.6h5.4V10" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>'),
  plus: svg('<path d="M8 3v10M3 8h10" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round"/>'),
  minus: svg('<path d="M3 8h10" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round"/>'),
  house: svg('<path fill="currentColor" d="M8 1.6 1.2 7.4c-.5.4-.2 1.1.4 1.1H3v5.2c0 .5.4.9.9.9h2.6v-3.8h3v3.8h2.6c.5 0 .9-.4.9-.9V8.5h1.4c.6 0 .9-.7.4-1.1z"/>'),
  tray: svg('<path fill="currentColor" d="M8 1.5a1 1 0 0 1 1 1v4.6l1.4-1.4a1 1 0 1 1 1.4 1.4L8 10.9 4.2 7.1a1 1 0 0 1 1.4-1.4L7 7.1V2.5a1 1 0 0 1 1-1zM1.8 9.5h2.6l1.3 2h4.6l1.3-2h2.6v3.6c0 .8-.6 1.4-1.4 1.4H3.2c-.8 0-1.4-.6-1.4-1.4z"/>'),
  up: svg('<path d="M8 13V3.5M4 7.2 8 3.2l4 4" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>'),
  tomato: '<svg viewBox="0 0 12 12" aria-hidden="true"><ellipse cx="6" cy="6.9" rx="5.2" ry="4.8" fill="#ff453a"/><rect x="3" y="1" width="6" height="2.4" rx="1.2" fill="#30d158"/></svg>'
};

/* ---------- Pomodoro timer: a port of GeckoCore's PomodoroTimer (counts toward an end time) ---------- */
const PRESETS = [['25/5', { focus: 1500, shortBreak: 300, longBreak: 900 }], ['50/10', { focus: 3000, shortBreak: 600, longBreak: 1800 }], ['15/3', { focus: 900, shortBreak: 180, longBreak: 600 }]];
const T = { s: { focus: 1500, shortBreak: 300, longBreak: 900, rounds: 4, autoStartBreaks: true, autoStartFocus: false, sound: true }, phase: 'focus', round: 1, state: 'idle', endsAt: 0, rem: 0, done: 0, warned: false };
const clock = () => performance.now() / 1000 * SPEED;
const dur = p => T.s[p];
const idle = () => T.state === 'idle', running = () => T.state === 'running', paused = () => T.state === 'paused';
const remaining = () => idle() ? dur(T.phase) : running() ? Math.max(0, T.endsAt - clock()) : T.rem;
const progress = () => clamp(1 - remaining() / dur(T.phase), 0, 1);
function tStart() {
  if (running()) return [];
  if (paused()) { T.endsAt = clock() + T.rem; T.state = 'running'; return []; }
  T.state = 'running'; T.endsAt = clock() + dur(T.phase); T.warned = false;
  return [['started', T.phase]];
}
function tPause() { if (running()) { T.rem = Math.max(0, T.endsAt - clock()); T.state = 'paused'; } }
function tStop() { const was = !idle(); if (!was) T.round = 1; T.state = 'idle'; T.phase = 'focus'; return was ? [['stopped']] : []; }
function tAdvance(completed) {
  const ev = completed ? [['finished', T.phase]] : [], ended = T.phase;
  if (ended === 'focus') { if (completed) T.done++; T.phase = T.round >= T.s.rounds ? 'longBreak' : 'shortBreak'; }
  else { T.round = ended === 'longBreak' ? 1 : T.round + 1; T.phase = 'focus'; }
  T.state = 'idle';
  if (T.phase === 'focus' ? T.s.autoStartFocus : T.s.autoStartBreaks) ev.push(...tStart());
  return ev;
}
function tTick() {
  if (!running()) return [];
  if (clock() >= T.endsAt) return tAdvance(true);
  if (!T.warned && T.endsAt - clock() <= 60 && dur(T.phase) > 90) { T.warned = true; return [['lastMinute', T.phase]]; }
  return [];
}
const digits = s => { s = Math.ceil(s - 1e-6); return Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0'); };
const inlineName = p => p === 'focus' ? 'focus' : p === 'shortBreak' ? 'break' : 'long break';
const titleName = p => p === 'focus' ? 'Focus' : p === 'shortBreak' ? 'Break' : 'Long Break';
const nextPhase = () => T.phase === 'focus' ? (T.round >= T.s.rounds ? 'longBreak' : 'shortBreak') : 'focus';

/* ---------- app settings shown in the notch ---------- */
const SIZES = [['S', 0.73], ['M', 1], ['L', 1.36]], SPEEDS = [['Calm', 0.65], ['Normal', 1], ['Lively', 1.4]], HOME = [5, 10, 20, 30, 0];
const A = { pet: 'gecko', size: 1, speed: 1, home: 10, follows: true, windows: true, visible: true, access: false, removeAfter: false };
const shelf = [];

/* ---------- markup ---------- */
root.innerHTML = `
<div class="nd-tilt">
  <canvas class="nd-layer nd-wall" aria-hidden="true"></canvas>
  <div class="nd-layer nd-desk"></div>
  <div class="nd-island" data-phase="rest">
    <div class="nd-shape">
      <span class="nd-cam" aria-hidden="true"></span>
      <div class="nd-eyes" aria-hidden="true"><i></i><i></i></div>
      <div class="nd-compact" aria-hidden="true"><span class="ear"><svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="6.5" fill="none" stroke="rgba(255,255,255,.1)" stroke-width="2.6"/><circle class="cring" cx="8" cy="8" r="6.5" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" pathLength="100" stroke-dasharray="100" style="color:var(--tint)"/></svg></span><span class="ear"><b class="ctime">25:00</b></span></div>
      <div class="nd-banner" role="status" aria-live="polite"></div>
      <div class="nd-panel" role="dialog" aria-label="Tomatail notch">
        <div class="nd-head">
          <div class="l"><div class="nd-status"><i></i><span></span></div></div>
          <div class="gap"></div>
          <div class="r"><span class="nd-count" title="Pomodoros today">${I.tomato}<b>0</b></span><button class="nd-gear" type="button" aria-label="Settings">${I.sliders}</button></div>
        </div>
        <div class="nd-views">
          <div class="nd-main">
            <div class="nd-room">
              <span class="nd-lamp"></span><span class="nd-ceil"></span>
              <div class="nd-roompet"></div>
              <div class="nd-shelf"></div>
              <div class="nd-caption" hidden><span class="ic"></span><span class="tx"></span></div>
              <button class="nd-door" type="button"><span class="ic">${I.out}</span><span class="tx">Let Out</span></button>
            </div>
            <div class="nd-timer">
              <div class="nd-dial"><svg viewBox="0 0 122 122"><circle class="track" cx="61" cy="61" r="57.5" fill="none" stroke-width="7"/><circle class="ring" cx="61" cy="61" r="57.5" fill="none" stroke-width="7" stroke-linecap="round" pathLength="1000" stroke-dasharray="1000"/></svg><div class="txt"><b class="dtime">25:00</b><small class="dlabel">focus</small></div></div>
              <div class="nd-col">
                <div class="nd-presets">${PRESETS.map(([n], i) => `<button type="button" data-preset="${i}">${n}</button>`).join('')}</div>
                <div class="nd-next" hidden><em>Next</em><span></span></div>
                <div class="nd-pips"></div>
                <div class="nd-ctl">
                  <button class="nd-cb" type="button" data-act="stop" aria-label="Reset">${I.reset}</button>
                  <button class="nd-cb pri" type="button" data-act="play" aria-label="Start">${I.play}</button>
                  <button class="nd-cb" type="button" data-act="skip" aria-label="Skip">${I.skip}</button>
                </div>
              </div>
            </div>
          </div>
          <div class="nd-settings"></div>
        </div>
      </div>
    </div>
    <button class="nd-hit" type="button" aria-label="Open the notch" aria-expanded="false"></button>
  </div>
  <svg class="nd-layer nd-bezel" aria-hidden="true"></svg>
  <div class="nd-layer nd-glare" aria-hidden="true"></div>
  <span class="nd-halo" aria-hidden="true"></span>
  <button class="nd-badge" type="button"><span class="cue"></span><span>Try it before downloading — <b>${touchOnly ? 'tap' : 'hover'} the notch</b></span><span class="arrow">${I.up}</span></button>
  <div class="nd-cap" aria-hidden="true">Live demo · the timer runs 60× faster${touchOnly ? '' : ' · drop a file on the notch'}</div>
</div>`;
root.setAttribute('role', 'region');
root.setAttribute('aria-label', 'Interactive demo of Tomatail in a MacBook notch');
const $ = s => root.querySelector(s);
const tilt = $('.nd-tilt'), wall = $('.nd-wall'), desk = $('.nd-desk'), island = $('.nd-island'), shape = $('.nd-shape'), bezel = $('.nd-bezel'), glare = $('.nd-glare');
const panel = $('.nd-panel'), room = $('.nd-room'), shelfEl = $('.nd-shelf'), settingsEl = $('.nd-settings'), badge = $('.nd-badge'), hit = $('.nd-hit'), halo = $('.nd-halo');
const cam = $('.nd-cam');
cam.style.cssText = 'left:50%;width:7px;height:7px;margin-left:-3.5px;border-radius:50%;background:radial-gradient(circle at 35% 35%,#2a3550,#07080c 60%);box-shadow:0 0 0 1px #111';

/* ---------- the lens: barrel distortion that bends the wallpaper and the screen's top edge ---------- */
let G = null;   /* geometry for the current size */
function layout() {
  const W = root.clientWidth;
  const narrow = W < 760;
  root.classList.toggle('narrow', narrow);
  if (narrow) root.style.setProperty('--nd-h', Math.round(clamp(W * 1.32, 420, 560)) + 'px');
  const H = root.clientHeight;
  const nw = narrow ? clamp(Math.round(W * 0.26), 88, 112) : clamp(Math.round(W * 0.16), 150, 196), nh = narrow ? 26 : 32;
  const pw = narrow ? Math.min(W - 12, 400) : 640;
  const R = Math.max(W, H) * 0.62, cx = W / 2, cy = H * (narrow ? 0.5 : 0.66);
  const apex = narrow ? 16 : Math.round(clamp(H * 0.05, 20, 34));
  const vp = (apex - cy) / R;
  const solveV = k => (1 - Math.sqrt(Math.max(0, 1 - 4 * k * vp * vp))) / (2 * k * vp);
  const map = (k, u, v) => { const s = 1 / (1 + k * (u * u + v * v)); return [cx + u * s * R, cy + v * s * R, s]; };
  const rimOf = k => {
    const v = solveV(k), um = Math.sqrt(1 / k + v * v), pts = [];
    for (let i = -200; i <= 200; i++) pts.push(map(k, um * i / 200, v));
    return pts;
  };
  const yAt = (pts, x) => {
    let lo = 0, hi = pts.length - 1;
    if (x <= pts[0][0]) { const a = pts[0], b = pts[1]; return a[1] + (x - a[0]) * (b[1] - a[1]) / (b[0] - a[0]); }
    if (x >= pts[hi][0]) { const a = pts[hi - 1], b = pts[hi]; return b[1] + (x - b[0]) * (b[1] - a[1]) / (b[0] - a[0]); }
    while (hi - lo > 1) { const m = (lo + hi) >> 1; if (pts[m][0] <= x) lo = m; else hi = m; }
    const a = pts[lo], b = pts[hi]; return a[1] + (x - a[0]) * (b[1] - a[1]) / (b[0] - a[0]);
  };
  /* pick the lens strength so the panel's corners dip a set amount below the rim */
  const target = narrow ? 8 : 12;
  let k0 = 0.02, k1 = 0.32;
  for (let i = 0; i < 30; i++) { const k = (k0 + k1) / 2; if (yAt(rimOf(k), cx + pw / 2) - apex > target) k1 = k; else k0 = k; }
  const k = (k0 + k1) / 2, rim = rimOf(k);
  const drop = dx => Math.max(0, yAt(rim, cx + dx) - apex);
  G = { W, H, narrow, nw, nh, pw, R, cx, cy, apex, k, v0: solveV(k), map: (u, v) => map(k, u, v), rim, rimY: x => yAt(rim, x), drop };
  const st = root.style;
  st.setProperty('--nw', nw + 'px'); st.setProperty('--nh', nh + 'px'); st.setProperty('--pw', pw + 'px');
  st.setProperty('--de', drop(sizeFor('peek').w / 2 - 24).toFixed(1) + 'px');
  const ear = drop(nw / 2 + 29);
  st.setProperty('--dl', ear.toFixed(1) + 'px'); st.setProperty('--dr', ear.toFixed(1) + 'px');
  st.setProperty('--dh', drop(pw / 2 - 70).toFixed(1) + 'px');
  st.setProperty('--db', drop(110).toFixed(1) + 'px');
  badge.style.top = (apex + nh + (narrow ? 26 : 34)) + 'px';
  halo.style.top = apex + 'px';
  cam.style.top = (nh / 2 - 3.5 + 1) + 'px';
  /* layers behind the glass sit 40px deeper; scale them back to their natural size */
  st.setProperty('--zs', (1400 + 40) / 1400);
  paintWall(); paintBezel();
  measure();
  sp.w.x = sp.w.t = sizeFor(phase).w; sp.h.x = sp.h.t = sizeFor(phase).h;
  drawIsland(true);
}

function paintWall() {
  const { W, H, map, v0 } = G, dpr = Math.min(2, window.devicePixelRatio || 1);
  wall.width = Math.round(W * dpr); wall.height = Math.round(H * dpr);
  const c = wall.getContext('2d');
  c.setTransform(dpr, 0, 0, dpr, 0, 0);
  c.fillStyle = '#05060a'; c.fillRect(0, 0, W, H);
  let seed = 7; const rand = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
  const vTop = v0 - 0.02, vBot = 3;
  const line = (u, w, col) => {
    c.beginPath();
    for (let i = 0; i <= 30; i++) { const v = vTop + (vBot - vTop) * Math.pow(i / 30, 1.4), p = map(u, v); i ? c.lineTo(p[0], p[1]) : c.moveTo(p[0], p[1]); }
    c.lineWidth = w * map(u, 0.2)[2]; c.strokeStyle = col; c.stroke();
  };
  /* light-streak curtains (rounded at the bottom, like tall windows) with dark slits between them;
     the middle slit runs under the notch. Every streak is a straight line bent by the lens. */
  const bands = [[-2.7, -1.42, 0.6], [-1.3, -0.055, 0.26], [0.055, 1.3, 0.17], [1.42, 2.7, 0.48]];
  c.globalCompositeOperation = 'lighter';
  for (const [u0, u1, vE] of bands) {
    const vEnd = G.narrow ? vE * 2.6 + 0.2 : vE;
    const n = Math.round((u1 - u0) * 230), r = 0.2;
    for (let i = 0; i < n; i++) {
      const f = (i + rand()) / n, u = u0 + (u1 - u0) * f;
      const e = Math.min(f, 1 - f) * (u1 - u0);                       /* distance to the band's side */
      const end = vEnd - (e < r ? r - Math.sqrt(r * r - (r - e) * (r - e)) : 0);
      const body = Math.pow(Math.sin(Math.PI * f), 0.5) * (0.55 + 0.45 * Math.sin(u * 3.1 + 0.7) ** 2);
      const b = body * (0.3 + 0.7 * Math.pow(rand(), 0.9)), x = rand();
      let col;
      if (x < 0.006) col = `rgba(255,138,10,${0.45 * body})`;
      else if (x < 0.009) col = `rgba(156,204,116,${0.45 * body})`;
      else col = `hsla(${208 + rand() * 18},${24 + 24 * rand()}%,${26 + 54 * b}%,${0.12 + 0.5 * b})`;
      c.beginPath();
      for (let j = 0; j <= 30; j++) { const v = vTop + (end - vTop) * j / 30, q = map(u, v); j ? c.lineTo(q[0], q[1]) : c.moveTo(q[0], q[1]); }
      c.lineWidth = (0.5 + rand() * 1.9) * map(u, 0.2)[2]; c.strokeStyle = col; c.lineCap = 'round'; c.stroke();
    }
  }
  c.globalCompositeOperation = 'source-over';
  /* grid lines bowing outward */
  c.strokeStyle = 'rgba(255,255,255,.05)'; c.lineWidth = 1;
  for (let v = Math.ceil(v0 * 4) / 4; v <= vBot; v += 0.25) { c.beginPath(); for (let i = 0; i <= 80; i++) { const p = map(-3 + 6 * i / 80, v); i ? c.lineTo(p[0], p[1]) : c.moveTo(p[0], p[1]); } c.stroke(); }
  for (let u = -3; u <= 3.001; u += 0.25) { c.beginPath(); for (let i = 0; i <= 40; i++) { const p = map(u, vTop + (vBot - vTop) * i / 40); i ? c.lineTo(p[0], p[1]) : c.moveTo(p[0], p[1]); } c.stroke(); }
  /* calm it down: darker towards the edges and the bottom, a little warmth under the notch */
  let g = c.createRadialGradient(W / 2, G.apex, 0, W / 2, G.apex, Math.max(W, H) * 0.95);
  g.addColorStop(0, 'rgba(0,0,0,0)'); g.addColorStop(0.6, 'rgba(0,0,0,.18)'); g.addColorStop(1, 'rgba(0,0,0,.7)');
  c.fillStyle = g; c.fillRect(0, 0, W, H);
  g = c.createLinearGradient(0, H * 0.5, 0, H); g.addColorStop(0, 'rgba(3,3,5,0)'); g.addColorStop(1, 'rgba(3,3,5,.55)');
  c.fillStyle = g; c.fillRect(0, 0, W, H);
  g = c.createRadialGradient(W / 2, G.apex + G.nh, 0, W / 2, G.apex + G.nh, G.pw * 0.55);
  g.addColorStop(0, 'rgba(255,150,40,.07)'); g.addColorStop(1, 'rgba(255,150,40,0)');
  c.fillStyle = g; c.fillRect(0, 0, W, H);
}

function paintBezel() {
  const { W, H, rimY, narrow } = G, lid = narrow ? 16 : 26, rimW = narrow ? 3.5 : 5;
  const xs = []; for (let i = 0; i <= 120; i++) xs.push(-20 + (W + 40) * i / 120);
  const curve = (off) => xs.map(x => `${x.toFixed(1)} ${(rimY(x) + off).toFixed(1)}`);
  const band = (a, b) => 'M' + curve(a).join('L') + 'L' + curve(b).reverse().join('L') + 'Z';
  bezel.setAttribute('viewBox', `0 0 ${W} ${H}`);
  bezel.innerHTML = `<defs>
    <linearGradient id="nd-lid" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#17181b"/><stop offset=".7" stop-color="#0b0b0d"/><stop offset="1" stop-color="#000"/></linearGradient>
    <linearGradient id="nd-rim" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#7d8089"/><stop offset=".3" stop-color="#d9dce1"/><stop offset=".5" stop-color="#f6f7f8"/><stop offset=".7" stop-color="#d9dce1"/><stop offset="1" stop-color="#7d8089"/></linearGradient></defs>
    <path d="${band(-rimW - lid - 400, -rimW - lid)}" fill="var(--nd-out,#050506)"/>
    <path d="${band(-rimW - lid, 0.6)}" fill="url(#nd-lid)"/>
    <path d="M${curve(-rimW - lid).join('L')}" fill="none" stroke="rgba(255,255,255,.06)" stroke-width="1"/>
    <path d="${band(-rimW, 0.6)}" fill="#000"/>`;
}

/* ---------- the notch shape (NotchShape: outward top corners, round bottom), bent by the lens ---------- */
function sizeFor(p) {
  if (!G) return { w: 0, h: 0, t: 6, b: 14 };
  const { nw, nh, pw, W } = G;
  switch (p) {
    case 'peek': return { w: nw + 14 + 68, h: nh + 3, t: 7, b: 15 };   /* ears of 34: both eyes sit beside the camera */
    case 'open': return { w: pw, h: panelH, t: G.narrow ? 10 : 19, b: G.narrow ? 22 : 24 };
    case 'compact': return { w: nw + 12 + 116, h: nh, t: 6, b: 14 };
    case 'banner': return { w: Math.min(W - 24, Math.max(nw + 12 + 116, 340)), h: nh + 34, t: 12, b: 20 };
    default: return { w: nw + 12, h: nh, t: 6, b: 14 };
  }
}
const SPRING = { open: [0.42, 0.8], peek: [0.3, 0.62], banner: [0.4, 0.68], rest: [0.45, 1], compact: [0.45, 1] };
class Spring {
  constructor(x) { this.x = this.t = x; this.v = 0; }
  step(dt, resp, damp) { const w = 2 * Math.PI / resp; for (let i = 0; i < 4; i++) { const a = -w * w * (this.x - this.t) - 2 * damp * w * this.v; this.v += a * dt / 4; this.x += this.v * dt / 4; } }
  get still() { return Math.abs(this.x - this.t) < 0.05 && Math.abs(this.v) < 0.05; }
}
const sp = { w: new Spring(0), h: new Spring(0), t: new Spring(6), b: new Spring(14) };
let panelH = 204;
function measure() { panelH = Math.ceil(panel.offsetHeight); }
function shapePath(w, h, t, b) {
  b = Math.min(b, h / 2, Math.max(0, w / 2 - t)); t = Math.min(t, w / 2);
  const P = [[0, 0]];
  const quad = (p0, c, p1, n = 6) => { for (let i = 1; i <= n; i++) { const u = i / n, a = (1 - u) * (1 - u), m = 2 * (1 - u) * u, z = u * u; P.push([a * p0[0] + m * c[0] + z * p1[0], a * p0[1] + m * c[1] + z * p1[1]]); } };
  const seg = (p0, p1, n) => { for (let i = 1; i <= n; i++) { const u = i / n; P.push([p0[0] + (p1[0] - p0[0]) * u, p0[1] + (p1[1] - p0[1]) * u]); } };
  quad([0, 0], [t, 0], [t, t]); seg([t, t], [t, h - b], 1);
  quad([t, h - b], [t, h], [t + b, h]); seg([t + b, h], [w - t - b, h], 18);
  quad([w - t - b, h], [w - t, h], [w - t, h - b]); seg([w - t, h - b], [w - t, t], 1);
  quad([w - t, t], [w - t, 0], [w, 0]);
  /* the app's flat NotchShape; its top hangs from the screen edge (the bezel hides the corners the lens bends away) */
  return 'path("M' + P.map(([x, y]) => x.toFixed(1) + ' ' + (y + 1).toFixed(1)).join('L') + 'Z")';
}
function drawIsland(force) {
  const w = Math.max(1, sp.w.x), h = Math.max(1, sp.h.x), dm = G.drop(w / 2);
  island.style.width = w.toFixed(1) + 'px';
  island.style.height = (h + 2).toFixed(1) + 'px';
  island.style.left = (G.cx - w / 2).toFixed(1) + 'px';
  island.style.top = (G.apex - 1) + 'px';
  shape.style.clipPath = shapePath(w, h, sp.t.x, sp.b.x);
  const shadow = phase === 'open' ? 0.55 : 0;
  island.style.setProperty('--shadow', shadow);
}

/* ---------- notch phases (NotchController's hover intent) ---------- */
let phase = 'rest', pinned = false, entered = false, openTimer = 0, closeTimer = 0, bannerTimer = 0, showsSettings = false, tab = 'pet';
const restingPhase = () => idle() ? 'rest' : 'compact';
function setPhase(p) {
  clearTimeout(openTimer); openTimer = 0;
  if (p === phase) return;
  if (p !== 'open') { showsSettings = false; panel.classList.remove('set'); pinned = false; entered = false; }
  phase = p;
  island.dataset.phase = p;
  hit.setAttribute('aria-expanded', p === 'open');
  root.classList.toggle('is-open', p === 'open');
  root.classList.toggle('is-busy', p === 'compact' || p === 'banner');
  if (p === 'open') { root.classList.add('seen'); measure(); renderAll(); }
  retarget();
  wake();
}
function retarget() { const s = sizeFor(phase); sp.w.t = s.w; sp.h.t = s.h; sp.t.t = s.t; sp.b.t = s.b; }
function openNow(pin) { if (pin) { pinned = true; entered = false; } setPhase('open'); }
function close() { setPhase(restingPhase()); }

/* pointer in stage coordinates */
let ptr = null, ptrMoved = 0, lastMove = performance.now();
function local(e, el = root) { const r = el.getBoundingClientRect(), w = el === root ? r.width : el.offsetWidth || r.width, h = el === root ? r.height : el.offsetHeight || r.height; return { x: (e.clientX - r.left) * w / r.width, y: (e.clientY - r.top) * h / r.height }; }
function hot(p) {
  const s = sizeFor(phase === 'peek' ? 'rest' : phase);
  return Math.abs(p.x - G.cx) < s.w / 2 + 16 && p.y < G.apex + s.h + 18;
}
function insideOpen(p) { const w = sp.w.t; return Math.abs(p.x - G.cx) < w / 2 + 18 && p.y < G.apex + sp.h.t + G.drop(w / 2) + 18 && p.y > -10; }
function onMove(e) {
  const p = local(e);
  if (ptr && Math.hypot(p.x - ptr.x, p.y - ptr.y) > 1.5) { lastMove = performance.now(); }
  ptr = p; ptrMoved = performance.now();
  if (e.pointerType === 'mouse') {
    tiltTarget.x = (p.x / G.W - 0.5); tiltTarget.y = (p.y / G.H - 0.5); tiltTarget.on = true;
    if (phase === 'open') {
      if (insideOpen(p)) { entered = true; clearTimeout(closeTimer); closeTimer = 0; }
      else if (!pinned || entered) { if (!closeTimer) closeTimer = setTimeout(() => { closeTimer = 0; close(); }, 140); }
    } else if (hot(p)) {
      if (phase === 'rest') setPhase('peek');
      if (!openTimer) openTimer = setTimeout(() => { openTimer = 0; if (ptr && hot(ptr)) openNow(false); }, 250);
    } else if (phase === 'peek') { setPhase('rest'); }
    else { clearTimeout(openTimer); openTimer = 0; }
  }
  wake();
}
root.addEventListener('pointermove', onMove);
root.addEventListener('pointerdown', e => {
  const p = local(e); ptr = p; lastMove = awaySince = performance.now();
  if (phase === 'open' && !insideOpen(p) && !e.target.closest('.nd-badge')) close();
});
root.addEventListener('pointerleave', e => {
  tiltTarget.on = false;
  if (e.pointerType !== 'mouse') return;      /* a finger lifting keeps its spot: the pet heads for the last tap */
  ptr = null;
  clearTimeout(openTimer); openTimer = 0;
  if (phase === 'peek') setPhase('rest');
  if (phase === 'open' && (!pinned || entered)) close();
});
hit.addEventListener('click', () => openNow(true));
badge.addEventListener('click', () => openNow(true));
root.addEventListener('keydown', e => { if (e.key === 'Escape' && phase === 'open') { close(); hit.focus(); } });

/* ---------- cursor-tracking tilt, with parallax from the layers' depth ---------- */
const tiltTarget = { x: 0, y: 0, on: false }, tiltNow = { x: 0, y: 0 };
const canTilt = !touchOnly && !reduce;
function stepTilt(dt) {
  if (!canTilt) return false;
  const k = phase === 'open' ? 0 : 1;               /* still while you use the panel, so it stays crisp and easy to click */
  const tx = tiltTarget.on ? tiltTarget.x * k : 0, ty = tiltTarget.on ? tiltTarget.y * k : 0;
  const a = 1 - Math.exp(-dt * 5);
  tiltNow.x += (tx - tiltNow.x) * a; tiltNow.y += (ty - tiltNow.y) * a;
  tilt.style.transform = `rotateX(${(-tiltNow.y * 8).toFixed(3)}deg) rotateY(${(tiltNow.x * 10).toFixed(3)}deg)`;
  glare.style.setProperty('--gx', (50 + tiltNow.x * 60).toFixed(1) + '%');
  glare.style.setProperty('--gy', (30 + tiltNow.y * 40).toFixed(1) + '%');
  return Math.abs(tx - tiltNow.x) > 1e-4 || Math.abs(ty - tiltNow.y) > 1e-4;
}

/* ---------- pets ---------- */
const roomHost = $('.nd-roompet');
let roomPet = null, deskPet = null, petOut = false, going = false;
function petState() {
  const ph = T.phase, focusRunning = running() && ph === 'focus';
  return { size: A.size, speed: A.speed, tint: PET_TINT[ph], mood: focusRunning ? 'sleep' : (!idle() && ph !== 'focus') ? 'play' : 'awake' };
}
function mountRoom() { if (roomPet) roomPet.destroy(); roomPet = Pets ? Pets.mount(roomHost, Object.assign({ kind: A.pet, place: 'room' }, petState())) : null; }
function deskFrom() { return { x: G.cx, y: G.apex + G.nh - 2 }; }
function letOut() {
  if (petOut || !Pets || !Pets.supports(A.pet, 'desk')) return;
  petOut = true; going = false; room.classList.add('out'); awaySince = performance.now();
  deskPet = Pets.mount(desk, Object.assign({ kind: A.pet, place: 'desk', from: deskFrom(), follows: A.follows, visible: A.visible }, petState()));
  trip = 'leaving'; clearTimeout(tripTimer); tripTimer = setTimeout(() => { if (trip === 'leaving') { trip = null; updateDoor(); } }, 1600);
  updateDoor(); wake();
}
function callHome() {
  if (!petOut || going) return;
  going = true; trip = 'home'; updateDoor();
  const d = deskFrom();
  /* home is the notch itself: done once the head is under it */
  deskPet.recall({ x: d.x, y: G.apex + 4, r: Math.max(G.nh, G.nw * 0.3) }, () => { deskPet.destroy(); deskPet = null; petOut = false; going = false; trip = null; room.classList.remove('out'); updateDoor(); });
}
const petName = () => A.pet === 'chameleon' ? 'Chameleon' : 'Gecko';
let trip = null;   /* 'leaving' | 'home' while the pet walks out or back, like PetRoom.trip */
function updateDoor() {
  const out = petOut || trip === 'leaving', door = $('.nd-door');
  door.querySelector('.ic').innerHTML = out ? I.house : I.out;
  door.querySelector('.tx').textContent = out ? 'Call Home' : 'Let Out';
  door.classList.toggle('busy', trip === 'home');
  door.setAttribute('aria-label', out ? 'Call home' : 'Let out');
  room.title = (out ? 'Click to call the ' : 'Click to let the ') + petName().toLowerCase() + (out ? ' home' : ' out');
  /* one caption at a time: a drop beats a walk, a walk beats "out" */
  const cap = $('.nd-caption'), drop = room.classList.contains('drop');
  let c = null;
  if (drop) c = [I.tray, petOut ? `Let go — I’ll pass it to the ${petName().toLowerCase()}` : `Let go: the ${petName().toLowerCase()} will take it`];
  else if (trip === 'home') c = [I.house, `${petName()} is heading home`];
  else if (trip === 'leaving') c = [I.out, `${petName()} is heading out`];
  else if (petOut) c = [I.out, `${petName()} is out and about`];
  cap.hidden = !c; cap.classList.toggle('drop', drop);
  if (c) { cap.querySelector('.ic').innerHTML = c[0]; cap.querySelector('.tx').textContent = c[1]; }
}
room.addEventListener('click', e => { if (e.target.closest('.nd-file')) return; petOut ? callHome() : letOut(); });
room.addEventListener('pointermove', e => { roomPtr = local(e, roomHost); });
room.addEventListener('pointerleave', () => { roomPtr = null; });
let roomPtr = null, tripTimer = 0;

/* ---------- panel rendering ---------- */
const statusEl = $('.nd-status'), countEl = $('.nd-count'), dial = $('.nd-dial'), ring = $('.nd-dial .ring'), cring = $('.cring');
function statusLine() {
  if (showsSettings) return 'Settings';
  if (idle()) return T.phase === 'focus' ? 'Ready to focus' : T.phase === 'shortBreak' ? 'Break is ready' : 'Long break is ready';
  const round = G.narrow ? `${T.round}/${T.s.rounds}` : `round ${T.round} of ${T.s.rounds}`;
  return (paused() ? 'Paused' : titleName(T.phase)) + ' · ' + round;
}
function renderTimer() {
  const tint = TINT[T.phase];
  root.style.setProperty('--tint', tint);
  statusEl.classList.toggle('idle', idle());
  room.classList.toggle('quiet', running() && T.phase === 'focus');
  statusEl.querySelector('span').textContent = statusLine();
  countEl.querySelector('b').textContent = T.done;
  countEl.classList.toggle('has', T.done > 0);
  const rem = remaining(), pr = progress();
  $('.dtime').textContent = digits(rem);
  $('.dlabel').textContent = inlineName(T.phase);
  ring.style.strokeDashoffset = (1000 * pr).toFixed(1);
  dial.classList.toggle('dim', paused());
  cring.style.strokeDashoffset = (100 * pr).toFixed(1);
  $('.ctime').textContent = digits(rem);
  $('.nd-presets').hidden = !idle();
  const next = $('.nd-next'); next.hidden = idle();
  if (!idle()) next.querySelector('span').textContent = inlineName(nextPhase()) + ' · ' + Math.round(dur(nextPhase()) / 60) + ' min';
  for (const b of root.querySelectorAll('[data-preset]')) { const s = PRESETS[+b.dataset.preset][1]; b.classList.toggle('on', s.focus === T.s.focus && s.shortBreak === T.s.shortBreak); }
  const pips = $('.nd-pips');
  if (pips.children.length !== T.s.rounds) pips.innerHTML = '<i></i>'.repeat(T.s.rounds);
  [...pips.children].forEach((p, i) => { const n = i + 1; p.style.setProperty('--f', n < T.round ? 1 : n === T.round ? (T.phase === 'focus' ? pr : 1) : 0); });
  const stop = root.querySelector('[data-act=stop]'), play = root.querySelector('[data-act=play]'), skip = root.querySelector('[data-act=skip]');
  const fresh = idle() && T.round === 1 && T.phase === 'focus';
  stop.disabled = fresh; stop.innerHTML = idle() ? I.reset : I.stop; stop.setAttribute('aria-label', idle() ? 'Reset' : 'Stop');
  play.innerHTML = running() ? I.pause : I.play; play.setAttribute('aria-label', running() ? 'Pause' : paused() ? 'Resume' : 'Start');
  skip.classList.toggle('gone', idle()); skip.tabIndex = idle() ? -1 : 0;
}
function renderShelf() {
  const n = shelf.length, show = shelf.slice(-4).reverse();
  const esc = t => t.replace(/[&<>"']/g, c => '&#' + c.charCodeAt(0) + ';');
  shelfEl.innerHTML = show.map(f => `<span class="nd-file${f.url ? ' pic' : ''}" draggable="true" data-id="${f.id}" title="${esc(f.name)}">${f.url ? `<img src="${f.url}" alt="">` : `<i>${esc(f.ext.slice(0, 4))}</i>`}<button class="x" type="button" aria-label="Take ${esc(f.name)} off the tray">${I.x}</button></span>`).join('') + (n > 4 ? `<span class="nd-more">+${n - 4}</span>` : '');
}
shelfEl.addEventListener('click', e => {
  const x = e.target.closest('.x'); if (!x) return;
  e.stopPropagation(); removeFile(+x.parentElement.dataset.id);
});
shelfEl.addEventListener('dragstart', e => { const f = e.target.closest('.nd-file'); if (!f) return; const it = shelf.find(s => s.id === +f.dataset.id); e.dataTransfer.setData('text/plain', it ? it.name : ''); e.dataTransfer.effectAllowed = 'copy'; dragOut = it; });
shelfEl.addEventListener('dragend', e => { if (dragOut && e.dataTransfer.dropEffect !== 'none' && (A.removeAfter !== e.altKey)) removeFile(dragOut.id); dragOut = null; });
let dragOut = null, fileId = 1;
function removeFile(id) { const i = shelf.findIndex(s => s.id === id); if (i < 0) return; if (shelf[i].url) URL.revokeObjectURL(shelf[i].url); shelf.splice(i, 1); renderShelf(); if (showsSettings && tab === 'tray') renderSettings(); }
function addFile(name, type, blob) {
  const ext = (name.includes('.') ? name.split('.').pop() : type.split('/').pop() || 'file').toLowerCase();
  const url = blob && /^image\//.test(type) && blob.size < 30e6 ? URL.createObjectURL(blob) : null;   /* stays in this tab, nothing is uploaded */
  shelf.push({ id: fileId++, name, ext, url });
  renderShelf(); if (showsSettings && tab === 'tray') renderSettings();
}

/* settings: Pet, Timer, Tray (NotchPanelViews' SettingsView) */
const seg = (key, opts, sel, w) => `<span class="nd-seg" style="--sw:${w}px;--si:${sel}" data-seg="${key}">${opts.map((o, i) => `<button type="button" data-i="${i}" class="${i === sel ? 'on' : ''}">${o}</button>`).join('')}</span>`;
const row = (title, ctl) => `<div class="nd-row"><span>${title}</span>${ctl}</div>`;
const sw = (key, on) => `<button type="button" class="nd-sw ${on ? 'on' : ''}" role="switch" aria-checked="${on}" data-sw="${key}" aria-label="${key}"></button>`;
const step = (key, val, min, max, mins) => `<span class="nd-step" data-step="${key}"><button type="button" data-d="-1" aria-label="Less" ${val <= min ? 'disabled' : ''}>${I.minus}</button><b>${mins ? val + ' min' : val}</b><button type="button" data-d="1" aria-label="More" ${val >= max ? 'disabled' : ''}>${I.plus}</button></span>`;
const STEPS = { focus: [5, 120, 5], shortBreak: [1, 30, 1], longBreak: [5, 60, 5], rounds: [2, 8, 1] };
function renderSettings() {
  const tabs = ['Pet', 'Timer', 'Tray'], ti = ['pet', 'timer', 'tray'].indexOf(tab);
  let left = '', right = '';
  if (tab === 'pet') {
    left = row('Pet', seg('pet', ['Gecko', 'Chameleon'], A.pet === 'gecko' ? 0 : 1, 74))
      + row('Size', seg('size', SIZES.map(s => s[0]), SIZES.findIndex(s => s[1] === A.size), 30))
      + row('Speed', seg('speed', SPEEDS.map(s => s[0]), SPEEDS.findIndex(s => s[1] === A.speed), 52))
      + row('Home after', seg('home', HOME.map(m => m ? m : '∞'), HOME.indexOf(A.home), 26));
    right = row('Follows the pointer', sw('follows', A.follows)) + row('Walks on windows', sw('windows', A.windows)) + row('Visible on screen', sw('visible', A.visible))
      + row(A.pet === 'chameleon' ? 'Exact chameleon colors' : 'Precise window tracking', A.access ? '<span class="nd-ok">✓</span>' : '<button type="button" class="nd-act" data-allow>Allow</button>');
  } else if (tab === 'timer') {
    left = row('Focus', step('focus', T.s.focus / 60, 5, 120, true)) + row('Break', step('shortBreak', T.s.shortBreak / 60, 1, 30, true))
      + row('Long break', step('longBreak', T.s.longBreak / 60, 5, 60, true)) + row('Rounds to long break', step('rounds', T.s.rounds, 2, 8, false));
    right = row('Breaks start on their own', sw('autoStartBreaks', T.s.autoStartBreaks)) + row('Focus starts on its own', sw('autoStartFocus', T.s.autoStartFocus)) + row('Sound when a phase ends', sw('sound', T.s.sound));
  } else {
    const n = shelf.length;
    left = row(n ? `On the tray: ${n}` : 'The tray is empty', n ? '<button type="button" class="nd-act" data-clear>Clear</button>' : '<span class="nd-ok">✓</span>')
      + row('Clipboard onto the pet', '<button type="button" class="nd-act" data-put>Put</button>');
    right = row('Remove after dragging out', sw('removeAfter', A.removeAfter))
      + `<p class="nd-hint">Drop a file on the pet or into the notch. Hold ⌥ while dragging out to do the opposite. In this demo files never leave your browser.</p>`;
  }
  settingsEl.innerHTML = `<div class="nd-tabs">${seg('tab', tabs, ti, G.narrow ? 84 : 92)}</div><div class="nd-cols"><div>${left}</div><div>${right}</div></div>`;
}
settingsEl.addEventListener('click', e => {
  const b = e.target.closest('button'); if (!b) return;
  const sg = b.closest('[data-seg]');
  if (sg) {
    const i = +b.dataset.i, k = sg.dataset.seg;
    if (k === 'tab') { tab = ['pet', 'timer', 'tray'][i]; renderSettings(); remeasure(); return; }
    if (k === 'pet') { const kind = i ? 'chameleon' : 'gecko'; if (kind !== A.pet) { A.pet = kind; A.access = false; if (petOut) { deskPet.destroy(); deskPet = null; petOut = false; room.classList.remove('out'); } mountRoom(); updateDoor(); } }
    if (k === 'size') { A.size = SIZES[i][1]; pushPet(); }
    if (k === 'speed') { A.speed = SPEEDS[i][1]; pushPet(); }
    if (k === 'home') A.home = HOME[i];
    sg.style.setProperty('--si', i); [...sg.children].forEach((c, j) => c.classList.toggle('on', j === i));
    if (k === 'pet') renderSettings();
    return;
  }
  if (b.dataset.sw) {
    const k = b.dataset.sw;
    if (k in T.s) T.s[k] = !T.s[k]; else A[k] = !A[k];
    const on = k in T.s ? T.s[k] : A[k];
    b.classList.toggle('on', on); b.setAttribute('aria-checked', on);
    pushPet(); return;
  }
  const stp = b.closest('[data-step]');
  if (stp) {
    const k = stp.dataset.step, [mn, mx, st] = STEPS[k], mins = k !== 'rounds';
    const cur = mins ? T.s[k] / 60 : T.s[k], nv = clamp(cur + st * +b.dataset.d, mn, mx);
    T.s[k] = mins ? nv * 60 : nv; T.round = Math.min(T.round, T.s.rounds);
    renderSettings(); renderTimer(); return;
  }
  if ('allow' in b.dataset) { A.access = true; renderSettings(); }
  if ('clear' in b.dataset) { while (shelf.length) removeFile(shelf[0].id); }
  if ('put' in b.dataset) addFile('Clipboard.txt', 'text/plain', null);
});
function pushPet() { const s = petState(); if (roomPet) roomPet.set(s); if (deskPet) deskPet.set(Object.assign({ follows: A.follows, visible: A.visible }, s)); }
function remeasure() { requestAnimationFrame(() => { measure(); retarget(); wake(); }); }

$('.nd-gear').addEventListener('click', () => {
  showsSettings = !showsSettings;
  panel.classList.toggle('set', showsSettings);
  $('.nd-gear').innerHTML = showsSettings ? I.x : I.sliders;
  $('.nd-gear').setAttribute('aria-label', showsSettings ? 'Close settings' : 'Settings');
  if (showsSettings) renderSettings();
  renderTimer(); remeasure();
});
$('.nd-presets').addEventListener('click', e => { const b = e.target.closest('[data-preset]'); if (!b) return; Object.assign(T.s, PRESETS[+b.dataset.preset][1]); renderTimer(); });
$('.nd-ctl').addEventListener('click', e => {
  const b = e.target.closest('[data-act]'); if (!b) return;
  const a = b.dataset.act;
  if (a === 'play') handle(running() ? (tPause(), []) : tStart());
  if (a === 'stop') handle(tStop());
  if (a === 'skip') handle(tAdvance(false));
  renderTimer(); pushPet();
});
function renderAll() { renderTimer(); renderShelf(); if (showsSettings) renderSettings(); updateDoor(); }

/* timer events: the pet sleeps at home during focus, comes out to play on a break */
function handle(events) {
  for (const [ev, ph] of events) {
    if (ev === 'started' && ph === 'focus' && petOut) callHome();
    if (ev === 'started' && ph !== 'focus' && !petOut && A.visible) setTimeout(letOut, 500);
    if (ev === 'finished') {
      if (T.s.sound) chime(ph === 'focus');
      if (ph === 'focus') { countEl.classList.remove('pop'); void countEl.offsetWidth; countEl.classList.add('pop'); }
      if (phase !== 'open') showBanner(ph);
    }
  }
  if (events.length) { pushPet(); renderTimer(); if (phase === 'compact' && idle()) setPhase('rest'); if (phase === 'rest' && !idle()) setPhase('compact'); }
}
function showBanner(ended) {
  const b = $('.nd-banner');
  if (ended === 'focus') b.innerHTML = `<span class="tomato">${I.tomato}</span>Pomodoro done · ${inlineName(T.phase)}, ${Math.round(dur(T.phase) / 60)} min`;
  else b.innerHTML = `<span class="dot" style="background:${TINT.shortBreak}"></span>Break’s over · back to work`;
  setPhase('banner');
  clearTimeout(bannerTimer);
  bannerTimer = setTimeout(() => { if (phase === 'banner') setPhase(restingPhase()); }, 3600);
}
let audio = null;
function chime(focusDone) {
  try {
    audio = audio || new (window.AudioContext || window.webkitAudioContext)();
    const t0 = audio.currentTime;
    (focusDone ? [784, 1047] : [659, 523]).forEach((f, i) => {
      const o = audio.createOscillator(), g = audio.createGain();
      o.type = 'sine'; o.frequency.value = f; o.connect(g); g.connect(audio.destination);
      const t = t0 + i * 0.16; g.gain.setValueAtTime(0, t); g.gain.linearRampToValueAtTime(0.08, t + 0.02); g.gain.exponentialRampToValueAtTime(0.0001, t + 0.5);
      o.start(t); o.stop(t + 0.55);
    });
  } catch (_) { /* no sound, no problem */ }
}

/* ---------- file tray: drop files from your own desktop onto the notch ---------- */
let dragDepth = 0;
const hasFiles = e => e.dataTransfer && [...e.dataTransfer.types].includes('Files');
root.addEventListener('dragenter', e => { if (!hasFiles(e)) return; e.preventDefault(); dragDepth++; if (phase !== 'open') openNow(true); room.classList.add('drop'); updateDoor(); });
root.addEventListener('dragover', e => { if (!hasFiles(e)) return; e.preventDefault(); e.dataTransfer.dropEffect = 'copy'; });
root.addEventListener('dragleave', e => { if (!hasFiles(e)) return; if (--dragDepth <= 0) { dragDepth = 0; room.classList.remove('drop'); updateDoor(); } });
root.addEventListener('drop', e => {
  if (!hasFiles(e)) return; e.preventDefault(); dragDepth = 0; room.classList.remove('drop'); updateDoor();
  for (const f of e.dataTransfer.files) addFile(f.name, f.type || '', f);
  if (showsSettings) { showsSettings = false; panel.classList.remove('set'); $('.nd-gear').innerHTML = I.sliders; remeasure(); }
});

/* ---------- one loop: springs, tilt, timer, pets' pointer ---------- */
let rafOn = false, last = 0, visible = true, lastSec = -1, awaySince = performance.now();
function wake() { if (!rafOn && visible) { rafOn = true; last = performance.now(); requestAnimationFrame(loop); } }
function loop(now) {
  const dt = Math.min(1 / 30, (now - last) / 1000); last = now;
  let busy = false;
  const [resp, damp] = SPRING[phase];
  for (const s of Object.values(sp)) { if (reduce) { s.x = s.t; s.v = 0; } else s.step(dt, resp, damp); if (!s.still) busy = true; }
  drawIsland();
  if (stepTilt(dt)) busy = true;
  handle(tTick());
  const sec = Math.floor(remaining());
  if (sec !== lastSec) { lastSec = sec; renderTimer(); }
  if (!idle() || petOut || phase === 'open') busy = true;
  /* pets get the pointer in their own coordinates */
  const still = (now - lastMove) / 1000;
  if (deskPet) {
    const p = ptr && G ? { x: ptr.x, y: ptr.y } : null;
    deskPet.set({ pointer: p, still });
    /* "Home after N min without attention" (60× faster here): counts while the pointer is away */
    if (ptr && !touchOnly) awaySince = now;
    if (A.home && !going && (now - awaySince) / 1000 > A.home) callHome();
  }
  if (roomPet) roomPet.set({ pointer: roomPtr, still });
  if (busy) requestAnimationFrame(loop); else rafOn = false;
}
new IntersectionObserver(es => { visible = es[es.length - 1].isIntersecting; if (visible) wake(); }).observe(root);
document.addEventListener('visibilitychange', () => { if (!document.hidden) wake(); });

/* ---------- start ---------- */
/* for tests: document.querySelector(".nd").debug() */
root.debug = () => ({ phase, petOut, desk: deskPet && deskPet.info(), room: roomPet && roomPet.info(), ptr });
mountRoom();
renderAll();
let lastW = 0;
new ResizeObserver(() => { const w = root.clientWidth; if (Math.abs(w - lastW) < 1) return; lastW = w; layout(); renderAll(); measure(); retarget(); wake(); }).observe(root);
})();
