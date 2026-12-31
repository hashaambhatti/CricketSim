extends Node3D

# Builds a crisp, watchable, lightweight 3D cricket stadium procedurally.
# Uses ImageTexture mowing stripes + MultiMesh seating/crowd (very fast GPU cost).

var scoreboard_label: Label3D


func build_stadium(boundary_radius: float = 55.0, pitch_length: float = 20.12) -> void:
	var stumps_z := pitch_length * 0.5
	var crease_z := stumps_z - 1.22

	_setup_sky_and_lighting()
	_setup_outfield_ground(boundary_radius)
	_setup_pitch_and_lines(pitch_length, stumps_z, crease_z)
	_setup_stumps_at(Vector3(0.0, 0.0, -stumps_z))
	_setup_stumps_at(Vector3(0.0, 0.0, stumps_z))
	_setup_boundary_rope_and_boards(boundary_radius)
	_setup_sight_screens(boundary_radius)
	_setup_stands_and_crowd(boundary_radius)
	_setup_floodlights(boundary_radius)
	_setup_pavilion_and_scoreboard(boundary_radius)


func update_scoreboard(runs: int, outs: int, balls: int, last_outcome: String) -> void:
	if scoreboard_label == null:
		return
	var overs_whole := floori(float(balls) / 6.0)
	var overs_rem := balls % 6
	var sr := (float(runs) / float(balls) * 100.0) if balls > 0 else 0.0
	scoreboard_label.text = (
		"CRICKET RL STADIUM\n"
		+ "%d / %d  (%d.%d OV)\n" % [runs, outs, overs_whole, overs_rem]
		+ "SR %.1f  |  %s" % [sr, last_outcome]
	)


func _setup_sky_and_lighting() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	# Warm clear late-afternoon match sky
	sky_mat.sky_top_color = Color(0.16, 0.39, 0.74)
	sky_mat.sky_horizon_color = Color(0.76, 0.84, 0.90)
	sky_mat.ground_bottom_color = Color(0.12, 0.24, 0.12)
	sky_mat.ground_horizon_color = Color(0.45, 0.56, 0.44)
	sky_mat.sun_angle_max = 18.0
	sky.sky_material = sky_mat
	env.sky = sky
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.78
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC

	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-36.0, 42.0, 0.0)
	sun.light_color = Color(1.0, 0.96, 0.88)
	sun.light_energy = 1.35
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 135.0
	add_child(sun)


func _setup_outfield_ground(boundary_radius: float) -> void:
	var ground := StaticBody3D.new()
	ground.name = "Ground"
	var pmat := PhysicsMaterial.new()
	pmat.bounce = 0.0
	pmat.friction = 0.0
	ground.physics_material_override = pmat

	var turf_tex := _generate_turf_texture()
	var turf_mat := StandardMaterial3D.new()
	turf_mat.albedo_texture = turf_tex
	turf_mat.roughness = 0.88
	turf_mat.uv1_triplanar = true
	turf_mat.uv1_scale = Vector3(0.035, 0.035, 0.035)

	# Circular mowed turf outfield ending cleanly at the boundary boards
	var outfield := MeshInstance3D.new()
	var grass_cyl := CylinderMesh.new()
	grass_cyl.top_radius = boundary_radius + 4.45
	grass_cyl.bottom_radius = boundary_radius + 4.45
	grass_cyl.height = 0.04
	grass_cyl.radial_segments = 72
	outfield.mesh = grass_cyl
	outfield.material_override = turf_mat
	outfield.position = Vector3(0.0, -0.02, 0.0)
	ground.add_child(outfield)

	# Flat outer concrete stadium floor underneath stands & apron
	var apron := MeshInstance3D.new()
	var apron_cyl := CylinderMesh.new()
	apron_cyl.top_radius = boundary_radius + 42.0
	apron_cyl.bottom_radius = boundary_radius + 42.0
	apron_cyl.height = 0.08
	apron_cyl.radial_segments = 72
	apron.mesh = apron_cyl
	var apron_mat := StandardMaterial3D.new()
	apron_mat.albedo_color = Color(0.26, 0.28, 0.30)
	apron_mat.roughness = 0.95
	apron.material_override = apron_mat
	apron.position = Vector3(0.0, -0.055, 0.0)
	ground.add_child(apron)

	var col := CollisionShape3D.new()
	var box_shape := BoxShape3D.new()
	box_shape.size = Vector3(170.0, 0.2, 170.0)
	col.shape = box_shape
	col.position = Vector3(0.0, -0.1, 0.0)
	ground.add_child(col)
	add_child(ground)

	# 30-yard fielding circle (27.43 m radius)
	var circle_30 := MeshInstance3D.new()
	var c30_torus := TorusMesh.new()
	c30_torus.inner_radius = 27.36
	c30_torus.outer_radius = 27.50
	c30_torus.rings = 72
	c30_torus.ring_segments = 6
	circle_30.mesh = c30_torus
	var white_mat := _make_mat(Color(0.95, 0.95, 0.92), 0.78)
	circle_30.material_override = white_mat
	circle_30.position = Vector3(0.0, 0.015, 0.0)
	circle_30.scale = Vector3(1.0, 0.2, 1.0)
	add_child(circle_30)


func _setup_pitch_and_lines(pitch_length: float, stumps_z: float, crease_z: float) -> void:
	var pitch_tex := _generate_pitch_texture()
	var pitch_mat := StandardMaterial3D.new()
	pitch_mat.albedo_texture = pitch_tex
	pitch_mat.roughness = 0.90

	var pitch := MeshInstance3D.new()
	var pitch_box := BoxMesh.new()
	pitch_box.size = Vector3(3.05, 0.016, pitch_length + 3.2)
	pitch.mesh = pitch_box
	pitch.material_override = pitch_mat
	pitch.position = Vector3(0.0, 0.008, 0.0)
	add_child(pitch)

	var line_mat := _make_mat(Color(0.96, 0.96, 0.94), 0.80)

	# Crisp popping, bowling, return & wide creases at both ends
	for z_sign in [-1.0, 1.0]:
		var pop_z: float = z_sign * crease_z
		var bowl_z: float = z_sign * stumps_z

		# Popping crease (3.66 m wide)
		add_child(_make_line(Vector3(3.66, 0.01, 0.055), line_mat, Vector3(0.0, 0.019, pop_z)))
		# Bowling crease (2.64 m wide)
		add_child(_make_line(Vector3(2.64, 0.01, 0.055), line_mat, Vector3(0.0, 0.019, bowl_z)))

		# Return creases on both sides (extending behind stumps)
		for x_sign in [-1.0, 1.0]:
			var rx: float = x_sign * 1.32
			add_child(_make_line(Vector3(0.055, 0.01, 2.44), line_mat, Vector3(rx, 0.019, z_sign * (stumps_z + 0.0))))
			# Wide guideline markers inside popping crease
			var wx: float = x_sign * 0.89
			add_child(_make_line(Vector3(0.05, 0.01, 1.22), line_mat, Vector3(wx, 0.019, z_sign * (stumps_z - 0.61))))


func _setup_stumps_at(base_pos: Vector3) -> void:
	var stump_group := Node3D.new()
	stump_group.position = base_pos

	var wood_mat := _make_mat(Color(0.93, 0.80, 0.46), 0.42)
	var band_mat := _make_mat(Color(0.12, 0.36, 0.22), 0.55)

	for offset_x in [-0.098, 0.0, 0.098]:
		var stump := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.021
		cyl.bottom_radius = 0.022
		cyl.height = 0.72
		cyl.radial_segments = 12
		stump.mesh = cyl
		stump.material_override = wood_mat
		stump.position = Vector3(offset_x, 0.36, 0.0)
		stump_group.add_child(stump)

		var ring := MeshInstance3D.new()
		var r_cyl := CylinderMesh.new()
		r_cyl.top_radius = 0.023
		r_cyl.bottom_radius = 0.023
		r_cyl.height = 0.055
		ring.mesh = r_cyl
		ring.material_override = band_mat
		ring.position = Vector3(offset_x, 0.56, 0.0)
		stump_group.add_child(ring)

	# Two bails across the tops of the 3 stumps
	for bail_x in [-0.049, 0.049]:
		var bail := MeshInstance3D.new()
		var b_cyl := CylinderMesh.new()
		b_cyl.top_radius = 0.012
		b_cyl.bottom_radius = 0.012
		b_cyl.height = 0.092
		bail.mesh = b_cyl
		bail.material_override = wood_mat
		bail.rotation_degrees = Vector3(0.0, 0.0, 90.0)
		bail.position = Vector3(bail_x, 0.73, 0.0)
		stump_group.add_child(bail)

	add_child(stump_group)


func _setup_boundary_rope_and_boards(boundary_radius: float) -> void:
	# Boundary rope ring
	var rope := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = boundary_radius - 0.14
	torus.outer_radius = boundary_radius + 0.14
	torus.rings = 72
	torus.ring_segments = 8
	rope.mesh = torus
	rope.material_override = _make_mat(Color(0.95, 0.95, 0.95), 0.7)
	rope.position = Vector3(0.0, 0.12, 0.0)
	add_child(rope)

	# Advertising boundary cushions ("toblerones") placed around the rope
	var board_count := 44
	var mat_green := _make_mat(Color(0.08, 0.38, 0.21), 0.55)
	var mat_navy := _make_mat(Color(0.11, 0.21, 0.44), 0.55)
	var mat_gold := _make_mat(Color(0.92, 0.75, 0.22), 0.52)

	var board_mesh := BoxMesh.new()
	board_mesh.size = Vector3(5.6, 0.92, 0.45)

	for i in range(board_count):
		var angle := (float(i) / float(board_count)) * TAU
		var r := boundary_radius + 1.25
		var bx := sin(angle) * r
		var bz := cos(angle) * r

		# Leave sight-screen gaps right behind both stumps
		if absf(bx) < 6.2 and absf(bz) > boundary_radius - 5.0:
			continue

		var board := MeshInstance3D.new()
		board.mesh = board_mesh
		board.material_override = mat_green if (i % 3 == 0) else (mat_navy if (i % 3 == 1) else mat_gold)
		board.position = Vector3(bx, 0.46, bz)
		board.rotation.y = angle
		add_child(board)


func _setup_sight_screens(boundary_radius: float) -> void:
	var white_mat := _make_mat(Color(0.96, 0.96, 0.95), 0.65)
	var frame_mat := _make_mat(Color(0.22, 0.25, 0.28), 0.55, 0.5)

	for z_sign in [-1.0, 1.0]:
		var sz: float = z_sign * (boundary_radius + 2.1)
		var screen := Node3D.new()
		screen.position = Vector3(0.0, 0.0, sz)

		# Large clean white sight screen behind bowler & batter
		var panel := _make_line(Vector3(10.5, 4.6, 0.28), white_mat, Vector3(0.0, 2.55, 0.0))
		screen.add_child(panel)
		# Steel support uprights & horizontal brace
		screen.add_child(_make_line(Vector3(0.22, 4.9, 0.36), frame_mat, Vector3(-5.25, 2.45, 0.0)))
		screen.add_child(_make_line(Vector3(0.22, 4.9, 0.36), frame_mat, Vector3(5.25, 2.45, 0.0)))
		screen.add_child(_make_line(Vector3(10.8, 0.22, 0.38), frame_mat, Vector3(0.0, 4.9, 0.0)))
		screen.add_child(_make_line(Vector3(10.8, 0.28, 0.42), frame_mat, Vector3(0.0, 0.14, 0.0)))
		add_child(screen)


func _setup_stands_and_crowd(boundary_radius: float) -> void:
	var wall_mat := _make_mat(Color(0.28, 0.30, 0.33), 0.85)
	wall_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var concrete_mat := _make_mat(Color(0.46, 0.48, 0.50), 0.88)
	var roof_mat := _make_mat(Color(0.90, 0.91, 0.93), 0.55)
	var steel_mat := _make_mat(Color(0.32, 0.35, 0.40), 0.40, 0.65)

	# Perimeter fence ring separating stands from ground
	var wall := MeshInstance3D.new()
	var w_cyl := CylinderMesh.new()
	w_cyl.top_radius = boundary_radius + 4.4
	w_cyl.bottom_radius = boundary_radius + 4.4
	w_cyl.height = 1.65
	w_cyl.radial_segments = 64
	w_cyl.cap_top = false
	w_cyl.cap_bottom = false
	wall.mesh = w_cyl
	wall.material_override = wall_mat
	wall.position = Vector3(0.0, 0.825, 0.0)
	add_child(wall)

	# Build 6 stepped concrete bowl tiers as rings + MultiMesh seating & spectators
	var tier_count := 6
	var seat_transforms: Array[Transform3D] = []
	var seat_colors: Array[Color] = []
	var crowd_transforms: Array[Transform3D] = []
	var crowd_colors: Array[Color] = []

	var seat_palette := [
		Color(0.10, 0.42, 0.24), # Stadium emerald
		Color(0.14, 0.32, 0.58), # Deep blue
		Color(0.90, 0.90, 0.88), # White stripe
		Color(0.84, 0.68, 0.18), # Gold accent
	]
	var crowd_palette := [
		Color(0.12, 0.52, 0.26),
		Color(0.86, 0.20, 0.20),
		Color(0.92, 0.82, 0.26),
		Color(0.92, 0.92, 0.92),
		Color(0.18, 0.36, 0.72),
		Color(0.88, 0.46, 0.16),
	]

	var rng := RandomNumberGenerator.new()
	rng.seed = 2026

	for t in range(tier_count):
		var r_inner := boundary_radius + 5.6 + float(t) * 2.55
		var y_tier := 1.45 + float(t) * 1.38

		# Concrete riser step
		var riser := MeshInstance3D.new()
		var r_mesh := TorusMesh.new()
		r_mesh.inner_radius = r_inner - 1.35
		r_mesh.outer_radius = r_inner + 1.35
		r_mesh.rings = 64
		r_mesh.ring_segments = 4
		riser.mesh = r_mesh
		riser.material_override = concrete_mat
		riser.position = Vector3(0.0, y_tier - 0.55, 0.0)
		riser.scale = Vector3(1.0, 0.52, 1.0)
		add_child(riser)

		# Individual seat blocks arranged cleanly around the ring
		var seats_in_tier := 130 + t * 14
		for s in range(seats_in_tier):
			var ang := (float(s) / float(seats_in_tier)) * TAU
			# Leave radial stairway aisles every ~15 seats
			if s % 16 == 0:
				continue

			var sx := sin(ang) * r_inner
			var sz := cos(ang) * r_inner

			# Leave pavilion bay opening near -X side (x < -54, |z| < 14)
			if sx < -(boundary_radius + 2.0) and absf(sz) < 13.5:
				continue

			var basis := Basis(Vector3.UP, ang)
			seat_transforms.append(Transform3D(basis, Vector3(sx, y_tier + 0.28, sz)))

			var section_idx := (int(floor((ang / TAU) * 8.0)) + floori(float(t) * 0.5)) % seat_palette.size()
			seat_colors.append(seat_palette[section_idx])

			# Populate ~35% of seats with subtle spectator dots for life & scale
			if rng.randf() < 0.36:
				crowd_transforms.append(Transform3D(basis, Vector3(sx, y_tier + 0.92, sz)))
				crowd_colors.append(crowd_palette[rng.randi_range(0, crowd_palette.size() - 1)])

	# Single draw-call MultiMesh for all stadium seats
	var seat_box := BoxMesh.new()
	seat_box.size = Vector3(1.75, 0.55, 0.72)
	add_child(_build_multimesh(seat_box, seat_transforms, seat_colors, 0.72))

	# Single draw-call MultiMesh for scattered spectators
	var person_mesh := CapsuleMesh.new()
	person_mesh.radius = 0.30
	person_mesh.height = 1.05
	person_mesh.radial_segments = 8
	person_mesh.rings = 3
	add_child(_build_multimesh(person_mesh, crowd_transforms, crowd_colors, 0.85))

	# Curved canopy roof segments on steel columns around the East/North/South wings
	var canopy_count := 16
	for c in range(canopy_count):
		var ang := (float(c) / float(canopy_count)) * TAU
		# Skip pavilion opening (-X) and behind scoreboard (+X slightly)
		if cos(ang + PI * 0.5) > 0.84:
			continue

		var r_col := boundary_radius + 19.6
		var cx := sin(ang) * r_col
		var cz := cos(ang) * r_col
		var stand_seg := Node3D.new()
		stand_seg.position = Vector3(cx, 0.0, cz)
		stand_seg.rotation.y = ang

		stand_seg.add_child(_make_line(Vector3(0.55, 13.8, 0.55), steel_mat, Vector3(0.0, 6.9, 0.0)))
		var roof := _make_line(Vector3(24.0, 0.45, 12.5), roof_mat, Vector3(0.0, 14.0, -4.8))
		roof.rotation_degrees = Vector3(8.0, 0.0, 0.0)
		stand_seg.add_child(roof)
		add_child(stand_seg)


func _setup_floodlights(boundary_radius: float) -> void:
	var pole_mat := _make_mat(Color(0.58, 0.61, 0.66), 0.45, 0.68)
	var head_mat := _make_mat(Color(0.18, 0.20, 0.24), 0.55, 0.55)
	var lamp_mat := StandardMaterial3D.new()
	lamp_mat.albedo_color = Color(1.0, 0.98, 0.92)
	lamp_mat.emission_enabled = true
	lamp_mat.emission = Color(1.0, 0.96, 0.86)
	lamp_mat.emission_energy_multiplier = 2.6

	var tower_angles := [0.68, 2.46, 3.82, 5.60]
	var r := boundary_radius + 23.0
	for ang in tower_angles:
		var tx := sin(ang) * r
		var tz := cos(ang) * r

		var tower := Node3D.new()
		tower.position = Vector3(tx, 0.0, tz)
		tower.look_at_from_position(tower.position, Vector3(0.0, 0.0, 0.0), Vector3.UP)

		var pole := MeshInstance3D.new()
		var p_cyl := CylinderMesh.new()
		p_cyl.top_radius = 0.45
		p_cyl.bottom_radius = 0.95
		p_cyl.height = 38.0
		pole.mesh = p_cyl
		pole.material_override = pole_mat
		pole.position = Vector3(0.0, 19.0, 0.0)
		tower.add_child(pole)

		# Floodlight lamp bank angled down at the center pitch
		var bank := Node3D.new()
		bank.position = Vector3(0.0, 38.2, 0.0)
		bank.rotation_degrees = Vector3(-28.0, 0.0, 0.0)
		bank.add_child(_make_line(Vector3(9.5, 4.8, 0.8), head_mat, Vector3.ZERO))
		for row in range(2):
			for col_i in range(4):
				var lx := -3.15 + float(col_i) * 2.1
				var ly := -1.1 + float(row) * 2.2
				bank.add_child(_make_line(Vector3(1.55, 1.45, 0.25), lamp_mat, Vector3(lx, ly, -0.46)))
		tower.add_child(bank)
		add_child(tower)


func _setup_pavilion_and_scoreboard(boundary_radius: float) -> void:
	var pav_mat := _make_mat(Color(0.86, 0.85, 0.80), 0.72)
	var accent_mat := _make_mat(Color(0.08, 0.34, 0.20), 0.62)
	var glass_mat := _make_mat(Color(0.18, 0.34, 0.46), 0.20, 0.65)

	# --- Pavilion Clubhouse (on the -X / off side wing) ---
	var pav := Node3D.new()
	pav.position = Vector3(-(boundary_radius + 11.5), 0.0, 0.0)
	pav.rotation_degrees = Vector3(0.0, 90.0, 0.0)

	pav.add_child(_make_line(Vector3(24.0, 10.5, 10.0), pav_mat, Vector3(0.0, 5.25, 0.0)))
	pav.add_child(_make_line(Vector3(25.2, 1.0, 11.4), accent_mat, Vector3(0.0, 10.8, 0.0)))
	# Lower & upper glass viewing galleries
	pav.add_child(_make_line(Vector3(21.0, 2.8, 0.3), glass_mat, Vector3(0.0, 3.2, 5.05)))
	pav.add_child(_make_line(Vector3(21.0, 2.8, 0.3), glass_mat, Vector3(0.0, 7.6, 5.05)))
	pav.add_child(_make_line(Vector3(23.5, 0.45, 2.4), pav_mat, Vector3(0.0, 5.5, 6.0)))
	add_child(pav)

	# --- Digital Scoreboard Tower (angled cleanly across the ground on +X wing) ---
	var board := Node3D.new()
	board.position = Vector3(boundary_radius + 12.5, 0.0, 16.0)
	board.look_at_from_position(board.position, Vector3(0.0, 6.0, -4.0), Vector3.UP)

	var frame_mat := _make_mat(Color(0.10, 0.12, 0.14), 0.55, 0.40)
	board.add_child(_make_line(Vector3(1.1, 9.0, 1.1), frame_mat, Vector3(-5.8, 4.5, 0.0)))
	board.add_child(_make_line(Vector3(1.1, 9.0, 1.1), frame_mat, Vector3(5.8, 4.5, 0.0)))
	board.add_child(_make_line(Vector3(15.2, 7.2, 0.9), frame_mat, Vector3(0.0, 11.8, 0.0)))

	scoreboard_label = Label3D.new()
	scoreboard_label.position = Vector3(0.0, 11.9, -0.58)
	scoreboard_label.rotation_degrees = Vector3(0.0, 180.0, 0.0)
	scoreboard_label.font_size = 76
	scoreboard_label.pixel_size = 0.015
	scoreboard_label.modulate = Color(0.95, 0.92, 0.42)
	scoreboard_label.text = "CRICKET RL STADIUM\n0 / 0  (0.0 OV)\nSR 0.0  |  READY"
	board.add_child(scoreboard_label)
	add_child(board)


# --- Procedural Textures & MultiMesh Helpers ---

func _generate_turf_texture() -> ImageTexture:
	var w := 512
	var h := 512
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 42

	var dark_grass := Color(0.13, 0.37, 0.15)
	var light_grass := Color(0.19, 0.46, 0.19)

	for y in range(h):
		for x in range(w):
			var stripe_x := (x >> 6) & 1
			var stripe_z := (y >> 7) & 1
			var base := dark_grass if stripe_x == 0 else light_grass
			if stripe_z == 1:
				base = base.lightened(0.032)

			var noise := rng.randf_range(-0.025, 0.025)
			img.set_pixel(x, y, Color(
				clampf(base.r + noise, 0.0, 1.0),
				clampf(base.g + noise, 0.0, 1.0),
				clampf(base.b + noise * 0.5, 0.0, 1.0),
				1.0
			))
	return ImageTexture.create_from_image(img)


func _generate_pitch_texture() -> ImageTexture:
	var w := 256
	var h := 512
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 99

	var clay := Color(0.77, 0.66, 0.46)
	var worn := Color(0.64, 0.53, 0.36)
	var fringe := Color(0.46, 0.55, 0.30)

	for y in range(h):
		var v := float(y) / float(h)
		for x in range(w):
			var u := float(x) / float(w)
			var edge_dist := minf(u, 1.0 - u)
			var col := clay

			# Soft grassy fringes near pitch edges
			if edge_dist < 0.10:
				var f := 1.0 - edge_dist / 0.10
				col = col.lerp(fringe, f * 0.65)

			# Good-length wear patches near both ends
			var patch_a := Vector2((u - 0.50) * 1.4, (v - 0.28) * 3.8).length()
			var patch_b := Vector2((u - 0.50) * 1.4, (v - 0.72) * 3.8).length()
			if patch_a < 0.42:
				col = col.lerp(worn, (0.42 - patch_a) * 1.1)
			if patch_b < 0.42:
				col = col.lerp(worn, (0.42 - patch_b) * 1.1)

			var grain := rng.randf_range(-0.032, 0.032)
			img.set_pixel(x, y, Color(
				clampf(col.r + grain, 0.0, 1.0),
				clampf(col.g + grain, 0.0, 1.0),
				clampf(col.b + grain * 0.8, 0.0, 1.0),
				1.0
			))
	return ImageTexture.create_from_image(img)


func _build_multimesh(
	mesh: Mesh,
	transforms: Array[Transform3D],
	colors: Array[Color],
	roughness: float
) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in range(transforms.size()):
		mm.set_instance_transform(i, transforms[i])
		mm.set_instance_color(i, colors[i])

	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = roughness
	mmi.material_override = mat
	return mmi


func _make_mat(albedo: Color, rough: float = 0.65, metal: float = 0.0) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = albedo
	mat.roughness = rough
	mat.metallic = metal
	return mat


func _make_line(size: Vector3, mat: StandardMaterial3D, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.material_override = mat
	mi.position = pos
	return mi
