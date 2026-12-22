# Detail for the Loud Mouth: hand-placed ink creases, painted lights and shadow feathering, sculpted
# teeth. build_mouth.py uses it for looks with detail=True.
#
# Paint is a small map per part, in the part's own (u, v), with three channels:
#   R  ink creases    distance to the nearest stroke's edge, 0.5 on it, more inside (crisp at any size)
#   G  painted light  the same, for highlight shapes
#   B  shade          0.5 = none; darker pushes the cel shading towards shadow, lighter towards light
# The shading is plain math on the normal, so the app's shader can do exactly the same.
import bpy, math, random
import numpy as np

RANGE = 0.05            # distance (world units) that R and G cover on each side of a stroke's edge
SPECS = {}              # what each painted material is made of, for the export
SHADE = 0.30            # how much brightness B's full swing adds or takes away


class Canvas:
    """A paint map covering w x h world units."""
    def __init__(self, w, h, px_w, px_h):
        self.w, self.h, self.pw, self.ph = w, h, px_w, px_h
        self.ink = np.full((px_h, px_w), RANGE, np.float32)
        self.light = np.full((px_h, px_w), RANGE, np.float32)
        self.shade = np.zeros((px_h, px_w), np.float32)
        self.X, self.Y = np.meshgrid((np.arange(px_w) + 0.5) / px_w * w, (np.arange(px_h) + 0.5) / px_h * h)

    def stroke(self, layer, pts, radii):
        """A tapered stroke through pts (u, v in 0..1) with a radius (world units) at each point."""
        a = getattr(self, layer)
        P = [(u * self.w, v * self.h) for u, v in pts]
        pad = RANGE + max(radii)
        x0 = max(0, int((min(p[0] for p in P) - pad) / self.w * self.pw)); x1 = min(self.pw, int((max(p[0] for p in P) + pad) / self.w * self.pw) + 2)
        y0 = max(0, int((min(p[1] for p in P) - pad) / self.h * self.ph)); y1 = min(self.ph, int((max(p[1] for p in P) + pad) / self.h * self.ph) + 2)
        if x1 <= x0 or y1 <= y0: return
        X, Y = self.X[y0:y1, x0:x1], self.Y[y0:y1, x0:x1]; d = a[y0:y1, x0:x1]
        for (ax, ay), (bx, by), ra, rb in zip(P, P[1:], radii, radii[1:]):
            ex, ey = bx - ax, by - ay
            h = np.clip(((X - ax) * ex + (Y - ay) * ey) / max(1e-9, ex * ex + ey * ey), 0, 1)
            np.minimum(d, np.hypot(X - ax - h * ex, Y - ay - h * ey) - (ra + (rb - ra) * h), out=d)

    def curve(self, layer, p0, c, p1, r0, r1, n=10, mid=None):
        """A bent stroke p0 -> p1 pulled towards c; radius r0 at the start, r1 at the end (mid: a belly)."""
        pts, rad = [], []
        for i in range(n + 1):
            k = i / n; q = 1 - k
            pts.append((q * q * p0[0] + 2 * q * k * c[0] + k * k * p1[0], q * q * p0[1] + 2 * q * k * c[1] + k * k * p1[1]))
            rad.append(r0 + (r1 - r0) * k if mid is None else q * q * r0 + 2 * q * k * mid * 2 + k * k * r1)
        self.stroke(layer, pts, rad)

    def wedge(self, u, v0, v1, half, amount, lean=0.0):
        """Shade in a wedge: full width `half` (world units) at v0, a point at v1. Feathers a shadow's edge."""
        V = self.Y / self.h; U = self.X
        k = np.clip((V - v0) / (v1 - v0), 0, 1); on = (np.minimum(v0, v1) <= V) & (V <= np.maximum(v0, v1))
        w = half * (1 - k); cx = (u + lean * k) * self.w
        self.shade += amount * on * np.clip(1.2 - np.abs(U - cx) / np.maximum(w, 1e-4), 0, 1).clip(0, 1)

    def pixels(self):
        enc = lambda d: np.clip(0.5 - d / (2 * RANGE), 0, 1)
        out = np.stack([enc(self.ink), enc(self.light), np.clip(0.5 + self.shade / (2 * SHADE), 0, 1), np.ones_like(self.ink)], -1)
        return np.round(out * 255) / 255

    def image(self, name):
        im = bpy.data.images.new(name, self.pw, self.ph, alpha=False, float_buffer=True)
        im.colorspace_settings.name = "Non-Color"
        im.pixels.foreach_set(self.pixels().astype(np.float32).ravel()); im.update(); im.pack()
        return im


# ---------- the paint ----------
LIP_W, LIP_H = 2.4, 0.38          # a lip laid flat: s runs along it, t from the mouth's edge to the outline

def lip_paint(upper, white=False, bold=False):
    """white: big white brush lights and only a few long creases. bold: the split lower lip's groove."""
    c = Canvas(LIP_W, LIP_H, 768, 144); rnd = random.Random(11 if upper else 23)
    T = c.Y / c.h; S = c.X / c.w
    # the roll into the mouth is in shadow, with an uneven edge
    edge = 0.15 + 0.025 * np.sin(S * 31) + 0.018 * np.sin(S * 73 + 1)
    c.shade -= 0.20 * np.clip((edge - T) / 0.02 + 0.5, 0, 1)
    fade = lambda s: min(1.0, max(0.0, min(s, 1 - s) - 0.05) / 0.16)       # creases shrink towards the corners
    # creases (where, how long, how heavy) in clusters with clean skin between, fanning out from the middle
    if upper:
        roots = [(0.150, .30, .6), (0.235, .58, 1), (0.262, .30, .6), (0.375, .42, .8), (0.398, .66, 1), (0.462, .24, .5),
                 (0.560, .36, .7), (0.618, .62, 1), (0.642, .32, .6), (0.750, .52, .9), (0.850, .30, .6)]
        backs = [(0.215, .20, .7), (0.330, .34, 1), (0.352, .18, .6), (0.545, .20, .6), (0.690, .34, 1), (0.795, .20, .7)]
    else:
        roots = [(0.140, .28, .6), (0.222, .50, .9), (0.300, .34, .7), (0.322, .66, 1), (0.425, .28, .6), (0.446, .50, .9),
                 (0.572, .56, 1), (0.594, .26, .6), (0.690, .62, 1), (0.716, .30, .6), (0.800, .40, .8), (0.870, .24, .5)]
        backs = [(0.260, .20, .8), (0.385, .32, 1), (0.402, .16, .6), (0.630, .30, 1), (0.760, .20, .8)]
    if white: roots = [r for r in roots if r[1] >= 0.5]; backs = [b for b in backs if b[1] >= 0.3]
    for s, ln, heavy in roots:
        f = fade(s); ln *= rnd.uniform(0.92, 1.08) * (1.12 if white else 1.0)
        lean = (s - 0.5) * (0.085 if upper else 0.06); bend = -0.008 if s > 0.5 else 0.008
        c.curve("ink", (s, 0.05), (s + lean * 0.35 + bend, 0.05 + ln * 0.55), (s + lean, 0.05 + ln), 0.0145 * (0.45 + 0.55 * f) * heavy, 0.0005)
        c.wedge(s, 0.12, min(0.95, 0.22 + ln), 0.040 * (0.5 + 0.5 * f) * heavy, -0.10, lean)
    for s, ln, heavy in backs:
        f = fade(s); lean = -(s - 0.5) * 0.05
        c.curve("ink", (s, 1.0), (s + lean * 0.3, 1 - ln * 0.5), (s + lean, 1 - ln), 0.0135 * (0.5 + 0.5 * f) * heavy, 0.0005)
        c.wedge(s, 1.0, 1 - ln * 1.35, 0.036 * heavy, -0.09, lean)
    # the groove down the middle of the lower lip
    if not upper:
        c.curve("ink", (0.506, 1.0), (0.499, 0.80), (0.506, 0.46 if bold else 0.66), 0.013 if bold else 0.009, 0.0005)
        c.shade -= 0.10 * np.exp(-((S - 0.505) / 0.018) ** 2) * np.clip((T - 0.3) / 0.4, 0, 1)
    # painted lights on the pillows, broken where a crease crosses them
    if white:
        L = [((0.285, 0.66), (0.330, 0.86), (0.420, 0.72), 0.026), ((0.440, 0.68), (0.447, 0.66), (0.452, 0.63), 0.013),
             ((0.625, 0.76), (0.670, 0.86), (0.725, 0.66), 0.021)] if upper else \
            [((0.215, 0.50), (0.30, 0.38), (0.415, 0.46), 0.027), ((0.437, 0.48), (0.445, 0.49), (0.453, 0.50), 0.015),
             ((0.615, 0.46), (0.665, 0.40), (0.72, 0.48), 0.018)]
    else:
        L = [((0.285, 0.70), (0.335, 0.80), (0.385, 0.75), 0.017), ((0.418, 0.72), (0.428, 0.71), (0.437, 0.68), 0.010),
             ((0.638, 0.77), (0.665, 0.80), (0.705, 0.70), 0.014)] if upper else \
            [((0.245, 0.48), (0.275, 0.43), (0.308, 0.43), 0.014), ((0.336, 0.43), (0.375, 0.41), (0.418, 0.45), 0.018),
             ((0.608, 0.44), (0.640, 0.41), (0.676, 0.44), 0.014)]
    for p0, m, p1, r in L: c.curve("light", p0, m, p1, 0.003, 0.003, mid=r)
    return c

TOOTH_W, TOOTH_H, CELLS = 0.25, 0.5, 8      # one map holds eight teeth side by side; v runs root -> tip

def tooth_paint(gold=None):
    c = Canvas(TOOTH_W * CELLS, TOOTH_H, 640, 160); rnd = random.Random(5)
    V = c.Y / c.h
    for i in range(CELLS):
        U = c.X / TOOTH_W - i; cell = (U >= 0) & (U < 1)
        at = lambda u, v: ((i + u) / CELLS, v)
        if i == gold:                       # polished gold: diagonal bars of reflection and a glint
            for off, w, amt in ((0.30, 0.13, 0.20), (0.56, 0.05, 0.20), (1.02, 0.10, -0.17)):
                c.shade += amt * cell * (np.abs(U + (V - 0.5) * 0.55 - off) < w)
            continue
        # flicks of ink: two from the root, one up from the tip, like a pen would mark the grooves
        side = -1 if i < CELLS / 2 else 1
        a = 0.5 + side * 0.17; b = 0.5 - side * 0.14
        c.curve("ink", at(a, 0.24), at(a + 0.02 * side, 0.44), at(a - 0.01 * side, 0.60 + rnd.uniform(-0.04, 0.06)), 0.0062, 0.0005)
        c.curve("ink", at(b, 0.24), at(b, 0.36), at(b + 0.02 * side, 0.45 + rnd.uniform(-0.03, 0.04)), 0.0045, 0.0005)
        c.curve("ink", at(0.5 + 0.05 * side, 0.97), at(0.5 + 0.05 * side, 0.92), at(0.5 + 0.03 * side, 0.85), 0.0050, 0.0005)
        c.curve("light", at(0.24, 0.55), at(0.20, 0.68), at(0.25, 0.82), 0.002, 0.002, mid=0.010)
    return c

def tongue_paint(white=False):
    c = Canvas(1.44, 0.72, 256, 128); S = c.X / c.w; T = c.Y / c.h
    c.curve("ink", (0.5, 0.97), (0.492, 0.75), (0.503, 0.42), 0.013, 0.0005)
    for s, t0, t1 in ((0.40, 0.90, 0.68), (0.60, 0.90, 0.70), (0.30, 0.80, 0.62), (0.70, 0.80, 0.63)):
        c.curve("ink", (s, t0), (s + (s - 0.5) * 0.04, (t0 + t1) / 2), (s + (s - 0.5) * 0.12, t1), 0.0065, 0.0005)
    c.shade -= 0.12 * np.exp(-((S - 0.5) / 0.05) ** 2) * np.clip((T - 0.35) / 0.3, 0, 1)
    c.curve("light", (0.27, 0.80), (0.33, 0.93), (0.44, 0.93), 0.003, 0.003, mid=0.016 * (1.3 if white else 1.0))
    c.curve("light", (0.57, 0.93), (0.62, 0.93), (0.66, 0.90), 0.003, 0.003, mid=0.011 * (1.3 if white else 1.0))
    return c


# ---------- shading ----------
class E:
    """A shader socket you can do arithmetic on."""
    def __init__(self, nt, s): self.nt, self.s = nt, s
    def op(self, name, *args):
        n = self.nt.nodes.new("ShaderNodeMath"); n.operation = name
        for k, a in enumerate((self,) + args):
            if isinstance(a, E): self.nt.links.new(a.s, n.inputs[k])
            else: n.inputs[k].default_value = a
        return E(self.nt, n.outputs[0])
    def __add__(self, o): return self.op("ADD", o)
    def __sub__(self, o): return self.op("SUBTRACT", o)
    def __mul__(self, o): return self.op("MULTIPLY", o)
    def __gt__(self, o): return self.op("GREATER_THAN", o)
    def __lt__(self, o): return self.op("LESS_THAN", o)

def mix(nt, k, a, b):
    n = nt.nodes.new("ShaderNodeMix"); n.data_type = "RGBA"
    nt.links.new(k.s, n.inputs[0])
    for i, v in ((6, a), (7, b)):
        if isinstance(v, tuple): n.inputs[i].default_value = (*v, 1)
        else: nt.links.new(v, n.inputs[i])
    return n.outputs[2]

def painted(name, bands, light_dir, canvas=None, ink=None, light=None, bounce=None, rig=None, rim=None, lip_shade=None):
    """Cel bands [(from brightness, colour)...] from one sun, nudged by the paint, with ink and lights
    on top. bounce: (direction, cut, colour), a second light that only shows in the shadows.
    rim: a map of the upper lip's edge height across x; what sits just under it takes lip_shade."""
    image = canvas.image(name) if canvas else None
    SPECS[name] = dict(bands=bands, canvas=canvas, ink=ink, light=light, bounce=bounce, lip_shade=lip_shade)
    plain = bpy.data.materials.get(name)
    if plain: plain.name = name + " plain"       # the export finds materials by name
    m = bpy.data.materials.new(name); m.use_nodes = True
    nt = m.node_tree; nt.nodes.clear(); N, L = nt.nodes.new, nt.links.new
    geo = N("ShaderNodeNewGeometry")
    def dot(d):
        n = N("ShaderNodeVectorMath"); n.operation = "DOT_PRODUCT"; L(geo.outputs["Normal"], n.inputs[0]); n.inputs[1].default_value = d
        return E(nt, n.outputs["Value"])
    v = dot(light_dir).op("MAXIMUM", 0.0) * (0.8 / math.pi) + 0.04
    if image:
        uv = N("ShaderNodeUVMap"); uv.uv_map = "st"; tex = N("ShaderNodeTexImage"); tex.image = image; tex.extension = "EXTEND"
        L(uv.outputs[0], tex.inputs[0]); sep = N("ShaderNodeSeparateColor"); L(tex.outputs[0], sep.inputs[0])
        r, g, b = (E(nt, sep.outputs[i]) for i in range(3))
        v = v + (b - 0.5) * (2 * SHADE)
    col = bands[0][1]
    for at, c in bands[1:]: col = mix(nt, v > at, col, c)
    if bounce:
        d, cut, c = bounce
        col = mix(nt, (dot(d) > cut) * (v < bands[-2][0] if len(bands) > 2 else v < bands[-1][0]), col, c)
    if rim is not None:
        tc = N("ShaderNodeTexCoord"); tc.object = rig; s3 = N("ShaderNodeSeparateXYZ"); L(tc.outputs["Object"], s3.inputs[0])
        x, z = E(nt, s3.outputs[0]), E(nt, s3.outputs[2])
        cb = N("ShaderNodeCombineXYZ"); L(((x - 0.03) * (1 / 2.6) + 0.5).s, cb.inputs[0]); cb.inputs[1].default_value = 0.5
        t2 = N("ShaderNodeTexImage"); t2.image = rim; t2.extension = "EXTEND"; L(cb.outputs[0], t2.inputs[0])
        s4 = N("ShaderNodeSeparateColor"); L(t2.outputs[0], s4.inputs[0])
        under = z > (E(nt, s4.outputs[0]) - lip_shade[0])
        col = mix(nt, under, col, lip_shade[1])
    if image and light: col = mix(nt, g > 0.5, col, light)
    if image and ink: col = mix(nt, r > 0.5, col, ink)
    em = N("ShaderNodeEmission"); o = N("ShaderNodeOutputMaterial")
    if isinstance(col, tuple): em.inputs[0].default_value = (*col, 1)
    else: L(col, em.inputs[0])
    L(em.outputs[0], o.inputs[0])
    return m


# ---------- sculpted teeth ----------
def tooth_mesh(name, width, height, cell, neck=0.80, tip=0.30, bulge=0.085, upper=True):
    """One tooth, root at z = 0: a narrow neck, widest past the middle, a rounded biting edge and a
    front that bulges. Closed, smooth, with (u, v) for the paint."""
    NU, NV = 12, 18; co, uv, faces = [], [], []
    def half(v):
        w = neck + (1 - neck) * math.sin(min(1.0, v / 0.62) * math.pi / 2)
        if v > 1 - tip: w *= max(0.0, 1 - ((v - 1 + tip) / tip) ** 2.7) ** (1 / 2.7)
        return 0.5 * width * w
    vs = [1 - (1 - j / NV) ** 1.7 for j in range(NV + 1)]                    # rows bunch towards the tip
    sg = -1 if upper else 1
    def sheet(front):
        base = len(co)
        for v in vs:
            h = half(v)
            for i in range(NU + 1):
                a = math.sin((2 * i / NU - 1) * math.pi / 2)
                belly = math.sqrt(max(0.0, 1 - abs(a) ** 2.6)) * (1 - 0.45 * ((v - 0.5) / 0.5) ** 2) * min(1.0, ((1 - v) / 0.10)) ** 0.5
                y = -bulge * belly if front else 0.05 * belly
                co.append((a * h, y, sg * v * height)); uv.append(((cell + 0.5 + 0.5 * a * h / (0.5 * width)) / CELLS, v))
        for j in range(NV):
            for i in range(NU):
                q = base + j * (NU + 1) + i; f = (q, q + 1, q + NU + 2, q + NU + 1)
                faces.append(f if front == upper else f[::-1])
    sheet(True); sheet(False)
    me = bpy.data.meshes.new(name); me.from_pydata(co, [], faces); me.update()
    uvl = me.uv_layers.new(name="st")
    for l in me.loops: uvl.data[l.index].uv = uv[l.vertex_index]
    ob = bpy.data.objects.new(name, me); bpy.context.collection.objects.link(ob)
    import bmesh
    bm = bmesh.new(); bm.from_mesh(me)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5); bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me); bm.free()
    for p in me.polygons: p.use_smooth = True
    return ob
