"""Build and render a photoreal takoyaki in Blender (Cycles), for Takomic's icon and orb.

Run:
  blender -b --factory-startup -P tools/blender_takoyaki.py -- <out_dir> [--quick] [--only still|raw|loop]

Outputs (transparent PNGs):
  cooked.png        hot takoyaki with glossy sauce, mayo, aonori, katsuobushi
  raw.png           plain batter ball (mic OFF)
  loop/####.png     48-frame loop of the katsuobushi dancing (mic ON)
"""

import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector, noise

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = os.path.abspath(argv[0] if argv else "takoyaki_blender")
QUICK = "--quick" in argv
ONLY = argv[argv.index("--only") + 1] if "--only" in argv else "all"
os.makedirs(OUT, exist_ok=True)

SQUASH = 0.93          # takoyaki sit slightly flattened
R_BALL = 1.0
LOOP = 48
SPIN = 60              # turntable frames (6 degrees each) for swiping the takoyaki round
FRAME = "1" if ONLY in ("spin", "rawspin", "export") else "frame"   # katsuobushi hold still while spinning

random.seed(7)


# ---------------------------------------------------------------- helpers
def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def principled(name):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    return m, nt, nt.nodes["Principled BSDF"]


def set_in(bsdf, key, value):
    if key in bsdf.inputs:
        bsdf.inputs[key].default_value = value


def link(nt, a, b):
    nt.links.new(a, b)


def surface_z(x, y, r=R_BALL):
    return SQUASH * math.sqrt(max(0.0, r * r - x * x - y * y))


# ---------------------------------------------------------------- materials
def mat_crust(raw=False):
    m, nt, b = principled("Crust")
    tc = nt.nodes.new("ShaderNodeTexCoord")
    n1 = nt.nodes.new("ShaderNodeTexNoise")
    n1.inputs["Scale"].default_value = 4.0
    n1.inputs["Detail"].default_value = 10.0
    n1.inputs["Roughness"].default_value = 0.62
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = ramp.color_ramp.elements
    if True:   # OFF state is the same grilled ball, just without sauce and toppings
        els[0].color = (0.22, 0.065, 0.008, 1)      # crispy dark patches
        els[0].position = 0.30
        els[1].color = (0.90, 0.42, 0.06, 1)        # golden brown
        els[1].position = 0.70
        mid = els.new(0.48)
        mid.color = (0.66, 0.24, 0.025, 1)
    link(nt, tc.outputs["Object"], n1.inputs["Vector"])
    link(nt, n1.outputs["Fac"], ramp.inputs["Fac"])
    # crispy-but-oily surface
    n2 = nt.nodes.new("ShaderNodeTexNoise")
    n2.inputs["Scale"].default_value = 28.0
    n2.inputs["Detail"].default_value = 8.0
    link(nt, tc.outputs["Object"], n2.inputs["Vector"])
    bump = nt.nodes.new("ShaderNodeBump")
    link(nt, bump.outputs["Normal"], b.inputs["Normal"])
    set_in(b, "Subsurface Radius", (0.05, 0.03, 0.02))
    if raw:
        link(nt, ramp.outputs["Color"], b.inputs["Base Color"])
        bump.inputs["Strength"].default_value = 0.35
        link(nt, n2.outputs["Fac"], bump.inputs["Height"])
        set_in(b, "Roughness", 0.42)
        set_in(b, "Coat Weight", 0.15)
        set_in(b, "Coat Roughness", 0.3)
        set_in(b, "Subsurface Weight", 0.08)
        return m

    # Sauce painted onto the same surface, so it follows every lump of the ball.
    def math_(op, a, b_=None, c=None, clamp=False):
        n = nt.nodes.new("ShaderNodeMath")
        n.operation = op
        n.use_clamp = clamp
        for i, v in enumerate((a, b_, c)):
            if v is None:
                continue
            if isinstance(v, (int, float)):
                n.inputs[i].default_value = v
            else:
                link(nt, v, n.inputs[i])
        return n.outputs[0]

    def lerp(a, b_, t):
        return math_("ADD", a, math_("MULTIPLY", math_("SUBTRACT", b_, a), t))

    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    link(nt, tc.outputs["Object"], sep.inputs[0])
    ang = math_("ARCTAN2", sep.outputs["Y"], sep.outputs["X"])
    d1 = math_("MULTIPLY", math_("POWER", math_("MAXIMUM", math_("SINE", math_("MULTIPLY_ADD", ang, 5, 1.3)), 0), 30), 0.30)
    d2 = math_("MULTIPLY", math_("POWER", math_("MAXIMUM", math_("SINE", math_("MULTIPLY_ADD", ang, 9, 0.2)), 0), 40), 0.14)
    d3 = math_("MULTIPLY", math_("POWER", math_("MAXIMUM", math_("SINE", math_("MULTIPLY_ADD", ang, 3, 2.4)), 0), 8), 0.08)
    wob = nt.nodes.new("ShaderNodeTexNoise")
    wob.inputs["Scale"].default_value = 3.4
    wob.inputs["Detail"].default_value = 6.0
    link(nt, tc.outputs["Object"], wob.inputs["Vector"])
    edge = math_("SUBTRACT", math_("MULTIPLY_ADD", wob.outputs["Fac"], 1.0, -0.12), math_("ADD", math_("ADD", d1, d2), d3))
    mask = math_("MULTIPLY_ADD", math_("SUBTRACT", sep.outputs["Z"], edge), 1 / 0.012, 0.5, clamp=True)
    mask = math_("MULTIPLY", mask, mask)            # rounded lip at the sauce edge

    sauce_n = nt.nodes.new("ShaderNodeTexNoise")
    sauce_n.inputs["Scale"].default_value = 9.0
    link(nt, tc.outputs["Object"], sauce_n.inputs["Vector"])
    sauce_ramp = nt.nodes.new("ShaderNodeValToRGB")
    sauce_ramp.color_ramp.elements[0].color = (0.060, 0.014, 0.004, 1)
    sauce_ramp.color_ramp.elements[1].color = (0.150, 0.042, 0.010, 1)
    link(nt, sauce_n.outputs["Fac"], sauce_ramp.inputs["Fac"])
    mix = nt.nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    link(nt, mask, mix.inputs[0])
    link(nt, ramp.outputs["Color"], mix.inputs[6])
    link(nt, sauce_ramp.outputs["Color"], mix.inputs[7])
    link(nt, mix.outputs[2], b.inputs["Base Color"])
    link(nt, lerp(0.46, 0.22, mask), b.inputs["Roughness"])
    link(nt, lerp(0.05, 0.35, mask), b.inputs["Coat Weight"])
    link(nt, lerp(0.35, 0.14, mask), b.inputs["Coat Roughness"])
    link(nt, lerp(0.08, 0.0, mask), b.inputs["Subsurface Weight"])
    # crust texture fades under the sauce; the sauce edge stands up as a lip
    h = math_("ADD", math_("MULTIPLY", n2.outputs["Fac"], math_("SUBTRACT", 1.0, mask)),
              math_("ADD", math_("MULTIPLY", mask, 0.5),math_("MULTIPLY", sauce_n.outputs["Fac"], math_("MULTIPLY", mask, 0.15))))
    link(nt, h, bump.inputs["Height"])
    bump.inputs["Strength"].default_value = 0.6
    bump.inputs["Distance"].default_value = 0.02
    return m


def mat_sauce():
    m, nt, b = principled("Sauce")
    set_in(b, "Base Color", (0.030, 0.008, 0.003, 1))
    set_in(b, "Roughness", 0.16)
    set_in(b, "Coat Weight", 0.45)
    set_in(b, "Coat Roughness", 0.10)
    set_in(b, "Specular IOR Level", 0.5)
    tc = nt.nodes.new("ShaderNodeTexCoord")
    nz = nt.nodes.new("ShaderNodeTexNoise")
    nz.inputs["Scale"].default_value = 12.0
    link(nt, tc.outputs["Object"], nz.inputs["Vector"])
    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.08
    link(nt, nz.outputs["Fac"], bump.inputs["Height"])
    link(nt, bump.outputs["Normal"], b.inputs["Normal"])
    return m


def mat_mayo():
    m, _, b = principled("Mayo")
    set_in(b, "Base Color", (0.97, 0.88, 0.60, 1))
    set_in(b, "Roughness", 0.32)
    set_in(b, "Subsurface Weight", 0.5)
    set_in(b, "Subsurface Radius", (0.06, 0.05, 0.03))
    set_in(b, "Coat Weight", 0.3)
    return m


def mat_aonori():
    m, _, b = principled("Aonori")
    set_in(b, "Base Color", (0.09, 0.30, 0.035, 1))
    set_in(b, "Roughness", 0.55)
    m.use_backface_culling = False
    return m


def mat_katsuobushi():
    """Thin, fluffy shavings: pink-beige with reddish grain, light shines through."""
    m = bpy.data.materials.new("Katsuobushi")
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    pr = nt.nodes.new("ShaderNodeBsdfPrincipled")
    tr = nt.nodes.new("ShaderNodeBsdfTranslucent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    tc = nt.nodes.new("ShaderNodeTexCoord")
    mp = nt.nodes.new("ShaderNodeMapping")            # stretch noise into fibres along the length
    mp.inputs["Scale"].default_value = (1.5, 30.0, 1.0)
    link(nt, tc.outputs["UV"], mp.inputs["Vector"])
    wave = nt.nodes.new("ShaderNodeTexNoise")
    wave.inputs["Scale"].default_value = 3.0
    wave.inputs["Detail"].default_value = 8.0
    wave.inputs["Roughness"].default_value = 0.6
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].color = (0.55, 0.28, 0.16, 1)   # reddish-brown fibre
    ramp.color_ramp.elements[0].position = 0.30
    ramp.color_ramp.elements[1].color = (0.93, 0.74, 0.55, 1)   # pale tan
    ramp.color_ramp.elements[1].position = 0.62
    ramp.color_ramp.elements[1].position = 0.75
    link(nt, mp.outputs["Vector"], wave.inputs["Vector"])
    link(nt, wave.outputs["Fac"], ramp.inputs["Fac"])
    link(nt, ramp.outputs["Color"], pr.inputs["Base Color"])
    set_in(pr, "Roughness", 0.6)
    set_in(pr, "Subsurface Weight", 0.25)
    tr.inputs["Color"].default_value = (1.0, 0.70, 0.45, 1)
    mix.inputs["Fac"].default_value = 0.70
    link(nt, pr.outputs["BSDF"], mix.inputs[1])
    link(nt, tr.outputs["BSDF"], mix.inputs[2])
    link(nt, mix.outputs["Shader"], out.inputs["Surface"])
    m.use_backface_culling = False
    return m


# ---------------------------------------------------------------- geometry
def make_ball(mat):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=160, ring_count=80, radius=R_BALL)
    ball = bpy.context.object
    ball.name = "Ball"
    # lumpy, home-made shape
    me = ball.data
    for v in me.vertices:
        p = v.co
        n = noise.noise(p * 2.2) * 0.035 + noise.noise(p * 7.0) * 0.008
        v.co = p * (1 + n)
        v.co.z *= SQUASH
    bpy.ops.object.shade_smooth()
    me.materials.append(mat)
    return ball


def make_sauce(mat):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=160, ring_count=80, radius=R_BALL * 1.018)
    s = bpy.context.object
    s.name = "Sauce"
    bm = bmesh.new()
    bm.from_mesh(s.data)
    kill = []
    for v in bm.verts:
        p = v.co
        ang = math.atan2(p.y, p.x)
        edge = 0.36 + 0.10 * noise.noise(Vector((math.cos(ang) * 2, math.sin(ang) * 2, 0.5)))
        # a few drips running down the sides
        drip = max(0.0, math.sin(ang * 4 + 1.3)) ** 10 * 0.42 + max(0.0, math.sin(ang * 7 + 0.2)) ** 16 * 0.2
        if p.z < edge - drip:
            kill.append(v)
    bmesh.ops.delete(bm, geom=kill, context="VERTS")
    for v in bm.verts:
        v.co.z *= SQUASH
        v.co *= 1 + noise.noise(v.co * 6) * 0.004
    bm.to_mesh(s.data)
    bm.free()
    sol = s.modifiers.new("thick", "SOLIDIFY")
    sol.thickness = 0.022
    sol.offset = 1
    sub = s.modifiers.new("smooth", "SUBSURF")
    sub.levels = 1
    sub.render_levels = 2
    bpy.ops.object.shade_smooth()
    s.data.materials.append(mat)
    return s


def make_mayo(mat):
    objs = []
    rnd = random.Random(3)
    for angle, count in ((math.radians(32), 6), (math.radians(-38), 5)):
        dx, dy = math.cos(angle), math.sin(angle)
        px, py = -dy, dx
        for k in range(count):
            off = (k - (count - 1) / 2) * 0.21 + rnd.uniform(-0.03, 0.03)
            phase = rnd.uniform(0, 6.28)
            pts = []
            for i in range(120):
                s = (i / 119 - 0.5) * 2.0
                wob = 0.035 * math.sin(s * 11 + phase) + 0.015 * math.sin(s * 27 + phase * 2)
                x = dx * s + px * (off + wob)
                y = dy * s + py * (off + wob)
                if x * x + y * y > 0.62 ** 2:
                    if pts:
                        break
                    continue
                pts.append((x, y))
            if len(pts) < 4:
                continue
            cu = bpy.data.curves.new("mayo", "CURVE")
            cu.dimensions = "3D"
            cu.bevel_depth = 0.034            # squeezed-bottle line
            cu.bevel_resolution = 6
            cu.use_fill_caps = True
            sp = cu.splines.new("NURBS")
            sp.points.add(len(pts) - 1)
            for j, (x, y) in enumerate(pts):
                z = surface_z(x, y, R_BALL * 1.018) + 0.022
                sp.points[j].co = (x, y, z, 1)
                sp.points[j].radius = 0.8 + 0.45 * (0.5 + 0.5 * math.sin(j * 0.35 + phase))
            sp.use_endpoint_u = True
            sp.order_u = 4
            ob = bpy.data.objects.new("Mayo", cu)
            bpy.context.collection.objects.link(ob)
            ob.data.materials.append(mat)
            objs.append(ob)
    return objs


def make_aonori(mat, count=900):
    # one irregular flake mesh, instanced
    bm = bmesh.new()
    verts = []
    rnd = random.Random(9)
    for i in range(7):
        a = i / 7 * math.tau
        r = rnd.uniform(0.6, 1.0)
        verts.append(bm.verts.new((math.cos(a) * r, math.sin(a) * r, 0)))
    bm.faces.new(verts)
    me = bpy.data.meshes.new("aonori")
    bm.to_mesh(me)
    bm.free()
    me.materials.append(mat)
    objs = []
    for i in range(count):
        rr = math.sqrt(rnd.random()) * 0.80
        a = rnd.uniform(0, math.tau)
        x, y = rr * math.cos(a), rr * math.sin(a)
        z = surface_z(x, y, R_BALL * 1.018) + 0.028
        ob = bpy.data.objects.new("Aonori", me)
        bpy.context.collection.objects.link(ob)
        ob.location = (x, y, z)
        nrm = Vector((x, y, z / SQUASH)).normalized()
        ob.rotation_mode = "QUATERNION"
        ob.rotation_quaternion = Vector((0, 0, 1)).rotation_difference(nrm) @ \
            Matrix.Rotation(rnd.uniform(0, math.tau), 4, "Z").to_quaternion()
        s = rnd.uniform(0.016, 0.034)
        ob.scale = (s, s * rnd.uniform(0.6, 1.0), s)
        objs.append(ob)
    return objs


def make_flake(mat, seed, length, width):
    """A curled, rippled, torn shaving as a thin double-sided sheet."""
    rnd = random.Random(seed)
    bpy.ops.mesh.primitive_grid_add(x_subdivisions=90, y_subdivisions=24, size=1)
    ob = bpy.context.object
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    uv = bm.loops.layers.uv.verify()
    ph = [rnd.uniform(0, math.tau) for _ in range(5)]
    curl = rnd.uniform(1.0, 2.4)
    bend = rnd.choice([-1.0, -1.0, -0.6, 0.8])    # mostly drape down over the ball, some lift
    flat = {v.index: (v.co.x + 0.5, v.co.y + 0.5) for v in bm.verts}
    for v in bm.verts:
        u = v.co.x + 0.5            # 0..1 along
        t = v.co.y * 2              # -1..1 across
        y = t * width / 2
        # ripples + cup + twist
        z = (0.10 * math.sin(u * math.tau * 2.2 + ph[0]) + 0.035 * math.sin(u * math.tau * 6 + ph[1])) * width \
            + 0.35 * width * t * t + 0.25 * width * t * math.sin(u * math.tau * 1.2 + ph[2])
        # crinkles: shaved fish is never flat
        z += width * (0.09 * noise.noise(Vector((u * 7, t * 1.5, seed))) +
                      0.035 * noise.noise(Vector((u * 22, t * 5, seed + 3))))
        # roll the whole sheet into a loose curl along its length
        ang = (u - 0.5) * curl
        rr = length / curl
        cx, cz = math.sin(ang) * rr, (1 - math.cos(ang)) * rr
        v.co = Vector((cx, y, bend * cz + z))
    for f in bm.faces:
        for l in f.loops:
            l[uv].uv = flat[l.vert.index]
    # torn edges: drop faces along the border by noise
    kill = []
    for f in bm.faces:
        lu = [l[uv].uv for l in f.loops]
        u = sum(p[0] for p in lu) / len(lu)
        t = sum(p[1] for p in lu) / len(lu) * 2 - 1
        edge = abs(t) + 0.16 * (noise.noise(Vector((u * 5 + seed, t * 2, seed))) + 0.5) \
            + (0.35 if (u < 0.04 or u > 0.96) else 0)
        if edge > 1.08:
            kill.append(f)
    bmesh.ops.delete(bm, geom=kill, context="FACES")
    bm.to_mesh(ob.data)
    bm.free()
    sub = ob.modifiers.new("smooth", "SUBSURF")
    sub.levels = 1
    sub.render_levels = 1
    bpy.ops.object.shade_smooth()
    ob.data.materials.append(mat)
    return ob


def make_katsuobushi(mat, n=11):
    flakes = []
    rnd = random.Random(21)
    for i in range(n):
        ln = rnd.uniform(0.40, 0.66)
        wd = rnd.uniform(0.17, 0.27)
        f = make_flake(mat, i + 1, ln, wd)
        rr = 0.10 + math.sqrt(rnd.random()) * 0.40
        a = i / n * math.tau + rnd.uniform(-0.3, 0.3)
        x, y = rr * math.cos(a), rr * math.sin(a) + 0.14   # sit a little towards the back
        y = min(y, 0.6)
        f.location = (x, y, surface_z(x, y, R_BALL * 1.018) + 0.04 + rnd.uniform(0, 0.04))
        # lie roughly along the surface, tilted with it
        tilt_x = -math.asin(max(-1, min(1, y))) * 0.6
        tilt_y = math.asin(max(-1, min(1, x))) * 0.6
        f.rotation_euler = (tilt_x + rnd.uniform(-0.3, 0.3), tilt_y + rnd.uniform(-0.3, 0.3), rnd.uniform(0, math.tau))
        # dance: drivers so frames 1..LOOP form a seamless loop
        for axis, amp in ((0, 0.28), (1, 0.18)):
            d = f.driver_add("rotation_euler", axis).driver
            base = f.rotation_euler[axis]
            ph = rnd.uniform(0, math.tau)
            d.expression = f"{base:.4f} + {amp} * sin({FRAME} / {LOOP} * 6.28318 * {rnd.choice([1, 2])} + {ph:.3f})"
        dz = f.driver_add("location", 2).driver
        dz.expression = f"{f.location.z:.4f} + 0.012 * sin({FRAME} / {LOOP} * 6.28318 + {rnd.uniform(0, 6.28):.3f})"
        flakes.append(f)
    return flakes


# ---------------------------------------------------------------- scene
def scene_setup(size):
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    prefs = bpy.context.preferences.addons["cycles"].preferences
    for backend in ("OPTIX", "CUDA"):
        try:
            prefs.compute_device_type = backend
            prefs.get_devices()
            if any(d.type == backend for d in prefs.devices):
                for d in prefs.devices:
                    d.use = d.type == backend
                sc.cycles.device = "GPU"
                break
        except (TypeError, ValueError, RuntimeError, OSError) as error:
            print(f"Cycles {backend} unavailable: {error}")
    sc.cycles.samples = 64 if QUICK else 384
    sc.cycles.use_denoising = True
    sc.render.film_transparent = True
    sc.render.resolution_x = sc.render.resolution_y = size
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGBA"
    sc.view_settings.view_transform = "AgX"
    sc.view_settings.look = "AgX - Punchy"
    sc.view_settings.exposure = -1.3
    sc.frame_start, sc.frame_end = 1, LOOP
    world = bpy.data.worlds.new("w")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.02, 0.025, 0.04, 1)
    world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.6
    sc.world = world

    def area(name, loc, energy, size, color, glossy=True, diffuse=True, shape="DISK"):
        ld = bpy.data.lights.new(name, "AREA")
        ld.shape = shape
        ld.energy = energy
        ld.size = size
        if shape == "RECTANGLE":
            ld.size_y = size * 0.35
        ld.color = color
        ob = bpy.data.objects.new(name, ld)
        bpy.context.collection.objects.link(ob)
        ob.location = loc
        ob.rotation_euler = (Vector((0, 0, 0.3)) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
        ob.visible_glossy = glossy
        ob.visible_diffuse = diffuse

    area("key", (-3.4, -2.2, 4.4), 1000, 3.5, (1.0, 0.88, 0.74))  # soft window light
    area("rim", (2.6, 3.2, 2.4), 600, 2.5, (1.0, 0.78, 0.58))     # warm back light
    area("fill", (3.4, -2.4, 1.2), 220, 4.0, (0.85, 0.90, 1.0), glossy=False)
    # reflection-only windows placed so their glints land on the visible sauce
    area("glint_r", (3.8, -4.0, 1.9), 260, 1.4, (1.0, 0.96, 0.92), diffuse=False, shape="RECTANGLE")
    area("glint_l", (-4.8, -3.1, 1.7), 160, 1.0, (1.0, 0.94, 0.88), diffuse=False, shape="RECTANGLE")

    cam_d = bpy.data.cameras.new("cam")
    cam_d.lens = 85
    cam = bpy.data.objects.new("cam", cam_d)
    bpy.context.collection.objects.link(cam)
    cam.location = (0, -5.3, 5.1)
    cam.rotation_euler = (Vector((0, 0, 0.18)) - cam.location).to_track_quat("-Z", "Y").to_euler()
    sc.camera = cam
    # soft contact shadow catcher
    bpy.ops.mesh.primitive_plane_add(size=8, location=(0, 0, -SQUASH * 0.98))
    plane = bpy.context.object
    plane.is_shadow_catcher = True


def render(path):
    bpy.context.scene.render.filepath = path
    bpy.ops.render.render(write_still=True)


def build(raw=False):
    reset()
    scene_setup(512 if QUICK else 1024)
    ball = make_ball(mat_crust(raw))
    extras = []
    if not raw:
        extras += make_mayo(mat_mayo())
        extras += make_aonori(mat_aonori())
        extras += make_katsuobushi(mat_katsuobushi())
    return ball, extras


# ---------------------------------------------------------------- icon props
def mat_wood(pale=True):
    m, nt, b = principled("Wood")
    tc = nt.nodes.new("ShaderNodeTexCoord")
    mp = nt.nodes.new("ShaderNodeMapping")
    mp.inputs["Scale"].default_value = (1.0, 14.0, 1.0)
    wave = nt.nodes.new("ShaderNodeTexNoise")
    wave.inputs["Scale"].default_value = 2.5
    wave.inputs["Detail"].default_value = 6.0
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].color = (0.50, 0.33, 0.17, 1) if pale else (0.35, 0.20, 0.09, 1)
    ramp.color_ramp.elements[1].color = (0.86, 0.68, 0.44, 1) if pale else (0.62, 0.40, 0.20, 1)
    link(nt, tc.outputs["Object"], mp.inputs["Vector"])
    link(nt, mp.outputs["Vector"], wave.inputs["Vector"])
    link(nt, wave.outputs["Fac"], ramp.inputs["Fac"])
    link(nt, ramp.outputs["Color"], b.inputs["Base Color"])
    set_in(b, "Roughness", 0.7)
    return m


def make_boat():
    """A shallow kyogi (thin wood) boat the takoyaki sit in."""
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co.x *= 4.7
        v.co.y *= 4.5
        v.co.z *= 0.55
        if v.co.z > 0:      # flared sides
            v.co.x *= 1.08
            v.co.y *= 1.10
    top = next(f for f in bm.faces if f.normal.z > 0.9)
    bmesh.ops.inset_individual(bm, faces=[top], thickness=0.07)
    bmesh.ops.translate(bm, verts=top.verts, vec=(0, 0, -0.42))
    me = bpy.data.meshes.new("boat")
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new("Boat", me)
    bpy.context.collection.objects.link(ob)
    ob.location = (0, 0, -SQUASH * 0.98 + 0.2)
    bev = ob.modifiers.new("bevel", "BEVEL")
    bev.width = 0.03
    bev.segments = 3
    ob.data.materials.append(mat_wood(pale=True))
    return ob


def group(objs, loc=(0, 0, 0), rot_z=0.0, name="G"):
    e = bpy.data.objects.new(name, None)
    bpy.context.collection.objects.link(e)
    for o in objs:
        o.parent = e
    e.location = loc
    e.rotation_euler = (0, 0, rot_z)
    return e


def spin(objs, frames):
    """Turn the takoyaki (not the lights) once around its vertical axis over `frames` frames,
    ending one step short of the start so the loop is seamless."""
    e = group(objs, name="Spin")
    sc = bpy.context.scene
    sc.frame_start, sc.frame_end = 1, frames
    e.rotation_euler = (0, 0, 0)
    e.keyframe_insert("rotation_euler", index=2, frame=1)
    e.rotation_euler = (0, 0, -math.tau)
    e.keyframe_insert("rotation_euler", index=2, frame=frames + 1)
    for fc in e.animation_data.action.fcurves:
        for k in fc.keyframe_points:
            k.interpolation = "LINEAR"


def render_anim(dirname, res, samples):
    sc = bpy.context.scene
    sc.render.resolution_x = sc.render.resolution_y = res
    sc.cycles.samples = samples
    sc.render.filepath = os.path.join(OUT, dirname, "")
    bpy.ops.render.render(animation=True)


if ONLY in ("all", "still"):
    build(False)
    bpy.context.scene.frame_set(1)
    render(os.path.join(OUT, "cooked.png"))
if ONLY in ("all", "raw"):
    build(True)
    render(os.path.join(OUT, "raw.png"))
if ONLY in ("all", "loop"):
    build(False)
    render_anim("loop", 384 if QUICK else 720, 48 if QUICK else 128)
if ONLY in ("all", "spin"):
    ball, extras = build(False)
    spin([ball] + extras, SPIN)
    render_anim("spin", 384 if QUICK else 720, 48 if QUICK else 128)
if ONLY in ("all", "rawspin"):
    ball, extras = build(True)
    spin([ball] + extras, SPIN)
    render_anim("rawspin", 384 if QUICK else 720, 48 if QUICK else 96)
if ONLY in ("icon", "icon_single"):
    # one ball, close up
    ball, extras = build(False)
    bpy.context.scene.frame_set(1)
    render(os.path.join(OUT, "icon_single.png"))
if ONLY in ("icon", "icon_boat"):
    # three in a boat, the classic street-stall serving
    ball, extras = build(False)
    bpy.context.scene.frame_set(1)
    objs = [ball] + extras
    group(objs, loc=(1.04, -0.98, 0), rot_z=0.4, name="A")
    copies = []
    for loc, rz in (((-1.04, -0.98, 0), 2.2), ((-1.04, 1.02, 0), 4.1), ((1.04, 1.02, 0), 5.3)):
        dup = []
        for o in objs:
            c = o.copy()
            if o.data is not None:
                c.data = o.data
            bpy.context.collection.objects.link(c)
            c.parent = None
            c.matrix_world = o.matrix_world.copy()
            dup.append(c)
        g = group([], name="B")
        for c in dup:
            c.parent = g
            c.matrix_parent_inverse = bpy.data.objects["A"].matrix_world.inverted()
        g.location = loc
        g.rotation_euler = (0, 0, rz)
    make_boat()
    sc = bpy.context.scene
    cam = sc.camera
    cam.data.lens = 60
    cam.location = (0, -8.4, 8.6)
    cam.rotation_euler = (Vector((0, -0.1, 0.0)) - cam.location).to_track_quat("-Z", "Y").to_euler()
    render(os.path.join(OUT, "icon_boat.png"))
# ---------------------------------------------------------------- real-time model for the app
def select_only(objs):
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]


def bake_ball(ball, prefix, w=2048):
    """Bake the ball's painted shader (crust and sauce) to colour, roughness and normal maps."""
    sc = bpy.context.scene
    sc.cycles.samples = 16
    sc.render.bake.margin = 8
    sc.render.bake.use_pass_direct = False
    sc.render.bake.use_pass_indirect = False
    sc.render.bake.use_pass_color = True
    nt = ball.data.materials[0].node_tree
    os.makedirs(os.path.join(OUT, "model"), exist_ok=True)
    for kind, name in (("DIFFUSE", "color"), ("ROUGHNESS", "rough"), ("NORMAL", "normal")):
        img = bpy.data.images.new(f"{prefix}_{name}", w, w // 2)
        if kind != "DIFFUSE":
            img.colorspace_settings.name = "Non-Color"
        node = nt.nodes.new("ShaderNodeTexImage")
        node.image = img
        nt.nodes.active = node
        select_only([ball])
        bpy.ops.object.bake(type=kind)
        img.filepath_raw = os.path.join(OUT, "model", f"{prefix}_{name}.png")
        img.file_format = "PNG"
        img.save()
        nt.nodes.remove(node)


def join(objs, name):
    select_only(objs)
    bpy.ops.object.make_single_user(object=True, obdata=True)
    bpy.ops.object.convert(target="MESH")
    if len(objs) > 1:
        bpy.ops.object.join()
    o = bpy.context.view_layer.objects.active
    o.name = name
    return o


if ONLY == "export":
    ball, extras = build(False)
    bpy.context.scene.frame_set(1)
    bake_ball(ball, "cooked")
    for o in list(bpy.data.objects):          # drivers would keep the flakes moving; freeze them
        o.animation_data_clear()
    mayos = [o for o in extras if o.name.startswith("Mayo")]
    noris = [o for o in extras if o.name.startswith("Aonori")]
    flakes = [o for o in extras if o.name.startswith("Plane") or o.name.startswith("Grid")]
    for m in mayos:                       # light enough to draw live on a phone
        m.data.resolution_u = 2
        m.data.bevel_resolution = 2
    for f in flakes:
        for mod in list(f.modifiers):
            f.modifiers.remove(mod)
    mayo = join(mayos, "Mayo")
    aonori = join(noris, "Aonori")
    for i, f in enumerate(flakes):
        select_only([f])
        bpy.ops.object.convert(target="MESH")
        f.name = f"Flake_{i:02d}"
    ball.name = "Ball"
    for o in [ball, mayo, aonori] + flakes:
        o.data.name = o.name
    for o in [ball, mayo, aonori] + flakes:
        print("MESH", o.name, len(o.data.vertices), len(o.data.polygons))
    select_only([ball, mayo, aonori] + flakes)
    bpy.ops.wm.usd_export(filepath=os.path.join(OUT, "model", "takoyaki.usdc"),
                          selected_objects_only=True, export_materials=False, export_animation=False,
                          export_uvmaps=True, export_normals=True,
                          convert_orientation=True, export_global_forward_selection="NEGATIVE_Z",
                          export_global_up_selection="Y")
    ball2, _ = build(True)
    bake_ball(ball2, "raw")
print("DONE", OUT)
