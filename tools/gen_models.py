#!/usr/bin/env python3
"""Generates the custom Japanese-style platform model (mesh, materials, textures, .mdl).

Writes jpst_station/content/stations/jpst/perron/. The pedestrian-lane metadata is copied from the vanilla
era-C perron_5.mdl, so the game must be installed. Meshes use the TF3 .msh/.msh.blob format (little-endian
floats; every offset and count is in bytes; one uint32 index list per attribute and submesh).
"""
import math
import re
import struct
import sys
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import fbx_read

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "jpst_station/content/stations/jpst/perron"
GAME = Path.home() / "Library/Application Support/Steam/steamapps/common/Transport Fever 3/base/content"

LENGTH = 40.0
HALF = 2.5          # half width of the platform (same envelope as the vanilla perron_5)
TOP = 1.1           # platform surface height above the track bed
EDGE = 0.4          # bright concrete strip between the platform edge and the tactile paving
BLOCK = 0.3         # tactile paving width (JIS T 9251 guideline: about 30 cm)
EDGE_FBX = ROOT / "model/platform_edge.fbx"   # hand-made edge piece (20 m, outer lip at y=-0.6, inner side y=0)
BASE_FBX = ROOT / "model/platform_base.fbx"   # hand-made platform body (20 m x 4 m, top at z=1.1)
BASE_W = 4.0
ROOF_FBX = ROOT / "model/platform_roof.fbx"   # hand-made roof slab (20 m x 5 m, z 4.1..4.78)
SIGN_SETS = ("", "_tokyu")   # model/{sign_hang,track_sign_hang}{suffix}.fbx; same layout in every set
SIGN_FBX = ROOT / "model/sign_hang.fbx"   # hanging station-name sign, origin at the top of the rod (z -2.2..0)
PILLAR_FBX = ROOT / "model/roof_pillar.fbx"   # one pair of columns, foot at z=0 (placed on the platform floor)
PILLAR_XS = (0.0, 20.0, 40.0)   # 20 m spacing, clear of the stairwells (x 10.5-15, 25-29.5); cell ends are shared
EDGE_PIECE_L = 20.0
EDGE_PIECE_W = 0.6
FLOOR_TILE = 1.2    # floor texture repeat (m)
EDGE_TILE = 1.0     # concrete texture repeat (m)


# ---------------------------------------------------------------- textures

def write_tga(path, w, h, rows):
    """rows[y][x] = (r, g, b); 24 bit uncompressed, top-left origin."""
    path.parent.mkdir(parents=True, exist_ok=True)
    hdr = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 24, 0x20)
    data = bytearray()
    for row in rows:
        for r, g, b in row:
            data += bytes((b, g, r))
    path.write_bytes(hdr + bytes(data))


def normal_from_height(hmap, strength):
    n = len(hmap)
    rows = []
    for y in range(n):
        row = []
        for x in range(n):
            dx = hmap[y][(x + 1) % n] - hmap[y][(x - 1) % n]
            dy = hmap[(y + 1) % n][x] - hmap[(y - 1) % n][x]
            nx, ny, nz = -dx * strength, -dy * strength, 1.0
            l = math.sqrt(nx * nx + ny * ny + nz * nz)
            row.append(tuple(int(round((c / l * 0.5 + 0.5) * 255)) for c in (nx, ny, nz)))
        rows.append(row)
    return rows


def hash01(a, b):
    v = (a * 73856093) ^ (b * 19349663)
    v = (v * 2654435761) & 0xFFFFFFFF
    return ((v >> 8) & 0xFFFF) / 65535.0


def tex_floor(n=128):
    """2x2 concrete pavers, a few percent of shade variation, dark joints."""
    alb, hm, mga = [], [], []
    half = n // 2
    for y in range(n):
        ra, rh, rm = [], [], []
        for x in range(n):
            tx, ty = x % half, y % half
            joint = tx < 2 or ty < 2
            shade = 0.9 + 0.1 * hash01(x // half, y // half)
            c = int((150 if not joint else 95) * shade)
            ra.append((c, c, c - 2))
            rh.append(0.0 if joint else 1.0)
            rm.append((0, 70, 255))
        alb.append(ra)
        hm.append(rh)
        mga.append(rm)
    return alb, normal_from_height(hm, 1.5), mga


def tex_edge(n=64):
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        for x in range(n):
            c = 205 + int(12 * hash01(x, y))
            ra.append((c, c, c - 4))
            rh.append(0.0)
            rm.append((0, 60, 255))
        alb.append(ra)
        hm.append(rh)
        mga.append(rm)
    return alb, normal_from_height(hm, 1.0), mga


def tex_yellow(n=64):
    """One 30 cm x 30 cm block: u across (outer -> inner), v along the platform.
    Dotted paving over the outer 0.75 of the width plus a continuous bar on the inner side (内方線付き点状ブロック)."""
    alb, hm, mga = [], [], []
    pitch = n // 4
    for y in range(n):
        ra, rh, rm = [], [], []
        for x in range(n):
            height = 0.0
            if x < 48:
                cx, cy = (x // 16) * 16 + 8, (y // pitch) * pitch + pitch // 2
                d = math.hypot(x - cx, y - cy)
                if d < 5.5:
                    height = math.cos(d / 5.5 * math.pi / 2) ** 0.5
            elif 52 <= x <= 59:
                height = 0.8
            base = (236, 190, 20)
            c = tuple(min(255, int(v * (0.86 + 0.14 * height))) for v in base)
            ra.append(c)
            rh.append(height)
            rm.append((0, 90, 255))
        alb.append(ra)
        hm.append(rh)
        mga.append(rm)
    return alb, normal_from_height(hm, 4.0), mga


def _png_set(paths):
    from PIL import Image

    def rows(img):
        w, h = img.size
        px = img.load()
        return [[px[x, y] for x in range(w)] for y in range(h)]
    alb = Image.open(paths[0]).convert("RGB")
    nrm = Image.open(paths[1]).convert("RGB")
    rgh = Image.open(paths[2]).convert("L").resize(alb.size)
    rp = rgh.load()
    w, h = alb.size
    mga = [[(0, 255 - rp[x, y], 255) for x in range(w)] for y in range(h)]
    return rows(alb), rows(nrm), mga


def tex_edge_piece():
    """Textures from model/platform_edge_{albedo,normal,roughness}.png; plain concrete until the files exist."""
    paths = [ROOT / f"model/platform_edge_{k}.png" for k in ("albedo", "normal", "roughness")]
    return _png_set(paths) if all(q.exists() for q in paths) else tex_edge()


def tex_base_piece():
    """Same as tex_edge_piece for model/platform_base_*.png; falls back to the generic platform floor."""
    paths = [ROOT / f"model/platform_base_{k}.png" for k in ("albedo", "normal", "roughness")]
    if not all(q.exists() for q in paths):
        return tex_floor()
    return _png_set(paths)


def write_texture_set(name, tex):
    alb, nrm, mga = tex
    d = OUT / "mat/tex"
    write_tga(d / f"{name}_albedo.tga", len(alb[0]), len(alb), alb)
    write_tga(d / f"{name}_normal.tga", len(nrm[0]), len(nrm), nrm)
    write_tga(d / f"{name}_mga.tga", len(mga[0]), len(mga), mga)


MTL = """function data()
return {
	__version = "",
	order = 0,
	params = {
		light_receiver = {
			fragmentProperties = {
				{
					isLegacyMaterial = false,
					lightMask = 2,
				},
			},
		},
		map_albedo = {
			fragmentSamplers = {
				albedoTex = {
					fileName = "tex/%(n)s_albedo.tga",
					type = "TWOD",
					wrapS = "REPEAT",
					wrapT = "REPEAT",
				},
			},
		},
		map_metal_gloss_ao = {
			fragmentSamplers = {
				metalGlossAoTex = {
					fileName = "tex/%(n)s_mga.tga",
					type = "TWOD",
					wrapS = "REPEAT",
					wrapT = "REPEAT",
				},
			},
		},
		map_normal = {
			fragmentSamplers = {
				normalTex = {
					fileName = "tex/%(n)s_normal.tga",
					redGreen = true,
					type = "TWOD",
					wrapS = "REPEAT",
					wrapT = "REPEAT",
				},
			},
		},
		texcoord_scale = {
			fragmentProperties = {
				{
					texCoordScale = 1,
				},
			},
		},
	},
	type = "PHYSICAL_NRML_MAP",
}
end
"""


# ---------------------------------------------------------------- mesh

class Mesh:
    def __init__(self):
        self.pos, self.uv, self.nrm, self.tan = [], [], [], []
        self.subs = []  # list of index lists (one per submesh)

    def submesh(self):
        self.subs.append([])

    def quad(self, p, uv, normal, tangent):
        """p: 4 corners counter-clockwise seen from the normal side; uv: 4 pairs."""
        base = len(self.pos)
        for i in range(4):
            self.pos.append(p[i])
            self.uv.append(uv[i])
            self.nrm.append(normal)
            self.tan.append(tangent + (1.0,))
        self.subs[-1] += [base, base + 1, base + 2, base, base + 2, base + 3]

    def write(self, mshpath):
        blob = bytearray()
        attrs = {}
        for name, data, comp in (("position", self.pos, 3), ("uv0", self.uv, 2),
                                 ("normal", self.nrm, 3), ("tangent", self.tan, 4)):
            off = len(blob)
            for item in data:
                blob += struct.pack("<%df" % comp, *item)
            attrs[name] = (off, len(blob) - off, comp)
        sub_text = []
        for idx in self.subs:
            lists = {}
            for name in ("position", "uv0", "normal", "tangent"):
                off = len(blob)
                blob += struct.pack("<%dI" % len(idx), *idx)
                lists[name] = (off, len(idx) * 4)
            sub_text.append(lists)
        out = ["function data()", "return {", "\tsubMeshes = {"]
        for lists in sub_text:
            out.append("\t\t{\n\t\t\tindices = {")
            for name, (off, size) in sorted(lists.items()):
                out.append(f"\t\t\t\t{name} = {{ count = {size}, offset = {off}, }},")
            out.append("\t\t\t},\n\t\t},")
        out.append("\t},\n\tvertexAttr = {")
        for name, (off, size, comp) in sorted(attrs.items()):
            out.append(f"\t\t{name} = {{ count = {size}, numComp = {comp}, offset = {off}, }},")
        out.append("\t},\n}\nend\n")
        mshpath.parent.mkdir(parents=True, exist_ok=True)
        mshpath.write_text("\n".join(out))
        Path(str(mshpath) + ".blob").write_bytes(bytes(blob))


HOLE_W = 1.1        # half width of a stairwell opening
HOLE_L = 4.5        # length of a stairwell opening
HOLE_X = (10.5, 25.0)  # start of the two openings (each descends toward the cell centre, x = LENGTH / 2)
STEPS = 8
STEP_DROP = 0.13


def stair_well(m, x0, d, yc=0.0):
    """Stairwell below the floor opening starting at x0; d = +1 descends toward +x, -1 toward -x."""
    H, T = HOLE_W, TOP
    ya, yb2 = yc - H, yc + H
    sl = HOLE_L / STEPS

    def q(pts, nrm, tan):
        # mirror for d = -1: x -> 2*x0 + HOLE_L - x, reverse the winding
        if d < 0:
            pts = [(2 * x0 + HOLE_L - x, y, z) for x, y, z in pts][::-1]
            nrm = (-nrm[0], nrm[1], nrm[2])
            tan = (-tan[0], tan[1], tan[2])
        uv = [(0, 0), (1, 0), (1, 1), (0, 1)]
        m.quad(pts, uv, nrm, tan)

    bottom = T - STEPS * STEP_DROP
    for s_, ny in ((1, -1), (-1, 1)):
        y = yc + s_ * H
        pts = [(x0, y, bottom), (x0 + HOLE_L, y, bottom), (x0 + HOLE_L, y, T), (x0, y, T)]
        if ny == 1:
            pts = [pts[1], pts[0], pts[3], pts[2]]
            q(pts, (0, 1, 0), (-1, 0, 0))
        else:
            q(pts, (0, -1, 0), (1, 0, 0))
    q([(x0 + HOLE_L, ya, bottom), (x0 + HOLE_L, ya, T), (x0 + HOLE_L, yb2, T), (x0 + HOLE_L, yb2, bottom)],
      (-1, 0, 0), (0, 1, 0))
    for i in range(STEPS):
        xa, xb = x0 + i * sl, x0 + (i + 1) * sl
        z = T - (i + 1) * STEP_DROP
        q([(xa, ya, z), (xb, ya, z), (xb, yb2, z), (xa, yb2, z)], (0, 0, 1), (1, 0, 0))
        q([(xa, ya, z), (xa, ya, z + STEP_DROP), (xa, yb2, z + STEP_DROP), (xa, yb2, z)], (-1, 0, 0), (0, 1, 0))


# Which platform edges face a track: (mesh +y, mesh -y). The edge without a track gets no concrete strip
# and no tactile paving. Models for the other combinations carry a suffix.
SIDE_SUFFIX = {(True, True): "", (True, False): "_p", (False, True): "_m", (False, False): "_n"}



# ---------------------------------------------------------------- imported edge piece

def load_edge_piece(path=EDGE_FBX):
    """Triangles ((pos, uv) x3) of an FBX piece, or None when the file is missing."""
    if not path.exists():
        return None
    g = fbx_read.geometries(str(path))[0]
    uvs, uvidx = g["uvl"]
    tris, k = [], 0
    for poly in g["polys"]:
        corners = []
        for vi in poly:
            u = uvidx[k] if uvidx else k
            corners.append((g["pos"][vi], (uvs[2 * u], uvs[2 * u + 1])))
            k += 1
        for i in range(1, len(corners) - 1):
            tris.append((corners[0], corners[i], corners[i + 1]))
    return tris


def add_edge_piece(m, tris, cx, side, H):
    """Adds one copy of the edge piece centred at x=cx on the +y (side=1) or -y (side=-1) platform edge."""
    add_piece(m, tris, cx, lambda y: (H - EDGE_PIECE_W - y) if side == 1 else (-H + EDGE_PIECE_W + y), side == 1)


def _clip(poly, axis, val, keep_low):
    """Sutherland-Hodgman clip of a polygon [(pos, uv)] to pos[axis] <= val (keep_low) or >= val."""
    def inside(v):
        return v[0][axis] <= val if keep_low else v[0][axis] >= val
    out = []
    for i, cur in enumerate(poly):
        prv = poly[i - 1]
        if inside(cur) != inside(prv):
            t = (val - prv[0][axis]) / (cur[0][axis] - prv[0][axis])
            out.append((tuple(prv[0][k] + t * (cur[0][k] - prv[0][k]) for k in range(3)),
                        tuple(prv[1][k] + t * (cur[1][k] - prv[1][k]) for k in range(2))))
        if inside(cur):
            out.append(cur)
    return out


def _minus_rect(poly, rect):
    """Pieces of a convex polygon outside rect = (xa, xb, ya, yb)."""
    xa, xb, ya, yb = rect
    pieces = []
    rest = poly
    for axis, val, low in ((0, xa, True), (0, xb, False), (1, ya, True), (1, yb, False)):
        if len(rest) < 3:
            break
        out = _clip(rest, axis, val, low)
        if len(out) >= 3:
            pieces.append(out)
        rest = _clip(rest, axis, val, not low)
    return pieces


def add_piece(m, tris, cx, ymap, flip, holes=()):
    """Adds a piece shifted to x=cx with its y coordinates remapped by ymap (flip when ymap mirrors).
    holes: rectangles (xa, xb, ya, yb) in final coordinates that are cut out of the piece."""
    polys = []
    for tri in tris:
        pts = []
        for (x, y, z), uv in tri:
            pts.append(((x + cx, ymap(y), z), uv))
        if flip:
            pts = [pts[0], pts[2], pts[1]]  # mirroring flips the winding
        cur = [pts]
        for r in holes:
            cur = [q for poly in cur for q in _minus_rect(poly, r)]
        polys += cur
    for poly in polys:
      for i in range(1, len(poly) - 1):
        pts = [poly[0], poly[i], poly[i + 1]]
        (a, ua), (b, ub), (c, uc) = pts
        e1 = [b[i] - a[i] for i in range(3)]
        e2 = [c[i] - a[i] for i in range(3)]
        n = (e1[1] * e2[2] - e1[2] * e2[1], e1[2] * e2[0] - e1[0] * e2[2], e1[0] * e2[1] - e1[1] * e2[0])
        nl = math.sqrt(sum(v * v for v in n))
        if nl < 1e-12:
            continue
        n = tuple(v / nl for v in n)
        du1, dv1 = ub[0] - ua[0], ub[1] - ua[1]
        du2, dv2 = uc[0] - ua[0], uc[1] - ua[1]
        det = du1 * dv2 - du2 * dv1
        if abs(det) < 1e-12:
            t = (1.0, 0.0, 0.0)
        else:
            t = tuple((e1[i] * dv2 - e2[i] * dv1) / det for i in range(3))
            tl = math.sqrt(sum(v * v for v in t)) or 1.0
            t = tuple(v / tl for v in t)
        base = len(m.pos)
        for (pos, uv) in pts:
            m.pos.append(pos)
            m.uv.append(uv)
            m.nrm.append(n)
            m.tan.append(t + (1.0,))
        m.subs[-1] += [base, base + 1, base + 2]


def build_roof_mesh():
    """Two copies of the hand-made roof piece (single submesh)."""
    tris = load_edge_piece(ROOF_FBX)
    m = Mesh()
    m.submesh()
    for cx in (EDGE_PIECE_L / 2, LENGTH - EDGE_PIECE_L / 2):
        add_piece(m, tris, cx, lambda y: y, False)
    pillar = load_edge_piece(PILLAR_FBX)
    if pillar:
        lifted = [tuple(((x, y, z + TOP), uv) for (x, y, z), uv in tri) for tri in pillar]
        for cx in PILLAR_XS:
            add_piece(m, lifted, cx, lambda y: y, False)
    return m


def build_sign_mesh(fbx=None):
    fbx = fbx or SIGN_FBX
    m = Mesh()
    m.submesh()
    # the hand-made rod (1.6 m) is shortened to 0.5 m so the board hangs at a usable height
    short = [tuple(((x, y, z * 0.3125 if z > -1.61 else z + 1.1), uv) for (x, y, z), uv in tri)
             for tri in load_edge_piece(fbx)]
    add_piece(m, short, LENGTH / 2, lambda y: y, False)
    return m


def tex_sign(prefix="sign_hang"):
    paths = [ROOT / f"model/{prefix}_{k}.png" for k in ("albedo", "normal", "roughness")]
    return _png_set(paths)


def build_sign_mdl(name="jpst_sign_hang", half=0.9, labels=None):
    mdl = _sign_mdl_template()
    mdl = mdl.replace("jpst_sign_hang", name).replace("name = \"sign_hang\"", f'name = "{name[5:]}"')
    if half != 0.9:
        mdl = mdl.replace("bbMax = { 20.9,", f"bbMax = {{ {20 + half:g},").replace("bbMin = { 19.1,", f"bbMin = {{ {20 - half:g},")
        mdl = mdl.replace("halfExtents = { 0.9,", f"halfExtents = {{ {half:g},")
    if labels is not None:
        a = mdl.index("\t\t\t\tlabels = {")
        b = mdl.index("\t\tversion = 2")
        mdl = mdl[:a] + labels + "\t\t\t},\n\t\t},\n" + mdl[b:]
    return mdl


def track_sign_labels(half=0.3):
    # CUSTOM labels filled from cargoStation.labelText: {-y face, +y face}
    def lab(tr):
        return ("\t\t\t\t\t{\n\t\t\t\t\t\talignment = \"CENTER\",\n\t\t\t\t\t\talphaMode = \"BLEND\",\n"
                "\t\t\t\t\t\tchildId = \"RootNode\",\n\t\t\t\t\t\tcolor = { 0.05, 0.05, 0.05, },\n"
                "\t\t\t\t\t\tsize = { 0.4, 0.4, },\n"
                f"\t\t\t\t\t\ttransf = {{ {tr}, }},\n"
                "\t\t\t\t\t\ttype = \"CUSTOM\",\n\t\t\t\t\t\tverticalAlignment = \"CENTER\",\n\t\t\t\t\t},\n")
    return ("\t\t\t\tlabels = {\n"
            + lab(f"1, 0, 0, 0, 0, 0, 1, 0, 0, -1, 0, 0, {20 - 0.2:g}, -0.045, -1, 1")
            + lab(f"-1, 0, 0, 0, 0, 0, 1, 0, 0, 1, 0, 0, {20 + 0.2:g}, 0.045, -1, 1")
            + "\t\t\t\t},\n")


def _sign_mdl_template():
    return """-- Generated by tools/gen_models.py; do not edit by hand.
function data()
return {
\t\tboundingInfo = {
\t\t\tbbMax = { 20.9, 0.04, 0, },
\t\t\tbbMin = { 19.1, -0.04, -1.1, },
\t\t},
\t\tcollider = {
\t\t\tparams = {
\t\t\t\thalfExtents = { 0.9, 0.04, 0.55, },
\t\t\t},
\t\t\ttransf = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 20, 0, -0.55, 1, },
\t\t\ttype = "BOX",
\t\t},
\t\tlods = {
\t\t\t{
\t\t\t\tnode = {
\t\t\t\t\tchildren = {
\t\t\t\t\t\t{
\t\t\t\t\t\t\tmaterials = { "mat/jpst_sign_hang.mtl", },
\t\t\t\t\t\t\tmesh = "msh/jpst_sign_hang_lod0.msh",
\t\t\t\t\t\t\tname = "sign_hang",
\t\t\t\t\t\t\ttransf = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, },
\t\t\t\t\t\t},
\t\t\t\t\t},
\t\t\t\t\tname = "RootNode",
\t\t\t\t\ttransf = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, },
\t\t\t\t},
\t\t\t\tvisibleFrom = 0,
\t\t\t\tvisibleTo = 3000,
\t\t\t},
\t\t},
\t\tmetadata = {
\t\t\tlabelList = {
\t\t\t\tlabels = {
\t\t\t\t\t{
\t\t\t\t\t\talphaMode = "BLEND",
\t\t\t\t\t\tchildId = "RootNode",
\t\t\t\t\t\tcolor = { 0.05, 0.05, 0.05, },
\t\t\t\t\t\tsize = { 1.1, 0.26, },
\t\t\t\t\t\ttransf = { 1, 0, 0, 0, 0, 0, 1, 0, 0, -1, 0, 0, 19.45, -0.045, -0.93, 1, },
\t\t\t\t\t\ttype = "STATION_NAME",
\t\t\t\t\t},
\t\t\t\t\t{
\t\t\t\t\t\talphaMode = "BLEND",
\t\t\t\t\t\tchildId = "RootNode",
\t\t\t\t\t\tcolor = { 0.05, 0.05, 0.05, },
\t\t\t\t\t\tsize = { 1.1, 0.26, },
\t\t\t\t\t\ttransf = { -1, 0, 0, 0, 0, 0, 1, 0, 0, 1, 0, 0, 20.55, 0.045, -0.93, 1, },
\t\t\t\t\t\ttype = "STATION_NAME",
\t\t\t\t\t},
\t\t\t\t},
\t\t\t},
\t\t},
\t\tversion = 2,
\t}
end
"""


def tex_roof():
    paths = [ROOT / f"model/roof_{k}.png" for k in ("albedo", "normal", "roughness")]
    return _png_set(paths) if all(q.exists() for q in paths) else tex_floor()


def build_platform_mesh(stairs=False, half=HALF, yc=0.0, sides=(True, True)):
    m = Mesh()
    L, H, T = LENGTH, half, TOP
    ye = H - EDGE            # inner limit of the bright concrete strip
    yb = ye - BLOCK          # inner limit of the tactile paving
    edge_tris = load_edge_piece()
    if edge_tris:
        top = H - EDGE_PIECE_W if sides[0] else H
        bot = -(H - EDGE_PIECE_W) if sides[1] else -H
    else:
        top = yb if sides[0] else H
        bot = -yb if sides[1] else -H

    base_tris = load_edge_piece(BASE_FBX) if edge_tris else None
    # 0: floor
    m.submesh()

    def floor(xa, xb, ya, yb_):
        m.quad([(xa, ya, T), (xb, ya, T), (xb, yb_, T), (xa, yb_, T)],
               [(xa / FLOOR_TILE, ya / FLOOR_TILE), (xb / FLOOR_TILE, ya / FLOOR_TILE),
                (xb / FLOOR_TILE, yb_ / FLOOR_TILE), (xa / FLOOR_TILE, yb_ / FLOOR_TILE)], (0, 0, 1), (1, 0, 0))
    if base_tris:
        m.quad([(0, 0, 0), (0.1, 0, 0), (0.1, 0.1, 0), (0, 0.1, 0)], [(0, 0)] * 4, (0, 0, 1), (1, 0, 0))
    elif stairs:
        cur = 0.0
        for hx in HOLE_X:
            floor(cur, hx, bot, top)
            floor(hx, hx + HOLE_L, yc + HOLE_W, top)
            floor(hx, hx + HOLE_L, bot, yc - HOLE_W)
            cur = hx + HOLE_L
        floor(cur, L, bot, top)
    else:
        floor(0, L, bot, top)
    # 1: bright concrete strips on both edges + both side walls
    m.submesh()
    for s in (1, -1):
        if not sides[0 if s == 1 else 1] or edge_tris:
            continue
        y0, y1 = (ye, H) if s == 1 else (-H, -ye)
        m.quad([(0, y0, T), (L, y0, T), (L, y1, T), (0, y1, T)],
               [(0, y0 / EDGE_TILE), (L / EDGE_TILE, y0 / EDGE_TILE),
                (L / EDGE_TILE, y1 / EDGE_TILE), (0, y1 / EDGE_TILE)], (0, 0, 1), (1, 0, 0))
    if not (edge_tris and sides[0]):
        m.quad([(L, H, 0), (0, H, 0), (0, H, T), (L, H, T)],
               [(0, 0), (L / EDGE_TILE, 0), (L / EDGE_TILE, T / EDGE_TILE), (0, T / EDGE_TILE)], (0, 1, 0), (-1, 0, 0))
    if not (edge_tris and sides[1]):
        m.quad([(0, -H, 0), (L, -H, 0), (L, -H, T), (0, -H, T)],
               [(0, 0), (L / EDGE_TILE, 0), (L / EDGE_TILE, T / EDGE_TILE), (0, T / EDGE_TILE)], (0, -1, 0), (1, 0, 0))
    if edge_tris and all(sides):
        m.quad([(0, 0, 0), (0.1, 0, 0), (0.1, 0.1, 0), (0, 0.1, 0)], [(0, 0)] * 4, (0, 0, 1), (1, 0, 0))
    # 2: tactile paving; u runs from the outer edge to the platform inside, v along x
    m.submesh()
    n = L / BLOCK
    if edge_tris:
        sides_t = (False, False)
    else:
        sides_t = sides
    if sides_t[0]:
        m.quad([(0, yb, T), (L, yb, T), (L, ye, T), (0, ye, T)],
               [(1, 0), (1, n), (0, n), (0, 0)], (0, 0, 1), (0, -1, 0))
    if sides_t[1]:
        m.quad([(0, -ye, T), (L, -ye, T), (L, -yb, T), (0, -yb, T)],
               [(0, 0), (0, n), (1, n), (1, 0)], (0, 0, 1), (0, 1, 0))
    if not any(sides_t):
        # keep the submesh non-empty; the quad is buried inside the platform
        m.quad([(0, 0, 0), (0.1, 0, 0), (0.1, 0.1, 0), (0, 0.1, 0)], [(0, 0)] * 4, (0, 0, 1), (1, 0, 0))
    if edge_tris:
        # 3: the hand-made edge piece (outer lip, bright strip and tactile paving), two 20 m copies per side
        m.submesh()
        for side in (1, -1):
            if sides[0 if side == 1 else 1]:
                for cx in (EDGE_PIECE_L / 2, L - EDGE_PIECE_L / 2):
                    add_edge_piece(m, edge_tris, cx, side, H)
        if not m.subs[-1]:
            m.quad([(0, 0, 0), (0.1, 0, 0), (0.1, 0.1, 0), (0, 0.1, 0)], [(0, 0)] * 4, (0, 0, 1), (1, 0, 0))
    if edge_tris and BASE_FBX.exists():
        # 4: the hand-made body, squeezed in y to fill the space between the edge pieces (stairwell openings are cut out)
        m.submesh()
        k, mid = (top - bot) / BASE_W, (top + bot) / 2
        holes = [(hx, hx + HOLE_L, yc - HOLE_W, yc + HOLE_W) for hx in HOLE_X] if stairs else []
        for cx in (EDGE_PIECE_L / 2, L - EDGE_PIECE_L / 2):
            if base_tris:
                add_piece(m, base_tris, cx, lambda y: mid + y * k, False, holes)
        if not base_tris:
            m.quad([(0, 0, 0), (0.1, 0, 0), (0.1, 0.1, 0), (0, 0.1, 0)], [(0, 0)] * 4, (0, 0, 1), (1, 0, 0))
    return m


RAIL_H = 0.95       # handrail height above the floor
WALL_H = 0.4        # solid kerb under the handrail (also makes the module easy to pick)
WALL_T = 0.12


def box(m, x0, x1, y0, y1, z0, z1):
    for pts, nrm, tan in (
            ([(x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)], (0, 0, 1), (1, 0, 0)),
            ([(x0, y0, z0), (x1, y0, z0), (x1, y0, z1), (x0, y0, z1)], (0, -1, 0), (1, 0, 0)),
            ([(x1, y1, z0), (x0, y1, z0), (x0, y1, z1), (x1, y1, z1)], (0, 1, 0), (-1, 0, 0)),
            ([(x1, y0, z0), (x1, y1, z0), (x1, y1, z1), (x1, y0, z1)], (1, 0, 0), (0, 1, 0)),
            ([(x0, y1, z0), (x0, y0, z0), (x0, y0, z1), (x0, y1, z1)], (-1, 0, 0), (0, -1, 0))):
        m.quad(pts, [(0, 0), (1, 0), (1, 1), (0, 1)], nrm, tan)


def railing(m, x0, d):
    """Kerb, posts and handrails around the two long sides and the far end of a stairwell."""
    T = TOP
    xa, xb = x0, x0 + HOLE_L
    far = xb if d > 0 else xa
    ex = (far, far + WALL_T) if d > 0 else (far - WALL_T, far)
    for s_ in (1, -1):
        ya, yb = (HOLE_W, HOLE_W + WALL_T) if s_ > 0 else (-HOLE_W - WALL_T, -HOLE_W)
        box(m, xa, xb + (WALL_T if d > 0 else 0), ya, yb, T, T + WALL_H)
        box(m, xa - (0 if d > 0 else WALL_T), xb, ya, yb, T, T + WALL_H)
        box(m, xa, xb, ya + 0.03, yb - 0.03, T + RAIL_H - 0.05, T + RAIL_H)
        for i in range(4):
            px = xa + 0.06 + i * (HOLE_L - 0.12) / 3
            box(m, px - 0.03, px + 0.03, ya + 0.03, yb - 0.03, T + WALL_H, T + RAIL_H)
    box(m, ex[0], ex[1], -HOLE_W, HOLE_W, T, T + WALL_H)
    box(m, far - 0.03 if d > 0 else far - 0.03, far + 0.03, -HOLE_W, HOLE_W, T + RAIL_H - 0.05, T + RAIL_H)


def build_stairwell_mesh():
    m = Mesh()
    m.submesh()
    stair_well(m, HOLE_X[0], 1)
    stair_well(m, HOLE_X[1], -1)
    m.submesh()
    railing(m, HOLE_X[0], 1)
    railing(m, HOLE_X[1], -1)
    return m


def build_stairwell_mdl(mat):
    """Walls and steps of both stairwells; a collider slightly above the floor lets the player pick the module."""
    x0, x1 = HOLE_X[0], HOLE_X[1] + HOLE_L
    hx, hy, hz = (x1 - x0) / 2, HOLE_W, RAIL_H / 2
    cz = TOP + hz
    return f"""-- Generated by tools/gen_models.py; do not edit by hand.
function data()
return {{
\t\tboundingInfo = {{
\t\t\tbbMax = {{ {x1}, {HOLE_W}, {TOP + RAIL_H}, }},
\t\t\tbbMin = {{ {x0}, {-HOLE_W}, {TOP - STEPS * STEP_DROP}, }},
\t\t}},
\t\tcollider = {{
\t\t\tparams = {{
\t\t\t\thalfExtents = {{ {hx}, {hy}, {hz}, }},
\t\t\t}},
\t\t\ttransf = {{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, {(x0 + x1) / 2}, 0, {cz}, 1, }},
\t\t\ttype = "BOX",
\t\t}},
\t\tlods = {{
\t\t\t{{
\t\t\t\tnode = {{
\t\t\t\t\tchildren = {{
\t\t\t\t\t\t{{
\t\t\t\t\t\t\tmaterials = {{ "mat/{mat}.mtl", "mat/{mat}.mtl", }},
\t\t\t\t\t\t\tmesh = "msh/jpst_stairwell_lod0.msh",
\t\t\t\t\t\t\tname = "stairwell",
\t\t\t\t\t\t\ttransf = {{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, }},
\t\t\t\t\t\t}},
\t\t\t\t\t}},
\t\t\t\t\tname = "RootNode",
\t\t\t\t\ttransf = {{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, }},
\t\t\t\t}},
\t\t\t\tvisibleFrom = 0,
\t\t\t\tvisibleTo = 3000,
\t\t\t}},
\t\t}},
\t\tmetadata = {{ }},
\t\tversion = 2,
\t}}
end
"""


def vanilla_mdl(name="perron_5"):
    with zipfile.ZipFile(GAME / "stations/rail.zip") as z:
        return z.read(f"rail/era_c/{name}.mdl").decode()


def build_mdl(vanilla, mtls, mesh="jpst_perron_5_lod0", name="perron_5"):
    head = vanilla[:vanilla.index("\t\tlods = {")]
    tail = vanilla[vanilla.index("\t\tmetadata = {"):]
    mats = ", ".join(f'"mat/{m}.mtl"' for m in mtls)
    lod = f"""\t\tlods = {{
\t\t\t{{
\t\t\t\tnode = {{
\t\t\t\t\tchildren = {{
\t\t\t\t\t\t{{
\t\t\t\t\t\t\tmaterials = {{ {mats}, }},
\t\t\t\t\t\t\tmesh = "msh/{mesh}.msh",
\t\t\t\t\t\t\tname = "{name}",
\t\t\t\t\t\t\ttransf = {{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, }},
\t\t\t\t\t\t}},
\t\t\t\t\t}},
\t\t\t\t\tname = "RootNode",
\t\t\t\t\ttransf = {{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, }},
\t\t\t\t}},
\t\t\t\tvisibleFrom = 0,
\t\t\t\tvisibleTo = 3000,
\t\t\t}},
\t\t}},
"""
    return "-- Generated by tools/gen_models.py; do not edit by hand.\n" + head + lod + tail


DECK_THICK = 0.8    # concourse / deck slab thickness


def tex_concourse(n=64):
    """Plain light-grey floor with soft speckle (the slab is stretched, so no joints)."""
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        for x in range(n):
            c = 178 + int(14 * hash01(x, y)) + int(6 * hash01(x // 4, y // 4))
            ra.append((c, c, c - 3))
            rh.append(0.0)
            rm.append((0, 55, 255))
        alb.append(ra)
        hm.append(rh)
        mga.append(rm)
    return alb, normal_from_height(hm, 1.0), mga


def build_deck_mesh():
    """6 x 4 m slab (X 0..6, Y 0..4, top at z=0); stretched by the scripts like the vanilla deck piece."""
    m = Mesh()
    m.submesh()
    m.quad([(0, 0, 0), (6, 0, 0), (6, 4, 0), (0, 4, 0)], [(0, 0), (2, 0), (2, 1.5), (0, 1.5)], (0, 0, 1), (1, 0, 0))
    m.submesh()
    z0 = -DECK_THICK
    for pts, nrm, tan in (
            ([(0, 0, z0), (0, 4, z0), (6, 4, z0), (6, 0, z0)], (0, 0, -1), (0, 1, 0)),
            ([(0, 0, z0), (6, 0, z0), (6, 0, 0), (0, 0, 0)], (0, -1, 0), (1, 0, 0)),
            ([(6, 4, z0), (0, 4, z0), (0, 4, 0), (6, 4, 0)], (0, 1, 0), (-1, 0, 0)),
            ([(6, 0, z0), (6, 4, z0), (6, 4, 0), (6, 0, 0)], (1, 0, 0), (0, 1, 0)),
            ([(0, 4, z0), (0, 0, z0), (0, 0, 0), (0, 4, 0)], (-1, 0, 0), (0, -1, 0))):
        m.quad(pts, [(0, 0), (1, 0), (1, 0.3), (0, 0.3)], nrm, tan)
    return m


def build_deck_mdl():
    t = DECK_THICK
    return f"""-- Generated by tools/gen_models.py; do not edit by hand.
function data()
return {{
\t\tboundingInfo = {{
\t\t\tbbMax = {{ 6, 4, 0, }},
\t\t\tbbMin = {{ 0, 0, {-t}, }},
\t\t}},
\t\tcollider = {{
\t\t\tparams = {{
\t\t\t\thalfExtents = {{ 3, 2, {t / 2}, }},
\t\t\t}},
\t\t\ttransf = {{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 3, 2, {-t / 2}, 1, }},
\t\t\ttype = "BOX",
\t\t}},
\t\tlods = {{
\t\t\t{{
\t\t\t\tnode = {{
\t\t\t\t\tchildren = {{
\t\t\t\t\t\t{{
\t\t\t\t\t\t\tmaterials = {{ "mat/jpst_concourse_floor.mtl", "mat/jpst_platform_edge.mtl", }},
\t\t\t\t\t\t\tmesh = "msh/jpst_deck_lod0.msh",
\t\t\t\t\t\t\tname = "deck",
\t\t\t\t\t\t\ttransf = {{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, }},
\t\t\t\t\t\t}},
\t\t\t\t\t}},
\t\t\t\t\tname = "RootNode",
\t\t\t\t\ttransf = {{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, }},
\t\t\t\t}},
\t\t\t\tvisibleFrom = 0,
\t\t\t\tvisibleTo = 3000,
\t\t\t}},
\t\t}},
\t\tmetadata = {{ }},
\t\tversion = 2,
\t}}
end
"""


def build_gate_mesh():
    """Ticket gate line across a 3 m walkway (X -1.5..1.5, passes along Y): two machines, a 1.1 m
    wide passage between them and a fence on each outer side."""
    m = Mesh()
    m.submesh()
    for cx in (-0.75, 0.75):
        box(m, cx - 0.2, cx + 0.2, -0.6, 0.6, 0.0, 0.95)
    for x0, x1 in ((-1.5, -0.95), (0.95, 1.5)):
        box(m, x0, x1, -0.03, 0.03, 0.0, 1.0)
    m.submesh()
    for cx in (-0.75, 0.75):
        box(m, cx - 0.2, cx + 0.2, -0.6, 0.6, 0.95, 1.0)
    return m


def build_gate_mdl():
    return f"""-- Generated by tools/gen_models.py; do not edit by hand.
function data()
return {{
\t\tboundingInfo = {{
\t\t\tbbMax = {{ 1.5, 0.6, 1.0, }},
\t\t\tbbMin = {{ -1.5, -0.6, 0, }},
\t\t}},
\t\tcollider = {{
\t\t\tparams = {{
\t\t\t\thalfExtents = {{ 1.5, 0.6, 0.5, }},
\t\t\t}},
\t\t\ttransf = {{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0.5, 1, }},
\t\t\ttype = "BOX",
\t\t}},
\t\tlods = {{
\t\t\t{{
\t\t\t\tnode = {{
\t\t\t\t\tchildren = {{
\t\t\t\t\t\t{{
\t\t\t\t\t\t\tmaterials = {{ "mat/jpst_platform_edge.mtl", "mat/jpst_platform_tactile.mtl", }},
\t\t\t\t\t\t\tmesh = "msh/jpst_gate_lod0.msh",
\t\t\t\t\t\t\tname = "gate",
\t\t\t\t\t\t\ttransf = {{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, }},
\t\t\t\t\t\t}},
\t\t\t\t\t}},
\t\t\t\t\tname = "RootNode",
\t\t\t\t\ttransf = {{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, }},
\t\t\t\t}},
\t\t\t\tvisibleFrom = 0,
\t\t\t\tvisibleTo = 3000,
\t\t\t}},
\t\t}},
\t\tmetadata = {{ }},
\t\tversion = 2,
\t}}
end
"""


DOOR_Y = 0.1        # inset of the door line from the platform edge
DOOR_H = 1.5        # door height above the platform surface
DOOR_PERIOD = 4.0   # one panel (2.8 m) plus one opening (1.2 m)


def tex_pdoor(n=32):
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        for x in range(n):
            c = 52 + int(8 * hash01(x, y))
            ra.append((c, c + 6, c + 14))
            rh.append(0.0)
            rm.append((140, 200, 255))
        alb.append(ra)
        hm.append(rh)
        mga.append(rm)
    return alb, normal_from_height(hm, 0.5), mga


def build_pdoor_mesh(half, sides=(True, True)):
    """Platform screen doors along both edges: glass panels with a 1.2 m opening every 4 m, white posts and top rail."""
    m = Mesh()
    m.submesh()  # panels
    z0, z1 = TOP + 0.15, TOP + DOOR_H - 0.12
    for sgn in [x for x, on in zip((1, -1), sides) if on]:
        ya, yb = sorted((sgn * (half - DOOR_Y), sgn * (half - DOOR_Y - 0.06)))
        for i in range(int(LENGTH / DOOR_PERIOD)):
            x0 = i * DOOR_PERIOD + 0.7
            box(m, x0 + 0.1, x0 + 2.7, ya, yb, z0, z1)
    m.submesh()  # frame
    for sgn in [x for x, on in zip((1, -1), sides) if on]:
        ya, yb = sorted((sgn * (half - DOOR_Y + 0.02), sgn * (half - DOOR_Y - 0.1)))
        for i in range(int(LENGTH / DOOR_PERIOD)):
            x0 = i * DOOR_PERIOD + 0.7
            box(m, x0, x0 + 0.1, ya, yb, TOP, TOP + DOOR_H)
            box(m, x0 + 2.7, x0 + 2.8, ya, yb, TOP, TOP + DOOR_H)
            box(m, x0 + 0.1, x0 + 2.7, ya, yb, TOP + DOOR_H - 0.12, TOP + DOOR_H)
            box(m, x0 + 0.1, x0 + 2.7, ya, yb, TOP, TOP + 0.15)
    return m


def build_pdoor_mdl(name, half, sides=(True, True)):
    cy = (half - DOOR_Y - 0.05) * (1 if sides[0] or not sides[1] else -1)
    return f"""-- Generated by tools/gen_models.py; do not edit by hand.
function data()
return {{
\t\tboundingInfo = {{
\t\t\tbbMax = {{ {LENGTH}, {half}, {TOP + DOOR_H}, }},
\t\t\tbbMin = {{ 0, {-half}, {TOP}, }},
\t\t}},
\t\tcollider = {{
\t\t\tparams = {{
\t\t\t\thalfExtents = {{ {LENGTH / 2}, 0.25, {DOOR_H / 2}, }},
\t\t\t}},
\t\t\ttransf = {{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, {LENGTH / 2}, {cy}, {TOP + DOOR_H / 2}, 1, }},
\t\t\ttype = "BOX",
\t\t}},
\t\tlods = {{
\t\t\t{{
\t\t\t\tnode = {{
\t\t\t\t\tchildren = {{
\t\t\t\t\t\t{{
\t\t\t\t\t\t\tmaterials = {{ "mat/jpst_pdoor.mtl", "mat/jpst_platform_edge.mtl", }},
\t\t\t\t\t\t\tmesh = "msh/{name}_lod0.msh",
\t\t\t\t\t\t\tname = "pdoor",
\t\t\t\t\t\t\ttransf = {{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, }},
\t\t\t\t\t\t}},
\t\t\t\t\t}},
\t\t\t\t\tname = "RootNode",
\t\t\t\t\ttransf = {{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, }},
\t\t\t\t}},
\t\t\t\tvisibleFrom = 0,
\t\t\t\tvisibleTo = 3000,
\t\t\t}},
\t\t}},
\t\tmetadata = {{ }},
\t\tversion = 2,
\t}}
end
"""


def tex_concourse_frame(n=32):
    """Dark anodized aluminium / steel mullion & signboard trim."""
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        for x in range(n):
            c = 54 + int(6 * hash01(x, y))
            ra.append((c, c + 3, c + 7))
            rh.append(0.0)
            rm.append((190, 145, 255))
        alb.append(ra); hm.append(rh); mga.append(rm)
    return alb, normal_from_height(hm, 1.0), mga


def tex_concourse_glass(n=32):
    """Modern blue-slate reflective architectural glass."""
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        grad = int(18 * (y / max(1, n - 1)))
        for x in range(n):
            j = int(4 * hash01(x, y))
            ra.append((68 + grad + j, 102 + grad + j, 128 + grad + j))
            rh.append(0.0)
            rm.append((140, 230, 255))
        alb.append(ra); hm.append(rh); mga.append(rm)
    return alb, normal_from_height(hm, 1.0), mga


def tex_concourse_shop_body(n=64):
    """Warm architectural off-white / light stone facade for Ekinaka shop units."""
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        for x in range(n):
            seam = (y % 16 == 0)
            c = (206 if seam else 226) + int(6 * hash01(x, y))
            ra.append((c, c - 4, c - 12))
            rh.append(-0.2 if seam else 0.0)
            rm.append((0, 75, 255))
        alb.append(ra); hm.append(rh); mga.append(rm)
    return alb, normal_from_height(hm, 1.0), mga


def tex_concourse_shop_window(n=64):
    """Warm-lit storefront display window (cream/amber interior glow)."""
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        # brighter warm light near top/middle, slightly deeper near floor
        v = y / max(1, n - 1)
        r = int(218 + 32 * v)
        g = int(198 + 34 * v)
        b = int(152 + 30 * v)
        for x in range(n):
            j = int(5 * hash01(x, y))
            ra.append((min(255, r + j), min(255, g + j), min(255, b + j)))
            rh.append(0.0)
            rm.append((30, 220, 255))
        alb.append(ra); hm.append(rh); mga.append(rm)
    return alb, normal_from_height(hm, 1.0), mga


def _add_box_mesh(m, x0, x1, y0, y1, z0, z1):
    """Axis-aligned closed box added to current submesh of Mesh `m`."""
    uv = [(0, 0), (1, 0), (1, 1), (0, 1)]
    m.quad([(x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)], uv, (0, 0, 1), (1, 0, 0))
    m.quad([(x0, y1, z0), (x1, y1, z0), (x1, y0, z0), (x0, y0, z0)], uv, (0, 0, -1), (1, 0, 0))
    m.quad([(x0, y0, z0), (x1, y0, z0), (x1, y0, z1), (x0, y0, z1)], uv, (0, -1, 0), (1, 0, 0))
    m.quad([(x1, y1, z0), (x0, y1, z0), (x0, y1, z1), (x1, y1, z1)], uv, (0, 1, 0), (-1, 0, 0))
    m.quad([(x1, y0, z0), (x1, y1, z0), (x1, y1, z1), (x1, y0, z1)], uv, (1, 0, 0), (0, 1, 0))
    m.quad([(x0, y1, z0), (x0, y0, z0), (x0, y0, z1), (x0, y1, z1)], uv, (-1, 0, 0), (0, -1, 0))


def build_concourse_wall_mesh():
    """Unit glass curtain wall: X 0..1 (span), Y -0.12..0.12 (thickness), Z 0..1 (height)."""
    m = Mesh()
    # submesh 0: dark aluminium frame + waist wall + mullions + transom + top lintel
    m.submesh()
    _add_box_mesh(m, 0.0, 1.0, -0.12, 0.12, 0.0, 0.22)   # waist wall (腰壁 ~1 m)
    _add_box_mesh(m, 0.0, 1.0, -0.12, 0.12, 0.90, 1.0)   # top lintel
    _add_box_mesh(m, 0.0, 1.0, -0.09, 0.09, 0.66, 0.70)  # horizontal transom
    for x0, x1 in ((0.0, 0.035), (0.485, 0.515), (0.965, 1.0)):
        _add_box_mesh(m, x0, x1, -0.10, 0.10, 0.22, 0.90)
    # submesh 1: reflective glass pane
    m.submesh()
    _add_box_mesh(m, 0.03, 0.97, -0.03, 0.03, 0.22, 0.90)
    return m


def build_concourse_shop_mesh():
    """Unit Ekinaka commercial shop module: X 0..1 (span), Y 0..1 (depth), Z 0..1 (height)."""
    m = Mesh()
    # submesh 0: warm stone body (baseboard, upper soffit, side walls, ceiling)
    m.submesh()
    _add_box_mesh(m, 0.0, 1.0, 0.0, 1.0, 0.0, 0.08)      # baseboard
    _add_box_mesh(m, 0.0, 1.0, 0.0, 1.0, 0.94, 1.0)      # top cornice
    _add_box_mesh(m, 0.0, 0.05, 0.0, 1.0, 0.08, 0.94)    # left pilaster
    _add_box_mesh(m, 0.95, 1.0, 0.0, 1.0, 0.08, 0.94)    # right pilaster
    _add_box_mesh(m, 0.05, 0.95, 0.08, 0.92, 0.08, 0.74) # inner core
    # submesh 1: dark signboard band & storefront mullions
    m.submesh()
    _add_box_mesh(m, 0.0, 1.0, -0.02, 1.02, 0.74, 0.94)  # signboard fascia (看板帯)
    for xm in (0.33, 0.67):
        _add_box_mesh(m, xm - 0.015, xm + 0.015, 0.0, 1.0, 0.08, 0.74)
    # submesh 2: warm-lit storefront display windows (both walkway-facing sides)
    m.submesh()
    _add_box_mesh(m, 0.05, 0.95, 0.02, 0.08, 0.08, 0.74)
    _add_box_mesh(m, 0.05, 0.95, 0.92, 0.98, 0.08, 0.74)
    return m


def _simple_mdl(mesh_name, mats, bb_min, bb_max):
    mat_list = ", ".join(f'"mat/{mt}.mtl"' for mt in mats)
    cx = (bb_min[0] + bb_max[0]) / 2
    cy = (bb_min[1] + bb_max[1]) / 2
    cz = (bb_min[2] + bb_max[2]) / 2
    hx = (bb_max[0] - bb_min[0]) / 2
    hy = (bb_max[1] - bb_min[1]) / 2
    hz = (bb_max[2] - bb_min[2]) / 2
    return f"""-- Generated by tools/gen_models.py; do not edit by hand.
function data()
return {{
		boundingInfo = {{
			bbMax = {{ {bb_max[0]}, {bb_max[1]}, {bb_max[2]}, }},
			bbMin = {{ {bb_min[0]}, {bb_min[1]}, {bb_min[2]}, }},
		}},
		collider = {{
			params = {{
				halfExtents = {{ {hx}, {hy}, {hz}, }},
			}},
			transf = {{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, {cx}, {cy}, {cz}, 1, }},
			type = "BOX",
		}},
		lods = {{
			{{
				node = {{
					children = {{
						{{
							materials = {{ {mat_list}, }},
							mesh = "msh/{mesh_name}.msh",
							name = "{mesh_name}",
							transf = {{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, }},
						}},
					}},
					name = "RootNode",
					transf = {{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, }},
				}},
				visibleFrom = 0,
				visibleTo = 3000,
			}},
		}},
		metadata = {{ }},
		version = 2,
	}}
end
"""


def build_concourse_assets():
    """Generate procedural 2F concourse curtain wall & Ekinaka commercial shop models/materials."""
    OUT.mkdir(parents=True, exist_ok=True)
    textures = {
        "jpst_concourse_frame": tex_concourse_frame(),
        "jpst_concourse_glass": tex_concourse_glass(),
        "jpst_concourse_shop_body": tex_concourse_shop_body(),
        "jpst_concourse_shop_window": tex_concourse_shop_window(),
    }
    for name, tex in textures.items():
        write_texture_set(name, tex)
        (OUT / f"mat/{name}.mtl").write_text(MTL % {"n": name})
    build_concourse_wall_mesh().write(OUT / "msh/jpst_concourse_wall_lod0.msh")
    (OUT / "jpst_concourse_wall.mdl").write_text(_simple_mdl(
        "jpst_concourse_wall_lod0",
        ["jpst_concourse_frame", "jpst_concourse_glass"],
        (0, -0.12, 0), (1, 0.12, 1),
    ))
    build_concourse_shop_mesh().write(OUT / "msh/jpst_concourse_shop_lod0.msh")
    (OUT / "jpst_concourse_shop.mdl").write_text(_simple_mdl(
        "jpst_concourse_shop_lod0",
        ["jpst_concourse_shop_body", "jpst_concourse_frame", "jpst_concourse_shop_window"],
        (0, -0.02, 0), (1, 1.02, 1),
    ))
    print("written concourse assets into", OUT)


def tex_viaduct_concrete(n=64):
    """Japanese RC viaduct weathered concrete with subtle horizontal formwork seams."""
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        seam = (y % 16 == 0)
        for x in range(n):
            streak = int(7 * hash01(x // 2, 0))
            c = (138 if seam else 156) + int(10 * hash01(x, y)) - streak
            ra.append((c, c - 1, c - 4))
            rh.append(-0.25 if seam else 0.0)
            rm.append((0, 48, 255))
        alb.append(ra); hm.append(rh); mga.append(rm)
    return alb, normal_from_height(hm, 1.0), mga


def tex_viaduct_concrete_dark(n=32):
    """Darker weathered concrete for column plinths and girder undersides."""
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        for x in range(n):
            c = 112 + int(10 * hash01(x, y))
            ra.append((c, c - 1, c - 3))
            rh.append(0.0)
            rm.append((0, 42, 255))
        alb.append(ra); hm.append(rh); mga.append(rm)
    return alb, normal_from_height(hm, 1.0), mga


def tex_under_shop_wall(n=64):
    """Modern dark charcoal architectural metal cladding (horizontal panel seams)."""
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        seam = (y % 8 == 0)
        for x in range(n):
            if seam:
                ra.append((34, 36, 40))
                rh.append(-0.35)
                rm.append((120, 95, 255))
            else:
                j = int(5 * hash01(x // 4, y // 8)) + int(3 * hash01(x, y))
                ra.append((54 + j, 56 + j, 62 + j))
                rh.append(0.0)
                rm.append((95, 115, 255))
        alb.append(ra); hm.append(rh); mga.append(rm)
    return alb, normal_from_height(hm, 1.0), mga


def tex_under_shop_wood(n=64):
    """Warm vertical cedar/timber paneling for Japanese under-viaduct shopfronts."""
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        for x in range(n):
            seam = (x % 8 == 0)
            plank = x // 8
            grain = int(6 * hash01(x, y // 4))
            var = int(14 * hash01(plank, 3))
            if seam:
                ra.append((78, 52, 32))
                rh.append(-0.3)
            else:
                ra.append((136 + var + grain, 92 + var // 2 + grain // 2, 54 + var // 3))
                rh.append(0.0)
            rm.append((0, 72, 255))
        alb.append(ra); hm.append(rh); mga.append(rm)
    return alb, normal_from_height(hm, 1.0), mga


def tex_viaduct_brick(n=64):
    """Weathered Tokyo/Yurakucho red-brown running-bond brick masonry."""
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        row_seam = (y % 8 == 0)
        off = 8 if ((y // 8) % 2) else 0
        for x in range(n):
            col_seam = ((x + off) % 16 == 0)
            if row_seam or col_seam:
                ra.append((118, 108, 98))
                rh.append(-0.35)
                rm.append((0, 45, 255))
            else:
                bi = (x + off) // 16
                bj = y // 8
                v = int(22 * hash01(bi, bj)) - 11
                g = int(6 * hash01(x, y))
                r = max(85, min(175, 138 + v + g))
                gr = max(48, min(115, 76 + v // 2 + g // 2))
                b = max(38, min(95, 58 + v // 3))
                ra.append((r, gr, b))
                rh.append(0.0)
                rm.append((0, 52, 255))
        alb.append(ra); hm.append(rh); mga.append(rm)
    return alb, normal_from_height(hm, 1.0), mga


def build_viaduct_column_mesh():
    """Japanese RC rigid-frame viaduct column centred at (0,0), Z 0..7.6 (auto-scaled for 3F)."""
    m = Mesh()
    # submesh 0: main RC shaft + upper haunch
    m.submesh()
    _add_box_mesh(m, -0.48, 0.48, -0.48, 0.48, 0.45, 6.90)  # column shaft
    _add_box_mesh(m, -0.58, 0.58, -0.54, 0.54, 6.90, 7.60)  # upper capital / haunch
    # submesh 1: darker base plinth
    m.submesh()
    _add_box_mesh(m, -0.58, 0.58, -0.58, 0.58, 0.0, 0.45)   # base plinth
    # submesh 2: dark steel vertical drainage pipe along +Y face
    m.submesh()
    _add_box_mesh(m, -0.07, 0.07, 0.48, 0.58, 0.45, 7.55)
    return m


def build_viaduct_beam_mesh():
    """Japanese RC transverse/longitudinal viaduct beam: X 0..1, Y -0.48..0.48, Z -1..0."""
    m = Mesh()
    # submesh 0: main RC beam
    m.submesh()
    _add_box_mesh(m, 0.0, 1.0, -0.48, 0.48, -0.90, 0.0)
    # submesh 1: darker bottom soffit rib
    m.submesh()
    _add_box_mesh(m, 0.0, 1.0, -0.38, 0.38, -1.0, -0.90)
    return m


def build_under_shop_mesh():
    """Modern Japanese under-viaduct shop (Nakameguro / Mikan Shimokita style): X 0..1, Y 0..1, Z 0..1."""
    m = Mesh()
    # submesh 0: dark charcoal architectural cladding (upper fascia, end walls, center pier, core)
    m.submesh()
    _add_box_mesh(m, 0.0, 1.0, 0.0, 1.0, 0.72, 0.95)        # upper fascia band
    _add_box_mesh(m, 0.0, 1.0, 0.0, 0.03, 0.05, 0.72)       # left end wall
    _add_box_mesh(m, 0.0, 1.0, 0.485, 0.515, 0.05, 0.72)    # center divider
    _add_box_mesh(m, 0.0, 1.0, 0.97, 1.0, 0.05, 0.72)       # right end wall
    _add_box_mesh(m, 0.06, 0.94, 0.03, 0.97, 0.05, 0.72)    # opaque interior core
    # submesh 1: warm vertical cedar wood paneling flanking the storefronts (both faces)
    m.submesh()
    for y0, y1 in ((0.03, 0.14), (0.44, 0.56), (0.86, 0.97)):
        _add_box_mesh(m, -0.005, 0.06, y0, y1, 0.05, 0.70)
        _add_box_mesh(m, 0.94, 1.005, y0, y1, 0.05, 0.70)
    # submesh 2: matte black steel kickplate, awning eave, storefront mullions & transom
    m.submesh()
    _add_box_mesh(m, 0.0, 1.0, 0.0, 1.0, 0.0, 0.05)         # base kickplate
    _add_box_mesh(m, -0.05, 1.05, 0.0, 1.0, 0.69, 0.73)     # projecting dark steel eave
    _add_box_mesh(m, -0.01, 1.01, 0.14, 0.44, 0.54, 0.56)   # left transom
    _add_box_mesh(m, -0.01, 1.01, 0.56, 0.86, 0.54, 0.56)   # right transom
    for ym in (0.14, 0.24, 0.34, 0.44, 0.56, 0.66, 0.76, 0.86):
        _add_box_mesh(m, -0.01, 1.01, ym - 0.008, ym + 0.008, 0.05, 0.69)
    # submesh 3: warm-lit tall storefront display windows (both X=0 and X=1 faces)
    m.submesh()
    for y0, y1 in ((0.14, 0.44), (0.56, 0.86)):
        _add_box_mesh(m, 0.01, 0.06, y0, y1, 0.05, 0.69)
        _add_box_mesh(m, 0.94, 0.99, y0, y1, 0.05, 0.69)
    # submesh 4: dark concrete roof cap
    m.submesh()
    _add_box_mesh(m, 0.0, 1.0, 0.0, 1.0, 0.95, 1.0)
    return m


def build_brick_pier_mesh():
    """Classic Tokyo/Yurakucho red-brick viaduct pier centred at (0,0), Z 0..7.6."""
    m = Mesh()
    # submesh 0: red-brick pier shaft
    m.submesh()
    _add_box_mesh(m, -0.54, 0.54, -0.54, 0.54, 0.50, 6.85)
    # submesh 1: light stone/concrete base plinth & impost capital
    m.submesh()
    _add_box_mesh(m, -0.60, 0.60, -0.60, 0.60, 0.0, 0.50)
    _add_box_mesh(m, -0.62, 0.62, -0.60, 0.60, 6.85, 7.60)
    return m


def build_brick_beam_mesh():
    """Red-brick viaduct spandrel girder with stone cornice: X 0..1, Y -0.52..0.52, Z -1..0."""
    m = Mesh()
    # submesh 0: red-brick spandrel body
    m.submesh()
    _add_box_mesh(m, 0.0, 1.0, -0.52, 0.52, -0.82, 0.0)
    # submesh 1: stone/concrete soffit cornice
    m.submesh()
    _add_box_mesh(m, 0.0, 1.0, -0.44, 0.44, -1.0, -0.82)
    return m


def build_under_shop_brick_mesh():
    """Hibiya OKUROJI / Tokyo-Yurakucho red-brick arch storefront: X 0..1, Y 0..1, Z 0..1."""
    m = Mesh()
    n_seg = 10
    arch_y0, arch_y1 = 0.05, 0.95
    arch_r = (arch_y1 - arch_y0) / 2.0
    arch_cy = 0.5
    spring_z = 0.48
    rise_z = 0.36  # arch intrados crown at z = 0.84
    ring_t = 0.065

    def arch_z(y):
        t = (y - arch_cy) / arch_r
        if abs(t) >= 1.0:
            return spring_z
        return spring_z + rise_z * math.sqrt(max(0.0, 1.0 - t * t))

    # submesh 0: red-brick spandrel wall above arch + narrow flanking piers
    m.submesh()
    _add_box_mesh(m, 0.0, 1.0, 0.0, arch_y0, 0.0, 1.0)
    _add_box_mesh(m, 0.0, 1.0, arch_y1, 1.0, 0.0, 1.0)
    _add_box_mesh(m, 0.0, 1.0, arch_y0, arch_y1, spring_z + rise_z + ring_t, 1.0)
    for i in range(n_seg):
        ya = arch_y0 + (arch_y1 - arch_y0) * (i / n_seg)
        yb = arch_y0 + (arch_y1 - arch_y0) * ((i + 1) / n_seg)
        za = arch_z((ya + yb) / 2.0) + ring_t
        if za < 0.98:
            _add_box_mesh(m, 0.0, 1.0, ya, yb, za, 1.0)
    # submesh 1: light concrete/stone arch ring (voussoir) & base sill
    m.submesh()
    _add_box_mesh(m, 0.0, 1.0, 0.0, 1.0, 0.0, 0.05)
    for i in range(n_seg):
        ya = arch_y0 + (arch_y1 - arch_y0) * (i / n_seg)
        yb = arch_y0 + (arch_y1 - arch_y0) * ((i + 1) / n_seg)
        z_in = arch_z((ya + yb) / 2.0)
        _add_box_mesh(m, -0.01, 1.01, ya, yb, z_in, min(0.98, z_in + ring_t))
    # submesh 2: recessed matte-black steel storefront framing + opaque core
    m.submesh()
    _add_box_mesh(m, 0.13, 0.87, arch_y0, arch_y1, 0.05, spring_z + rise_z)
    _add_box_mesh(m, 0.07, 0.93, arch_y0, arch_y1, 0.48, 0.51)  # transom bar
    for ym in (0.06, 0.28, 0.50, 0.72, 0.94):
        z_top = arch_z(ym)
        _add_box_mesh(m, 0.07, 0.93, ym - 0.012, ym + 0.012, 0.05, z_top)
    # submesh 3: recessed warm-lit storefront glass inside the arch (both X=0 and X=1 faces)
    m.submesh()
    for i in range(n_seg):
        ya = arch_y0 + (arch_y1 - arch_y0) * (i / n_seg)
        yb = arch_y0 + (arch_y1 - arch_y0) * ((i + 1) / n_seg)
        z_in = arch_z((ya + yb) / 2.0)
        _add_box_mesh(m, 0.08, 0.13, ya, yb, 0.05, z_in)
        _add_box_mesh(m, 0.87, 0.92, ya, yb, 0.05, z_in)
    return m


def build_viaduct_assets():
    """Generate procedural Japanese rigid-frame & brick-arch viaduct models/materials."""
    OUT.mkdir(parents=True, exist_ok=True)
    textures = {
        "jpst_viaduct_concrete": tex_viaduct_concrete(),
        "jpst_viaduct_concrete_dark": tex_viaduct_concrete_dark(),
        "jpst_under_shop_wall": tex_under_shop_wall(),
        "jpst_under_shop_wood": tex_under_shop_wood(),
        "jpst_viaduct_brick": tex_viaduct_brick(),
    }
    for name, tex in textures.items():
        write_texture_set(name, tex)
        (OUT / f"mat/{name}.mtl").write_text(MTL % {"n": name})
    build_viaduct_column_mesh().write(OUT / "msh/jpst_viaduct_column_lod0.msh")
    (OUT / "jpst_viaduct_column.mdl").write_text(_simple_mdl(
        "jpst_viaduct_column_lod0",
        ["jpst_viaduct_concrete", "jpst_viaduct_concrete_dark", "jpst_concourse_frame"],
        (-0.58, -0.58, 0.0), (0.58, 0.58, 7.6),
    ))
    build_viaduct_beam_mesh().write(OUT / "msh/jpst_viaduct_beam_lod0.msh")
    (OUT / "jpst_viaduct_beam.mdl").write_text(_simple_mdl(
        "jpst_viaduct_beam_lod0",
        ["jpst_viaduct_concrete", "jpst_viaduct_concrete_dark"],
        (0.0, -0.48, -1.0), (1.0, 0.48, 0.0),
    ))
    build_under_shop_mesh().write(OUT / "msh/jpst_under_shop_lod0.msh")
    (OUT / "jpst_under_shop.mdl").write_text(_simple_mdl(
        "jpst_under_shop_lod0",
        [
            "jpst_under_shop_wall", "jpst_under_shop_wood",
            "jpst_concourse_frame", "jpst_concourse_shop_window", "jpst_viaduct_concrete_dark",
        ],
        (-0.05, 0.0, 0.0), (1.05, 1.0, 1.0),
    ))
    build_brick_pier_mesh().write(OUT / "msh/jpst_viaduct_brick_pier_lod0.msh")
    (OUT / "jpst_viaduct_brick_pier.mdl").write_text(_simple_mdl(
        "jpst_viaduct_brick_pier_lod0",
        ["jpst_viaduct_brick", "jpst_viaduct_concrete"],
        (-0.62, -0.60, 0.0), (0.62, 0.60, 7.6),
    ))
    build_brick_beam_mesh().write(OUT / "msh/jpst_viaduct_brick_beam_lod0.msh")
    (OUT / "jpst_viaduct_brick_beam.mdl").write_text(_simple_mdl(
        "jpst_viaduct_brick_beam_lod0",
        ["jpst_viaduct_brick", "jpst_viaduct_concrete"],
        (0.0, -0.52, -1.0), (1.0, 0.52, 0.0),
    ))
    build_under_shop_brick_mesh().write(OUT / "msh/jpst_under_shop_brick_lod0.msh")
    (OUT / "jpst_under_shop_brick.mdl").write_text(_simple_mdl(
        "jpst_under_shop_brick_lod0",
        ["jpst_viaduct_brick", "jpst_viaduct_concrete", "jpst_concourse_frame", "jpst_concourse_shop_window"],
        (-0.01, 0.0, 0.0), (1.01, 1.0, 1.0),
    ))
    print("written viaduct assets into", OUT)


def tex_bldg_alc(n=64):
    """Crisp off-white / silver-white Japanese ALC architectural facade panels."""
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        rseam = (y % 16 == 0)
        for x in range(n):
            cseam = (x % 32 == 0)
            if rseam or cseam:
                ra.append((188, 192, 196))
                rh.append(-0.25)
                rm.append((20, 70, 255))
            else:
                j = int(4 * hash01(x // 16, y // 16)) + int(2 * hash01(x, y))
                ra.append((224 + j, 226 + j, 229 + j))
                rh.append(0.0)
                rm.append((25, 85, 255))
        alb.append(ra); hm.append(rh); mga.append(rm)
    return alb, normal_from_height(hm, 1.0), mga


def tex_bldg_band(n=32):
    """Medium-cool-grey metallic spandrel band for horizontal station building stripes."""
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        for x in range(n):
            j = int(4 * hash01(x, y))
            ra.append((136 + j, 140 + j, 147 + j))
            rh.append(0.0)
            rm.append((110, 120, 255))
        alb.append(ra); hm.append(rh); mga.append(rm)
    return alb, normal_from_height(hm, 1.0), mga


def tex_bldg_jr_green(n=16):
    """JR-style emerald green station building signage accent."""
    alb = [[(26, 138, 76)] * n for _ in range(n)]
    hm = [[0.0] * n for _ in range(n)]
    mga = [[(30, 160, 255)] * n for _ in range(n)]
    return alb, normal_from_height(hm, 1.0), mga


def build_modern_building_mesh(is_main=True):
    """Modern Japanese JR station building block (CIAL Tsurumi / LUSCA Atami style):
    X -20..+20 (40 m segment), Y -20..0 (street at -20, tracks at 0), Z 0..24."""
    m = Mesh()
    # submesh 0: off-white ALC horizontal cladding bands, 6F vertical louvre fins, parapet & canopy rim
    m.submesh()
    for f in range(4):  # 2F..5F (Z = 4.5..17.7, 3.3 m/floor)
        z0 = 4.5 + f * 3.3
        _add_box_mesh(m, -20.0, 20.0, -20.0, 0.0, z0 + 0.55, z0 + 3.30)
    # 6F top penthouse vertical louvre fins along street facade (every 1.25 m) & end returns
    for i in range(33):
        xf = -19.95 + i * (39.9 / 32.0)
        _add_box_mesh(m, xf - 0.10, xf + 0.10, -20.06, -19.55, 17.7, 21.5)
    for xend in (-19.95, 19.95):
        _add_box_mesh(m, xend - 0.12, xend + 0.12, -20.06, 0.0, 17.7, 21.5)
    # roof parapet & projecting street-side entrance canopy fascia
    _add_box_mesh(m, -20.0, 20.0, -20.06, 0.04, 21.5, 22.35)
    _add_box_mesh(m, -20.0, 20.0, -23.5, -19.8, 4.15, 4.50)

    # submesh 1: recessed medium-grey horizontal spandrel bands & rooftop mechanical penthouse
    m.submesh()
    for f in range(4):
        z0 = 4.5 + f * 3.3
        _add_box_mesh(m, -20.0, 20.0, -19.80, 0.0, z0, z0 + 0.55)
    # 6F opaque core behind glass & rooftop HVAC penthouse
    _add_box_mesh(m, -19.6, 19.6, -19.1, -0.9, 17.7, 21.5)
    _add_box_mesh(m, -11.0, 11.0, -14.5, -4.5, 22.35, 24.1)

    # submesh 2: matte dark charcoal 1F structural piers, mullions, canopy deck/posts & sign backing
    m.submesh()
    _add_box_mesh(m, -19.9, 19.9, -18.2, -0.8, 0.0, 4.5)  # 1F interior core
    for xp in (-19.6, -12.0, -4.0, 4.0, 12.0, 19.6):
        pw = 0.45 if abs(xp) < 19 else 0.40
        _add_box_mesh(m, xp - pw, xp + pw, -20.0, -18.6, 0.0, 4.5)
    _add_box_mesh(m, -20.0, 20.0, -23.4, -19.8, 3.95, 4.15)  # canopy underside
    for xp in (-12.0, -4.0, 4.0, 12.0):
        _add_box_mesh(m, xp - 0.14, xp + 0.14, -22.9, -22.62, 0.0, 3.95)  # canopy support columns
    # 1F horizontal transom & vertical window mullions
    _add_box_mesh(m, -19.6, 19.6, -18.92, -18.75, 3.15, 3.30)
    for xm in (-16.0, -8.0, -1.5, 1.5, 8.0, 16.0):
        _add_box_mesh(m, xm - 0.08, xm + 0.08, -18.92, -18.75, 0.15, 4.35)
    if is_main:
        # sleek architectural sign panel & atrium window frame on street facade
        _add_box_mesh(m, -12.5, -5.5, -20.22, -20.0, 14.7, 16.9)
        _add_box_mesh(m, 11.0, 16.2, -20.12, -19.95, 4.5, 17.7)

    # submesh 3: warm-lit 1F commercial storefronts & main entrance glass (street & track sides)
    m.submesh()
    for xa, xb in ((-19.2, -12.45), (-11.55, -4.45), (-3.55, 3.55), (4.45, 11.55), (12.45, 19.2)):
        _add_box_mesh(m, xa, xb, -18.85, -18.2, 0.2, 4.25)
    _add_box_mesh(m, -16.0, 16.0, -0.8, -0.2, 0.2, 4.0)  # track-side hall glazing

    # submesh 4: cool reflective architectural curtain-wall glass (6F penthouse, 2F concourse & atrium)
    m.submesh()
    _add_box_mesh(m, -19.8, 19.8, -19.65, -19.1, 17.7, 21.5)  # 6F street curtain wall
    _add_box_mesh(m, -19.8, 19.8, -0.9, -0.35, 17.7, 21.5)    # 6F track curtain wall
    _add_box_mesh(m, -14.0, 14.0, -0.25, 0.02, 9.0, 12.2)     # 2F track-side concourse glazing
    if is_main:
        # vertical glass stairwell/atrium accent bay (CIAL Tsurumi right side)
        _add_box_mesh(m, 11.2, 16.0, -20.16, -19.75, 4.7, 17.5)

    # submesh 5: JR-style emerald green station signage accent
    m.submesh()
    if is_main:
        _add_box_mesh(m, -5.5, 5.5, -23.58, -23.46, 4.18, 4.46)  # entrance canopy station sign bar
        _add_box_mesh(m, 1.5, 6.0, -20.24, -20.0, 15.1, 16.3)    # upper facade JR-green station emblem bar
    else:
        _add_box_mesh(m, -20.0, 20.0, -23.54, -23.48, 4.28, 4.38)  # subtle continuous canopy trim

    # submesh 6: dark roof deck & 1F base plinth
    m.submesh()
    _add_box_mesh(m, -19.8, 19.8, -19.8, -0.2, 21.5, 21.95)
    _add_box_mesh(m, -20.0, 20.0, -19.0, 0.0, 0.0, 0.20)
    return m


def build_modern_building_assets():
    """Generate procedural Japanese modern JR station building models/materials (CIAL / LUSCA style)."""
    OUT.mkdir(parents=True, exist_ok=True)
    textures = {
        "jpst_bldg_alc": tex_bldg_alc(),
        "jpst_bldg_band": tex_bldg_band(),
        "jpst_bldg_jr_green": tex_bldg_jr_green(),
    }
    for name, tex in textures.items():
        write_texture_set(name, tex)
        (OUT / f"mat/{name}.mtl").write_text(MTL % {"n": name})
    mats = [
        "jpst_bldg_alc", "jpst_bldg_band", "jpst_concourse_frame",
        "jpst_concourse_shop_window", "jpst_concourse_glass", "jpst_bldg_jr_green",
        "jpst_viaduct_concrete_dark",
    ]
    for name, is_main in (("jpst_bldg_modern_main", True), ("jpst_bldg_modern_wing", False)):
        build_modern_building_mesh(is_main).write(OUT / f"msh/{name}_lod0.msh")
        (OUT / f"{name}.mdl").write_text(_simple_mdl(
            f"{name}_lod0", mats, (-20.0, -23.6, 0.0), (20.0, 0.1, 24.1),
        ))
    print("written modern building assets into", OUT)


def tex_rotary_asphalt(n=32):
    """Smooth medium-dark road asphalt matching vanilla street stubs (flat normal for large scaled slabs)."""
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        for x in range(n):
            j = int(4 * hash01(x, y)) - 2
            ra.append((96 + j, 94 + j, 92 + j))
            rh.append(0.0)
            rm.append((0, 42, 255))
        alb.append(ra); hm.append(rh); mga.append(rm)
    return alb, normal_from_height(hm, 1.0), mga


def tex_rotary_paving(n=32):
    """Smooth bright light-grey Japanese concrete sidewalk paving (flat normal for large scaled slabs)."""
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        for x in range(n):
            j = int(4 * hash01(x, y)) - 2
            c = 196 + j
            ra.append((c, c + 1, c + 2))
            rh.append(0.0)
            rm.append((0, 58, 255))
        alb.append(ra); hm.append(rh); mga.append(rm)
    return alb, normal_from_height(hm, 1.0), mga


def tex_rotary_grass(n=32):
    """Smooth manicured lawn green matching TF3 grass (flat normal for large scaled slabs)."""
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        for x in range(n):
            j = int(6 * hash01(x, y)) - 3
            ra.append((86 + j, 124 + j, 60 + j // 2))
            rh.append(0.0)
            rm.append((0, 32, 255))
        alb.append(ra); hm.append(rh); mga.append(rm)
    return alb, normal_from_height(hm, 1.0), mga


def tex_rotary_paint(n=16):
    """Crisp matte-white thermoplastic road marking paint."""
    alb = [[(236, 238, 240)] * n for _ in range(n)]
    hm = [[0.0] * n for _ in range(n)]
    mga = [[(0, 75, 255)] * n for _ in range(n)]
    return alb, normal_from_height(hm, 1.0), mga


def tex_rotary_bus_blue(n=16):
    """Japanese bus-stop signboard blue."""
    alb = [[(26, 94, 178)] * n for _ in range(n)]
    hm = [[0.0] * n for _ in range(n)]
    mga = [[(25, 150, 255)] * n for _ in range(n)]
    return alb, normal_from_height(hm, 1.0), mga


def build_unit_slab_mesh(z0, z1):
    m = Mesh()
    m.submesh()
    _add_box_mesh(m, 0.0, 1.0, 0.0, 1.0, z0, z1)
    return m


def build_rotary_sidewalk_mesh():
    """Unit raised Japanese sidewalk/boarding island: X 0..1, Y 0..1, Z 0..0.18."""
    m = Mesh()
    # submesh 0: concrete kerb base
    m.submesh()
    _add_box_mesh(m, 0.0, 1.0, 0.0, 1.0, 0.0, 0.14)
    # submesh 1: light-grey tile top surface
    m.submesh()
    _add_box_mesh(m, 0.005, 0.995, 0.005, 0.995, 0.14, 0.18)
    return m


def build_rotary_planter_mesh():
    """Unit raised concrete-kerbed green planter island: X 0..1, Y 0..1, Z 0..0.38."""
    m = Mesh()
    # submesh 0: concrete kerb wall
    m.submesh()
    _add_box_mesh(m, 0.0, 1.0, 0.0, 1.0, 0.0, 0.35)
    # submesh 1: manicured green lawn inset on top
    m.submesh()
    _add_box_mesh(m, 0.02, 0.98, 0.04, 0.96, 0.35, 0.40)
    return m


def build_bus_canopy_mesh():
    """Modern Japanese bus stop canopy (CIAL Tsurumi / Kawasaki style):
    X -7..+7 (14 m along kerb), Y 0.3..3.6 (+Y into sidewalk), Z 0..3.35."""
    m = Mesh()
    # submesh 0: crisp white architectural canopy roof slab & sign display panel
    m.submesh()
    _add_box_mesh(m, -7.0, 7.0, 0.35, 3.55, 3.10, 3.35)     # main white roof
    _add_box_mesh(m, -6.95, -6.55, 0.50, 0.86, 1.05, 2.05)  # timetable panel on bus-stop pole
    # submesh 1: dark steel structural columns, roof beams, windbreak frame & bench
    m.submesh()
    _add_box_mesh(m, -6.9, 6.9, 0.45, 3.45, 2.95, 3.10)     # roof steel frame
    for xc in (-5.5, -1.8, 1.8, 5.5):
        _add_box_mesh(m, xc - 0.10, xc + 0.10, 2.55, 2.75, 0.0, 2.95)  # columns
        _add_box_mesh(m, xc - 0.08, xc + 0.08, 0.55, 2.75, 2.82, 2.95) # cantilever arms
    _add_box_mesh(m, -5.5, 5.5, 2.72, 2.82, 0.25, 0.35)     # bottom windbreak rail
    _add_box_mesh(m, -5.5, 5.5, 2.72, 2.82, 2.55, 2.65)     # top windbreak rail
    _add_box_mesh(m, -2.5, 2.5, 2.15, 2.60, 0.42, 0.50)     # waiting bench
    for xl in (-2.2, 0.0, 2.2):
        _add_box_mesh(m, xl - 0.06, xl + 0.06, 2.20, 2.55, 0.0, 0.42)
    # submesh 2: glass windbreak screen
    m.submesh()
    _add_box_mesh(m, -5.4, 5.4, 2.74, 2.80, 0.35, 2.55)
    # submesh 3: iconic blue Japanese bus-stop signboard pillar (バス停)
    m.submesh()
    _add_box_mesh(m, -7.0, -6.5, 0.55, 0.80, 0.0, 2.55)     # blue bus-stop pillar
    _add_box_mesh(m, -7.0, 7.0, 0.32, 0.40, 3.14, 3.28)     # blue route-number fascia accent
    return m


def build_rotary_assets():
    """Generate procedural Japanese bus rotary surfaces, markings & canopy models/materials."""
    OUT.mkdir(parents=True, exist_ok=True)
    textures = {
        "jpst_rotary_asphalt": tex_rotary_asphalt(),
        "jpst_rotary_paving": tex_rotary_paving(),
        "jpst_rotary_grass": tex_rotary_grass(),
        "jpst_rotary_paint": tex_rotary_paint(),
        "jpst_rotary_bus_blue": tex_rotary_bus_blue(),
    }
    for name, tex in textures.items():
        write_texture_set(name, tex)
        (OUT / f"mat/{name}.mtl").write_text(MTL % {"n": name})
    build_unit_slab_mesh(0.0, 0.025).write(OUT / "msh/jpst_rotary_asphalt_lod0.msh")
    (OUT / "jpst_rotary_asphalt.mdl").write_text(_simple_mdl(
        "jpst_rotary_asphalt_lod0", ["jpst_rotary_asphalt"], (0.0, 0.0, 0.0), (1.0, 1.0, 0.03),
    ))
    build_rotary_sidewalk_mesh().write(OUT / "msh/jpst_rotary_sidewalk_lod0.msh")
    (OUT / "jpst_rotary_sidewalk.mdl").write_text(_simple_mdl(
        "jpst_rotary_sidewalk_lod0", ["jpst_viaduct_concrete", "jpst_rotary_paving"], (0.0, 0.0, 0.0), (1.0, 1.0, 0.18),
    ))
    build_rotary_planter_mesh().write(OUT / "msh/jpst_rotary_planter_lod0.msh")
    (OUT / "jpst_rotary_planter.mdl").write_text(_simple_mdl(
        "jpst_rotary_planter_lod0", ["jpst_viaduct_concrete", "jpst_rotary_grass"], (0.0, 0.0, 0.0), (1.0, 1.0, 0.40),
    ))
    build_unit_slab_mesh(0.025, 0.045).write(OUT / "msh/jpst_rotary_marking_lod0.msh")
    (OUT / "jpst_rotary_marking.mdl").write_text(_simple_mdl(
        "jpst_rotary_marking_lod0", ["jpst_rotary_paint"], (0.0, 0.0, 0.02), (1.0, 1.0, 0.05),
    ))
    build_bus_canopy_mesh().write(OUT / "msh/jpst_bus_canopy_lod0.msh")
    (OUT / "jpst_bus_canopy.mdl").write_text(_simple_mdl(
        "jpst_bus_canopy_lod0",
        ["jpst_bldg_alc", "jpst_concourse_frame", "jpst_concourse_glass", "jpst_rotary_bus_blue"],
        (-7.0, 0.3, 0.0), (7.0, 3.6, 3.35),
    ))
    print("written rotary assets into", OUT)


def tex_bldg_wood_siding(n=64):
    """Weathered dark-brown Japanese clapboard siding (下見板張り)."""
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        seam = (y % 8 == 0)
        plank = y // 8
        for x in range(n):
            grain = int(6 * hash01(x // 4, y))
            var = int(10 * hash01(plank, 7))
            if seam:
                ra.append((54, 40, 30))
                rh.append(-0.35)
            else:
                ra.append((88 + var + grain, 64 + var // 2 + grain // 2, 46 + var // 3))
                rh.append(0.0)
            rm.append((0, 48, 255))
        alb.append(ra); hm.append(rh); mga.append(rm)
    return alb, normal_from_height(hm, 1.0), mga


def tex_bldg_plaster(n=32):
    """Warm cream-white Japanese shikkui plaster wall (漆喰壁)."""
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        for x in range(n):
            j = int(6 * hash01(x, y)) - 3
            ra.append((232 + j, 224 + j, 208 + j))
            rh.append(0.0)
            rm.append((0, 42, 255))
        alb.append(ra); hm.append(rh); mga.append(rm)
    return alb, normal_from_height(hm, 1.0), mga


def tex_bldg_kawara(n=64):
    """Traditional Japanese dark blue-grey kawara roof tiles (瓦屋根)."""
    alb, hm, mga = [], [], []
    for y in range(n):
        ra, rh, rm = [], [], []
        row_seam = (y % 8 == 0)
        for x in range(n):
            flute = math.sin((x % 8) * math.pi / 4.0)
            j = int(6 * hash01(x // 8, y // 8))
            if row_seam:
                ra.append((44, 48, 54))
                rh.append(-0.35)
            else:
                c = 62 + j + int(8 * flute)
                ra.append((c, c + 4, c + 10))
                rh.append(0.25 * flute)
            rm.append((30, 82, 255))
        alb.append(ra); hm.append(rh); mga.append(rm)
    return alb, normal_from_height(hm, 1.0), mga


def _add_sloped_gable_x(m, x0, x1, y0, y1, z_eave, z_ridge, thick=0.28):
    """Closed gabled roof running along X (ridge at y=(y0+y1)/2)."""
    ym = (y0 + y1) / 2.0
    dy, dz = ym - y0, z_ridge - z_eave
    hl = math.sqrt(dy * dy + dz * dz)
    ny, nz = dz / hl, dy / hl
    uv = [(0, 0), (4, 0), (4, 2), (0, 2)]
    # -Y slope top & underside
    m.quad([(x0, y0, z_eave + thick), (x1, y0, z_eave + thick), (x1, ym, z_ridge + thick), (x0, ym, z_ridge + thick)],
           uv, (0, -ny, nz), (1, 0, 0))
    m.quad([(x1, y0, z_eave), (x0, y0, z_eave), (x0, ym, z_ridge), (x1, ym, z_ridge)],
           uv, (0, ny, -nz), (-1, 0, 0))
    # +Y slope top & underside
    m.quad([(x1, y1, z_eave + thick), (x0, y1, z_eave + thick), (x0, ym, z_ridge + thick), (x1, ym, z_ridge + thick)],
           uv, (0, ny, nz), (-1, 0, 0))
    m.quad([(x0, y1, z_eave), (x1, y1, z_eave), (x1, ym, z_ridge), (x0, ym, z_ridge)],
           uv, (0, -ny, -nz), (1, 0, 0))
    # eave fascias
    _add_box_mesh(m, x0, x1, y0 - 0.05, y0 + 0.08, z_eave, z_eave + thick)
    _add_box_mesh(m, x0, x1, y1 - 0.08, y1 + 0.05, z_eave, z_eave + thick)
    # ridge cap (棟瓦)
    _add_box_mesh(m, x0 - 0.05, x1 + 0.05, ym - 0.28, ym + 0.28, z_ridge + thick - 0.05, z_ridge + thick + 0.30)


def _add_sloped_gable_y(m, x0, x1, y0, y1, z_eave, z_ridge, thick=0.22):
    """Closed gabled porch roof running along Y (ridge at x=(x0+x1)/2)."""
    xm = (x0 + x1) / 2.0
    dx, dz = xm - x0, z_ridge - z_eave
    hl = math.sqrt(dx * dx + dz * dz)
    nx, nz = dz / hl, dx / hl
    uv = [(0, 0), (2, 0), (2, 2), (0, 2)]
    # -X slope top & underside
    m.quad([(x0, y1, z_eave + thick), (x0, y0, z_eave + thick), (xm, y0, z_ridge + thick), (xm, y1, z_ridge + thick)],
           uv, (-nx, 0, nz), (0, -1, 0))
    m.quad([(x0, y0, z_eave), (x0, y1, z_eave), (xm, y1, z_ridge), (xm, y0, z_ridge)],
           uv, (nx, 0, -nz), (0, 1, 0))
    # +X slope top & underside
    m.quad([(x1, y0, z_eave + thick), (x1, y1, z_eave + thick), (xm, y1, z_ridge + thick), (xm, y0, z_ridge + thick)],
           uv, (nx, 0, nz), (0, 1, 0))
    m.quad([(x1, y1, z_eave), (x1, y0, z_eave), (xm, y0, z_ridge), (xm, y1, z_ridge)],
           uv, (-nx, 0, -nz), (0, -1, 0))
    _add_box_mesh(m, xm - 0.20, xm + 0.20, y0 - 0.05, y1 + 0.05, z_ridge + thick - 0.05, z_ridge + thick + 0.24)


def build_wooden_building_mesh():
    """Traditional Japanese wooden local station (国鉄ローカル木造駅舎):
    X -12..+12 (24 m), Y -12..0 (street at -12, tracks at 0), Z 0..7.6."""
    m = Mesh()
    # submesh 0: kawara gabled roof (main building + street-side entrance porch 車寄せ)
    m.submesh()
    _add_sloped_gable_x(m, -13.0, 13.0, -12.9, 0.9, 4.0, 7.1, 0.26)
    _add_sloped_gable_y(m, -3.8, 3.8, -15.4, -10.0, 3.55, 5.25, 0.20)

    # submesh 1: dark-brown weathered clapboard lower walls & timber posts/beams
    m.submesh()
    _add_box_mesh(m, -12.0, 12.0, -12.0, 0.0, 0.35, 2.05)  # lower clapboard wainscot
    # timber corner & bay posts, eaves fascia, and porch posts
    for xp in (-12.0, -6.0, -3.2, 3.2, 6.0, 12.0):
        _add_box_mesh(m, xp - 0.14, xp + 0.14, -12.08, -11.88, 0.35, 4.10)
        _add_box_mesh(m, xp - 0.14, xp + 0.14, -0.12, 0.08, 0.35, 4.10)
    for xp in (-3.3, 3.3):
        _add_box_mesh(m, xp - 0.16, xp + 0.16, -14.95, -14.63, 0.0, 3.60)  # porch timber pillars
        _add_box_mesh(m, xp - 0.12, xp + 0.12, -14.95, -11.90, 3.35, 3.60) # porch side beams
    _add_box_mesh(m, -3.5, 3.5, -14.95, -14.63, 3.35, 3.60)                # porch front beam
    # window mullions
    for xc in (-9.0, -4.6, 4.6, 9.0):
        _add_box_mesh(m, xc - 0.06, xc + 0.06, -12.10, -11.95, 1.30, 3.15)
        _add_box_mesh(m, xc - 0.06, xc + 0.06, -0.05, 0.10, 1.30, 3.15)

    # submesh 2: warm cream shikkui plaster upper walls & gable end triangles
    m.submesh()
    _add_box_mesh(m, -11.95, 11.95, -11.95, -0.05, 2.05, 4.10)  # upper plaster walls
    # stepped gable end triangles at X = +-11.95 & porch gable front at Y = -14.8
    for i in range(6):
        t0, t1 = i / 6.0, (i + 1) / 6.0
        za, zb = 4.05 + t0 * 3.0, 4.05 + t1 * 3.0
        half_y = 6.0 * (1.0 - (t0 + t1) / 2.0)
        _add_box_mesh(m, -11.95, 11.95, -6.0 - half_y, -6.0 + half_y, za, zb)
    for i in range(4):
        t0, t1 = i / 4.0, (i + 1) / 4.0
        za, zb = 3.55 + t0 * 1.65, 3.55 + t1 * 1.65
        half_x = 3.4 * (1.0 - (t0 + t1) / 2.0)
        _add_box_mesh(m, -half_x, half_x, -14.90, -14.65, za, zb)
    # classic white station nameplate signboard above porch
    _add_box_mesh(m, -2.2, 2.2, -15.05, -14.90, 3.65, 4.35)

    # submesh 3: warm-lit wooden-framed windows & sliding entrance doors
    m.submesh()
    for xa, xb in ((-10.6, -7.4), (-5.4, -3.8), (3.8, 5.4), (7.4, 10.6)):
        _add_box_mesh(m, xa, xb, -12.06, -11.90, 1.35, 3.10)
        _add_box_mesh(m, xa, xb, -0.10, 0.06, 1.35, 3.10)
    _add_box_mesh(m, -2.4, 2.4, -12.06, -11.88, 0.35, 3.20)  # street main sliding doors
    _add_box_mesh(m, -2.4, 2.4, -0.12, 0.06, 0.35, 3.20)     # track-side ticket gate doors

    # submesh 4: concrete foundation plinth & entrance step
    m.submesh()
    _add_box_mesh(m, -12.15, 12.15, -12.15, 0.15, 0.0, 0.35)
    _add_box_mesh(m, -3.6, 3.6, -15.1, -12.0, 0.0, 0.18)
    return m


def build_suburban_building_mesh():
    """Compact modern Japanese suburban station (郊外モダン駅舎, 2-story):
    X -16..+16 (32 m), Y -14..0 (street at -14, tracks at 0), Z 0..10.6."""
    m = Mesh()
    # submesh 0: off-white architectural ALC walls (2F flanking wings & canopy fascia)
    m.submesh()
    _add_box_mesh(m, -16.0, 16.0, -14.0, 0.0, 4.2, 8.8)      # main 2F body
    _add_box_mesh(m, -16.0, 16.0, -17.0, -13.8, 3.85, 4.20)  # wide entrance canopy fascia

    # submesh 1: warm vertical cedar wood louver screen on 2F center & 1F accent walls
    m.submesh()
    for i in range(21):
        xl = -6.5 + i * (13.0 / 20.0)
        _add_box_mesh(m, xl - 0.10, xl + 0.10, -14.22, -13.95, 4.35, 8.65)
    for xa, xb in ((-15.6, -13.2), (13.2, 15.6)):
        _add_box_mesh(m, xa, xb, -14.05, -13.3, 0.20, 4.20)

    # submesh 2: matte dark charcoal steel frames, 1F piers, mullions & canopy underside
    m.submesh()
    _add_box_mesh(m, -15.8, 15.8, -12.6, -0.7, 0.0, 4.2)     # 1F interior core
    for xp in (-15.7, -9.0, -3.5, 3.5, 9.0, 15.7):
        _add_box_mesh(m, xp - 0.30, xp + 0.30, -14.0, -12.8, 0.0, 4.2)
    _add_box_mesh(m, -16.0, 16.0, -16.9, -13.8, 3.68, 3.85)  # canopy steel underside
    for xp in (-10.0, -3.5, 3.5, 10.0):
        _add_box_mesh(m, xp - 0.12, xp + 0.12, -16.4, -16.16, 0.0, 3.68)  # canopy columns
    _add_box_mesh(m, -13.2, 13.2, -13.15, -12.95, 3.00, 3.15)  # 1F transom
    for xm in (-11.2, -6.2, -1.2, 1.2, 6.2, 11.2):
        _add_box_mesh(m, xm - 0.07, xm + 0.07, -13.15, -12.95, 0.20, 4.10)

    # submesh 3: warm-lit 1F station lobby & storefront glass (street & track sides)
    m.submesh()
    for xa, xb in ((-13.1, -9.3), (-8.7, -3.8), (-3.2, 3.2), (3.8, 8.7), (9.3, 13.1)):
        _add_box_mesh(m, xa, xb, -13.10, -12.60, 0.20, 4.05)
    _add_box_mesh(m, -12.0, 12.0, -0.70, -0.15, 0.20, 3.90)  # track-side hall glazing

    # submesh 4: cool architectural glass (2F ribbon windows & center glazing behind louvers)
    m.submesh()
    _add_box_mesh(m, -6.5, 6.5, -14.08, -13.85, 4.6, 8.4)
    for xa, xb in ((-14.8, -7.8), (7.8, 14.8)):
        _add_box_mesh(m, xa, xb, -14.08, -13.85, 5.2, 7.8)
    _add_box_mesh(m, -13.0, 13.0, -0.15, 0.05, 5.2, 7.8)     # track-side 2F ribbon window

    # submesh 5: JR/modern emerald-green station sign accent on canopy
    m.submesh()
    _add_box_mesh(m, -4.5, 4.5, -17.08, -16.96, 3.88, 4.16)

    # submesh 6: overhanging flat dark-steel roof, HVAC unit & base plinth
    m.submesh()
    _add_box_mesh(m, -16.8, 16.8, -15.1, 0.6, 8.8, 9.55)
    _add_box_mesh(m, -6.0, 6.0, -10.0, -3.5, 9.55, 10.6)
    _add_box_mesh(m, -16.0, 16.0, -14.0, 0.0, 0.0, 0.20)
    return m


def build_small_building_assets():
    """Generate procedural Japanese wooden local & suburban modern small station buildings."""
    OUT.mkdir(parents=True, exist_ok=True)
    textures = {
        "jpst_bldg_wood_siding": tex_bldg_wood_siding(),
        "jpst_bldg_plaster": tex_bldg_plaster(),
        "jpst_bldg_kawara": tex_bldg_kawara(),
    }
    for name, tex in textures.items():
        write_texture_set(name, tex)
        (OUT / f"mat/{name}.mtl").write_text(MTL % {"n": name})
    build_wooden_building_mesh().write(OUT / "msh/jpst_bldg_wooden_lod0.msh")
    (OUT / "jpst_bldg_wooden.mdl").write_text(_simple_mdl(
        "jpst_bldg_wooden_lod0",
        ["jpst_bldg_kawara", "jpst_bldg_wood_siding", "jpst_bldg_plaster",
         "jpst_concourse_shop_window", "jpst_viaduct_concrete"],
        (-13.0, -15.4, 0.0), (13.0, 0.9, 7.7),
    ))
    build_suburban_building_mesh().write(OUT / "msh/jpst_bldg_suburban_lod0.msh")
    (OUT / "jpst_bldg_suburban.mdl").write_text(_simple_mdl(
        "jpst_bldg_suburban_lod0",
        ["jpst_bldg_alc", "jpst_under_shop_wood", "jpst_concourse_frame",
         "jpst_concourse_shop_window", "jpst_concourse_glass", "jpst_bldg_jr_green",
         "jpst_viaduct_concrete_dark"],
        (-16.8, -17.1, 0.0), (16.8, 0.6, 10.6),
    ))
    print("written small building assets into", OUT)


def main():
    import sys
    if "--concourse-only" in sys.argv:
        build_concourse_assets()
        return
    if "--viaduct-only" in sys.argv:
        build_viaduct_assets()
        return
    if "--building-only" in sys.argv:
        build_modern_building_assets()
        build_small_building_assets()
        return
    if "--small-buildings-only" in sys.argv:
        build_small_building_assets()
        return
    if "--rotary-only" in sys.argv:
        build_rotary_assets()
        return
    OUT.mkdir(parents=True, exist_ok=True)
    textures = {"jpst_platform_floor": tex_floor(), "jpst_platform_edge": tex_edge(),
                "jpst_platform_tactile": tex_yellow(),
                "jpst_platform_edge_jp": tex_edge_piece(),
                "jpst_platform_base_jp": tex_base_piece(),
                **({"jpst_roof_jp": tex_roof()} if ROOF_FBX.exists() else {}),
                **{f"jpst_{n}{suf}": tex_sign(f"{n}{suf}") for suf in SIGN_SETS for n in ("sign_hang", "track_sign_hang")
                   if (ROOT / f"model/{n}{suf}.fbx").exists()},
                "jpst_concourse_floor": tex_concourse(),
                "jpst_pdoor": tex_pdoor()}
    for name, tex in textures.items():
        write_texture_set(name, tex)
        (OUT / f"mat/{name}.mtl").write_text(MTL % {"n": name})
    build_concourse_assets()
    build_viaduct_assets()
    mt = ["jpst_platform_floor", "jpst_platform_edge", "jpst_platform_tactile"]
    if EDGE_FBX.exists():
        mt.append("jpst_platform_edge_jp")
        if BASE_FBX.exists():
            mt.append("jpst_platform_base_jp")
    for sides, suf in SIDE_SUFFIX.items():
        build_platform_mesh(sides=sides).write(OUT / f"msh/jpst_perron_5{suf}_lod0.msh")
        (OUT / f"jpst_perron_5{suf}.mdl").write_text(
            build_mdl(vanilla_mdl(), mt, f"jpst_perron_5{suf}_lod0") if suf else build_mdl(vanilla_mdl(), mt))
    # script x = -mesh y, so the stairs half of a 10 m platform (script x = -2.5) is at mesh y = +2.5
    for name, vname, stairs, half, yc in (
            ("jpst_perron_5_underpass", "perron_5", True, HALF, 0.0),
            ("jpst_perron_10", "perron_10", False, 5.0, 0.0),
            ("jpst_perron_10_underpass", "perron_10", True, 5.0, 2.5)):
        for sides, suf in SIDE_SUFFIX.items():
            build_platform_mesh(stairs, half, yc, sides).write(OUT / f"msh/{name}{suf}_lod0.msh")
            (OUT / f"{name}{suf}.mdl").write_text(build_mdl(
                vanilla_mdl(vname), mt, f"{name}{suf}_lod0", vname))
    build_stairwell_mesh().write(OUT / "msh/jpst_stairwell_lod0.msh")
    (OUT / "jpst_stairwell.mdl").write_text(build_stairwell_mdl("jpst_platform_edge"))
    build_deck_mesh().write(OUT / "msh/jpst_deck_lod0.msh")
    (OUT / "jpst_deck.mdl").write_text(build_deck_mdl())
    build_gate_mesh().write(OUT / "msh/jpst_gate_lod0.msh")
    (OUT / "jpst_gate.mdl").write_text(build_gate_mdl())
    for name, half in (("jpst_pdoor_5", HALF), ("jpst_pdoor_10", 5.0)):
        for sides, suf in SIDE_SUFFIX.items():
            if not any(sides):
                continue
            build_pdoor_mesh(half, sides).write(OUT / f"msh/{name}{suf}_lod0.msh")
            (OUT / f"{name}{suf}.mdl").write_text(build_pdoor_mdl(name + suf, half, sides))
    if ROOF_FBX.exists():
        build_roof_mesh().write(OUT / "msh/jpst_roof_jp_lod0.msh")
        (OUT / "jpst_roof_jp.mdl").write_text(build_mdl(vanilla_mdl(), ["jpst_roof_jp"], "jpst_roof_jp_lod0"))
    for suf in SIGN_SETS:
        for n, half, labels in (("sign_hang", 0.9, None), ("track_sign_hang", 0.3, track_sign_labels())):
            fbx = ROOT / f"model/{n}{suf}.fbx"
            if fbx.exists():
                build_sign_mesh(fbx).write(OUT / f"msh/jpst_{n}{suf}_lod0.msh")
                (OUT / f"jpst_{n}{suf}.mdl").write_text(build_sign_mdl(f"jpst_{n}{suf}", half, labels))
    print("written", OUT)


if __name__ == "__main__":
    main()
