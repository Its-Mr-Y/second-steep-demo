package tea_merchant

import "core:math"
import "core:testing"
import sdl "vendor:sdl3"

@(test)
bridge_apron_and_spring_rim_stay_walkable :: proc(t: ^testing.T) {
	b_cx, b_rz, b_yaw := bridge_frame()
	// Northbound & southbound lanes across both bridge aprons must stay well below the 1.55 slope cap.
	for lx in ([?]f32{-1.75, -1.0, 0.0, 1.0, 1.75}) {
		for dir in ([?]f32{-1.0, 1.0}) {
			for step in 0 ..< 44 {
				z0 := dir * (7.2 - f32(step) * 0.05)
				z1 := dir * (7.2 - f32(step + 1) * 0.05)
				p0 := Vec3{b_cx, 0, b_rz} + rot_y({lx, 0, z0}, b_yaw)
				p1 := Vec3{b_cx, 0, b_rz} + rot_y({lx, 0, z1}, b_yaw)
				h0 := terrain_height(p0.x, p0.z)
				h1 := terrain_height(p1.x, p1.z)
				slope := (h1 - h0) / 0.05
				testing.expectf(t, slope <= 1.45, "bridge apron slope %.3f at lx=%.2f z=%.2f->%.2f", slope, lx, z0, z1)
			}
		}
	}

	// Walking straight east from the Mountain Spring refill flagstone {-6.32, 15.6} toward the road stays walkable.
	for step in 0 ..< 60 {
		x0 := -6.32 + f32(step) * 0.08
		x1 := x0 + 0.08
		slope := (terrain_height(x1, SPRING_POS.z) - terrain_height(x0, SPRING_POS.z)) / 0.08
		testing.expectf(t, slope <= 1.45, "spring east rim slope %.3f at x=%.2f", slope, x0)
	}
}

@(test)
overlook_railings_bridge_edge_and_basin_colliders :: proc(t: ^testing.T) {
	r: f32 = 0.36
	// Outside East Overlook balustrade (x = 9.45) must push outward (> 9.45), never snap inward!
	out_east := resolve_solid_obstacles({9.45, 0, -17.0}, r)
	testing.expectf(t, out_east.x >= 9.2 + 0.20 + r - 1e-3, "East Overlook railing pushed outside walker outward: x=%.3f", out_east.x)

	// North and South Overlook balustrades block walking through z=-20.1 / z=-13.9.
	in_north := resolve_solid_obstacles({6.2, 0, -19.9}, r)
	testing.expectf(t, in_north.z >= -20.1 + 0.20 + r - 1e-3, "North Overlook railing blocks walker: z=%.3f", in_north.z)
	in_south := resolve_solid_obstacles({6.2, 0, -14.1}, r)
	testing.expectf(t, in_south.z <= -13.9 - 0.20 - r + 1e-3, "South Overlook railing blocks walker: z=%.3f", in_south.z)

	// Weiqi table, Village Well & Mountain Spring basin repel walkers, while spring refill flagstone {-6.32, 15.6} stays clear.
	wt := resolve_solid_obstacles({6.6, 0, -15.8}, r)
	testing.expect(t, math.abs(wt.z - (-16.2)) >= 0.62 + r - 1e-3, "Weiqi table blocks walker")
	well := resolve_solid_obstacles({-0.5, 0, 34.0}, r)
	testing.expect(t, math.abs(well.z - 34.5) >= 1.05 + r - 1e-3, "Village well blocks walker")
	flagstone := Vec3{-6.32, 0, SPRING_POS.z}
	testing.expect(t, dist_xz(flagstone, resolve_solid_obstacles(flagstone, r)) < 1e-3, "spring refill flagstone stays clear")

	// Bridge parapet collision covers apron edge out to abs(bl.z) = 6.6 (no gap at 6.1..6.6).
	b_cx, b_rz, b_yaw := bridge_frame()
	apron_edge := Vec3{b_cx, 0, b_rz} + rot_y({2.45, 0, 6.3}, b_yaw)
	pushed := resolve_solid_obstacles(apron_edge, r)
	bl := rot_y({pushed.x - b_cx, 0, pushed.z - b_rz}, -b_yaw)
	testing.expectf(t, math.abs(bl.x) >= 2.58 + r - 1e-3, "bridge apron edge at dz=6.3 contained: bl.x=%.3f", bl.x)
}

@(test)
landmarks_sprint_gate_and_camera_sightline_collision :: proc(t: ^testing.T) {
	r: f32 = 0.36
	b_cx, b_rz, b_yaw := bridge_frame()
	b_base := Vec3{b_cx, 0, b_rz}

	// 1. Bridge approach bollards repel walkers and parapet end-face pushes along Z (no sideways snap).
	bol_p := b_base + rot_y({2.40, 0, 6.88}, b_yaw)
	bol_res := resolve_solid_obstacles(bol_p, r)
	testing.expect(t, dist_xz(bol_res, bol_p) >= 0.21 + r - 1e-3, "bridge approach bollard blocks walker")

	end_p := b_base + rot_y({2.35, 0, 6.59}, b_yaw)
	end_res := resolve_solid_obstacles(end_p, r)
	end_bl := rot_y({end_res.x - b_cx, 0, end_res.z - b_rz}, -b_yaw)
	testing.expectf(t, end_bl.z >= 6.6 + r - 1e-3 && math.abs(end_bl.x - 2.35) < 0.45,
		"bridge parapet end face pushes outward along Z without sideways snap onto deck (bl=%.3f, %.3f)", end_bl.x, end_bl.z)

	// 2. Village Paifang pillars, Inn noticeboard, Pavilion columns & Weiqi stools are solid.
	pf_x := road_center_x(21.5)
	pf_res := resolve_solid_obstacles({pf_x + 3.2, 0, 21.5}, r)
	testing.expect(t, math.abs(pf_res.x - (pf_x + 3.2)) >= 0.71 + r - 1e-3 || math.abs(pf_res.z - 21.5) >= 0.83 + r - 1e-3,
		"village Paifang pillar blocks walker")

	nb_res := resolve_solid_obstacles({7.2, 0, 30.8}, r)
	testing.expect(t, dist_xz(nb_res, {7.2, 0, 30.8}) >= 0.11 + r - 1e-3, "inn noticeboard blocks walker")

	stool_res := resolve_solid_obstacles({7.48, 0, -16.36}, r)
	testing.expect(t, dist_xz(stool_res, {7.48, 0, -16.36}) >= 0.24 + r - 1e-3, "Weiqi stool blocks walker")

	// 3. Camera sightline clears buildings and bridge lantern masts even when endpoint is outside.
	cam_t := Vec3{-3.6, terrain_height(-3.6, 0.0) + 1.35, 0.0}
	cam_p := Vec3{-3.6, cam_t.y + 1.85, 7.4} // Crosses Riverside Millhouse at (-3.6, 2.3)
	cam_fixed := keep_camera_clear_of_buildings(cam_p, cam_t)
	testing.expectf(t, cam_fixed.z < 2.3 - 1.55, "camera stops in front of millhouse (z=%.3f)", cam_fixed.z)

	mast_t := b_base + rot_y({0.0, 0, -7.0}, b_yaw)
	mast_t.y = terrain_height(mast_t.x, mast_t.z) + 1.35
	mast_p := b_base + rot_y({2.36, 0, 0.0}, b_yaw)
	mast_p.y = 6.23
	mast_fixed := keep_camera_clear_of_buildings(mast_p, mast_t)
	mast_bl := rot_y({mast_fixed.x - b_cx, 0, mast_fixed.z - b_rz}, -b_yaw)
	testing.expectf(t, dist_xz({mast_bl.x, 0, mast_bl.z}, {2.36, 0, 0.0}) >= 0.21 - 1e-2,
		"camera stays clear of bridge lantern mast (local=%.3f, %.3f)", mast_bl.x, mast_bl.z)

	// 4. Mobile Teahouse sprint cannot tunnel through East Overlook balustrade, and closed Northern Pass cannot be bypassed.
	g: Game_State
	init_game_state(&g)
	defer destroy_game_data(&g)
	g.mode = .Exploring
	g.merchant.stall_tier = .Mobile_Teahouse
	g.merchant.pos = {8.64, terrain_height(8.64, -17.0), -17.0}
	g.cam_yaw = -math.PI * 0.5 // Forward points toward +X
	keys: [512]bool
	keys[int(sdl.Scancode.W)] = true
	keys[int(sdl.Scancode.LSHIFT)] = true
	for _ in 0 ..< 10 {
		update_exploring(&g, nil, 0.05, raw_data(keys[:]))
		testing.expectf(t, g.merchant.pos.x < 9.2, "sprint must not tunnel through East Overlook balustrade (x=%.3f)", g.merchant.pos.x)
	}

	// Attempting to walk north past closed Northern Pass gate outside the pillars is blocked.
	gx, gz, gyaw := northern_pass_frame()
	bypass_start := Vec3{gx, 0, gz} + rot_y({5.0, 0, 0.20}, gyaw)
	bypass_start.y = terrain_height(bypass_start.x, bypass_start.z)
	g.merchant.pos = bypass_start
	g.cam_yaw = 0.0 // Forward points toward -Z (north)
	for _ in 0 ..< 10 {
		update_exploring(&g, nil, 0.05, raw_data(keys[:]))
		gp := rot_y({g.merchant.pos.x - gx, 0, g.merchant.pos.z - gz}, -gyaw)
		testing.expectf(t, gp.z >= -0.26, "closed Northern Pass gate cannot be bypassed on foot (gp.z=%.3f)", gp.z)
	}
}
