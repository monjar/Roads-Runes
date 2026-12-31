"""Stands layout.py's board up and photographs it. Blender 5.

    Blender -b --factory-startup --python ios/Tools/store_art/render.py -- LAYOUT.json OUT.png header|search [share of full size] [samples]
"""
import collections, json, math, os, sys

import bpy
from mathutils import Vector

src, dst, view, *rest = sys.argv[sys.argv.index("--") + 1:]
share, samples = float(rest[0]) if rest else 1, int(rest[1]) if len(rest) > 1 else 128
data = json.load(open(src))
VIEWS = {  # width, height, how far, where it looks, field across in degrees, lean above the ground
    "header": (3840, 1646, 26, (0, -.35, 1.0), 29.8, 33),
    "search": (3840, 2560, 26, (0, -.35, .80), 23, 33),
}
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene


def paint(color, shiny=0, cache={}):
    key = (color, shiny)
    if key not in cache:
        m = bpy.data.materials.new(color); m.use_nodes = True; b = m.node_tree.nodes["Principled BSDF"]
        lin = [((c / 255) / 12.92 if c / 255 <= .04045 else ((c / 255 + .055) / 1.055) ** 2.4) for c in bytes.fromhex(color)]
        b.inputs["Base Color"].default_value = (*lin, 1); b.inputs["Roughness"].default_value = .22 if shiny else .62
        b.inputs["Specular IOR Level"].default_value = .5 if shiny else .25
        cache[key] = m
    return cache[key]


def plate(rings, z0, z1, color, bevel=0, shiny=0, parent=None):
    c = bpy.data.curves.new("plate", "CURVE"); c.dimensions = "2D"; c.fill_mode = "BOTH"
    c.extrude = max((z1 - z0) / 2 - bevel, 1e-5); c.bevel_depth = bevel; c.bevel_resolution = 2; c.offset = -bevel
    for ring in rings:
        s = c.splines.new("POLY"); s.points.add(len(ring) - 1); s.use_cyclic_u = True
        s.points.foreach_set("co", [v for x, y in ring for v in (x, y, 0, 1)])
    c.materials.append(paint(color, shiny)); o = bpy.data.objects.new("plate", c); o.location.z = (z0 + z1) / 2
    scene.collection.objects.link(o)
    if parent: o.parent = parent
    return o


# Shapes that share a height and a colour are one object: hundreds, not thousands.
groups = collections.defaultdict(list)
for s in data["flat"]:
    if "tree" in s:
        x, y, r = s["tree"]
        for k, (z, w) in enumerate(((r * 1.1, 1), (r * 1.9, .72))):
            bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=3, radius=r * w, location=(x, y, z)); o = bpy.context.object
            o.data.materials.append(paint("5FAE45" if k == 0 else "6DB84C")); o.data.shade_smooth()
        continue
    groups[s["z0"], s["z1"], s["color"], s.get("bevel", 0), s.get("shiny", 0)] += s["rings"]
for (z0, z1, color, bevel, shiny), rings in groups.items(): plate(rings, z0, z1, color, bevel, shiny)
table = bpy.data.meshes.new("table"); table.from_pydata([(-60, -60, -.325), (60, -60, -.325), (60, 90, -.325), (-60, 90, -.325)], [], [(0, 1, 2, 3)]); table.materials.append(paint("1D3F80"))
scene.collection.objects.link(bpy.data.objects.new("table", table))

# The pieces: a white card, its colour, then the drawing, each a little in front of the last.
for p in data["pieces"]:
    tall, (x, y) = p["tall"], p["at"]; e = bpy.data.objects.new(p["name"], None); scene.collection.objects.link(e)
    deep = .085 / tall
    for rings, z0, z1, color, bevel in zip(p["layers"], (-deep / 2, deep / 2, deep / 2 + .008), (deep / 2, deep / 2 + .008, deep / 2 + .018), ("FFFFFF", p["rim"], p["ink"]), (.008, .002, .003)):
        plate(rings, z0, z1, color, bevel, 0, e)
    e.scale = (tall,) * 3; e.rotation_euler = (math.radians(84), 0, 0); e.location = (x, y, .10 - p["low"] * tall)
    r = min(p["wide"] * tall * .40, .62)
    for z0, z1, w, color in ((.0, .075, 1, "8A5726"), (.075, .125, .985, "D9995A")):
        ring = [(math.cos(t / 48 * math.tau) * r * w, math.sin(t / 48 * math.tau) * r * w * .55) for t in range(96)][:48]
        o = plate([ring], z0, z1, color, .012); o.location.x, o.location.y = x, y

sun = bpy.data.lights.new("sun", "SUN"); sun.energy = 2.7; sun.angle = math.radians(5); sun.color = (1, .965, .9)
o = bpy.data.objects.new("sun", sun); o.rotation_euler = (math.radians(40), math.radians(-28), 0); scene.collection.objects.link(o)
w = bpy.data.worlds.new("sky"); scene.world = w; w.use_nodes = True
w.node_tree.nodes["Background"].inputs[0].default_value = (.80, .90, 1, 1); w.node_tree.nodes["Background"].inputs[1].default_value = .62

wide, high, far, at, field, lean = VIEWS[view]
cam = bpy.data.cameras.new("cam"); cam.sensor_fit = "HORIZONTAL"; cam.angle = math.radians(field); cam.clip_end = 300
o = bpy.data.objects.new("cam", cam); lean = math.radians(lean); at = Vector(at)
o.location = at + Vector((0, -math.cos(lean), math.sin(lean))) * far; o.rotation_euler = (at - o.location).to_track_quat("-Z", "Y").to_euler()
scene.collection.objects.link(o); scene.camera = o

r = scene.render; r.engine = "CYCLES"; r.resolution_x, r.resolution_y = round(wide * share), round(high * share); r.resolution_percentage = 100
c = scene.cycles; c.samples = samples; c.use_denoising = True; c.max_bounces = 5; c.seed = 1
prefs = bpy.context.preferences.addons["cycles"].preferences; prefs.compute_device_type = "METAL"; prefs.get_devices()
for d in prefs.devices: d.use = d.type == "METAL"
c.device = "GPU"
scene.view_settings.view_transform = "Standard"
r.image_settings.file_format = "PNG"; r.image_settings.color_mode = "RGB"; r.filepath = dst
bpy.ops.render.render(write_still=True)
if not os.path.exists(dst): sys.exit("no picture was written")
