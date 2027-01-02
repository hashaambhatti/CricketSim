extends AIController3D

signal delivery_resolved(outcome: String, runs_scored: int, is_out: bool)
signal bat_swung(angle: float, power: float, made_contact: bool)
signal bowler_state_changed(state_name: String, progress: float)
signal ball_released_now()
signal connection_mode_changed(mode_label: String)

@export var ball: RigidBody3D
@export var stumps_pos: Vector3 = Vector3(0.0, 0.36, -10.06)
@export var batter_pos: Vector3 = Vector3(0.44, 0.0, -8.84)
@export var max_episode_steps: int = 900
@export var boundary_radius: float = 55.0

# Continuous actions received from Python (range [-1, 1])
var swing_angle: float = 0.0
var swing_power: float = 0.0
var swing_trigger: float = -1.0

# Connection & mode state
var _python_connected: bool = false
var _last_mode_emitted: String = ""
var _preview_reset_timer: float = 0.0

# Delivery phase machine: "IDLE", "RUN_UP", "IN_FLIGHT", "HIT_FLIGHT", "PREVIEW_WAIT"
var phase: String = "IDLE"
var runup_timer: float = 0.0
var runup_duration: float = 1.05
var release_follow_timer: float = 0.0
const FOLLOW_DURATION := 0.85

# Deterministic kinematic ball state (zero GodotPhysics3D/Jolt bounce mismatch!)
var ball_pos: Vector3 = Vector3(0.35, 2.08, 8.85)
var ball_vel: Vector3 = Vector3.ZERO
var prev_ball_pos: Vector3 = Vector3(0.35, 2.08, 8.85)
var pending_release_pos: Vector3 = Vector3(0.35, 2.08, 8.85)
var bowler_release_fn: Callable

# Multi-frame active bat swing state (prevents 1-tick timing lockouts)
var has_swung: bool = false
var swing_active: bool = false
var swing_elapsed: float = 0.0
var swing_committed_angle: float = 0.0
var swing_committed_power: float = 0.0

# Episode flags
var ball_hit: bool = false
var ball_released: bool = false
var ball_bounced_pre_hit: bool = false
var ball_bounced_post_hit: bool = false
var step_count: int = 0
var hit_flight_steps: int = 0
var max_hit_distance: float = 0.0
var _initial_boot_done: bool = false

# Realistic hard leather cricket ball physics constants
const GRAVITY := 9.8
const BALL_RADIUS := 0.072
const PITCH_HALF_W := 1.60
const PITCH_HALF_L := 10.60
const PITCH_BOUNCE_COR := 0.46     # Turf leather ball (~0.42-0.50; tennis ball is ~0.70)
const PITCH_PACE_KEEP := 0.87      # Skids straight through at 87% pace
const OUTFIELD_BOUNCE_COR := 0.30
const OUTFIELD_BOUNCE_KEEP := 0.84
const AIR_DRAG := 0.22
const GROUND_ROLL_DRAG := 0.85

# Pitch & wicket geometry
const STUMP_HALF_WIDTH := 0.165
const STUMP_HEIGHT := 0.76
const BOWLER_RELEASE_X := 0.35     # Left-arm over the wicket (bowler root x=0.56 - shoulder 0.21)
const BOWLER_RELEASE_Z := 8.85
const BATTER_CREASE_Z := -8.84
const SWEET_SPOT_OFFSET := Vector3(-0.42, 0.62, 0.25) # Centered cleanly on middle/off batting line (~0.02, 0.62, -8.59)
const MAX_HIT_REACH := 0.4
const SWING_WINDOW_START := 0.025
const SWING_WINDOW_END := 0.055
const SWING_TOTAL_DURATION := 0.44
const HIT_FLIGHT_TIMEOUT_STEPS := 600
const PREVIEW_PAUSE_SEC := 0.85


func _ready() -> void:
	if not is_in_group("AGENT"):
		add_to_group("AGENT")
	if ball != null:
		call_deferred("_launch_initial_if_idle")


func _launch_initial_if_idle() -> void:
	if not _initial_boot_done and phase == "IDLE":
		_initial_boot_done = true
		_emit_mode_if_changed()
		_begin_next_delivery()


func _emit_mode_if_changed() -> void:
	var mode_str := "PREVIEW"
	if _python_connected:
		mode_str = "RL_TRAIN" if Engine.time_scale > 1.5 else "RL_WATCH"
	if mode_str != _last_mode_emitted:
		_last_mode_emitted = mode_str
		connection_mode_changed.emit(mode_str)


func get_obs() -> Dictionary:
	if ball == null:
		return {"obs": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]}

	var hit_zone := batter_pos + SWEET_SPOT_OFFSET
	var rel_ball: Vector3 = ball_pos - hit_zone
	var t_to_crease := 0.0
	if ball_released and ball_vel.z < -0.5:
		t_to_crease = clampf(rel_ball.z / maxf(-ball_vel.z, 1.0), -0.5, 2.0)

	return {
		"obs": [
			clampf(rel_ball.x / 3.0, -3.0, 3.0),
			clampf(rel_ball.y / 3.0, -2.0, 3.0),
			clampf(rel_ball.z / 20.0, -2.0, 2.0),
			clampf(ball_vel.x / 20.0, -3.0, 3.0),
			clampf(ball_vel.y / 20.0, -3.0, 3.0),
			clampf(ball_vel.z / 40.0, -3.0, 3.0),
			1.0 if ball_bounced_pre_hit else 0.0,
			1.0 if has_swung else 0.0,
			clampf(float(step_count) / float(max_episode_steps), 0.0, 1.0),
			1.0 if ball_released else 0.0,
			t_to_crease,
		]
	}


func get_reward() -> float:
	return reward


func get_action_space() -> Dictionary:
	return {
		"swing_angle": {"size": 1, "action_type": "continuous"},
		"swing_power": {"size": 1, "action_type": "continuous"},
		"swing_trigger": {"size": 1, "action_type": "continuous"},
	}


func _extract_float(action: Dictionary, key: String, fallback: float = 0.0) -> float:
	if not action.has(key):
		return fallback
	var v = action[key]
	if typeof(v) == TYPE_ARRAY and v.size() > 0:
		return float(v[0])
	if typeof(v) == TYPE_PACKED_FLOAT32_ARRAY and v.size() > 0:
		return float(v[0])
	if typeof(v) == TYPE_PACKED_FLOAT64_ARRAY and v.size() > 0:
		return float(v[0])
	return float(v)


func set_action(action) -> void:
	if not _python_connected:
		_python_connected = true
	_emit_mode_if_changed()
	swing_angle = clampf(_extract_float(action, "swing_angle", 0.0), -1.0, 1.0)
	swing_power = clampf(_extract_float(action, "swing_power", 0.0), -1.0, 1.0)
	swing_trigger = clampf(_extract_float(action, "swing_trigger", -1.0), -1.0, 1.0)


func trigger_manual_next_ball() -> void:
	if not _python_connected:
		reset()


func _physics_process(delta: float) -> void:
	if ball == null:
		return

	_emit_mode_if_changed()

	if _python_connected and needs_reset and not done:
		reset()
		return

	# Finish bowler cross-body follow-through and blend smoothly back to idle
	if release_follow_timer > 0.0:
		release_follow_timer = maxf(release_follow_timer - delta, 0.0)
		var fp := clampf(1.0 - (release_follow_timer / FOLLOW_DURATION), 0.0, 1.0)
		bowler_state_changed.emit("FOLLOW", fp)

	if phase == "PREVIEW_WAIT":
		if not _python_connected:
			_preview_reset_timer -= delta
			if _preview_reset_timer <= 0.0:
				reset()
		return

	if phase == "RUN_UP":
		runup_timer += delta
		var p := clampf(runup_timer / maxf(runup_duration, 0.01), 0.0, 1.0)
		bowler_state_changed.emit("RUN_UP", p)
		var hand_pos := pending_release_pos
		if bowler_release_fn.is_valid():
			hand_pos = bowler_release_fn.call()
		_sync_ball_visual(hand_pos)
		if p >= 1.0:
			_release_ball_now(hand_pos)
		return

	if phase != "IN_FLIGHT" and phase != "HIT_FLIGHT":
		return

	step_count += 1
	prev_ball_pos = ball_pos
	_integrate_ball_step(delta)

	if phase == "IN_FLIGHT":
		_process_delivery_phase(delta)
	else:
		_process_hit_flight_phase()


func _integrate_ball_step(delta: float) -> void:
	if phase == "HIT_FLIGHT":
		if ball_pos.y > BALL_RADIUS + 0.004 or ball_vel.y > 0.0:
			var air_f := maxf(0.0, 1.0 - AIR_DRAG * delta)
			ball_vel.x *= air_f
			ball_vel.z *= air_f
			ball_vel.y = ball_vel.y * air_f - GRAVITY * delta
		else:
			var roll_f := maxf(0.0, 1.0 - GROUND_ROLL_DRAG * delta)
			ball_vel.x *= roll_f
			ball_vel.z *= roll_f
			ball_vel.y = 0.0
	else:
		# Clean straight hard-ball pitch flight (no random lateral drag!)
		ball_vel.y -= GRAVITY * delta

	ball_pos += ball_vel * delta

	# Visual ball seam spin in flight
	if ball_vel.length_squared() > 0.25:
		ball.rotate_x(clampf(-ball_vel.z * delta * 1.4, -0.7, 0.7))

	# Deterministic swept ground/pitch bounce (exact sub-tick contact interpolation)
	if ball_pos.y <= BALL_RADIUS and ball_vel.y < 0.0:
		var drop := maxf(prev_ball_pos.y - ball_pos.y, 0.0001)
		var frac := clampf((prev_ball_pos.y - BALL_RADIUS) / drop, 0.0, 1.0)
		var rem := delta * (1.0 - frac)
		var bounce_x := lerpf(prev_ball_pos.x, ball_pos.x, frac)
		var bounce_z := lerpf(prev_ball_pos.z, ball_pos.z, frac)

		ball_pos = Vector3(bounce_x, BALL_RADIUS, bounce_z)
		var on_pitch := (absf(bounce_x) <= PITCH_HALF_W and absf(bounce_z) <= PITCH_HALF_L)

		if phase == "IN_FLIGHT":
			if not ball_bounced_pre_hit and on_pitch:
				# Realistic hard leather ball bounce off a true pitch (no tennis-ball pop!)
				ball_vel.y = absf(ball_vel.y) * PITCH_BOUNCE_COR
				ball_vel.x *= PITCH_PACE_KEEP
				ball_vel.z *= PITCH_PACE_KEEP
				ball_bounced_pre_hit = true
			else:
				ball_vel.y = absf(ball_vel.y) * OUTFIELD_BOUNCE_COR
				ball_vel.x *= OUTFIELD_BOUNCE_KEEP
				ball_vel.z *= OUTFIELD_BOUNCE_KEEP
		else:
			ball_bounced_post_hit = true
			if absf(ball_vel.y) > 1.2:
				ball_vel.y = absf(ball_vel.y) * OUTFIELD_BOUNCE_COR
				ball_vel.x *= OUTFIELD_BOUNCE_KEEP
				ball_vel.z *= OUTFIELD_BOUNCE_KEEP
			else:
				ball_vel.y = 0.0

		# Advance remainder of tick after bounce cleanly
		ball_pos += ball_vel * rem

	_sync_ball_visual(ball_pos)


func _process_delivery_phase(delta: float) -> void:
	# 1. Trigger a swing when RL agent pulls swing_trigger > 0
	if _python_connected and ball_released and not has_swung and swing_trigger > 0.0:
		has_swung = true
		swing_active = true
		swing_elapsed = 0.0
		swing_committed_angle = swing_angle
		swing_committed_power = swing_power
		bat_swung.emit(swing_committed_angle, swing_committed_power, false)

	# 2. Multi-frame active hitting arc (prevents 1-frame misses on 134 km/h balls!)
	if swing_active:
		swing_elapsed += delta
		if swing_elapsed >= SWING_WINDOW_START and swing_elapsed <= SWING_WINDOW_END:
			var sweet_spot := batter_pos + SWEET_SPOT_OFFSET
			sweet_spot.y = clampf(ball_pos.y, 0.2, 1.8)
			var dist_to_sweet := _segment_point_distance(prev_ball_pos, ball_pos, sweet_spot)
			if dist_to_sweet <= MAX_HIT_REACH:
				swing_active = false
				_apply_bat_contact(dist_to_sweet)
				return
		elif swing_elapsed > SWING_WINDOW_END:
			swing_active = false
			reward -= 0.04

	# 3. Swept plane check for BOWLED (zero tunneling)
	if prev_ball_pos.z >= stumps_pos.z and ball_pos.z < stumps_pos.z:
		var dz := prev_ball_pos.z - ball_pos.z
		var t := (prev_ball_pos.z - stumps_pos.z) / maxf(dz, 0.0001)
		var cross_x := lerpf(prev_ball_pos.x, ball_pos.x, t)
		var cross_y := lerpf(prev_ball_pos.y, ball_pos.y, t)

		if absf(cross_x - stumps_pos.x) <= STUMP_HALF_WIDTH and cross_y >= 0.0 and cross_y <= STUMP_HEIGHT:
			reward -= 3.5
			delivery_resolved.emit("BOWLED", 0, true)
			_end_delivery()
			return

	# 4. Dot ball / passed keeper / episode timeout
	if ball_pos.z < stumps_pos.z - 3.6 or step_count >= max_episode_steps:
		reward -= 0.25
		delivery_resolved.emit("DOT", 0, false)
		_end_delivery()


func _apply_bat_contact(dist_to_sweet: float) -> void:
	ball_hit = true
	phase = "HIT_FLIGHT"
	hit_flight_steps = 0
	max_hit_distance = 0.0

	var pwr_norm := (swing_committed_power + 1.0) * 0.5
	var timing_quality := clampf(1.0 - (dist_to_sweet / MAX_HIT_REACH) * 0.65, 0.30, 1.0)
	var target_speed := lerpf(11.0, 33.5, pwr_norm) * timing_quality
	var elev_deg := lerpf(6.0, 34.0, pwr_norm) * lerpf(0.70, 1.0, timing_quality)
	var elev_rad := deg_to_rad(elev_deg)

	# Fan shot direction from leg side (+X) through straight (+Z) to off side (-X)
	var yaw := -swing_committed_angle * 1.15
	var flat_speed := cos(elev_rad) * target_speed
	ball_vel = Vector3(sin(yaw) * flat_speed, sin(elev_rad) * target_speed, cos(yaw) * flat_speed)
	ball_pos.y = maxf(ball_pos.y, 0.20)
	_sync_ball_visual(ball_pos)

	var bat_x := batter_pos.x + SWEET_SPOT_OFFSET.x - swing_committed_angle * 0.15
	var gap := ball_pos.x - bat_x

	if absf(gap) <= 0.12:
		reward += 0.35 + 0.45 * timing_quality  # middled
	elif ball_pos.y > 1.1:
		ball_vel = Vector3(signf(gap) * 0.3, 0.8, -0.5) * randf_range(5.0, 9.0)  # glove
		reward += 0.27
	else:
		ball_vel = Vector3(signf(gap) * 0.6, 0.25, -0.76) * randf_range(12.0, 22.0)  # edge
		reward += 0.3


func _process_hit_flight_phase() -> void:
	hit_flight_steps += 1
	var flat_dist := Vector2(ball_pos.x, ball_pos.z).length()
	max_hit_distance = maxf(max_hit_distance, flat_dist)

	if flat_dist >= boundary_radius:
		if not ball_bounced_post_hit:
			reward += 6.0
			delivery_resolved.emit("SIX", 6, false)
		else:
			reward += 4.0
			delivery_resolved.emit("FOUR", 4, false)
		_end_delivery()
		return

	var horiz_speed := Vector2(ball_vel.x, ball_vel.z).length()
	if (hit_flight_steps > 35 and horiz_speed < 1.3 and ball_pos.y <= BALL_RADIUS + 0.02) or hit_flight_steps >= HIT_FLIGHT_TIMEOUT_STEPS or step_count >= max_episode_steps:
		var est_runs := 0
		var label := "PLAYED (0)"
		if max_hit_distance >= 38.0:
			est_runs = 3
			label = "3 RUNS"
		elif max_hit_distance >= 22.0:
			est_runs = 2
			label = "2 RUNS"
		elif max_hit_distance >= 10.0:
			est_runs = 1
			label = "1 RUN"
		reward += float(est_runs)
		delivery_resolved.emit(label, est_runs, false)
		_end_delivery()


func _end_delivery() -> void:
	done = true
	needs_reset = true
	if _python_connected:
		phase = "IDLE"
	else:
		phase = "PREVIEW_WAIT"
		_preview_reset_timer = PREVIEW_PAUSE_SEC


func reset() -> void:
	super.reset()
	_initial_boot_done = true
	step_count = 0
	hit_flight_steps = 0
	max_hit_distance = 0.0
	reward = 0.0
	done = false
	needs_reset = false
	has_swung = false
	swing_active = false
	swing_elapsed = 0.0
	ball_hit = false
	ball_released = false
	ball_bounced_pre_hit = false
	ball_bounced_post_hit = false
	release_follow_timer = 0.0
	ball_vel = Vector3.ZERO
	_begin_next_delivery()


func _begin_next_delivery() -> void:
	if ball == null:
		return

	pending_release_pos = Vector3(
		BOWLER_RELEASE_X + randf_range(-0.08, 0.08),
		randf_range(2.03, 2.15),
		BOWLER_RELEASE_Z
	)

	# Fast RL training skips run-up animation for maximum steps/sec; Watch & Preview animate full action!
	if _python_connected and Engine.time_scale > 1.5:
		runup_duration = 0.0
		bowler_state_changed.emit("RUN_UP", 1.0)
		_release_ball_now(pending_release_pos)
	else:
		runup_timer = 0.0
		runup_duration = 1.05
		phase = "RUN_UP"
		bowler_state_changed.emit("RUN_UP", 0.0)
		var start_hand := pending_release_pos
		if bowler_release_fn.is_valid():
			start_hand = bowler_release_fn.call()
		_sync_ball_visual(start_hand)


func _release_ball_now(release_pos: Vector3) -> void:
	# Exact closed-form straight channel aimed at batter's crease (4th stump off -> leg, 0% wides!)
	var batter_target_x := randf_range(-0.26, 0.14)
	var target_z := randf_range(-7.2, 0.8)    # Yorker -> full -> good -> back of length -> short
	var speed_kmh := randf_range(116.0, 134.0)
	var vz := -speed_kmh / 3.6
	var time_to_pitch := (target_z - release_pos.z) / vz
	var vx := (batter_target_x - release_pos.x) * vz / (BATTER_CREASE_Z - release_pos.z)
	var vy := (BALL_RADIUS - release_pos.y + 0.5 * GRAVITY * time_to_pitch * time_to_pitch) / maxf(time_to_pitch, 0.12)

	ball_pos = release_pos
	prev_ball_pos = release_pos
	ball_vel = Vector3(vx, vy, vz)
	_sync_ball_visual(ball_pos)

	ball_released = true
	release_follow_timer = FOLLOW_DURATION
	phase = "IN_FLIGHT"
	bowler_state_changed.emit("FOLLOW", 0.0)
	ball_released_now.emit()


func _sync_ball_visual(pos: Vector3) -> void:
	if ball == null:
		return
	ball.global_position = pos


func _segment_point_distance(a: Vector3, b: Vector3, p: Vector3) -> float:
	var ab := b - a
	var len_sq := ab.length_squared()
	if len_sq < 0.000001:
		return a.distance_to(p)
	var t := clampf((p - a).dot(ab) / len_sq, 0.0, 1.0)
	return (a + ab * t).distance_to(p)
