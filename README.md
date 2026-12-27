# Second Steep — Act I Public Demo

**A Mid-Qing China (~1740s) story-driven traveling tea merchant RPG built from scratch in Odin + SDL3 GPU (Direct3D 12).**

> *"The first steep wakes the bitter leaf and is poured away in haste; only in the second steep does the mountain open its sweetness."*

You play as **Lao Gu (*Gu Fuyuan*, age 61)** — a poor village letter-writer from Qionglai who steps onto the Tea Horse Road carrying his last five copper, one coarse tea brick, a battered margin-annotated copy of *The Analects*, and his late son **Xiao-He's ("Little Crane")** cloth-wrapped chipped clay cup. Brew mountain teas across Qingxi Mist-Valley, weigh Confucian righteousness (**Yi**) against worldly profit (**Li**), and meet fellow travelers on the road north.

![Second Steep — Act I Public Demo Showcase](docs/demo_showcase.png)

![Second Steep — Living Shan-Shui Valley & Procedural Models](docs/world_showcase.png)

---

## Play the Windows Demo (3.7 MB — Zero Dependencies)

1. Download **`SecondSteep_Demo.zip`** from the [**Latest Release**](https://github.com/Its-Mr-Y/second-steep-demo/releases/latest).
2. Extract the `.zip` folder anywhere on Windows 10/11 (Direct3D 12 GPU required).
3. Double-click **`SecondSteep.exe`** and play!

---

## Highlights in the Act I Demo
* **Pure Procedural 3D World in Odin:** **14.5M+ procedural vertices / 19.8M triangles** with zero external `.glb`/`.obj` models — every terraced hillside, pagoda, arched stone bridge, spinning millhouse waterwheel, gnarled pine, waterfall, ceramic teapot, and Mid-Qing traveler is generated directly in Odin code.
* **3 Live Hand-Painted Art Styles (Toggle Anytime):** Press **`F1`** (*Living Shan-Shui*), **`F2`** (*Selective-Color Sumi-e Ink Wash*), or **`F3`** (*Qing Woodblock Print*).
* **Tactile First-Person Tea Ceremony & Push-Your-Luck Second Steep:** Watch your live kettle temperature (`76°C–98°C`, fan embers with **`F`**), track your water jug cup-by-cup, and hold-and-release **`SPACE` / Left-Click** in the golden crest. Press **`Q`** after Steep 1 to gamble 1 extra water on a tighter **Second Steep** golden crest for big rewards — or over-steep into bitter leaves.
* **Tangible Roadside Encounters & Act I Companions:** Travelers run up to Lao Gu on the road bearing a floating **`務`** seal for voiced face-to-face conversations, while three recurring Act I souls (**Old Iron-Back Gao**, **Xu Wenyuan**, and **Clerk Lin Cheng**) remember your generosity, share rumors, and gift 3D keepsakes that physically mount to your tea stall.
* **Procedural *Guzheng* Soundscape & Xiao-He's Lullaby:** Synthesized continuous mountain wind, river/waterfall murmur, charcoal crackle, blue-hour rain, plucked silk *guzheng* chamber phrases, and Xiao-He's 5-note lullaby when opening his margin notes in **`[J]`**.
* **5 Unlockable Act I Endings & Cozy Free-Roam:** Unlock the Northern Pass to earn your **Act I Journey Ledger**, then keep brewing in Qingxi Valley or chase all 5 endings.

---

## Controls (Keyboard + Clickable UI)
Most buttons, choice cards, and shop rows can be **clicked directly with the mouse** or triggered with clean single-key shortcuts:

* **Global:** `F1`–`F3` Switch Art Style · `F11` Fullscreen · `F12` Save PNG Screenshot · `J` Travel Journal & Xiao-He's *Analects* · `ESC` Pause / Settings / Controls
* **Exploring (3rd-Person):**
  * `W A S D` Walk (elder pace — slower while carrying your tea rig) · `Left Shift` Hurry
  * **Mouse Drag** or `Q` / `Left` / `Right` Orbit camera (including low-angle grass views)
  * `E` Interact / Preview & Confirm Tea Stall (`E` confirm, `ESC` cancel) / Speak with **`務`** road travelers
  * `X` Pack Up Stall · `R` Make Roadside Camp (Sleep) · `F` Smuggler's Track (at Northern Pass with 4+ secrets)
* **Brewing Counter (1st-Person):**
  * **Hold `SPACE` or Left-Click, Release in Gold:** Brew Steep 1 or Push-Your-Luck Steep 2
  * `1` / `2` / `3` Analects Pricing & Dialogue Choices (or click any choice card)
  * `Q` Arm Push-Your-Luck **Second Steep** · `R` Pair Steamed **Tea Cake** · `F` Fan Kettle Embers
  * `1–9` or `[` / `]` Switch Tea Leaf (while idle) · `A` / `D` Switch Customer Seat (Wooden Handcart) · `E` / `ESC` Stand Up
* **Roadside Encounters & Tax Patrol:** `SPACE` / Click Continue · `1`–`4` (or click) Choose Response · `ESC` Step Back

---

## Building From Source (Windows + Odin + DXC)

Requires [Odin](https://odin-lang.org/) (with bundled `vendor:sdl3`), `SDL3.dll`, and Windows SDK `dxc.exe` for HLSL SM6.0 shaders:

```powershell
odin test .              # Run all 16 unit tests (world, brewing, collision, pathing, save, UTF-8)
.\build.bat run          # Compile HLSL shaders + Odin (debug) and launch
.\build.bat release      # Optimized release build (-o:speed -> SecondSteep.exe)
.\package_demo.bat       # Build release & package standalone SecondSteep_Demo.zip
```

## Architecture
* **Odin Engine:** `main.odin`, `types.odin`, `world.odin`, `mesh.odin`, `mesh_architecture.odin`, `mesh_characters.odin`, `mesh_nature.odin`, `mesh_props_teaware.odin`, `renderer.odin`, `textures.odin`, `audio.odin`, `font_ttf.odin`, `font_data.odin`, `ui_scroll.odin`, `data_loader.odin`, `save.odin`, `screenshot_tour.odin`
* **Custom HLSL SM6.0 Shaders (`shaders/`):** `shadow.hlsl`, `world.hlsl`, `bloom.hlsl`, `post.hlsl`, `ui.hlsl`
* **Data-Driven Content (`data/`):** `teas.json`, `travelers.json`, `companions.json`, `analects.json`, `analects_annotated.json`, `maxims.json`, `events.json`, `secrets.json`, `endings.json`, `world_props.json`

---

*Act I Public Demo — Full game (Acts II–V: Red-Cliff River Ferry, Ya'an Lantern Market, Cloud-Ladder Gorge & Snow-Gate Shrine) currently in private development.*
