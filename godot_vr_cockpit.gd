extends Node3D
# Renders Python autopilot telemetry. Cars do not drive themselves.

@export var python_host: String = "127.0.0.1"
@export var listen_port: int = 4243
@export var server_port: int = 4242

const MODEL_YAW := 180.0
const CAR_Y := 0.0

@onready var xr_origin: XROrigin3D = $XROrigin3D
@onready var desktop_camera: Camera3D = $DesktopCamera

var udp_peer: PacketPeerUDP = PacketPeerUDP.new()
var vr_active: bool = false
var cockpit_view: bool = false
var linked: bool = false
var last_packet_at: float = -10.0

var desktop_mouse_captured: bool = false
var head_yaw: float = 0.0
var head_pitch: float = 0.0

var vehicles: Dictionary = {}
var player_root: Node3D
var steering_wheel: Node3D
var cockpit_camera: Camera3D
var path_mesh_instance: MeshInstance3D
var path_material: StandardMaterial3D
var hud: Label
var wait_label: Label

var current_steer: float = 0.0
var current_speed: float = 0.0
var current_mode: String = "WAITING"
var is_autonomous: bool = true
var clouds: Array[Node3D] = []
var birds: Array[Node3D] = []
var window_meshes: Array[MeshInstance3D] = []
var water_mat: StandardMaterial3D
var sun: DirectionalLight3D
var world_env: WorldEnvironment
var night_mode: bool = false
var sky_mat: ProceduralSkyMaterial
var blink_left: MeshInstance3D
var blink_right: MeshInstance3D
var blink_left_light: OmniLight3D
var blink_right_light: OmniLight3D
var head_left: SpotLight3D
var head_right: SpotLight3D
var current_blinker: String = ""
var blink_clock: float = 0.0
var engine_player: AudioStreamPlayer
var tick_player: AudioStreamPlayer
var chime_player: AudioStreamPlayer
var engine_phase: float = 0.0
var tick_samples_left: int = 0
var chime_samples_left: int = 0
var chime_phase: float = 0.0
var last_chime_mode: String = ""
var lane_rect: TextureRect
var lane_texture: ImageTexture
var recording: bool = false
var record_note: String = ""
var traveled_m: float = 0.0
var last_record_pos: Vector3 = Vector3.ZERO
var have_record_pos: bool = false
var record_accum: float = 0.0
var record_frame: int = 0
const LAP_METERS := 342.0
var signal_button: Button
var obstacle_button: Button
var pedestrian_button: Button
var signal_on: bool = false
var obstacle_on: bool = false
var pedestrian_on: bool = false
var signal_sync: float = 0.0
var lamp_reds: Array[MeshInstance3D] = []
var lamp_yellows: Array[MeshInstance3D] = []
var lamp_greens: Array[MeshInstance3D] = []
var glow_reds: Array[OmniLight3D] = []
var glow_yellows: Array[OmniLight3D] = []
var glow_greens: Array[OmniLight3D] = []
var stop_line: MeshInstance3D
var obstacle_root: Node3D
var pedestrian_nodes: Dictionary = {}
var blink_was_on: bool = false


func _ready() -> void:
	_init_xr()
	_cache_world()
	_build_scenery()
	_build_hud()
	_build_path_viz()
	_setup_audio()
	var err := udp_peer.bind(listen_port, python_host)
	if err != OK:
		push_error("Could not bind UDP %s" % listen_port)
	print("[Godot] Waiting for python simulation_server.py on UDP ", listen_port)


func _init_xr() -> void:
	var xr_interface: XRInterface = XRServer.find_interface("OpenXR")
	if xr_interface and xr_interface.initialize():
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		get_viewport().use_xr = true
		vr_active = true
	else:
		vr_active = false
		get_viewport().use_xr = false
		if desktop_camera:
			desktop_camera.current = true


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)

	wait_label = Label.new()
	wait_label.set_anchors_preset(Control.PRESET_FULL_RECT)
	wait_label.offset_top = 48
	wait_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	wait_label.add_theme_font_size_override("font_size", 26)
	wait_label.text = "Waiting for Autopilot brain...\nRun in Git Bash:\nconda activate vr_av\npython simulation_server.py"
	layer.add_child(wait_label)

	hud = Label.new()
	hud.offset_left = 28
	hud.offset_top = 24
	hud.add_theme_font_size_override("font_size", 22)
	hud.modulate = Color(0.55, 0.95, 1.0)
	layer.add_child(hud)

	signal_button = Button.new()
	signal_button.text = "Enable signal"
	signal_button.offset_left = 28
	signal_button.offset_top = 196
	signal_button.offset_right = 210
	signal_button.offset_bottom = 234
	signal_button.pressed.connect(_toggle_signal)
	layer.add_child(signal_button)

	obstacle_button = Button.new()
	obstacle_button.text = "Enable obstacle"
	obstacle_button.offset_left = 28
	obstacle_button.offset_top = 242
	obstacle_button.offset_right = 230
	obstacle_button.offset_bottom = 280
	obstacle_button.pressed.connect(_toggle_obstacle)
	layer.add_child(obstacle_button)

	pedestrian_button = Button.new()
	pedestrian_button.text = "Enable pedestrians"
	pedestrian_button.offset_left = 28
	pedestrian_button.offset_top = 288
	pedestrian_button.offset_right = 280
	pedestrian_button.offset_bottom = 326
	pedestrian_button.pressed.connect(_toggle_pedestrians)
	layer.add_child(pedestrian_button)

	var lane_label := Label.new()
	lane_label.text = "LANE CAMERA"
	lane_label.anchor_left = 1.0
	lane_label.anchor_top = 1.0
	lane_label.anchor_right = 1.0
	lane_label.anchor_bottom = 1.0
	lane_label.offset_left = -176
	lane_label.offset_top = -128
	lane_label.offset_right = -12
	lane_label.offset_bottom = -108
	lane_label.add_theme_font_size_override("font_size", 14)
	lane_label.modulate = Color(0.7, 0.95, 1.0)
	layer.add_child(lane_label)

	lane_rect = TextureRect.new()
	lane_rect.anchor_left = 1.0
	lane_rect.anchor_top = 1.0
	lane_rect.anchor_right = 1.0
	lane_rect.anchor_bottom = 1.0
	lane_rect.offset_left = -176
	lane_rect.offset_top = -104
	lane_rect.offset_right = -12
	lane_rect.offset_bottom = -12
	lane_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	lane_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	layer.add_child(lane_rect)
	lane_texture = ImageTexture.new()


func _build_path_viz() -> void:
	path_material = StandardMaterial3D.new()
	path_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	path_material.albedo_color = Color(0.25, 0.85, 1.0, 0.55)
	path_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	path_material.emission_enabled = true
	path_material.emission = Color(0.2, 0.75, 1.0)
	path_material.emission_energy_multiplier = 2.2
	path_mesh_instance = MeshInstance3D.new()
	path_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(path_mesh_instance)


func _unhandled_input(event: InputEvent) -> void:
	if vr_active:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		desktop_mouse_captured = event.pressed
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if event.pressed else Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseMotion and desktop_mouse_captured:
		head_yaw -= event.relative.x * 0.003
		head_pitch = clamp(head_pitch - event.relative.y * 0.003, deg_to_rad(-40), deg_to_rad(20))
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_C:
			cockpit_view = not cockpit_view
			_apply_camera()
		elif event.keycode == KEY_SPACE:
			is_autonomous = not is_autonomous
			_send({"manual_override": not is_autonomous})
		elif event.keycode == KEY_N:
			_set_night(not night_mode)
		elif event.keycode == KEY_R:
			_toggle_recording()


func _apply_camera() -> void:
	if cockpit_camera:
		cockpit_camera.current = cockpit_view and not vr_active
	if desktop_camera:
		desktop_camera.current = (not cockpit_view) and not vr_active
	var body := player_root.get_node_or_null("Mesh") if player_root else null
	if body:
		body.visible = not cockpit_view
	var cabin := player_root.get_node_or_null("Cockpit") if player_root else null
	if cabin:
		cabin.visible = cockpit_view


func _process(delta: float) -> void:
	_drift_clouds(delta)
	_fly_birds(delta)
	_sync_signal(delta)
	_fill_audio()
	_poll()
	if not is_autonomous:
		_send_manual()
	wait_label.visible = not linked or (Time.get_ticks_msec() / 1000.0 - last_packet_at) > 1.2
	if wait_label.visible:
		return
	_update_wheel_and_hud()
	_update_camera()
	_update_blinkers(delta)
	_update_recording(delta)


func _poll() -> void:
	while udp_peer.get_available_packet_count() > 0:
		var raw := udp_peer.get_packet()
		var json := JSON.new()
		if json.parse(raw.get_string_from_utf8()) != OK:
			continue
		if typeof(json.data) != TYPE_DICTIONARY:
			continue
		_apply_telemetry(json.data)
		linked = true
		last_packet_at = Time.get_ticks_msec() / 1000.0


func _apply_telemetry(data: Dictionary) -> void:
	if data.has("player"):
		var p: Dictionary = data["player"]
		var ego := _ensure_vehicle(str(p.get("id", "ego")), str(p.get("model", "sedan")), true)
		_pose(ego, p)
		current_steer = float(p.get("steer_deg", 0.0))
		current_speed = float(p.get("speed_kph", 0.0))
		current_mode = str(p.get("mode", "LANE_KEEP"))
		current_blinker = str(p.get("blinker", ""))
		_note_mode_chime(current_mode)
		if is_autonomous:
			is_autonomous = str(p.get("mode", "")) != "MANUAL"
		if data.has("lane_jpeg"):
			_show_lane_frame(str(data["lane_jpeg"]))

	if data.has("npcs"):
		for npc in data["npcs"]:
			if typeof(npc) != TYPE_DICTIONARY:
				continue
			var node := _ensure_vehicle(str(npc.get("id", "npc")), str(npc.get("model", "suv")), false)
			_pose(node, npc)

	if data.has("path"):
		_draw_path(data["path"])
	if data.has("signal") and typeof(data["signal"]) == TYPE_DICTIONARY:
		_show_signal(str(data["signal"].get("state", "off")))
	if data.has("obstacle") and typeof(data["obstacle"]) == TYPE_DICTIONARY:
		_show_obstacle(data["obstacle"])
	if data.has("pedestrians") and typeof(data["pedestrians"]) == TYPE_DICTIONARY:
		_show_pedestrians(data["pedestrians"])


func _ensure_vehicle(id: String, model: String, is_ego: bool) -> Node3D:
	if vehicles.has(id):
		return vehicles[id]
	var root := Node3D.new()
	root.name = id
	add_child(root)

	var packed: PackedScene = _load_model(model)
	if packed:
		var inst := packed.instantiate()
		inst.name = "Mesh"
		inst.rotation_degrees.y = MODEL_YAW
		root.add_child(inst)
	else:
		root.add_child(_fallback_car(is_ego))

	_paint_car(root, Color(0.92, 0.93, 0.95) if is_ego else _traffic_color(id))
	if is_ego:
		player_root = root
		_attach_cockpit(root)
		if desktop_camera:
			desktop_camera.reparent(root)
			desktop_camera.position = Vector3(0.0, 3.6, 10.5)
			desktop_camera.rotation_degrees = Vector3(-16, 0, 0)
			desktop_camera.current = true
		if xr_origin:
			xr_origin.reparent(root)
			xr_origin.position = Vector3(0.34, 1.18, -0.05)
		_attach_lamps(root)
		_apply_camera()

	vehicles[id] = root
	return root


func _load_model(model: String) -> PackedScene:
	var path := "res://cars/%s.glb" % model
	if ResourceLoader.exists(path):
		return load(path)
	if ResourceLoader.exists("res://cars/sedan.glb"):
		return load("res://cars/sedan.glb")
	return null


func _fallback_car(is_ego: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(1.8, 1.2, 4.4)
	mi.mesh = box
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.12, 0.12, 0.14) if is_ego else Color(0.7, 0.15, 0.12)
	mi.material_override = mat
	mi.position.y = 0.6
	return mi


func _traffic_color(id: String) -> Color:
	match id:
		"npc0":
			return Color(0.75, 0.12, 0.1)
		"npc1":
			return Color(0.95, 0.78, 0.15)
		"npc2":
			return Color(0.12, 0.18, 0.55)
		"npc3":
			return Color(0.15, 0.15, 0.16)
		"npc4":
			return Color(0.85, 0.85, 0.88)
		"npc5":
			return Color(0.1, 0.45, 0.32)
		"npc6":
			return Color(0.55, 0.15, 0.55)
		"npc7":
			return Color(0.85, 0.45, 0.15)
		"npc8":
			return Color(0.2, 0.25, 0.3)
		_:
			return Color(0.2, 0.45, 0.75)


func _paint_car(root: Node3D, color: Color) -> void:
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var lname := String(node.name).to_lower()
		if "wheel" in lname:
			continue
		var mat := StandardMaterial3D.new()
		mat.albedo_color = color
		mat.roughness = 0.35
		mat.metallic = 0.55
		node.material_override = mat


func _build_scenery() -> void:
	var world := Node3D.new()
	world.name = "Scenery"
	add_child(world)
	_build_lake(world)
	_build_buildings(world)
	_build_clouds(world)
	_build_birds(world)
	_build_signal(world)
	_build_obstacle(world)
	_build_pedestrians(world)


func _build_lake(world: Node3D) -> void:
	# Same stadium shape as the road, just inside the asphalt.
	_add_stadium(world, 35.4, 22.5, 0.02, Color(0.76, 0.7, 0.52), false)
	_add_stadium(world, 33.8, 22.5, 0.06, Color(0.1, 0.45, 0.72, 0.94), true)


func _add_stadium(parent: Node3D, radius: float, half_straight: float, y: float, color: Color, water: bool) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pts := PackedVector2Array()
	var steps := 28
	var i := 0
	while i <= steps:
		var theta: float = PI * float(i) / float(steps)
		pts.append(Vector2(radius * cos(theta), half_straight + radius * sin(theta)))
		i += 1
	i = 0
	while i <= steps:
		var theta: float = PI + PI * float(i) / float(steps)
		pts.append(Vector2(radius * cos(theta), -half_straight + radius * sin(theta)))
		i += 1
	var center := Vector3(0, y, 0)
	var count := pts.size()
	i = 0
	while i < count:
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[(i + 1) % count]
		st.set_normal(Vector3.UP)
		st.add_vertex(center)
		st.set_normal(Vector3.UP)
		st.add_vertex(Vector3(a.x, y, a.y))
		st.set_normal(Vector3.UP)
		st.add_vertex(Vector3(b.x, y, b.y))
		i += 1
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.08 if water else 0.95
	if water:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.metallic = 0.25
		mat.emission_enabled = true
		mat.emission = Color(0.04, 0.18, 0.32)
		mat.emission_energy_multiplier = 0.35
		water_mat = mat
	mi.material_override = mat
	parent.add_child(mi)


func _build_buildings(world: Node3D) -> void:
	var colors: Array[Color] = [
		Color(0.78, 0.79, 0.82),
		Color(0.62, 0.68, 0.74),
		Color(0.84, 0.8, 0.72),
		Color(0.5, 0.53, 0.58),
		Color(0.72, 0.58, 0.5),
	]
	var heights: Array[float] = [16.0, 24.0, 14.0, 30.0, 18.0, 22.0, 12.0, 28.0, 20.0]
	var number := 101
	# Solid west wall. No gaps, so the left side reads as buildings only.
	var row := 0
	while row < 9:
		var height: float = heights[row]
		var z: float = -56.0 + float(row) * 14.0
		_add_building(world, Vector3(-60.0, height * 0.5, z), Vector3(14.0, height, 14.0), colors[row % colors.size()], number, -90.0, 7.15)
		number += 2
		row += 1
	# A second row just behind the west wall and the east side.
	var back := 0
	while back < 6:
		var height_b: float = heights[(back + 1) % heights.size()]
		var z_b: float = -40.0 + float(back) * 16.0
		_add_building(world, Vector3(-78.0, height_b * 0.5, z_b), Vector3(12.0, height_b, 14.0), colors[(back + 2) % colors.size()], number, -90.0, 6.15)
		number += 2
		if absf(z_b) > 18.0:
			var height_e: float = heights[(back + 4) % heights.size()]
			_add_building(world, Vector3(78.0, height_e * 0.5, z_b), Vector3(12.0, height_e, 14.0), colors[back % colors.size()], number, 90.0, 6.15)
			number += 2
		back += 1
	# East side, with a gap at z=0 for the society exit.
	row = 0
	while row < 9:
		var z: float = -56.0 + float(row) * 14.0
		if absf(z) > 16.0:
			var height: float = heights[(row + 3) % heights.size()]
			_add_building(world, Vector3(60.0, height * 0.5, z), Vector3(14.0, height, 14.0), colors[row % colors.size()], number, 90.0, 7.15)
			number += 2
		row += 1
	var end_i := 0
	while end_i < 5:
		var x: float = -28.0 + float(end_i) * 14.0
		var height_n: float = heights[end_i]
		_add_building(world, Vector3(x, height_n * 0.5, 80.0), Vector3(14.0, height_n, 12.0), colors[end_i % colors.size()], number, 0.0, 6.15)
		number += 2
		var height_s: float = heights[(end_i + 2) % heights.size()]
		_add_building(world, Vector3(x, height_s * 0.5, -80.0), Vector3(14.0, height_s, 12.0), colors[(end_i + 1) % colors.size()], number, 180.0, 6.15)
		number += 2
		end_i += 1
	_add_building(world, Vector3(-48.0, 9.0, 94.0), Vector3(12.0, 18.0, 12.0), colors[1], number, 0.0, 6.15)
	number += 2
	_add_building(world, Vector3(48.0, 11.0, 94.0), Vector3(12.0, 22.0, 12.0), colors[3], number, 0.0, 6.15)
	number += 2
	_add_building(world, Vector3(-48.0, 8.0, -94.0), Vector3(12.0, 16.0, 12.0), colors[2], number, 180.0, 6.15)
	number += 2
	_add_building(world, Vector3(48.0, 10.0, -94.0), Vector3(12.0, 20.0, 12.0), colors[4], number, 180.0, 6.15)
	_build_exit_road(world)


func _build_exit_road(world: Node3D) -> void:
	var asphalt := Color(0.22, 0.22, 0.24)
	_box(world, Vector3(78.0, 0.05, 8.0), Vector3(92.0, 0.045, 0.0), asphalt, 0.92, 0.0)
	_box(world, Vector3(8.0, 0.04, 0.35), Vector3(70.0, 0.07, -2.4), Color(0.95, 0.85, 0.2), 0.5, 0.0)
	_box(world, Vector3(8.0, 0.04, 0.35), Vector3(86.0, 0.07, -2.4), Color(0.95, 0.85, 0.2), 0.5, 0.0)
	_box(world, Vector3(8.0, 0.04, 0.35), Vector3(102.0, 0.07, -2.4), Color(0.95, 0.85, 0.2), 0.5, 0.0)
	var sign := Label3D.new()
	sign.text = "EXIT"
	sign.font_size = 72
	sign.pixel_size = 0.012
	sign.modulate = Color(0.95, 0.9, 0.55)
	sign.position = Vector3(78.0, 4.2, 5.5)
	sign.rotation_degrees.y = 90.0
	world.add_child(sign)


func _add_building(parent: Node3D, pos: Vector3, size: Vector3, color: Color, number: int, face_yaw: float, face_dist: float) -> void:
	var block := Node3D.new()
	block.position = pos
	parent.add_child(block)
	_box(block, size, Vector3.ZERO, color, 0.72, 0.05)
	var glass := Color(0.15, 0.22, 0.32)
	var floors := int(size.y / 4.0)
	var floor := 0
	while floor < floors:
		var y: float = -size.y * 0.5 + 2.2 + float(floor) * 4.0
		window_meshes.append(_box(block, Vector3(size.x * 0.82, 0.7, 0.12), Vector3(0, y, size.z * 0.5 + 0.02), glass, 0.2, 0.4))
		window_meshes.append(_box(block, Vector3(size.x * 0.82, 0.7, 0.12), Vector3(0, y, -size.z * 0.5 - 0.02), glass, 0.2, 0.4))
		floor += 1
	var sign := Node3D.new()
	sign.rotation_degrees.y = face_yaw
	block.add_child(sign)
	var label := Label3D.new()
	label.text = str(number)
	label.font_size = 56
	label.pixel_size = 0.014
	label.modulate = Color(0.96, 0.9, 0.62)
	label.position = Vector3(0, size.y * 0.32, -(face_dist))
	label.outline_modulate = Color(0, 0, 0)
	label.outline_size = 8
	sign.add_child(label)


func _build_clouds(world: Node3D) -> void:
	var spots: Array[Vector3] = [
		Vector3(-70, 48, -20),
		Vector3(-20, 56, 30),
		Vector3(30, 44, -40),
		Vector3(80, 52, 10),
		Vector3(10, 60, 70),
		Vector3(-90, 46, 55),
		Vector3(50, 58, -75),
	]
	for i in spots.size():
		var cloud := Node3D.new()
		cloud.position = spots[i]
		cloud.set_meta("speed", 1.6 + float(i) * 0.35)
		world.add_child(cloud)
		var puff_mat := StandardMaterial3D.new()
		puff_mat.albedo_color = Color(1, 1, 1, 0.92)
		puff_mat.roughness = 1.0
		puff_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_add_cloud_puff(cloud, Vector3.ZERO, Vector3(14, 3.2, 8), puff_mat)
		_add_cloud_puff(cloud, Vector3(6, -0.4, 1), Vector3(9, 2.6, 6), puff_mat)
		_add_cloud_puff(cloud, Vector3(-6, -0.3, -1), Vector3(8, 2.4, 5), puff_mat)
		clouds.append(cloud)


func _add_cloud_puff(cloud: Node3D, offset: Vector3, puff_scale: Vector3, puff_mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 2.0
	mi.mesh = sphere
	mi.position = offset
	mi.scale = puff_scale
	mi.material_override = puff_mat
	cloud.add_child(mi)


func _drift_clouds(delta: float) -> void:
	for cloud in clouds:
		cloud.position.x += float(cloud.get_meta("speed")) * delta
		if cloud.position.x > 140.0:
			cloud.position.x = -140.0


func _toggle_signal() -> void:
	signal_on = not signal_on
	signal_button.text = "Signal on" if signal_on else "Enable signal"
	if stop_line:
		stop_line.visible = signal_on
	_send_toggles()
	signal_sync = 0.0


func _toggle_obstacle() -> void:
	obstacle_on = not obstacle_on
	obstacle_button.text = "Obstacle on" if obstacle_on else "Enable obstacle"
	_send_toggles()
	signal_sync = 0.0


func _toggle_pedestrians() -> void:
	pedestrian_on = not pedestrian_on
	pedestrian_button.text = "Pedestrians on (red)" if pedestrian_on else "Enable pedestrians"
	_send_toggles()
	signal_sync = 0.0


func _sync_signal(delta: float) -> void:
	signal_sync += delta
	if signal_sync < 0.5:
		return
	signal_sync = 0.0
	_send_toggles()


func _send_toggles() -> void:
	_send({
		"signal_enabled": signal_on,
		"obstacle_enabled": obstacle_on,
		"pedestrian_enabled": pedestrian_on,
	})


func _build_signal(world: Node3D) -> void:
	# Mast on the outer shoulder, arm over both lanes, heads facing traffic.
	_box(world, Vector3(0.7, 9.0, 0.7), Vector3(49.2, 4.5, 3.2), Color(0.1, 0.1, 0.11), 0.45, 0.25)
	_box(world, Vector3(14.5, 0.5, 0.5), Vector3(42.0, 8.7, 3.2), Color(0.1, 0.1, 0.11), 0.45, 0.25)
	_add_signal_head(world, Vector3(42.2, 6.7, 3.2))
	_add_signal_head(world, Vector3(38.0, 6.7, 3.2))
	stop_line = _box(world, Vector3(11.0, 0.05, 0.7), Vector3(40.2, 0.08, -8.0), Color(1, 1, 1), 0.25, 0.0)
	stop_line.visible = false


func _add_signal_head(world: Node3D, pos: Vector3) -> void:
	var head := Node3D.new()
	head.position = pos
	world.add_child(head)
	_box(head, Vector3(1.35, 3.7, 0.85), Vector3.ZERO, Color(0.05, 0.05, 0.06), 0.35, 0.1)
	# Lamps sit on the face toward oncoming traffic (negative Z).
	var red := _signal_lamp(head, Vector3(0, 1.15, -0.5), Color(0.35, 0.02, 0.02))
	var yellow := _signal_lamp(head, Vector3(0, 0.0, -0.5), Color(0.35, 0.22, 0.02))
	var green := _signal_lamp(head, Vector3(0, -1.15, -0.5), Color(0.02, 0.22, 0.05))
	lamp_reds.append(red)
	lamp_yellows.append(yellow)
	lamp_greens.append(green)
	glow_reds.append(_signal_glow(head, red.position, Color(1.0, 0.05, 0.02)))
	glow_yellows.append(_signal_glow(head, yellow.position, Color(1.0, 0.75, 0.05)))
	glow_greens.append(_signal_glow(head, green.position, Color(0.15, 1.0, 0.25)))


func _signal_lamp(parent: Node3D, pos: Vector3, color: Color) -> MeshInstance3D:
	var lamp := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.48
	sphere.height = 0.96
	lamp.mesh = sphere
	lamp.position = pos
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color.darkened(0.72)
	lamp.material_override = mat
	parent.add_child(lamp)
	return lamp


func _signal_glow(parent: Node3D, pos: Vector3, color: Color) -> OmniLight3D:
	var light := OmniLight3D.new()
	light.position = pos
	light.light_color = color
	light.light_energy = 0.0
	light.omni_range = 18.0
	light.shadow_enabled = false
	parent.add_child(light)
	return light


func _show_signal(state: String) -> void:
	for i in lamp_reds.size():
		_glow_lamp(lamp_reds[i], glow_reds[i], state == "red", Color(1.0, 0.04, 0.02))
		_glow_lamp(lamp_yellows[i], glow_yellows[i], state == "yellow", Color(1.0, 0.78, 0.05))
		_glow_lamp(lamp_greens[i], glow_greens[i], state == "green", Color(0.1, 1.0, 0.22))


func _glow_lamp(lamp: MeshInstance3D, light: OmniLight3D, active: bool, color: Color) -> void:
	if lamp == null:
		return
	var mat := lamp.material_override as StandardMaterial3D
	if mat:
		mat.albedo_color = color if active else color.darkened(0.78)
	if light:
		light.light_energy = 10.0 if active else 0.0
		light.light_color = color


func _build_obstacle(world: Node3D) -> void:
	obstacle_root = Node3D.new()
	obstacle_root.name = "Obstacle"
	obstacle_root.visible = false
	world.add_child(obstacle_root)
	_box(obstacle_root, Vector3(0.18, 1.35, 0.18), Vector3(-0.85, 0.67, 0), Color(0.15, 0.15, 0.16), 0.4, 0.2)
	_box(obstacle_root, Vector3(0.18, 1.35, 0.18), Vector3(0.85, 0.67, 0), Color(0.15, 0.15, 0.16), 0.4, 0.2)
	_box(obstacle_root, Vector3(2.1, 0.28, 0.12), Vector3(0, 1.05, 0), Color(0.95, 0.45, 0.05), 0.45, 0.0)
	_box(obstacle_root, Vector3(2.1, 0.28, 0.12), Vector3(0, 0.68, 0), Color(0.95, 0.95, 0.95), 0.45, 0.0)
	_box(obstacle_root, Vector3(2.1, 0.28, 0.12), Vector3(0, 0.31, 0), Color(0.95, 0.45, 0.05), 0.45, 0.0)


func _show_obstacle(data: Dictionary) -> void:
	if obstacle_root == null:
		return
	obstacle_root.visible = bool(data.get("enabled", false))
	if obstacle_root.visible:
		_pose(obstacle_root, data)


func _build_pedestrians(world: Node3D) -> void:
	_make_pedestrian(world, "ped0", Color(0.15, 0.35, 0.75))
	_make_pedestrian(world, "ped1", Color(0.7, 0.2, 0.25))


func _make_pedestrian(world: Node3D, id: String, shirt: Color) -> void:
	var person := Node3D.new()
	person.name = id
	person.visible = false
	world.add_child(person)
	_box(person, Vector3(0.38, 0.7, 0.22), Vector3(0, 1.05, 0), shirt, 0.6, 0.0)
	_box(person, Vector3(0.36, 0.12, 0.2), Vector3(0, 1.42, 0), Color(0.93, 0.76, 0.62), 0.55, 0.0)
	var head := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.16
	sphere.height = 0.32
	head.mesh = sphere
	head.position = Vector3(0, 1.68, 0)
	var skin := StandardMaterial3D.new()
	skin.albedo_color = Color(0.93, 0.76, 0.62)
	head.material_override = skin
	person.add_child(head)
	_box(person, Vector3(0.12, 0.55, 0.12), Vector3(-0.1, 0.28, 0), Color(0.15, 0.15, 0.18), 0.7, 0.0)
	_box(person, Vector3(0.12, 0.55, 0.12), Vector3(0.1, 0.28, 0), Color(0.15, 0.15, 0.18), 0.7, 0.0)
	pedestrian_nodes[id] = person


func _show_pedestrians(data: Dictionary) -> void:
	var enabled := bool(data.get("enabled", false))
	var people: Array = data.get("people", [])
	var seen := {}
	for person in people:
		if typeof(person) != TYPE_DICTIONARY:
			continue
		var id := str(person.get("id", ""))
		if not pedestrian_nodes.has(id):
			continue
		var node: Node3D = pedestrian_nodes[id]
		node.visible = enabled
		seen[id] = true
		if enabled:
			_pose(node, person)
	for id in pedestrian_nodes.keys():
		if not seen.has(id):
			pedestrian_nodes[id].visible = false


func _build_birds(world: Node3D) -> void:
	var centers: Array[Vector3] = [
		Vector3(0, 0, 0),
		Vector3(-30, 0, 20),
		Vector3(24, 0, -16),
		Vector3(-12, 0, -28),
		Vector3(36, 0, 22),
		Vector3(8, 0, 34),
		Vector3(-40, 0, -8),
		Vector3(16, 0, 8),
	]
	var i := 0
	while i < centers.size():
		var bird := Node3D.new()
		bird.set_meta("phase", float(i) * 0.8)
		bird.set_meta("radius", 14.0 + float(i % 3) * 6.0)
		bird.set_meta("height", 14.0 + float(i % 4) * 3.5)
		bird.set_meta("speed", 0.28 + float(i) * 0.04)
		bird.set_meta("center", centers[i])
		world.add_child(bird)
		var body := MeshInstance3D.new()
		var body_mesh := SphereMesh.new()
		body_mesh.radius = 0.18
		body_mesh.height = 0.55
		body.mesh = body_mesh
		body.rotation_degrees = Vector3(0, 0, 90)
		body.material_override = _bird_mat()
		bird.add_child(body)
		var left_wing := _bird_wing()
		left_wing.position = Vector3(-0.05, 0.02, 0)
		bird.add_child(left_wing)
		var right_wing := _bird_wing()
		right_wing.position = Vector3(0.05, 0.02, 0)
		bird.add_child(right_wing)
		bird.set_meta("left_wing", left_wing)
		bird.set_meta("right_wing", right_wing)
		birds.append(bird)
		i += 1


func _bird_mat() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.12, 0.12, 0.14)
	mat.roughness = 0.7
	return mat


func _bird_wing() -> MeshInstance3D:
	var wing := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.55, 0.03, 0.18)
	wing.mesh = box
	wing.material_override = _bird_mat()
	return wing


func _fly_birds(delta: float) -> void:
	for bird in birds:
		var phase: float = float(bird.get_meta("phase")) + delta * float(bird.get_meta("speed"))
		bird.set_meta("phase", phase)
		var center: Vector3 = bird.get_meta("center")
		var radius: float = float(bird.get_meta("radius"))
		var height: float = float(bird.get_meta("height")) + sin(phase * 2.2) * 1.1
		var pos := Vector3(center.x + cos(phase) * radius, height, center.z + sin(phase) * radius * 0.7)
		var ahead := Vector3(center.x + cos(phase + 0.08) * radius, height, center.z + sin(phase + 0.08) * radius * 0.7)
		bird.position = pos
		if ahead.distance_to(pos) > 0.05:
			bird.look_at(ahead, Vector3.UP)
		var flap: float = sin(phase * 16.0) * 0.7
		var left_wing: MeshInstance3D = bird.get_meta("left_wing")
		var right_wing: MeshInstance3D = bird.get_meta("right_wing")
		left_wing.rotation.z = flap
		right_wing.rotation.z = -flap


func _box(parent: Node3D, size: Vector3, pos: Vector3, color: Color, rough := 0.4, metal := 0.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.position = pos
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = rough
	mat.metallic = metal
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func _attach_cockpit(car: Node3D) -> void:
	# Model 3 style cabin: dark dash, center screen, wheel in the driver's view.
	var cabin := Node3D.new()
	cabin.name = "Cockpit"
	car.add_child(cabin)

	_box(cabin, Vector3(1.7, 0.22, 0.55), Vector3(0.05, 0.78, 0.95), Color(0.07, 0.07, 0.08), 0.55, 0.1)
	_box(cabin, Vector3(1.7, 0.35, 0.08), Vector3(0.05, 0.95, 1.18), Color(0.05, 0.05, 0.06), 0.4, 0.2)
	_box(cabin, Vector3(0.42, 0.22, 0.02), Vector3(0.15, 0.9, 1.12), Color(0.02, 0.02, 0.025), 0.15, 0.05)

	var screen := Label3D.new()
	screen.name = "CenterScreen"
	screen.position = Vector3(0.15, 0.9, 1.1)
	screen.font_size = 48
	screen.modulate = Color(0.45, 0.95, 1.0)
	screen.text = "AUTOPILOT"
	screen.pixel_size = 0.0012
	cabin.add_child(screen)
	cabin.set_meta("screen", screen)

	steering_wheel = Node3D.new()
	steering_wheel.name = "SteeringWheel"
	steering_wheel.position = Vector3(0.34, 0.9, 0.72)
	cabin.add_child(steering_wheel)

	var rubber := StandardMaterial3D.new()
	rubber.albedo_color = Color(0.04, 0.04, 0.045)
	rubber.roughness = 0.45
	var rim := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.16
	torus.outer_radius = 0.195
	rim.mesh = torus
	rim.material_override = rubber
	rim.rotation_degrees = Vector3(72, 0, 0)
	steering_wheel.add_child(rim)

	var chrome := StandardMaterial3D.new()
	chrome.albedo_color = Color(0.82, 0.84, 0.88)
	chrome.metallic = 0.9
	chrome.roughness = 0.2
	for angle in [0.0, 120.0, 240.0]:
		var spoke := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.012
		cyl.bottom_radius = 0.012
		cyl.height = 0.17
		spoke.mesh = cyl
		spoke.material_override = chrome
		spoke.rotation_degrees = Vector3(72, 0, angle)
		steering_wheel.add_child(spoke)
	var cap := MeshInstance3D.new()
	var cap_mesh := CylinderMesh.new()
	cap_mesh.top_radius = 0.04
	cap_mesh.bottom_radius = 0.04
	cap_mesh.height = 0.02
	cap.mesh = cap_mesh
	cap.material_override = chrome
	cap.rotation_degrees = Vector3(72, 0, 0)
	steering_wheel.add_child(cap)

	cockpit_camera = Camera3D.new()
	cockpit_camera.name = "CockpitCamera"
	cockpit_camera.fov = 62.0
	cockpit_camera.position = Vector3(0.34, 1.22, 0.22)
	cockpit_camera.current = false
	car.add_child(cockpit_camera)
	cabin.visible = false


func _pose(node: Node3D, data: Dictionary) -> void:
	if not data.has("pos") or not data.has("look"):
		return
	var pos: Array = data["pos"]
	var look: Array = data["look"]
	node.global_position = Vector3(float(pos[0]), CAR_Y, float(pos[2]))
	var look_at := Vector3(float(look[0]), CAR_Y, float(look[2]))
	if look_at.distance_to(node.global_position) > 0.2:
		node.look_at(look_at, Vector3.UP)


func _draw_path(points: Array) -> void:
	if points.size() < 3:
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	st.set_material(path_material)
	for i in points.size():
		var p: Array = points[i]
		var a := Vector3(float(p[0]), 0.06, float(p[2]))
		var b: Vector3
		if i < points.size() - 1:
			var n: Array = points[i + 1]
			b = Vector3(float(n[0]), 0.06, float(n[2]))
		else:
			var prev: Array = points[i - 1]
			b = a * 2.0 - Vector3(float(prev[0]), 0.06, float(prev[2]))
		var tangent := (b - a)
		var side := Vector3(-tangent.z, 0.0, tangent.x).normalized() * 0.95
		st.add_vertex(a - side)
		st.add_vertex(a + side)
	path_mesh_instance.mesh = st.commit()


func _update_wheel_and_hud() -> void:
	if steering_wheel:
		steering_wheel.rotation_degrees = Vector3(0.0, 0.0, current_steer)
	var screen := player_root.get_node_or_null("Cockpit/CenterScreen") if player_root else null
	if screen is Label3D:
		screen.text = "%s\n%d km/h" % [current_mode.replace("_", " "), int(current_speed)]
	if hud:
		var auto := "AUTOPILOT  ENGAGED" if is_autonomous else "AUTOPILOT  DISENGAGED"
		hud.text = "%s\n%s\n%d km/h\nN night   R record lap   C seat%s" % [
			auto, current_mode.replace("_", " "), int(current_speed),
			("\n" + record_note) if record_note != "" else ""
		]


func _update_camera() -> void:
	if vr_active or player_root == null:
		return
	if cockpit_view and cockpit_camera:
		cockpit_camera.rotation = Vector3(head_pitch, head_yaw, 0.0)
	elif desktop_camera:
		desktop_camera.position = Vector3(0.0, 3.6, 10.5)
		desktop_camera.rotation = Vector3(deg_to_rad(-16.0) + head_pitch, head_yaw, 0.0)


func _send_manual() -> void:
	var steer := 0.0
	var throttle := 0.0
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		steer -= 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		steer += 1.0
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		throttle = 1.0
	_send({"manual_override": true, "steer": steer, "throttle": throttle})


func _send(cmd: Dictionary) -> void:
	udp_peer.set_dest_address(python_host, server_port)
	udp_peer.put_packet(JSON.stringify(cmd).to_utf8_buffer())


func _cache_world() -> void:
	sun = get_node_or_null("DirectionalLight3D")
	world_env = get_node_or_null("WorldEnvironment")
	if world_env and world_env.environment and world_env.environment.sky:
		sky_mat = world_env.environment.sky.sky_material as ProceduralSkyMaterial


func _set_night(enabled: bool) -> void:
	night_mode = enabled
	if sun:
		sun.light_energy = 0.16 if night_mode else 1.35
		sun.light_color = Color(0.65, 0.72, 0.95) if night_mode else Color(1, 1, 1)
	if world_env and world_env.environment:
		world_env.environment.ambient_light_energy = 0.08 if night_mode else 0.55
	if sky_mat:
		if night_mode:
			sky_mat.sky_top_color = Color(0.02, 0.04, 0.12)
			sky_mat.sky_horizon_color = Color(0.16, 0.2, 0.34)
			sky_mat.ground_bottom_color = Color(0.02, 0.025, 0.02)
			sky_mat.ground_horizon_color = Color(0.05, 0.07, 0.05)
		else:
			sky_mat.sky_top_color = Color(0.35, 0.55, 0.85)
			sky_mat.sky_horizon_color = Color(0.75, 0.82, 0.9)
			sky_mat.ground_bottom_color = Color(0.15, 0.18, 0.14)
			sky_mat.ground_horizon_color = Color(0.45, 0.5, 0.42)
	for window in window_meshes:
		var mat := window.material_override as StandardMaterial3D
		if mat == null:
			continue
		mat.emission_enabled = night_mode
		mat.emission = Color(1.0, 0.75, 0.38)
		mat.emission_energy_multiplier = 1.8 if night_mode else 0.0
	if water_mat:
		water_mat.emission_energy_multiplier = 1.15 if night_mode else 0.35
	if head_left:
		head_left.visible = night_mode
	if head_right:
		head_right.visible = night_mode


func _attach_lamps(car: Node3D) -> void:
	blink_left = _make_blinker(car, Vector3(0.72, 0.55, -1.7))
	blink_right = _make_blinker(car, Vector3(-0.72, 0.55, -1.7))
	blink_left_light = _make_blink_light(car, blink_left.position)
	blink_right_light = _make_blink_light(car, blink_right.position)
	head_left = _make_headlight(car, Vector3(-0.45, 0.7, -1.8))
	head_right = _make_headlight(car, Vector3(0.45, 0.7, -1.8))
	head_left.visible = night_mode
	head_right.visible = night_mode


func _make_blinker(car: Node3D, pos: Vector3) -> MeshInstance3D:
	var lamp := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.09
	sphere.height = 0.18
	lamp.mesh = sphere
	lamp.position = pos
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.45, 0.05)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.35, 0.02)
	mat.emission_energy_multiplier = 4.0
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lamp.material_override = mat
	lamp.visible = false
	car.add_child(lamp)
	return lamp


func _make_blink_light(car: Node3D, pos: Vector3) -> OmniLight3D:
	var light := OmniLight3D.new()
	light.position = pos
	light.light_color = Color(1.0, 0.45, 0.05)
	light.light_energy = 0.6
	light.omni_range = 4.0
	light.shadow_enabled = false
	light.visible = false
	car.add_child(light)
	return light


func _make_headlight(car: Node3D, pos: Vector3) -> SpotLight3D:
	var spot := SpotLight3D.new()
	spot.position = pos
	spot.light_color = Color(1.0, 0.95, 0.85)
	spot.light_energy = 6.0
	spot.spot_range = 36.0
	spot.spot_angle = 24.0
	spot.shadow_enabled = false
	spot.visible = false
	car.add_child(spot)
	return spot


func _update_blinkers(delta: float) -> void:
	blink_clock += delta
	var phase_on := fmod(blink_clock, 0.5) < 0.22
	var left_on := current_blinker == "left" and phase_on
	var right_on := current_blinker == "right" and phase_on
	if blink_left:
		blink_left.visible = left_on
	if blink_right:
		blink_right.visible = right_on
	if blink_left_light:
		blink_left_light.visible = left_on
	if blink_right_light:
		blink_right_light.visible = right_on
	var any_on := left_on or right_on
	if any_on and not blink_was_on:
		tick_samples_left = 900
	blink_was_on = any_on


func _setup_audio() -> void:
	engine_player = _make_tone_player(-10.0)
	tick_player = _make_tone_player(-14.0)
	chime_player = _make_tone_player(-8.0)


func _make_tone_player(db: float) -> AudioStreamPlayer:
	var player := AudioStreamPlayer.new()
	var stream := AudioStreamGenerator.new()
	stream.mix_rate = 22050.0
	stream.buffer_length = 0.15
	player.stream = stream
	player.volume_db = db
	add_child(player)
	player.play()
	return player


func _fill_audio() -> void:
	_push_engine()
	_push_tick()
	_push_chime()


func _push_engine() -> void:
	var playback := engine_player.get_stream_playback() as AudioStreamGeneratorPlayback
	if playback == null:
		return
	var mix := 22050.0
	var freq := 48.0 + current_speed * 1.15
	var frames := mini(playback.get_frames_available(), 2048)
	var i := 0
	while i < frames:
		engine_phase += TAU * freq / mix
		var sample := sin(engine_phase) * 0.22
		playback.push_frame(Vector2(sample, sample))
		i += 1


func _push_tick() -> void:
	var playback := tick_player.get_stream_playback() as AudioStreamGeneratorPlayback
	if playback == null:
		return
	var frames := mini(playback.get_frames_available(), 2048)
	var i := 0
	while i < frames:
		var sample := 0.0
		if tick_samples_left > 0:
			sample = randf_range(-0.35, 0.35) * (float(tick_samples_left) / 900.0)
			tick_samples_left -= 1
		playback.push_frame(Vector2(sample, sample))
		i += 1


func _push_chime() -> void:
	var playback := chime_player.get_stream_playback() as AudioStreamGeneratorPlayback
	if playback == null:
		return
	var mix := 22050.0
	var frames := mini(playback.get_frames_available(), 2048)
	var i := 0
	while i < frames:
		var sample := 0.0
		if chime_samples_left > 0:
			var freq := 660.0 if chime_samples_left > 3800 else 880.0
			chime_phase += TAU * freq / mix
			var env := clampf(float(chime_samples_left) / 2000.0, 0.0, 1.0)
			sample = sin(chime_phase) * 0.28 * env
			chime_samples_left -= 1
		playback.push_frame(Vector2(sample, sample))
		i += 1


func _note_mode_chime(mode: String) -> void:
	if mode == last_chime_mode:
		return
	var play_chime := mode == "OVERTAKE" or mode == "MERGE_RIGHT"
	last_chime_mode = mode
	if play_chime:
		chime_samples_left = 7700
		chime_phase = 0.0


func _show_lane_frame(encoded: String) -> void:
	if encoded == "" or lane_rect == null:
		return
	var raw := Marshalls.base64_to_raw(encoded)
	var image := Image.new()
	if image.load_jpg_from_buffer(raw) != OK:
		return
	lane_texture.set_image(image)
	lane_rect.texture = lane_texture


func _toggle_recording() -> void:
	if recording:
		return
	var folder := ProjectSettings.globalize_path("res://demo_frames")
	DirAccess.make_dir_recursive_absolute(folder)
	recording = true
	traveled_m = 0.0
	have_record_pos = false
	record_accum = 0.0
	record_frame = 0
	record_note = "Recording lap"


func _update_recording(delta: float) -> void:
	if not recording or player_root == null:
		return
	var pos := player_root.global_position
	if have_record_pos:
		traveled_m += last_record_pos.distance_to(pos)
	last_record_pos = pos
	have_record_pos = true
	record_accum += delta
	if record_accum >= 1.0 / 15.0:
		record_accum = 0.0
		var view_tex := get_viewport().get_texture()
		if view_tex:
			var image := view_tex.get_image()
			if image:
				var folder := ProjectSettings.globalize_path("res://demo_frames")
				var file_name := "frame_%04d.png" % record_frame
				image.save_png(folder.path_join(file_name))
				record_frame += 1
	if traveled_m >= LAP_METERS and record_frame > 10:
		_finish_recording()


func _finish_recording() -> void:
	recording = false
	var folder := ProjectSettings.globalize_path("res://demo_frames").replace("\\", "/")
	var movie := ProjectSettings.globalize_path("res://demo_lap.mp4")
	var args := PackedStringArray([
		"-y", "-framerate", "15", "-start_number", "0",
		"-i", folder + "/frame_%04d.png",
		"-c:v", "libx264", "-pix_fmt", "yuv420p", movie
	])
	var output: Array = []
	var code := OS.execute("ffmpeg", args, output, true, false)
	if code == 0:
		_clear_frames(folder)
		record_note = "Saved demo_lap.mp4"
	else:
		record_note = "Frames kept in demo_frames"


func _clear_frames(folder: String) -> void:
	var dir := DirAccess.open(folder)
	if dir == null:
		return
	for name in dir.get_files():
		if name.ends_with(".png"):
			dir.remove(name)
