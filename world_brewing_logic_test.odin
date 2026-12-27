package tea_merchant

import "core:testing"
import sdl "vendor:sdl3"

@(test)
brewing_tax_interrupt_second_steep_rumor_and_credit_logic :: proc(t: ^testing.T) {
	g: Game_State
	init_game_state(&g)
	defer destroy_game_data(&g)

	// 1. Tax Confrontation [2] (Quote Analects) cleans up an interrupted mid-pour state.
	g.merchant.stall_pitched = true
	g.merchant.yi = 8
	g.mode = .Tax_Confrontation
	g.dialogue_lock_timer = 0.0
	g.brew_phase = .Pouring
	g.steep_number = 1
	g.pour_tilt = 0.85
	g.seated_customer = 0
	handle_tax_confrontation_key(&g, nil, ._2)
	testing.expect_value(t, g.mode, Game_Mode.Exploring)
	testing.expect_value(t, g.brew_phase, Brew_Phase.Idle)
	testing.expect_value(t, g.pour_tilt, f32(0.0))

	// 2. Standing up mid-Second-Steep pour preserves the already-paid First Steep (.Ready_To_Price).
	g.merchant.stall_pitched = true
	g.seated_customer = 0
	g.mode = .Brewing_Counter
	g.brew_phase = .Pouring
	g.steep_number = 2
	g.offered_second_steep = true
	g.second_steep_available = false
	stand_up_from_counter(&g, nil)
	testing.expect_value(t, g.brew_phase, Brew_Phase.Ready_To_Price)
	testing.expect_value(t, g.steep_number, 1)
	testing.expect(t, g.second_steep_available && !g.offered_second_steep, "First Steep preserved for retry")

	// 3. ev_tax_rumor grants rumor_insight ONLY on Option B (!choose_a), not Option A.
	ev := Roadside_Event{id = "ev_tax_rumor", title = "Yamen Runner's Wet Boots"}
	g.rumor_insight = false
	apply_event_outcome(&g, nil, ev, true)
	testing.expect(t, !g.rumor_insight, "Option A must not grant rumor_insight")
	apply_event_outcome(&g, nil, ev, false)
	testing.expect(t, g.rumor_insight, "Option B grants rumor_insight")

	// 4. Credit rescue deducts -1 Li at most once per day and ignores unused tea_stock slots.
	g.merchant.copper = 0
	g.merchant.tea_stock = {}
	g.merchant.tea_stock[15] = 99 // Unused slot beyond len(g.teas) must not block rescue
	g.merchant.li = 5
	g.merchant.credit_rep_applied_today = false
	testing.expect_value(t, total_tea_cups(&g), 0)
	testing.expect(t, try_grant_credit_brick(&g, nil, "Supplier"), "first credit rescue succeeds")
	testing.expect_value(t, g.merchant.li, 4)
	g.merchant.tea_stock = {}
	testing.expect(t, try_grant_credit_brick(&g, nil, "Supplier"), "second credit rescue succeeds")
	testing.expect_value(t, g.merchant.li, 4)
}

@(test)
phase1_companion_memory_keepsake_and_xiaohe_notes :: proc(t: ^testing.T) {
	g: Game_State
	init_game_state(&g)
	defer destroy_game_data(&g)

	gao_idx := int(Companion_ID.Gao_Tieshan)
	xu_idx := int(Companion_ID.Xu_Wenyuan)
	lin_idx := int(Companion_ID.Lin_Cheng)

	// 1. Named companions always request their preferred tea on Day 1 (never randomly overridden to road_brick).
	for _ in 0 ..< 16 {
		assign_customer_companion(&g, &g.customers[0], xu_idx)
		testing.expect_value(t, g.customers[0].requested_tea, find_tea_index_by_id(&g, "green"))
		assign_customer_companion(&g, &g.customers[1], gao_idx)
		testing.expect_value(t, g.customers[1].requested_tea, find_tea_index_by_id(&g, "liu_bao"))
	}

	// 2. Helper to serve a specific companion cleanly at the counter.
	serve_comp :: proc(g: ^Game_State, comp_idx, tea_idx, choice: int, second_steep: bool) {
		g.mode = .Brewing_Counter
		g.merchant.stall_pitched = true
		g.brew_phase = .Ready_To_Price
		g.poured_tea_idx = tea_idx
		g.brew_quality = 1.0
		g.steep_number = second_steep ? 2 : 1
		g.offered_second_steep = second_steep
		g.customers[0].active = true
		g.customers[0].state = .Seated
		g.customers[0].companion_idx = comp_idx
		g.customers[0].archetype_idx = 0
		g.seated_seats = {0, -1, -1}
		g.active_seat = 0
		g.seated_customer = 0
		complete_service(g, nil, choice)
	}

	green_idx := find_tea_index_by_id(&g, "green")
	white_idx := find_tea_index_by_id(&g, "white")
	liubao_idx := find_tea_index_by_id(&g, "liu_bao")
	rb_idx := find_tea_index_by_id(&g, "road_brick")

	// 3. Greedy cups never advance companion stage, and greedy 2nd steep at warmth -5 stays -5.
	g.companions[xu_idx].warmth = -5
	serve_comp(&g, xu_idx, green_idx, 1, true)
	testing.expect_value(t, g.companions[xu_idx].stage, 0)
	testing.expect_value(t, g.companions[xu_idx].warmth, -5)
	testing.expect(t, !g.companions[xu_idx].keepsake_gifted, "greedy service must not award keepsake")
	// First-cup memory for a named companion must not record archetype_idx = 0 ("Ya'an Brick Porter").
	testing.expect(t, g.first_cup.recorded, "first cup recorded")
	testing.expect_value(t, g.first_cup.archetype_idx, -1)
	testing.expect_value(t, g.first_cup.companion_idx_plus_one, xu_idx + 1)

	// 4. Fair visits progress Gao 0 -> 1 -> 2 without premature keepsake on visit 2,
	//    award keepsake with scripted handoff reply on visit 3, and do not repeat handoff on visit 4.
	serve_comp(&g, gao_idx, liubao_idx, 0, false)
	testing.expect_value(t, g.companions[gao_idx].stage, 1)
	testing.expect(t, !g.companions[gao_idx].keepsake_gifted, "no keepsake on visit 1")

	serve_comp(&g, gao_idx, liubao_idx, 0, false)
	testing.expect_value(t, g.companions[gao_idx].stage, 2)
	testing.expect_value(t, g.companions[gao_idx].warmth, 4)
	testing.expect(t, !g.companions[gao_idx].keepsake_gifted, "no premature keepsake on visit 2 before stage 2 greeting")

	serve_comp(&g, gao_idx, liubao_idx, 0, false)
	testing.expect(t, g.companions[gao_idx].keepsake_gifted, "keepsake gifted on visit 3 (stage 2 handoff)")
	testing.expect_value(t, g.companions[gao_idx].fate, 1)
	testing.expect_value(t, g.subtitle, g.companions_def[gao_idx].stages[2].fair_reply)

	serve_comp(&g, gao_idx, liubao_idx, 0, false)
	testing.expect(t, g.subtitle != g.companions_def[gao_idx].stages[2].fair_reply, "post-keepsake visit must not repeat handoff text")

	// 5. Xiao-He's margin notes unlock across tasted teas and companion encounters.
	mark_tea_tasted(&g, nil, white_idx)
	testing.expect(t, count_teas_tasted(&g) >= 4, "road_brick, green, liu_bao, white all tasted")

	note_unlocked :: proc(g: ^Game_State, id: string) -> bool {
		for entry, i in g.annotated_analects {
			if entry.id == id && i < len(g.analects_notes_unlocked) {
				return g.analects_notes_unlocked[i]
			}
		}
		return false
	}
	testing.expect(t, note_unlocked(&g, "tea_road_brick"), "starter road brick note unlocked")
	testing.expect(t, note_unlocked(&g, "tea_green"), "green tea margin note unlocked")
	testing.expect(t, note_unlocked(&g, "tea_liu_bao"), "liu bao margin note unlocked")
	testing.expect(t, note_unlocked(&g, "tea_white"), "white tea margin note unlocked")
	testing.expect(t, note_unlocked(&g, "note_iron_back_gao"), "Gao story margin note unlocked")
	testing.expect(t, note_unlocked(&g, "note_xu_wenyuan"), "Xu story margin note unlocked")

	// 6. Lin Cheng cannot exist simultaneously as tax clerk and road traveler, and retires from patrol at stage >= 2.
	g.lin_cheng_mercy = true
	g.mode = .Exploring
	g.customers = {}
	g.customers[0].active = true
	g.customers[0].companion_idx = lin_idx
	g.tax_clerk.active = true
	g.tax_clerk.approaching = true
	update_tax_clerk(&g, nil, 0.05)
	testing.expect(t, !g.tax_clerk.active && !g.tax_clerk.approaching, "tax clerk suppressed while Lin is on the road")

	// Remove Lin from road -> patrol resumes while stage < 2.
	g.customers = {}
	update_tax_clerk(&g, nil, 0.05)
	testing.expect(t, g.tax_clerk.active, "tax clerk active when Lin is not on road and stage < 2")

	// Advance Lin to stage 2 -> tax patrol permanently disabled even when off-road.
	serve_comp(&g, lin_idx, rb_idx, 0, false)
	serve_comp(&g, lin_idx, rb_idx, 0, false)
	testing.expect_value(t, g.companions[lin_idx].stage, 2)
	g.customers = {}
	update_tax_clerk(&g, nil, 0.05)
	testing.expect(t, !g.tax_clerk.active, "retired Lin Cheng (stage 2) no longer patrols for taxes")
	testing.expect(t, note_unlocked(&g, "note_lin_cheng"), "Lin Cheng story margin note unlocked")
}

@(test)
brewing_release_overlook_poetic_and_reflection_coverage :: proc(t: ^testing.T) {
	g: Game_State
	init_game_state(&g)
	defer destroy_game_data(&g)

	keys: [512]bool

	// 1. Releasing pour inside the golden zone (1.07) must NOT advance brew_progress past 1.08 on the release frame.
	g.mode = .Brewing_Counter
	g.merchant.stall_pitched = true
	g.merchant.stall_pos = OVERLOOK_POS
	g.merchant.water_cups = 4
	g.merchant.tea_stock[0] = 4
	g.customers[0].active = true
	g.customers[0].state = .Seated
	g.seated_seats = {0, -1, -1}
	g.active_seat = 0
	g.seated_customer = 0
	g.brew_phase = .Pouring
	g.steep_number = 1
	g.poured_tea_idx = 0
	g.brew_progress = 1.07
	g.day_time = 0.10 // Poetic Hour (dawn < 0.20)
	update_brewing(&g, nil, 0.05, raw_data(keys[:]), false)
	testing.expect_value(t, g.brew_phase, Brew_Phase.Ready_To_Price)
	testing.expect_value(t, g.brew_quality, f32(1.0))
	testing.expect(t, g.poured_poetic_hour, "Poetic Hour captured at pour completion")

	// Advancing clock out of Poetic Hour after pouring must NOT alter the captured payout!
	pay_at_dawn := compute_cup_payout(&g, 0, 0)
	g.day_time = 0.30 // Afternoon (not Poetic Hour)
	pay_after_wait := compute_cup_payout(&g, 0, 0)
	testing.expect_value(t, pay_after_wait, pay_at_dawn)

	// 2. Pressing [Q] arms pour_arm_gate and saves first_steep_progress; standing mid-2nd-steep restores exact fill.
	g.brew_progress = 0.78
	handle_brewing_key(&g, nil, .Q)
	testing.expect(t, g.pour_arm_gate, "Second Steep arms pour_arm_gate")
	testing.expect_value(t, g.steep_number, 2)
	g.brew_phase = .Pouring
	g.brew_progress = 0.30
	stand_up_from_counter(&g, nil)
	testing.expect_value(t, g.brew_phase, Brew_Phase.Ready_To_Price)
	testing.expect_value(t, g.brew_progress, f32(0.78))
	testing.expect_value(t, g.cup_fill, f32(0.78))
	testing.expect_value(t, g.subtitle_timer, f32(0.0))

	// 3. Overlook near-miss pour (0.65) awards 0.60 quality and unlocks Second Steep.
	g.mode = .Brewing_Counter
	g.brew_phase = .Pouring
	g.steep_number = 1
	g.poured_tea_idx = 0
	g.brew_progress = 0.65
	g.merchant.water_cups = 4
	g.merchant.tea_stock[0] = 4
	update_brewing(&g, nil, 0.05, raw_data(keys[:]), false)
	testing.expect_value(t, g.brew_quality, f32(0.60))
	testing.expect(t, g.second_steep_available, "Overlook near-miss enables Second Steep")

	// 4. ESC/TAB during .Dialogue_Hold respects dialogue_lock_timer.
	g.brew_phase = .Dialogue_Hold
	g.dialogue_lock_timer = 0.50
	handle_brewing_key(&g, nil, .ESCAPE)
	testing.expect_value(t, g.mode, Game_Mode.Brewing_Counter)
	testing.expect_value(t, g.brew_phase, Brew_Phase.Dialogue_Hold)

	// 5. All 6 balanced nightly reflections are reachable across odd days, and charity quote excluded when free_today == 0.
	g.merchant.copper = 20
	g.merchant.tea_stock[0] = 4
	g.merchant.yi = 2
	g.merchant.li = 2
	g.merchant.served_today = 1
	g.merchant.free_today = 0
	g.merchant.gouged_today = 0
	seen_balanced: [32]bool
	unique_balanced := 0
	for odd_day in ([6]int{1, 3, 5, 7, 9, 11}) {
		g.day_number = odd_day
		trigger_sleep(&g, nil, false)
		idx := g.reflection_idx
		testing.expect(t, idx >= 0 && idx < len(g.analects), "valid balanced reflection index")
		testing.expect_value(t, g.analects[idx].tag, "balanced")
		if !seen_balanced[idx] {
			seen_balanced[idx] = true
			unique_balanced += 1
		}
	}
	testing.expect_value(t, unique_balanced, 6)

	g.merchant.yi = 10
	g.merchant.li = 0
	g.merchant.free_today = 0
	for day in 1 ..= 12 {
		g.day_number = day
		trigger_sleep(&g, nil, false)
		testing.expect(t, g.analects[g.reflection_idx].id != "a10_gentle_charity", "charity reflection excluded when free_today == 0")
	}
}

@(test)
ux_rework_runner_confirm_opposite_facing_second_steep_and_elder_speed :: proc(t: ^testing.T) {
	g: Game_State
	init_game_state(&g)
	defer destroy_game_data(&g)

	keys: [512]bool

	// 1. Tangible roadside encounter runner spawns without hijacking mode, talks across 3 stages, then departs.
	g.mode = .Exploring
	g.merchant.pos = {road_center_x(-8.0), terrain_height(road_center_x(-8.0), -8.0), -8.0}
	spawn_encounter_runner(&g, nil, 0)
	testing.expect(t, g.encounter_runner.active, "runner spawned")
	testing.expect_value(t, g.encounter_runner.state, Encounter_Runner_State.Running_To_Player)
	testing.expect_value(t, g.mode, Game_Mode.Exploring)

	// Place runner beside Lao Gu and interact via [E]
	g.encounter_runner.pos = g.merchant.pos + Vec3{0.0, 0.0, 1.8}
	g.encounter_runner.state = .Waiting_For_Talk
	testing.expect(t, is_near_encounter_runner(&g), "runner within interact range")
	handle_exploring_key(&g, nil, .E)
	testing.expect_value(t, g.mode, Game_Mode.Roadside_Event)
	testing.expect_value(t, g.encounter_runner.state, Encounter_Runner_State.Talking)
	testing.expect_value(t, g.event_dialogue_stage, 0)

	// Advance Stage 0 -> Stage 1 -> Stage 2 -> Departing
	g.dialogue_lock_timer = 0.0
	handle_roadside_event_key(&g, nil, .SPACE)
	testing.expect_value(t, g.event_dialogue_stage, 1)
	g.dialogue_lock_timer = 0.0
	g.merchant.copper = 20
	handle_roadside_event_key(&g, nil, ._1)
	testing.expect(t, g.event_outcome_active && g.event_dialogue_stage == 2, "stage 2 outcome active")
	g.dialogue_lock_timer = 0.0
	handle_roadside_event_key(&g, nil, .SPACE)
	testing.expect_value(t, g.mode, Game_Mode.Exploring)
	testing.expect_value(t, g.encounter_runner.state, Encounter_Runner_State.Departing)
	g.encounter_runner = {}

	// 2. Pitching stall enters .Stall_Confirm facing m.yaw (exact opposite of legacy m.yaw + PI), confirms on [E], cancels on [ESC].
	g.merchant.stall_pitched = false
	g.merchant.pos = {road_center_x(-6.0), terrain_height(road_center_x(-6.0), -6.0), -6.0}
	g.merchant.yaw = 0.65
	handle_exploring_key(&g, nil, .E)
	testing.expect_value(t, g.mode, Game_Mode.Stall_Confirm)
	testing.expect(t, !g.merchant.stall_pitched, "not pitched until confirmed")
	testing.expect_value(t, g.stall_confirm_yaw, f32(0.65))

	handle_stall_confirm_key(&g, nil, .ESCAPE)
	testing.expect_value(t, g.mode, Game_Mode.Exploring)
	testing.expect(t, !g.merchant.stall_pitched, "cancelled pitch leaves stall unpacked")

	handle_exploring_key(&g, nil, .E)
	testing.expect_value(t, g.mode, Game_Mode.Stall_Confirm)
	handle_stall_confirm_key(&g, nil, .E)
	testing.expect_value(t, g.mode, Game_Mode.Brewing_Counter)
	testing.expect(t, g.merchant.stall_pitched, "confirmed pitch deploys stall")
	testing.expect_value(t, g.merchant.stall_yaw, f32(0.65))

	// 3. Push-Your-Luck Second Steep: sweet crest (0.90) gives bonus; overshoot (> 1.02) sets bitter and forfeits bonus.
	g.mode = .Brewing_Counter
	g.merchant.water_cups = 4
	g.merchant.tea_stock[0] = 4
	g.customers[0].active = true
	g.customers[0].state = .Seated
	g.seated_seats = {0, -1, -1}
	g.active_seat = 0
	g.seated_customer = 0
	g.poured_tea_idx = 0

	// Sweet 2nd steep (0.90 inside 0.78..1.02)
	g.brew_phase = .Pouring
	g.steep_number = 2
	g.offered_second_steep = true
	g.second_steep_bitter = false
	g.brew_progress = 0.90
	update_brewing(&g, nil, 0.05, raw_data(keys[:]), false)
	testing.expect_value(t, g.brew_phase, Brew_Phase.Ready_To_Price)
	testing.expect(t, !g.second_steep_bitter, "0.90 is inside tight 2nd steep sweet crest")
	sweet_pay := compute_cup_payout(&g, 0, 0)

	// Bitter 2nd steep (1.12 > 1.02)
	g.brew_phase = .Pouring
	g.steep_number = 2
	g.offered_second_steep = true
	g.second_steep_bitter = false
	g.brew_progress = 1.12
	update_brewing(&g, nil, 0.05, raw_data(keys[:]), false)
	testing.expect_value(t, g.brew_phase, Brew_Phase.Ready_To_Price)
	testing.expect(t, g.second_steep_bitter, "1.12 overshoots 2nd steep crest into bitter")
	bitter_pay := compute_cup_payout(&g, 0, 0)
	testing.expect(t, sweet_pay > bitter_pay, "sweet second steep pays more than bitter second steep")

	// 4. Kettle cools slowly during brewing and [F] fans it cleanly back to ~98 C.
	g.merchant.brazier_heat = 0.40
	update_water_temp(&g)
	cool_temp := g.water_temp_c
	handle_brewing_key(&g, nil, .F)
	testing.expect(t, g.water_temp_c > cool_temp + 10.0 && g.water_temp_c >= 97.5, "[F] fans kettle to rolling boil")

	// 5. Female travelers (including Mountain Herbalist Widow) are flagged female in loaded JSON data.
	widow_female := false
	for a in g.archetypes {
		if a.archetype == "Mountain Herbalist Widow" {
			widow_female = a.female
		}
	}
	testing.expect(t, widow_female, "Mountain Herbalist Widow must be flagged female")

	// 6. Elder carrying speed is noticeably slower than unburdened speed.
	g.mode = .Exploring
	g.merchant.stall_tier = .Biandan_Mat
	keys[int(sdl.Scancode.W)] = true
	g.merchant.stall_pitched = false
	g.merchant.pos = {road_center_x(-10.0), terrain_height(road_center_x(-10.0), -10.0), -10.0}
	g.cam_yaw = 0.0
	start_carry := g.merchant.pos
	update_exploring(&g, nil, 0.20, raw_data(keys[:]))
	dist_carry := dist_xz(start_carry, g.merchant.pos)

	g.merchant.stall_pitched = true
	g.merchant.pos = start_carry
	update_exploring(&g, nil, 0.20, raw_data(keys[:]))
	dist_free := dist_xz(start_carry, g.merchant.pos)
	testing.expect(t, dist_carry > 0.2 && dist_free > dist_carry * 1.20, "carrying tea rig slows Lao Gu noticeably")
}

@(test)
no_duplicate_consecutive_customers :: proc(t: ^testing.T) {
	g: Game_State
	init_game_state(&g)
	defer destroy_game_data(&g)

	// 1. Serving a named companion records last_served_companion and prevents back-to-back re-rolls or re-seating.
	gao_idx := int(Companion_ID.Gao_Tieshan)
	g.mode = .Brewing_Counter
	g.merchant.stall_pitched = true
	g.merchant.stall_pos = {road_center_x(-6.0), terrain_height(road_center_x(-6.0), -6.0), -6.0}
	g.merchant.stall_yaw = 0.0
	g.brew_phase = .Ready_To_Price
	g.poured_tea_idx = 0
	g.brew_quality = 1.0
	g.customers = {}
	g.customers[0] = Customer{
		active        = true,
		companion_idx = gao_idx,
		archetype_idx = 0,
		state         = .Seated,
		pos           = g.merchant.stall_pos + Vec3{0, 0, 1.45},
	}
	g.seated_seats = {0, -1, -1}
	g.active_seat = 0
	g.seated_customer = 0
	complete_service(&g, nil, 0)
	testing.expect_value(t, g.last_served_companion, gao_idx)
	testing.expect_value(t, g.last_served_archetype, -1)

	finish_dialogue_hold(&g, nil, false)
	testing.expect(t, !is_companion_eligible_act1(&g, gao_idx, -1), "just-served companion is ineligible back-to-back")

	// Even if Gao is walking right beside the stall with 0 cooldown, he must NOT take the seat again back-to-back!
	g.customers[0].state = .Walking_Road
	g.customers[0].pos = g.merchant.stall_pos + Vec3{0, 0, 2.0}
	g.customers[0].road_z = g.customers[0].pos.z
	g.customers[0].served_cooldown = 0.0
	update_customers(&g, nil, 0.05)
	testing.expect_value(t, g.customers[0].state, Customer_State.Walking_Road)
	testing.expect_value(t, g.seated_seats[0], -1)

	// 2. Serving an ambient archetype blocks that exact archetype from rolling next (both road & Overlook) and re-seating!
	arch_target := min(3, max(len(g.archetypes) - 1, 0))
	g.customers[1] = Customer{
		active        = true,
		companion_idx = -1,
		archetype_idx = arch_target,
		state         = .Seated,
		pos           = g.merchant.stall_pos + Vec3{0, 0, 1.45},
	}
	g.seated_seats = {1, -1, -1}
	g.active_seat = 0
	g.seated_customer = 1
	g.brew_phase = .Ready_To_Price
	complete_service(&g, nil, 0)
	testing.expect_value(t, g.last_served_companion, -1)
	testing.expect_value(t, g.last_served_archetype, arch_target)
	finish_dialogue_hold(&g, nil, false)

	// Gao is now eligible again after a different customer was served!
	g.customers[0].active = false
	testing.expect(t, is_companion_eligible_act1(&g, gao_idx, -1), "previous companion eligible again after another customer")

	// Rolling archetypes on both main road and Overlook must never return arch_target while it is last_served_archetype.
	for _ in 0 ..< 24 {
		testing.expect(t, next_road_archetype(&g, -1) != arch_target, "main road must not repeat last served archetype")
	}
	g.merchant.stall_pos = OVERLOOK_POS
	for _ in 0 ..< 24 {
		testing.expect(t, next_road_archetype(&g, -1) != arch_target, "overlook must not repeat last served archetype")
	}

	// 3. Multi-seat stall (Handcart) must never seat two identical archetypes simultaneously.
	g.merchant.stall_tier = .Handcart
	g.merchant.stall_pos = {road_center_x(-6.0), terrain_height(road_center_x(-6.0), -6.0), -6.0}
	arch_pair := (arch_target + 1) % max(len(g.archetypes), 1)
	g.customers = {}
	g.customers[0] = Customer{
		active        = true,
		companion_idx = -1,
		archetype_idx = arch_pair,
		state         = .Seated,
		pos           = g.merchant.stall_pos + Vec3{0, 0, 1.45},
	}
	g.customers[1] = Customer{
		active          = true,
		companion_idx   = -1,
		archetype_idx   = arch_pair,
		state           = .Walking_Road,
		pos             = g.merchant.stall_pos + Vec3{0, 0, 2.0},
		road_z          = g.merchant.stall_pos.z + 2.0,
		road_dir        = 1.0,
		walk_speed      = 1.6,
		served_cooldown = 0.0,
	}
	g.seated_seats = {0, -1, -1}
	g.active_seat = 0
	g.seated_customer = 0
	update_customers(&g, nil, 0.05)
	testing.expect_value(t, g.customers[1].state, Customer_State.Walking_Road)
	testing.expect_value(t, g.seated_seats[1], -1)
}

@(test)
public_demo_sprint_shop_gating_story_pour_onboarding_and_click_zones :: proc(t: ^testing.T) {
	g: Game_State
	init_game_state(&g)
	defer destroy_game_data(&g)

	// 1. Act I Demo shop offers 5 buyable teas + Handcart + Yixing, and locks Mobile Teahouse / Gaiwan / Da Hong Pao / Ancient Tree.
	g.merchant.stall_tier = .Handcart
	g.merchant.vessel_tier = .Yixing_Pot
	g.merchant.copper = 500
	items: [16]Shop_Item
	cnt := build_shop_items(&g, &items)
	locked_count := 0
	buyable_teas := 0
	for i in 0 ..< cnt {
		if items[i].demo_locked {
			locked_count += 1
			// Trying to buy a locked Act II+ item must NOT deduct copper!
			g.mode = .Tea_Shop_Menu
			g.shop_cursor = i
			handle_shop_key(&g, nil, .RETURN)
			testing.expect_value(t, g.merchant.copper, 500)
		} else if items[i].kind == 0 {
			buyable_teas += 1
		}
	}
	testing.expect_value(t, buyable_teas, 5)
	testing.expect(t, locked_count >= 4, "Mobile Teahouse, Gaiwan, Da Hong Pao, and Ancient Tree locked for Full Game")

	// 2. First stall pitch automatically summons Old Iron-Back Gao into seat 0 approach (zero wait for new players!).
	g.total_cups_brewed = 0
	gao_idx := int(Companion_ID.Gao_Tieshan)
	g.companions[gao_idx].met = false
	g.merchant.stall_pitched = false
	g.merchant.pos = {road_center_x(-10.0), terrain_height(road_center_x(-10.0), -10.0), -10.0}
	g.stall_confirm_pos = g.merchant.pos + Vec3{0, 0, 2.0}
	g.stall_confirm_pos.y = terrain_height(g.stall_confirm_pos.x, g.stall_confirm_pos.z)
	g.stall_confirm_yaw = 0.0
	confirm_pitch_stall(&g, nil)
	testing.expect(t, g.seated_seats[0] >= 0, "first stall pitch assigns Old Gao into seat 0 immediately")
	testing.expect_value(t, g.customers[g.seated_seats[0]].companion_idx, gao_idx)

	// 3. Old Iron-Back Gao Stage 2 triggers the bespoke Story Pour (Xiao-He's chipped cup) with +4 Yi & no commerce.
	g.mode = .Brewing_Counter
	g.brew_phase = .Idle
	g.steep_number = 1
	g.companions[gao_idx].stage = 1
	g.customers[0].active = true
	g.customers[0].state = .Seated
	g.customers[0].companion_idx = gao_idx
	g.customers[0].greeted = false
	g.seated_seats = {0, -1, -1}
	g.active_seat = 0
	g.seated_customer = 0
	testing.expect(t, try_begin_greeting(&g, nil), "Gao Stage 2 greeting begins")
	testing.expect(t, g.is_story_pour, "Gao Stage 2 activates Story Pour mode")

	// Completing the Story Pour via [1] awards +4 Yi and leaves copper untouched (no coin haggling!).
	yi_before := g.merchant.yi
	copper_before := g.merchant.copper
	g.brew_phase = .Ready_To_Price
	g.poured_tea_idx = 0
	handle_brewing_key(&g, nil, ._1)
	testing.expect(t, g.merchant.yi >= yi_before + 4, "Story Pour awards +4 Yi")
	testing.expect_value(t, g.merchant.copper, copper_before)
	testing.expect(t, !g.is_story_pour, "Story Pour flag clears after completion")

	// 4. Dev hotkeys [T] and [P] are removed from public gameplay controls.
	g.mode = .Exploring
	g.time_paused = false
	day_t_before := g.day_time
	handle_key_down(&g, nil, .P)
	handle_key_down(&g, nil, .T)
	testing.expect(t, !g.time_paused, "[P] no longer pauses clock in public demo")
	testing.expect_value(t, g.day_time, day_t_before)

	// 5. Mouse click zones dispatch key actions cleanly.
	g.mode = .Stall_Confirm
	g.ui_click_zones[0] = UI_Click_Zone{x = 100, y = 200, w = 150, h = 40, action = .Key_Press, param = int(sdl.Scancode.ESCAPE)}
	g.ui_click_zone_count = 1
	testing.expect(t, !handle_ui_click_zones(&g, nil, 10, 10), "miss returns false")
	testing.expect(t, handle_ui_click_zones(&g, nil, 150, 220), "hit dispatches ESCAPE")
	testing.expect_value(t, g.mode, Game_Mode.Exploring)
}
