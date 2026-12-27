package tea_merchant

import "core:math"
import "core:testing"

@(test)
stall_pitch_rejects_seats_inside_solid_obstacles :: proc(t: ^testing.T) {
	// Stall center {-0.5, y, 31.95} (yaw 0) is clear of the village well at {-0.5, 34.5},
	// while the forward seat offset {0, 0, 1.45} lands at z=33.40 inside the expanded well collider.
	sp := Vec3{-0.5, terrain_height(-0.5, 31.95), 31.95}
	testing.expect(t, dist_xz(sp, resolve_solid_obstacles(sp, 0.25)) <= 0.05, "stall center itself must be clear")
	ok, reason := can_pitch_stall_at(sp, 0.0)
	testing.expect(t, !ok, "stall pitch placing forward seat inside village well should be rejected")
	testing.expect_value(t, reason, "NEED OPEN SPACE TO PITCH")
}

@(test)
cross_river_approach_and_stuck_seat_release :: proc(t: ^testing.T) {
	g: Game_State
	init_game_state(&g)
	defer destroy_game_data(&g)

	// 1. Cross-river Approaching_Stall routes toward the stone bridge and stays out of deep water.
	g.mode = .Exploring
	g.merchant.stall_pitched = true
	g.merchant.stall_pos = {0.0, terrain_height(0.0, 22.0), 22.0}
	g.merchant.stall_yaw = 0.0
	g.customers = {}
	g.customers[0].active = true
	g.customers[0].state = .Approaching_Stall
	g.customers[0].pos = {-4.0, terrain_height(-4.0, -2.0), -2.0}
	g.seated_seats = {0, -1, -1}
	g.active_seat = 0
	for _ in 0 ..< 40 {
		update_customers(&g, nil, 0.05)
		testing.expect(t, terrain_height(g.customers[0].pos.x, g.customers[0].pos.z) >= -0.42, "approaching customer stayed dry")
	}

	// 2. Permanently blocked approaching customer (e.g., boxed in by water) releases seat after timeout.
	g.customers[0].pos = {-14.0, terrain_height(-14.0, 6.5), 6.5}
	g.customers[0].state = .Approaching_Stall
	g.customers[0].seat_timer = 7.95
	g.seated_seats = {0, -1, -1}
	g.merchant.stall_pos = {0.0, terrain_height(0.0, 22.0), 22.0}
	g.merchant.stall_yaw = 0.0
	update_customers(&g, nil, 0.1)
	testing.expect_value(t, g.seated_seats[0], -1)
	testing.expect_value(t, g.customers[0].state, Customer_State.Walking_Road)
}

@(test)
stall_packup_evacuation_and_oscillating_seat_watchdog :: proc(t: ^testing.T) {
	g: Game_State
	init_game_state(&g)
	defer destroy_game_data(&g)

	// 1. Packing up stall evacuates seated customers via .Leaving with synced road_z and never wades underwater.
	g.mode = .Exploring
	g.merchant.stall_pitched = true
	g.merchant.stall_pos = {10.0, terrain_height(10.0, 14.1), 14.1}
	g.merchant.stall_yaw = 0.0
	g.customers = {}
	g.customers[1].active = true
	g.customers[1].state = .Seated
	g.customers[1].pos = {10.0, terrain_height(10.0, 15.55), 15.55}
	g.customers[1].road_z = 3.0 // Stale road_z across the river!
	g.customers[1].road_dir = -1.0
	g.customers[1].walk_speed = 1.8
	g.seated_seats = {1, -1, -1}
	g.active_seat = 0

	pack_up_stall(&g)
	testing.expect_value(t, g.customers[1].state, Customer_State.Leaving)
	testing.expect(t, math.abs(g.customers[1].road_z - 15.55) < 0.05, "road_z synced to customer pos on pack-up")
	testing.expect(t, g.customers[1].served_cooldown > 5.5, "evacuation cooldown exceeds leaving threshold")

	for _ in 0 ..< 180 {
		update_customers(&g, nil, 1.0 / 60.0)
		testing.expectf(t, terrain_height(g.customers[1].pos.x, g.customers[1].pos.z) >= -0.42,
			"evacuated customer stayed dry (pos=%.2f, %.2f)", g.customers[1].pos.x, g.customers[1].pos.z)
	}

	// Departing customer beyond z=39.5 does not teleport backward on the first leaving step.
	g.customers[2].active = true
	g.customers[2].state = .Leaving
	g.customers[2].pos = {0.0, terrain_height(0.0, 41.5), 41.5}
	g.customers[2].road_z = 41.5
	g.customers[2].road_dir = -1.0
	g.customers[2].served_cooldown = 9.0
	update_customers(&g, nil, 0.05)
	testing.expectf(t, g.customers[2].pos.z > 41.0, "departing customer did not teleport from z=41.5 (got %.2f)", g.customers[2].pos.z)

	// 2. Oscillating customer blocked behind the Northern Pass toll bar releases its reserved seat cleanly.
	gx, gz, gyaw := northern_pass_frame()
	g_base := Vec3{gx, 0, gz}
	// Place stall north of the toll bar so seat 0 sits at gate-local (0, -1.55) while customer approaches from south (0, +1.5).
	seat_world := g_base + rot_y({0.0, 0, -1.55}, gyaw)
	stall_world := seat_world - rot_y(seat_local_offset(0), gyaw)
	stall_world.y = terrain_height(stall_world.x, stall_world.z)

	g.mode = .Exploring
	g.merchant.stall_pitched = true
	g.merchant.stall_pos = stall_world
	g.merchant.stall_yaw = gyaw
	g.customers = {}
	start_p := g_base + rot_y({0.0, 0, 1.5}, gyaw)
	start_p.y = terrain_height(start_p.x, start_p.z)
	g.customers[0].active = true
	g.customers[0].state = .Approaching_Stall
	g.customers[0].pos = start_p
	g.customers[0].road_z = start_p.z
	g.customers[0].road_dir = 1.0
	g.customers[0].walk_speed = 1.8
	g.seated_seats = {0, -1, -1}
	g.active_seat = 0

	released := false
	for _ in 0 ..< 240 {
		update_customers(&g, nil, 0.05)
		if g.seated_seats[0] == -1 && g.customers[0].state == .Walking_Road {
			released = true
			break
		}
	}
	testing.expect(t, released, "progress watchdog must release seat for customer oscillating against northern toll bar")

	// 3. Switching seats ignores approaching travelers and preserves manual tea selection on seated travelers.
	g.merchant.stall_tier = .Handcart
	g.merchant.tea_stock[0] = 4
	g.merchant.tea_stock[1] = 4
	g.mode = .Brewing_Counter
	g.brew_phase = .Idle
	g.steep_number = 1
	g.customers = {}
	g.customers[0].active = true
	g.customers[0].state = .Seated
	g.customers[0].greeted = true
	g.customers[0].requested_tea = 0
	g.customers[1].active = true
	g.customers[1].state = .Approaching_Stall
	g.customers[1].greeted = false
	g.customers[1].requested_tea = 1
	g.seated_seats = {0, 1, -1}
	g.seat_tea = {1, 0, -1}
	g.active_seat = 0
	g.seated_customer = 0
	g.merchant.selected_tea = 1

	cycle_active_seat(&g, nil, 1)
	testing.expect_value(t, g.active_seat, 0)
	testing.expect(t, !g.customers[1].greeted, "approaching traveler must not be greeted prematurely")

	// Once seat 1 is seated, switching back to seat 0 restores manual tea selection (1) without overwriting with requested_tea (0).
	g.customers[1].state = .Seated
	g.customers[1].greeted = true
	cycle_active_seat(&g, nil, 1)
	testing.expect_value(t, g.active_seat, 1)
	cycle_active_seat(&g, nil, -1)
	testing.expect_value(t, g.active_seat, 0)
	testing.expect_value(t, g.merchant.selected_tea, 1)
}
