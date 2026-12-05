/* Tomatail pets for the website: the app's painted pets, drawn the way the app draws them.
   Kirill's paintings are cut into a body strip, a head and legs (Art/PaintedPets); every frame the strip
   is bent along the simulated spine, the head turns at the neck and the legs bend at elbow and knee
   (ChameleonMeshPainter for the gecko and the chameleon, MammalMeshPainter for Leo). WebGL draws the
   textured triangles; without it, Canvas 2D does. */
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
/* ---------- painted rigs (Art/PaintedPets, made from Kirill's paintings) ---------- */
const HERE = new URL('.', (document.currentScript && document.currentScript.src) || location.href);
const rigCache = {};
function loadImage(url) {
  return new Promise((ok, no) => { const im = new Image(); im.decoding = 'async'; im.onload = () => ok(im); im.onerror = no; im.src = url; });
}
function loadRig(dir) {
  if (rigCache[dir]) return rigCache[dir];
  return (rigCache[dir] = fetch(new URL(dir + '/mesh.json', HERE)).then(r => r.json()).then(async m => {
    const names = ['body', ...Object.values(m.sprites).map(s => s.file)];
    const imgs = await Promise.all(names.map(n => loadImage(new URL(dir + '/' + n + '.webp', HERE))));
    m.img = {}; names.forEach((n, i) => { m.img[n] = imgs[i]; });
    return m;
  }));
}
const RIGS = {}, RIG_DIRS = { gecko: ['pets/gecko'], chameleon: ['pets/chameleon'], leo: ['pets/leo/walk', 'pets/leo/rest'] };
function rigFor(kind) {
  if (!RIG_DIRS[kind]) return { ready: false, failed: true };
  if (!RIGS[kind]) {
    RIGS[kind] = { ready: false };
    Promise.all(RIG_DIRS[kind].map(loadRig)).then(rs => { RIGS[kind] = { ready: true, r: rs[0], rest: rs[1] }; wakeAll(); })
      .catch(() => { RIGS[kind] = { ready: false, failed: true }; });
  }
  return RIGS[kind];
}
const lm = (r, n) => r.strip.landmarks[n] || 0;
function widthAt(r, row) {
  const s = r.strip, f = row / s.widthStep, i = Math.floor(f);
  if (i < 0) return s.widths[0];
  if (i + 1 >= s.widths.length) return s.widths[s.widths.length - 1];
  return lerp(s.widths[i], s.widths[i + 1], f - i);
}
const snoutRow = r => r.strip.landmarks.snout ?? (lm(r, 'neck') - 0.3 * (lm(r, 'hip') - lm(r, 'neck')));
const rumpRow = r => r.strip.landmarks.rump ?? lm(r, 'tip');

/* ---------- 2D vector bits (GeckoCore's Vec2) ---------- */
const V = {
  add: (a, b) => [a[0] + b[0], a[1] + b[1]], sub: (a, b) => [a[0] - b[0], a[1] - b[1]], mul: (a, k) => [a[0] * k, a[1] * k],
  len: a => Math.hypot(a[0], a[1]), dot: (a, b) => a[0] * b[0] + a[1] * b[1], cross: (a, b) => a[0] * b[1] - a[1] * b[0],
  norm: (a, or) => { const l = Math.hypot(a[0], a[1]); return l > 1e-9 ? [a[0] / l, a[1] / l] : (or || [1, 0]); },
  rot: (a, t) => { const c = Math.cos(t), s = Math.sin(t); return [a[0] * c - a[1] * s, a[0] * s + a[1] * c]; },
  perp: a => [-a[1], a[0]], lerp: (a, b, u) => [lerp(a[0], b[0], u), lerp(a[1], b[1], u)],
  ang: (a, b) => Math.atan2(V.cross(a, b), V.dot(a, b))
};
/* Affine2(x:, y:, sending:, to:) */
const affine = (x, y, o, at) => { const tx = at[0] - (x[0] * o[0] + y[0] * o[1]), ty = at[1] - (x[1] * o[0] + y[1] * o[1]); return p => [x[0] * p[0] + y[0] * p[1] + tx, x[1] * p[0] + y[1] * p[1] + ty]; };
/* LimbIK.joint: the elbow/knee of a two-bone limb, on the side of the hint */
function ikJoint(root, end, upper, lower, hint) {
  const dv = V.sub(end, root), d = clamp(V.len(dv), Math.abs(upper - lower) + 1e-3, upper + lower - 1e-3), dir = V.norm(dv);
  const a = (upper * upper - lower * lower + d * d) / (2 * d), h = Math.sqrt(Math.max(0, upper * upper - a * a));
  let p = V.perp(dir); if (V.dot(p, hint) < 0) p = V.mul(p, -1);
  return V.add(V.add(root, V.mul(dir, a)), V.mul(p, h));
}
const smooth = (a, b, x) => { const u = clamp((x - a) / (b - a), 0, 1); return u * u * (3 - 2 * u); };
const damp = (x, to, rate, dt) => lerp(x, to, 1 - Math.exp(-rate * dt));

/* ColourMatrix.shifting: turns every colour the way `from` has to turn to become `to` (YIQ hue/sat/luma) */
const mat3 = (a, b) => { const r = Array(9).fill(0); for (let i = 0; i < 3; i++) for (let j = 0; j < 3; j++) for (let k = 0; k < 3; k++) r[i * 3 + j] += a[i * 3 + k] * b[k * 3 + j]; return r; };
const toYIQ = [0.299, 0.587, 0.114, 0.596, -0.274, -0.322, 0.211, -0.523, 0.312], fromYIQ = [1, 0.9563, 0.6210, 1, -0.2721, -0.6474, 1, -1.1070, 1.7046];
const apply3 = (m, c) => [m[0] * c[0] + m[1] * c[1] + m[2] * c[2], m[3] * c[0] + m[4] * c[1] + m[5] * c[2], m[6] * c[0] + m[7] * c[1] + m[8] * c[2]];
const IDENT = [1, 0, 0, 0, 1, 0, 0, 0, 1];
function shifting(from, to) {
  const a = apply3(toYIQ, from), b = apply3(toYIQ, to);
  const ca = Math.hypot(a[1], a[2]), cb = Math.hypot(b[1], b[2]);
  const turn = ca > 1e-4 && cb > 1e-4 ? Math.atan2(b[2], b[1]) - Math.atan2(a[2], a[1]) : 0;
  const sat = ca > 1e-4 ? clamp(cb / ca, 0, 2.2) : 1, luma = a[0] > 1e-3 ? clamp(b[0] / a[0], 0.35, 1.8) : 1;
  const c = Math.cos(turn) * sat, s = Math.sin(turn) * sat;
  return mat3(mat3(fromYIQ, [luma, 0, 0, 0, c, -s, 0, s, c]), toYIQ);
}
/* the chameleon's own green (ChameleonColour.tuning.base) and the room's colours, as in the app:
   leafy at rest, warm in focus, green on a break, cool on a long break */
const CHAM_BASE = [0.635, 0.695, 0.06];   /* the painting's own average colour */
const hex3 = h => [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16) / 255);
const CHAM = ['#a2b10f', '#2fae86', '#e39a1c', '#d8603a'].map(h => ({ body: h, m: shifting(CHAM_BASE, hex3(h)) }));

/* ---------- textured triangles: WebGL when there is one, Canvas 2D otherwise ---------- */
let GL = null;
function glSetup() {
  if (GL !== null) return GL;
  GL = false;
  try {
    const c = document.createElement('canvas');
    const opts = { alpha: true, premultipliedAlpha: true, antialias: true, preserveDrawingBuffer: false };
    let gl = c.getContext('webgl2', opts), v2 = !!gl;
    if (!gl) gl = c.getContext('webgl', opts);
    if (!gl) return GL;
    const maxEq = v2 ? gl.MAX : (gl.getExtension('EXT_blend_minmax') || {}).MAX_EXT;
    const sh = (type, src) => { const s = gl.createShader(type); gl.shaderSource(s, src); gl.compileShader(s); return s; };
    const p = gl.createProgram();
    gl.attachShader(p, sh(gl.VERTEX_SHADER, `attribute vec2 a_p;attribute vec2 a_uv;attribute float a_b;uniform vec2 u_res;uniform vec2 u_off;varying vec2 v_uv;varying float v_b;
      void main(){vec2 q=(a_p+u_off)/u_res*2.0-1.0;gl_Position=vec4(q.x,-q.y,0.0,1.0);v_uv=a_uv;v_b=a_b;}`));
    gl.attachShader(p, sh(gl.FRAGMENT_SHADER, `precision mediump float;uniform sampler2D u_t;uniform mat3 u_m0;uniform mat3 u_m1;uniform float u_op;uniform float u_sh;varying vec2 v_uv;varying float v_b;
      void main(){vec4 c=texture2D(u_t,v_uv);if(u_sh>0.0){gl_FragColor=vec4(0.0,0.0,0.0,c.a*u_sh*u_op);return;}
      vec3 rgb=clamp(mix(u_m0*c.rgb,u_m1*c.rgb,v_b),0.0,c.a);gl_FragColor=vec4(rgb,c.a)*u_op;}`));
    gl.linkProgram(p);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) return GL;
    gl.useProgram(p);
    const loc = n => gl.getUniformLocation(p, n);
    GL = { c, gl, v2, maxEq, p, a: { p: gl.getAttribLocation(p, 'a_p'), uv: gl.getAttribLocation(p, 'a_uv'), b: gl.getAttribLocation(p, 'a_b') },
      u: { res: loc('u_res'), off: loc('u_off'), t: loc('u_t'), m0: loc('u_m0'), m1: loc('u_m1'), op: loc('u_op'), sh: loc('u_sh') },
      vb: gl.createBuffer(), ib: gl.createBuffer(), tex: new Map() };
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, true);
    gl.enable(gl.BLEND);
    c.addEventListener('webglcontextlost', e => { e.preventDefault(); GL = false; });
  } catch (_) { GL = false; }
  return GL;
}
function texFor(img) {
  const { gl, tex, v2 } = GL;
  let t = tex.get(img);
  if (t) return t;
  t = gl.createTexture(); gl.bindTexture(gl.TEXTURE_2D, t);
  gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, img);
  const pot = !(img.width & (img.width - 1)) && !(img.height & (img.height - 1));
  if (v2 || pot) { gl.generateMipmap(gl.TEXTURE_2D); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR); }
  else gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
  tex.set(img, t);
  return t;
}
const T3 = m => [m[0], m[3], m[6], m[1], m[4], m[7], m[2], m[5], m[8]];
/* meshes: [{img, size:[w,h] of the painting, pos:[[x,y]], uv:[[u,v]] painting px, tri:[i], blend?:[b], rec?:[m0,m1], opacity}] */
function drawMeshes(ctx, meshes, dpr, shadowOff, shadowAlpha, W, H) {
  if (!meshes.length) return null;
  let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
  for (const m of meshes) for (const p of m.pos) { if (p[0] < x0) x0 = p[0]; if (p[0] > x1) x1 = p[0]; if (p[1] < y0) y0 = p[1]; if (p[1] > y1) y1 = p[1]; }
  const box = [x0, y0, x1, y1];
  x0 = Math.floor(Math.max(-2, x0 + Math.min(0, shadowOff[0]) - 2)); y0 = Math.floor(Math.max(-2, y0 + Math.min(0, shadowOff[1]) - 2));
  x1 = Math.ceil(Math.min(W + 2, x1 + Math.max(0, shadowOff[0]) + 2)); y1 = Math.ceil(Math.min(H + 2, y1 + Math.max(0, shadowOff[1]) + 2));
  const bw = x1 - x0, bh = y1 - y0;
  if (bw <= 0 || bh <= 0) return box;
  if (glSetup()) {
    const { c, gl, a, u } = GL;
    const w = Math.ceil(bw * dpr), h = Math.ceil(bh * dpr);
    if (c.width < w || c.height < h) { c.width = Math.max(c.width, w, 256); c.height = Math.max(c.height, h, 256); }
    gl.viewport(0, 0, w, h);
    gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT);
    gl.uniform2f(u.res, bw, bh);
    gl.bindBuffer(gl.ARRAY_BUFFER, GL.vb); gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, GL.ib);
    gl.enableVertexAttribArray(a.p); gl.enableVertexAttribArray(a.uv); gl.enableVertexAttribArray(a.b);
    gl.vertexAttribPointer(a.p, 2, gl.FLOAT, false, 20, 0); gl.vertexAttribPointer(a.uv, 2, gl.FLOAT, false, 20, 8); gl.vertexAttribPointer(a.b, 1, gl.FLOAT, false, 20, 16);
    const pass = shadow => {
      for (const m of meshes) {
        const n = m.pos.length, d = new Float32Array(n * 5), sw = m.size[0], shh = m.size[1];
        for (let i = 0; i < n; i++) { d[i * 5] = m.pos[i][0]; d[i * 5 + 1] = m.pos[i][1]; d[i * 5 + 2] = m.uv[i][0] / sw; d[i * 5 + 3] = m.uv[i][1] / shh; d[i * 5 + 4] = m.blend ? m.blend[i] : 0; }
        gl.bufferData(gl.ARRAY_BUFFER, d, gl.STREAM_DRAW);
        gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint16Array(m.tri), gl.STREAM_DRAW);
        gl.bindTexture(gl.TEXTURE_2D, texFor(m.img));
        gl.uniform2f(u.off, -x0 + (shadow ? shadowOff[0] : 0), -y0 + (shadow ? shadowOff[1] : 0));
        gl.uniform1f(u.op, m.opacity ?? 1); gl.uniform1f(u.sh, shadow ? shadowAlpha : 0);
        const r = m.rec || [IDENT, IDENT];
        gl.uniformMatrix3fv(u.m0, false, T3(r[0])); gl.uniformMatrix3fv(u.m1, false, T3(r[1]));
        gl.drawElements(gl.TRIANGLES, m.tri.length, gl.UNSIGNED_SHORT, 0);
      }
    };
    /* the shadow is one flat shape (overlaps don't darken it), then the paintings over it */
    if (shadowAlpha > 0 && GL.maxEq) { gl.blendEquation(GL.maxEq); gl.blendFunc(gl.ONE, gl.ONE); pass(true); }
    gl.blendEquation(gl.FUNC_ADD); gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA); pass(false);
    ctx.drawImage(c, 0, c.height - h, w, h, x0, y0, w / dpr, h / dpr);
    return box;
  }
  /* Canvas 2D: each triangle as a clipped affine image draw (like the app's Core Graphics backend) */
  for (const m of meshes) {
    ctx.save(); ctx.globalAlpha = m.opacity ?? 1;
    for (let i = 0; i < m.tri.length; i += 3) {
      const A = m.tri[i], B = m.tri[i + 1], C = m.tri[i + 2], s = m.img.width / m.size[0];
      const u0 = V.mul(m.uv[A], s), u1 = V.mul(m.uv[B], s), u2 = V.mul(m.uv[C], s), p0 = m.pos[A], p1 = m.pos[B], p2 = m.pos[C];
      const e1 = V.sub(u1, u0), e2 = V.sub(u2, u0), det = e1[0] * e2[1] - e2[0] * e1[1];
      if (Math.abs(det) < 1e-9) continue;
      const f1 = V.sub(p1, p0), f2 = V.sub(p2, p0);
      const a = (f1[0] * e2[1] - f2[0] * e1[1]) / det, c = (f2[0] * e1[0] - f1[0] * e2[0]) / det;
      const b = (f1[1] * e2[1] - f2[1] * e1[1]) / det, d = (f2[1] * e1[0] - f1[1] * e2[0]) / det;
      const cx = (p0[0] + p1[0] + p2[0]) / 3, cy = (p0[1] + p1[1] + p2[1]) / 3, grow = q => [q[0] + (q[0] - cx) * 0.04, q[1] + (q[1] - cy) * 0.04];
      ctx.save(); ctx.beginPath(); poly(ctx, [grow(p0), grow(p1), grow(p2)]); ctx.clip();
      ctx.transform(a, b, c, d, p0[0] - a * u0[0] - c * u0[1], p0[1] - b * u0[0] - d * u0[1]);
      ctx.drawImage(m.img, 0, 0); ctx.restore();
    }
    ctx.restore();
  }
  return box;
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
    this.time += dt; this.dt = dt;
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


/* ---------- painted lizards (ChameleonMeshPainter): gecko and chameleon ---------- */
const leftOf = f => [f[1], -f[0]];      /* the animal's left, on a screen whose y points down */
const SHADOW_A = 0.2;
const shadowOff = (L, k = 1) => [0.012 * L * k, 0.02 * L * k];
/* the pose's body, as the drawing sees it: the chameleon rolls its tail, the gecko's tail sways at rest */
function lizardPts(p) {
  const L = p.L;
  if (p.kind === 'chameleon') {
    const side = p.curlSide, k = 1.3 * TAU / (0.54 * L) * 1.9;
    return bent(p.pts, p.segs, 9, i => {
      const s = (i - 8) / 13;
      return side * p.curl * k * Math.pow(s, 0.9) * p.segs[i - 1] + (1 - p.curl) * 0.035 * Math.sin(p.time * 1.3 - i * 0.4) * (p.v < 0.05 * L ? 1 : 0);
    });
  }
  return bent(p.pts, p.segs, 9, i => i >= 9 ? 0.05 * Math.sin(p.time * 1.7 - i * 0.45) * (1 - clamp(p.v / (0.6 * L), 0, 1)) : 0);
}
const LEG_NAMES = ['front_left_leg', 'front_right_leg', 'back_left_leg', 'back_right_leg'];
function lizardLayout(p, rig) {
  const S = sampler(lizardPts(p), p.heading), L = p.L;
  const frame = t => { const s = S(t); return { point: s.p, left: [-s.n[0], -s.n[1]], fwd: s.f }; };
  const sh = lm(rig, 'shoulder'), hip = lm(rig, 'hip'), tb = lm(rig, 'tailBase'), tip = lm(rig, 'tip');
  const rowsPerL = (hip - sh) / (T_HIP - T_SHOULDER), k = L / rowsPerL;
  const t0 = T_HIP + (tb - hip) / rowsPerL;
  const tOf = row => row <= tb ? T_HIP + (row - hip) / rowsPerL : t0 + (row - tb) / (tip - tb) * (1 - t0);
  const world = (row, off) => { const f = frame(tOf(row)); return { point: V.sub(f.point, V.mul(f.left, off * k)), left: f.left, fwd: f.fwd }; };
  const meshes = [];
  /* colour: the painting turns from the colours it had to the ones it wants, head first, in a soft band */
  let rec = null, front = 0;
  if (p.kind === 'chameleon' && p.pal) { rec = [p.prev.m, p.pal.m]; front = p.wave * 1.15 - 0.12; }
  const blendAt = t => 1 - smooth(front - 0.045, front + 0.045, t);
  const coloured = (m, ts) => { if (rec) { m.rec = rec; m.blend = ts.map(blendAt); } return m; };
  const size = n => rig.sizes[n];

  /* legs: two bones each, from the painted shoulder/hip to the simulated foot (planted feet stay put) */
  for (const g of [...p.legs].sort((a, b) => a.front - b.front)) {
    const name = (g.front ? 'front' : 'back') + (g.side > 0 ? '_right' : '_left') + '_leg', s = rig.sprites[name];
    if (!s || !s.bones || !s.mesh) continue;
    const at = world(s.anchor.row, s.anchor.offset);
    const base = affine(V.mul(at.left, -k), V.mul(at.fwd, -k), s.pivot, at.point);
    const [j0, j1, j2] = s.bones.map(base);
    const upper = V.len(V.sub(j1, j0)), lower = V.len(V.sub(j2, j1));
    const restFoot = p.home(g, 0);
    const target = V.add(j2, V.sub(g.foot, restFoot));
    const st = clamp(V.len(V.sub(target, j0)) / (0.97 * (upper + lower)), 1, 1.15) * (1 + 0.06 * g.lift);
    const side = V.cross(V.sub(j2, j0), V.sub(j1, j0)) >= 0 ? 1 : -1;
    const hint = V.mul(V.perp(V.norm(V.sub(target, j0), V.sub(j2, j0))), side);
    const j1p = ikJoint(j0, target, upper * st, lower * st, hint);
    const j2p = V.add(j1p, V.mul(V.norm(V.sub(target, j1p), V.sub(j2, j1)), lower * st));
    const d1 = V.ang(V.sub(j1, j0), V.sub(j1p, j0)), d2 = V.ang(V.sub(j2, j1), V.sub(j2p, j1p));
    const pos = s.mesh.vertices.map((v, i) => {
      const x = base(v), w = s.mesh.lowerWeights[i];
      return V.lerp(V.add(j0, V.mul(V.rot(V.sub(x, j0), d1), st)), V.add(j1p, V.mul(V.rot(V.sub(x, j1), d2), st)), w);
    });
    const legT = tOf(s.anchor.row);
    meshes.push(coloured({ img: rig.img[s.file], size: size(s.file), pos, uv: s.mesh.vertices, tri: s.mesh.triangles }, s.mesh.lowerWeights.map(w => legT + 0.03 * w)));
  }
  /* body + tail: one straight strip bent along the spine */
  const hw = rig.strip.halfWidth, last = rig.strip.rows - 1, rows = [];
  for (let r = 0; r < last; r += 12) rows.push(r);
  rows.push(last);
  const pos = [], uv = [], tri = [], ts = [];
  rows.forEach((row, i) => {
    const t = tOf(row), f = frame(t), w = Math.min(hw, widthAt(rig, row) + 10);
    for (const u of [-w, -w / 2, 0, w / 2, w]) { pos.push(V.sub(f.point, V.mul(f.left, u * k))); uv.push([hw + u, row]); ts.push(t); }
    if (i > 0) { const a = (i - 1) * 5, b = i * 5; for (let j = 0; j < 4; j++) tri.push(a + j, a + j + 1, b + j + 1, a + j, b + j + 1, b + j); }
  });
  meshes.push(coloured({ img: rig.img.body, size: size('body'), pos, uv, tri }, ts));
  /* head: rigid at the neck, turned toward where it looks (a painted head can't look back over its body) */
  let snout = S(0).p;
  const hs = rig.sprites.head;
  if (hs) {
    const neck = world(hs.anchor.row, hs.anchor.offset);
    const want = p.look ? V.norm(V.sub(p.look, neck.point), neck.fwd) : [Math.cos(p.heading), Math.sin(p.heading)];
    const goal = clamp(V.ang(neck.fwd, want), -0.6, 0.6);
    p.headTurn = p.headTurn == null ? goal : damp(p.headTurn, goal, 7, p.dt || 1 / 60);
    const f = V.rot(neck.fwd, p.headTurn), left = leftOf(f);
    const m = affine(V.mul(left, -k), V.mul(f, -k), hs.pivot, neck.point);
    const [w, h] = size(hs.file), bands = Math.max(1, Math.ceil(h / 16));
    const hp = [], huv = [], ht = [], htri = [];
    for (let i = 0; i <= bands; i++) {
      const y = h * i / bands;
      for (const x of [0, w]) { huv.push([x, y]); hp.push(m([x, y])); ht.push(tOf(hs.anchor.row + (y - hs.pivot[1]))); }
      if (i > 0) { const a = (i - 1) * 2; htri.push(a, a + 1, a + 3, a, a + 3, a + 2); }
    }
    meshes.push(coloured({ img: rig.img[hs.file], size: size(hs.file), pos: hp, uv: huv, tri: htri }, ht));
    if (hs.snout) snout = m(hs.snout);
  }
  return { meshes, snout };
}
function drawLizard(ctx, p, R) {
  const rig = rigFor(p.kind);
  if (!rig.ready) return;
  const L = p.L, lay = lizardLayout(p, rig.r);
  p.snout = lay.snout;
  if (p.kind === 'chameleon' && p.tongue > 0.01 && p.tongueTarget) {
    const root = V.sub(lay.snout, V.mul([Math.cos(p.heading), Math.sin(p.heading)], 0.05 * L)), tip = V.lerp(root, p.tongueTarget, p.tongue);
    ctx.strokeStyle = '#e6808f'; ctx.lineCap = 'round'; ctx.lineWidth = 0.022 * L; ctx.beginPath(); ctx.moveTo(...root); ctx.lineTo(...tip); ctx.stroke();
    ctx.fillStyle = '#cc6175'; ctx.beginPath(); circle(ctx, tip, 0.026 * L); ctx.fill();
  }
  if (p.fly) drawFly(ctx, p.fly, p.time, L);
  p.box = R(lay.meshes, shadowOff(L), SHADOW_A);
}
function drawFly(ctx, f, time, L) {
  const beat = 0.5 + 0.5 * Math.sin(time * TAU * 18);
  ctx.fillStyle = 'rgba(0,0,0,.16)'; ctx.beginPath(); circle(ctx, V.add(f, V.mul(shadowOff(L), 0.6)), 0.016 * L); ctx.fill();
  ctx.fillStyle = 'rgba(255,255,255,.75)';
  for (const sd of [-1, 1]) { const a = -Math.PI / 2 - sd * (0.5 + 0.5 * beat), d = [Math.cos(a), Math.sin(a)]; ctx.beginPath(); ctx.ellipse(f[0] + d[0] * 0.017 * L, f[1] + d[1] * 0.017 * L, 0.02 * L, 0.011 * L, a, 0, TAU); ctx.fill(); }
  ctx.fillStyle = '#29292e'; ctx.beginPath(); circle(ctx, f, 0.014 * L); ctx.fill();
}

/* ---------- Leo, the corgi (CorgiPosture, MammalMeshPainter, CorgiPet's body) ---------- */
/* standing, lying flat (the frog "sploot") and the movement between them */
class Posture {
  constructor() { this.from = this.to = 'stand'; this.u = 1; this.shape = { restFront: 0, restRear: 0, legOut: [0, 0, 0, 0] }; this.leftFirst = true; }
  static dur(a, b) { return b === 'sploot' ? 1.5 : a === 'sploot' ? 1.15 : 0.5; }
  request(kind) {
    if (kind === this.to) return;
    if (this.from !== this.to && kind === this.from) { [this.from, this.to] = [this.to, this.from]; this.u = 1 - this.u; return; }
    if (this.from !== this.to) this.from = this.u < 0.5 ? this.from : this.to;
    this.to = kind; this.u = 0; this.leftFirst = Math.random() < 0.5;
  }
  snap(kind) { this.from = this.to = kind; this.u = 1; this.shape = Posture.at(kind, kind, 1, this.leftFirst); }
  static at(a, b, u, leftFirst) {
    const s = { restFront: 0, restRear: 0, legOut: [0, 0, 0, 0] }, [f, g] = leftFirst ? [2, 3] : [3, 2], ss = smooth;
    if (a === 'sploot' && b === 'sploot') { s.restFront = s.restRear = 1; s.legOut = [1, 1, 1, 1]; }
    else if (b === 'sploot') {
      s.restFront = ss(0.05, 0.5, u); s.restRear = ss(0.38, 0.85, u);
      s.legOut[0] = ss(0, 0.45, u); s.legOut[1] = ss(0.06, 0.5, u); s.legOut[f] = ss(0.55, 0.86, u); s.legOut[g] = ss(0.68, 1, u);
    } else if (a === 'sploot') {
      s.legOut[f] = 1 - ss(0, 0.3, u); s.legOut[g] = 1 - ss(0.08, 0.38, u); s.restRear = 1 - ss(0.12, 0.55, u);
      s.legOut[0] = 1 - ss(0.4, 0.8, u); s.legOut[1] = 1 - ss(0.44, 0.84, u); s.restFront = 1 - ss(0.42, 0.9, u);
    }
    return s;
  }
  update(dt) {
    if (this.from !== this.to) { this.u = Math.min(1, this.u + dt / Posture.dur(this.from, this.to)); if (this.u >= 1) this.from = this.to; }
    const w = Posture.at(this.from, this.to, this.from === this.to ? 1 : this.u, this.leftFirst), s = this.shape;
    s.restFront = damp(s.restFront, w.restFront, 14, dt); s.restRear = damp(s.restRear, w.restRear, 14, dt);
    for (let i = 0; i < 4; i++) s.legOut[i] = damp(s.legOut[i], w.legOut[i], 14, dt);
  }
  get standing() { return this.from === 'stand' && this.to === 'stand' && this.shape.restFront < 0.01 && this.shape.restRear < 0.01; }
  get down() { return !this.standing; }
}
const LOOK0 = () => ({ restFront: 0, restRear: 0, legOut: [1, 1, 1, 1], breath: 0, breathDepth: 0.03, legSwing: [0, 0, 0, 0], legLift: [0, 0, 0, 0], stride: 0.085, bounce: 0, bow: 0, stretch: 0, headDrop: 0, twitch: [0, 0, 0, 0] });
class Corgi {
  constructor(L, x, y, ang) {
    Object.assign(this, { kind: 'leo', L, neck: [x, y], heading: ang, v: 0, time: 0, look: null, doze: 0, omega: 0, bend: 0, lastA: ang,
      posture: new Posture(), ml: LOOK0(), stepPhase: 0, stepAmount: 0, wiggle: 0, bounce: 0, breathPhase: 0, breathPeriod: 3, headA: 0, twitchT: 3 });
  }
  get dir() { return [Math.cos(this.heading), Math.sin(this.heading)]; }
  head() { return V.add(this.neck, V.mul(this.dir, 0.2 * this.L)); }
  get pts() { return [this.head()]; }
  steer(target, rate, dt) {
    const h = this.head(), want = Math.atan2(target[1] - h[1], target[0] - h[0]);
    this.heading += clamp(wrap(want - this.heading), -rate * dt, rate * dt);
    return Math.hypot(target[0] - h[0], target[1] - h[1]);
  }
  move(dt) {
    const L = this.L, ml = this.ml;
    this.time += dt; this.dt = dt;
    if (this.posture.down) this.v = damp(this.v, 0, 12, dt);
    this.neck = V.add(this.neck, V.mul(this.dir, this.v * dt));
    this.omega = damp(this.omega, wrap(this.heading - this.lastA) / Math.max(dt, 1e-4), 10, dt); this.lastA = this.heading;
    this.bend = damp(this.bend, clamp(this.omega * 0.3, -0.4, 0.4), 2.5, dt);
    this.posture.update(dt);
    const sh = this.posture.shape;
    ml.restFront = sh.restFront; ml.restRear = sh.restRear; ml.legOut = sh.legOut.slice();
    /* steps, phased by the distance covered so the feet never slide */
    const pace = this.v / L, gallop = pace > 2.3;
    this.stepPhase += TAU * this.v * dt / (0.3 * (gallop ? 1.8 : pace > 1.6 ? 1.3 : 1) * L);
    const rest = (ml.restFront + ml.restRear) / 2;
    this.stepAmount = damp(this.stepAmount, smooth(0.02 * L, 0.25 * L, this.v) * (1 - rest), 8, dt);
    ml.stride = gallop ? 0.13 : pace > 1.6 ? 0.1 : 0.085;
    [0, 1, 2, 3].forEach(i => {   /* diagonal pairs together, the hind pair a touch behind */
      const ph = this.stepPhase + ((i === 0 || i === 3) ? 0 : Math.PI) + (i < 2 ? 0 : 0.35);
      ml.legSwing[i] = Math.sin(ph) * this.stepAmount; ml.legLift[i] = Math.max(0, Math.cos(ph)) * this.stepAmount;
    });
    const wantWiggle = smooth(0.02 * L, 0.2 * L, this.v) * (1 - smooth(1.35, 2.3, pace)) * (1 - rest);
    this.wiggle = damp(this.wiggle, Math.max(wantWiggle, gallop ? 0.08 : 0), 4, dt);
    this.bounce = damp(this.bounce, this.v > 0.05 * L ? (gallop ? 1 : pace > 1.6 ? 0.45 : 0) : 0, 5, dt);
    ml.bounce = this.bounce * Math.abs(Math.sin(this.stepPhase));
    /* breathing: slow and deep asleep, quicker on the move */
    const asleep = this.doze > 0.6 && rest > 0.9;
    const [period, depth] = asleep ? [4.6, 0.055] : gallop ? [0.9, 0.028] : pace > 1.6 ? [1.2, 0.028] : this.v > 0.05 * L ? [1.7, 0.03] : [3, 0.032];
    this.breathPeriod = damp(this.breathPeriod, period, 1.5, dt); ml.breathDepth = damp(ml.breathDepth, depth, 1.5, dt);
    this.breathPhase += TAU * dt / this.breathPeriod; ml.breath = Math.sin(this.breathPhase);
    /* the head turns within the neck's reach; far round to the side, the body follows when he stands */
    let want = 0;
    if (this.look) want = wrap(Math.atan2(this.look[1] - this.neck[1], this.look[0] - this.neck[0]) - this.heading);
    if (this.doze > 0.5) want = 0;
    this.headA = damp(this.headA, clamp(want, -0.6, 0.6), 6, dt);
    /* dreams: a paw twitches now and then */
    this.twitchT -= dt;
    for (let i = 0; i < 4; i++) ml.twitch[i] = damp(ml.twitch[i], 0, 9, dt);
    if (asleep && this.twitchT < 0) { this.twitchT = rnd(2, 6); ml.twitch[Math.floor(Math.random() * 4)] = rnd(-0.5, 0.5); }
  }
  /* a dog's back: stiff, straight when lying flat, the rump wiggling with each step */
  pose() {
    const L = this.L, dir = this.dir, neckT = 0.2, rest = (this.ml.restFront + this.ml.restRear) / 2;
    const bend = this.bend * (1 - 0.9 * rest), centre = [];
    let p = this.neck, tPrev = neckT;
    for (let i = 0; i <= 20; i++) {
      const t = i / 20;
      if (t <= neckT) centre.push({ t, p: V.add(this.neck, V.mul(dir, (neckT - t) * L)) });
      else { const frac = ((tPrev + t) / 2 - neckT) / (1 - neckT); p = V.sub(p, V.mul(V.rot(dir, -bend * frac), (t - tPrev) * L)); tPrev = t; centre.push({ t, p }); }
    }
    const pivot = V.sub(this.neck, V.mul(dir, 0.25 * L)), wig = 0.13 * this.wiggle * Math.sin(this.stepPhase + 0.35);
    if (Math.abs(wig) > 1e-5) for (const c of centre) { const w = smooth(0.35, 0.95, c.t) - 0.25 * (1 - smooth(0.1, 0.45, c.t)); c.p = V.add(pivot, V.rot(V.sub(c.p, pivot), wig * w)); }
    return { L, centre, headDir: V.rot(dir, this.headA), look: this.ml };
  }
}
/* MammalPose.frame: point and the animal's left at t, Catmull-Rom through the centre line */
function mFrame(pose, t) {
  const c = pose.centre, n = c.length - 1, L = pose.L;
  if (t <= c[0].t) { const fwd = V.norm(V.sub(c[0].p, c[1].p)); return { point: V.add(c[0].p, V.mul(fwd, (c[0].t - t) * L)), fwd, left: leftOf(fwd) }; }
  if (t >= c[n].t) { const fwd = V.norm(V.sub(c[n - 1].p, c[n].p)); return { point: V.sub(c[n].p, V.mul(fwd, (t - c[n].t) * L)), fwd, left: leftOf(fwd) }; }
  let lo = 0, hi = n;
  while (hi - lo > 1) { const m = (lo + hi) >> 1; if (c[m].t <= t) lo = m; else hi = m; }
  const u = (t - c[lo].t) / Math.max(c[hi].t - c[lo].t, 1e-9), p0 = c[Math.max(0, lo - 1)].p, p1 = c[lo].p, p2 = c[hi].p, p3 = c[Math.min(n, hi + 1)].p;
  const u2 = u * u, u3 = u2 * u, pt = [0, 1].map(i => 0.5 * (2 * p1[i] + (p2[i] - p0[i]) * u + (2 * p0[i] - 5 * p1[i] + 4 * p2[i] - p3[i]) * u2 + (3 * p1[i] - p0[i] - 3 * p2[i] + p3[i]) * u3));
  const d = [0, 1].map(i => 0.5 * ((p2[i] - p0[i]) + (2 * p0[i] - 5 * p1[i] + 4 * p2[i] - p3[i]) * 2 * u + (3 * p1[i] - p0[i] - 3 * p2[i] + p3[i]) * 3 * u2));
  const fwd = V.norm(V.mul(d, -1), V.norm(V.sub(p1, p2)));
  return { point: pt, fwd, left: leftOf(fwd) };
}
class Marks {
  constructor(r) { this.r = r; const n = lm(r, 'neck'), s = lm(r, 'shoulder'), h = lm(r, 'hip'), p = rumpRow(r); this.rows = [n, Math.max(s, n + 1), Math.max(h, s + 2), Math.max(p, h + 3)]; }
  s(row) { const R = this.rows, i = row <= R[1] ? 0 : row <= R[2] ? 1 : 2; return i + (row - R[i]) / (R[i + 1] - R[i]); }
  row(s) { const R = this.rows, i = s < 1 ? 0 : s < 2 ? 1 : 2; return R[i] + (s - i) * (R[i + 1] - R[i]); }
}
function leoLayout(pose, walkRig, restRig) {
  const look = pose.look, L = pose.L;
  const k = L / Math.max(rumpRow(walkRig) - snoutRow(walkRig), 1) * (1 + 0.05 * look.stretch);
  const tNeck = (lm(walkRig, 'neck') - snoutRow(walkRig)) * k / L;
  const tRow = (row, r) => tNeck + (row - lm(r, 'neck')) * k / L;
  const wm = new Marks(walkRig), rm = restRig ? new Marks(restRig) : null;
  const lying = s => rm ? lerp(look.restFront, look.restRear, smooth(0.9, 2.4, s)) : 0;
  const tS = s => {
    let t = tRow(wm.row(s), walkRig);
    const b = lying(s);
    if (rm && b > 0) { const span = (wm.rows[3] - wm.rows[0]) / Math.max(rm.rows[3] - rm.rows[0], 1); t = lerp(t, tNeck + (tRow(rm.row(s), restRig) - tNeck) * span, b); }
    return t;
  };
  const halfW = s => { let w = widthAt(walkRig, wm.row(s)); const b = lying(s); if (rm && b > 0) w = lerp(w, widthAt(restRig, rm.row(s)), b); return w; };
  const wFactor = (m, row) => clamp(halfW(m.s(row)) / Math.max(widthAt(m.r, row), 4), 0.5, 2);
  const restAmt = rm ? clamp((look.restFront + look.restRear) / 2, 0, 1) : 0, restFur = smooth(0.15, 0.85, restAmt);
  const grow = 1 + 0.035 * look.bounce, mid = mFrame(pose, 0.55).point, lift = p => grow === 1 ? p : V.add(mid, V.mul(V.sub(p, mid), grow));
  const world = (m, row, off) => { const f = mFrame(pose, tS(m.s(row))); return { point: V.sub(f.point, V.mul(f.left, off * k * wFactor(m, row))), left: f.left, fwd: f.fwd }; };
  const quad = (r, file) => { const [w, h] = r.sizes[file]; return [[0, 0], [w, 0], [w, h], [0, h]]; };
  const meshes = [];
  /* standing paws: they slide forward and back under the body with each step (no hind paws in the
     painting, hidden under a standing dog: the front paw again, under the hip) */
  for (const id of [2, 3, 0, 1]) {
    const front = id < 2, gone = front ? look.restFront : look.restRear, alpha = 1 - smooth(0.1, 0.7, gone);
    if (alpha <= 0.01) continue;
    let s = walkRig.sprites[LEG_NAMES[id]], anchor = s && s.anchor;
    if (!s && !front) {
      s = walkRig.sprites[LEG_NAMES[id === 2 ? 0 : 1]];
      if (!s) continue;
      const hip = lm(walkRig, 'hip'), shd = lm(walkRig, 'shoulder'), ratio = widthAt(walkRig, hip) / Math.max(widthAt(walkRig, s.anchor.row), 1);
      anchor = { row: hip - 0.1 * (hip - shd), offset: s.anchor.offset * Math.min(ratio, 1.3) * 0.92 };
    }
    if (!s) continue;
    const at = world(wm, anchor.row, anchor.offset);
    const swing = (look.legSwing[id] * 0.5 * look.stride + (front ? 0.6 * look.restFront : 0) * 0.08) * L, ls = 1 + 0.07 * look.legLift[id];
    const base = affine(V.mul(at.left, -k * ls), V.mul(at.fwd, -k * ls), s.pivot, V.add(at.point, V.mul(at.fwd, swing)));
    const uv = quad(walkRig, s.file);
    meshes.push({ img: walkRig.img[s.file], size: walkRig.sizes[s.file], pos: uv.map(q => lift(base(q))), uv, tri: [0, 1, 2, 0, 2, 3], opacity: alpha });
  }
  /* lying legs: as painted when out, folded in under the body otherwise; twitching in his sleep */
  if (rm && restAmt > 0.001) for (const id of [2, 3, 0, 1]) {
    const out = clamp(look.legOut[id], 0, 1), s = restRig.sprites[LEG_NAMES[id]];
    if (out <= 0.01 || !s || !s.bones || !s.mesh) continue;
    const at = world(rm, s.anchor.row, s.anchor.offset), base = affine(V.mul(at.left, -k), V.mul(at.fwd, -k), s.pivot, at.point);
    const [j0, j1, foot] = s.bones, inward = s.anchor.offset < 0 ? 1 : -1;
    const fold = (1 - out) * 0.85 * V.ang(V.sub(foot, j0), [inward * 0.8, id < 2 ? 0.6 : -0.6]), shrink = 0.45 + 0.55 * out;
    const tw = look.twitch[id], d1 = 0.25 * tw, d2 = tw, j1m = V.add(j0, V.rot(V.sub(j1, j0), d1));
    const pos = s.mesh.vertices.map((x, i) => {
      const pp = V.lerp(V.add(j0, V.rot(V.sub(x, j0), d1)), V.add(j1m, V.rot(V.sub(x, j1), d1 + d2)), s.mesh.lowerWeights[i]);
      return lift(base(V.add(j0, V.mul(V.rot(V.sub(pp, j0), fold), shrink))));
    });
    meshes.push({ img: restRig.img[s.file], size: restRig.sizes[s.file], pos, uv: s.mesh.vertices, tri: s.mesh.triangles, opacity: smooth(0, 0.3, out) });
  }
  /* bodies on the shared outline: breathing swells the ribcage */
  const strip = (m, alpha) => {
    const r = m.r, hw = r.strip.halfWidth, last = r.strip.rows - 1, rows = [], pos = [], uv = [], tri = [];
    for (let q = 0; q < last; q += 10) rows.push(q);
    rows.push(last);
    rows.forEach((row, n) => {
      const s = m.s(row), f = mFrame(pose, tS(s)), rib = Math.exp(-(((s - 1.5) / 0.55) ** 2));
      const ws = (1 + look.breath * look.breathDepth * rib) * (1 - 0.08 * look.bow * (1 - smooth(0, 1.5, s)) + 0.06 * look.bow * smooth(1.5, 2, s)) * wFactor(m, row);
      const w = Math.min(hw, widthAt(r, row) + 10);
      for (const u of [-w, -w / 2, 0, w / 2, w]) { pos.push(lift(V.sub(f.point, V.mul(f.left, u * k * ws)))); uv.push([hw + u, row]); }
      if (n > 0) { const a = (n - 1) * 5, b = n * 5; for (let j = 0; j < 4; j++) tri.push(a + j, a + j + 1, b + j + 1, a + j, b + j + 1, b + j); }
    });
    meshes.push({ img: r.img.body, size: r.sizes.body, pos, uv, tri, opacity: alpha });
  };
  if (restFur < 0.995) strip(wm, 1);
  if (rm && restFur > 0.005) strip(rm, restFur);
  /* heads on the same neck, turned toward where he looks */
  let snout = null;
  const head = (m, alpha) => {
    const r = m.r, s = r.sprites.head;
    if (!s) return;
    const f0 = mFrame(pose, tS(m.s(s.anchor.row))), turn = clamp(V.ang(f0.fwd, V.norm(pose.headDir, f0.fwd)), -0.85, 0.85);
    const f = V.rot(f0.fwd, turn), left = leftOf(f), hs = k * (1 - 0.06 * look.headDrop - 0.07 * look.bow);
    const a = affine(V.mul(left, -hs), V.mul(f, -hs), s.pivot, V.add(f0.point, V.mul(f, (0.035 * look.headDrop + 0.03 * look.stretch) * L)));
    const uv = quad(r, s.file);
    meshes.push({ img: r.img[s.file], size: r.sizes[s.file], pos: uv.map(q => lift(a(q))), uv, tri: [0, 1, 2, 0, 2, 3], opacity: alpha });
    if ((alpha >= 0.5 || !snout) && s.snout) snout = lift(a(s.snout));
  };
  if (restFur < 0.995) head(wm, 1);
  if (rm && restFur > 0.005) head(rm, restFur);
  return { meshes, snout, low: restAmt };
}
function drawLeo(ctx, p, R) {
  const rig = rigFor('leo');
  if (!rig.ready) return;
  const pose = p.pose(), lay = leoLayout(pose, rig.r, rig.rest), look = pose.look;
  p.snout = lay.snout;
  p.box = R(lay.meshes, shadowOff(p.L, (1 + 2.5 * look.bounce + 0.8 * look.bow) * (1 - 0.4 * lay.low)), SHADOW_A);
}
function drawPet(ctx, p, R) { if (p.kind === 'leo') drawLeo(ctx, p, R); else drawLizard(ctx, p, R); }

/* ---------- behaviour: wanders, rests and looks around at home; sleeps during focus (a "z" over its head);
   plays on a break; out on the screen the gecko chases and pounces on the pointer, the chameleon creeps
   closer and catches a resting pointer with its tongue, Leo herds a busy pointer and watches a still one ---------- */
function makePet(kind, L, x, y, ang) {
  if (kind === 'leo') return new Corgi(L * 0.82, x, y, ang);
  return kind === 'chameleon'
    ? new Lizard(L, x, y, ang, { kind, widths: CHAM_W, stepTime: 0.32, stride: 0.045, curl: 0, curlSide: 1, pal: CHAM[0], prev: CHAM[0], wave: 2, palI: 0, tongue: 0, tongueTarget: null, fly: null, doze: 0 })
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
/* walk, rest, look around inside a box */
function wanderer(p, box) {
  let target = null, rest = rnd(0.4, 1.4), lookT = 0, lying = 0;
  const dog = p.kind === 'leo';
  return {
    step(dt, pace, look) {
      const L = p.L, h = p.pts[0];
      if (!target) {
        p.v = lerp(p.v, 0, 1 - Math.exp(-dt * 8));
        rest -= dt; lookT -= dt;
        if (lookT < 0) { p.look = look || [h[0] + rnd(-1, 1) * L, h[1] + rnd(-1, 1) * L]; lookT = rnd(0.8, 2); }
        if (look) p.look = look;
        if (dog && rest > 2.5 && lying === 0 && Math.random() < dt * 0.25) { lying = 1; p.posture.request('sploot'); }
        if (rest < 0) {
          if (dog && p.posture.down) { p.posture.request('stand'); lying = 0; return; }
          let q, n = 0; do { q = [rnd(box[0], box[2]), rnd(box[1], box[3])]; } while (Math.hypot(q[0] - h[0], q[1] - h[1]) < 0.4 * L && ++n < 20);
          target = q;
        }
        if (p.kind === 'chameleon') p.curl = Math.min(1, p.curl + dt * 0.6);
        return;
      }
      const d = p.steer(target, p.kind === 'chameleon' ? 1.4 : dog ? 3 : 4, dt);
      const facing = Math.max(0.15, Math.cos(wrap(Math.atan2(target[1] - h[1], target[0] - h[0]) - p.heading)));
      const v = p.kind === 'chameleon' ? 0.2 * L * pace * (0.5 + 0.5 * Math.sin(p.time * 5.2)) : dog ? Math.min(0.75 * L * pace, d * 2.5) * facing : Math.min(0.55 * L * pace, d * 3);
      p.v = lerp(p.v, v, 1 - Math.exp(-dt * 6));
      if (p.kind === 'chameleon') p.curl = Math.max(0, p.curl - dt * 0.8);
      p.look = look || target;
      if (d < 0.08 * L) { target = null; rest = rnd(1.2, 3.6) / pace * (dog ? 1.8 : 1); }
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
/* chameleon: creep closer, watch, tongue a resting point, change colour */
function stalker(p) {
  let shot = -1, cool = 0;
  return {
    step(dt, c, still, pace) {
      const L = p.L, head = p.pts[0], d = Math.hypot(c[0] - head[0], c[1] - head[1]);
      cool -= dt; p.look = c;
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
/* Leo: a busy pointer nearby gets herded at a trot (for a while), a far one followed, a still one watched;
   ignored for long enough he lies down flat */
function herder(p) {
  let orbit = rnd(0, TAU), side = 1, herdT = 0, tired = 0, watchT = 0;
  return {
    step(dt, c, still, pace) {
      const L = p.L, h = p.head(), d = Math.hypot(c[0] - h[0], c[1] - h[1]), po = p.posture;
      p.look = c; tired = Math.max(0, tired - dt);
      const go = (target, speed) => {
        if (po.down) { po.request('stand'); p.v = 0; return; }
        const dist = p.steer(target, 4.2, dt), facing = Math.max(0.2, Math.cos(wrap(Math.atan2(target[1] - h[1], target[0] - h[0]) - p.heading)));
        p.v = damp(p.v, Math.min(speed * L * pace, dist * 3) * facing, 6, dt);
      };
      if (still < 0.35 && d < 2.4 * L && tired <= 0) {
        /* herding: circle the pointer at a trot */
        herdT += dt; watchT = 0;
        if (herdT > 7) { tired = 5; herdT = 0; }
        orbit += side * dt * 1.6;
        go([c[0] + Math.cos(orbit) * 0.9 * L, c[1] + Math.sin(orbit) * 0.9 * L], 1.7);
      } else if (d > 1.5 * L) {
        herdT = Math.max(0, herdT - dt); watchT = 0;
        go([c[0] - (c[0] - h[0]) / d * 0.8 * L, c[1] - (c[1] - h[1]) / d * 0.8 * L], d > 3 * L ? 1.6 : 1);
        orbit = Math.atan2(h[1] - c[1], h[0] - c[0]); side = Math.random() < 0.5 ? 1 : -1;
      } else {
        /* watch it; turn the whole body if it is far round to the side; lie down after a while */
        p.v = damp(p.v, 0, 8, dt); watchT += dt;
        const off = wrap(Math.atan2(c[1] - p.neck[1], c[0] - p.neck[0]) - p.heading);
        if (!po.down && Math.abs(off) > 0.9) p.heading += clamp(off, -1.5 * dt, 1.5 * dt);
        if (watchT > 5) po.request('sploot');
      }
    },
    reset() { watchT = 0; }
  };
}
const PACE = s => s && s.speed || 1;
const brain = (p, ...a) => p.kind === 'leo' ? herder(p) : p.kind === 'chameleon' ? stalker(p) : chaser(p);
function roomScene(kind, W, H, st) {
  const L = H * (kind === 'chameleon' ? 0.78 : kind === 'leo' ? 0.78 : 0.6) * (st.size || 1), p = makePet(kind, L, W * 0.5, H * 0.62, -0.5);
  const box = [W * 0.24, H * 0.32, W * 0.76, H * 0.74], wander = wanderer(p, box), play = brain(p);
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
      if (sleep) {
        p.v = lerp(p.v, 0, 1 - Math.exp(-dt * 6)); wander.clear();
        if (p.kind === 'chameleon') p.curl = Math.min(1, p.curl + dt * 0.5);
        if (p.kind === 'leo') p.posture.request('sploot');
      } else if (st.mood === 'play' && ptr) play.step(dt, ptr, st.still || 0, pace);
      else wander.step(dt, st.mood === 'play' ? pace * 1.5 : pace, ptr);
      /* keep the head in the room */
      const h = p.pts[0];
      if (h[0] < W * 0.12 || h[0] > W * 0.88 || h[1] < H * 0.16 || h[1] > H * 0.86) p.steer([W / 2, H / 2], 8, dt);
      p.move(dt);
    },
    draw(ctx, R) { drawPet(ctx, p, R); if (p.doze > 0.6) drawZ(ctx, p.pts[0], p.L, t); }
  };
}
function deskScene(kind, W, H, st, from) {
  const L = clamp(Math.min(W, H * 1.5) * 0.1, 64, 150) * (st.size || 1) * (kind === 'chameleon' ? 1.25 : kind === 'leo' ? 1.35 : 1);
  const start = from ? [from.x, from.y] : [W / 2, H * 0.1];
  const p = makePet(kind, L, start[0], start[1], Math.PI / 2);
  if (kind === 'leo') p.neck = [start[0], start[1] - 0.2 * p.L];
  const box = [W * 0.12, Math.max(start[1] + L, H * 0.3), W * 0.88, H * 0.86];
  const wander = wanderer(p, box), play = brain(p);
  let mode = 'enter', home = null, homeR = 0, homeT = 0, done = null, hop = 0;
  return {
    pet: p,
    get gone() { return mode === 'gone'; },
    recall(q, cb) { home = [q.x, q.y]; homeR = q.r || 0; done = cb; mode = 'home'; homeT = 0; },
    /* a little hop of joy when it is handed something */
    cheer() { hop = 1; },
    step(dt) {
      const pace = PACE(st), ptr = st.follows !== false && st.pointer ? [st.pointer.x, st.pointer.y] : null;
      if (p.kind === 'chameleon') p.wave = Math.min(2, p.wave + dt * 0.55);
      hop = Math.max(0, hop - dt * 2.2);
      if (mode === 'enter') {
        const goal = [start[0], start[1] + 0.95 * L], d = p.steer(goal, 3, dt);
        p.v = lerp(p.v, (p.kind === 'chameleon' ? 0.55 : 0.9) * L * pace, 1 - Math.exp(-dt * 6));
        if (d < 0.1 * L) mode = 'free';
      } else if (mode === 'home') {
        /* walk home and slip under the notch: turn harder and slow down close by, so it never circles */
        homeT += dt;
        if (p.kind === 'leo' && p.posture.down) { p.posture.request('stand'); p.v = 0; }
        else {
          const near = Math.hypot(home[0] - p.pts[0][0], home[1] - p.pts[0][1]) < 0.8 * L;
          const d = p.steer(home, near ? 14 : 7, dt);
          const facing = Math.cos(wrap(Math.atan2(home[1] - p.pts[0][1], home[0] - p.pts[0][0]) - p.heading));
          const top = (p.kind === 'chameleon' ? 0.6 : p.kind === 'leo' ? 1.5 : 1.3) * L * pace;
          p.v = lerp(p.v, Math.max(0.12 * L, Math.min(top, d * 4)) * Math.max(0.15, facing), 1 - Math.exp(-dt * 8));
          p.look = home;
          if (p.kind === 'chameleon') p.curl = Math.max(0, p.curl - dt);
          if (d < Math.max(0.08 * L, homeR) || homeT > 9) { mode = 'gone'; const f = done; done = null; f && f(); }
        }
      } else if (mode === 'free') {
        if (ptr) play.step(dt, ptr, st.still || 0, pace);
        else wander.step(dt, pace, null);
        const h = p.pts[0];
        if (h[0] < W * 0.04 || h[0] > W * 0.96 || h[1] < start[1] + 0.3 * L || h[1] > H * 0.96) p.steer([W / 2, H * 0.55], 9, dt);
      }
      if (mode !== 'gone') p.move(dt);
    },
    draw(ctx, R) {
      if (mode === 'gone' || st.visible === false) return;
      if (hop > 0) {
        const c = p.pts[0], s = 1 + 0.08 * Math.sin(Math.PI * hop);
        ctx.save(); ctx.translate(c[0], c[1]); ctx.scale(s, s); ctx.translate(-c[0], -c[1]);
        drawPet(ctx, p, (m, o, a) => R(m, o, a, s)); ctx.restore();
      } else drawPet(ctx, p, R);
    }
  };
}

/* ---------- the cards: each pet on its own little desk, with a pointer to play with (yours, if you hover) ---------- */
function drawCursor(ctx, p, s) {
  const P = [[0, 0], [0, 17], [4.2, 13], [7, 19.2], [9.6, 18.1], [6.9, 12], [12.4, 12]].map(([x, y]) => [p[0] + x * s, p[1] + y * s]);
  ctx.save(); ctx.shadowColor = 'rgba(0,0,0,.3)'; ctx.shadowBlur = 3 * s; ctx.shadowOffsetY = 1 * s;
  ctx.fillStyle = '#111'; ctx.strokeStyle = '#fff'; ctx.lineWidth = 1.4 * s; ctx.lineJoin = 'round';
  ctx.beginPath(); poly(ctx, P); ctx.stroke(); ctx.shadowColor = 'transparent'; ctx.fill(); ctx.restore();
}
class Pointer {
  constructor(W, H) { this.W = W; this.H = H; this.p = [W * 0.7, H * 0.35]; this.u = 1; this.still = 0; }
  pick(minD) { let q, n = 0; do { q = [rnd(0.16, 0.84) * this.W, rnd(0.2, 0.8) * this.H]; } while (Math.hypot(q[0] - this.p[0], q[1] - this.p[1]) < minD && ++n < 30); return q; }
  go(q, t = 0.9) { this.from = this.p.slice(); this.to = q; this.u = 0; this.dur = t; }
  step(dt) { if (this.u < 1) { this.u = Math.min(1, this.u + dt / this.dur); const e = ease(this.u); this.p = [lerp(this.from[0], this.to[0], e), lerp(this.from[1], this.to[1], e)]; this.still = 0; } else this.still += dt; }
  get moving() { return this.u < 1; }
}
function cardScene(kind, W, H, st) {
  const L = kind === 'leo' ? Math.min(W * 0.42, H * 0.62) : Math.min(W * 0.5, H * (kind === 'chameleon' ? 0.86 : 0.8));
  const p = makePet(kind, L, W * 0.4, H * 0.62, -0.4), cur = new Pointer(W, H), play = brain(p);
  if (kind === 'leo') cur.p = [W * 0.75, H * 0.4];
  let rest = 1.2, flyT = 0, flyHome = null, wiggle = 0;
  return {
    pet: p,
    step(dt) {
      const mine = st.pointer ? [st.pointer.x, st.pointer.y] : null;
      cur.step(dt);
      if (!mine && !cur.moving) {
        rest -= dt;
        if (rest < 0) {
          if (kind === 'leo') { if (Math.random() < 0.5) { const q = cur.p; wiggle = 1.6; cur.go([clamp(q[0] + rnd(-0.12, 0.12) * W, 0.15 * W, 0.85 * W), clamp(q[1] + rnd(-0.1, 0.1) * H, 0.2 * H, 0.8 * H)], 0.35); } else cur.go(cur.pick(0.35 * W), 1.1); rest = rnd(1.5, 4.5); }
          else { cur.go(cur.pick(0.35 * W)); rest = rnd(2.2, 3.4); }
        }
      }
      /* Leo: jiggle the pointer now and then, so he herds it */
      if (!mine && wiggle > 0 && !cur.moving) { wiggle -= dt; const q = cur.p; if (Math.random() < dt * 6) cur.go([clamp(q[0] + rnd(-0.1, 0.1) * W, 0.15 * W, 0.85 * W), clamp(q[1] + rnd(-0.1, 0.1) * H, 0.2 * H, 0.8 * H)], 0.3); }
      const c = mine || cur.p, still = mine ? (st.still || 0) : cur.still;
      if (kind === 'chameleon' && !mine) {
        /* the chameleon's own show: a fly comes by, it watches, rolls its tail, tongue, new colours */
        flyT += dt; p.wave = Math.min(2, p.wave + dt * 0.55);
        if (!p.fly && flyT > 2.5 && p.tongue === 0) { const a = p.heading + rnd(-0.5, 0.5), h = p.pts[0]; flyHome = [clamp(h[0] + Math.cos(a) * 0.36 * L, 0.12 * W, 0.88 * W), clamp(h[1] + Math.sin(a) * 0.36 * L, 0.15 * H, 0.85 * H)]; p.fly = [flyHome[0] + 0.4 * L, flyHome[1] - 0.3 * L]; flyT = 0; }
        if (p.fly) {
          const bz = [flyHome[0] + Math.sin(p.time * 7) * 0.05 * L + Math.sin(p.time * 2.3) * 0.04 * L, flyHome[1] + Math.cos(p.time * 5.3) * 0.04 * L];
          p.fly = V.lerp(p.fly, bz, 0.05);
          play.step(dt, p.fly, flyT > 2.2 ? 1 : 0, 1);
          if (p.tongue > 0.9) { p.fly = null; flyT = 0; }
        } else { play.step(dt, flyHome || [W * 0.6, H * 0.5], 0, 1); if (p.tongue === 0 && flyT > 4) { flyHome = [rnd(0.3, 0.7) * W, rnd(0.3, 0.7) * H]; } }
      } else {
        if (p.kind === 'chameleon') p.wave = Math.min(2, p.wave + dt * 0.55);
        play.step(dt, c, still, 1);
      }
      const h = p.pts[0];
      if (h[0] < W * 0.08 || h[0] > W * 0.92 || h[1] < H * 0.1 || h[1] > H * 0.9) p.steer([W / 2, H / 2], 8, dt);
      p.move(dt);
    },
    draw(ctx, R) { drawPet(ctx, p, R); if (!st.pointer && kind !== 'chameleon') drawCursor(ctx, cur.p, Math.max(0.8, L / 190)); }
  };
}

/* =====================================================================================
   PUBLIC INTERFACE: the only thing the rest of the site uses.

   TomatailPets.kinds                 ['gecko', 'chameleon', 'leo']
   TomatailPets.supports(kind, place) true if that pet can appear there
   TomatailPets.mount(host, opts)     draws a pet inside the element `host` (it fills it)
     opts.kind   'gecko' | 'chameleon' | 'leo'
     opts.place  'card'  a little scene for the pet cards (plays by itself; follows your pointer on hover)
                 'room'  living in the notch's little room
                 'desk'  out on the screen; opts.from = {x, y} where it climbs out (host px)
     returns a handle:
       set(state)  any of: { kind, size (0.7..1.4), speed (0.6..1.5),
                     mood: 'awake' | 'sleep' | 'play', tint: 'focus' | 'break' | 'long',
                     pointer: {x, y} in host px or null, still: seconds the pointer has rested,
                     follows: bool (chase the pointer), visible: bool }
       recall({x, y, r}, done)  desk only: walk to that point (into the notch), then call done()
       cheer()     desk only: a little hop (it was just handed a file)
       info()      { x, y (head), box: [x0, y0, x1, y1] last drawn body, gone, st }
       destroy()
   Pets are the app's paintings (pets/<kind>/mesh.json + .webp parts), bent along the simulated
   body every frame: one strip for body and tail, a rigid head, two-bone legs (ChameleonMeshPainter,
   MammalMeshPainter). A <canvas data-pet="gecko"> on the page is mounted as a card.
   ===================================================================================== */
const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches;
const live = new Set();
const KINDS = ['gecko', 'chameleon', 'leo'];
function mount(host, opts = {}) {
  const place = opts.place || 'card';
  const cv = host.tagName === 'CANVAS' ? host : host.appendChild(document.createElement('canvas'));
  if (cv !== host) cv.style.cssText = 'position:absolute;inset:0;width:100%;height:100%;display:block;pointer-events:none';
  const it = { host, cv, ctx: cv.getContext('2d'), scene: null, visible: false, place, st: Object.assign({ kind: 'gecko', size: 1, speed: 1, mood: 'awake', tint: 'focus', pointer: null, still: 0, follows: true, visible: true }, opts) };
  rigFor(it.st.kind);
  const build = keep => {
    const r = cv.getBoundingClientRect(), dpr = Math.min(2, window.devicePixelRatio || 1);
    const W = cv.offsetWidth || r.width, H = cv.offsetHeight || r.height;
    if (W < 10 || H < 10) return;
    const old = it.scene && it.scene.pet, oldW = it.W, oldH = it.H;
    it.W = W; it.H = H; it.dpr = dpr;
    cv.width = Math.round(W * dpr); cv.height = Math.round(H * dpr);
    const k = it.st.kind;
    if (place === 'card') { it.scene = cardScene(k, W, H, it.st); for (let i = 0; i < (reduce ? 200 : 30); i++) it.scene.step(1 / 60); }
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
  it.io = new IntersectionObserver(es => { it.visible = es[es.length - 1].isIntersecting; if (it.visible) kick(); }); it.io.observe(cv);
  /* cards: your own pointer takes over while you hover */
  if (place === 'card') {
    const area = cv.parentElement || cv;
    let lastP = null, lastMove = 0;
    area.addEventListener('pointermove', e => {
      const r = cv.getBoundingClientRect(), q = { x: (e.clientX - r.left) * it.W / r.width, y: (e.clientY - r.top) * it.H / r.height };
      if (!lastP || Math.hypot(q.x - lastP.x, q.y - lastP.y) > 1.5) lastMove = performance.now();
      lastP = q; it.st.pointer = q; it.st.still = 0; it.lastMove = lastMove;
    });
    area.addEventListener('pointerleave', () => { it.st.pointer = null; lastP = null; });
  }
  live.add(it);
  build(false);
  kick();
  return {
    set(s) {
      const rebuild = (s.kind && s.kind !== it.st.kind) || (s.size && s.size !== it.st.size);
      Object.assign(it.st, s);
      if (s.kind) rigFor(s.kind);
      if (rebuild) build(true);
    },
    info() { const pt = it.scene && it.scene.pet; return pt ? { x: pt.pts[0][0], y: pt.pts[0][1], v: pt.v, box: pt.box || null, gone: !!it.scene.gone, st: it.st } : null; },
    recall(q, done) { if (it.scene && it.scene.recall) it.scene.recall(q, done); else if (done) done(); },
    cheer() { if (it.scene && it.scene.cheer) it.scene.cheer(); },
    destroy() { live.delete(it); it.ro.disconnect(); it.io.disconnect(); if (cv !== host) cv.remove(); }
  };
}
function render(it) {
  const { ctx, dpr } = it;
  ctx.setTransform(1, 0, 0, 1, 0, 0); ctx.clearRect(0, 0, it.cv.width, it.cv.height); ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  it.scene.draw(ctx, (meshes, off, alpha, zoom = 1) => drawMeshes(ctx, meshes, dpr * zoom, off, alpha, it.W, it.H));
}
function wakeAll() { for (const it of live) if (it.scene) render(it); kick(); }
let last = performance.now(), running = false;
function kick() { if (!running && live.size) { running = true; last = performance.now(); requestAnimationFrame(frame); } }
function frame(now) {
  const dt = Math.min(1 / 30, (now - last) / 1000); last = now;
  let any = false;
  for (const it of live) {
    if (!it.scene || !it.visible || (reduce && it.place === 'card')) continue;
    if (it.place === 'card' && it.st.pointer) it.st.still = (now - (it.lastMove || now)) / 1000;
    it.scene.step(dt); render(it); any = true;
  }
  if (any) requestAnimationFrame(frame); else running = false;
}
window.TomatailPets = { kinds: KINDS, supports: (kind, place) => KINDS.includes(kind), mount, preload: kind => rigFor(kind) };
for (const el of document.querySelectorAll('[data-pet]')) mount(el, { kind: el.dataset.pet, place: 'card' });
}
