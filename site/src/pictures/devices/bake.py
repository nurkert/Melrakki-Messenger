# SPDX-License-Identifier: AGPL-3.0-or-later
# Draws the three bodies with Cycles, see README.md. Building the site does not need it:
#   blender -b -P bake.py -- <out folder> <pixels per cm> <samples> [device ...]
# For every device: night, day (the body in that light), glow1..3 (only the northern lights, at three
# places in the sky; the page fades between them and so lets the light glide), shadow (on the snow).
import bpy, bmesh, json, math, os, sys
from mathutils import Matrix, Vector
A = sys.argv[sys.argv.index('--') + 1:]
OUT, PPC, SPP, ONLY = A[0], float(A[1]), int(A[2]), A[3:]
G = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'geometry.json')))
FAR, EYE = G['far'], G['eye']
V = lambda x, y, z: Vector((x, -z, y))           # stage to Blender

def clean():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    s = bpy.context.scene
    s.render.engine = 'CYCLES'
    p = bpy.context.preferences.addons['cycles'].preferences
    try:
        p.compute_device_type = 'METAL'; p.get_devices()
        for d in p.devices: d.use = d.type == 'METAL'
        s.cycles.device = 'GPU'
    except Exception as e: print('cpu', e)
    s.cycles.samples = SPP; s.cycles.use_denoising = True; s.cycles.use_adaptive_sampling = False
    s.cycles.max_bounces = 6; s.cycles.sample_clamp_indirect = 6; s.cycles.blur_glossy = .3
    s.render.film_transparent = True
    s.view_settings.view_transform = 'Standard'
    s.render.image_settings.file_format = 'PNG'; s.render.image_settings.color_mode = 'RGBA'; s.render.image_settings.color_depth = '16'
    return s

def mat(name, color=(0, 0, 0), metal=0, rough=.4, emit=None, power=0, spec=.5, coat=0, brushed=0):
    m = bpy.data.materials.new(name); m.use_nodes = True
    b = m.node_tree.nodes['Principled BSDF']; i = b.inputs
    i['Base Color'].default_value = (*color, 1); i['Metallic'].default_value = metal; i['Roughness'].default_value = rough
    i['Specular IOR Level'].default_value = spec; i['Coat Weight'].default_value = coat; i['Coat Roughness'].default_value = .03
    if emit and name == 'screen':        # lights the room, but is black for the camera: the page draws the picture
        n = m.node_tree.nodes.new('ShaderNodeLightPath'); q = m.node_tree.nodes.new('ShaderNodeMath'); q.name = 'power'
        q.operation = 'MULTIPLY_ADD'; q.inputs[1].default_value = -power; q.inputs[2].default_value = power
        m.node_tree.links.new(n.outputs['Is Camera Ray'], q.inputs[0]); m.node_tree.links.new(q.outputs[0], i['Emission Strength']); i['Emission Color'].default_value = (*emit, 1)
    elif emit: i['Emission Color'].default_value = (*emit, 1); i['Emission Strength'].default_value = power
    return m

def outline(w, h, r, n=14):
    pts = []
    for cx, cy, a in ((w/2-r, h/2-r, 0), (-w/2+r, h/2-r, 90), (-w/2+r, -h/2+r, 180), (w/2-r, -h/2+r, 270)):
        for k in range(n+1):
            t = math.radians(a + 90*k/n); pts.append((cx+r*math.cos(t), cy+r*math.sin(t)))
    return pts

def slab(name, w, h, d, r, m, M, edge=0, seg=5, z=0):
    """Rounded plate in its own x-y plane, front face at z + d/2."""
    bm = bmesh.new(); P = outline(w, h, max(r, .001))
    f = bm.faces.new([bm.verts.new((x, y, z-d/2)) for x, y in P])
    top = bmesh.ops.extrude_face_region(bm, geom=[f])
    bmesh.ops.translate(bm, verts=[e for e in top['geom'] if isinstance(e, bmesh.types.BMVert)], vec=(0, 0, d))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if edge:
        rim = [e for e in bm.edges if len(e.link_faces) == 2 and e.calc_face_angle(0) > 1]
        bmesh.ops.bevel(bm, geom=rim, offset=edge, segments=seg, profile=.5, affect='EDGES')
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free()
    for p in me.polygons: p.use_smooth = p.area < w*h*.5
    o = bpy.data.objects.new(name, me); o.data.materials.append(m); o.matrix_world = M
    bpy.context.collection.objects.link(o); return o

# local plate axes (x right, y up, z out of the glass) into Blender
def frame(at, yaw, lean):
    y, l = math.radians(yaw), math.radians(lean)
    X = V(math.cos(y), 0, -math.sin(y)); Z0 = Vector((math.sin(y), 0, math.cos(y)))
    up = (math.sin(l) * -Z0.x, math.cos(l), -math.sin(l) * Z0.z); n = (math.cos(l) * Z0.x, math.sin(l), math.cos(l) * Z0.z)
    M = Matrix.Identity(4)
    for c, v in enumerate((X, V(*up), V(*n), V(*at))):
        for q in range(3): M[q][c] = v[q]
    return M
T = lambda x, y, z: Matrix.Translation((x, y, z))

def materials():
    return dict(
        alu=mat('alu', (.60, .645, .72), 1, .33), dark=mat('dark', (.10, .12, .16), 1, .3),
        glass=mat('glass', (.004, .005, .007), 0, .07, spec=.6), well=mat('well', (.018, .02, .026), 0, .6),
        key=mat('key', (.03, .034, .043), 0, .42), rubber=mat('rubber', (.01, .011, .014), 0, .7),
        pad=mat('pad', (.56, .60, .67), 1, .28), hole=mat('hole', (.002, .002, .002), 0, .9),
        screen=mat('screen', (.004, .005, .007), 0, .07, (.55, .75, 1), .5, spec=.6), lens=mat('lens', (.01, .014, .03), 0, .05, coat=1))

def laptop(m):
    g = G['laptop']; w, t, d = g['body']; F = frame(g['at'], g['yaw'], -90)   # plate lying: y points to the back
    F = frame(g['at'], g['yaw'], 90)
    # lying: local x right, y to the back, z up; origin at the hinge line of the deck
    B = F @ T(0, -d/2, t/2)
    slab('base', w, d, t, g['corner'], m['alu'], B, .32, 7)
    slab('feet', w-3, d-3, .3, 1, m['rubber'], F @ T(0, -d/2, .02))
    top = t
    slab('well', 28.4, 10.3, .02, .35, m['well'], F @ T(0, -7.2, top))
    rows = [[1.0]*14, [1.0]*13+[1.55], [1.5]+[1.0]*12+[1.05], [1.8]+[1.0]*11+[1.75], [2.3]+[1.0]*10+[2.25], [1.0, 1.0, 1.0, 1.25, 5.6, 1.25, 1.0, .8, .8, .8]]
    y = -2.35
    for i, r in enumerate(rows):
        hh = 1.0 if i == 0 else 1.74; gap = .26; W = 27.9; k = (W-gap*(len(r)-1))/sum(r); x = -W/2
        for q in r:
            slab('key', q*k, hh-gap, .13, .16, m['key'], F @ T(x+q*k/2, y-(hh-gap)/2, top+.07), .05, 2); x += q*k+gap
        y -= hh
    slab('gap', 11.1, 6.5, .012, .5, m['hole'], F @ T(0, -16.6, top)); slab('pad', 11.0, 6.4, .02, .46, m['pad'], F @ T(0, -16.6, top))
    for q, l in ((-3.0, 1.0), (-4.7, 1.0), (-6.2, .42)):      # sockets on the left side
        S = F @ T(-w/2-.002, q, t/2) @ Matrix.Rotation(math.radians(-90), 4, 'Y') @ Matrix.Rotation(math.radians(90), 4, 'Z')
        slab('port', l, .36, .02, .17, m['hole'], S)
    slab('thumb', 5.2, .2, .03, .1, m['dark'], F @ T(0, -d+.02, t-.12) @ Matrix.Rotation(math.radians(90), 4, 'X'))
    # hinge and lid
    H = F @ T(0, -.25, t+.12)
    bpy.ops.mesh.primitive_cylinder_add(vertices=48, radius=.42, depth=w-5); c = bpy.context.object
    c.matrix_world = H @ Matrix.Rotation(math.radians(90), 4, 'Y'); c.data.materials.append(m['dark'])
    for p in c.data.polygons: p.use_smooth = len(p.vertices) == 4
    lw, lh, ld = g['lid']; L = H @ Matrix.Rotation(math.radians(180-g['open']), 4, 'X')
    # after turning by (180-open) the plate stands: y up along the lid, z towards the user
    L = H @ Matrix.Rotation(math.radians(180-g['open']), 4, 'X') if False else frame([0, 0, 0], g['yaw'], g['open']-90)
    L.translation = H.translation
    C = L @ T(0, lh/2+.05, -.12)
    slab('lid', lw, lh, ld, g['corner'], m['alu'], C, .2, 6)
    slab('front', lw-.34, lh-.34, .03, g['corner']-.17, m['glass'], C @ T(0, 0, ld/2))
    sw, sh = g['screen']; S = C @ T(0, lh/2-(lh-sh-g['chin'])-sh/2, ld/2+.017)
    slab('cam', .2, .2, .01, .1, m['lens'], C @ T(0, lh/2-.5, ld/2+.018))
    slab('screen', sw, sh, .01, g['round'], m['screen'], S)
    return S @ T(0, 0, .006)

def plate(name, m):
    g = G[name]; w, h, d = g['body']; F = frame(g['at'], g['yaw'], g['lean']); C = F @ T(0, h/2, 0)
    slab('body', w, h, d, g['corner'], m['dark' if name == 'phone' else 'alu'], C, g['edge'], 8)
    rim = .13 if name == 'phone' else .16
    slab('front', w-2*rim, h-2*rim, .03, g['corner']-rim, m['glass'], C @ T(0, 0, d/2))
    sw, sh = g['screen']; S = C @ T(0, 0, d/2+.017)
    slab('screen', sw, sh, .01, g['round'], m['screen'], S)
    side = lambda y: C @ T(-w/2-.02, y, 0) @ Matrix.Rotation(math.radians(-90), 4, 'Y') @ Matrix.Rotation(math.radians(90), 4, 'Z')
    metal = m['dark' if name == 'phone' else 'alu']
    if name == 'phone':
        for y, l in ((4.6, .9), (2.7, 1.7), (.6, 1.7)): slab('button', l, .26, .12, .13, metal, side(y), .04, 3)
        for y in (6.3, -6.4): slab('seam', .09, d*.96, .012, .01, m['rubber'], side(y))
    else:
        for y, l in ((5.6, 1.5),): slab('button', l, .22, .07, .11, metal, side(y), .03, 3)
        for k in range(5): slab('speaker', .13, .13, .02, .065, m['hole'], side(-1.4-k*.36))
        slab('cam', .22, .22, .01, .11, m['lens'], C @ T(0, h/2-.42, d/2+.018))
    return S @ T(0, 0, .006)

def area(name, pos, aim, size, color, power, sy=None):
    L = bpy.data.lights.new(name, 'AREA'); L.shape = 'RECTANGLE'; L.size = size; L.size_y = sy or size; L.color = color; L.energy = power
    o = bpy.data.objects.new(name, L); o.location = V(*pos)
    o.rotation_euler = (V(*aim)-V(*pos)).to_track_quat('-Z', 'Y').to_euler(); bpy.context.collection.objects.link(o); return o

def world(s, low, high, back, k=1):
    w = bpy.data.worlds.new('w'); s.world = w; w.use_nodes = True; n = w.node_tree.nodes; l = w.node_tree.links; bg = n['Background']
    t = n.new('ShaderNodeTexCoord'); x = n.new('ShaderNodeSeparateXYZ'); r = n.new('ShaderNodeValToRGB')
    l.new(t.outputs['Generated'], x.inputs[0]); l.new(x.outputs['Z'], r.inputs[0]); l.new(r.outputs[0], bg.inputs[0]); bg.inputs[1].default_value = k
    e = r.color_ramp.elements; e[0].position = 0; e[0].color = (*low, 1); e[1].position = .8; e[1].color = (*high, 1)
    if back: q = e.new(.18); q.color = (*back, 1)

def light(s, kind, S=None, size=None):
    if kind == 'night':
        world(s, (.10, .14, .24), (.035, .05, .11), (.075, .105, .2), 1)
        area('moon', (46, 80, 70), (0, 8, 5), 60, (.80, .88, 1), 105000)
        area('rim', (-75, 45, -25), (-5, 8, 5), 50, (.62, .76, 1), 60000, 80)
        area('back', (10, 60, -80), (0, 10, 0), 100, (.55, .7, 1), 26000, 30)
    elif kind == 'day':
        world(s, (.95, .86, .80), (.55, .68, .90), (.86, .87, .93), .8)
        area('sun', (60, 60, 60), (0, 8, 5), 45, (1, .90, .78), 88000).visible_glossy = False
        area('rim', (-75, 50, -10), (-5, 8, 5), 60, (.9, .95, 1), 62000, 80)
        area('back', (10, 70, -80), (0, 10, 0), 100, (1, .95, .92), 15000, 30)
    elif kind == 'shadow':
        world(s, (.6, .6, .6), (1, 1, 1), None, 1.0)
        area('moon', (40, 80, 50), (0, 0, 5), 50, (1, 1, 1), 60000)
    else:
        world(s, (0, 0, 0), (0, 0, 0), None, 0)
        i = int(kind[-1]) - 1
        c = ((.05, 1, .42), (.02, .62, 1), (.42, .16, 1))[i]; p = (1, 1.15, 1.7)[i]
        area('edge', ((-85, -30, 45)[i], (40, 72, 66)[i], (0, -42, -55)[i]), (-3, 8, 8), 26, c, 95000*p, 90)
        area('top', ((-40, 0, 36)[i], 95, 12), (0, 5, 8), 14, c, 48000*p, 90)
        # what the glass sees: a leaning band before it, high on the right
        # It hangs where this very glass mirrors it, a little further to the right each time.
        P = S @ Vector((((-.30, .08, .46)[i])*size[0], 0, 0)); n = (S.to_3x3() @ Vector((0, 0, 1))).normalized()
        d = (P-Vector((0, -FAR, EYE))).normalized(); r = d-2*d.dot(n)*n; q = P+r*120
        L = bpy.data.lights.new('band', 'AREA'); L.shape = 'RECTANGLE'; L.size = size[0]*.55; L.size_y = 260; L.color = c; L.energy = 700*size[0]*p
        o = bpy.data.objects.new('band', L); o.location = q; bpy.context.collection.objects.link(o)
        o.rotation_euler = (-r).to_track_quat('Z', 'Y').to_euler(); o.rotation_euler = (-r).to_track_quat('Z', 'Y').to_matrix().to_4x4().to_euler()
        o.rotation_euler = r.to_track_quat('Z', 'Y').to_euler(); o.rotation_euler.rotate_axis('Z', math.radians(-24))
        o.visible_diffuse = False

def project(o, pts):
    for v in o.data.vertices:
        p = o.matrix_world @ v.co; k = FAR / (FAR + p.y); pts.append((p.x*k, (p.z-EYE)*k))

layout = {}
KINDS = ['night', 'day', 'glow1', 'glow2', 'glow3', 'shadow']
for name in ('laptop', 'tablet', 'phone'):
    for kind in KINDS:
        s = clean(); m = materials()
        if kind == 'day': [setattr(m['screen'].node_tree.nodes['power'].inputs[q], 'default_value', v) for q, v in ((1, -1.5), (2, 1.5))]
        if kind == 'day': m['screen'].node_tree.nodes['Principled BSDF'].inputs['Emission Color'].default_value = (.93, .96, 1, 1)
        if kind.startswith('glow'): [setattr(m['screen'].node_tree.nodes['power'].inputs[q], 'default_value', 0) for q in (1, 2)]
        S = laptop(m) if name == 'laptop' else plate(name, m)
        bpy.context.view_layer.update()
        pts = []; [project(o, pts) for o in bpy.data.objects if o.type == 'MESH']
        x0, x1 = min(p[0] for p in pts)-.4, max(p[0] for p in pts)+.4; y0, y1 = min(p[1] for p in pts)-.4, max(p[1] for p in pts)+.4
        body = [x0, y0, x1, y1]
        if kind == 'shadow': x0 -= 7; x1 += 7; y0 -= 5; y1 = min(y1, y0+18)
        q = [S @ Vector((a*G[name]['screen'][0]/2, b*G[name]['screen'][1]/2, 0)) for a, b in ((-1, 1), (1, 1), (1, -1), (-1, -1))]
        c = S.translation
        L = layout.setdefault(name, {}); L['shadow' if kind == 'shadow' else 'rect'] = [x0, y0, x1, y1]
        L['centre'] = [c.x, c.z, -c.y]; L['quad'] = [((p.x)*FAR/(FAR+p.y), (p.z-EYE)*FAR/(FAR+p.y)) for p in q]
        L['lean'] = G[name].get('lean', G[name].get('open', 0)-90)
        if ONLY and name not in ONLY: continue
        light(s, kind, S, G[name]['screen'])
        me = bpy.data.meshes.new('snow'); me.from_pydata([V(-400, 0, 400), V(400, 0, 400), V(400, 0, -400), V(-400, 0, -400)], [], [(0, 1, 2, 3)])
        snow = bpy.data.objects.new('snow', me); me.materials.append(mat('snow', (.72, .78, .88), 0, .9, spec=0)); bpy.context.collection.objects.link(snow)
        if kind == 'shadow':
            snow.is_shadow_catcher = True
            for o in bpy.data.objects:
                if o.type == 'MESH' and o is not snow: o.visible_camera = False
        else:
            snow.is_holdout = True
        w, h = x1-x0, y1-y0
        cam = bpy.data.cameras.new('c'); co = bpy.data.objects.new('c', cam); bpy.context.collection.objects.link(co); s.camera = co
        co.location = (0, -FAR, EYE); co.rotation_euler = (math.radians(90), 0, 0)
        cam.sensor_fit = 'HORIZONTAL'; cam.sensor_width = 36; cam.lens = 36*FAR/w; cam.shift_x = (x0+x1)/2/w; cam.shift_y = (y0+y1)/2/w; cam.clip_end = 2000
        k = PPC*(.4 if kind == 'shadow' else 1)
        s.render.resolution_x = round(w*k); s.render.resolution_y = round(h*k); s.render.filepath = f'{OUT}/{name}-{kind}.png'
        bpy.ops.render.render(write_still=True)
json.dump(layout, open(f'{OUT}/layout.json', 'w'), indent=1)
