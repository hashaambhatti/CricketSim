extends Node3D

const BatterAIScript = preload("res://batter_ai.gd")
const CricketCharacterScript = preload("res://cricket_character.gd")
const StadiumBuilderScript = preload("res://stadium_builder.gd")

var stadium: Node3D
var batter_char: Node3D
var bowler_char: Node3D
var ball_node: RigidBody3D
var ball_shadow_ring: MeshInstance3D
var ai_node: AIController3D
var active_cam: Camera3D

# Trail breadcrumbs showing straight leather-ball trajectory & crisp bounce
var trail_nodes: Array[MeshInstance3D] = []
var trail_timer: float = 0.0
var trail_write_idx: int = 0

# Character animation state
var elapsed_time: float = 0.0
var bat_swing_timer: float = 0.0
var bat_swing_duration: float = 0.44
var bat_last_yaw: float = 0.0
var bat_last_power_norm: float = 0.5

# Camera presets (press C to cycle)
var cam_index: int = 0
var cam_presets := [
	{"name": "Behind Batter", "pos": Vector3(1.18, 3.05, -14.8), "target": Vector3(0.0, 0.92, 2.4), "fov": 54.0},
	{"name": "TV Behind Bowler", "pos": Vector3(-0.75, 2.95, 16.4), "target": Vector3(0.15, 0.92, -8.5), "fov": 44.0},
	{"name": "Square Leg Side", "pos": Vector3(15.5, 3.6, -2.0), "target": Vector3(0.0, 0.95, -2.5), "fov": 46.0},
]

# Match scoreboard state
var hud_score_label: Label
var hud_mode_label: Label
var hud_cam_label: Label
var total_balls: int = 0
var total_runs: int = 0
var total_outs: int = 0
var last_outcome: String = "-"
var current_mode: String = "PREVIEW"

const BOUNDARY_RADIUS := 55.0
const PITCH_LENGTH := 20.12
const STUMPS_Z := 10.06
const BATTER_POS := Vector3(0.44, 0.0, -8.84) # Right-handed stance on leg side facing off side (-X)
const BOWLER_MARK_Z := 15.0                   # Top of bowler run-up
const BOWLER_RELEASE_Z := 8.85                # Popping crease release line
const BOWLER_X := 0.56                        # Left-arm over the wicket (left shoulder -> x=+0.35m!)


func _ready() -> void:
	stadium = StadiumBuilderScript.new()
	stadium.name = "Stadium"
	add_child(stadium)
	stadium.build_stadium(BOUNDARY_RADIUS, PITCH_LENGTH)

	_setup_camera()
	ball_node = _setup_ball()
	_setup_ball_trail_and_marker()
	_setup_characters()
	ai_node = _setup_ai(ball_node)
	_setup_hud()

	ai_node.delivery_resolved.connect(_on_delivery_resolved)
	ai_node.bat_swung.connect(_on_bat_swung)
	ai_node.bowler_state_changed.connect(_on_bowler_state_changed)
	ai_node.ball_released_now.connect(_on_ball_released)
	ai_node.connection_mode_changed.connect(_on_mode_changed)

	# Add Sync LAST so it detects AIController3D in the AGENT group
	_setup_sync()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_C:
			cam_index = (cam_index + 1) % cam_presets.size()
			_apply_camera_preset()
		elif event.keycode == KEY_R and ai_node != null:
			ai_node.trigger_manual_next_ball()


func _process(delta: float) -> void:
	elapsed_time += delta

	# Batter procedural animation (2-bone IK locks hands onto bat handle every frame)
	if batter_char != null:
		if bat_swing_timer > 0.0:
			bat_swing_timer = maxf(bat_swing_timer - delta, 0.0)
			var progress := 1.0 - (bat_swing_timer / bat_swing_duration)
			batter_char.animate_batter_swing(progress, bat_last_yaw, bat_last_power_norm)
		else:
			batter_char.animate_batter_stance(elapsed_time)

	# Update ball ground marker ring & subtle trajectory trail
	if ball_node != null and ball_shadow_ring != null:
		ball_shadow_ring.position = Vector3(ball_node.global_position.x, 0.025, ball_node.global_position.z)
		var height_factor := clampf(1.0 - ball_node.global_position.y * 0.14, 0.35, 1.0)
		ball_shadow_ring.scale = Vector3(height_factor, 1.0, height_factor)

		if ai_node != null and (ai_node.phase == "IN_FLIGHT" or ai_node.phase == "HIT_FLIGHT"):
			trail_timer += delta
			if trail_timer >= 0.026:
				trail_timer = 0.0
				_drop_trail_dot(ball_node.global_position)


func _setup_camera() -> void:
	active_cam = Camera3D.new()
	active_cam.name = "BroadcastCamera"
	add_child(active_cam)
	_apply_camera_preset()


func _apply_camera_preset() -> void:
	if active_cam == null:
		return
	var preset: Dictionary = cam_presets[cam_index]
	active_cam.fov = float(preset["fov"])
	active_cam.look_at_from_position(preset["pos"], preset["target"], Vector3.UP)
	if hud_cam_label != null:
		hud_cam_label.text = "C: Camera (%s)  |  R: Next Ball (Preview)" % preset["name"]


func _setup_ball() -> RigidBody3D:
	var ball := RigidBody3D.new()
	ball.name = "Ball"
	ball.mass = 0.16
	ball.can_sleep = false
	# Kinematic flight driven deterministically by batter_ai.gd (zero superball bounce!)
	ball.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	ball.freeze = true
	ball.collision_layer = 0
	ball.collision_mask = 0
	ball.position = Vector3(0.35, 2.08, BOWLER_RELEASE_Z)

	var pmat := PhysicsMaterial.new()
	pmat.bounce = 0.0
	pmat.friction = 0.0
	ball.physics_material_override = pmat

	# Bright red leather cricket ball + white seam ring
	var mesh_inst := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.072
	sphere.height = 0.144
	mesh_inst.mesh = sphere
	var ball_mat := StandardMaterial3D.new()
	ball_mat.albedo_color = Color(0.86, 0.08, 0.10)
	ball_mat.roughness = 0.30
	mesh_inst.material_override = ball_mat
	ball.add_child(mesh_inst)

	var seam := MeshInstance3D.new()
	var seam_torus := TorusMesh.new()
	seam_torus.inner_radius = 0.068
	seam_torus.outer_radius = 0.076
	seam_torus.rings = 24
	seam_torus.ring_segments = 6
	seam.mesh = seam_torus
	var seam_mat := StandardMaterial3D.new()
	seam_mat.albedo_color = Color(0.97, 0.97, 0.95)
	seam.material_override = seam_mat
	seam.rotation_degrees = Vector3(90.0, 0.0, 12.0)
	ball.add_child(seam)

	var col := CollisionShape3D.new()
	var sphere_shape := SphereShape3D.new()
	sphere_shape.radius = 0.072
	col.shape = sphere_shape
	col.disabled = true
	ball.add_child(col)

	add_child(ball)
	return ball


func _setup_ball_trail_and_marker() -> void:
	ball_shadow_ring = MeshInstance3D.new()
	var ring := TorusMesh.new()
	ring.inner_radius = 0.09
	ring.outer_radius = 0.14
	ring.rings = 24
	ring.ring_segments = 4
	ball_shadow_ring.mesh = ring
	var rmat := StandardMaterial3D.new()
	rmat.albedo_color = Color(1.0, 0.92, 0.35, 0.72)
	rmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ball_shadow_ring.material_override = rmat
	add_child(ball_shadow_ring)

	var dot_mesh := SphereMesh.new()
	dot_mesh.radius = 0.032
	dot_mesh.height = 0.064
	var dot_mat := StandardMaterial3D.new()
	dot_mat.albedo_color = Color(1.0, 0.85, 0.35, 0.55)
	dot_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dot_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	for _i in range(26):
		var d := MeshInstance3D.new()
		d.mesh = dot_mesh
		d.material_override = dot_mat
		d.visible = false
		add_child(d)
		trail_nodes.append(d)


func _drop_trail_dot(pos: Vector3) -> void:
	if trail_nodes.is_empty():
		return
	var node: MeshInstance3D = trail_nodes[trail_write_idx]
	node.position = pos
	node.visible = true
	trail_write_idx = (trail_write_idx + 1) % trail_nodes.size()


func _clear_trail() -> void:
	for node in trail_nodes:
		node.visible = false
	trail_write_idx = 0
	trail_timer = 0.0


func _setup_characters() -> void:
	batter_char = CricketCharacterScript.new()
	batter_char.name = "Batter"
	batter_char.position = BATTER_POS
	batter_char.rotation.y = -PI * 0.5
	add_child(batter_char)
	batter_char.build("batter", false)

	bowler_char = CricketCharacterScript.new()
	bowler_char.name = "Bowler"
	bowler_char.position = Vector3(BOWLER_X, 0.0, BOWLER_MARK_Z)
	bowler_char.rotation.y = PI
	add_child(bowler_char)
	bowler_char.build("bowler", true)


func _setup_ai(ball: RigidBody3D) -> AIController3D:
	var ai := BatterAIScript.new()
	ai.name = "AIController3D"
	ai.ball = ball
	ai.batter_pos = BATTER_POS
	ai.stumps_pos = Vector3(0.0, 0.36, -STUMPS_Z)
	ai.bowler_release_fn = Callable(bowler_char, "get_bowling_hand_world_pos")
	ai.add_to_group("AGENT")
	batter_char.add_child(ai)

	if ai.has_method("init"):
		ai.init(batter_char)
	return ai


func _setup_hud() -> void:
	var canvas := CanvasLayer.new()
	var panel := PanelContainer.new()
	panel.position = Vector2(18, 18)

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.08, 0.07, 0.80)
	style.border_color = Color(0.92, 0.78, 0.24, 0.55)
	style.border_width_left = 3
	style.content_margin_left = 14
	style.content_margin_right = 16
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	style.corner_radius_top_left = 6
	style.corner_radius_top_right = 6
	style.corner_radius_bottom_left = 6
	style.corner_radius_bottom_right = 6
	panel.add_theme_stylebox_override("panel", style)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 3)

	hud_score_label = Label.new()
	hud_score_label.add_theme_font_size_override("font_size", 17)
	vbox.add_child(hud_score_label)

	hud_mode_label = Label.new()
	hud_mode_label.add_theme_font_size_override("font_size", 13)
	vbox.add_child(hud_mode_label)

	hud_cam_label = Label.new()
	hud_cam_label.add_theme_font_size_override("font_size", 12)
	hud_cam_label.modulate = Color(0.78, 0.82, 0.80)
	hud_cam_label.text = "C: Camera (%s)  |  R: Next Ball (Preview)" % cam_presets[cam_index]["name"]
	vbox.add_child(hud_cam_label)

	panel.add_child(vbox)
	canvas.add_child(panel)
	add_child(canvas)
	_refresh_hud()


func _setup_sync() -> void:
	var sync_path := ""
	for candidate in [
		"res://addons/godot_rl_agents/sync.gd",
		"res://addons/godot_rl_agents/Sync.gd",
	]:
		if ResourceLoader.exists(candidate):
			sync_path = candidate
			break

	if sync_path == "":
		push_error("Godot RL Agents sync script not found under res://addons/godot_rl_agents/")
		last_outcome = "SYNC MISSING"
		_refresh_hud()
		return

	var sync_script = load(sync_path)
	var sync: Node = sync_script.new()
	sync.name = "Sync"
	if "action_repeat" in sync:
		sync.set("action_repeat", 1)
	if "speed_up" in sync:
		sync.set("speed_up", 8)
	add_child(sync)


# --- Signals from BatterAI ---

func _on_bowler_state_changed(state_name: String, progress: float) -> void:
	if bowler_char == null:
		return
	if state_name == "RUN_UP":
		var bz := lerpf(BOWLER_MARK_Z, BOWLER_RELEASE_Z, progress)
		bowler_char.position = Vector3(BOWLER_X, 0.0, bz)
		bowler_char.animate_bowler_run_up(progress)
	elif state_name == "FOLLOW":
		# Ease-out deceleration over 2.4m past popping crease
		var decel := 1.0 - (1.0 - progress) * (1.0 - progress)
		var bz := lerpf(BOWLER_RELEASE_Z, BOWLER_RELEASE_Z - 2.40, decel)
		bowler_char.position = Vector3(BOWLER_X, 0.0, bz)
		bowler_char.animate_bowler_release_and_follow(progress)


func _on_ball_released() -> void:
	_clear_trail()


func _on_bat_swung(angle: float, power: float, _made_contact: bool) -> void:
	bat_swing_timer = bat_swing_duration
	bat_last_yaw = angle
	bat_last_power_norm = (power + 1.0) * 0.5


func _on_delivery_resolved(outcome: String, runs_scored: int, is_out: bool) -> void:
	total_balls += 1
	total_runs += runs_scored
	if is_out:
		total_outs += 1
	last_outcome = outcome
	_refresh_hud()


func _on_mode_changed(mode_label: String) -> void:
	current_mode = mode_label
	_refresh_hud()


func _refresh_hud() -> void:
	if hud_score_label == null:
		return
	var overs_whole := floori(float(total_balls) / 6.0)
	var overs_rem := total_balls % 6
	var sr := (float(total_runs) / float(total_balls) * 100.0) if total_balls > 0 else 0.0

	hud_score_label.text = (
		"SCORE: %d / %d  (%d.%d ov)   SR: %.1f   LAST: %s"
		% [total_runs, total_outs, overs_whole, overs_rem, sr, last_outcome]
	)

	if current_mode == "RL_TRAIN":
		hud_mode_label.modulate = Color(0.35, 0.95, 0.50)
		hud_mode_label.text = "● RL CONNECTED — Training Active"
	elif current_mode == "RL_WATCH":
		hud_mode_label.modulate = Color(0.38, 0.88, 1.0)
		hud_mode_label.text = "● RL CONNECTED — Watching Trained Model"
	else:
		hud_mode_label.modulate = Color(1.0, 0.78, 0.30)
		hud_mode_label.text = "● PREVIEW MODE — Python not connected (run train.py first)"

	if stadium != null and stadium.has_method("update_scoreboard"):
		stadium.update_scoreboard(total_runs, total_outs, total_balls, last_outcome)
