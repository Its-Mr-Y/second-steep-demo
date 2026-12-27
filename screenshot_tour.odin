package tea_merchant

import "core:fmt"
import "core:math"
import "core:os"

// Deterministic 18-shot visual verification tour (--capture-dir <dir>)
// Captures iconic daylight, unobstructed bridge/waterwheel/waterfall, 1st-person brewing,
// golden-hour overlook, lantern-lit night rain, misty Northern Pass, clear river/sampan/caustics,
// F2 Selective-Color Sumi-e dusk, F3 Qing Woodblock morning, 4 unobstructed close-up QA shots,
// 14 Hero Tea-Stained Papyrus Conversation Scroll (Named Companion Xu Wenyuan),
// 15 flattened Tea Horse Road & Stone Bridge vista,
// 16 tight 3/4 portrait of Lao Gu beside Old Iron-Back Gao in warm morning light,
// 17 live 4-tab open-book Xuan-paper Travel Journal (Xiao-He's Analects), and
// 18 1st-person dusk Brewing Counter with all 3 Act I Keepsakes, heirlooms & Old Iron-Back Gao.
run_visual_capture_tour :: proc(r: ^Renderer, g: ^Game_State, out_dir: string) {
	if err := os.make_directory_all(out_dir); err != nil && err != .Exist {
		fmt.eprintln("run_visual_capture_tour: failed to create output directory", out_dir, ":", err)
		return
	}

	Shot :: struct {
		name:             string,
		day_time:         f32,
		weather:          Weather_Kind,
		wetness:          f32,
		style:            Shader_Style,
		cam_pos:          Vec3,
		cam_tgt:          Vec3,
		m_pos:            Vec3,
		m_yaw:            f32,
		brewing:          bool,
		dialogue_hold:    bool,
		laogu_gao_duo:    bool,
		journal_analects: bool,
		keepsake_counter: bool,
		encounter_runner: bool,
		encounter_talk:   bool,
		female_herbalist: bool,
		stall_confirm:    bool,
		title_demo:       bool,
		story_pour_gao:   bool,
		shop_demo:        bool,
		demo_ending:      bool,
	}

	vy_v := terrain_height(-1.5, 31.0)
	vy_b := terrain_height(4.0, 9.0)
	vy_o := terrain_height(OVERLOOK_POS.x, OVERLOOK_POS.z)
	vy_p := terrain_height(NORTHERN_PASS_POS.x, -30.0)
	vy_s := terrain_height(SPRING_POS.x, SPRING_POS.z)
	vy_laogu := terrain_height(2.45, 33.50)
	vy_gao := terrain_height(3.72, 33.65)

	// Eye-level approach along the newly flattened Tea Horse Road straight onto the Arched Stone Bridge
	b_cx, b_rz, _ := bridge_frame()
	road_cam_z: f32 = -2.2
	road_cam_x := road_center_x(road_cam_z)
	road_cam_y := terrain_height(road_cam_x, road_cam_z)
	road_m_z: f32 = 2.0
	road_m_x := road_center_x(road_m_z) - 0.55
	road_m_y := terrain_height(road_m_x, road_m_z)
	bridge_y := terrain_height(b_cx, b_rz)
	road_m_yaw := math.atan2(b_cx - road_m_x, b_rz - road_m_z)

	shots := [26]Shot{
		{
			name     = "01_village_morning.png",
			day_time = 0.22,
			weather  = .Clear,
			wetness  = 0.0,
			style    = .Shan_Shui,
			cam_pos  = {-4.5, vy_v + 4.8, 42.5},
			cam_tgt  = {1.2, vy_v + 2.1, 27.0},
			m_pos    = {-1.5, vy_v, 31.0},
			m_yaw    = 0.35,
			brewing  = false,
		},
		{
			// Open air over southeastern bridge/river approach (6.07m clear of PINE_POSITIONS[5] at {9.5,15.5}):
			// unobstructed vista of Arched Stone Bridge (right), spinning Millhouse Waterwheel (center),
			// translucent jade River, and 3-tier Western Cliff Waterfall (left).
			name     = "02_bridge_waterfall.png",
			day_time = 0.34,
			weather  = .Clear,
			wetness  = 0.0,
			style    = .Shan_Shui,
			cam_pos  = {4.4, 5.5, 18.8},
			cam_tgt  = {-2.6, 1.8, 6.6},
			m_pos    = {4.0, vy_b, 9.0},
			m_yaw    = -1.6,
			brewing  = false,
		},
		{
			name     = "03_brewing_counter.png",
			day_time = 0.44,
			weather  = .Clear,
			wetness  = 0.0,
			style    = .Shan_Shui,
			cam_pos  = {0, 0, 0},
			cam_tgt  = {0, 0, 0},
			m_pos    = {-0.5, terrain_height(-0.5, -4.5), -4.5},
			m_yaw    = 0.0,
			brewing  = true,
		},
		{
			name     = "04_overlook_golden.png",
			day_time = 0.55,
			weather  = .Clear,
			wetness  = 0.0,
			style    = .Shan_Shui,
			cam_pos  = {OVERLOOK_POS.x + 1.8, vy_o + 3.2, OVERLOOK_POS.z - 2.4},
			cam_tgt  = {-7.5, 1.8, 4.0},
			m_pos    = {OVERLOOK_POS.x - 1.2, vy_o, OVERLOOK_POS.z + 0.5},
			m_yaw    = -2.4,
			brewing  = false,
		},
		{
			name     = "05_village_night_rain.png",
			day_time = 0.78,
			weather  = .Rainy,
			wetness  = 0.85,
			style    = .Shan_Shui,
			cam_pos  = {-3.8, vy_v + 4.4, 39.0},
			cam_tgt  = {2.5, vy_v + 2.2, 24.5},
			m_pos    = {0.2, vy_v, 28.5},
			m_yaw    = 0.4,
			brewing  = false,
		},
		{
			name     = "06_northern_pass_mist.png",
			day_time = 0.14,
			weather  = .Misty,
			wetness  = 0.25,
			style    = .Shan_Shui,
			cam_pos  = {NORTHERN_PASS_POS.x + 2.2, vy_p + 3.8, -24.5},
			cam_tgt  = {NORTHERN_PASS_POS.x - 0.5, vy_p + 2.4, -40.5},
			m_pos    = {NORTHERN_PASS_POS.x + 0.6, vy_p, -30.0},
			m_yaw    = math.PI,
			brewing  = false,
		},
		{
			// Low open eastern river-bank hero shot (5.19m clear of bamboo at {10.2,12.4}, which frames far-left edge):
			// showcases translucent jade water, submerged Voronoi caustics, shoreline foam, moored Sampan #1,
			// articulated stone bridge arch, and painted pine/maple/bamboo framing the outer margins.
			name     = "07_river_pines_detail.png",
			day_time = 0.28,
			weather  = .Clear,
			wetness  = 0.0,
			style    = .Shan_Shui,
			cam_pos  = {14.8, 2.40, 10.0},
			cam_tgt  = {5.0, 0.65, 7.2},
			m_pos    = {5.2, terrain_height(5.2, 13.2), 13.2},
			m_yaw    = -1.2,
			brewing  = false,
		},
		{
			// F2 Selective-Color Sumi-e: Village Square & Paifang at Dusk
			name     = "08_style_sumie.png",
			day_time = 0.56,
			weather  = .Clear,
			wetness  = 0.0,
			style    = .Sumi_E,
			cam_pos  = {-4.5, vy_v + 4.8, 42.5},
			cam_tgt  = {1.2, vy_v + 2.1, 27.0},
			m_pos    = {-1.5, vy_v, 31.0},
			m_yaw    = 0.35,
			brewing  = false,
		},
		{
			// F3 Qing Woodblock Print: Village Square & Tea Horse Road Morning
			name     = "09_style_woodblock.png",
			day_time = 0.24,
			weather  = .Clear,
			wetness  = 0.0,
			style    = .Woodblock,
			cam_pos  = {-4.5, vy_v + 4.8, 42.5},
			cam_tgt  = {1.2, vy_v + 2.1, 27.0},
			m_pos    = {-1.5, vy_v, 31.0},
			m_yaw    = 0.35,
			brewing  = false,
		},
		{
			// Close-up: Mountain Spring basin, bamboo aqueduct chute, water stream & rock seating
			name     = "10_closeup_spring.png",
			day_time = 0.28,
			weather  = .Clear,
			wetness  = 0.0,
			style    = .Shan_Shui,
			cam_pos  = {SPRING_POS.x + 2.8, vy_s + 2.1, SPRING_POS.z + 2.6},
			cam_tgt  = {SPRING_POS.x - 0.6, vy_s + 0.75, SPRING_POS.z - 0.1},
			m_pos    = {SPRING_POS.x + 1.8, terrain_height(SPRING_POS.x + 1.8, SPRING_POS.z - 1.5), SPRING_POS.z - 1.5},
			m_yaw    = -1.2,
			brewing  = false,
		},
		{
			// Close-up: Merchant front/3-quarter view + nearby walking traveler in Village Square
			name     = "11_closeup_characters.png",
			day_time = 0.26,
			weather  = .Clear,
			wetness  = 0.0,
			style    = .Shan_Shui,
			cam_pos  = {-1.0, vy_v + 1.48, 33.6},
			cam_tgt  = {-1.5, vy_v + 0.96, 30.2},
			m_pos    = {-0.8, vy_v, 31.0},
			m_yaw    = 0.28,
			brewing  = false,
		},
		{
			// Close-up: Open Village Square eye-level looking slightly upward into Inn Autumn Maple & Huangshan Pine 3D canopies
			name     = "12_closeup_trees.png",
			day_time = 0.28,
			weather  = .Clear,
			wetness  = 0.0,
			style    = .Shan_Shui,
			cam_pos  = {2.4, vy_v + 1.60, 30.2},
			cam_tgt  = {7.4, vy_v + 3.60, 35.2},
			m_pos    = {-4.0, vy_v, 33.0},
			m_yaw    = 0.2,
			brewing  = false,
		},
		{
			// Close-up: Elevated open air west of bridge overlooking waterfall pool, mossy cliff ledges, spinning waterwheel & river shore
			name     = "13_closeup_water_falls.png",
			day_time = 0.30,
			weather  = .Clear,
			wetness  = 0.0,
			style    = .Shan_Shui,
			cam_pos  = {0.4, 3.8, 11.0},
			cam_tgt  = {-10.8, 1.4, 5.9},
			m_pos    = {4.0, vy_b, 9.0},
			m_yaw    = -1.5,
			brewing  = false,
		},
		{
			// Hero Tea-Stained Papyrus Conversation Scroll in 1st-person .Dialogue_Hold with Named Companion Xu Wenyuan
			name          = "14_dialogue_papyrus_scroll.png",
			day_time      = 0.44,
			weather       = .Clear,
			wetness       = 0.0,
			style         = .Shan_Shui,
			cam_pos       = {0, 0, 0},
			cam_tgt       = {0, 0, 0},
			m_pos         = {-0.5, terrain_height(-0.5, -4.5), -4.5},
			m_yaw         = 0.0,
			brewing       = true,
			dialogue_hold = true,
		},
		{
			// Eye-level walkability vista looking straight down the newly flattened Tea Horse Road onto the smooth Arched Stone Bridge approach
			name     = "15_flat_road_bridge.png",
			day_time = 0.28,
			weather  = .Clear,
			wetness  = 0.0,
			style    = .Shan_Shui,
			cam_pos  = {road_cam_x, road_cam_y + 1.85, road_cam_z},
			cam_tgt  = {b_cx, bridge_y + 0.35, b_rz},
			m_pos    = {road_m_x, road_m_y, road_m_z},
			m_yaw    = road_m_yaw,
			brewing  = false,
		},
		{
			// Tight 3/4 portrait of Lao Gu (silver-streaked beard, woven douli, bamboo brush-tube, cloth-wrapped cup
			// & slatted wicker baskets) standing beside Old Iron-Back Gao (companion_idx = 2) in open Village Square
			name          = "16_closeup_laogu_and_gao.png",
			day_time      = 0.17,
			weather       = .Clear,
			wetness       = 0.0,
			style         = .Shan_Shui,
			cam_pos       = {3.45, vy_laogu + 1.32, 30.95},
			cam_tgt       = {3.05, vy_laogu + 1.02, 33.55},
			m_pos         = {2.45, vy_laogu, 33.50},
			m_yaw         = 2.65,
			laogu_gao_duo = true,
		},
		{
			// Live 4-tab open-book Xuan-paper Travel Journal (Tab 0: Xiao-He's Analects) with Road Brick & Green Tea unlocked
			name             = "17_journal_xiaohe_analects.png",
			day_time         = 0.24,
			weather          = .Clear,
			wetness          = 0.0,
			style            = .Shan_Shui,
			cam_pos          = {-4.5, vy_v + 4.8, 42.5},
			cam_tgt          = {1.2, vy_v + 2.1, 27.0},
			m_pos            = {-1.5, vy_v, 31.0},
			m_yaw            = 0.35,
			journal_analects = true,
		},
		{
			// 1st-person Brewing Counter (.Idle / gentle dusk light) with all 3 Act I Keepsakes gifted, Xiao-He's cup + paper crane,
			// arare hobnail iron kettle, sculpted 1st-person hands, and Old Iron-Back Gao seated across the steaming counter
			name             = "18_counter_heirlooms_keepsakes.png",
			day_time         = 0.54,
			weather          = .Clear,
			wetness          = 0.0,
			style            = .Shan_Shui,
			cam_pos          = {0, 0, 0},
			cam_tgt          = {0, 0, 0},
			m_pos            = {-0.5, terrain_height(-0.5, -4.5), -4.5},
			m_yaw            = 0.0,
			brewing          = true,
			keepsake_counter = true,
		},
		{
			// Tangible roadside encounter traveler sprinting up the Tea Horse Road with floating Chinese Quest seal ('務')
			name             = "19_encounter_runner_quest.png",
			day_time         = 0.24,
			weather          = .Clear,
			wetness          = 0.0,
			style            = .Shan_Shui,
			cam_pos          = {road_center_x(-7.5) + 1.8, terrain_height(road_center_x(-7.5), -7.5) + 2.15, -12.8},
			cam_tgt          = {road_center_x(-4.2), terrain_height(road_center_x(-4.2), -4.2) + 1.35, -4.2},
			m_pos            = {road_center_x(-7.5), terrain_height(road_center_x(-7.5), -7.5), -7.5},
			m_yaw            = 0.0,
			encounter_runner = true,
		},
		{
			// Cinematic face-to-face Roadside Encounter conversation two-shot + lower-anchored Tea-Stained Papyrus Scroll ([1]/[2])
			name           = "20_encounter_dialogue_twoshot.png",
			day_time       = 0.28,
			weather        = .Clear,
			wetness        = 0.0,
			style          = .Shan_Shui,
			cam_pos        = {0, 0, 0},
			cam_tgt        = {0, 0, 0},
			m_pos          = {road_center_x(-6.0), terrain_height(road_center_x(-6.0), -6.0), -6.0},
			m_yaw          = 0.0,
			encounter_talk = true,
		},
		{
			// 1st-person Counter serving the Mountain Herbalist Widow (clean feminine sculpt, jade hairpin, zero beard!)
			// + Restored Kettle Temp & Water Jug (~cups) Handscroll + Push-Your-Luck 2nd Steep tight gold/bitter bar!
			name             = "21_female_herbalist_counter.png",
			day_time         = 0.34,
			weather          = .Clear,
			wetness          = 0.0,
			style            = .Shan_Shui,
			cam_pos          = {0, 0, 0},
			cam_tgt          = {0, 0, 0},
			m_pos            = {-0.5, terrain_height(-0.5, -4.5), -4.5},
			m_yaw            = 0.0,
			brewing          = true,
			female_herbalist = true,
		},
		{
			// Live 3D Tea Stall placement confirmation preview facing FORWARD + single-key Confirm Scroll ([E] / [ESC])
			name          = "22_stall_confirm_preview.png",
			day_time      = 0.46,
			weather       = .Clear,
			wetness       = 0.0,
			style         = .Shan_Shui,
			cam_pos       = {OVERLOOK_POS.x + 2.2, vy_o + 2.75, OVERLOOK_POS.z + 3.4},
			cam_tgt       = {OVERLOOK_POS.x - 0.8, vy_o + 0.95, OVERLOOK_POS.z - 1.2},
			m_pos         = {OVERLOOK_POS.x + 0.2, vy_o, OVERLOOK_POS.z + 1.2},
			m_yaw         = -2.4,
			stall_confirm = true,
		},
		{
			// Public Act I Demo Title Screen with cinnabar ACT I DEMO stamp & clickable art-style pills
			name       = "23_title_act1_demo.png",
			day_time   = 0.22,
			weather    = .Clear,
			wetness    = 0.0,
			style      = .Shan_Shui,
			cam_pos    = {0, 0, 0},
			cam_tgt    = {0, 0, 0},
			m_pos      = {-1.5, vy_v, 31.0},
			m_yaw      = 0.35,
			title_demo = true,
		},
		{
			// Signature Act I Story Pour: Old Iron-Back Gao recognizing Xiao-He's chipped clay cup + single quiet choice scroll
			name           = "24_story_pour_little_crane.png",
			day_time       = 0.54,
			weather        = .Clear,
			wetness        = 0.0,
			style          = .Shan_Shui,
			cam_pos        = {0, 0, 0},
			cam_tgt        = {0, 0, 0},
			m_pos          = {-0.5, terrain_height(-0.5, -4.5), -4.5},
			m_yaw          = 0.0,
			brewing        = true,
			story_pour_gao = true,
		},
		{
			// Focused Act I Village Tea Supplier menu with 5 Act I teas + Act II+ "NORTH OF PASS (FULL GAME)" teasers
			name      = "25_shop_demo_gating.png",
			day_time  = 0.28,
			weather   = .Clear,
			wetness   = 0.0,
			style     = .Shan_Shui,
			cam_pos   = {-4.5, vy_v + 4.8, 42.5},
			cam_tgt   = {1.2, vy_v + 2.1, 27.0},
			m_pos     = {-1.5, vy_v, 31.0},
			m_yaw     = 0.35,
			shop_demo = true,
		},
		{
			// Shareable Act I Demo Complete summary card with Journey Ledger, Keepsakes & Act II-V North of the Pass teaser
			name        = "26_demo_ending_shareable.png",
			day_time    = 0.14,
			weather     = .Misty,
			wetness     = 0.20,
			style       = .Shan_Shui,
			cam_pos     = {NORTHERN_PASS_POS.x + 2.2, vy_p + 3.8, -24.5},
			cam_tgt     = {NORTHERN_PASS_POS.x - 0.5, vy_p + 2.4, -40.5},
			m_pos       = {NORTHERN_PASS_POS.x + 0.6, vy_p, -30.0},
			m_yaw       = math.PI,
			demo_ending = true,
		},
	}

	orig_style := g.shader_style
	orig_mode := g.mode
	orig_merchant := g.merchant
	orig_day_number := g.day_number
	orig_day_time := g.day_time
	orig_weather := g.weather
	orig_wetness := g.rain_wetness
	orig_elapsed := g.elapsed_time
	orig_time_paused := g.time_paused
	orig_cam_pos := g.cam_pos
	orig_cam_target := g.cam_target
	orig_merchant_moving := g.merchant_moving
	orig_walk_cycle := g.walk_cycle
	orig_total_cups := g.total_cups_brewed
	orig_customers := g.customers
	orig_tax_clerk := g.tax_clerk
	orig_seats := g.seated_seats
	orig_active_seat := g.active_seat
	orig_seated_cust := g.seated_customer
	orig_brew_phase := g.brew_phase
	orig_brew_progress := g.brew_progress
	orig_pour_tilt := g.pour_tilt
	orig_cup_fill := g.cup_fill
	orig_steam_bloom := g.steam_bloom
	orig_steep_number := g.steep_number
	orig_poured_tea_idx := g.poured_tea_idx
	orig_companions := g.companions
	orig_journal_tab := g.journal_tab
	orig_journal_cursor := g.journal_cursor
	orig_analects_notes := g.analects_notes_unlocked
	orig_teas_tasted := g.teas_tasted
	orig_sub_buf := g.subtitle_buf
	orig_sub_len := g.subtitle_len
	orig_spk_buf := g.speaker_buf
	orig_spk_len := g.speaker_len
	orig_sub_timer := g.subtitle_timer
	orig_lock := g.dialogue_lock_timer
	orig_rumor_buf := g.dialogue_rumor_buf
	orig_rumor_len := g.dialogue_rumor_len
	orig_payout_buf := g.dialogue_payout_buf
	orig_payout_len := g.dialogue_payout_len
	orig_runner := g.encounter_runner
	orig_event_idx := g.active_event_idx
	orig_event_stage := g.event_dialogue_stage
	orig_event_out_active := g.event_outcome_active
	orig_second_bitter := g.second_steep_bitter
	orig_story_pour := g.is_story_pour
	orig_stall_cpos := g.stall_confirm_pos
	orig_stall_cyaw := g.stall_confirm_yaw
	defer {
		g.shader_style = orig_style
		g.mode = orig_mode
		g.merchant = orig_merchant
		g.day_number = orig_day_number
		g.day_time = orig_day_time
		g.weather = orig_weather
		g.rain_wetness = orig_wetness
		g.elapsed_time = orig_elapsed
		g.time_paused = orig_time_paused
		g.cam_pos = orig_cam_pos
		g.cam_target = orig_cam_target
		g.merchant_moving = orig_merchant_moving
		g.walk_cycle = orig_walk_cycle
		g.total_cups_brewed = orig_total_cups
		g.customers = orig_customers
		g.tax_clerk = orig_tax_clerk
		g.seated_seats = orig_seats
		g.active_seat = orig_active_seat
		g.seated_customer = orig_seated_cust
		g.brew_phase = orig_brew_phase
		g.brew_progress = orig_brew_progress
		g.pour_tilt = orig_pour_tilt
		g.cup_fill = orig_cup_fill
		g.steam_bloom = orig_steam_bloom
		g.steep_number = orig_steep_number
		g.poured_tea_idx = orig_poured_tea_idx
		g.companions = orig_companions
		g.journal_tab = orig_journal_tab
		g.journal_cursor = orig_journal_cursor
		g.analects_notes_unlocked = orig_analects_notes
		g.teas_tasted = orig_teas_tasted
		g.subtitle_buf = orig_sub_buf
		g.subtitle_len = orig_sub_len
		g.subtitle = (orig_sub_len > 0) ? string(g.subtitle_buf[:orig_sub_len]) : ""
		g.speaker_buf = orig_spk_buf
		g.speaker_len = orig_spk_len
		g.subtitle_speaker = (orig_spk_len > 0) ? string(g.speaker_buf[:orig_spk_len]) : ""
		g.subtitle_timer = orig_sub_timer
		g.dialogue_lock_timer = orig_lock
		g.dialogue_rumor_buf = orig_rumor_buf
		g.dialogue_rumor_len = orig_rumor_len
		g.dialogue_rumor = (orig_rumor_len > 0) ? string(g.dialogue_rumor_buf[:orig_rumor_len]) : ""
		g.dialogue_payout_buf = orig_payout_buf
		g.dialogue_payout_len = orig_payout_len
		g.dialogue_payout = (orig_payout_len > 0) ? string(g.dialogue_payout_buf[:orig_payout_len]) : ""
		g.encounter_runner = orig_runner
		g.active_event_idx = orig_event_idx
		g.event_dialogue_stage = orig_event_stage
		g.event_outcome_active = orig_event_out_active
		g.second_steep_bitter = orig_second_bitter
		g.is_story_pour = orig_story_pour
		g.stall_confirm_pos = orig_stall_cpos
		g.stall_confirm_yaw = orig_stall_cyaw
	}

	g.shader_style = .Shan_Shui
	g.elapsed_time = 4.2
	g.time_paused = true
	failed_shots := 0

	for s in shots {
		// Reset volatile per-shot fields so shots never leak state into one another
		g.shader_style = s.style
		g.day_number = orig_day_number
		g.day_time = s.day_time
		g.weather = s.weather
		g.rain_wetness = s.wetness
		g.merchant = orig_merchant
		g.merchant.pos = s.m_pos
		g.merchant.yaw = s.m_yaw
		g.merchant_moving = false
		g.walk_cycle = 0.0
		g.total_cups_brewed = orig_total_cups
		g.customers = orig_customers
		g.tax_clerk = orig_tax_clerk
		g.companions = orig_companions
		g.journal_tab = orig_journal_tab
		g.journal_cursor = orig_journal_cursor
		g.analects_notes_unlocked = orig_analects_notes
		g.teas_tasted = orig_teas_tasted
		g.subtitle_timer = 0.0
		g.subtitle_len = 0
		g.subtitle = ""
		g.speaker_len = 0
		g.subtitle_speaker = ""
		g.dialogue_rumor_len = 0
		g.dialogue_rumor = ""
		g.dialogue_payout_len = 0
		g.dialogue_payout = ""
		g.dialogue_lock_timer = 0.0
		g.encounter_runner = {}
		g.active_event_idx = -1
		g.event_dialogue_stage = 0
		g.event_outcome_active = false
		g.second_steep_bitter = false
		g.is_story_pour = false

		if s.title_demo {
			g.mode = .Title_Screen
			g.has_saved_game = false
			g.merchant.stall_pitched = false
			g.elapsed_time = 2.0
			update_camera(g, 0.016)
		} else if s.shop_demo {
			g.mode = .Tea_Shop_Menu
			g.merchant.stall_tier = .Handcart
			g.merchant.vessel_tier = .Yixing_Pot
			g.merchant.copper = 42
			g.shop_cursor = 0
			g.cam_pos = s.cam_pos
			g.cam_target = s.cam_tgt
		} else if s.demo_ending {
			g.mode = .Demo_Ending
			g.active_ending = max(find_ending_index_by_id(g, "confucian_merchant"), 0)
			g.day_number = 3
			g.total_cups_brewed = 14
			g.merchant.yi = 12
			g.merchant.li = 9
			g.merchant.copper = 48
			g.secrets_found = 5
			for ci in 0 ..< 3 {
				g.companions[ci].met = true
				g.companions[ci].keepsake_gifted = (ci != 1)
			}
			g.first_cup = First_Cup_Memory{
				recorded               = true,
				archetype_idx          = -1,
				companion_idx_plus_one = int(Companion_ID.Gao_Tieshan) + 1,
				tea_idx                = 0,
				choice                 = 0,
			}
			g.cam_pos = s.cam_pos
			g.cam_target = s.cam_tgt
		} else if s.encounter_runner {
			g.mode = .Exploring
			g.merchant.stall_pitched = false
			g.tax_clerk.active = false
			for ci in 0 ..< len(g.customers) {
				g.customers[ci].active = false
			}
			ev_i := 0
			for e, idx in g.events {
				if e.female {
					ev_i = idx
					break
				}
			}
			spawn_encounter_runner(g, nil, ev_i)
			rx := road_center_x(-4.0)
			g.encounter_runner.pos = {rx, terrain_height(rx, -4.0), -4.0}
			g.encounter_runner.yaw = math.atan2(g.merchant.pos.x - rx, g.merchant.pos.z - (-4.0))
			g.encounter_runner.walk_phase = 1.15
			g.encounter_runner.state = .Running_To_Player
			g.merchant.yaw = math.atan2(rx - g.merchant.pos.x, (-4.0) - g.merchant.pos.z)
			g.cam_pos = s.cam_pos
			g.cam_target = s.cam_tgt
		} else if s.encounter_talk {
			g.merchant.stall_pitched = false
			g.tax_clerk.active = false
			for ci in 0 ..< len(g.customers) {
				g.customers[ci].active = false
			}
			ev_i := 0
			for e, idx in g.events {
				if e.female {
					ev_i = idx
					break
				}
			}
			spawn_encounter_runner(g, nil, ev_i)
			rx := road_center_x(-3.8) + 0.35
			g.encounter_runner.pos = {rx, terrain_height(rx, -3.8), -3.8}
			begin_encounter_dialogue(g, nil)
			g.event_dialogue_stage = 1
			g.dialogue_lock_timer = 0.0
			update_camera(g, 0.016)
		} else if s.stall_confirm {
			g.mode = .Stall_Confirm
			g.merchant.stall_pitched = false
			g.merchant.stall_tier = .Handcart
			g.tax_clerk.active = false
			fwd := Vec3{math.sin(g.merchant.yaw), 0, math.cos(g.merchant.yaw)}
			sp := g.merchant.pos + fwd * 2.1
			sp.y = terrain_height(sp.x, sp.z)
			g.stall_confirm_pos = sp
			g.stall_confirm_yaw = g.merchant.yaw
			g.cam_pos = s.cam_pos
			g.cam_target = s.cam_tgt
		} else if s.journal_analects {
			g.mode = .Travel_Journal
			g.merchant.stall_pitched = false
			g.day_number = 2
			g.merchant.copper = 18
			g.merchant.yi = 7
			g.merchant.li = 2
			g.merchant.water_cups = 5
			g.merchant.max_water_cups = max(g.merchant.max_water_cups, 6)
			g.merchant.fatigue = 0.18
			g.merchant.second_steeps_served = 3
			g.total_cups_brewed = 6
			g.journal_tab = 0
			g.teas_tasted = {}
			g.analects_notes_unlocked = {}
			rb_idx := find_tea_index_by_id(g, "road_brick")
			gr_idx := find_tea_index_by_id(g, "green")
			if rb_idx >= 0 && rb_idx < len(g.teas_tasted) { g.teas_tasted[rb_idx] = true }
			if gr_idx >= 0 && gr_idx < len(g.teas_tasted) { g.teas_tasted[gr_idx] = true }
			for ni in 0 ..< min(3, len(g.analects_notes_unlocked)) {
				g.analects_notes_unlocked[ni] = true
			}
			// Focus cursor on Xiao-He's rich Sichuan Green Leaf margin note (Analects VI.23)
			g.journal_cursor[0] = (len(g.annotated_analects) > 2) ? 2 : max(len(g.annotated_analects) - 1, 0)
			g.seated_seats = {-1, -1, -1}
			g.active_seat = 0
			g.seated_customer = -1
			g.cam_pos = s.cam_pos
			g.cam_target = s.cam_tgt
		} else if s.brewing {
			g.mode = .Brewing_Counter
			g.merchant.stall_tier = .Handcart
			g.merchant.vessel_tier = .Yixing_Pot
			g.merchant.stall_pitched = true
			g.merchant.stall_pos = s.m_pos
			g.merchant.stall_yaw = 0.22
			g.merchant.brazier_heat = 0.78
			update_water_temp(g)
			g.seated_seats = {0, -1, -1}
			g.active_seat = 0

			if s.story_pour_gao {
				g.is_story_pour = true
				g.merchant.brazier_heat = 0.84
				update_water_temp(g)
				g.brew_phase = .Ready_To_Price
				g.brew_progress = 0.92
				g.pour_tilt = 0.0
				g.cup_fill = 0.90
				g.steam_bloom = 0.90
				g.steep_number = 1
				liu_idx := max(find_tea_index_by_id(g, "liu_bao"), 0)
				g.poured_tea_idx = liu_idx
				g.merchant.selected_tea = liu_idx
				gao_idx := int(Companion_ID.Gao_Tieshan)
				g.companions[gao_idx].met = true
				g.companions[gao_idx].stage = 1
				if len(g.customers) > 0 {
					g.customers[0].active = true
					g.customers[0].state = .Seated
					g.customers[0].companion_idx = gao_idx
					g.customers[0].archetype_idx = 0
					g.seated_customer = 0
					sp := g.merchant.stall_pos + rot_y(seat_local_offset(0), g.merchant.stall_yaw)
					g.customers[0].pos = sp
					g.customers[0].yaw = g.merchant.stall_yaw + math.PI
				}
				fwd := Vec3{math.sin(g.merchant.stall_yaw), 0, math.cos(g.merchant.stall_yaw)}
				cy := f32(1.02)
				g.cam_pos = g.merchant.stall_pos - fwd * 0.72 + Vec3{0, cy + 0.48, 0}
				g.cam_target = g.merchant.stall_pos + fwd * 0.68 + Vec3{0, cy + 0.16, 0}
			} else if s.female_herbalist {
				// Specifically seat the Mountain Herbalist Widow to verify feminine face/hairpin sculpt
				// AND showcase Push-Your-Luck 2nd Steep tight gold + BITTER bar + Kettle Temp & Water Jug!
				widow_idx := 0
				for a, ai in g.archetypes {
					if a.archetype == "Mountain Herbalist Widow" {
						widow_idx = ai
						break
					}
				}
				g.merchant.brazier_heat = 0.86
				update_water_temp(g)
				g.merchant.water_cups = 5
				g.merchant.max_water_cups = 7
				g.brew_phase = .Pouring
				g.brew_progress = 0.89
				g.pour_tilt = 0.82
				g.cup_fill = 0.72
				g.steam_bloom = 0.85
				g.steep_number = 2
				g.offered_second_steep = true
				g.poured_tea_idx = clamp(find_tea_index_by_id(g, "green"), 0, max(len(g.teas) - 1, 0))
				g.merchant.selected_tea = g.poured_tea_idx
				if len(g.customers) > 0 {
					g.customers[0].active = true
					g.customers[0].state = .Seated
					g.customers[0].companion_idx = -1
					g.customers[0].archetype_idx = widow_idx
					g.seated_customer = 0
					sp := g.merchant.stall_pos + rot_y(seat_local_offset(0), g.merchant.stall_yaw)
					g.customers[0].pos = sp
					g.customers[0].yaw = g.merchant.stall_yaw + math.PI
				}
				fwd := Vec3{math.sin(g.merchant.stall_yaw), 0, math.cos(g.merchant.stall_yaw)}
				cy := f32(1.02)
				g.cam_pos = g.merchant.stall_pos - fwd * 0.82 + Vec3{0, cy + 0.54, 0}
				g.cam_target = g.merchant.stall_pos + fwd * 0.68 + Vec3{0, cy + 0.22, 0}
			} else if s.keepsake_counter {
				// Showcase all 3 Act I Keepsakes + counter heirlooms + sculpted hands + Old Iron-Back Gao across steam
				for ki in 0 ..< 3 {
					g.companions[ki].met = true
					g.companions[ki].stage = 2
					g.companions[ki].warmth = 8
					g.companions[ki].keepsake_gifted = true
				}
				g.merchant.brazier_heat = 0.85
				update_water_temp(g)
				liu_idx := find_tea_index_by_id(g, "liu_bao")
				if liu_idx < 0 { liu_idx = 0 }
				if liu_idx < len(g.merchant.tea_stock) {
					g.merchant.tea_stock[liu_idx] = max(g.merchant.tea_stock[liu_idx], 4)
				}
				g.merchant.selected_tea = liu_idx
				g.poured_tea_idx = liu_idx
				g.brew_phase = .Idle
				g.brew_progress = 0.0
				g.pour_tilt = 0.0
				g.cup_fill = 0.72
				g.steam_bloom = 0.85
				g.steep_number = 2
				gao_idx := int(Companion_ID.Gao_Tieshan)
				if len(g.customers) > 0 {
					g.customers[0].active = true
					g.customers[0].state = .Seated
					g.customers[0].companion_idx = gao_idx
					g.customers[0].archetype_idx = 0
					g.customers[0].requested_tea = liu_idx
					g.seated_customer = 0
					sp := g.merchant.stall_pos + rot_y(seat_local_offset(0), g.merchant.stall_yaw)
					g.customers[0].pos = sp
					g.customers[0].yaw = g.merchant.stall_yaw + math.PI
				}
				// Elevated 1st-person counter framing so all 3 keepsakes (including Gao's lantern at +0.48, +0.34),
				// Xiao-He's chipped cup + paper crane (clear of Yixing pot), arare iron kettle, sculpted hands & Old Gao sit cleanly inside frame
				fwd := Vec3{math.sin(g.merchant.stall_yaw), 0, math.cos(g.merchant.stall_yaw)}
				cy := f32(1.02)
				g.cam_pos = g.merchant.stall_pos - fwd * 0.88 + Vec3{0, cy + 1.24, 0}
				g.cam_target = g.merchant.stall_pos + fwd * 0.50 + Vec3{0, cy + 0.14, 0}
			} else if s.dialogue_hold {
				// Real Named Companion Xu Wenyuan (companion_idx = 0, met = true, warmth = 6)
				xu_idx := int(Companion_ID.Xu_Wenyuan)
				g.companions[xu_idx].met = true
				g.companions[xu_idx].warmth = 6
				g.companions[xu_idx].stage = 1
				g.companions[xu_idx].cups_served = 2
				g.companions[xu_idx].second_steeps = 1
				g.companions[xu_idx].keepsake_gifted = false
				gr_idx := find_tea_index_by_id(g, "green")
				if gr_idx < 0 { gr_idx = 0 }
				g.brew_phase = .Dialogue_Hold
				g.brew_progress = 0.90
				g.pour_tilt = 0.0
				g.cup_fill = 0.88
				g.steam_bloom = 0.70
				g.steep_number = 2
				g.poured_tea_idx = gr_idx
				if len(g.customers) > 0 {
					g.customers[0].active = true
					g.customers[0].state = .Seated
					g.customers[0].companion_idx = xu_idx
					g.customers[0].archetype_idx = 0
					g.customers[0].requested_tea = gr_idx
					g.seated_customer = 0
					sp := g.merchant.stall_pos + rot_y(seat_local_offset(0), g.merchant.stall_yaw)
					g.customers[0].pos = sp
					g.customers[0].yaw = g.merchant.stall_yaw + math.PI
				}
				speaker := "Xu Wenyuan"
				speech := "First steep bitter as failed ink, second steep soft as spring dew... Tell me true, Uncle Gu -- after your fourth exam, how did you wake up the next morning?"
				rumor := "Muleteers whispering by the stone arch say the pass clerks leave their stamp-box idle once noon mist settles over the bridge."
				if xu_idx < len(g.companions_def) {
					cd := g.companions_def[xu_idx]
					st := clamp(g.companions[xu_idx].stage, 0, len(cd.stages) - 1)
					if len(cd.name) > 0                          { speaker = cd.name }
					if len(cd.stages[st].second_steep_reply) > 0 { speech = cd.stages[st].second_steep_reply }
					if len(cd.stages[st].rumor) > 0              { rumor = cd.stages[st].rumor }
				}
				set_subtitle(g, speaker, speech, 10.0)
				g.dialogue_rumor_len = copy(g.dialogue_rumor_buf[:], rumor)
				g.dialogue_rumor = string(g.dialogue_rumor_buf[:g.dialogue_rumor_len])
				g.dialogue_payout_len = copy(g.dialogue_payout_buf[:], "+7 Copper  |  +3 Yi")
				g.dialogue_payout = string(g.dialogue_payout_buf[:g.dialogue_payout_len])
				fwd := Vec3{math.sin(g.merchant.stall_yaw), 0, math.cos(g.merchant.stall_yaw)}
				cy := f32(1.02)
				g.cam_pos = g.merchant.stall_pos - fwd * 0.82 + Vec3{0, cy + 0.54, 0}
				g.cam_target = g.merchant.stall_pos + fwd * 0.68 + Vec3{0, cy + 0.14, 0}
			} else {
				g.brew_phase = .Pouring
				g.brew_progress = 0.86
				g.pour_tilt = 0.85
				g.cup_fill = 0.65
				g.steam_bloom = 0.85
				g.steep_number = 1
				// Place a seated customer across the counter
				if len(g.customers) > 0 {
					g.customers[0].active = true
					g.customers[0].state = .Seated
					g.customers[0].companion_idx = -1
					g.customers[0].archetype_idx = (len(g.archetypes) > 2) ? 2 : 0
					g.seated_customer = 0
					sp := g.merchant.stall_pos + rot_y(seat_local_offset(0), g.merchant.stall_yaw)
					g.customers[0].pos = sp
					g.customers[0].yaw = g.merchant.stall_yaw + math.PI
				}
				// Match exact 1st-person brewing camera framing
				fwd := Vec3{math.sin(g.merchant.stall_yaw), 0, math.cos(g.merchant.stall_yaw)}
				cy := f32(1.02)
				g.cam_pos = g.merchant.stall_pos - fwd * 0.82 + Vec3{0, cy + 0.54, 0}
				g.cam_target = g.merchant.stall_pos + fwd * 0.68 + Vec3{0, cy + 0.14, 0}
			}
		} else {
			g.mode = .Exploring
			g.brew_phase = .Idle
			g.brew_progress = 0.0
			g.pour_tilt = 0.0
			g.cup_fill = 0.0
			g.steam_bloom = 0.0
			g.steep_number = 1
			g.seated_seats = {-1, -1, -1}
			g.active_seat = 0
			g.seated_customer = -1
			g.merchant.stall_pitched = (s.name == "05_village_night_rain.png")
			if g.merchant.stall_pitched {
				g.merchant.stall_tier = .Mobile_Teahouse
				g.merchant.stall_pos = {2.2, terrain_height(2.2, 26.5), 26.5}
				g.merchant.stall_yaw = -0.55
			}
			if s.laogu_gao_duo {
				// Clear stray road traffic & tax patrol so the 3/4 portrait of Lao Gu + Old Gao is completely unobstructed
				g.tax_clerk.active = false
				for ci in 0 ..< len(g.customers) {
					g.customers[ci].active = false
				}
				g.customers[1].active = true
				g.customers[1].state = .Walking_Road
				g.customers[1].companion_idx = int(Companion_ID.Gao_Tieshan)
				g.customers[1].archetype_idx = 0
				g.customers[1].pos = {3.72, vy_gao, 33.65}
				g.customers[1].yaw = 3.05
				g.customers[1].walk_speed = 0.0
			} else if s.name == "11_closeup_characters.png" {
				// Stage a clearly visible mid-stride walking traveler beside the Merchant for 11_closeup_characters.png
				g.customers[1].active = true
				g.customers[1].state = .Walking_Road
				g.customers[1].companion_idx = -1
				g.customers[1].archetype_idx = (len(g.archetypes) > 1) ? 1 : 0
				g.customers[1].pos = {-2.4, terrain_height(-2.4, 29.6), 29.6}
				g.customers[1].yaw = 0.52
				g.customers[1].walk_speed = 1.80
			}
			g.cam_pos = s.cam_pos
			g.cam_target = s.cam_tgt
		}

		// Render one warmup frame then capture crisp PNG
		renderer_draw_frame(r, g)
		full_path := fmt.tprintf("%s/%s", out_dir, s.name)
		if !renderer_draw_frame(r, g, full_path) {
			fmt.eprintln("Screenshot capture failed:", full_path)
			failed_shots += 1
		}
		free_all(context.temp_allocator)
	}
	if failed_shots > 0 {
		fmt.eprintln("run_visual_capture_tour: completed with", failed_shots, "failed screenshot(s).")
	}
}
