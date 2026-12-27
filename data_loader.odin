package tea_merchant

import "core:encoding/json"
import "core:fmt"
import "core:mem"
import "core:os"

// Loads all JSON data tables into Game_State.
// Safe to call again on run reset: prior data is cleared and arena memory reused.
load_game_data :: proc(g: ^Game_State) {
	if g.data_arena.block_allocator.procedure == nil {
		mem.dynamic_arena_init(&g.data_arena)
	} else {
		mem.dynamic_arena_free_all(&g.data_arena)
	}

	clear(&g.teas)
	clear(&g.analects)
	clear(&g.annotated_analects)
	clear(&g.companions_def)
	clear(&g.maxims)
	clear(&g.archetypes)
	clear(&g.secrets)
	clear(&g.endings)
	clear(&g.events)
	clear(&g.world_props)

	load_teas(g)
	load_analects(g)
	load_annotated_analects(g)
	load_companions(g)
	load_maxims(g)
	load_travelers(g)
	load_secrets(g)
	load_endings(g)
	load_events(g)
	load_world_props(g)
}

// Releases all loaded data arrays, world flags, and the string backing arena.
// Safe to call even if load_game_data was never called or if called more than once.
destroy_game_data :: proc(g: ^Game_State) {
	delete(g.teas)
	g.teas = nil
	delete(g.analects)
	g.analects = nil
	delete(g.annotated_analects)
	g.annotated_analects = nil
	delete(g.companions_def)
	g.companions_def = nil
	delete(g.maxims)
	g.maxims = nil
	delete(g.archetypes)
	g.archetypes = nil
	delete(g.secrets)
	g.secrets = nil
	delete(g.endings)
	g.endings = nil
	delete(g.events)
	g.events = nil
	delete(g.world_props)
	g.world_props = nil
	delete(g.world_flags)
	g.world_flags = nil

	if g.data_arena.block_allocator.procedure != nil {
		mem.dynamic_arena_destroy(&g.data_arena)
	}
}

// Optional thread-local directory prefix used by tests to exercise fallbacks without mutating process CWD.
@(private)
@(thread_local)
data_dir_override: string

// Unmarshals a JSON array using g.data_arena for all decoded strings, then copies
// element structs into dst (which stays on context.allocator). If parsing fails
// partway through, dst is left untouched so fallbacks never mix with partial data.
@(private)
load_json_array :: proc(g: ^Game_State, path: string, dst: ^[dynamic]$T, label: string) -> bool {
	full_path := (len(data_dir_override) > 0) ? fmt.tprintf("%s/%s", data_dir_override, path) : path
	raw, err := os.read_entire_file(full_path, context.allocator)
	if err != nil {
		fmt.eprintln("Could not read", full_path, ":", err, "- using fallback", label)
		return false
	}
	defer delete(raw)

	parsed: [dynamic]T
	arena_alloc := mem.dynamic_arena_allocator(&g.data_arena)
	if unmarshal_err := json.unmarshal(raw, &parsed, allocator = arena_alloc); unmarshal_err != nil || len(parsed) == 0 {
		fmt.eprintln("Failed to parse", full_path, ":", unmarshal_err, "- using fallback", label)
		return false
	}

	clear(dst)
	append(dst, ..parsed[:])
	fmt.println("Loaded", label, "from", full_path, ":", len(dst^))
	return true
}

@(private)
load_teas :: proc(g: ^Game_State) {
	if load_json_array(g, "data/teas.json", &g.teas, "teas") {
		return
	}
	fallback := [?]Tea_Def{
		{
			id               = "road_brick",
			name             = "Compressed Road Brick",
			short_name       = "Road Brick",
			buy_cost         = 9,
			fair_price       = 3,
			steep_seconds    = 1.8,
			servings_per_buy = 4,
			liquor_rgb       = {0.56, 0.28, 0.11},
			note             = "Pressed for the frontier trade, tasting of camphor, pine, and cured leather.",
			brewing_tip      = "Break off a corner; boil hard over charcoal until thick and fragrant.",
			region           = "Ya'an, Sichuan",
		},
		{
			id               = "green",
			name             = "Sichuan Green Leaf",
			short_name       = "Green Tea",
			buy_cost         = 15,
			fair_price       = 5,
			steep_seconds    = 2.0,
			servings_per_buy = 4,
			liquor_rgb       = {0.68, 0.78, 0.36},
			note             = "Bright jade infusion tastes of crisp bamboo shoots and early spring dew.",
			brewing_tip      = "Use gentle mountain spring water just below a boil.",
			region           = "Mengding Mountain, Sichuan",
		},
		{
			id               = "jasmine",
			name             = "Scented Jasmine",
			short_name       = "Jasmine",
			buy_cost         = 21,
			fair_price       = 7,
			steep_seconds    = 2.2,
			servings_per_buy = 4,
			liquor_rgb       = {0.88, 0.78, 0.34},
			note             = "Fragrant night-blooming jasmine layered over tender spring leaves in Fuzhou.",
			brewing_tip      = "Pour hot mountain spring water; steep gently until petals unfurl.",
			region           = "Fujian, Fuzhou Prefecture",
		},
		{
			id               = "sheng_puer",
			name             = "Yunnan Sheng Pu'er",
			short_name       = "Sheng Pu'er",
			buy_cost         = 30,
			fair_price       = 8,
			steep_seconds    = 2.5,
			servings_per_buy = 5,
			liquor_rgb       = {0.85, 0.56, 0.18},
			note             = "Wild arbor leaves yield brisk camphor notes and a fierce, cooling finish.",
			brewing_tip      = "Boiling mountain spring water unleashes fierce qi.",
			region           = "Six Famous Tea Mountains",
		},
		{
			id               = "white",
			name             = "Silver Needle White",
			short_name       = "White Tea",
			buy_cost         = 35,
			fair_price       = 9,
			steep_seconds    = 2.7,
			servings_per_buy = 5,
			liquor_rgb       = {0.91, 0.85, 0.62},
			note             = "Silver buds unfurl in gentle jade liquor, favored in the Qianlong court.",
			brewing_tip      = "Use soft warm water; let tender buds steep slowly.",
			region           = "Fuding, Fujian",
		},
		{
			id               = "red",
			name             = "Smoked Wuyi Red Tea",
			short_name       = "Red Tea",
			buy_cost         = 40,
			fair_price       = 10,
			steep_seconds    = 2.9,
			servings_per_buy = 5,
			liquor_rgb       = {0.76, 0.22, 0.10},
			note             = "Pine smoke and dark plum; tribute tea favored by the Qianlong court.",
			brewing_tip      = "Brew boiling water over dark leaves until pine aroma fills the room.",
			region           = "Wuyi Mountains, Fujian",
		},
		{
			id               = "oolong",
			name             = "Roasted Wuyi Oolong",
			short_name       = "Oolong",
			buy_cost         = 45,
			fair_price       = 11,
			steep_seconds    = 3.1,
			servings_per_buy = 5,
			liquor_rgb       = {0.86, 0.48, 0.14},
			note             = "Charcoal-baked rock tea with rich mineral depth and orchid fragrance.",
			brewing_tip      = "Steep boiling water briefly in Yixing clay to capture rock bone.",
			region           = "Wuyi Mountains, Fujian",
		},
		{
			id               = "liu_bao",
			name             = "Basket-Aged Liu Bao",
			short_name       = "Liu Bao",
			buy_cost         = 50,
			fair_price       = 12,
			steep_seconds    = 3.3,
			servings_per_buy = 5,
			liquor_rgb       = {0.46, 0.12, 0.08},
			note             = "Pressed in bamboo baskets, yielding a deep betel-nut aroma prized on damp mountain roads.",
			brewing_tip      = "Boil briskly over charcoal; let the dark liquor rest in coarse clay.",
			region           = "Cangwu, Guangxi",
		},
		{
			id               = "aged_white",
			name             = "Seven-Year Aged White",
			short_name       = "Aged White",
			buy_cost         = 55,
			fair_price       = 13,
			steep_seconds    = 3.5,
			servings_per_buy = 5,
			liquor_rgb       = {0.84, 0.50, 0.19},
			note             = "A medicinal brew of camphor and dried herbs aged in tribute jars.",
			brewing_tip      = "Use boiling water; steep long until the liquor turns deep amber.",
			region           = "Taimu Mountains, Fujian",
		},
		{
			id               = "da_hong_pao",
			name             = "Da Hong Pao Oolong",
			short_name       = "Da Hong Pao",
			buy_cost         = 70,
			fair_price       = 16,
			steep_seconds    = 4.0,
			servings_per_buy = 5,
			liquor_rgb       = {0.82, 0.34, 0.09},
			note             = "Rock tea born of sheer cliffs, offering deep orchid fragrance.",
			brewing_tip      = "Scald clay, steep till liquor turns deep amber.",
			region           = "Wuyi Mountains, Fujian",
		},
		{
			id               = "ancient_tree",
			name             = "Ancient Tree Gushu",
			short_name       = "Ancient Tree",
			buy_cost         = 95,
			fair_price       = 22,
			steep_seconds    = 4.5,
			servings_per_buy = 5,
			liquor_rgb       = {0.92, 0.72, 0.24},
			note             = "Wild orchid and rich camphor echo from imperial tribute trees of the southern wild.",
			brewing_tip      = "Pour boiling spring water; steep briskly to release deep camphor fragrance.",
			region           = "Yunnan, Six Tea Mountains",
		},
	}
	append(&g.teas, ..fallback[:])
}

@(private)
load_analects :: proc(g: ^Game_State) {
	if load_json_array(g, "data/analects.json", &g.analects, "Analects entries") {
		return
	}
	append(&g.analects, Analects_Entry{
		id         = "yi_vs_li",
		tag        = "balanced",
		quote      = "The Master said: The noble person understands righteousness; the petty person understands profit.",
		reflection = "Another day along the Tea Horse Road comes to rest.",
	})
}

@(private)
load_annotated_analects :: proc(g: ^Game_State) {
	if load_json_array(g, "data/analects_annotated.json", &g.annotated_analects, "annotated Analects") {
		return
	}
	fallback := [?]Analects_Margin_Entry{
		{
			id            = "departure_qionglai",
			title         = "Flyleaf: The Leaky Awning",
			unlock_tea_id = "",
			analects_ref  = "Analects I.1",
			quote         = "The Master said: Is it not pleasant to learn with a constant perseverance and application? Is it not delightful to have friends coming from distant quarters?",
			xiao_he_note  = "Die, when my chest gets strong in spring, let us fold up the leaky two-copper writing awning and stop copying other people's journeys. I wrote every mountain tea from your caravan letters in these margins, and pressed one flat paper crane here to hold our place. Let us walk north and taste them all.",
		},
		{
			id            = "tea_road_brick",
			title         = "Margin Note: Compressed Road Brick",
			unlock_tea_id = "road_brick",
			analects_ref  = "Analects IV.16",
			quote         = "The Master said: The mind of the superior man is conversant with righteousness; the mind of the mean man is conversant with gain.",
			xiao_he_note  = "Old Gao let me smell a roasted Ya'an tea brick through his rain cape today! Die says merchants sit lowest, yet Gao sang the whole way up the mud hill. I think Master Kong would have poured him a hot bowl.",
		},
		{
			id            = "tea_green",
			title         = "Margin Note: Sichuan Green Leaf",
			unlock_tea_id = "green",
			analects_ref  = "Analects VI.23",
			quote         = "The Master said: The wise find pleasure in water; the virtuous find pleasure in hills. The wise are active; the virtuous are tranquil.",
			xiao_he_note  = "A Mengding tea-picker paid Die two copper to write his wife that spring buds looked like jade bamboo shoots in mountain dew. My chipped clay cup only holds coarse twigs tonight, yet I pretended the steam came straight off Mengding peak.",
		},
		{
			id            = "tea_jasmine",
			title         = "Margin Note: Scented Jasmine",
			unlock_tea_id = "jasmine",
			analects_ref  = "Analects IX.17",
			quote         = "The Master, standing by a stream, said: It passes on just like this, not ceasing day or night.",
			xiao_he_note  = "Die copied a letter for a Red-Cliff boatman whose crates smelled of white jasmine all the way from Fuzhou. When my lungs are warm in spring, I want to sit on the ferry planks with Die and fold ten paper cranes to float down to Chengdu.",
		},
		{
			id            = "tea_sheng_puer",
			title         = "Margin Note: Yunnan Sheng Pu'er",
			unlock_tea_id = "sheng_puer",
			analects_ref  = "Analects IX.28",
			quote         = "The Master said: When the year becomes cold, then we know how the pine and the cypress are the last to lose their leaves.",
			xiao_he_note  = "A Yunnan muleteer's tally spoke of fierce wild tea cakes hauled thirty days through fog and ridge frost. He told Die the first sip bites sharp as winter wind, then turns sweet all the way back up the throat. I want to grow strong like that leaf.",
		},
		{
			id            = "tea_white",
			title         = "Margin Note: Silver Needle White",
			unlock_tea_id = "white",
			analects_ref  = "Analects II.4",
			quote         = "The Master said: At fifteen, I had my mind bent on learning. At thirty, I stood firm. At forty, I had no doubts.",
			xiao_he_note  = "Die read aloud a Fuding factor's letter about silver buds dried softly in mountain sun without ever touching a hot iron wok. Even the spring water must stay gentle. I brushed 'White Tea' lightly in this margin so my ink would not scald it.",
		},
		{
			id            = "tea_red",
			title         = "Margin Note: Smoked Wuyi Red Tea",
			unlock_tea_id = "red",
			analects_ref  = "Analects IV.25",
			quote         = "The Master said: Virtue is not left to stand alone. He who practices it will have neighbors.",
			xiao_he_note  = "A homesick garrison soldier paid Die to tell his auntie that smoked Wuyi red leaf smells of pine logs and dark winter plums. Whenever valley fog creeps beneath our door, I wish our little clay brazier smelled like a pine hearth in Fujian.",
		},
		{
			id            = "tea_oolong",
			title         = "Margin Note: Roasted Wuyi Oolong",
			unlock_tea_id = "oolong",
			analects_ref  = "Analects II.11",
			quote         = "The Master said: If a man keeps cherishing his old knowledge, so as continually to be acquiring new, he may be a teacher of others.",
			xiao_he_note  = "A Wuyi merchant told Die that charcoal-baked rock tea wakes slowly, saving its true orchid fragrance for the second steep. Die tapped this passage and smiled: Master Kong said the same thing -- warming the old until it turns sweet.",
		},
		{
			id            = "tea_liu_bao",
			title         = "Margin Note: Basket-Aged Liu Bao",
			unlock_tea_id = "liu_bao",
			analects_ref  = "Analects VIII.7",
			quote         = "The philosopher Tsang said: The officer may not be without breadth of mind and vigorous endurance. His burden is heavy and his course is long.",
			xiao_he_note  = "Old Gao swears dark Liu Bao pressed in bamboo baskets keeps damp mountain chill out of a porter's bones better than quilted wool. When Die and I walk the wet passes together, we will keep a dry basket beside our stove for anyone shivering.",
		},
		{
			id            = "tea_aged_white",
			title         = "Margin Note: Seven-Year Aged White",
			unlock_tea_id = "aged_white",
			analects_ref  = "Analects XIV.10",
			quote         = "The Master said: To be poor without murmuring is difficult. To be rich without being proud is easy.",
			xiao_he_note  = "Die copied an apothecary's receipt for seven-year white leaf sealed in tribute jars as medicine for chest fevers. Seven winters is almost half my whole life! Imagine tender leaves waiting quietly in clay jars just to calm someone's cough.",
		},
		{
			id            = "tea_da_hong_pao",
			title         = "Margin Note: Da Hong Pao Oolong",
			unlock_tea_id = "da_hong_pao",
			analects_ref  = "Analects VII.16",
			quote         = "The Master said: With coarse rice to eat, with water to drink, and my bended arm for a pillow -- I have still joy in the midst of these things.",
			xiao_he_note  = "Copied from a guild receipt: 'One chest of Big Red Robe, cliff-roasted, worth twelve taels.' Twelve taels! Die laughed and said our chipped clay cup holds hot water just as faithfully. Still -- one day I want to taste a single leaf.",
		},
		{
			id            = "tea_ancient_tree",
			title         = "Margin Note: Ancient Tree Gushu",
			unlock_tea_id = "ancient_tree",
			analects_ref  = "Analects VII.1",
			quote         = "The Master said: A transmitter and not a maker, believing in and loving the ancients, I venture to compare myself with our old Peng.",
			xiao_he_note  = "A caravan captain swore there are wild tea trees south of Ya'an taller than our village banyan, standing three hundred winters in mountain cloud. Die, if we ever steep a pot of ancient-tree leaf, pour the second cup slowly beside mine.",
		},
		{
			id            = "note_iron_back_gao",
			title         = "Margin Note: Old Gao's Road Song",
			unlock_tea_id = "",
			analects_ref  = "Analects XII.5",
			quote         = "Sze-ma Niu, full of anxiety, said: All men have brothers, I only have not. Tsze-hsia said: All within the four seas will be his brothers.",
			xiao_he_note  = "Old Iron-Back Gao stooped under our leaky awning soaked to the knees and paid Die two copper to write his married sister. Before he left, he tucked roasted Ya'an leaf in Die's sleeve for me and sang down the mud lane. I wish I had broad shoulders like Uncle Gao.",
		},
		{
			id            = "note_xu_wenyuan",
			title         = "Margin Note: Four Failed Exams",
			unlock_tea_id = "",
			analects_ref  = "Analects XV.2",
			quote         = "The Master said: The superior man may indeed have to endure want, but the mean man, when he is in want, gives way to unbridled license.",
			xiao_he_note  = "Tonight the oil lamp guttered while Die taught me three new characters. I asked if he was sad he failed the county exam four times long ago. He only tapped his inkstone and laughed: 'The sky still held up, Little Crane -- and I got to stay home and read to you.'",
		},
		{
			id            = "note_lin_cheng",
			title         = "Margin Note: Cold Medicine in Winter",
			unlock_tea_id = "",
			analects_ref  = "Analects VI.30",
			quote         = "Now the man of perfect virtue, wishing to be established himself, seeks also to establish others; wishing to be enlarged himself, he seeks also to enlarge others.",
			xiao_he_note  = "Die brushed a tax petition for a coughing neighbor today and pushed back her two coppers, even though our own rice pot scrapes bottom. He poured hot water over yesterday's spent leaves and told me: 'No family should count wen beside a sick bed, Xiao-He.'",
		},
		{
			id            = "note_snow_gate",
			title         = "Back Page: Snow-Gate Shrine (Circled in Red)",
			unlock_tea_id = "",
			analects_ref  = "Analects XVII.19",
			quote         = "The Master said: Does Heaven speak? The four seasons pursue their courses, and all things are continually being produced, but does Heaven say anything?",
			xiao_he_note  = "Snow-Gate Shrine -- the watchman's letter says you can see the whole cloud sea from the stone table, and melt fresh snow for the pot. Wait for me up there, Die. Don't hurry the first steep.",
		},
	}
	append(&g.annotated_analects, ..fallback[:])
}

@(private)
fallback_companion_stages :: proc(greet, fair, greedy, free, second, rumor: string) -> [3]Companion_Stage_Lines {
	line := Companion_Stage_Lines{
		greeting           = greet,
		fair_reply         = fair,
		greedy_reply       = greedy,
		free_reply         = free,
		second_steep_reply = second,
		rumor              = rumor,
	}
	return [3]Companion_Stage_Lines{line, line, line}
}

@(private)
load_companions :: proc(g: ^Game_State) {
	if load_json_array(g, "data/companions.json", &g.companions_def, "companions") {
		return
	}
	append(&g.companions_def, Companion_Def{
		id             = "xu_wenyuan",
		name           = "Xu Wenyuan",
		title          = "Disgraced Xiucai Scholar",
		act_introduced = 1,
		hat_style      = "scholar",
		robe_rgb       = {0.24, 0.34, 0.48},
		voice_pitch    = 0.96,
		preferred_tea  = "green",
		road_whisper   = "Porters by Qingxi bridge speak of a thin young scholar clutching rolled exam drafts.",
		keepsake_name  = "Jade-Blue Calligraphy Tassel",
		keepsake_desc  = "An ink-stained silk tassel from Xu Wenyuan's exam satchel, gifted the evening he wrote home to his father.",
		stages         = fallback_companion_stages(
			"Clear green tea, Xiansheng, if your water is gentle.",
			"Honest weight and warm leaf -- cleaner manners than Chengdu.",
			"Ink on your knuckles, yet a broker's knife on your scales?",
			"Aiya, forgive my stiff pride, Old Copyist. My hands were cold.",
			"Hearing you laugh over a second steep lifts a weight from my chest.",
			"A young clerk in Qingxi Square checks every basket with shaking hands.",
		),
	})
	append(&g.companions_def, Companion_Def{
		id             = "lin_cheng",
		name           = "Lin Cheng",
		title          = "Young Qing Tea-Tax Clerk",
		act_introduced = 1,
		hat_style      = "official",
		robe_rgb       = {0.16, 0.22, 0.36},
		voice_pitch    = 1.04,
		preferred_tea  = "road_brick",
		road_whisper   = "Stallholders mutter about a nervous young tax clerk whose brass abacus shakes in his hands.",
		keepsake_name  = "Retired Brass Scale Weight",
		keepsake_desc  = "Lin Cheng's county tax weight, set down forever so Lao Gu may measure generous leaves instead of levies.",
		stages         = fallback_companion_stages(
			"Uncle Gu, I am off duty today. One bowl of strong road brick, please.",
			"Exact copper and a steady eye -- rarer than clear skies in Qingxi.",
			"Take the copper, Lao Gu. A tax clerk has no right to complain.",
			"Do not push my coin back, Uncle Gu -- nobody asked how my sister breathes.",
			"Sitting beside your kettle, I know I cannot hold a rigged ledger anymore.",
			"Inspectors vanish into the inn once mountain rain drums on the roof.",
		),
	})
	append(&g.companions_def, Companion_Def{
		id             = "gao_tieshan",
		name           = "Old Iron-Back Gao",
		title          = "Aging Sichuan Tea Porter",
		act_introduced = 1,
		hat_style      = "douli",
		robe_rgb       = {0.46, 0.32, 0.20},
		voice_pitch    = 0.78,
		preferred_tea  = "liu_bao",
		road_whisper   = "Muleteers know Old Iron-Back Gao by his iron-tipped crutch and booming road song.",
		keepsake_name  = "Woven Bamboo Storm Lantern",
		keepsake_desc  = "Old Gao's battered road lantern, entrusted to Lao Gu after thirty-four winters of hauling bricks.",
		stages         = fallback_companion_stages(
			"Aiya, Old Gu! My Qionglai letter-writer boiling dark Liu Bao on the road!",
			"Honest wen and stout leaf -- just like your clean brushwork, Brother Gu.",
			"Hmph! Charging your old porter friend guild-boss copper, Lao Gu?",
			"Rain is just blowing under my hat, Old Gu -- pour slow for Little Crane.",
			"Bitter at the lip, sweet to the marrow! My knees can carry one more pass.",
			"Beyond the northern gate arch lies Red-Cliff Ferry and Ya'an Market.",
		),
	})
	append(&g.companions_def, Companion_Def{
		id             = "mei_suyun",
		name           = "Auntie Mei",
		title          = "Widowed Mountain Herbalist",
		act_introduced = 2,
		hat_style      = "guapimao",
		robe_rgb       = {0.22, 0.36, 0.34},
		voice_pitch    = 1.08,
		preferred_tea  = "white",
		road_whisper   = "Herb-gatherers speak of a sharp-tongued widow above Red-Cliff Ferry who brews wild cliff buds and mends cracked clay with gold lacquer.",
		keepsake_name  = "Gold-Mended Lid & Osmanthus",
		keepsake_desc  = "A cracked vessel seam bound with gold lacquer and dried autumn osmanthus from Red-Cliff.",
		stages         = fallback_companion_stages(
			"Hmph -- water too cool, manners too stiff. Pour white tea, Old Man.",
			"Clean jade liquor and honest copper. Not bad, Lao Gu.",
			"Steep coin for a roadside mat? Save your speeches for silk brokers.",
			"Keep your pity -- take this dried osmanthus so we stand even.",
			"Broken clay is not rubbish, Old Gu. The crack is where the gold holds warm.",
			"Wild mountain herbs grow free above the red mist-cliff.",
		),
	})
	append(&g.companions_def, Companion_Def{
		id             = "a_que",
		name           = "Little Sparrow",
		title          = "Runaway Dye-Shop Apprentice",
		act_introduced = 2,
		hat_style      = "douli",
		robe_rgb       = {0.54, 0.42, 0.26},
		voice_pitch    = 1.24,
		preferred_tea  = "jasmine",
		road_whisper   = "Ferrymen laugh about a runaway boy with dye-stained fingers sneaking tea cakes on the Red-Cliff pier and begging travelers to write the character for snow.",
		keepsake_name  = "Carved Wooden Crane Charm",
		keepsake_desc  = "A crooked wooden crane whittled by Little Sparrow after Lao Gu taught him his first brush strokes.",
		stages         = fallback_companion_stages(
			"Whoa, Uncle Gu! Pour sweet jasmine -- write the character for snow on my palm!",
			"Hot, hot! Here is my honest copper, Uncle Gu.",
			"Wah, that many wen? Even my old dye-boss did not squeeze that hard!",
			"Free?! Sit down, Uncle Gu, I will fan your charcoal till it roars!",
			"Sweet on the second steep! Wait for me up at Snow-Gate Shrine, Uncle Gu!",
			"Master Pan's velvet barge unloaded twelve rosewood tables at the pier.",
		),
	})
	append(&g.companions_def, Companion_Def{
		id             = "pan_dechang",
		name           = "Master Pan",
		title          = "Velvet Silk & Tea Factor",
		act_introduced = 2,
		hat_style      = "guapimao",
		robe_rgb       = {0.44, 0.18, 0.24},
		voice_pitch    = 0.86,
		preferred_tea  = "da_hong_pao",
		road_whisper   = "Word from Ya'an says Factor Pan Dechang -- who once tossed you five copper to copy shipping lists -- now runs twelve rosewood tea tables.",
		keepsake_name  = "Embroidered Plum Guild Banner",
		keepsake_desc  = "Fine plum silk or an unspent silver tael from the wealthiest tea factor in Ya'an.",
		stages         = fallback_companion_stages(
			"Copyist Gu from Qionglai! Steep me Da Hong Pao, Brother Gu.",
			"Level scales and true orchid leaf -- Ya'an would pay bright silver for this.",
			"Now there is a merchant's nerve! Come see my twelve rosewood tables.",
			"Refusing Pan Dechang's silver? You bested me cleanly, Brother Gu.",
			"First steep for the ledger, second steep for the heart. Walk steady, Old Gu.",
			"Monsoon rain in Ya'an sends Chengdu brokers bidding blind silver for rock tea.",
		),
	})
}

@(private)
load_maxims :: proc(g: ^Game_State) {
	if load_json_array(g, "data/maxims.json", &g.maxims, "Analects maxims") {
		return
	}
	append(&g.maxims, Analects_Maxim{
		id            = "m_sincere_01",
		stance        = "sincere",
		short_label   = "Honest Weight",
		line          = "The Master prized good faith above grain; so I weigh each leaf clean.",
		favored_class = "laborer",
	})
	append(&g.maxims, Analects_Maxim{
		id            = "m_flattery_01",
		stance        = "flattery",
		short_label   = "Distant Friend",
		line          = "Is it not a joy to welcome a traveler of such rare bearing from afar?",
		favored_class = "merchant",
	})
	append(&g.maxims, Analects_Maxim{
		id            = "m_wit_01",
		stance        = "wit",
		short_label   = "Not About Taxes",
		line          = "The Master skipped taxes on tea; I assume Heaven prefers a second steep.",
		favored_class = "any",
	})
}

@(private)
load_travelers :: proc(g: ^Game_State) {
	if load_json_array(g, "data/travelers.json", &g.archetypes, "traveler archetypes") {
		return
	}
	fallback := [?]Traveler_Archetype{
		{
			archetype          = "Ya'an Brick Porter",
			hat_style          = "douli",
			preferred_tea      = "road_brick",
			greeting           = "Laoban, let me set this carrying pole down a breath. A bowl of strong brick tea -- my shoulders hauled half of Ya'an up this pass.",
			fair_reply         = "Full bowl, honest wen, and your scales sit level. Brother, a porter knows true weight by feel -- may your kettle never run dry.",
			greedy_reply       = "Aiya, all those gilded words and a price heavy as wet salt! Tell me, Laoban -- am I buying one bowl of tea or the whole mountain?",
			free_reply         = "Not one wen? That is sending charcoal in the snow, Brother! Keep still -- before I lift my load, your water buckets are mine to haul.",
			second_steep_reply = "Aha -- bitter on the lip, sweet coming back in the throat! Father took the first bowl for his back, and always slid the second steep to me.",
			rumor              = "That clerk at the northern pass gate? His boots leak rain. Bring him a dry pair after dusk and he finds a blank seal.",
			robe_rgb           = {0.22, 0.30, 0.42},
			voice_pitch        = 0.90,
		},
		{
			archetype          = "Disgraced Xiucai Scholar",
			hat_style          = "scholar",
			preferred_tea      = "green",
			greeting           = "A frayed Analects beside a roadside kettle -- what rare company! Pour me green leaf, Laoban; my degree bought far less warmth.",
			fair_reply         = "Clear broth, straight measure, and unhurried rites. Ten years among the Classics, yet a humble stove teaches the truest text.",
			greedy_reply       = "Sweet words on the lip, sharp knife on the scale -- you read the chapter on profit well, Laoban. Did the pages on virtue tear loose?",
			free_reply         = "Entering empty-handed, leaving with fragrance in both sleeves! I lack silver, Brother -- let me brush a spring couplet for your stall.",
			second_steep_reply = "Even spent leaves earn a second hearing in your clay pot, and answer back with gentle sweetness. If only the examiner had your patience.",
			rumor              = "At the northern pass gate, the guards study tallies while the sun stands high, and study wine jars once dusk falls.",
			robe_rgb           = {0.34, 0.40, 0.48},
			voice_pitch        = 1.08,
		},
		{
			archetype          = "Caravan Muleteer",
			hat_style          = "douli",
			preferred_tea      = "sheng_puer",
			greeting           = "Laoban, pry me a flake of sheng pu-erh! That grey lead mule -- once her belly touches cold mud, even spring thunder cannot shift her.",
			fair_reply         = "Brisk leaf, clean wen, no tall talk. Brother, a man who deals this straight -- next crossing I bring the whole mule string to your shade.",
			greedy_reply       = "Come now, Brother -- so many fine speeches, and a bill fit for a governor's feast! For that much copper, the mule expects her own bowl.",
			free_reply         = "You push my copper back? That will not do -- kindness travels both ways! Sit, sit; let me lash that frayed rope on your awning tight.",
			second_steep_reply = "Not bad, not bad -- there is the huigan! Sharp as mountain wind going down, then sweet all the way back up the throat, just like home.",
			rumor              = "Two planks on the valley bridge have rotted clean through. Keep your beasts pressed against the upstream rail.",
			robe_rgb           = {0.38, 0.28, 0.22},
			voice_pitch        = 0.84,
		},
		{
			archetype          = "Wandering Chan Monk",
			hat_style          = "monk",
			preferred_tea      = "white",
			greeting           = "White leaf, if convenient, Brother. This old monk's hem carries enough ridge dust to cloud a whole pot of temple straw.",
			fair_reply         = "Clear leaf, quiet water, an unclouded scale. You offer tea, I offer wen -- neither of us carries a heavy stone away in his sleeve.",
			greedy_reply       = "This poor monk walked the hills to lay down worldly burdens. With prices like these, Laoban, you certainly speed my detachment.",
			free_reply         = "No need to bow again, Brother -- your Analects stays shut on the bench, yet this warm bowl already preached the clearest sutra.",
			second_steep_reply = "Same silver buds, same boiling water -- yet where did this quiet sweetness hide a moment ago? My old abbot took thirty years to show me.",
			rumor              = "At noon the northern pass clerks put down their brushes. Listen by the gatehouse -- the brazier hears them snore.",
			robe_rgb           = {0.48, 0.44, 0.35},
			voice_pitch        = 0.98,
		},
		{
			archetype          = "Sichuan Salt Merchant",
			hat_style          = "guapimao",
			preferred_tea      = "da_hong_pao",
			greeting           = "Laoban, have you eaten yet? Steep me Da Hong Pao -- after three days weighing brine, these lips ache for real Wuyi cliff tea.",
			fair_reply         = "Full weight, modest profit, and cleaner scales than the Chengdu salt office! That is how a bamboo stall grows into an old house.",
			greedy_reply       = "Wah, what honey on the tongue and what a sharp knife beneath the tray! Even the Chengdu salt office leaves a trader his cotton shirt.",
			free_reply         = "How can a guest take Da Hong Pao for nothing? Very well, this cup is yours, Brother -- come to Chengdu, and the whole table is mine.",
			second_steep_reply = "Now the charcoal yields to wild orchid -- real gongfu in that pour, Shifu! Good rock tea, like a wise trader, keeps its finest heart in reserve.",
			rumor              = "Slip a paper packet of rock tea under the northern gate at dusk, and the tax clerk shuts his ledger early.",
			robe_rgb           = {0.38, 0.20, 0.24},
			voice_pitch        = 1.02,
		},
		{
			archetype          = "Tea-Tax Clerk in Disguise",
			hat_style          = "guapimao",
			preferred_tea      = "oolong",
			greeting           = "A neat little stove, pitched well clear of the county tally house. Roasted oolong, Laoban -- let us see how your accounts taste.",
			fair_reply         = "Exact measure, orderly pour, and not a single wen out of place. A pity such tidy trade appears nowhere in the county register.",
			greedy_reply       = "A most spirited margin for unlisted leaf. Careful, Laoban -- some travelers on this pass carry vermilion seals inside their sleeves.",
			free_reply         = "No coin? Let us enter this as roadside hospitality, not a gift. In certain yamen offices, the line between those two words is steep.",
			second_steep_reply = "A gentleman's bond is clear as spring water -- so take a quiet word in return. The old mulberry bridge downstream keeps no toll watcher.",
			rumor              = "Once the night drum beats at the northern pass gate, unlisted carts roll through in the dark. An oversight, naturally.",
			robe_rgb           = {0.16, 0.20, 0.32},
			voice_pitch        = 1.05,
		},
		{
			archetype          = "Homesick Garrison Soldier",
			hat_style          = "douli",
			preferred_tea      = "red",
			greeting           = "Brother, that pine-smoked red tea -- the steam caught me ten paces back! Pour a hot bowl; camp broth tastes of boiled saddle-felt.",
			fair_reply         = "Only that many wen? Good, good -- a garrison soldier's pay is thin as rice gruel, yet there is still room in it for honest tea.",
			greedy_reply       = "All that talk of loyal pillars of the realm, and then you raid my belt purse! If the empire prizes me so dearly, let the empire pay.",
			free_reply         = "Put my copper back, you say? Aiya, Brother -- that scolding tone sounds just like my auntie back in Sichuan. My cold hands thank you.",
			second_steep_reply = "Auntie always poured twice before I laced my straw sandals. First bowl warmed my belly; second steep was her trick to keep me home longer.",
			rumor              = "At the northern pass gate, our old squad leader cannot read a single character. Stamp any slip red and walk right past.",
			robe_rgb           = {0.42, 0.22, 0.18},
			voice_pitch        = 0.88,
		},
		{
			archetype          = "Herb & Root Gatherer",
			hat_style          = "douli",
			preferred_tea      = "aged_white",
			greeting           = "Laoban, six days digging roots in wet mist, and the damp has moved into my knees. Any seven-year aged white tea to drive it out?",
			fair_reply         = "Mellow old leaf, honest wen, and a level hand. You understand the worth of things that spend seven winters growing quiet.",
			greedy_reply       = "You flatter these mud-caked shins like a duke's silk boots, then ask a ransom! Tell me, Brother -- did you dig this leaf from solid jade?",
			free_reply         = "Not a single wen? Then do not refuse this dried wild ginger, Laoban -- no ceremony! The hills gave it to me free, so I pass warmth on.",
			second_steep_reply = "Ha -- bitter herb first, then sweet huigan lingering at the root of the tongue! Behind the mossy shrine grows a wild tea tree; I will mark it.",
			rumor              = "Gate clerks at the northern pass turn saddlebags inside out twice, yet never poke their fingers into bitter root baskets.",
			robe_rgb           = {0.26, 0.38, 0.28},
			voice_pitch        = 0.96,
		},
		{
			archetype          = "Imperial Post Courier",
			hat_style          = "guapimao",
			preferred_tea      = "road_brick",
			greeting           = "Road brick, Laoban, boiling hot and strong! The county dispatch has wings on the wax, yet my poor post-horse still has only four legs.",
			fair_reply         = "Quick pour, true wen, no wasted speech. If every relay station along this pass kept accounts like yours, I would dine at home tonight.",
			greedy_reply       = "Keep your sage-talk, Brother! For that heavy stack of copper, this bowl of brick tea had better sprout four hooves and carry the letter!",
			free_reply         = "You wave my purse away? Either you bribe the post or your heart sits straighter than the road. Give me your family name, Laoban.",
			second_steep_reply = "Pour slow, Brother... Mother always told me the first cup belonged to the imperial post, and the second steep belonged to her own son.",
			rumor              = "Reach the northern pass gate while the clerk is still blowing on his morning congee. He scarce glances at a seal.",
			robe_rgb           = {0.32, 0.26, 0.20},
			voice_pitch        = 1.12,
		},
		{
			archetype          = "Blind Erhu Busker",
			hat_style          = "guapimao",
			preferred_tea      = "jasmine",
			greeting           = "I read your stall by the kettle's high song and jasmine riding the breeze. One fragrant bowl, Shifu, and my bow arm can rest a beat.",
			fair_reply         = "Honest wen, clear pour, no sour note in the greeting. Like two silk strings tuned in fifths -- even a blind man hears a gentleman.",
			greedy_reply       = "What a sweet prelude on the tongue, followed by such a crooked final note! Bandits empty my sleeve too, Laoban, without the opera.",
			free_reply         = "Not one copper asked? Then sit, sit -- let my erhu keep your kettle company. Between friends on a cold road, nobody counts the verses.",
			second_steep_reply = "Listen -- the jasmine sweetness returns after the swallow, just like the echo under the old pass gate. There is a hollow road beneath it.",
			rumor              = "I busk outside the northern pass gate. At noon the clerk snores in three-beat time; whole packs slip past between breaths.",
			robe_rgb           = {0.30, 0.32, 0.38},
			voice_pitch        = 1.04,
		},
		{
			archetype          = "River Ferryman",
			hat_style          = "douli",
			preferred_tea      = "liu_bao",
			greeting           = "Laoban, any dark Liu Bao in that basket? River fog climbed aboard my skiff at first light and still refuses to pay its crossing fare!",
			fair_reply         = "A fair crossing, a fair bowl, and worth every wen! That dark betel-warmth drives chill from the ribs better than a jar of huangjiu.",
			greedy_reply       = "Gilded sayings and a ferry-robber's tally! For that many wen, Brother, I could pole my skiff clear to Wuzhou and fetch the leaves myself.",
			free_reply         = "Not a single wen? On a pass where clerks would tax the fog if it sat still! Next river crossing, Laoban, your pole and baskets ride free.",
			second_steep_reply = "First bowl warmed my knuckles; this second steep goes straight to the marrow! Look for my single lantern by the reeds at dusk -- no toll there.",
			rumor              = "The valley bridge toll doubled at sunrise, yet by dusk the watchman slips down to the wine-shop by the landing.",
			robe_rgb           = {0.20, 0.34, 0.38},
			voice_pitch        = 0.86,
		},
		{
			archetype          = "Widowed Silk Weaver",
			hat_style          = "douli",
			preferred_tea      = "jasmine",
			greeting           = "Laoban, pour me jasmine if the pot is warm. Three days leaning over the shuttle, and silk dust sits heavy at the back of my throat.",
			fair_reply         = "Every copper straight, every gesture measured like even warp-threads. Many quote the Classics, Brother; few weave them into their hands.",
			greedy_reply       = "Save the embroidered speech for grand ladies, Laoban. A weaver knows a crooked seam beneath bright silk the instant her thumb touches it.",
			free_reply         = "No wen at all? Since my husband passed, every favor on this road has carried hidden interest. Take this red silk thread for good fortune.",
			second_steep_reply = "My husband always saved me the second steep after we put out the loom lamp. He said jasmine spoke softly once the rush ended. He was right.",
			rumor              = "After dusk the northern pass clerks drink in the inn back room; keep an ear to the lattice and learn their patrol hours.",
			robe_rgb           = {0.42, 0.28, 0.38},
			voice_pitch        = 1.16,
		},
		{
			archetype          = "Wuyi Tea Factor",
			hat_style          = "guapimao",
			preferred_tea      = "oolong",
			greeting           = "No guild banner, no excise tally, only charcoal and clay -- bold trade, Laoban! Dare I ask if you carry real charcoal-baked Wuyi oolong?",
			fair_reply         = "Clean roast, bright rock bone, and an honest copper count. Three parts leaf, seven parts water -- you handle Wuyi leaf with true respect.",
			greedy_reply       = "Fine classical maxims cannot sweeten a robber's beam-scale, Laoban. I buy mountain leaf from Fuzhou to Ya'an, and I know its true wen.",
			free_reply         = "Not one coin? Either you store up merit in Heaven, or you plan to sell me a lame mule at dawn! Still -- next market, my table is yours.",
			second_steep_reply = "Now the rock-sweetness wakes! Father always sold the first infusion to the brokers and saved this second steep at nightfall for his own sons.",
			rumor              = "At the northern pass gate, clerks sniff every bamboo hamper for Wuyi leaf, yet wave salt crates straight through.",
			robe_rgb           = {0.28, 0.24, 0.34},
			voice_pitch        = 0.94,
		},
		{
			archetype          = "Retired Bannerman",
			hat_style          = "official",
			preferred_tea      = "ancient_tree",
			greeting           = "Old Sir's knees know every stone of this climb, and my camp kettle is rusted shut. Steep me ancient-tree leaf, Laoban -- no thin chaff.",
			fair_reply         = "True measure, civil bow, and leaf with backbone. You run a cleaner stall by the roadside than half the garrison commissaries I inspected.",
			greedy_reply       = "Spare an old soldier the honeyed bows! A smiling tongue never turned three-wen twigs into ten-wen tribute leaf, not in my forty years.",
			free_reply         = "No copper? Strange mercy along a tax-road, Brother. Take an old bannerman's word -- a man remembers who warmed his hands when snow fell.",
			second_steep_reply = "A second steep for an old ghost? My watchmate shared his last pinch of Yunnan leaf with me the winter night the pass held. Drink with me.",
			rumor              = "Those Green Standard lads at the northern pass gate grow mighty nearsighted once a jar of rice wine arrives after third watch.",
			robe_rgb           = {0.24, 0.26, 0.36},
			voice_pitch        = 0.82,
		},
		{
			archetype          = "Runaway Apothecary",
			hat_style          = "scholar",
			preferred_tea      = "aged_white",
			greeting           = "Shifu, my pulse is racing faster than the gorge stream. Have you seven-year aged white tea to cool the heat before I take the high trail?",
			fair_reply         = "Clean aged leaf, calm water, and not one wen over the mark. As a physician, I call this the finest prescription on the Sichuan road.",
			greedy_reply       = "Confucian bows while you bleed my purse dry? Even back in my own apothecary shop, Laoban, I charged less for shaved Manchurian antler!",
			free_reply         = "You ask nothing? Free bowls on a mountain road usually hide bitter dregs, yet yours smells only of honest pine. My deep thanks, Brother.",
			second_steep_reply = "There -- that warm huigan soothing the chest! My old apothecary master saved the second steep for us apprentices after pounding herbs till midnight.",
			rumor              = "The northern pass captain buys my sleep draughts on the sly; walk through at noon while he nods off beside his desk.",
			robe_rgb           = {0.32, 0.38, 0.34},
			voice_pitch        = 1.10,
		},
		{
			archetype          = "Mountain Fortune Teller",
			hat_style          = "scholar",
			preferred_tea      = "white",
			greeting           = "My bamboo lots rattled twice at the bend -- good omen! Pale silver-needle white tea, Laoban, and let us read the mist in the cup.",
			fair_reply         = "Level scales, unhurried rites, clear liquor. High mountain, flowing water -- my divining slips seldom meet a stall with such fair luck.",
			greedy_reply       = "All that sage-talk to skin a wandering seer's sleeve! Laugh if you like, Laoban, yet my slips just foretold a cracked clay kettle.",
			free_reply         = "Not a single wen? Even hillside shrines expect two sticks of incense! Mark this omen well, Brother -- kindness outlives hammered brass.",
			second_steep_reply = "See how the silver needles unfold a second time, sweeter than the first? Take a secret in return: follow the goat path behind the cracked lion.",
			rumor              = "Behind the wayside shrine's cracked stone lion winds a narrow goat track clear around the northern pass gate.",
			robe_rgb           = {0.28, 0.26, 0.42},
			voice_pitch        = 1.00,
		},
		{
			archetype          = "Porcelain Peddler",
			hat_style          = "guapimao",
			preferred_tea      = "green",
			greeting           = "Laoban, sit, sit -- let me catch my breath! Pour Sichuan green tea; all my own Jingdezhen cups are bound tight in rice straw today.",
			fair_reply         = "Crisp green broth, honest wen, and civil manners -- rarer on this pass than an unchipped cobalt saucer after a mule stumbles!",
			greedy_reply       = "Aiya, Laoban! Flatter me like a palace buyer all afternoon -- my hand-painted bowls from Jiangxi cost fewer wen than that little cup!",
			free_reply         = "No coin? On this mountain, sudden kindness makes a peddler check his straw crates twice -- yet my palms are warm. Next time, tea is on me.",
			second_steep_reply = "Aha, sweeter on the second steep! Father always painted a tiny carp at the bottom of his tea bowls so a friend would greet you twice.",
			rumor              = "At the northern pass gate, clerks poke iron rods into straw crates for tea -- unless a pretty saucer slips into their sleeve.",
			robe_rgb           = {0.24, 0.36, 0.48},
			voice_pitch        = 1.06,
		},
		{
			archetype          = "Old Army Cook",
			hat_style          = "guapimao",
			preferred_tea      = "red",
			greeting           = "Have you eaten yet, Little Brother? Steep me smoked red tea quick -- thirty winters by iron cauldrons left frost living inside my knees.",
			fair_reply         = "Honest measure, boiling water, straight copper. You run a truer kitchen out of two baskets than any garrison quartermaster I served under.",
			greedy_reply       = "Keep the bowed head and classic proverbs, Laoban! Our crooked army sutler short-weighted a whole regiment with half that ceremony.",
			free_reply         = "Not one wen from an old pot-scrubber? Thirty years ladling millet for hungry boys, and today a stranger warms the cook's own bowl free.",
			second_steep_reply = "You poured the second steep without me asking? My boys on winter watch used to save me the sweet second bowl beside the embers. Good lad.",
			rumor              = "The northern pass watch hates leaving a hot stewpot at dusk; slip past while the ladle clangs against the iron rim.",
			robe_rgb           = {0.44, 0.32, 0.24},
			voice_pitch        = 0.85,
		},
		{
			archetype          = "Broke Capital Poet",
			hat_style          = "scholar",
			preferred_tea      = "sheng_puer",
			greeting           = "This mountain mist -- thick enough to grind ink in! Pry me raw pu-erh, Laoban; fame in the capital buys applause, not winter charcoal.",
			fair_reply         = "Sharp Yunnan leaf, gentle wen, and a scholar's courtesy. Even Master Kong might overlook your missing tax-seal for a pour this clean.",
			greedy_reply       = "Flattery dressed in the Rites still empties a thin sleeve, Brother. Save that glossy rhetoric for the chief examiners in Beijing!",
			free_reply         = "Not a single wen? In the capital even morning frost asks silver! Either you are a hidden sage, Laoban, or a terrible businessman.",
			second_steep_reply = "There -- bitterness turns to huigan! Father always claimed the truest line of a poem hides inside the leaves until the second steep wakes it.",
			rumor              = "That clerk at the northern pass gate failed the provincial exams thrice; praise his doorway couplets and he waves you on.",
			robe_rgb           = {0.38, 0.40, 0.42},
			voice_pitch        = 1.14,
		},
		{
			archetype          = "Dusk Lantern Maker",
			hat_style          = "guapimao",
			preferred_tea      = "liu_bao",
			greeting           = "Twilight creeps down the pines fast, Brother. Got dark aged Liu Bao by your coals? My oiled-paper frames are dry, yet my bones are chilled.",
			fair_reply         = "Rites kept, copper counted clean, and rich dark liquor. Laoban, your little charcoal stove lights this dusk far warmer than my lanterns.",
			greedy_reply       = "Sweet classics cannot gild a sour tally, Laoban. I string red paper lanterns for mountain roads, not silk blindfolds for my own eyes.",
			free_reply         = "Not a single wen? On this mountain ridge, free kindness startles a man worse than roadside bandits! Sit, sit -- let me trim your wick.",
			second_steep_reply = "A second steep for a lantern-peddler? Remember my mark, Brother: look for twin red paper lamps hung low below the bridge. They show a ford.",
			rumor              = "Avoid the valley bridge after nightfall; tollmen dim their lamps on purpose and count mule packs by rough feel.",
			robe_rgb           = {0.46, 0.28, 0.20},
			voice_pitch        = 0.97,
		},
		{
			archetype          = "Sichuan Salt Smuggler",
			hat_style          = "douli",
			preferred_tea      = "liu_bao",
			greeting           = "A bowl of dark Liu Bao, Brother -- hot enough to scald the chill off. Three nights out of Ziliujing and my tongue still tastes of brine.",
			fair_reply         = "Straight weight for straight wen, and no prying questions. Ha -- you would starve in three days as a Sichuan salt commissioner, Laoban.",
			greedy_reply       = "Heaven spare a weary man! First the salt monopoly, now a mountain tea-pot? Keep your bows, Laoban -- my back already carries enough tax.",
			free_reply         = "Not one copper asked? A kindness on a dark trail is never forgotten. Here, take a clean pinch of well-salt -- your millet will thank me.",
			second_steep_reply = "Mellow, sweet, no bite left in it... Mother always saved me the second steep by the hearth, however late I crept home from the salt wells.",
			rumor              = "The salt patrol down at Luding Bridge can tell a heavy-laden mule from an empty one by the pitch of its bells.",
			robe_rgb           = {0.28, 0.25, 0.22},
			voice_pitch        = 0.86,
		},
		{
			archetype          = "Traveling Opera Singer",
			hat_style          = "guapimao",
			preferred_tea      = "jasmine",
			greeting           = "Jasmine, Shifu, gently steeped! Last night in the courtyard I played a weeping widow for three acts, and sang my poor throat dry as straw.",
			fair_reply         = "Fair copper, bright fragrance, and not a rough edge in the cup. May your bamboo kettle sing as sweetly as the flutes of Chengdu!",
			greedy_reply       = "Good heavens, Laoban -- at that imperial ransom, tonight I need no greasepaint or rags; I shall play the beggar both onstage and off!",
			free_reply         = "You refuse my wen? Then pour yourself a cup and lend an ear, Brother -- this humble singer owes you a verse from the Peony Pavilion.",
			second_steep_reply = "Hear how the jasmine lingers soft and sweet on the second pour? My old stage master taught me always to keep the finest note for the close.",
			rumor              = "Inside the Ya'an guildhall, tea brokers whisper their true silver prices whenever our copper gongs crash loudest.",
			robe_rgb           = {0.64, 0.20, 0.24},
			voice_pitch        = 1.24,
		},
		{
			archetype          = "Retired Imperial Censor",
			hat_style          = "scholar",
			preferred_tea      = "da_hong_pao",
			greeting           = "No need to rise, Laoban -- my court hat has gathered dust these seven years. Have you Da Hong Pao worthy of an old censor's quiet hour?",
			fair_reply         = "A clear account, settled without flattery or deceit. Would that the salt commissioners of Sichuan kept ledgers half as spotless as yours.",
			greedy_reply       = "Such polished phrases to disguise a crooked measure. In Beijing I impeached a prefect for taking less -- fortunate for you my brush rests.",
			free_reply         = "While I wore the crane badge, I dared not accept even a single sour plum. Retirement has its quiet mercies -- I thank you with both hands.",
			second_steep_reply = "When I held office, many hurried to fill my first cup; how few stayed to pour a second. My late wife always served two before I signed a decree.",
			rumor              = "Up at Dajianlu, the very same string of pack-mules somehow earns two separate entries in the magistrate's tax ledger.",
			robe_rgb           = {0.22, 0.26, 0.36},
			voice_pitch        = 0.82,
		},
		{
			archetype          = "Yunnan Muleteer Boss",
			hat_style          = "douli",
			preferred_tea      = "sheng_puer",
			greeting           = "Thirty mules out of Yunnan, Laoban, and every bell ringing up the ridge! Pry a fat flake off that sheng pu-erh cake -- let's wake the road.",
			fair_reply         = "Stout Yunnan liquor, fair wen, and an honest hand at the kettle. My drivers shall hear of your shade-mat before we reach the next halt!",
			greedy_reply       = "Ho, Brother -- that price climbs steeper than Erlang Mountain! For that many copper strings, the tea cake ought to haul its own panniers.",
			free_reply         = "Not one wen? Good, good -- you know how a slender stream runs far! Let my lead mule's bell bring a string of thirsty buyers to your fire.",
			second_steep_reply = "Ho -- now the huigan blooms sweet as mountain pears! Take a caravan secret, Brother: behind the Fulin shrine runs a spring that turns rough leaf gold.",
			rumor              = "The ferryman down at Fulin takes pressed tea bricks for passage now; his wife sells them upriver by the jin.",
			robe_rgb           = {0.42, 0.30, 0.18},
			voice_pitch        = 0.80,
		},
		{
			archetype          = "Mountain Herbalist Widow",
			hat_style          = "douli",
			preferred_tea      = "white",
			greeting           = "Little Brother, sit a breath yourself -- who pours tea for you? My late husband swore by pale white leaf after a cold day digging roots.",
			fair_reply         = "A fair handful of wen, and tender water not boiled to ruin the buds. May the mountain give back to you as freely as it gives to me.",
			greedy_reply       = "Aiya, such tall copper for so small a bowl! At this rate, Brother Gu, an old widow will have to dig wild ginseng out from beneath the snow.",
			free_reply         = "No coin from me? You must not spoil an old neighbor -- take this dried angelica root for your soup. My old man never left a kindness unpaid.",
			second_steep_reply = "There is that quiet sweetness returning... My husband always saved the second steep for me while he hung his hoe. Bless you for keeping his way.",
			rumor              = "Musk traders coming down from Dajianlu warn that the iron-chain bridge above Luding has lost three rotten planks.",
			robe_rgb           = {0.30, 0.44, 0.34},
			voice_pitch        = 1.16,
		},
		{
			archetype          = "Jingdezhen Kiln Factor",
			hat_style          = "guapimao",
			preferred_tea      = "green",
			greeting           = "Shifu, may I turn this cup over a moment? Honest foot-ring, clean glaze. Pour Sichuan green tea -- a white bowl never lies about the leaf.",
			fair_reply         = "Clear jade liquor, fair wen, and steady craft. Sound as a Jingdezhen bowl that rings true under the thumbnail -- here is your copper.",
			greedy_reply       = "For that many wen, Brother, surely I pack the clay cup home in my basket too! Turn it over -- does it hide an imperial reign mark?",
			free_reply         = "Not one coin? Between craftsmen, accounts sit lightly -- hand me that chipped rim over there. I carry silver staples in my belt pouch.",
			second_steep_reply = "Look at the pale jade of the second steep -- my father taught me to judge porcelain glaze by this exact pour. Come closer, Brother, I'll show you.",
			rumor              = "Down in Ya'an, a quiet muleteer packs fine blue-and-white teacups inside hollow baskets of coarse brick tea.",
			robe_rgb           = {0.20, 0.36, 0.48},
			voice_pitch        = 1.02,
		},
		{
			archetype          = "Qing Bannerman Courier",
			hat_style          = "official",
			preferred_tea      = "red",
			greeting           = "Red-feather dispatches bound for Dajianlu, Laoban! Steep smoked red tea boiling hot before the relay groom cinches my fresh mount.",
			fair_reply         = "Stout pine-smoke brew and honest copper to the last wen. Would that the postmasters along this pass kept ledgers half as straight as yours.",
			greedy_reply       = "That tally for a roadside bowl? Keep your bows, peddler -- I would sooner drink cold rain off my hat brim than feed a profiteer.",
			free_reply         = "No coin asked? Take a bannerman's plain word, Brother -- your charcoal stove and your name shall go unmentioned at the county relay house.",
			second_steep_reply = "A second steep before I mount? Mother always told me the first bowl was for the long road, and the second bowl was for coming safely home.",
			rumor              = "Three fresh relay mounts stood stamping in the Luding Bridge stable last night, yet the groom swore blind he had none.",
			robe_rgb           = {0.52, 0.20, 0.16},
			voice_pitch        = 0.88,
		},
		{
			archetype          = "Wudang Daoist Geomancer",
			hat_style          = "monk",
			preferred_tea      = "aged_white",
			greeting           = "My bronze compass led me down from Wudang, Fellow Wayfarer, yet it was the camphor scent of aged white leaf that halted my straw sandals.",
			fair_reply         = "Clean measure, gentle wen, and your charcoal stove faces morning east besides! Do not move it an inch -- the mountain qi likes this spot.",
			greedy_reply       = "Laughable as a crooked compass, Laoban! At that celestial price, you must have plucked each bud straight from the Jade Emperor's garden!",
			free_reply         = "You push away my copper? Then let me read the ridge for you free -- I shall mark a sheltered ledge where winter wind goes away hungry.",
			second_steep_reply = "Aha -- the aged leaf opens its deep sweetness! My Wudang master said the sleeping dragon only wakes when the same herbs drink spring water twice.",
			rumor              = "High above Ya'an, the green dragon vein bends west. Dig beneath the twin cedars and you will strike sweet water.",
			robe_rgb           = {0.24, 0.34, 0.38},
			voice_pitch        = 0.94,
		},
		{
			archetype          = "Tea-Cake Baker Daughter",
			hat_style          = "guapimao",
			preferred_tea      = "ancient_tree",
			greeting           = "Laoban, Father presses the tea cakes and I tend the coals since dawn! Steep me ancient-tree leaf, clear and bright -- no hearth smoke today.",
			fair_reply         = "True copper and a clean pour! Father would trust you to weigh every jin of his winter cakes without squinting twice at the beam.",
			greedy_reply       = "Aiya, Brother -- what a sharp price for a young kettle! For that many wen I could hire two sturdy porters clear across to Dajianlu!",
			free_reply         = "No coin? Don't you argue -- keep your clay bowl warm tomorrow morning, Laoban! I am bringing you the very first cake off Father's hearth.",
			second_steep_reply = "Sweet huigan rising right behind the tongue -- you saved the best steep for me, just as Grandfather always did. That old plum stamp was his.",
			rumor              = "A wealthy broker down in Ya'an pays double silver for any aged cake bearing the plum-blossom stamp of an old baker.",
			robe_rgb           = {0.56, 0.40, 0.24},
			voice_pitch        = 1.20,
		},
	}
	append(&g.archetypes, ..fallback[:])
}

@(private)
load_secrets :: proc(g: ^Game_State) {
	if load_json_array(g, "data/secrets.json", &g.secrets, "secret spots") {
		return
	}
	fallback := [?]Secret_Spot{
		{
			id               = "imperial_edict",
			title            = "Imperial Tea-Monopoly Edict",
			location_hint    = "Village Gate Archway",
			pos_x            = 1.6,
			pos_z            = 20.4,
			inscription      = "Board of Revenue Edict, Qianlong Year Nine: Unlicensed border tea forfeits both pack and mule. Only bricks bearing a vermilion county tea-ticket pass this gate.",
			merchant_thought = "Aiya -- ten winters studying the Four Books to serve the realm, yet one gate clerk's red stamp costs more copper than my entire bamboo load.",
			reward_copper    = 0,
			reward_yi        = 1,
			reward_tea_id    = "",
			discovered       = false,
		},
		{
			id               = "overlook_stele",
			title            = "Weathered Cliff Stele",
			location_hint    = "Pine Cliff Overlook",
			pos_x            = 8.0,
			pos_z            = -17.5,
			inscription      = "Carved in Qianlong Year Four: 'Clouds part, a thousand peaks appear. Ya'an Tea Guild cut sixty stone steps here -- rest under the old pine; lead mules single-file in mist.'",
			merchant_thought = "The rich gave silver for stone; the porters gave their shoulders. Sit a breath and look across the valley -- bitter climb first, quiet sweetness coming back.",
			reward_copper    = 0,
			reward_yi        = 1,
			reward_tea_id    = "",
			discovered       = false,
		},
		{
			id               = "spring_inkstone",
			title            = "Abandoned Scholar's Inkstone",
			location_hint    = "Mountain Spring",
			pos_x            = -10.8,
			pos_z            = 14.8,
			inscription      = "A cracked Duan inkstone beside the clear spring, crusted with pine soot. On the underside: 'Qianlong Year Nine -- thrice failed in Chengdu. Let mountain water wash away my ink.'",
			merchant_thought = "Brother, at least you owned a Duan stone to leave behind -- and a single lucky wen tucked beneath it! My Classics won me blistered heels and three jin of damp tea.",
			reward_copper    = 1,
			reward_yi        = 1,
			reward_tea_id    = "",
			discovered       = false,
		},
		{
			id               = "bridge_cache",
			title            = "Smuggler's Hidden Tea Cache",
			location_hint    = "Beside Arched Bridge",
			pos_x            = 1.0,
			pos_z            = 14.2,
			inscription      = "Oiled-paper Yunnan sheng pu-erh wedged dry inside the bridge arch stones. No county tally seal -- only a hurried chalk scrawl: 'Three mules past the watch; take what you need, Brother.'",
			merchant_thought = "The Analects warn against ill-gotten gain... yet untaxed raw pu-erh smells awfully fragrant when a man's coin string rings hollow. Forgive me, Old Master.",
			reward_copper    = 0,
			reward_yi        = 0,
			reward_tea_id    = "sheng_puer",
			discovered       = false,
		},
		{
			id               = "wayfarer_shrine",
			title            = "Mossy Wayfarer Shrine",
			location_hint    = "Western Cliff Road",
			pos_x            = -6.5,
			pos_z            = -8.5,
			inscription      = "Chiseled Qianlong Year Eight beside dried tea offerings: 'May those departing find level roads; may those returning find warm lamps. Mountain Lord, guard our porters' knees.'",
			merchant_thought = "Master Kong told scholars to keep spirits at respectful distance -- yet on a drop this sheer, Elder, I have no incense, so accept a pinch of warm tea for steady footing.",
			reward_copper    = 0,
			reward_yi        = 2,
			reward_tea_id    = "",
			discovered       = false,
		},
		{
			id               = "road_milestone",
			title            = "Chipped Tea-Horse Milestone",
			location_hint    = "Upper Mountain Pass",
			pos_x            = 3.6,
			pos_z            = -28.0,
			inscription      = "Chiseled in Qianlong's fourth year: 'Thirty li to the Northern Tea Barrier. Ten thousand li begin beneath one's feet.' One corner is worn smooth by passing iron-shod panniers.",
			merchant_thought = "Thirty li to the levy arch, and two stray wen glinting in the moss where a mule pack bumped the stone! The Sages scorned profit, yet gate clerks never take poetry for toll.",
			reward_copper    = 2,
			reward_yi        = 0,
			reward_tea_id    = "",
			discovered       = false,
		},
		{
			id               = "inn_notice",
			title            = "Cloud & Pine Gossip Board",
			location_hint    = "Village Inn Porch",
			pos_x            = 7.2,
			pos_z            = 30.8,
			inscription      = "Pinned brush slips beside a forgotten parcel of Fuzhou jasmine: 'Stamped permits inspected at the northern arch; copper cash slides against silver; a Kham mule train leaves at first cockcrow.'",
			merchant_thought = "Mencius urged kings to speak of righteousness, not profit -- clearly he never owed border duty on damp tea bricks. Still, fragrant jasmine left on a porch is no small blessing.",
			reward_copper    = 0,
			reward_yi        = 0,
			reward_tea_id    = "jasmine",
			discovered       = false,
		},
		{
			id               = "northern_pass_gate",
			title            = "Northern Tea-Horse Toll Gate",
			location_hint    = "Northern Pass (Demo Finale)",
			pos_x            = -2.135,
			pos_z            = -38.5,
			inscription      = "Stone stele beneath the toll arch: 'By Board of Revenue seal, no tea brick crosses untaxed. Beyond this pass lie mountains upon mountains; within these gates, keep the imperial tally.'",
			merchant_thought = "Mencius wrote that border gates ought to inspect wayfarers, not bleed them dry. Had I known how quickly the pass arrives, I would have poured every second steep more slowly.",
			reward_copper    = 0,
			reward_yi        = 1,
			reward_tea_id    = "",
			discovered       = false,
		},
	}
	append(&g.secrets, ..fallback[:])
}

@(private)
load_endings :: proc(g: ^Game_State) {
	if load_json_array(g, "data/endings.json", &g.endings, "endings") {
		return
	}
	fallback := [?]Ending_Def{
		{
			id               = "opening_dilemma",
			title            = "First Morning on the Road",
			subtitle         = "One Tea Brick, Five Wen, and Little Crane's List",
			body             = "Spring mist clings to Qingxi Valley, cool enough to taste. Three quiet days after folding his leaky two-copper copyist awning in Qionglai, sixty-one-year-old Lao Gu shoulders a bamboo carrying pole, one hometown tea brick, and five final copper wen. Wrapped in oiled cloth sits Xiao-He's chipped clay cup; tucked inside his battered Analects rests a flat paper crane and his son's margin list of mountain teas climbing north toward Red-Cliff Ferry and Snow-Gate.",
			analects_closing = "The first steep wakes the bitter leaf and is poured away in haste; only in the second steep does the mountain open its sweetness.",
		},
		{
			id               = "early_wine",
			title            = "A Warm Bed, An Empty Dawn",
			subtitle         = "Secret Early Ending - Sold Your Only Tea Brick",
			body             = "Lao Gu trades his lone Qionglai tea brick for warm huangjiu wine, soft cotton quilts, and one night free of ridge frost. At sunrise the inn brazier is grey ash, his bamboo baskets hang light as reeds, and Xiao-He's chipped clay cup remains wrapped in oiled cloth beside a cold kettle -- the long road north toward Red-Cliff Ferry and Snow-Gate waking without a single leaf left to steep.",
			analects_closing = "He who drinks his seed-grain before the morning pass opens buys one sweet dream and wakes to a cold stove and an unfinished promise.",
		},
		{
			id               = "righteous_peddler",
			title            = "The Righteous Peddler",
			subtitle         = "Demo Finale - A Thousand Cups, One Hearth",
			body             = "Old Gu's dented clay kettle never filled a silver chest, yet when cold rain sweeps Qingxi Valley, someone always shelters his bench. Iron-Back Gao drops dry pinewood; Xu Wenyuan brushes a clean wooden sign; young Lin Cheng walks past without opening his tally book. Beside the coals sits Xiao-He's chipped clay cup, warm in the mist as Lao Gu turns his pole north toward Red-Cliff Ferry and Snow-Gate.",
			analects_closing = "Coarse leaf and clear water still hold deep joy -- bitterness passes at the lip, and honest huigan carries an old copyist across a thousand li.",
		},
		{
			id               = "velvet_merchant",
			title            = "The Velvet-Tongued Merchant",
			subtitle         = "Demo Finale - Full Chest, Empty Bench",
			body             = "After thirty winters copying receipts for two copper a sheet, silver at last crowds Gu Fuyuan's chest and his bows glide smooth as Ya'an silk. Yet dusk brings dust to his guest bench, and Xiao-He's chipped clay cup stays wrapped deep in his trunk where he need not look at its rim. Down the lane, porters huddle around a dented pot sharing one coarse bowl, their laughter drifting north toward Red-Cliff Ferry.",
			analects_closing = "Honey on the rim draws a buyer once; only when the kettle cools does a wealthy man taste how lonely a heavy purse can be.",
		},
		{
			id               = "confucian_merchant",
			title            = "The Rushang (Confucian Merchant)",
			subtitle         = "Demo Finale - Virtue and Craft in Balance",
			body             = "One fair wen on level scales, ten seasons of returning guests. With the quiet steadiness of a lifelong village copyist, Lao Gu weighed every mountain leaf cleanly from Qionglai mist to Qingxi stone bridge. Honest copper now steadies his pole, Xiao-He's chipped cup and flat paper crane travel in pride beside the stove, and caravans bound north for Red-Cliff Ferry and Snow-Gate call for Uncle Gu's patient second steep by name.",
			analects_closing = "The gentleman sets righteousness before gain; the wise tea peddler brews so cleanly that the sweetness of one rises inside the other.",
		},
		{
			id               = "unlicensed_ghost",
			title            = "Ghost of the Tea Horse Road",
			subtitle         = "Demo Finale - Keeper of Valley Secrets",
			body             = "One bamboo carrying pole, Xiao-He's margin-stained Analects, and not a single vermilion seal in the Qing county register. Slipping past tollgates by goat tracks, twin river lanterns, and quiet nods from porters, Old Gu is mountain fog to yamen clerks and a warm stove to every tired traveler. With Little Crane's chipped clay cup wrapped safe in oiled hemp, his singing kettle steals north toward Red-Cliff Ferry and Snow-Gate.",
			analects_closing = "The Master prized a rectified name on the register, yet the sweetest second steep belongs to an old copyist walking free beyond the taxman's roll.",
		},
	}
	append(&g.endings, ..fallback[:])
}

@(private)
load_events :: proc(g: ^Game_State) {
	if load_json_array(g, "data/events.json", &g.events, "roadside events") {
		return
	}
	append(&g.events, Roadside_Event{
		id             = "ev_rain_mule",
		title          = "Sudden Mountain Squall",
		speaker        = "Soaked Ya'an Muleteer",
		hat_style      = "douli",
		voice_pitch    = 0.86,
		hail_line      = "Uncle! Wait a step -- rain is breaking over the ridge, spare a word!",
		opening_line   = "Aiya, Uncle -- catch my breath a second! Black cloud rolled clean off the pass, and the bamboo matting over my Ya'an bricks just tore clean down the seam!",
		body           = "The soaked muleteer wipes rain from his brow and clasps his palms: 'Brother, spare an oilcloth and one hot bowl? One more downpour and my whole load of bricks turns to mildew!'",
		opt_a_label    = "Share hot tea and spare oilcloth",
		opt_a_result   = "'Charcoal in the snow, Uncle Gu!' He cups the steaming bowl in both palms and sketches a dry shelter cave on the path ahead with a wet twig.",
		opt_a_copper   = -2,
		opt_a_yi       = 3,
		opt_a_li       = -1,
		opt_a_tea_id   = "",
		opt_a_tea_cups = 0,
		opt_a_cakes    = 0,
		opt_b_label    = "Charge double for cloth and tea",
		opt_b_result   = "'Aiya... even mountain rain has a price, eh?' He sighs and cuts 4 wen from his belt string before hurrying back to his shivering mules.",
		opt_b_copper   = 4,
		opt_b_yi       = -2,
		opt_b_li       = 3,
		opt_b_tea_id   = "",
		opt_b_tea_cups = 0,
		opt_b_cakes    = 0,
	})
}

@(private)
load_world_props :: proc(g: ^Game_State) {
	_ = load_json_array(g, "data/world_props.json", &g.world_props, "world props")
}

ending_gallery_index :: proc(ending_id: string) -> int {
	switch ending_id {
	case "early_wine":         return 0
	case "righteous_peddler":  return 1
	case "velvet_merchant":    return 2
	case "confucian_merchant": return 3
	case "unlicensed_ghost":   return 4
	}
	return -1
}

find_tea_index_by_id :: proc(g: ^Game_State, id: string) -> int {
	for t, i in g.teas {
		if t.id == id {
			return i
		}
	}
	return 0
}

find_secret_index_by_id :: proc(g: ^Game_State, id: string) -> int {
	for s, i in g.secrets {
		if s.id == id {
			return i
		}
	}
	return -1
}

find_ending_index_by_id :: proc(g: ^Game_State, id: string) -> int {
	for e, i in g.endings {
		if e.id == id {
			return i
		}
	}
	return -1
}
