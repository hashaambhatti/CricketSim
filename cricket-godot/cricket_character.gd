extends Node3D

# Articulated low-poly cricket character builder & procedural animator (v3).
# Local coordinate convention:
#   +Z = chest / toes forward
#   +Y = up
#   +X = character's LEFT side
#   -X = character's RIGHT side
#
# v3 fixes:
#   - Exact 2-bone analytical cosine-law IK keeps BOTH gloved hands locked onto
#     the bat handle (0.000 m separation across stance, backlift, swing & follow).
#   - Matching bone mesh lengths (UPPER_ARM_LEN = 0.30, FOREARM_LEN = 0.32).
#   - Full-body hips_pivot so the bowler's gather/bound jump lifts legs + torso together.
#   - Smooth 4-phase left-arm over-the-wicket action with +0.85 rad side-on coil,
#     exact vertical overhead release at PI rad, negative Z cross-body follow-through,
#     and graceful blend back to upright idle (no frozen lunge!).

var role: String = "batter"
var bowling_hand: String = "left"

var hips_pivot: Node3D
var torso_pivot: Node3D
var head_pivot: Node3D
var left_arm_pivot: Node3D
var left_forearm_pivot: Node3D
var right_arm_pivot: Node3D
var right_forearm_pivot: Node3D
var left_leg_pivot: Node3D
var left_shin_pivot: Node3D
var right_leg_pivot: Node3D
var right_shin_pivot: Node3D
var bat_pivot: Node3D
var release_hand_marker: Marker3D

# Rig dimensions kept strictly identical between geometry and IK math
const BASE_HIP_Y := 0.88
const UPPER_ARM_LEN := 0.30
const FOREARM_LEN := 0.32
const L_SHOULDER_POS := Vector3(0.20, 0.40, 0.02)
const R_SHOULDER_POS := Vector3(-0.20, 0.40, 0.02)
const TOP_GRIP_OFFSET := 0.06  # Left (top) hand along handle from top cap
const BOT_GRIP_OFFSET := 0.15  # Right (bottom) hand along handle from top cap
const L_ELBOW_POLE := Vector3(0.38, 0.16, 0.34)
const R_ELBOW_POLE := Vector3(-0.38, 0.16, 0.34)


func build(character_role: String, is_left_arm_bowler: bool = true) -> void:
	role = character_role
	bowling_hand = "left" if is_left_arm_bowler else "right"

	for child in get_children():
		child.queue_free()

	var jersey_color := Color(0.06, 0.36, 0.19) if role == "batter" else Color(0.11, 0.25, 0.56)
	var trim_color := Color(0.92, 0.78, 0.24) if role == "batter" else Color(0.90, 0.24, 0.24)
	var trouser_color := Color(0.07, 0.30, 0.16) if role == "batter" else Color(0.08, 0.17, 0.38)
	var skin_color := Color(0.76, 0.56, 0.42)
	var pad_color := Color(0.95, 0.95, 0.94)
	var shoe_color := Color(0.93, 0.93, 0.93)
	var dark_color := Color(0.12, 0.14, 0.16)

	var mat_jersey := _make_mat(jersey_color, 0.65)
	var mat_trim := _make_mat(trim_color, 0.55)
	var mat_trouser := _make_mat(trouser_color, 0.72)
	var mat_skin := _make_mat(skin_color, 0.72)
	var mat_pad := _make_mat(pad_color, 0.50)
	var mat_shoe := _make_mat(shoe_color, 0.45)
	var mat_dark := _make_mat(dark_color, 0.55)
	var mat_metal := _make_mat(Color(0.70, 0.73, 0.77), 0.30, 0.75)

	# --- Root Hips Pivot (moves whole body cleanly during bowler jump & batter crouch) ---
	hips_pivot = Node3D.new()
	hips_pivot.position = Vector3(0.0, BASE_HIP_Y, 0.0)
	add_child(hips_pivot)

	var pelvis := _make_box(Vector3(0.32, 0.16, 0.20), mat_trouser, Vector3.ZERO)
	hips_pivot.add_child(pelvis)

	# --- Legs (attached under hips_pivot) ---
	left_leg_pivot = Node3D.new()
	left_leg_pivot.position = Vector3(0.10, -0.02, 0.0)
	hips_pivot.add_child(left_leg_pivot)
	left_shin_pivot = _build_leg(left_leg_pivot, mat_trouser, mat_pad, mat_shoe, mat_trim, role == "batter")

	right_leg_pivot = Node3D.new()
	right_leg_pivot.position = Vector3(-0.10, -0.02, 0.0)
	hips_pivot.add_child(right_leg_pivot)
	right_shin_pivot = _build_leg(right_leg_pivot, mat_trouser, mat_pad, mat_shoe, mat_trim, role == "batter")

	# --- Torso (waist pivot directly above hips) ---
	torso_pivot = Node3D.new()
	torso_pivot.position = Vector3(0.0, 0.06, 0.0)
	hips_pivot.add_child(torso_pivot)

	var chest := _make_box(Vector3(0.36, 0.46, 0.22), mat_jersey, Vector3(0.0, 0.24, 0.0))
	torso_pivot.add_child(chest)

	torso_pivot.add_child(_make_box(Vector3(0.04, 0.44, 0.228), mat_trim, Vector3(0.165, 0.24, 0.0)))
	torso_pivot.add_child(_make_box(Vector3(0.04, 0.44, 0.228), mat_trim, Vector3(-0.165, 0.24, 0.0)))
	torso_pivot.add_child(_make_box(Vector3(0.18, 0.06, 0.16), mat_trim, Vector3(0.0, 0.47, 0.0)))

	# --- Neck & Head ---
	head_pivot = Node3D.new()
	head_pivot.position = Vector3(0.0, 0.50, 0.0)
	torso_pivot.add_child(head_pivot)

	head_pivot.add_child(_make_cyl(0.055, 0.062, 0.11, mat_skin, Vector3(0.0, 0.05, 0.0)))
	head_pivot.add_child(_make_sphere(0.118, mat_skin, Vector3(0.0, 0.19, 0.0)))

	if role == "batter":
		_build_helmet(head_pivot, mat_jersey, mat_trim, mat_metal)
	else:
		_build_cap(head_pivot, mat_jersey, mat_trim)

	# --- Arms (exact UPPER_ARM_LEN / FOREARM_LEN for zero-gap IK grip) ---
	left_arm_pivot = Node3D.new()
	left_arm_pivot.position = L_SHOULDER_POS
	torso_pivot.add_child(left_arm_pivot)
	left_forearm_pivot = _build_arm(left_arm_pivot, mat_jersey, mat_skin, mat_pad, mat_trim, role == "batter")

	right_arm_pivot = Node3D.new()
	right_arm_pivot.position = R_SHOULDER_POS
	torso_pivot.add_child(right_arm_pivot)
	right_forearm_pivot = _build_arm(right_arm_pivot, mat_jersey, mat_skin, mat_pad, mat_trim, role == "batter")

	# Bowling hand marker sits directly inside the palm center (-FOREARM_LEN)
	release_hand_marker = Marker3D.new()
	release_hand_marker.position = Vector3(0.0, -FOREARM_LEN, 0.0)
	if bowling_hand == "left":
		left_forearm_pivot.add_child(release_hand_marker)
	else:
		right_forearm_pivot.add_child(release_hand_marker)

	# --- Cricket Bat (basis controlled strictly by _apply_bat_and_hands) ---
	if role == "batter":
		bat_pivot = Node3D.new()
		torso_pivot.add_child(bat_pivot)
		var bat_mesh_group := _build_cricket_bat(mat_dark, mat_trim)
		# DO NOT pre-rotate bat_mesh_group! bat_pivot's Basis already points +Z flat face at bowler.
		bat_pivot.add_child(bat_mesh_group)
		animate_batter_stance(0.0)
	else:
		animate_bowler_idle(0.0)


func _build_leg(
	hip: Node3D,
	mat_trouser: StandardMaterial3D,
	mat_pad: StandardMaterial3D,
	mat_shoe: StandardMaterial3D,
	mat_trim: StandardMaterial3D,
	with_pads: bool
) -> Node3D:
	hip.add_child(_make_cyl(0.088, 0.074, 0.40, mat_trouser, Vector3(0.0, -0.20, 0.0)))

	var shin_pivot := Node3D.new()
	shin_pivot.position = Vector3(0.0, -0.40, 0.0)
	hip.add_child(shin_pivot)

	shin_pivot.add_child(_make_cyl(0.068, 0.056, 0.39, mat_trouser, Vector3(0.0, -0.195, 0.0)))

	if with_pads:
		shin_pivot.add_child(_make_box(Vector3(0.165, 0.42, 0.075), mat_pad, Vector3(0.0, -0.16, 0.062)))
		shin_pivot.add_child(_make_box(Vector3(0.175, 0.14, 0.065), mat_pad, Vector3(0.0, 0.07, 0.068)))
		shin_pivot.add_child(_make_box(Vector3(0.17, 0.038, 0.025), mat_trim, Vector3(0.0, 0.02, 0.10)))
		shin_pivot.add_child(_make_box(Vector3(0.15, 0.018, 0.088), mat_pad, Vector3(0.0, -0.06, 0.02)))
		shin_pivot.add_child(_make_box(Vector3(0.15, 0.018, 0.088), mat_pad, Vector3(0.0, -0.24, 0.02)))

	shin_pivot.add_child(_make_box(Vector3(0.115, 0.075, 0.25), mat_shoe, Vector3(0.0, -0.41, 0.055)))
	shin_pivot.add_child(_make_box(Vector3(0.118, 0.022, 0.255), mat_trim, Vector3(0.0, -0.435, 0.055)))

	return shin_pivot


func _build_arm(
	shoulder: Node3D,
	mat_jersey: StandardMaterial3D,
	mat_skin: StandardMaterial3D,
	mat_pad: StandardMaterial3D,
	mat_trim: StandardMaterial3D,
	with_gloves: bool
) -> Node3D:
	# Shoulder cap + exact UPPER_ARM_LEN sleeve & upper skin
	shoulder.add_child(_make_sphere(0.068, mat_jersey, Vector3.ZERO))
	shoulder.add_child(_make_cyl(0.058, 0.052, 0.20, mat_jersey, Vector3(0.0, -0.10, 0.0)))
	shoulder.add_child(_make_cyl(0.054, 0.050, 0.028, mat_trim, Vector3(0.0, -0.195, 0.0)))
	shoulder.add_child(_make_cyl(0.048, 0.045, 0.10, mat_skin, Vector3(0.0, -0.25, 0.0)))

	var forearm_pivot := Node3D.new()
	forearm_pivot.position = Vector3(0.0, -UPPER_ARM_LEN, 0.0)
	shoulder.add_child(forearm_pivot)

	# Smooth elbow joint sphere eliminates any gap when bent sharply
	forearm_pivot.add_child(_make_sphere(0.046, mat_skin, Vector3.ZERO))
	forearm_pivot.add_child(_make_cyl(0.046, 0.038, FOREARM_LEN - 0.06, mat_skin, Vector3(0.0, -(FOREARM_LEN - 0.06) * 0.5, 0.0)))

	if with_gloves:
		# Padded wrist cuff + batting glove centered squarely around grip point y = -FOREARM_LEN
		forearm_pivot.add_child(_make_box(Vector3(0.088, 0.065, 0.086), mat_pad, Vector3(0.0, -(FOREARM_LEN - 0.075), 0.0)))
		forearm_pivot.add_child(_make_box(Vector3(0.088, 0.095, 0.074), mat_pad, Vector3(0.0, -FOREARM_LEN, 0.0)))
		forearm_pivot.add_child(_make_box(Vector3(0.092, 0.022, 0.078), mat_trim, Vector3(0.0, -(FOREARM_LEN - 0.032), 0.0)))
	else:
		forearm_pivot.add_child(_make_sphere(0.048, mat_skin, Vector3(0.0, -FOREARM_LEN, 0.0)))

	return forearm_pivot


func _build_helmet(
	head: Node3D,
	mat_shell: StandardMaterial3D,
	mat_trim: StandardMaterial3D,
	mat_metal: StandardMaterial3D
) -> void:
	head.add_child(_make_sphere(0.132, mat_shell, Vector3(0.0, 0.215, -0.01)))
	head.add_child(_make_box(Vector3(0.22, 0.09, 0.12), mat_shell, Vector3(0.0, 0.14, -0.07)))
	head.add_child(_make_box(Vector3(0.19, 0.02, 0.10), mat_trim, Vector3(0.0, 0.235, 0.11)))
	for y_off in [0.16, 0.19, 0.215]:
		head.add_child(_make_box(Vector3(0.19, 0.008, 0.008), mat_metal, Vector3(0.0, y_off, 0.142)))
	for x_off in [-0.07, -0.025, 0.025, 0.07]:
		head.add_child(_make_box(Vector3(0.007, 0.075, 0.007), mat_metal, Vector3(x_off, 0.188, 0.142)))


func _build_cap(head: Node3D, mat_cap: StandardMaterial3D, mat_trim: StandardMaterial3D) -> void:
	head.add_child(_make_sphere(0.124, mat_cap, Vector3(0.0, 0.23, -0.005)))
	head.add_child(_make_box(Vector3(0.16, 0.018, 0.11), mat_trim, Vector3(0.0, 0.235, 0.10)))


func _build_cricket_bat(mat_grip: StandardMaterial3D, mat_sticker: StandardMaterial3D) -> Node3D:
	# Pivot at TOP of handle (0, 0, 0), bat hangs down along -Y.
	# Front flat willow face = +Z local. Back spine/ridge = -Z local.
	var bat := Node3D.new()
	var mat_willow := _make_mat(Color(0.89, 0.76, 0.52), 0.42)
	var mat_willow_edge := _make_mat(Color(0.82, 0.67, 0.43), 0.50)
	var mat_toe := _make_mat(Color(0.16, 0.16, 0.18), 0.65)
	var mat_white_band := _make_mat(Color(0.95, 0.95, 0.95), 0.50)

	# Cane handle + rubber grip sleeve (0.0 -> -0.25)
	bat.add_child(_make_cyl(0.0155, 0.0155, 0.30, mat_willow_edge, Vector3(0.0, -0.15, 0.0)))
	bat.add_child(_make_cyl(0.0185, 0.018, 0.25, mat_grip, Vector3(0.0, -0.125, 0.0)))
	for r_i in range(4):
		var ry := -0.04 - float(r_i) * 0.055
		bat.add_child(_make_cyl(0.020, 0.020, 0.009, mat_sticker, Vector3(0.0, ry, 0.0)))

	# Tapered shoulders blending handle into wide blade
	var shoulder_mesh := PrismMesh.new()
	shoulder_mesh.left_to_right = 0.5
	shoulder_mesh.size = Vector3(0.112, 0.095, 0.032)
	var shoulder_inst := MeshInstance3D.new()
	shoulder_inst.mesh = shoulder_mesh
	shoulder_inst.material_override = mat_willow_edge
	shoulder_inst.position = Vector3(0.0, -0.315, 0.0)
	bat.add_child(shoulder_inst)

	# Wide flat front blade (authentic 112mm x 520mm blade profile)
	bat.add_child(_make_box(Vector3(0.112, 0.52, 0.030), mat_willow, Vector3(0.0, -0.59, 0.0)))

	# Beveled spine / ridge along the BACK (-Z)
	var spine_mesh := PrismMesh.new()
	spine_mesh.left_to_right = 0.5
	spine_mesh.size = Vector3(0.106, 0.030, 0.49)
	var spine_inst := MeshInstance3D.new()
	spine_inst.mesh = spine_mesh
	spine_inst.material_override = mat_willow_edge
	spine_inst.position = Vector3(0.0, -0.585, -0.028)
	spine_inst.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	bat.add_child(spine_inst)

	# Subtle brand sticker band on back upper blade & face sweet-spot stripe
	bat.add_child(_make_box(Vector3(0.098, 0.145, 0.006), mat_sticker, Vector3(0.0, -0.45, -0.031)))
	bat.add_child(_make_box(Vector3(0.072, 0.055, 0.006), mat_white_band, Vector3(0.0, -0.45, -0.035)))
	bat.add_child(_make_box(Vector3(0.088, 0.032, 0.003), mat_sticker, Vector3(0.0, -0.40, 0.016)))

	# Protective dark toe guard at bottom of blade
	bat.add_child(_make_box(Vector3(0.110, 0.022, 0.030), mat_toe, Vector3(0.0, -0.858, 0.0)))

	return bat


# --- 2-Bone Analytical IK Solver (Locks hands onto bat handle, 0.000m error) ---

func _basis_neg_y_toward(dir: Vector3, ref: Vector3 = Vector3.BACK) -> Basis:
	var y_axis := -dir.normalized()
	if absf(y_axis.dot(ref)) > 0.92:
		ref = Vector3.RIGHT
	var z_axis := (ref - y_axis * ref.dot(y_axis)).normalized()
	var x_axis := y_axis.cross(z_axis).normalized()
	return Basis(x_axis, y_axis, z_axis)


func _solve_arm_ik(
	upper_pivot: Node3D,
	forearm_pivot: Node3D,
	shoulder_pos: Vector3,
	target_pos: Vector3,
	elbow_pole_hint: Vector3
) -> void:
	var to_target := target_pos - shoulder_pos
	var max_reach := UPPER_ARM_LEN + FOREARM_LEN - 0.004
	var dist := clampf(to_target.length(), 0.05, max_reach)
	var dir_t := to_target.normalized()

	var cos_a := clampf(
		(UPPER_ARM_LEN * UPPER_ARM_LEN + dist * dist - FOREARM_LEN * FOREARM_LEN)
		/ (2.0 * UPPER_ARM_LEN * dist),
		-1.0,
		1.0
	)
	var sin_a := sqrt(maxf(0.0, 1.0 - cos_a * cos_a))

	var p_vec := elbow_pole_hint - shoulder_pos
	var bend := p_vec - dir_t * p_vec.dot(dir_t)
	if bend.length_squared() < 0.0001:
		bend = Vector3.DOWN
	bend = bend.normalized()

	var elbow_pos := shoulder_pos + dir_t * (UPPER_ARM_LEN * cos_a) + bend * (UPPER_ARM_LEN * sin_a)
	var wrist_pos := shoulder_pos + dir_t * dist

	var upper_basis := _basis_neg_y_toward(elbow_pos - shoulder_pos)
	upper_pivot.position = shoulder_pos
	upper_pivot.basis = upper_basis

	var local_fore_dir := upper_basis.transposed() * (wrist_pos - elbow_pos)
	forearm_pivot.position = Vector3(0.0, -UPPER_ARM_LEN, 0.0)
	forearm_pivot.basis = _basis_neg_y_toward(local_fore_dir)


func _apply_bat_and_hands(handle_top: Vector3, bat_dir_down: Vector3, face_hint: Vector3) -> void:
	if bat_pivot == null:
		return
	var bdir := bat_dir_down.normalized()
	var y_axis := -bdir
	var ref := face_hint.normalized()
	if absf(y_axis.dot(ref)) > 0.94:
		ref = Vector3.FORWARD
	var z_axis := (ref - y_axis * ref.dot(y_axis)).normalized()
	var x_axis := y_axis.cross(z_axis).normalized()
	bat_pivot.position = handle_top
	bat_pivot.basis = Basis(x_axis, y_axis, z_axis)

	var top_grip := handle_top + bdir * TOP_GRIP_OFFSET
	var bot_grip := handle_top + bdir * BOT_GRIP_OFFSET
	_solve_arm_ik(left_arm_pivot, left_forearm_pivot, L_SHOULDER_POS, top_grip, L_ELBOW_POLE)
	_solve_arm_ik(right_arm_pivot, right_forearm_pivot, R_SHOULDER_POS, bot_grip, R_ELBOW_POLE)


# --- Batter Animations (Hands IK-locked onto bat handle every frame) ---

func animate_batter_stance(time_sec: float) -> void:
	if torso_pivot == null or hips_pivot == null:
		return
	var tap := (sin(time_sec * 4.4) * 0.5 + 0.5)
	var breathe := sin(time_sec * 2.1) * 0.014

	# Athletic crouched batting stance (knees softly bent, eyes level on bowler)
	hips_pivot.position = Vector3(0.0, BASE_HIP_Y - 0.03, 0.0)
	torso_pivot.rotation = Vector3(0.24 + breathe, 0.14, 0.0)
	head_pivot.rotation = Vector3(-0.18, 1.32, 0.0)

	left_leg_pivot.rotation = Vector3(-0.22, 0.10, 0.05)
	left_shin_pivot.rotation = Vector3(0.28, 0.0, 0.0)
	right_leg_pivot.rotation = Vector3(-0.18, -0.10, -0.05)
	right_shin_pivot.rotation = Vector3(0.24, 0.0, 0.0)

	# Gentle bat tap between low and mid tap pose (both arms always <0.54m reach)
	var handle_top := Vector3(0.02, lerpf(0.16, 0.21, tap), lerpf(0.29, 0.28, tap))
	var bat_dir := Vector3(lerpf(-0.26, -0.32, tap), lerpf(-0.94, -0.91, tap), lerpf(0.22, 0.24, tap))
	_apply_bat_and_hands(handle_top, bat_dir, Vector3(1.0, 0.0, 0.0))


func animate_batter_swing(progress: float, shot_yaw: float, power_norm: float) -> void:
	if torso_pivot == null or hips_pivot == null:
		return
	var p := clampf(progress, 0.0, 1.0)
	var pwr := clampf(power_norm, 0.0, 1.0)
	var yaw := clampf(shot_yaw, -1.0, 1.0)

	# Select pose targets in torso space (all strictly inside 0.62m arm reach)
	var stance_h := Vector3(0.02, 0.17, 0.29)
	var stance_d := Vector3(-0.28, -0.93, 0.23).normalized()
	var back_h := Vector3(-0.04, 0.28, 0.24)
	var back_d := Vector3(-0.90, -0.35, 0.22).normalized()

	# Blend impact pose across pull (-yaw) / straight (0) / off drive (+yaw)
	var impact_h := Vector3(0.01, lerpf(0.16, 0.18, absf(yaw)), 0.33)
	var straight_d := Vector3(0.12, -0.98, 0.14).normalized()
	var off_d := Vector3(0.16, -0.90, 0.40).normalized()
	var leg_d := Vector3(0.40, -0.30, -0.86).normalized()
	var impact_d := straight_d
	var impact_face := Vector3(1.0, 0.0, 0.0)
	if yaw >= 0.0:
		impact_d = straight_d.slerp(off_d, yaw).normalized()
		impact_face = Vector3(0.95, 0.0, 0.35 * yaw).normalized()
	else:
		impact_d = straight_d.slerp(leg_d, -yaw).normalized()
		impact_h = impact_h.lerp(Vector3(0.02, 0.25, 0.32), -yaw * 0.85)
		impact_face = Vector3(0.65, 0.0, -0.75 * (-yaw)).normalized()

	var follow_hi_h := Vector3(0.01, 0.30, 0.28)
	var follow_hi_d := Vector3(0.86, 0.40, 0.30).normalized()
	var follow_lo_h := Vector3(0.00, 0.24, 0.32)
	var follow_lo_d := Vector3(0.88, -0.10, 0.46).normalized()
	var follow_h := follow_lo_h.lerp(follow_hi_h, pwr)
	var follow_d := follow_lo_d.slerp(follow_hi_d, pwr).normalized()
	var follow_face := Vector3(0.7, 0.4 * pwr, 0.5).normalized()

	var handle_pos := stance_h
	var bat_dir := stance_d
	var face_hint := Vector3(1.0, 0.0, 0.0)
	var torso_yaw := 0.14
	var torso_lean := 0.24

	if p < 0.20:
		var t := _smoothstep(p / 0.20)
		handle_pos = stance_h.lerp(back_h, t)
		bat_dir = stance_d.slerp(back_d, t).normalized()
		torso_yaw = lerpf(0.14, -0.26, t)
		torso_lean = lerpf(0.24, 0.18, t)
	elif p < 0.46:
		var t := (p - 0.20) / 0.26
		var ease_in := t * t
		handle_pos = back_h.lerp(impact_h, ease_in)
		bat_dir = back_d.slerp(impact_d, ease_in).normalized()
		face_hint = Vector3(1.0, 0.0, 0.0).lerp(impact_face, ease_in).normalized()
		torso_yaw = lerpf(-0.26, 0.20 + yaw * 0.32, ease_in)
		torso_lean = lerpf(0.18, 0.32, ease_in)
	elif p < 0.72:
		var t := _smoothstep((p - 0.46) / 0.26)
		handle_pos = impact_h.lerp(follow_h, t)
		bat_dir = impact_d.slerp(follow_d, t).normalized()
		face_hint = impact_face.lerp(follow_face, t).normalized()
		torso_yaw = lerpf(0.20 + yaw * 0.32, 0.42 + yaw * 0.35, t)
		torso_lean = lerpf(0.32, 0.36, t)
	else:
		var t := _smoothstep((p - 0.72) / 0.28)
		handle_pos = follow_h.lerp(stance_h, t)
		bat_dir = follow_d.slerp(stance_d, t).normalized()
		face_hint = follow_face.lerp(Vector3(1.0, 0.0, 0.0), t).normalized()
		torso_yaw = lerpf(0.42 + yaw * 0.35, 0.14, t)
		torso_lean = lerpf(0.36, 0.24, t)

	hips_pivot.position = Vector3(0.0, BASE_HIP_Y - 0.03 - sin(p * PI) * 0.03, 0.0)
	torso_pivot.rotation = Vector3(torso_lean, torso_yaw, 0.0)
	head_pivot.rotation = Vector3(-0.18, 1.32 - torso_yaw * 0.55, 0.0)

	# Weight shifts cleanly onto the bent front (left) knee
	var stride_amt := sin(p * PI)
	left_leg_pivot.rotation = Vector3(-0.22 - stride_amt * 0.22, 0.10, 0.05)
	left_shin_pivot.rotation = Vector3(0.28 + stride_amt * 0.14, 0.0, 0.0)
	right_leg_pivot.rotation = Vector3(-0.18 + stride_amt * 0.18, -0.10, -0.05)
	right_shin_pivot.rotation = Vector3(0.24 - stride_amt * 0.10, 0.0, 0.0)

	_apply_bat_and_hands(handle_pos, bat_dir, face_hint)


# --- Smooth 4-Phase Left-Arm Fast Bowler Action ---

func animate_bowler_idle(time_sec: float) -> void:
	if torso_pivot == null or hips_pivot == null:
		return
	var bob := sin(time_sec * 3.0) * 0.02
	hips_pivot.position = Vector3(0.0, BASE_HIP_Y, 0.0)
	torso_pivot.rotation = Vector3(0.08 + bob, 0.0, 0.0)
	head_pivot.rotation = Vector3(-0.04, 0.0, 0.0)
	left_leg_pivot.rotation = Vector3(-0.06, 0.0, 0.03)
	left_shin_pivot.rotation = Vector3(0.10, 0.0, 0.0)
	right_leg_pivot.rotation = Vector3(0.06, 0.0, -0.03)
	right_shin_pivot.rotation = Vector3(0.08, 0.0, 0.0)
	left_arm_pivot.rotation = Vector3(-0.26, 0.0, 0.08)
	left_forearm_pivot.rotation = Vector3(-0.55, 0.0, 0.0)
	right_arm_pivot.rotation = Vector3(-0.26, 0.0, -0.08)
	right_forearm_pivot.rotation = Vector3(-0.55, 0.0, 0.0)


func animate_bowler_run_up(progress: float) -> void:
	if torso_pivot == null or hips_pivot == null:
		return
	var p := clampf(progress, 0.0, 1.0)
	var is_left := bowling_hand == "left"
	var side_sign := 1.0 if is_left else -1.0

	var bowl_arm := left_arm_pivot if is_left else right_arm_pivot
	var bowl_fore := left_forearm_pivot if is_left else right_forearm_pivot
	var front_arm := right_arm_pivot if is_left else left_arm_pivot
	var front_fore := right_forearm_pivot if is_left else left_forearm_pivot
	var front_leg := right_leg_pivot if is_left else left_leg_pivot
	var front_shin := right_shin_pivot if is_left else left_shin_pivot
	var back_leg := left_leg_pivot if is_left else right_leg_pivot
	var back_shin := left_shin_pivot if is_left else right_shin_pivot

	if p < 0.56:
		# Phase A: Athletic rhythmic run-up strides
		var rp := p / 0.56
		var phase := rp * TAU * 2.5
		var stride := sin(phase)
		hips_pivot.position = Vector3(0.0, BASE_HIP_Y + absf(sin(phase)) * 0.055, 0.0)
		torso_pivot.rotation = Vector3(0.18, stride * 0.12, 0.0)
		head_pivot.rotation = Vector3(-0.14, 0.0, 0.0)

		left_leg_pivot.rotation = Vector3(-stride * 0.72, 0.0, 0.0)
		left_shin_pivot.rotation = Vector3(maxf(stride, 0.0) * 0.80 + 0.14, 0.0, 0.0)
		right_leg_pivot.rotation = Vector3(stride * 0.72, 0.0, 0.0)
		right_shin_pivot.rotation = Vector3(maxf(-stride, 0.0) * 0.80 + 0.14, 0.0, 0.0)

		left_arm_pivot.rotation = Vector3(stride * 0.62 - 0.15, 0.0, 0.06)
		left_forearm_pivot.rotation = Vector3(-1.05, 0.0, 0.0)
		right_arm_pivot.rotation = Vector3(-stride * 0.62 - 0.15, 0.0, -0.06)
		right_forearm_pivot.rotation = Vector3(-1.05, 0.0, 0.0)
	elif p < 0.78:
		# Phase B: Gather / delivery bound — coil SIDE-ON (+0.85 rad for left-arm!)
		var bt := (p - 0.56) / 0.22
		var s := _smoothstep(bt)
		hips_pivot.position = Vector3(0.0, BASE_HIP_Y + sin(bt * PI) * 0.16, 0.0)
		torso_pivot.rotation = Vector3(lerpf(0.18, 0.08, s), lerpf(0.0, 0.85 * side_sign, s), 0.0)
		head_pivot.rotation = Vector3(-0.08, lerpf(0.0, -0.78 * side_sign, s), 0.0)

		# Bowling arm pulls back smoothly to +1.65 rad; front sighting arm reaches high (-2.55)
		bowl_arm.rotation = Vector3(lerpf(0.0, 1.65, s), 0.0, 0.0)
		bowl_fore.rotation = Vector3(lerpf(-0.95, -0.08, s), 0.0, 0.0)
		front_arm.rotation = Vector3(lerpf(-0.40, -2.55, s), 0.0, 0.0)
		front_fore.rotation = Vector3(lerpf(-0.95, -0.22, s), 0.0, 0.0)

		back_leg.rotation = Vector3(lerpf(0.12, 0.25, s), 0.0, 0.0)
		back_shin.rotation = Vector3(lerpf(0.28, 0.42, s), 0.0, 0.0)
		front_leg.rotation = Vector3(lerpf(-0.20, -0.62, s), 0.0, 0.0)
		front_shin.rotation = Vector3(lerpf(0.32, 0.58, s), 0.0, 0.0)
	else:
		# Phase C: Delivery stride & whip strictly to VERTICAL OVERHEAD RELEASE (rot_x == PI!)
		var rt := (p - 0.78) / 0.22
		var s := _smoothstep(rt)
		# Slight upward extension (+0.10m) raises overhead fingertip release to ~2.08m
		hips_pivot.position = Vector3(0.0, BASE_HIP_Y + lerpf(0.02, 0.10, s), 0.0)
		torso_pivot.rotation = Vector3(lerpf(0.08, 0.10, s), lerpf(0.85 * side_sign, 0.35 * side_sign, s), 0.0)
		head_pivot.rotation = Vector3(-0.10, lerpf(-0.78 * side_sign, -0.32 * side_sign, s), 0.0)

		bowl_arm.rotation = Vector3(lerpf(1.65, PI, s), 0.0, 0.0)
		bowl_fore.rotation = Vector3(lerpf(-0.08, -0.04, s), 0.0, 0.0)
		front_arm.rotation = Vector3(lerpf(-2.55, -0.55, s), 0.0, 0.0)
		front_fore.rotation = Vector3(lerpf(-0.22, -1.15, s), 0.0, 0.0)

		# Braced front leg drives firmly toward the batter while back leg trails behind
		front_leg.rotation = Vector3(lerpf(-0.62, -0.54, s), 0.0, 0.0)
		front_shin.rotation = Vector3(lerpf(0.58, 0.10, s), 0.0, 0.0)
		back_leg.rotation = Vector3(lerpf(0.25, 0.44, s), 0.0, 0.0)
		back_shin.rotation = Vector3(lerpf(0.42, 0.32, s), 0.0, 0.0)


func animate_bowler_release_and_follow(progress: float) -> void:
	if torso_pivot == null or hips_pivot == null:
		return
	var p := clampf(progress, 0.0, 1.0)
	var is_left := bowling_hand == "left"
	var side_sign := 1.0 if is_left else -1.0

	var bowl_arm := left_arm_pivot if is_left else right_arm_pivot
	var bowl_fore := left_forearm_pivot if is_left else right_forearm_pivot
	var front_arm := right_arm_pivot if is_left else left_arm_pivot
	var front_fore := right_forearm_pivot if is_left else left_forearm_pivot
	var front_leg := right_leg_pivot if is_left else left_leg_pivot
	var front_shin := right_shin_pivot if is_left else left_shin_pivot
	var back_leg := left_leg_pivot if is_left else right_leg_pivot
	var back_shin := left_shin_pivot if is_left else right_shin_pivot

	if p < 0.68:
		# Phase D1: Cross-body windmill deceleration (negative Z pulls left arm across chest!)
		var ft := p / 0.68
		var s := _smoothstep(ft)
		var stride := sin(ft * PI * 1.45)

		hips_pivot.position = Vector3(0.0, BASE_HIP_Y + lerpf(0.10, 0.0, s), 0.0)
		torso_pivot.rotation = Vector3(lerpf(0.10, 0.34, s), lerpf(0.35 * side_sign, -0.42 * side_sign, s), 0.0)
		head_pivot.rotation = Vector3(lerpf(-0.10, -0.26, s), lerpf(-0.32 * side_sign, 0.30 * side_sign, s), 0.0)

		bowl_arm.rotation = Vector3(lerpf(PI, 5.75, s), 0.0, lerpf(0.0, -0.22 * side_sign, s))
		bowl_fore.rotation = Vector3(lerpf(-0.04, -0.35, s), 0.0, 0.0)
		front_arm.rotation = Vector3(lerpf(-0.55, 0.35, s), 0.0, 0.0)
		front_fore.rotation = Vector3(lerpf(-1.15, -0.75, s), 0.0, 0.0)

		front_leg.rotation = Vector3(lerpf(-0.54, 0.32, ft) - stride * 0.14, 0.0, 0.0)
		front_shin.rotation = Vector3(lerpf(0.10, 0.28, ft), 0.0, 0.0)
		back_leg.rotation = Vector3(lerpf(0.44, -0.30, ft) + stride * 0.14, 0.0, 0.0)
		back_shin.rotation = Vector3(lerpf(0.32, 0.24, ft), 0.0, 0.0)
	else:
		# Phase D2: Smooth recovery into upright athletic idle (zero frozen lunge!)
		var rt := (p - 0.68) / 0.32
		var s := _smoothstep(rt)
		hips_pivot.position = Vector3(0.0, BASE_HIP_Y, 0.0)
		torso_pivot.rotation = Vector3(lerpf(0.34, 0.08, s), lerpf(-0.42 * side_sign, 0.0, s), 0.0)
		head_pivot.rotation = Vector3(lerpf(-0.26, -0.04, s), lerpf(0.30 * side_sign, 0.0, s), 0.0)

		# 5.75 rad == -0.533 rad mod TAU so blend cleanly toward idle -0.26 rad
		bowl_arm.rotation = Vector3(lerpf(-0.533, -0.26, s), 0.0, lerpf(-0.22 * side_sign, 0.08 * side_sign, s))
		bowl_fore.rotation = Vector3(lerpf(-0.35, -0.55, s), 0.0, 0.0)
		front_arm.rotation = Vector3(lerpf(0.35, -0.26, s), 0.0, lerpf(0.0, -0.08 * side_sign, s))
		front_fore.rotation = Vector3(lerpf(-0.75, -0.55, s), 0.0, 0.0)

		front_leg.rotation = Vector3(lerpf(0.32, 0.06, s), 0.0, 0.0)
		front_shin.rotation = Vector3(lerpf(0.28, 0.08, s), 0.0, 0.0)
		back_leg.rotation = Vector3(lerpf(-0.30, -0.06, s), 0.0, 0.0)
		back_shin.rotation = Vector3(lerpf(0.24, 0.10, s), 0.0, 0.0)


func get_bowling_hand_world_pos() -> Vector3:
	if release_hand_marker != null:
		return release_hand_marker.global_position
	return global_position + Vector3(0.0, 2.08, 0.0)


# --- Math & Geometry Helpers ---

func _smoothstep(t: float) -> float:
	var c := clampf(t, 0.0, 1.0)
	return c * c * (3.0 - 2.0 * c)


func _make_mat(albedo: Color, rough: float = 0.65, metal: float = 0.0) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = albedo
	mat.roughness = rough
	mat.metallic = metal
	return mat


func _make_box(size: Vector3, mat: StandardMaterial3D, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.material_override = mat
	mi.position = pos
	return mi


func _make_cyl(r_top: float, r_bot: float, h: float, mat: StandardMaterial3D, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = r_top
	cyl.bottom_radius = r_bot
	cyl.height = h
	cyl.radial_segments = 14
	mi.mesh = cyl
	mi.material_override = mat
	mi.position = pos
	return mi


func _make_sphere(r: float, mat: StandardMaterial3D, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var sp := SphereMesh.new()
	sp.radius = r
	sp.height = r * 2.0
	sp.radial_segments = 16
	sp.rings = 10
	mi.mesh = sp
	mi.material_override = mat
	mi.position = pos
	return mi
