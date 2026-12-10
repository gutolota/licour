import math
import os
import sys
import bpy
from mathutils import Euler, Vector


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def get_or_create_collection(name, parent=None):
    if name in bpy.data.collections:
        return bpy.data.collections[name]
    col = bpy.data.collections.new(name)
    if parent is None:
        bpy.context.scene.collection.children.link(col)
    else:
        parent.children.link(col)
    return col


def set_smooth(mesh):
    if len(mesh.polygons) > 0:
        mesh.polygons.foreach_set("use_smooth", [True] * len(mesh.polygons))
    mesh.update()


def add_lathe_object(name, profile_xz, collection, material, steps=96, render_steps=128, subsurf_levels=2):
    """Creates a closed manifold lathe mesh from an open XZ polyline whose endpoints lie on X=0."""
    verts = [(x, 0.0, z) for (x, z) in profile_xz]
    edges = [(i, i + 1) for i in range(len(verts) - 1)]

    mesh = bpy.data.meshes.new(f"{name}_Mesh")
    mesh.from_pydata(verts, edges, [])
    mesh.update()

    obj = bpy.data.objects.new(name, mesh)
    collection.objects.link(obj)
    obj.data.materials.append(material)

    screw = obj.modifiers.new(name="Screw", type='SCREW')
    screw.axis = 'Z'
    screw.angle = math.tau
    screw.steps = steps
    screw.render_steps = render_steps
    screw.use_smooth_shade = True
    screw.use_merge_vertices = True
    screw.merge_threshold = 0.0005
    screw.use_normal_calculate = True

    if subsurf_levels > 0:
        subsurf = obj.modifiers.new(name="Subsurf", type='SUBSURF')
        subsurf.levels = subsurf_levels
        subsurf.render_levels = subsurf_levels

    return obj


def create_mint_leaf(name, collection, material, length=0.82, width=0.38, arch=0.14, serrations=7):
    """Builds a sculpted serrated 3D mint leaf quad mesh extending along +X from origin."""
    u_steps = serrations * 4
    v_steps = 6  # -6 .. +6 across width
    verts = []
    faces = []

    cols = (v_steps * 2) + 1
    for i in range(u_steps + 1):
        u = i / u_steps
        # Smooth ovate leaf silhouette
        env = math.sin(pow(u, 0.78) * math.pi) * (1.0 - 0.12 * u)
        # Organic scalloped serration wave along outer rim
        serr = 1.0 + 0.11 * math.sin(u * serrations * math.tau) * (0.25 + 0.75 * math.sin(u * math.pi))

        x_base = u * length
        z_arch = math.sin(u * math.pi) * arch - 0.06 * (u * u)

        for j in range(-v_steps, v_steps + 1):
            v = j / v_steps  # -1 .. +1
            abs_v = abs(v)
            edge_serr = 1.0 + (serr - 1.0) * (abs_v ** 2.2)
            y = v * (width * 0.5) * env * edge_serr

            # Subtle central midrib crease + lateral leaf vein pillowing
            vein_bump = 0.010 * math.sin(u * serrations * math.tau) * math.sin(abs_v * math.pi)
            z = z_arch + (0.042 * abs_v * env) + vein_bump
            x = x_base + 0.020 * abs_v * env * (1.0 - u)
            verts.append((x, y, z))

    for i in range(u_steps):
        for j in range(cols - 1):
            a = i * cols + j
            b = (i + 1) * cols + j
            c = (i + 1) * cols + (j + 1)
            d = i * cols + (j + 1)
            faces.append((a, b, c, d))

    mesh = bpy.data.meshes.new(f"{name}_Mesh")
    mesh.from_pydata(verts, [], faces)
    set_smooth(mesh)

    obj = bpy.data.objects.new(name, mesh)
    collection.objects.link(obj)
    obj.data.materials.append(material)

    solidify = obj.modifiers.new(name="Solidify", type='SOLIDIFY')
    solidify.thickness = 0.012
    solidify.offset = 0.0

    subsurf = obj.modifiers.new(name="Subsurf", type='SUBSURF')
    subsurf.levels = 1
    subsurf.render_levels = 2

    return obj


def create_dew_drop(name, collection, material, location, radius=0.018):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=16, ring_count=12, radius=radius, location=location)
    obj = bpy.context.active_object
    obj.name = name
    for c in list(obj.users_collection):
        c.objects.unlink(obj)
    collection.objects.link(obj)
    obj.scale = (1.0, 1.0, 0.72)
    set_smooth(obj.data)
    obj.data.materials.append(material)
    return obj


def create_studio_backdrop(collection, material):
    """Curved infinity cyclorama studio floor and back wall."""
    verts = []
    faces = []
    x_vals = [-10.0 + i * 2.0 for i in range(11)]  # 11 points across X
    yz_curve = [
        (-9.0, 0.0),
        (-3.0, 0.0),
        (1.2, 0.0),
        (2.4, 0.14),
        (3.4, 0.55),
        (4.1, 1.35),
        (4.5, 2.60),
        (4.6, 5.00),
        (4.6, 8.50),
    ]

    for (y, z) in yz_curve:
        for x in x_vals:
            verts.append((x, y, z))

    cols = len(x_vals)
    for r in range(len(yz_curve) - 1):
        for c in range(cols - 1):
            a = r * cols + c
            b = r * cols + c + 1
            c_idx = (r + 1) * cols + c + 1
            d = (r + 1) * cols + c
            faces.append((a, b, c_idx, d))

    mesh = bpy.data.meshes.new("Studio_Backdrop_Mesh")
    mesh.from_pydata(verts, [], faces)
    set_smooth(mesh)

    obj = bpy.data.objects.new("Studio_Backdrop", mesh)
    collection.objects.link(obj)
    obj.data.materials.append(material)

    subsurf = obj.modifiers.new(name="Subsurf", type='SUBSURF')
    subsurf.levels = 1
    subsurf.render_levels = 2
    return obj


def create_materials():
    # 1. Crystal Glass Material with dispersion & glossy coat
    glass_mat = bpy.data.materials.new("Crystal_Glass_Mat")
    glass_mat.use_nodes = True
    nodes = glass_mat.node_tree.nodes
    bsdf = nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = (0.97, 0.99, 1.0, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.012
    bsdf.inputs["IOR"].default_value = 1.52
    bsdf.inputs["Transmission Weight"].default_value = 1.0
    bsdf.inputs["Transmission Dispersion Scale"].default_value = 0.06
    bsdf.inputs["Transmission Dispersion Abbe Number"].default_value = 55.0
    bsdf.inputs["Coat Weight"].default_value = 0.22
    bsdf.inputs["Coat Roughness"].default_value = 0.01

    # 2. Sapphire-to-Electric-Cyan Volumetric Liqueur Material
    liq_mat = bpy.data.materials.new("Blue_Liqueur_Mat")
    liq_mat.use_nodes = True
    lnodes = liq_mat.node_tree.nodes
    llinks = liq_mat.node_tree.links
    lbsdf = lnodes["Principled BSDF"]
    lout = lnodes["Material Output"]

    tex_coord = lnodes.new("ShaderNodeTexCoord")
    tex_coord.location = (-680, 140)
    sep_xyz = lnodes.new("ShaderNodeSeparateXYZ")
    sep_xyz.location = (-480, 140)
    ramp = lnodes.new("ShaderNodeValToRGB")
    ramp.location = (-260, 180)
    ramp.color_ramp.elements[0].position = 0.15
    ramp.color_ramp.elements[0].color = (0.008, 0.05, 0.48, 1.0)
    ramp.color_ramp.elements[1].position = 0.92
    ramp.color_ramp.elements[1].color = (0.12, 0.85, 1.0, 1.0)
    mid_elem = ramp.color_ramp.elements.new(0.55)
    mid_elem.color = (0.02, 0.35, 0.92, 1.0)

    lbsdf.inputs["Transmission Weight"].default_value = 0.94
    lbsdf.inputs["Roughness"].default_value = 0.015
    lbsdf.inputs["IOR"].default_value = 1.35
    lbsdf.inputs["Emission Strength"].default_value = 0.26

    vol_abs = lnodes.new("ShaderNodeVolumeAbsorption")
    vol_abs.location = (60, -240)
    vol_abs.inputs["Color"].default_value = (0.04, 0.45, 0.98, 1.0)
    vol_abs.inputs["Density"].default_value = 2.4

    llinks.new(tex_coord.outputs["Generated"], sep_xyz.inputs["Vector"])
    llinks.new(sep_xyz.outputs["Z"], ramp.inputs["Fac"])
    llinks.new(ramp.outputs["Color"], lbsdf.inputs["Base Color"])
    llinks.new(ramp.outputs["Color"], lbsdf.inputs["Emission Color"])
    llinks.new(vol_abs.outputs["Volume"], lout.inputs["Volume"])

    # 3. Botanical Mint Leaf Material
    mint_mat = bpy.data.materials.new("Mint_Leaf_Mat")
    mint_mat.use_nodes = True
    mnodes = mint_mat.node_tree.nodes
    mlinks = mint_mat.node_tree.links
    mbsdf = mnodes["Principled BSDF"]

    m_coord = mnodes.new("ShaderNodeTexCoord")
    m_coord.location = (-680, 100)
    m_noise = mnodes.new("ShaderNodeTexNoise")
    m_noise.location = (-480, 100)
    m_noise.inputs["Scale"].default_value = 26.0
    m_noise.inputs["Detail"].default_value = 6.0

    m_ramp = mnodes.new("ShaderNodeValToRGB")
    m_ramp.location = (-260, 160)
    m_ramp.color_ramp.elements[0].position = 0.30
    m_ramp.color_ramp.elements[0].color = (0.07, 0.38, 0.07, 1.0)
    m_ramp.color_ramp.elements[1].position = 0.78
    m_ramp.color_ramp.elements[1].color = (0.28, 0.72, 0.14, 1.0)

    m_bump = mnodes.new("ShaderNodeBump")
    m_bump.location = (-220, -100)
    m_bump.inputs["Strength"].default_value = 0.12

    mbsdf.inputs["Roughness"].default_value = 0.32
    mbsdf.inputs["Subsurface Weight"].default_value = 0.40
    mbsdf.inputs["Subsurface Scale"].default_value = 0.03
    mbsdf.inputs["Specular IOR Level"].default_value = 0.55

    mlinks.new(m_coord.outputs["Object"], m_noise.inputs["Vector"])
    mlinks.new(m_noise.outputs["Fac"], m_ramp.inputs["Fac"])
    mlinks.new(m_ramp.outputs["Color"], mbsdf.inputs["Base Color"])
    mlinks.new(m_noise.outputs["Fac"], m_bump.inputs["Height"])
    mlinks.new(m_bump.outputs["Normal"], mbsdf.inputs["Normal"])

    # 4. Midnight Studio Backdrop Material
    studio_mat = bpy.data.materials.new("Studio_Backdrop_Mat")
    studio_mat.use_nodes = True
    sbsdf = studio_mat.node_tree.nodes["Principled BSDF"]
    sbsdf.inputs["Base Color"].default_value = (0.008, 0.018, 0.040, 1.0)
    sbsdf.inputs["Roughness"].default_value = 0.24
    sbsdf.inputs["Specular IOR Level"].default_value = 0.50

    return {
        "glass": glass_mat,
        "liqueur": liq_mat,
        "mint": mint_mat,
        "studio": studio_mat,
    }


def add_tracked_light(name, light_type, collection, location, target, power, color, size=1.0, size_y=None, spot_size=0.6, spot_blend=0.8):
    light_data = bpy.data.lights.new(name=f"{name}_Data", type=light_type)
    light_data.energy = power
    light_data.color = color
    if light_type == 'AREA':
        if size_y is not None:
            light_data.shape = 'RECTANGLE'
            light_data.size = size
            light_data.size_y = size_y
        else:
            light_data.shape = 'DISK'
            light_data.size = size
    elif light_type == 'SPOT':
        light_data.spot_size = spot_size
        light_data.spot_blend = spot_blend
        light_data.shadow_soft_size = 0.18

    light_obj = bpy.data.objects.new(name=name, object_data=light_data)
    collection.objects.link(light_obj)
    light_obj.location = location

    track = light_obj.constraints.new(type='TRACK_TO')
    track.target = target
    track.track_axis = 'TRACK_NEGATIVE_Z'
    track.up_axis = 'UP_Y'
    return light_obj


def configure_render_and_viewport(scene):
    scene.unit_settings.system = 'METRIC'
    scene.render.engine = 'CYCLES'
    scene.render.resolution_x = 1024
    scene.render.resolution_y = 1024
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = 'PNG'
    scene.cycles.samples = 96
    scene.cycles.preview_samples = 32
    scene.cycles.use_denoising = True
    scene.cycles.max_bounces = 10
    scene.cycles.transmission_bounces = 12
    scene.cycles.glossy_bounces = 6
    scene.cycles.transparent_max_bounces = 8

    # Try enabling Apple Silicon Metal GPU if available
    try:
        cycles_prefs = bpy.context.preferences.addons['cycles'].preferences
        cycles_prefs.compute_device_type = 'METAL'
        cycles_prefs.get_devices()
        gpu_enabled = False
        for device in cycles_prefs.devices:
            if device.type == 'METAL':
                device.use = True
                gpu_enabled = True
        scene.cycles.device = 'GPU' if gpu_enabled else 'CPU'
    except Exception:
        scene.cycles.device = 'CPU'

    # Color management for punchy studio contrast
    try:
        scene.view_settings.view_transform = 'AgX'
        scene.view_settings.look = 'AgX - Medium High Contrast'
    except Exception:
        scene.view_settings.view_transform = 'Filmic'

    # Dark studio world
    world = bpy.data.worlds.new("Licour_Studio_World")
    scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg:
        bg.inputs["Color"].default_value = (0.005, 0.012, 0.028, 1.0)
        bg.inputs["Strength"].default_value = 0.8

    # Set all 3D viewports to Camera perspective + Material Preview shading
    for screen in bpy.data.screens:
        for area in screen.areas:
            if area.type == 'VIEW_3D':
                for space in area.spaces:
                    if space.type == 'VIEW_3D':
                        space.region_3d.view_perspective = 'CAMERA'
                        space.shading.type = 'MATERIAL'
                        space.shading.use_scene_lights = True
                        space.shading.use_scene_world = True


def build_scene(blend_path, preview_png_path=None):
    clear_scene()
    scene = bpy.context.scene

    col_glass = get_or_create_collection("Glassware")
    col_garnish = get_or_create_collection("Garnish")
    col_studio = get_or_create_collection("Studio")

    mats = create_materials()

    # 1. Thick-walled Crystal Martini Glass (open polyline with Z-axis endpoints only)
    glass_profile = [
        (0.000, 0.000),
        (0.740, 0.000),
        (0.760, 0.018),
        (0.730, 0.038),
        (0.580, 0.032),
        (0.440, 0.042),
        (0.280, 0.036),
        (0.180, 0.090),
        (0.095, 0.280),
        (0.068, 0.780),
        (0.082, 1.180),
        (0.135, 1.340),
        (0.155, 1.400),
        (0.680, 2.050),
        (1.200, 2.680),
        (1.210, 2.710),
        (1.185, 2.720),
        (1.160, 2.680),
        (0.640, 2.050),
        (0.100, 1.470),
        (0.000, 1.440),
    ]
    add_lathe_object(
        "Martini_Glass",
        glass_profile,
        col_glass,
        mats["glass"],
        steps=96,
        render_steps=128,
        subsurf_levels=2,
    )

    # 2. Volumetric Blue Liqueur Cone (subtle overlap into inner glass wall to avoid air gap)
    liq_profile = [
        (0.000, 1.438),
        (0.102, 1.468),
        (0.642, 2.050),
        (0.944, 2.410),
        (0.943, 2.435),
        (0.905, 2.422),
        (0.000, 2.420),
    ]
    add_lathe_object(
        "Liqueur_Volume",
        liq_profile,
        col_glass,
        mats["liqueur"],
        steps=96,
        render_steps=128,
        subsurf_levels=1,
    )

    # 3. Three Sculpted 3D Mint Leaves + Glistening Dew Drops on upper-left rim
    leaf_left = create_mint_leaf("Mint_Leaf_Left", col_garnish, mats["mint"], length=0.72, width=0.36, arch=0.10, serrations=7)
    leaf_left.location = (-0.56, -0.14, 2.50)
    leaf_left.rotation_euler = Euler((math.radians(18), math.radians(-50), math.radians(150)), 'XYZ')

    leaf_right = create_mint_leaf("Mint_Leaf_Right", col_garnish, mats["mint"], length=0.70, width=0.35, arch=0.10, serrations=7)
    leaf_right.location = (-0.54, -0.12, 2.51)
    leaf_right.rotation_euler = Euler((math.radians(16), math.radians(-44), math.radians(48)), 'XYZ')

    leaf_front = create_mint_leaf("Mint_Leaf_Front", col_garnish, mats["mint"], length=0.58, width=0.29, arch=0.07, serrations=6)
    leaf_front.location = (-0.57, -0.20, 2.48)
    leaf_front.rotation_euler = Euler((math.radians(26), math.radians(-10), math.radians(194)), 'XYZ')

    dew_coords = [
        ((-0.73, -0.22, 2.75), 0.015),
        ((-0.65, -0.18, 2.67), 0.012),
        ((-0.44, -0.15, 2.74), 0.014),
        ((-0.36, -0.12, 2.66), 0.011),
        ((-0.74, -0.28, 2.54), 0.013),
    ]
    for idx, (pos, rad) in enumerate(dew_coords, start=1):
        create_dew_drop(f"Dew_Drop_{idx}", col_garnish, mats["glass"], pos, radius=rad)

    # 4. Studio Backdrop, Target Empties, Area Lights, Caustic Spot & Camera
    create_studio_backdrop(col_studio, mats["studio"])

    cam_target = bpy.data.objects.new("Camera_Target", None)
    cam_target.location = (0.0, 0.0, 1.48)
    col_studio.objects.link(cam_target)

    glass_mid_target = bpy.data.objects.new("Glass_Mid_Target", None)
    glass_mid_target.location = (0.0, 0.0, 1.72)
    col_studio.objects.link(glass_mid_target)

    mint_target = bpy.data.objects.new("Mint_Target", None)
    mint_target.location = (-0.55, -0.15, 2.65)
    col_studio.objects.link(mint_target)

    caustic_target = bpy.data.objects.new("Caustic_Target", None)
    caustic_target.location = (0.18, 0.12, 0.0)
    col_studio.objects.link(caustic_target)

    add_tracked_light("Key_Light_Right", 'AREA', col_studio, (2.8, -2.2, 3.6), glass_mid_target, 180.0, (0.85, 0.95, 1.0), size=2.2)
    add_tracked_light("Rim_Strip_Left", 'AREA', col_studio, (-3.2, 0.8, 2.4), glass_mid_target, 160.0, (0.95, 0.98, 1.0), size=0.6, size_y=3.2)
    add_tracked_light("Rim_Back_Right", 'AREA', col_studio, (2.6, 2.4, 2.5), glass_mid_target, 150.0, (0.65, 0.88, 1.0), size=0.8, size_y=3.0)
    add_tracked_light("Mint_Top_Key", 'AREA', col_studio, (-1.2, -1.8, 4.2), mint_target, 85.0, (1.0, 0.99, 0.94), size=1.4)
    add_tracked_light("Caustic_Floor_Spot", 'SPOT', col_studio, (-0.35, -0.45, 2.1), caustic_target, 38.0, (0.08, 0.65, 1.0), spot_size=0.45, spot_blend=0.90)

    cam_data = bpy.data.cameras.new("Studio_Camera_Data")
    cam_data.lens = 68.0
    cam_data.sensor_width = 36.0
    cam_obj = bpy.data.objects.new("Studio_Camera", cam_data)
    col_studio.objects.link(cam_obj)
    cam_obj.location = (0.0, -8.8, 2.45)
    cam_track = cam_obj.constraints.new(type='TRACK_TO')
    cam_track.target = cam_target
    cam_track.track_axis = 'TRACK_NEGATIVE_Z'
    cam_track.up_axis = 'UP_Y'
    scene.camera = cam_obj

    configure_render_and_viewport(scene)

    os.makedirs(os.path.dirname(blend_path), exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=blend_path)
    print(f"Saved Blender scene to: {blend_path}")

    if preview_png_path:
        scene.render.resolution_x = 512
        scene.render.resolution_y = 512
        scene.cycles.samples = 32
        scene.render.filepath = preview_png_path
        bpy.ops.render.render(write_still=True)
        # Restore high-res settings before saving final file
        scene.render.resolution_x = 1024
        scene.render.resolution_y = 1024
        scene.cycles.samples = 96
        bpy.ops.wm.save_as_mainfile(filepath=blend_path)
        print(f"Rendered preview PNG to: {preview_png_path}")


if __name__ == "__main__":
    argv = sys.argv
    if "--" in argv:
        script_args = argv[argv.index("--") + 1 :]
    else:
        script_args = []
    if len(script_args) < 1:
        raise SystemExit("Usage: blender -b -P build-blender-scene.py -- <output.blend> [preview.png]")
    blend_out = script_args[0]
    preview_out = script_args[1] if len(script_args) > 1 else None
    build_scene(blend_out, preview_out)
