/* Tomatail pets for the website: a JS port of the app's drawing rules
   (top-down view, flat fills, amber eyes, flat 16% shadow, sizes as fractions of length L). */
{
const TAU = Math.PI * 2;
const lerp = (a, b, u) => a + (b - a) * u;
const clamp = (x, a, b) => Math.max(a, Math.min(b, x));
const wrap = a => Math.atan2(Math.sin(a), Math.cos(a));
const rnd = (a, b) => a + Math.random() * (b - a);
const ease = u => u * u * (3 - 2 * u);
function profile(keys, t) {
  if (t <= keys[0][0]) return keys[0][1];
  for (let i = 1; i < keys.length; i++) if (t <= keys[i][0]) {
    const [t0, v0] = keys[i - 1], [t1, v1] = keys[i];
    return lerp(v0, v1, (t - t0) / (t1 - t0));
  }
  return keys[keys.length - 1][1];
}
function smoothClosed(ctx, P) {
  const n = P.length;
  ctx.moveTo(P[0][0], P[0][1]);
  for (let i = 0; i < n; i++) {
    const a = P[(i - 1 + n) % n], b = P[i], c = P[(i + 1) % n], d = P[(i + 2) % n];
    ctx.bezierCurveTo(b[0] + (c[0] - a[0]) / 6, b[1] + (c[1] - a[1]) / 6, c[0] - (d[0] - b[0]) / 6, c[1] - (d[1] - b[1]) / 6, c[0], c[1]);
  }
  ctx.closePath();
}
function poly(ctx, P) { ctx.moveTo(P[0][0], P[0][1]); for (let i = 1; i < P.length; i++) ctx.lineTo(P[i][0], P[i][1]); ctx.closePath(); }
function circle(ctx, p, r) { ctx.moveTo(p[0] + r, p[1]); ctx.arc(p[0], p[1], r, 0, TAU); }

/* ---------- chain (follow the leader) ---------- */
function makeChain(head, ang, segs) {
  const pts = [head.slice()];
  for (const s of segs) { const p = pts[pts.length - 1]; pts.push([p[0] - Math.cos(ang) * s, p[1] - Math.sin(ang) * s]); }
  return pts;
}
function follow(pts, segs, maxB, heading) {
  for (let i = 1; i < pts.length; i++) {
    const a = pts[i - 1], b = pts[i];
    let ang = Math.atan2(b[1] - a[1], b[0] - a[0]);
    const prev = i === 1 ? heading + Math.PI : Math.atan2(a[1] - pts[i - 2][1], a[0] - pts[i - 2][0]);
    const m = maxB[i] ?? 0.4;
    const d = wrap(ang - prev);
    if (d > m) ang = prev + m; else if (d < -m) ang = prev - m;
    pts[i] = [a[0] + Math.cos(ang) * segs[i - 1], a[1] + Math.sin(ang) * segs[i - 1]];
  }
}
/* bend the chain from joint k on by extra angles (tail curl, sway); drawing only */
function bent(pts, segs, from, extra) {
  const out = pts.map(p => p.slice());
  for (let i = from; i < out.length; i++) {
    const a = out[i - 1], o0 = pts[i - 1], o1 = pts[i], oPrev = pts[i - 2] || [o0[0] + 1, o0[1]];
    const rel = wrap(Math.atan2(o1[1] - o0[1], o1[0] - o0[0]) - Math.atan2(o0[1] - oPrev[1], o0[0] - oPrev[0]));
    const pa = out[i - 2] || oPrev;
    const ang = Math.atan2(a[1] - pa[1], a[0] - pa[0]) + rel + extra(i);
    out[i] = [a[0] + Math.cos(ang) * segs[i - 1], a[1] + Math.sin(ang) * segs[i - 1]];
  }
  return out;
}
/* samples along a chain: point, forward, normal, t (0 snout .. 1 tail) */
function sampler(pts, heading) {
  const cum = [0];
  for (let i = 1; i < pts.length; i++) cum.push(cum[i - 1] + Math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1]));
  const tot = cum[cum.length - 1];
  const tang = pts.map((p, i) => {
    let fx = 0, fy = 0;
    if (i === 0) { fx = Math.cos(heading); fy = Math.sin(heading); }
    if (i > 0) { fx += pts[i - 1][0] - p[0]; fy += pts[i - 1][1] - p[1]; }
    if (i < pts.length - 1) { fx += p[0] - pts[i + 1][0]; fy += p[1] - pts[i + 1][1]; }
    const l = Math.hypot(fx, fy) || 1; return [fx / l, fy / l];
  });
  return t => {
    const s = clamp(t, 0, 1) * tot;
    let i = 1; while (i < cum.length - 1 && cum[i] < s) i++;
    const u = clamp((s - cum[i - 1]) / ((cum[i] - cum[i - 1]) || 1), 0, 1);
    const a = pts[i - 1], b = pts[i], fa = tang[i - 1], fb = tang[i];
    let fx = lerp(fa[0], fb[0], u), fy = lerp(fa[1], fb[1], u); const l = Math.hypot(fx, fy) || 1; fx /= l; fy /= l;
    return { p: [lerp(a[0], b[0], u), lerp(a[1], b[1], u)], f: [fx, fy], n: [-fy, fx], t };
  };
}

/* ---------- lizard skeleton (gecko and chameleon share it, as in the app) ---------- */
const SEG = [0.05, 0.05, 0.06, 0.06, 0.06, 0.06, 0.06, 0.06].concat(Array(13).fill(0.54 / 13));
const MAXB = SEG.map((_, i) => i < 2 ? 0 : i === 2 ? 0.55 : i < 9 ? 0.32 : 0.42).concat([0.42]);
const GECKO_W = [[0, .030], [.03, .068], [.062, .076], [.11, .046], [.15, .052], [.24, .088], [.32, .084], [.41, .056], [.47, .044], [.7, .021], [1, .004]];
const CHAM_W = [[0, .014], [.03, .036], [.062, .052], [.095, .05], [.13, .04], [.16, .044], [.22, .062], [.29, .07], [.36, .068], [.42, .056], [.47, .04], [.56, .032], [.75, .022], [.9, .014], [1, .007]];
const T_SHOULDER = 0.195, T_HIP = 0.405, T_EYE = 0.058;

class Lizard {
  constructor(L, x, y, ang, opt) {
    Object.assign(this, { L, heading: ang, v: 0, time: 0, look: null, blink: 0, nextBlink: rnd(1, 4) }, opt);
    this.segs = SEG.map(f => f * L);
    this.pts = makeChain([x, y], ang, this.segs);
    this.legs = [[1, 1, 0], [1, -1, 1], [0, 1, 1], [0, -1, 0]].map(([front, side, grp]) => ({ front, side, grp, u: -1, foot: null, from: null, lift: 0 }));
    this.updateLegs(0);
    for (const g of this.legs) g.foot = this.home(g, 0);
  }
  hw(t) { return profile(this.widths, t) * this.L; }
  home(g, lead) {
    const s = this.S(g.front ? T_SHOULDER : T_HIP), L = this.L, w = this.hw(s.t);
    const at = [s.p[0] + s.n[0] * g.side * w * 0.7, s.p[1] + s.n[1] * g.side * w * 0.7];
    const fw = (g.front ? 0.05 : -0.025) * L + lead;
    g.attach = at;
    return [at[0] + s.n[0] * g.side * 0.095 * L + s.f[0] * fw, at[1] + s.n[1] * g.side * 0.095 * L + s.f[1] * fw];
  }
  move(dt) {
    this.time += dt;
    this.pts[0] = [this.pts[0][0] + Math.cos(this.heading) * this.v * dt, this.pts[0][1] + Math.sin(this.heading) * this.v * dt];
    follow(this.pts, this.segs, MAXB, this.heading);
    this.updateLegs(dt);
    this.nextBlink -= dt;
    if (this.nextBlink < 0) { this.blink = 0.2; this.nextBlink = rnd(2.5, 6); }
    this.blink = Math.max(0, this.blink - dt);
  }
  steer(target, rate, dt) {
    const want = Math.atan2(target[1] - this.pts[0][1], target[0] - this.pts[0][0]);
    const d = wrap(want - this.heading);
    this.heading += clamp(d, -rate * dt, rate * dt);
    return Math.hypot(target[0] - this.pts[0][0], target[1] - this.pts[0][1]);
  }
  updateLegs(dt) {
    this.S = sampler(this.pts, this.heading);
    const L = this.L, dur = this.stepTime, lead = Math.min(this.v * dur * 1.1, 0.06 * L);
    for (const g of this.legs) {
      const target = this.home(g, lead);
      if (!g.foot) continue;
      if (g.u >= 0) {
        g.u += dt / dur;
        const u = ease(Math.min(1, g.u));
        g.foot = [lerp(g.from[0], target[0], u), lerp(g.from[1], target[1], u)];
        g.lift = Math.sin(Math.PI * Math.min(1, g.u));
        if (g.u >= 1) { g.u = -1; g.lift = 0; }
      } else {
        const d = Math.hypot(g.foot[0] - target[0], g.foot[1] - target[1]);
        const busy = this.legs.some(o => o.grp !== g.grp && o.u >= 0);
        const need = this.v > 0.02 * L ? this.stride * L : 0.018 * L;
        if ((d > need && !busy) || d > 0.16 * L) { g.u = 0; g.from = g.foot.slice(); }
      }
    }
  }
  knee(g) {
    const L = this.L, u = 0.074 * L, l = 0.068 * L, a0 = g.attach, f = g.foot;
    let dx = f[0] - a0[0], dy = f[1] - a0[1], d = Math.hypot(dx, dy) || 1;
    dx /= d; dy /= d; d = clamp(d, Math.abs(u - l) + 0.5, u + l - 0.5);
    const a = (u * u - l * l + d * d) / (2 * d), h = Math.sqrt(Math.max(0, u * u - a * a));
    let px = -dy, py = dx;
    const s = this.S(g.front ? T_SHOULDER : T_HIP);
    const want = g.front ? -1 : 1;
    if (Math.sign(px * s.f[0] + py * s.f[1]) !== want) { px = -px; py = -py; }
    return [a0[0] + dx * a + px * h, a0[1] + dy * a + py * h];
  }
  toeDir(g) {
    const s = this.S(g.front ? T_SHOULDER : T_HIP), a = g.front ? 0.75 : 2.3;
    return [s.f[0] * Math.cos(a) + s.n[0] * g.side * Math.sin(a), s.f[1] * Math.cos(a) + s.n[1] * g.side * Math.sin(a)];
  }
  openness() { return (this.blink > 0 ? Math.abs(this.blink - 0.1) / 0.1 : 1) * (1 - (this.doze || 0)); }
}

/* body outline from samples, with breathing */
function outlinePts(S, hw, breath, t0 = 0, t1 = 1) {
  const left = [], right = [], n = 46;
  for (let k = 0; k <= n; k++) {
    const t = lerp(t0, t1, Math.pow(k / n, 1.25));
    const s = S(t), w = hw(t) * (t > 0.15 && t < 0.45 ? breath : 1);
    left.push([s.p[0] + s.n[0] * w, s.p[1] + s.n[1] * w]);
    right.push([s.p[0] - s.n[0] * w, s.p[1] - s.n[1] * w]);
  }
  const s0 = S(t0), w0 = hw(t0) * 0.9;
  return [[s0.p[0] + s0.f[0] * w0, s0.p[1] + s0.f[1] * w0], ...left, S(t1).p, ...right.reverse()];
}

/* the shared cartoon eye (PetPaint.eye) */
function eye(ctx, c, r, heading, open, look, col) {
  ctx.fillStyle = col.ring; ctx.beginPath(); circle(ctx, c, r * (1.06 + 0.08 * open)); ctx.fill();
  if (open > 0.04) {
    ctx.fillStyle = col.iris; ctx.beginPath(); circle(ctx, c, r); ctx.fill();
    const pr = r * 0.56;
    let ox = 0, oy = 0;
    if (look) { const dx = look[0] - c[0], dy = look[1] - c[1], d = Math.hypot(dx, dy) || 1; ox = dx / d * (r - pr) * 0.9; oy = dy / d * (r - pr) * 0.9; }
    ctx.fillStyle = col.pupil; ctx.beginPath(); circle(ctx, [c[0] + ox, c[1] + oy], pr); ctx.fill();
    if (open > 0.55) { ctx.fillStyle = 'rgba(255,255,255,.9)'; ctx.beginPath(); circle(ctx, [c[0] + ox - 0.3 * r, c[1] + oy - 0.32 * r], r * 0.2); ctx.fill(); }
  }
  if (open < 0.98) {
    const rl = r * 1.02;
    ctx.fillStyle = col.lid; ctx.beginPath(); circle(ctx, c, rl);
    if (open > 0.04) { ctx.moveTo(c[0] + rl, c[1]); ctx.ellipse(c[0], c[1], rl, rl * open, heading + Math.PI / 2, 0, TAU); }
    ctx.fill('evenodd');
  }
}

/* ---------- gecko painter (GeckoPainter) ---------- */
const GP = { body: '#8fad73', markings: '#73915c', pads: '#adc78f', ring: '#5c754a', iris: '#f0c25e', pupil: '#1c1e1a' };
function geckoShape(ctx, g, pts, col, pads, shadowOnly) {
  const L = g.L, S = sampler(pts, g.heading), hw = t => g.hw(t), breath = 1 + 0.025 * Math.sin(g.time * 2.4);
  ctx.lineCap = 'round'; ctx.lineJoin = 'round';
  for (const leg of g.legs) {
    const k = g.knee(leg);
    ctx.strokeStyle = col; ctx.lineWidth = 0.034 * L;
    ctx.beginPath(); ctx.moveTo(...leg.attach); ctx.lineTo(...k); ctx.lineTo(...leg.foot); ctx.stroke();
    const sc = 1 + 0.22 * leg.lift, grip = 1 - leg.lift, spread = 0.48 * (1 - 0.35 * leg.lift), td = g.toeDir(leg), a0 = Math.atan2(td[1], td[0]);
    ctx.fillStyle = col; ctx.beginPath(); circle(ctx, leg.foot, 0.017 * L * sc); ctx.fill();
    for (let j = -2; j <= 2; j++) {
      const a = a0 + j * spread, len = 0.034 * L * sc * (1 + 0.05 * grip) * (j === 0 ? 1.08 : 1);
      const tip = [leg.foot[0] + Math.cos(a) * len, leg.foot[1] + Math.sin(a) * len];
      ctx.lineWidth = 0.012 * L; ctx.beginPath(); ctx.moveTo(...leg.foot); ctx.lineTo(...tip); ctx.stroke();
      ctx.fillStyle = shadowOnly ? col : pads; ctx.beginPath(); circle(ctx, tip, 0.0105 * L * sc); ctx.fill(); ctx.fillStyle = col;
    }
  }
  ctx.fillStyle = col; ctx.beginPath(); smoothClosed(ctx, outlinePts(S, hw, breath)); ctx.fill();
  return S;
}
function drawGecko(ctx, g, shadow) {
  const L = g.L;
  const sway = i => i >= 9 ? 0.05 * Math.sin(g.time * 1.7 - i * 0.45) * (1 - clamp(g.v / (0.6 * L), 0, 1)) : 0;
  const pts = bent(g.pts, g.segs, 9, sway);
  shadow(c => { c.translate(0.012 * L, 0.02 * L); geckoShape(c, g, pts, '#000', '#000', true); const S = sampler(pts, g.heading); for (const sd of [1, -1]) { const s = S(T_EYE), w = g.hw(T_EYE) * 0.78; c.beginPath(); circle(c, [s.p[0] + s.n[0] * w * sd, s.p[1] + s.n[1] * w * sd], 0.034 * L * 1.12); c.fill(); } });
  const S = geckoShape(ctx, g, pts, GP.body, GP.pads);
  ctx.fillStyle = GP.markings;
  for (const t of [0.235, 0.305, 0.375, 0.52, 0.61, 0.70, 0.79, 0.87]) {
    const s = S(t); ctx.beginPath(); ctx.ellipse(s.p[0], s.p[1], 0.011 * L, g.hw(t) * 0.58, Math.atan2(s.f[1], s.f[0]), 0, TAU); ctx.fill();
  }
  const s = S(T_EYE), w = g.hw(T_EYE) * 0.78;
  for (const sd of [1, -1]) eye(ctx, [s.p[0] + s.n[0] * w * sd, s.p[1] + s.n[1] * w * sd], 0.034 * L, g.heading, g.openness(), g.look,
    { ring: GP.ring, iris: GP.iris, pupil: GP.pupil, lid: GP.body });
}

/* ---------- chameleon painter (ChameleonPainter, simplified) ---------- */
const mix = (a, b, u) => { const p = h => [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16)); const x = p(a), y = p(b); return 'rgb(' + x.map((v, i) => Math.round(lerp(v, y[i], u))).join(',') + ')'; };
const CHAM = [
  { body: '#80c74d', markings: '#5c9a39', light: '#cfe8a3' },
  { body: '#4fb39a', markings: '#2f8676', light: '#b5e3d4' },
  { body: '#d9b247', markings: '#a8772c', light: '#f3dfa0' },
  { body: '#d27c5e', markings: '#9e4d3d', light: '#f3c1a8' },
].map(p => ({ ...p, ridge: mix(p.body, '#ffffff', 0.24), ridgeShadow: mix(p.body, '#000000', 0.24), crest: mix(p.body, '#fff0cc', 0.6), fold: mix(p.body, '#000000', 0.17) }));
function chamPts(c) {
  const L = c.L, side = c.curlSide, k = 1.3 * TAU / (0.54 * L) * 1.9;
  return bent(c.pts, c.segs, 9, i => {
    const s = (i - 8) / 13;
    return side * c.curl * k * Math.pow(s, 0.9) * c.segs[i - 1] + (1 - c.curl) * 0.035 * Math.sin(c.time * 1.3 - i * 0.4) * (c.v < 0.05 * L ? 1 : 0);
  });
}
function chamEyes(c, S) {
  const s = S(0.064), w = c.hw(0.064) * 0.82;
  return [1, -1].map((sd, i) => ({ c: [s.p[0] + s.n[0] * w * sd, s.p[1] + s.n[1] * w * sd], r: 0.036 * c.L, dir: c.eyeDir[i] }));
}
function chamSilhouette(ctx, c, pts, col) {
  const L = c.L, S = sampler(pts, c.heading);
  ctx.strokeStyle = ctx.fillStyle = col; ctx.lineCap = 'round'; ctx.lineJoin = 'round'; ctx.lineWidth = 0.036 * L;
  for (const g of c.legs) { ctx.beginPath(); ctx.moveTo(...g.attach); ctx.lineTo(...c.knee(g)); ctx.lineTo(...g.foot); ctx.stroke(); ctx.beginPath(); circle(ctx, g.foot, 0.03 * L); ctx.fill(); }
  ctx.beginPath(); smoothClosed(ctx, outlinePts(S, t => c.hw(t), 1)); ctx.fill();
  for (const e of chamEyes(c, S)) { ctx.beginPath(); circle(ctx, e.c, e.r); ctx.fill(); }
}
function chamBody(ctx, c, pts, P) {
  const L = c.L, S = sampler(pts, c.heading), breath = 1 + 0.03 * Math.sin(c.time * 2);
  ctx.lineCap = 'round'; ctx.lineJoin = 'round';
  for (const g of c.legs) {
    const k = c.knee(g), td = c.toeDir(g), a = Math.atan2(td[1], td[0]);
    ctx.strokeStyle = P.body; ctx.lineWidth = 0.036 * L;
    ctx.beginPath(); ctx.moveTo(...g.attach); ctx.lineTo(...k); ctx.lineTo(...g.foot); ctx.stroke();
    for (const da of [-0.55, 0.55]) {
      const tip = [g.foot[0] + Math.cos(a + da) * 0.026 * L, g.foot[1] + Math.sin(a + da) * 0.026 * L];
      ctx.fillStyle = P.body; ctx.beginPath(); circle(ctx, tip, 0.016 * L); ctx.fill();
      ctx.fillStyle = P.light; ctx.beginPath(); circle(ctx, [lerp(g.foot[0], tip[0], 1.25), lerp(g.foot[1], tip[1], 1.25)], 0.007 * L); ctx.fill();
    }
  }
  const hw = t => c.hw(t);
  ctx.fillStyle = P.body; ctx.beginPath(); smoothClosed(ctx, outlinePts(S, hw, breath)); ctx.fill();
  ctx.fillStyle = P.markings;
  for (const t of [0.21, 0.28, 0.35, 0.55, 0.66]) { const s = S(t); ctx.beginPath(); ctx.ellipse(s.p[0], s.p[1], 0.012 * L, hw(t) * 0.85, Math.atan2(s.f[1], s.f[0]), 0, TAU); ctx.fill(); }
  const ridge = t => hw(t) * 0.36;
  ctx.save(); ctx.translate(0.006 * L, 0.011 * L); ctx.fillStyle = P.ridgeShadow; ctx.beginPath(); smoothClosed(ctx, outlinePts(S, ridge, 1, 0.1, 0.97)); ctx.fill(); ctx.restore();
  ctx.fillStyle = P.ridge; ctx.beginPath(); smoothClosed(ctx, outlinePts(S, ridge, 1, 0.1, 0.97)); ctx.fill();
  ctx.fillStyle = P.light;
  const s1 = S(0.3), s2 = S(0.42); ctx.globalAlpha = 0.8;
  for (const sd of [1, -1]) { ctx.beginPath(); ctx.moveTo(s1.p[0] + s1.n[0] * hw(0.3) * 0.6 * sd, s1.p[1] + s1.n[1] * hw(0.3) * 0.6 * sd); ctx.lineTo(s2.p[0] + s2.n[0] * hw(0.42) * 0.6 * sd, s2.p[1] + s2.n[1] * hw(0.42) * 0.6 * sd); ctx.strokeStyle = P.light; ctx.lineWidth = 0.008 * L; ctx.stroke(); }
  ctx.globalAlpha = 1;
  for (let t = 0.17; t < 0.46; t += 0.032) { const s = S(t); ctx.fillStyle = P.ridgeShadow; ctx.beginPath(); circle(ctx, [s.p[0] + 0.004 * L, s.p[1] + 0.007 * L], 0.0075 * L); ctx.fill(); ctx.fillStyle = P.crest; ctx.beginPath(); circle(ctx, s.p, 0.0075 * L); ctx.fill(); }
  const cq = [0.035, 0.07, 0.11, 0.15, 0.175].map((t, i) => { const s = S(t), w = [0.006, 0.022, 0.026, 0.016, 0][i] * L; return [s, w]; });
  ctx.fillStyle = P.ridge; ctx.beginPath(); smoothClosed(ctx, [...cq.map(([s, w]) => [s.p[0] + s.n[0] * w, s.p[1] + s.n[1] * w]), ...cq.slice(1, -1).reverse().map(([s, w]) => [s.p[0] - s.n[0] * w, s.p[1] - s.n[1] * w])]); ctx.fill();
  return S;
}
function chamEye(ctx, e, P, L, shut = 0) {
  ctx.fillStyle = P.fold; ctx.beginPath(); circle(ctx, e.c, e.r); ctx.fill();
  ctx.fillStyle = P.body; ctx.beginPath(); circle(ctx, e.c, e.r * 0.86); ctx.fill();
  ctx.strokeStyle = P.fold; ctx.lineWidth = 0.004 * L; ctx.beginPath(); circle(ctx, e.c, e.r * 0.6); ctx.stroke();
  if (shut > 0.6) { ctx.lineWidth = 0.007 * L; ctx.lineCap = 'round'; ctx.beginPath(); ctx.moveTo(e.c[0] - e.r * 0.32, e.c[1]); ctx.lineTo(e.c[0] + e.r * 0.32, e.c[1]); ctx.stroke(); return; }
  const o = [e.c[0] + Math.cos(e.dir) * e.r * 0.36, e.c[1] + Math.sin(e.dir) * e.r * 0.36], rs = e.r * 0.36;
  ctx.fillStyle = '#fcfaf2'; ctx.beginPath(); circle(ctx, o, rs * 1.15); ctx.fill();
  ctx.fillStyle = '#f0c25e'; ctx.beginPath(); circle(ctx, o, rs * 0.8); ctx.fill();
  ctx.fillStyle = '#1a1a17'; ctx.beginPath(); circle(ctx, [o[0] + Math.cos(e.dir) * rs * 0.2, o[1] + Math.sin(e.dir) * rs * 0.2], rs * 0.42); ctx.fill();
  ctx.fillStyle = 'rgba(255,255,255,.95)'; ctx.beginPath(); circle(ctx, [o[0] - rs * 0.3, o[1] - rs * 0.34], rs * 0.18); ctx.fill();
}
function drawChameleon(ctx, c, shadow, W, H) {
  const L = c.L, pts = chamPts(c), S0 = sampler(pts, c.heading);
  shadow(x => { x.translate(0.012 * L, 0.02 * L); chamSilhouette(x, c, pts, '#000'); if (c.fly) { x.beginPath(); circle(x, c.fly, 0.012 * L); x.fill(); } });
  if (c.tongue > 0 && c.tongueTarget) {
    const s = S0(0), base = [s.p[0] + s.f[0] * 0.012 * L, s.p[1] + s.f[1] * 0.012 * L], tip = [lerp(base[0], c.tongueTarget[0], c.tongue), lerp(base[1], c.tongueTarget[1], c.tongue)];
    ctx.strokeStyle = '#e6808f'; ctx.lineCap = 'round'; ctx.lineWidth = 0.014 * L; ctx.beginPath(); ctx.moveTo(...base); ctx.lineTo(...tip); ctx.stroke();
    ctx.fillStyle = '#cc6175'; ctx.beginPath(); circle(ctx, tip, 0.022 * L); ctx.fill();
  }
  const draw = P => { const S = chamBody(ctx, c, pts, P); for (const e of chamEyes(c, S)) chamEye(ctx, e, P, L, c.doze || 0); };
  if (c.wave < 1.05) {
    draw(c.prev);
    const left = [], right = [];
    for (let k = 0; k <= 30; k++) { const t = c.wave * k / 30, s = S0(t), w = c.hw(t) + 0.2 * L; left.push([s.p[0] + s.n[0] * w, s.p[1] + s.n[1] * w]); right.push([s.p[0] - s.n[0] * w, s.p[1] - s.n[1] * w]); }
    const s = S0(0); ctx.save(); ctx.beginPath(); poly(ctx, [[s.p[0] + s.f[0] * 0.3 * L + s.n[0] * 0.3 * L, s.p[1] + s.f[1] * 0.3 * L + s.n[1] * 0.3 * L], ...left, ...right.reverse(), [s.p[0] + s.f[0] * 0.3 * L - s.n[0] * 0.3 * L, s.p[1] + s.f[1] * 0.3 * L - s.n[1] * 0.3 * L]]); ctx.clip();
    draw(c.pal); ctx.restore();
  } else draw(c.pal);
  if (c.fly) {
    const f = c.fly, fl = Math.sin(c.time * 60) * 0.5;
    ctx.fillStyle = 'rgba(190,205,225,.85)';
    for (const sd of [1, -1]) { ctx.beginPath(); ctx.ellipse(f[0] + sd * 0.016 * L, f[1] - 0.008 * L, 0.02 * L, 0.009 * L * (1 + fl), sd * 0.5, 0, TAU); ctx.fill(); }
    ctx.fillStyle = '#29292d'; ctx.beginPath(); circle(ctx, f, 0.014 * L); ctx.fill();
  }
}

/* ---------- snake (SnakePainter: cylinder shading in flat steps, saddles, coils over coils) ---------- */
const SN = { body: '#8f8050', saddle: '#5c452a', rim: '#40301c', centre: '#785e38', crown: '#54422a', shade: 'rgba(33,20,8,.42)', light: 'rgba(255,240,189,.38)', ring: '#382b1a', iris: '#f0bd54', pupil: '#14120f', tongue: '#8c1c26' };
const SNAKE_W = [[0, .017], [.012, .027], [.03, .031], [.05, .026], [.075, .02], [.14, .027], [.35, .034], [.6, .029], [.82, .017], [.95, .007], [1, .002]];
const LIGHT = [-0.6, -0.8];
class Snake {
  constructor(L, x, y, ang) {
    this.L = L; this.N = 52; this.heading = ang; this.v = 0; this.time = 0; this.phase = 0; this.tongue = 0; this.nextFlick = 1;
    this.segs = Array(this.N - 1).fill(L / (this.N - 1));
    this.maxB = Array(this.N).fill(0.62); this.maxB[1] = 0;
    this.pts = makeChain([x, y], ang, this.segs);
  }
  move(dt) {
    this.time += dt;
    this.pts[0] = [this.pts[0][0] + Math.cos(this.heading) * this.v * dt, this.pts[0][1] + Math.sin(this.heading) * this.v * dt];
    follow(this.pts, this.segs, this.maxB, this.heading);
    this.nextFlick -= dt; if (this.nextFlick < 0) { this.tongue = 0.35; this.nextFlick = rnd(1.4, 3); }
    this.tongue = Math.max(0, this.tongue - dt);
  }
}
function snakeSamples(sn) {
  const S = sampler(sn.pts, sn.heading), M = 110, out = [];
  for (let k = 0; k <= M; k++) { const t = Math.pow(k / M, 1.15), s = S(t); s.w = profile(SNAKE_W, t) * sn.L; s.ls = s.n[0] * LIGHT[0] + s.n[1] * LIGHT[1]; out.push(s); }
  return out;
}
function band(S, i0, i1, off, half, cap) {
  const L = [], R = [];
  for (let i = i0; i <= i1; i++) { const s = S[i], o = off(s), h = half(s); L.push([s.p[0] + s.n[0] * (o + h), s.p[1] + s.n[1] * (o + h)]); R.push([s.p[0] + s.n[0] * (o - h), s.p[1] + s.n[1] * (o - h)]); }
  const tip = [];
  if (cap && i0 === 0) { const s = S[0], h = half(s), o = off(s), a0 = Math.atan2(s.n[1], s.n[0]); for (let k = 1; k < 8; k++) { const a = a0 - Math.PI * k / 8; tip.push([s.p[0] + s.n[0] * o + Math.cos(a) * h, s.p[1] + s.n[1] * o + Math.sin(a) * h]); } }
  return [...L.reverse(), ...tip.reverse(), ...R];
}
function snakeRun(ctx, sn, S, i0, i1) {
  const L = sn.L, fill = (P, c) => { ctx.fillStyle = c; ctx.beginPath(); poly(ctx, P); ctx.fill(); };
  fill(band(S, i0, i1, () => 0, s => s.w, true), SN.body);
  fill(band(S, i0, i1, s => -s.ls * s.w * 0.62, s => s.w * 0.4, true), SN.shade);
  // saddles across the back, with dark rims and lighter centres
  const step = 0.062 * L;
  let arc = 0;
  for (let i = 0; i < S.length; i++) {
    if (i > 0) arc += Math.hypot(S[i].p[0] - S[i - 1].p[0], S[i].p[1] - S[i - 1].p[1]);
    S[i].arc = arc;
  }
  for (let a = 0.12 * L; a < 0.93 * L; a += step) {
    let i = S.findIndex(s => s.arc >= a); if (i < i0 || i > i1 || i < 0) continue;
    const s = S[i], ang = Math.atan2(s.f[1], s.f[0]), w = s.w, c = [s.p[0] - s.n[0] * s.ls * w * 0.12, s.p[1] - s.n[1] * s.ls * w * 0.12];
    ctx.fillStyle = SN.rim; ctx.beginPath(); ctx.ellipse(c[0], c[1], 0.021 * L * (w / (0.034 * L)) + 1, w * 0.8, ang, 0, TAU); ctx.fill();
    ctx.fillStyle = SN.saddle; ctx.beginPath(); ctx.ellipse(c[0], c[1], 0.017 * L * (w / (0.034 * L)), w * 0.66, ang, 0, TAU); ctx.fill();
    ctx.fillStyle = SN.centre; ctx.beginPath(); ctx.ellipse(c[0], c[1], 0.006 * L, w * 0.25, ang, 0, TAU); ctx.fill();
    const j = S.findIndex(q => q.arc >= a + step / 2);
    if (j >= i0 && j <= i1) { const q = S[j]; ctx.fillStyle = SN.rim; for (const sd of [1, -1]) { ctx.beginPath(); circle(ctx, [q.p[0] + q.n[0] * q.w * 0.7 * sd, q.p[1] + q.n[1] * q.w * 0.7 * sd], q.w * 0.16); ctx.fill(); } }
  }
  fill(band(S, i0, i1, s => s.ls * s.w * 0.42, s => s.w * 0.13, false), SN.light);
}
function drawSnake(ctx, sn, shadow) {
  const L = sn.L, S = snakeSamples(sn), M = S.length - 1;
  shadow(x => { x.translate(0.012 * L, 0.02 * L); x.fillStyle = '#000'; x.beginPath(); poly(x, band(S, 0, M, () => 0, s => s.w, true)); x.fill(); });
  if (sn.tongue > 0) {
    const s = S[0], u = Math.sin(Math.PI * sn.tongue / 0.35), len = 0.05 * L * u, b = [s.p[0] + s.f[0] * s.w, s.p[1] + s.f[1] * s.w], e = [b[0] + s.f[0] * len, b[1] + s.f[1] * len];
    ctx.strokeStyle = SN.tongue; ctx.lineWidth = 0.005 * L; ctx.lineCap = 'round'; ctx.beginPath(); ctx.moveTo(...b); ctx.lineTo(...e);
    for (const sd of [1, -1]) { ctx.moveTo(...e); ctx.lineTo(e[0] + (s.f[0] * 0.8 + s.n[0] * 0.6 * sd) * 0.014 * L * u, e[1] + (s.f[1] * 0.8 + s.n[1] * 0.6 * sd) * 0.014 * L * u); }
    ctx.stroke();
  }
  snakeRun(ctx, sn, S, 0, M);
  // where the body crosses itself, the part nearer the head goes on top, with a small cast shadow
  const top = new Array(M + 1).fill(false);
  for (let i = 0; i <= M; i++) for (let j = i + 14; j <= M; j++) { const a = S[i], b = S[j]; if (Math.hypot(a.p[0] - b.p[0], a.p[1] - b.p[1]) < (a.w + b.w) * 0.95) { top[i] = true; break; } }
  const runs = [];
  for (let i = 0; i <= M; i++) if (top[i]) { const r = runs[runs.length - 1]; if (r && i - r[1] <= 4) r[1] = i; else runs.push([i, i]); }
  for (const [a, b] of runs.reverse()) {
    const i0 = Math.max(0, a - 4), i1 = Math.min(M, b + 4);
    ctx.save(); ctx.translate(0.006 * L, 0.01 * L); ctx.fillStyle = 'rgba(0,0,0,.2)'; ctx.beginPath(); poly(ctx, band(S, i0, i1, () => 0, s => s.w, true)); ctx.fill(); ctx.restore();
    snakeRun(ctx, sn, S, i0, i1);
  }
  // head: crown shield, eye stripe, amber eyes
  const h = S[Math.round(M * 0.026)], ang = Math.atan2(h.f[1], h.f[0]);
  ctx.fillStyle = SN.crown; ctx.beginPath(); ctx.ellipse(h.p[0] - h.f[0] * 0.004 * L, h.p[1] - h.f[1] * 0.004 * L, 0.014 * L, h.w * 0.38, ang, 0, TAU); ctx.fill();
  const e = S[Math.round(M * 0.022)];
  for (const sd of [1, -1]) eye(ctx, [e.p[0] + e.n[0] * e.w * 0.8 * sd, e.p[1] + e.n[1] * e.w * 0.8 * sd], 0.0085 * L, sn.heading, 1, sn.look, { ring: SN.ring, iris: SN.iris, pupil: SN.pupil, lid: SN.body });
}

/* ---------- cursor ---------- */
function drawCursor(ctx, p, s) {
  const P = [[0, 0], [0, 17], [4.2, 13], [7, 19.2], [9.6, 18.1], [6.9, 12], [12.4, 12]].map(([x, y]) => [p[0] + x * s, p[1] + y * s]);
  ctx.save(); ctx.shadowColor = 'rgba(0,0,0,.25)'; ctx.shadowBlur = 3 * s; ctx.shadowOffsetY = 1 * s;
  ctx.fillStyle = '#111'; ctx.strokeStyle = '#fff'; ctx.lineWidth = 1.4 * s; ctx.lineJoin = 'round';
  ctx.beginPath(); poly(ctx, P); ctx.stroke(); ctx.shadowColor = 'transparent'; ctx.fill(); ctx.restore();
}
/* cursor that rests, then glides to a new spot */
class Pointer {
  constructor(W, H) { this.W = W; this.H = H; this.p = [W * 0.7, H * 0.35]; this.from = null; this.to = null; this.u = 1; this.rest = 1.5; }
  pick(minD) { let q; do { q = [rnd(0.14, 0.86) * this.W, rnd(0.16, 0.8) * this.H]; } while (Math.hypot(q[0] - this.p[0], q[1] - this.p[1]) < minD); return q; }
  go(q, t = 0.9) { this.from = this.p.slice(); this.to = q; this.u = 0; this.dur = t; }
  step(dt) { if (this.u < 1) { this.u = Math.min(1, this.u + dt / this.dur); const e = ease(this.u); this.p = [lerp(this.from[0], this.to[0], e), lerp(this.from[1], this.to[1], e)]; } }
  get moving() { return this.u < 1; }
}

/* ---------- scenes ---------- */
const scenes = {
  gecko(W, H) {
    const L = Math.min(W * 0.5, H * 0.82), g = new Lizard(L, W * 0.3, H * 0.6, -0.4, { widths: GECKO_W, stepTime: 0.085, stride: 0.06 });
    const cur = new Pointer(W, H); let freeze = 0, runFor = rnd(0.5, 1), rest = 1.2;
    return {
      step(dt) {
        cur.step(dt);
        if (!cur.moving) { rest -= dt; if (rest < 0) { cur.go(cur.pick(0.35 * W)); rest = rnd(2.2, 3.4); } }
        const c = cur.p, h = g.pts[0], dx = c[0] - h[0], dy = c[1] - h[1], d = Math.hypot(dx, dy) || 1;
        const stopAt = [c[0] - dx / d * 0.16 * L, c[1] - dy / d * 0.16 * L];
        const dist = g.steer(stopAt, 6, dt);
        let want = dist > 0.03 * L ? Math.min(1.5 * L, dist * 4) : 0;
        if (want > 0) { runFor -= dt; if (runFor < 0) { freeze = rnd(0.2, 0.45); runFor = rnd(0.5, 1.1); } }
        if (freeze > 0) { freeze -= dt; want = 0; }
        g.v = lerp(g.v, want, 1 - Math.exp(-dt * (want > g.v ? 7 : 14)));
        g.look = c;
        g.move(dt);
      },
      draw(ctx, shadow) { drawGecko(ctx, g, shadow); drawCursor(ctx, cur.p, Math.max(0.8, L / 190)); }
    };
  },
  chameleon(W, H) {
    const L = Math.min(W * 0.55, H * 0.9);
    const c = new Lizard(L, W * 0.42, H * 0.6, -0.15, { widths: CHAM_W, stepTime: 0.32, stride: 0.045, curl: 0, curlSide: 1, eyeDir: [-0.4, 0.3], pal: CHAM[0], prev: CHAM[0], wave: 2, palI: 0, tongue: 0, tongueTarget: null, fly: null });
    let state = 'walk', timer = 0, target = [W * 0.62, H * 0.45], flyHome = null, eyeT = [0, 0];
    return {
      step(dt) {
        timer += dt;
        const head = c.pts[0];
        eyeT[0] -= dt; eyeT[1] -= dt;
        for (let i = 0; i < 2; i++) if (eyeT[i] < 0 && !c.fly) { c.eyeDir[i] = c.heading + rnd(-1.6, 1.6); eyeT[i] = rnd(0.6, 1.8); }
        if (state === 'walk') {
          const d = c.steer(target, 1.2, dt);
          const rock = 0.5 + 0.5 * Math.sin(c.time * 5.2);
          c.v = lerp(c.v, d > 0.04 * L ? 0.2 * L * rock : 0, 1 - Math.exp(-dt * 6));
          c.curl = Math.max(0, c.curl - dt * 0.8);
          if (d < 0.05 * L) { state = 'settle'; timer = 0; c.curlSide = Math.random() < 0.5 ? 1 : -1; }
        } else {
          c.v = lerp(c.v, 0, 1 - Math.exp(-dt * 8));
          c.curl = Math.min(1, c.curl + dt * 0.7);
          if (state === 'settle' && timer > 1.4) {
            state = 'fly'; timer = 0;
            const s = sampler(c.pts, c.heading)(0), a = c.heading + rnd(-0.6, 0.6);
            flyHome = [clamp(head[0] + Math.cos(a) * 0.36 * L, 0.1 * W, 0.9 * W), clamp(head[1] + Math.sin(a) * 0.36 * L, 0.12 * H, 0.88 * H)];
            c.fly = [flyHome[0] + 0.4 * L, flyHome[1] - 0.3 * L];
          }
          if (c.fly && state === 'fly') {
            const k = Math.min(1, timer / 1.2);
            const bz = [flyHome[0] + Math.sin(c.time * 7) * 0.05 * L + Math.sin(c.time * 2.3) * 0.04 * L, flyHome[1] + Math.cos(c.time * 5.3) * 0.04 * L];
            c.fly = [lerp(c.fly[0], bz[0], k * 0.2 + 0.02), lerp(c.fly[1], bz[1], k * 0.2 + 0.02)];
            const S = sampler(c.pts, c.heading), eyes = chamEyes(c, S);
            eyes.forEach((e, i) => { const want = Math.atan2(c.fly[1] - e.c[1], c.fly[0] - e.c[0]); c.eyeDir[i] += wrap(want - c.eyeDir[i]) * Math.min(1, dt * (i ? 4 : 9)); });
            c.heading += clamp(wrap(Math.atan2(c.fly[1] - head[1], c.fly[0] - head[0]) - c.heading), -0.5 * dt, 0.5 * dt);
            if (timer > 2.4) { state = 'shoot'; timer = 0; c.tongueTarget = c.fly.slice(); }
          }
          if (state === 'shoot') {
            c.tongue = timer < 0.09 ? timer / 0.09 : Math.max(0, 1 - (timer - 0.09) / 0.22);
            if (timer > 0.09) { c.fly = null; }
            if (timer > 0.09 && c.tongueTarget) { const s = sampler(c.pts, c.heading)(0); c.tongueTarget = [lerp(s.p[0], c.tongueTarget[0], 1), lerp(s.p[1], c.tongueTarget[1], 1)]; }
            if (timer > 0.35) { state = 'chew'; timer = 0; c.tongue = 0; c.prev = c.pal; c.palI = (c.palI + 1) % CHAM.length; c.pal = CHAM[c.palI]; c.wave = 0; }
          }
          if (state === 'chew') {
            c.wave = Math.min(2, c.wave + dt * 0.55);
            if (timer > 3.2) {
              state = 'walk'; timer = 0;
              let q; do { q = [rnd(0.25, 0.75) * W, rnd(0.3, 0.7) * H]; } while (Math.hypot(q[0] - head[0], q[1] - head[1]) < 0.3 * L);
              target = q;
            }
          }
        }
        c.move(dt);
      },
      draw(ctx, shadow) { drawChameleon(ctx, c, shadow, W, H); }
    };
  },
  snake(W, H) {
    const L = Math.min(W * 0.9, H * 1.3), sn = new Snake(L, W * 0.2, H * 0.7, -0.3), cur = new Pointer(W, H);
    cur.p = [W * 0.66, H * 0.4];
    let state = 'hunt', timer = 0, target = null, orbit = null;
    return {
      step(dt) {
        timer += dt; cur.step(dt);
        const h = sn.pts[0], c = cur.p;
        sn.look = c;
        if (state === 'hunt') {
          const d = Math.hypot(c[0] - h[0], c[1] - h[1]);
          const want = Math.atan2(c[1] - h[1], c[0] - h[0]);
          sn.phase += dt * 5.5;
          sn.heading += clamp(wrap(want + 0.5 * Math.sin(sn.phase) * clamp(d / (0.3 * L), 0, 1) - sn.heading), -3 * dt, 3 * dt);
          sn.v = lerp(sn.v, d > 0.25 * L ? 0.32 * L : 0.2 * L, 1 - Math.exp(-dt * 4));
          if (d < 0.085 * L) { state = 'coil'; timer = 0; orbit = { a: Math.atan2(h[1] - c[1], h[0] - c[0]), r: d, dir: Math.random() < 0.5 ? 1 : -1 }; }
        } else if (state === 'coil') {
          orbit.r = Math.max(0.048 * L, orbit.r - dt * 0.03 * L) + (timer > 2.6 ? Math.sin(timer * 7) * 0.002 * L : 0);
          const spin = timer < 2.6 ? 0.42 * L / orbit.r : 0;
          orbit.a += spin * orbit.dir * dt;
          const p = [c[0] + Math.cos(orbit.a) * orbit.r, c[1] + Math.sin(orbit.a) * orbit.r];
          sn.heading = Math.atan2(p[1] - h[1], p[0] - h[0]);
          sn.v = Math.hypot(p[0] - h[0], p[1] - h[1]) / Math.max(dt, 1e-3);
          if (timer > 4.6) { state = 'let go'; timer = 0; cur.go(cur.pick(0.45 * W), 0.55); target = cur.pick(0.3 * W); }
        } else {
          sn.phase += dt * 5.5;
          const want = Math.atan2(target[1] - h[1], target[0] - h[0]);
          sn.heading += clamp(wrap(want + 0.55 * Math.sin(sn.phase) - sn.heading), -3 * dt, 3 * dt);
          sn.v = lerp(sn.v, 0.3 * L, 1 - Math.exp(-dt * 3));
          if (Math.hypot(target[0] - h[0], target[1] - h[1]) < 0.08 * L) target = [rnd(0.15, 0.85) * W, rnd(0.2, 0.8) * H];
          if (timer > 3.2 && !cur.moving) { state = 'hunt'; timer = 0; }
        }
        sn.move(dt);
      },
      draw(ctx, shadow) { drawCursor(ctx, cur.p, Math.max(0.8, L / 380)); drawSnake(ctx, sn, shadow); }
    };
  }
};

/* ---------- pets that live on the page: in the notch's room, and out on the screen ---------- */
/* Behaviour follows the app: wanders, rests and looks around at home; sleeps during focus
   (a "z" over its head); plays on a break; out on the desktop the gecko chases and pounces on
   the pointer, the chameleon creeps closer and catches a resting pointer with its tongue. */
function makeLizard(kind, L, x, y, ang) {
  return kind === 'chameleon'
    ? new Lizard(L, x, y, ang, { kind, widths: CHAM_W, stepTime: 0.32, stride: 0.045, curl: 0, curlSide: 1, eyeDir: [ang, ang], pal: CHAM[0], prev: CHAM[0], wave: 2, palI: 0, tongue: 0, tongueTarget: null, fly: null, doze: 0 })
    : new Lizard(L, x, y, ang, { kind, widths: GECKO_W, stepTime: 0.085, stride: 0.06, doze: 0 });
}
/* the room's lamp colour decides the chameleon's colour, as in the app (warm in focus, green on a break) */
const TINT_PAL = { focus: 2, break: 0, long: 1 };
function recolour(c, i) { if (c.kind !== 'chameleon' || c.palI === i) return; c.prev = c.pal; c.palI = i; c.pal = CHAM[i]; c.wave = 0; }
function drawZ(ctx, head, L, t) {
  /* SleepZ in the app: three small z's drifting up from the head */
  ctx.save(); ctx.fillStyle = '#fff'; ctx.textAlign = 'center';
  const k = Math.max(0.8, L / 110), x0 = head[0] + 16 * k, y0 = head[1] - 16 * k;
  for (let i = 0; i < 3; i++) {
    const u = (t / 2.4 + i / 3) % 1;
    ctx.globalAlpha = 0.55 * Math.sin(Math.PI * u);
    ctx.font = '700 ' + ((7 + 3 * u) * k).toFixed(1) + 'px ui-rounded,-apple-system,system-ui,sans-serif';
    ctx.fillText('z', x0 + (6 * u + 2 * Math.sin(6 * u)) * k, y0 - 16 * u * k);
  }
  ctx.restore();
}
function drawLizard(ctx, p, shadow, W, H) { if (p.kind === 'chameleon') drawChameleon(ctx, p, shadow, W, H); else drawGecko(ctx, p, shadow); }
/* walk, rest, look around inside a box */
function wanderer(p, box) {
  let target = null, rest = rnd(0.4, 1.4), lookT = 0;
  return {
    step(dt, pace, look) {
      const L = p.L;
      if (!target) {
        p.v = lerp(p.v, 0, 1 - Math.exp(-dt * 8));
        rest -= dt; lookT -= dt;
        if (lookT < 0) { p.look = look || [p.pts[0][0] + rnd(-1, 1) * L, p.pts[0][1] + rnd(-1, 1) * L]; lookT = rnd(0.8, 2); if (p.kind === 'chameleon') p.eyeDir = [p.heading + rnd(-1.5, 1.5), p.heading + rnd(-1.5, 1.5)]; }
        if (look) p.look = look;
        if (rest < 0) { let q, n = 0; do { q = [rnd(box[0], box[2]), rnd(box[1], box[3])]; } while (Math.hypot(q[0] - p.pts[0][0], q[1] - p.pts[0][1]) < 0.4 * L && ++n < 20); target = q; }
        if (p.kind === 'chameleon') p.curl = Math.min(1, p.curl + dt * 0.6);
        return;
      }
      const d = p.steer(target, p.kind === 'chameleon' ? 1.4 : 4, dt);
      const v = p.kind === 'chameleon' ? 0.2 * L * pace * (0.5 + 0.5 * Math.sin(p.time * 5.2)) : Math.min(0.55 * L * pace, d * 3);
      p.v = lerp(p.v, v, 1 - Math.exp(-dt * 6));
      if (p.kind === 'chameleon') p.curl = Math.max(0, p.curl - dt * 0.8);
      p.look = look || target;
      if (d < 0.06 * L) { target = null; rest = rnd(1.2, 3.6) / pace; }
    },
    clear() { target = null; rest = rnd(0.3, 1); }
  };
}
/* gecko: dash after a point, freeze, dash again; pounce when it holds still */
function chaser(p) {
  let runFor = rnd(0.5, 1), freeze = 0, lunge = 0, cool = 0;
  return {
    step(dt, c, still, pace) {
      const L = p.L, h = p.pts[0], dx = c[0] - h[0], dy = c[1] - h[1], d = Math.hypot(dx, dy) || 1;
      cool -= dt;
      if (lunge > 0) { lunge -= dt; p.steer(c, 14, dt); p.v = 3.2 * L * pace; p.look = c; return; }
      if (still > 0.6 && d < 0.4 * L && cool < 0) { lunge = 0.16; cool = 1.6; return; }
      const stopAt = [c[0] - dx / d * 0.18 * L, c[1] - dy / d * 0.18 * L];
      const dist = p.steer(stopAt, 6, dt);
      let want = dist > 0.03 * L ? Math.min(1.5 * L * pace, dist * 4) : 0;
      if (want > 0) { runFor -= dt; if (runFor < 0) { freeze = rnd(0.2, 0.45); runFor = rnd(0.5, 1.1); } }
      if (freeze > 0) { freeze -= dt; want = 0; }
      p.v = lerp(p.v, want, 1 - Math.exp(-dt * (want > p.v ? 7 : 14)));
      p.look = c;
    }
  };
}
/* chameleon: creep closer, track with both eyes, tongue a resting point, change colour */
function stalker(p) {
  let shot = -1, cool = 0;
  return {
    step(dt, c, still, pace) {
      const L = p.L, S = sampler(p.pts, p.heading), head = S(0).p, d = Math.hypot(c[0] - head[0], c[1] - head[1]);
      cool -= dt;
      chamEyes(p, S).forEach((e, i) => { const want = Math.atan2(c[1] - e.c[1], c[0] - e.c[0]); p.eyeDir[i] += wrap(want - p.eyeDir[i]) * Math.min(1, dt * (i ? 5 : 9)); });
      if (shot >= 0) {
        shot += dt;
        p.tongue = shot < 0.09 ? shot / 0.09 : Math.max(0, 1 - (shot - 0.09) / 0.22);
        if (shot > 0.35) { shot = -1; p.tongue = 0; recolour(p, (p.palI + 1) % CHAM.length); cool = 2.4; }
        p.v = 0; return;
      }
      if (d > 0.62 * L) {
        p.steer(c, 1.6, dt);
        p.v = lerp(p.v, 0.24 * L * pace * (0.5 + 0.5 * Math.sin(p.time * 5.2)), 1 - Math.exp(-dt * 6));
        p.curl = Math.max(0, p.curl - dt * 0.8);
      } else {
        p.v = lerp(p.v, 0, 1 - Math.exp(-dt * 8));
        p.heading += clamp(wrap(Math.atan2(c[1] - head[1], c[0] - head[0]) - p.heading), -0.8 * dt, 0.8 * dt);
        p.curl = Math.min(1, p.curl + dt * 0.7);
        if (still > 0.8 && cool < 0 && d < 0.85 * L) { shot = 0; p.tongueTarget = c.slice(); }
      }
    }
  };
}
const PACE = s => s && s.speed || 1;
function roomScene(kind, W, H, st) {
  const L = H * (kind === 'chameleon' ? 0.78 : 0.6) * (st.size || 1), p = makeLizard(kind, L, W * 0.5, H * 0.62, -0.5);
  const box = [W * 0.22, H * 0.3, W * 0.78, H * 0.75], wander = wanderer(p, box), chase = chaser(p), stalk = stalker(p);
  if (kind === 'chameleon') { p.palI = -1; recolour(p, TINT_PAL[st.tint] ?? 2); p.wave = 2; }
  let t = 0;
  return {
    pet: p,
    step(dt) {
      t += dt;
      const pace = PACE(st), sleep = st.mood === 'sleep', ptr = st.pointer && [st.pointer.x, st.pointer.y];
      p.doze = clamp(p.doze + (sleep ? dt * 1.2 : -dt * 3), 0, 1);
      recolour(p, TINT_PAL[st.tint] ?? 2);
      if (p.kind === 'chameleon') p.wave = Math.min(2, p.wave + dt * 0.55);
      if (sleep) { p.v = lerp(p.v, 0, 1 - Math.exp(-dt * 6)); if (p.kind === 'chameleon') p.curl = Math.min(1, p.curl + dt * 0.5); wander.clear(); }
      else if (st.mood === 'play' && ptr) (p.kind === 'chameleon' ? stalk : chase).step(dt, ptr, st.still || 0, pace);
      else wander.step(dt, st.mood === 'play' ? pace * 1.5 : pace, ptr);
      /* keep the head in the room */
      const h = p.pts[0];
      if (h[0] < W * 0.1 || h[0] > W * 0.9 || h[1] < H * 0.14 || h[1] > H * 0.88) p.steer([W / 2, H / 2], 8, dt);
      p.move(dt);
    },
    draw(ctx, shadow) { drawLizard(ctx, p, shadow, W, H); if (p.doze > 0.6) drawZ(ctx, p.pts[0], p.L, t); }
  };
}
function deskScene(kind, W, H, st, from) {
  const L = clamp(Math.min(W, H * 1.5) * 0.1, 64, 150) * (st.size || 1) * (kind === 'chameleon' ? 1.25 : 1);
  const start = from ? [from.x, from.y] : [W / 2, H * 0.1];
  const p = makeLizard(kind, L, start[0], start[1], Math.PI / 2);
  const box = [W * 0.12, Math.max(start[1] + L, H * 0.3), W * 0.88, H * 0.86];
  const wander = wanderer(p, box), chase = chaser(p), stalk = stalker(p);
  let mode = 'enter', home = null, homeR = 0, homeT = 0, done = null;
  return {
    pet: p,
    get gone() { return mode === 'gone'; },
    recall(q, cb) { home = [q.x, q.y]; homeR = q.r || 0; done = cb; mode = 'home'; homeT = 0; },
    step(dt) {
      const pace = PACE(st), ptr = st.follows !== false && st.pointer ? [st.pointer.x, st.pointer.y] : null;
      if (p.kind === 'chameleon') p.wave = Math.min(2, p.wave + dt * 0.55);
      if (mode === 'enter') {
        const goal = [start[0], start[1] + 0.95 * L], d = p.steer(goal, 3, dt);
        p.v = lerp(p.v, (p.kind === 'chameleon' ? 0.55 : 0.9) * L * pace, 1 - Math.exp(-dt * 6));
        if (d < 0.1 * L) mode = 'free';
      } else if (mode === 'home') {
        /* walk home and slip under the notch: turn harder and slow down close by, so it never circles */
        homeT += dt;
        const near = Math.hypot(home[0] - p.pts[0][0], home[1] - p.pts[0][1]) < 0.8 * L;
        const d = p.steer(home, near ? 14 : 7, dt);
        const facing = Math.cos(wrap(Math.atan2(home[1] - p.pts[0][1], home[0] - p.pts[0][0]) - p.heading));
        const top = (p.kind === 'chameleon' ? 0.6 : 1.3) * L * pace;
        p.v = lerp(p.v, Math.max(0.12 * L, Math.min(top, d * 4)) * Math.max(0.15, facing), 1 - Math.exp(-dt * 8));
        p.look = home;
        if (p.kind === 'chameleon') p.curl = Math.max(0, p.curl - dt);
        if (d < Math.max(0.08 * L, homeR) || homeT > 8) { mode = 'gone'; const f = done; done = null; f && f(); }
      } else if (mode === 'free') {
        if (ptr) (p.kind === 'chameleon' ? stalk : chase).step(dt, ptr, st.still || 0, pace);
        else wander.step(dt, pace, null);
        const h = p.pts[0];
        if (h[0] < W * 0.04 || h[0] > W * 0.96 || h[1] < start[1] + 0.3 * L || h[1] > H * 0.96) p.steer([W / 2, H * 0.55], 9, dt);
      }
      if (mode !== 'gone') p.move(dt);
    },
    draw(ctx, shadow) { if (mode !== 'gone' && st.visible !== false) drawLizard(ctx, p, shadow, W, H); }
  };
}

/* =====================================================================================
   PUBLIC INTERFACE: the only thing the rest of the site uses.
   To change how pets are drawn (sprites, a bone rig, Lottie, video…), write a new file
   that defines window.TomatailPets with the same three members and load it instead of
   this one. Nothing else on the page needs to change.

   TomatailPets.kinds                 ['gecko', 'chameleon', 'snake']
   TomatailPets.supports(kind, place) true if that pet can appear there
   TomatailPets.mount(host, opts)     draws a pet inside the element `host` (it fills it)
     opts.kind   'gecko' | 'chameleon' | 'snake'
     opts.place  'card'  a scripted scene for the pet cards (plays by itself)
                 'room'  living in the notch's little room
                 'desk'  out on the screen; opts.from = {x, y} where it climbs out (host px)
     returns a handle:
       set(state)  any of: { kind, size (0.7..1.4), speed (0.6..1.5),
                     mood: 'awake' | 'sleep' | 'play', tint: 'focus' | 'break' | 'long',
                     pointer: {x, y} in host px or null, still: seconds the pointer has rested,
                     follows: bool (chase the pointer), visible: bool }
       recall({x, y}, done)  desk only: walk to that point (into the notch), then call done()
       destroy()
   A <canvas data-pet="gecko"> or <div data-pet="gecko"> on the page is mounted as a card.
   ===================================================================================== */
const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches;
const live = new Set();
const PLACES = { card: k => k in scenes, room: k => k === 'gecko' || k === 'chameleon', desk: k => k === 'gecko' || k === 'chameleon' };
function mount(host, opts = {}) {
  const place = opts.place || 'card';
  const cv = host.tagName === 'CANVAS' ? host : host.appendChild(document.createElement('canvas'));
  if (cv !== host) cv.style.cssText = 'position:absolute;inset:0;width:100%;height:100%;display:block;pointer-events:none';
  const it = { host, cv, ctx: cv.getContext('2d'), off: document.createElement('canvas'), scene: null, visible: false, place, st: Object.assign({ kind: 'gecko', size: 1, speed: 1, mood: 'awake', tint: 'focus', pointer: null, still: 0, follows: true, visible: true }, opts) };
  it.offCtx = it.off.getContext('2d');
  const build = keep => {
    const r = cv.getBoundingClientRect(), dpr = Math.min(2, window.devicePixelRatio || 1);
    const W = cv.offsetWidth || r.width, H = cv.offsetHeight || r.height;
    if (W < 10 || H < 10) return;
    const old = it.scene && it.scene.pet, oldW = it.W, oldH = it.H;
    it.W = W; it.H = H; it.dpr = dpr;
    cv.width = it.off.width = Math.round(W * dpr); cv.height = it.off.height = Math.round(H * dpr);
    const k = it.st.kind;
    if (place === 'card') { it.scene = scenes[k](W, H); for (let i = 0; i < (reduce ? 260 : 40); i++) it.scene.step(1 / 60); }
    else if (place === 'room') { it.scene = roomScene(k, W, H, it.st); for (let i = 0; i < 30; i++) it.scene.step(1 / 60); }
    else {
      let from = it.st.from;
      if (keep && old && !it.scene.gone) from = { x: old.pts[0][0] * W / oldW, y: old.pts[0][1] * H / oldH };
      it.scene = deskScene(k, W, H, it.st, from);
    }
    render(it);
  };
  it.build = build;
  it.ro = new ResizeObserver(() => { const w = cv.offsetWidth, h = cv.offsetHeight; if (Math.abs(w - (it.W || 0)) > 2 || Math.abs(h - (it.H || 0)) > 2) build(true); });
  it.ro.observe(cv);
  it.io = new IntersectionObserver(es => { it.visible = es[es.length - 1].isIntersecting; }); it.io.observe(cv);
  live.add(it);
  build(false);
  if (!running) { running = true; last = performance.now(); requestAnimationFrame(frame); }
  return {
    set(s) {
      const rebuild = (s.kind && s.kind !== it.st.kind) || (s.size && s.size !== it.st.size);
      Object.assign(it.st, s);
      if (rebuild) build(true);
    },
    info() { const pt = it.scene && it.scene.pet; return pt ? { x: pt.pts[0][0], y: pt.pts[0][1], v: pt.v, gone: !!it.scene.gone, st: it.st } : null; },
    recall(q, done) { if (it.scene && it.scene.recall) it.scene.recall(q, done); else if (done) done(); },
    destroy() { live.delete(it); it.ro.disconnect(); it.io.disconnect(); if (cv !== host) cv.remove(); }
  };
}
function render(it) {
  const { ctx, offCtx, dpr } = it;
  ctx.setTransform(1, 0, 0, 1, 0, 0); ctx.clearRect(0, 0, it.cv.width, it.cv.height); ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  const shadow = fn => {
    offCtx.setTransform(1, 0, 0, 1, 0, 0); offCtx.clearRect(0, 0, it.off.width, it.off.height); offCtx.setTransform(dpr, 0, 0, dpr, 0, 0);
    offCtx.fillStyle = offCtx.strokeStyle = '#000'; fn(offCtx);
    ctx.save(); ctx.setTransform(1, 0, 0, 1, 0, 0); ctx.globalAlpha = 0.16; ctx.drawImage(it.off, 0, 0); ctx.restore();
  };
  it.scene.draw(ctx, shadow);
}
let last = performance.now(), running = false;
function frame(now) {
  const dt = Math.min(1 / 30, (now - last) / 1000); last = now;
  for (const it of live) if (it.scene && it.visible && !(reduce && it.place === 'card')) { it.scene.step(dt); render(it); }
  if (live.size) requestAnimationFrame(frame); else running = false;
}

window.TomatailPets = { kinds: Object.keys(scenes), supports: (kind, place) => !!(PLACES[place] && PLACES[place](kind)), mount };
for (const el of document.querySelectorAll('[data-pet]')) mount(el, { kind: el.dataset.pet, place: 'card' });
}
