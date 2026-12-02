# ==============================================================================
# Blender Procedural Track & Roadway Generator for Autonomous Vehicle Simulation
# Run this inside Blender's 'Scripting' tab to generate a complete road mesh,
# lane markings, curbs, and export directly as a .glb asset for Godot 4.
# ==============================================================================

import bpy
import bmesh
import math

def clean_scene():
    """Removes existing meshes in the scene."""
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.delete(use_global=False)

def create_road_material():
    """Creates a dark asphalt PBR material."""
    mat = bpy.data.materials.new(name="Road_Asphalt")
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf:
        bsdf.inputs['Base Color'].default_value = (0.08, 0.08, 0.08, 1.0) # Dark gray
        bsdf.inputs['Roughness'].default_value = 0.85
    return mat

def create_yellow_line_material():
    """Creates a reflective yellow marking material."""
    mat = bpy.data.materials.new(name="Lane_Yellow")
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf:
        bsdf.inputs['Base Color'].default_value = (1.0, 0.75, 0.05, 1.0) # Vibrant yellow
        bsdf.inputs['Roughness'].default_value = 0.4
    return mat

def create_white_line_material():
    """Creates a reflective white boundary marking material."""
    mat = bpy.data.materials.new(name="Lane_White")
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf:
        bsdf.inputs['Base Color'].default_value = (0.95, 0.95, 0.95, 1.0)
        bsdf.inputs['Roughness'].default_value = 0.4
    return mat

def build_curved_track(radius=45.0, width=8.0, segments=128):
    """Generates an oval racecourse/road track with dual lanes."""
    mesh = bpy.data.meshes.new("RoadTrackMesh")
    obj = bpy.data.objects.new("RoadTrack-col", mesh) # '-col' flag triggers Godot collider
    bpy.context.collection.objects.link(obj)

    bm = bmesh.new()
    asphalt_mat = create_road_material()
    obj.data.materials.append(asphalt_mat)

    half_w = width / 2.0
    straight_len = 50.0

    # Generate path vertices
    profile_pts = []
    for i in range(segments):
        t = i / float(segments)
        angle = t * 2.0 * math.pi

        # Oval geometry: two semicircles + two straight links
        if 0 <= angle < math.pi:
            cx = radius * math.cos(angle)
            cz = radius * math.sin(angle) + (straight_len / 2.0)
            tangent = (-math.sin(angle), 0, math.cos(angle))
        else:
            cx = radius * math.cos(angle)
            cz = radius * math.sin(angle) - (straight_len / 2.0)
            tangent = (-math.sin(angle), 0, math.cos(angle))

        # Normal perpendicular to tangent on XZ plane
        norm_x = -tangent[2]
        norm_z = tangent[0]
        length = math.sqrt(norm_x**2 + norm_z**2)
        norm_x /= length
        norm_z /= length

        # Left edge and right edge
        v_left = bm.verts.new((cx - norm_x * half_w, 0.0, cz - norm_z * half_w))
        v_right = bm.verts.new((cx + norm_x * half_w, 0.0, cz + norm_z * half_w))
        profile_pts.append((v_left, v_right))

    bm.verts.ensure_lookup_table()

    # Create quad faces along the loop
    for i in range(segments):
        next_i = (i + 1) % segments
        v1, v2 = profile_pts[i]
        v3, v4 = profile_pts[next_i]
        bm.faces.new([v1, v2, v4, v3])

    bm.to_mesh(mesh)
    bm.free()

    # Add center dashed yellow stripe
    _build_center_markings(radius, straight_len, segments, create_yellow_line_material())
    print("Roadway track successfully generated in Blender!")

def _build_center_markings(radius, straight_len, segments, yellow_mat):
    """Adds raised thin mesh strips for center line detection in OpenCV."""
    mesh = bpy.data.meshes.new("CenterStripeMesh")
    obj = bpy.data.objects.new("CenterStripe", mesh)
    bpy.context.collection.objects.link(obj)
    obj.data.materials.append(yellow_mat)

    bm = bmesh.new()
    stripe_w = 0.18 # 18 cm width

    for i in range(0, segments, 2): # alternating for dashed effect
        t1 = i / float(segments)
        t2 = (i + 0.7) / float(segments)
        a1 = t1 * 2.0 * math.pi
        a2 = t2 * 2.0 * math.pi

        p1_x = radius * math.cos(a1)
        p1_z = radius * math.sin(a1)
        p2_x = radius * math.cos(a2)
        p2_z = radius * math.sin(a2)

        v1 = bm.verts.new((p1_x - stripe_w, 0.02, p1_z))
        v2 = bm.verts.new((p1_x + stripe_w, 0.02, p1_z))
        v3 = bm.verts.new((p2_x + stripe_w, 0.02, p2_z))
        v4 = bm.verts.new((p2_x - stripe_w, 0.02, p2_z))
        bm.faces.new([v1, v2, v3, v4])

    bm.to_mesh(mesh)
    bm.free()

def export_gltf(filepath="track_environment.glb"):
    """Exports active Blender scene to Godot-ready glTF 2.0 (.glb) format."""
    bpy.ops.export_scene.gltf(
        filepath=filepath,
        export_format='GLB',
        use_selection=False,
        export_apply=True,
        export_yup=True
    )
    print(f"Exported glTF asset: {filepath}")

if __name__ == "__main__":
    clean_scene()
    build_curved_track()
    # export_gltf("track_environment.glb")