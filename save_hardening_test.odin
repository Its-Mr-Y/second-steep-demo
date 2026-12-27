package tea_merchant

import "core:fmt"
import "core:math"
import "core:os"
import "core:testing"

@(private = "file")
Isolated_Test_Dir :: struct {
	test_dir: string,
	active:   bool,
}

// Creates a unique temporary subdirectory and routes thread-local save I/O exclusively into it.
// Never mutates process CWD and aborts immediately on setup failure so tests NEVER risk touching a real save.json.
@(private = "file")
enter_isolated_save_dir :: proc(t: ^testing.T) -> Isolated_Test_Dir {
	test_dir, tmp_err := os.make_directory_temp("", "second_steep_save_test_*", context.allocator)
	if !testing.expect(t, tmp_err == nil && len(test_dir) > 0, "created unique isolated temp directory") {
		return {}
	}
	save_dir_override = test_dir
	return Isolated_Test_Dir{
		test_dir = test_dir,
		active   = true,
	}
}

@(private = "file")
leave_isolated_save_dir :: proc(d: ^Isolated_Test_Dir) {
	if !d.active {
		return
	}
	// Remove ONLY files created inside this unique isolated temp directory.
	_ = os.remove(fmt.tprintf("%s/%s", d.test_dir, SAVE_FILE_PATH))
	_ = os.remove(fmt.tprintf("%s/%s", d.test_dir, SETTINGS_FILE_PATH))
	_ = os.remove(fmt.tprintf("%s/%s", d.test_dir, SETTINGS_LOCK_PATH))
	save_dir_override = ""
	_ = os.remove(d.test_dir)
	delete(d.test_dir)
	d.active = false
}

@(test)
save_preserves_tax_and_daily_counters_and_hardens_angles :: proc(t: ^testing.T) {
	// 1. lerp_angle never loops forever on huge finite or +Inf angles.
	inf32 := transmute(f32)u32(0x7F80_0000)
	nan32 := transmute(f32)u32(0x7FC0_0000)
	a := lerp_angle(1e20, 0.5, 0.5)
	testing.expect(t, !math.is_nan(a) && !math.is_inf(a), "lerp_angle terminates on huge finite float")
	testing.expect_value(t, lerp_angle(inf32, 0.0, 0.5), f32(0.0))

	// 2. sanitize_user_settings rejects NaN audio_volume and mouse_sens.
	s := sanitize_user_settings(User_Settings{audio_volume = nan32, mouse_sens = nan32})
	testing.expect(t, !math.is_nan(s.audio_volume) && s.audio_volume == 0.85, "NaN audio_volume sanitized")
	testing.expect(t, !math.is_nan(s.mouse_sens) && s.mouse_sens == 1.0, "NaN mouse_sens sanitized")

	// 3. Round-trip tax clerk daily flags and daily service counters inside an isolated temp subdir.
	iso := enter_isolated_save_dir(t)
	if !iso.active {
		return
	}
	defer leave_isolated_save_dir(&iso)

	g: Game_State
	init_game_state(&g)
	defer destroy_game_data(&g)

	g.tax_clerk.bribed_today = true
	g.tax_clerk.confronted_today = true
	g.merchant.served_today = 4
	g.merchant.free_today = 1
	g.merchant.gouged_today = 2
	g.merchant.earned_today = 27
	g.merchant.yaw = 1e12
	testing.expect(t, save_game(&g), "save_game succeeded atomically")

	g.tax_clerk = {}
	g.merchant.served_today = 0
	g.merchant.free_today = 0
	g.merchant.gouged_today = 0
	g.merchant.earned_today = 0
	testing.expect(t, load_saved_game(&g), "load_saved_game succeeded")
	testing.expect(t, g.tax_clerk.bribed_today && g.tax_clerk.confronted_today, "tax clerk daily flags preserved")
	testing.expect_value(t, g.merchant.served_today, 4)
	testing.expect_value(t, g.merchant.free_today, 1)
	testing.expect_value(t, g.merchant.gouged_today, 2)
	testing.expect_value(t, g.merchant.earned_today, 27)
	testing.expect(t, math.abs(g.merchant.yaw) <= math.PI + 1e-4, "merchant_yaw wrapped cleanly")
}

@(test)
save_round_trips_phase1_story_and_migrates_legacy_saves :: proc(t: ^testing.T) {
	iso := enter_isolated_save_dir(t)
	if !iso.active {
		return
	}
	defer leave_isolated_save_dir(&iso)

	g: Game_State
	init_game_state(&g)
	defer destroy_game_data(&g)

	// 1. Phase I save/load round-trip: companions, analects_notes_unlocked, teas_tasted, lin_cheng_mercy.
	g.companions[int(Companion_ID.Xu_Wenyuan)] = Companion_Memory{
		met             = true,
		warmth          = 6,
		cups_served     = 3,
		second_steeps   = 2,
		free_cups_given = 1,
		times_gouged    = 0,
		last_tea_idx    = 1,
		stage           = 2,
		keepsake_gifted = true,
		fate            = 1,
	}
	g.companions[int(Companion_ID.Lin_Cheng)] = Companion_Memory{
		met             = true,
		warmth          = -2,
		cups_served     = 2,
		second_steeps   = 0,
		free_cups_given = 0,
		times_gouged    = 2,
		last_tea_idx    = 0,
		stage           = 1,
		keepsake_gifted = false,
		fate            = 2,
	}
	g.analects_notes_unlocked = {}
	g.analects_notes_unlocked[0] = true
	g.analects_notes_unlocked[2] = true
	g.analects_notes_unlocked[13] = true
	g.analects_notes_unlocked[15] = true
	g.teas_tasted = {}
	g.teas_tasted[0] = true
	g.teas_tasted[1] = true
	g.teas_tasted[6] = true
	g.lin_cheng_mercy = true

	testing.expect(t, save_game(&g), "Phase I save_game succeeded")

	// Clear in-memory Phase I fields before loading back.
	g.companions = {}
	for i in 0 ..< NUM_COMPANIONS {
		g.companions[i].last_tea_idx = -1
	}
	g.analects_notes_unlocked = {}
	g.teas_tasted = {}
	g.lin_cheng_mercy = false

	testing.expect(t, load_saved_game(&g), "Phase I load_saved_game succeeded")
	xu := g.companions[int(Companion_ID.Xu_Wenyuan)]
	testing.expect(t, xu.met && xu.keepsake_gifted, "Xu Wenyuan met & keepsake persisted")
	testing.expect_value(t, xu.warmth, 6)
	testing.expect_value(t, xu.cups_served, 3)
	testing.expect_value(t, xu.second_steeps, 2)
	testing.expect_value(t, xu.free_cups_given, 1)
	testing.expect_value(t, xu.last_tea_idx, 1)
	testing.expect_value(t, xu.stage, 2)
	testing.expect_value(t, xu.fate, 1)

	lin := g.companions[int(Companion_ID.Lin_Cheng)]
	testing.expect(t, lin.met && !lin.keepsake_gifted, "Lin Cheng state persisted")
	testing.expect_value(t, lin.warmth, -2)
	testing.expect_value(t, lin.times_gouged, 2)
	testing.expect_value(t, lin.stage, 1)
	testing.expect_value(t, lin.fate, 2)
	testing.expect_value(t, g.companions[int(Companion_ID.Gao_Tieshan)].last_tea_idx, -1)

	testing.expect(t, g.analects_notes_unlocked[0] && g.analects_notes_unlocked[2] && g.analects_notes_unlocked[13] && g.analects_notes_unlocked[15], "analects_notes_unlocked persisted")
	testing.expect(t, g.teas_tasted[0] && g.teas_tasted[1] && g.teas_tasted[6], "teas_tasted persisted")
	testing.expect(t, g.lin_cheng_mercy, "lin_cheng_mercy persisted")

	// 2. Pre-Phase-I legacy save loads cleanly, backfills teas/notes + Snow-Gate, and recovers endings.
	legacy_json := `{
		"version": 1,
		"day_number": 5,
		"day_time": 0.25,
		"weather": 1,
		"merchant_pos": [1.0, 2.0, 14.0],
		"merchant_yaw": 0.5,
		"copper": 42,
		"water_cups": 6,
		"max_water_cups": 12,
		"fatigue": 0.2,
		"yi": 18,
		"li": 10,
		"tea_stock": [4, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"selected_tea": 3,
		"secrets_found": 2,
		"discovered_secrets": [false, false, false, true, false, false, true, false],
		"first_cup": { "recorded": true, "archetype_idx": 2, "tea_idx": 1, "choice": 0 },
		"settings": {
			"shader_style": 0,
			"audio_volume": 0.85,
			"mouse_sens": 1.0,
			"fullscreen": false,
			"invert_y": false,
			"unlocked_endings": [false, false, false, true, false]
		}
	}`
	save_path := fmt.tprintf("%s/%s", iso.test_dir, SAVE_FILE_PATH)
	settings_path := fmt.tprintf("%s/%s", iso.test_dir, SETTINGS_FILE_PATH)
	testing.expect(t, os.write_entire_file(save_path, transmute([]u8)legacy_json) == nil, "wrote legacy save.json")
	_ = os.remove(settings_path)
	g.settings = default_user_settings()

	testing.expect(t, load_saved_game(&g), "legacy pre-Phase-I save loaded cleanly")
	testing.expect(t, !g.lin_cheng_mercy, "legacy save defaults lin_cheng_mercy to false")
	testing.expect(t, !g.companions[0].met && g.companions[0].last_tea_idx == -1, "legacy save defaults companions cleanly")
	// road_brick (stock), green (first_cup), jasmine (inn_notice secret), sheng_puer (stock + bridge_cache secret)
	testing.expect(t, g.teas_tasted[0], "legacy stock road_brick marked tasted")
	testing.expect(t, g.teas_tasted[1], "legacy first_cup green tea marked tasted")
	testing.expect(t, g.teas_tasted[2], "legacy secret reward jasmine marked tasted")
	testing.expect(t, g.teas_tasted[3], "legacy stock/secret sheng_puer marked tasted")
	testing.expect(t, !g.teas_tasted[10], "unearned ancient_tree stays untasted")
	testing.expect(t, g.analects_notes_unlocked[1] && g.analects_notes_unlocked[2] && g.analects_notes_unlocked[3] && g.analects_notes_unlocked[4], "legacy tea margin notes unlocked")
	testing.expect(t, g.analects_notes_unlocked[15], "legacy secrets_found >= 2 unlocks note_snow_gate")
	testing.expect(t, g.settings.unlocked_endings[3], "legacy ending unlock recovered from save.json")

	// 3. Stale settings write merges existing unlocked_endings on disk instead of erasing them.
	g2: Game_State
	g2.settings = default_user_settings()
	g2.settings.audio_volume = 0.55
	g2.settings.unlocked_endings[0] = true
	testing.expect(t, save_settings_only(&g2), "stale instance save_settings_only succeeded")
	testing.expect(t, g2.settings.unlocked_endings[0] && g2.settings.unlocked_endings[3], "in-memory settings merged disk endings")

	g3: Game_State
	load_settings_only(&g3)
	testing.expect(t, g3.settings.unlocked_endings[0] && g3.settings.unlocked_endings[3], "persisted settings kept both endings")
	testing.expect(t, math.abs(g3.settings.audio_volume - 0.55) < 1e-4, "persisted preference change kept")
}

@(test)
fallback_data_tables_preserve_canonical_indices :: proc(t: ^testing.T) {
	empty_dir, err := os.make_directory_temp("", "second_steep_fallback_test_*", context.allocator)
	if !testing.expect(t, err == nil && len(empty_dir) > 0, "created empty temp dir for fallback test") {
		return
	}
	data_dir_override = empty_dir
	defer {
		data_dir_override = ""
		_ = os.remove(empty_dir)
		delete(empty_dir)
	}

	// Empty temp dir has no data/*.json, forcing every fallback table in data_loader.odin.
	g: Game_State
	load_game_data(&g)
	defer destroy_game_data(&g)

	testing.expect_value(t, len(g.teas), 11)
	if len(g.teas) == 11 {
		testing.expect_value(t, g.teas[0].id, "road_brick")
		testing.expect_value(t, g.teas[1].id, "green")
		testing.expect_value(t, g.teas[2].id, "jasmine")
		testing.expect_value(t, g.teas[3].id, "sheng_puer")
		testing.expect_value(t, g.teas[10].id, "ancient_tree")
	}

	testing.expect_value(t, len(g.secrets), 8)
	if len(g.secrets) == 8 {
		testing.expect_value(t, g.secrets[0].id, "imperial_edict")
		testing.expect_value(t, g.secrets[3].id, "bridge_cache")
		testing.expect_value(t, g.secrets[6].id, "inn_notice")
		testing.expect_value(t, g.secrets[7].id, "northern_pass_gate")
	}

	testing.expect_value(t, len(g.endings), 6)
	if len(g.endings) == 6 {
		testing.expect_value(t, g.endings[0].id, "opening_dilemma")
		testing.expect_value(t, g.endings[1].id, "early_wine")
		testing.expect_value(t, g.endings[2].id, "righteous_peddler")
		testing.expect_value(t, g.endings[3].id, "velvet_merchant")
		testing.expect_value(t, g.endings[4].id, "confucian_merchant")
		testing.expect_value(t, g.endings[5].id, "unlicensed_ghost")
	}

	testing.expect_value(t, len(g.annotated_analects), 16)
	if len(g.annotated_analects) == 16 {
		testing.expect_value(t, g.annotated_analects[0].id, "departure_qionglai")
		testing.expect_value(t, g.annotated_analects[1].id, "tea_road_brick")
		testing.expect_value(t, g.annotated_analects[2].id, "tea_green")
		testing.expect_value(t, g.annotated_analects[15].id, "note_snow_gate")
	}

	testing.expect_value(t, len(g.archetypes), 29)
	if len(g.archetypes) == 29 {
		testing.expect_value(t, g.archetypes[0].archetype, "Ya'an Brick Porter")
		testing.expect_value(t, g.archetypes[24].archetype, "Mountain Herbalist Widow")
		testing.expect_value(t, g.archetypes[28].archetype, "Tea-Cake Baker Daughter")
	}

	testing.expect(t, len(g.events) >= 1, "fallback events populated")
	if len(g.events) >= 1 {
		testing.expect_value(t, g.events[0].opt_a_tea_id, "")
		testing.expect_value(t, g.events[0].opt_a_tea_cups, 0)
		testing.expect_value(t, g.events[0].opt_b_tea_id, "")
		testing.expect_value(t, g.events[0].opt_b_tea_cups, 0)
	}
}
