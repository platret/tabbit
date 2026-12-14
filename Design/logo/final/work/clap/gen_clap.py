"""Bunny rig for the app: the final badge and menu bar cuts as a grid of outline keyframes over two ear axes,
with the eyes kept apart so the app can draw them itself (blink, look, squint, happy arcs, sleepy lines).

Axes (head, eyes and the logo's scale/placement never move; only ears turn):
  right ear  u: angle = 30 - 15u degrees, hinged at its base on the head (as in the logo construction).
             u = 0 is the logo (30 deg), u = 1 is the clap / perk (15 deg; 10 deg breaks the cheek fillet),
             u < 0 relaxes the ear outward (u = -0.4 is 36 deg).
  left ear   t: angle = -8t degrees. The stem turns rigidly about the head centre, so its outer edge stays
             tangent ("flush") to the head; t = 1 tilts it 8 deg outward, t < 0 a touch inward (perk).
Every frame is flattened to M/L/C/Z with a fixed number of cubics per arc, so all frames share one command
list and the app morphs between them point by point (bilinear over the two axes).

Checks (the script fails if any is violated): frame (u=0, t=0) plus the eyes equals the shipped badge.svg /
menubar.svg; every frame has the same commands, stays inside the canvas, has a simple (non self-intersecting)
outer contour, and keeps the head arcs in the same order as the logo (a broken fillet flips them).

usage: python3 gen_clap.py OUT.swift [preview.html]"""
import sys, os, math, re
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'r2'))
from tb2 import mk, bbox, outline, Xf
from tabbit import ang

FIL = dict(stem=('arc', 20), ear_in=('arc', 26), cheek=('arc', 46))
RIGHT = [-0.4, -0.2, 0, 0.25, 0.5, 0.75, 1]       # right ear u
LEFT = [-0.25, 0, 0.5, 1]                          # left ear t
def right_deg(u): return 30 - 15*u
def left_deg(t): return -8*t

def rot(p, deg):
    """rotate p about the head centre (0,0), clockwise on screen for positive deg (y down)."""
    r = math.radians(deg); c, s = math.cos(r), math.sin(r)
    return (p[0]*c - p[1]*s, p[0]*s + p[1]*c)

def posed(m, u, t):
    stem, fwd = m['ears']
    fwd['deg'] = right_deg(u)                      # hinge at the ear's base: the base stays, the ear turns
    stem['deg'] = left_deg(t)                      # rigid turn about the head centre keeps the flush edge
    stem['base'] = rot(stem['base'], left_deg(t))
    return m

def small_cut(canvas, H, ear_px, unit, eye, w_=62, Ll=152, Lr=128):
    """gen_r2.small_cut, returning the model and its placement so other poses can reuse it."""
    m = mk(w=w_, Ll=Ll, Lr=Lr, eyes=[], **FIL)
    for _ in range(6):
        b = bbox(m); k = H/(b[3]-b[1]); w_ = ear_px/k
        m = mk(w=w_, Ll=Ll, Lr=Lr, eyes=[], **FIL)
    b = bbox(m); k = H/(b[3]-b[1])
    top = (canvas-H)/2
    oy = top - k*b[1]
    left = (canvas - k*(b[2]-b[0]))/2
    left = round(left/(2*unit))*(2*unit)
    ox = left - k*b[0]
    R = 100*k
    ew, eh, gap = eye
    c = ox + 0.235*R
    span = 2*ew+gap
    ex0 = round((c-span/2)/unit)*unit
    ey0 = round((oy - 6*k - eh/2)/unit)*unit
    eyes = [(((ex+ew/2-ox)/k, (ey0+eh/2-oy)/k), ew/k, eh/k) for ex in (ex0, ex0+ew+gap)]
    rects = [(ex, ey0, ew, eh) for ex in (ex0, ex0+ew+gap)]
    params = dict(w=w_, Ll=Ll, Lr=Lr, eyes=eyes)
    return params, k, round(ox, 3), round(oy, 3), rects

# ---- SVG path (absolute M L A C Z) -> M L C Z with fixed cubics per arc ----
def tokens(d):
    for cmd, args in re.findall(r'([MLACZ])([^MLACZ]*)', d):
        yield cmd, [float(v) for v in re.findall(r'-?\d+(?:\.\d+)?(?:e-?\d+)?', args)]

def arc_to_cubics(p0, r, large, sweep, p1, n=4):
    x0, y0 = p0; x1, y1 = p1
    dx, dy = (x0-x1)/2, (y0-y1)/2
    lam = (dx*dx+dy*dy)/(r*r)
    if lam > 1: r *= math.sqrt(lam)
    sq = max(0, (r*r*r*r - r*r*dy*dy - r*r*dx*dx)/(r*r*dy*dy + r*r*dx*dx))
    coef = (-1 if large == sweep else 1)*math.sqrt(sq)
    cx_, cy_ = coef*dy, -coef*dx
    cx, cy = cx_ + (x0+x1)/2, cy_ + (y0+y1)/2
    t0 = math.atan2(y0-cy, x0-cx); t1 = math.atan2(y1-cy, x1-cx)
    dt = t1 - t0
    if sweep and dt < 0: dt += 2*math.pi
    if not sweep and dt > 0: dt -= 2*math.pi
    out = []
    h = dt/n; kk = 4/3*math.tan(h/4)
    for i in range(n):
        a0, a1 = t0+i*h, t0+(i+1)*h
        q0 = (cx+r*math.cos(a0), cy+r*math.sin(a0)); q3 = (cx+r*math.cos(a1), cy+r*math.sin(a1))
        q1 = (q0[0]-kk*r*math.sin(a0), q0[1]+kk*r*math.cos(a0))
        q2 = (q3[0]+kk*r*math.sin(a1), q3[1]-kk*r*math.cos(a1))
        out.append((q1, q2, q3))
    return out

def flatten(d):
    ops, pts = [], []; cur = start = (0, 0)
    for cmd, a in tokens(d):
        if cmd == 'M': cur = start = (a[0], a[1]); ops.append('M'); pts.append(cur)
        elif cmd == 'L': cur = (a[0], a[1]); ops.append('L'); pts.append(cur)
        elif cmd == 'C': ops.append('C'); pts += [(a[0], a[1]), (a[2], a[3]), (a[4], a[5])]; cur = (a[4], a[5])
        elif cmd == 'A':
            for q in arc_to_cubics(cur, a[0], int(a[3]), int(a[4]), (a[5], a[6])):
                ops.append('C'); pts += list(q)
            cur = (a[5], a[6])
        elif cmd == 'Z': ops.append('Z'); cur = start
    return ops, pts

# ---- checks ----
def polygon(ops, pts, n=10):
    """dense polygon of the first closed contour."""
    poly = []; i = 0; cur = None
    for op in ops:
        if op == 'M': cur = pts[i]; poly.append(cur); i += 1
        elif op == 'L': cur = pts[i]; poly.append(cur); i += 1
        elif op == 'C':
            p0, p1, p2, p3 = cur, pts[i], pts[i+1], pts[i+2]
            for j in range(1, n+1):
                s = j/n; v = 1-s
                poly.append((v**3*p0[0]+3*v*v*s*p1[0]+3*v*s*s*p2[0]+s**3*p3[0],
                             v**3*p0[1]+3*v*v*s*p1[1]+3*v*s*s*p2[1]+s**3*p3[1]))
            cur = p3; i += 3
        elif op == 'Z': break
    return poly

def seg_cross(a, b, c, d):
    def orient(p, q, r): return (q[0]-p[0])*(r[1]-p[1]) - (q[1]-p[1])*(r[0]-p[0])
    o1, o2, o3, o4 = orient(a, b, c), orient(a, b, d), orient(c, d, a), orient(c, d, b)
    return (o1 > 1e-9 and o2 < -1e-9 or o1 < -1e-9 and o2 > 1e-9) and (o3 > 1e-9 and o4 < -1e-9 or o3 < -1e-9 and o4 > 1e-9)

def self_intersects(poly):
    segs = list(zip(poly, poly[1:] + poly[:1])); n = len(segs)
    boxes = [(min(a[0], b[0]), min(a[1], b[1]), max(a[0], b[0]), max(a[1], b[1])) for a, b in segs]
    for i in range(n):
        bi = boxes[i]
        for j in range(i+2, n):
            if i == 0 and j == n-1: continue
            bj = boxes[j]
            if bj[0] > bi[2] or bj[2] < bi[0] or bj[1] > bi[3] or bj[3] < bi[1]: continue
            if seg_cross(*segs[i], *segs[j]): return True
    return False

def area(poly):
    return sum(a[0]*b[1]-b[0]*a[1] for a, b in zip(poly, poly[1:]+poly[:1]))/2

def head_sweeps(m):
    """head arcs between the junctions: (cheek -> stem, stem -> forward ear), in radians."""
    _, gs = outline(Xf(1, 0, 0), m)
    C = m['C']
    def sw(p, q): return (ang(C, q)-ang(C, p)) % (2*math.pi)
    return sw(gs[1]['R']['th'], gs[0]['L']['th']), sw(gs[0]['R']['th'], gs[1]['L']['th'])

def rig(name, canvas, H, ear_px, unit, eye):
    params, k, ox, oy, rects = small_cut(canvas, H, ear_px, unit, eye)
    no_eyes = dict(params, eyes=[])
    ref = None; grid = []
    s0 = head_sweeps(mk(**no_eyes, **FIL))
    for t in LEFT:
        for u in RIGHT:
            m = posed(mk(**no_eyes, **FIL), u, t)
            d, _ = outline(Xf(k, ox, oy), m)
            ops, pts = flatten(d)
            ref = ref or ops
            assert ops == ref, f'{name}: command lists differ at u={u} t={t}'
            xs = [p[0] for p in pts]; ys = [p[1] for p in pts]
            poly = polygon(ops, pts)
            px = [p[0] for p in poly]; py = [p[1] for p in poly]
            tol = 0.5    # the clapped ear's cap already grazes the top edge in the shipped clap (-0.2)
            assert min(px) >= -tol and min(py) >= -tol and max(px) <= canvas+tol and max(py) <= canvas+tol, \
                f'{name}: u={u} t={t} leaves the canvas {min(px):.1f} {min(py):.1f} {max(px):.1f} {max(py):.1f}'
            assert not self_intersects(poly), f'{name}: u={u} t={t} outline self-intersects'
            s = head_sweeps(m)
            assert abs(s[0]-s0[0]) < 0.6 and 0 < s[1] < 2*s0[1] + 0.3, f'{name}: u={u} t={t} head arcs out of order {s}'
            grid.append(pts)
    # frame (u=0, t=0) + pill eyes == the shipped asset
    d_logo, _ = outline(Xf(k, ox, oy), mk(**params, **FIL))
    svg = re.search(r' d="([^"]+)"', open(os.path.join(HERE, '..', '..', f'{name}.svg')).read()).group(1)
    o_svg, p_svg = flatten(svg)
    o_logo, p_logo = flatten(d_logo)
    rest = grid[LEFT.index(0)*len(RIGHT) + RIGHT.index(0)]
    assert o_svg == o_logo, f'{name}: logo commands changed'
    err = max(abs(a-b) for p, q in zip(p_logo, p_svg) for a, b in zip(p, q))
    assert err < 0.02, (name, err)
    n_out = len(rest)
    err_out = max(abs(a-b) for p, q in zip(rest, p_svg[:n_out]) for a, b in zip(p, q))
    assert o_svg[:len(ref)] == ref and err_out < 0.02, (name, 'outline is not the svg outline', err_out)
    # eyes: the svg pills are exactly the rects (x, y, w, h) with fully rounded ends
    eye_pts = p_svg[n_out:]
    for (x, y, w, h), sub in zip(rects, (eye_pts[:len(eye_pts)//2], eye_pts[len(eye_pts)//2:])):
        sx = [p[0] for p in sub]; sy = [p[1] for p in sub]
        assert abs(min(sx)-x) < 0.02 and abs(max(sx)-(x+w)) < 0.02 and abs(min(sy)-y) < 0.02 and abs(max(sy)-(y+h)) < 0.02, (name, 'eye', x, y, w, h)
    print(f'{name}: {len(grid)} frames ok, rest pose matches {name}.svg (max err {err:.4f}), eyes {rects}')
    return dict(name=name, canvas=canvas, ops=ref, frames=grid, eyes=rects, head=(ox, oy, 100*k))

def swift_set(var, r):
    code = ''.join(r['ops'])
    rows = ',\n'.join('            [' + ', '.join(f'{v:.2f}' for p in f for v in p) + ']' for f in r['frames'])
    eyes = ', '.join(f'CGRect(x: {x:g}, y: {y:g}, width: {w:g}, height: {h:g})' for x, y, w, h in r['eyes'])
    return (f'    /// {r["name"]}.svg: {r["canvas"]}-unit canvas, eyes cut separately.\n'
            f'    static let {var} = TabbitMarkRig(\n        canvas: {r["canvas"]},\n        ops: "{code}",\n'
            f'        head: CGPoint(x: {r["head"][0]:g}, y: {r["head"][1]:g}),\n        headRadius: {r["head"][2]:.2f},\n'
            f'        rightEar: {RIGHT},\n        leftEar: {LEFT},\n        eyes: [{eyes}],\n'
            f'        frames: [\n{rows}\n        ]\n    )\n')

def preview(sets, path):
    """an HTML strip of every keyframe (eyes drawn as the logo pills) for a visual check."""
    cells = []
    for r in sets:
        c = r['canvas']
        eyes = ''.join(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{w/2}" fill="#fff"/>' for x, y, w, h in r['eyes'])
        for idx, f in enumerate(r['frames']):
            t = LEFT[idx // len(RIGHT)]; u = RIGHT[idx % len(RIGHT)]
            d = []; i = 0
            for op in r['ops']:
                if op in 'ML': d.append(f'{op}{f[i][0]:.2f} {f[i][1]:.2f}'); i += 1
                elif op == 'C': d.append('C' + ' '.join(f'{p[0]:.2f} {p[1]:.2f}' for p in f[i:i+3])); i += 3
                else: d.append('Z')
            fill = '#F26419' if r['name'] == 'badge' else '#111'
            cells.append(f'<figure><svg viewBox="0 0 {c} {c}" width="120" height="120" style="background:#fff;outline:1px solid #ddd">'
                         f'<path fill="{fill}" d="{" ".join(d)}"/>{eyes}</svg>'
                         f'<figcaption>{r["name"]} R{right_deg(u):g}&deg; L{left_deg(t):g}&deg;</figcaption></figure>')
    html = ('<body style="margin:0;background:#f4f4f4;font:11px -apple-system;display:grid;'
            f'grid-template-columns:repeat({len(RIGHT)},130px);gap:6px;padding:10px">' + ''.join(cells) +
            '<style>figure{margin:0;text-align:center}</style></body>')
    open(path, 'w').write(html)

if __name__ == '__main__':
    badge = rig('badge', 256, 236, 52, 4, (22, 42, 22))
    menubar = rig('menubar', 288, 256, 56, 8, (24, 48, 24))
    src = ('// Generated by Design/logo/final/work/clap/gen_clap.py. Do not edit by hand.\n'
           '// The final Tabbit badge and menu bar outlines (no eyes) over a grid of ear poses:\n'
           f'// right ear u in {RIGHT} (angle = 30 - 15u degrees), left ear t in {LEFT} (angle = -8t degrees).\n'
           '// Frames are row-major: frames[leftIndex * rightEar.count + rightIndex].\n'
           'import CoreGraphics\n\nextension TabbitMarkRig {\n' + swift_set('badge', badge) + '\n' + swift_set('menuBar', menubar) + '}\n')
    open(sys.argv[1], 'w').write(src)
    if len(sys.argv) > 2: preview([badge, menubar], sys.argv[2])
    print('ops', len(badge['ops']), 'points', len(badge['frames'][0]), 'frames', len(badge['frames']))
