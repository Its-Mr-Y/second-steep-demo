# Second Steep — Act I Public Demo

**A Mid-Qing China (~1740s) story-driven traveling tea merchant RPG built from scratch in Odin + SDL3 GPU (Direct3D 12) + custom HLSL SM6.0 shaders.**

> *"The first steep wakes the bitter leaf and is poured away in haste; only in the second steep does the mountain open its sweetness."*

You play as **Lao Gu (*Gu Fuyuan*, age 61)** — a poor village letter-writer from Qionglai who steps onto the Tea Horse Road carrying his last five copper, one coarse tea brick, a battered margin-annotated copy of *The Analects*, and his late son **Xiao-He's ("Little Crane")** cloth-wrapped chipped clay cup. Brew mountain teas across Qingxi Mist-Valley, weigh Confucian righteousness (**Yi**) against worldly profit (**Li**), adopt wandering cats along the road, and carry travelers' stories north.

![Second Steep — v0.2.0 Act I Demo Showcase](docs/demo_showcase.png)

![Second Steep — A Tea Horse Road Pilgrimage](docs/world_showcase.png)

---

## Play the Windows Demo (`v0.2.0-demo` · ~57.5 MB · Zero Dependencies)

1. Download **`SecondSteep_Demo.zip`** from the [**Latest Release**](https://github.com/Its-Mr-Y/second-steep-demo/releases/latest).
2. Extract the `.zip` folder anywhere on Windows 10/11 (Direct3D 12 GPU required).
3. Double-click **`SecondSteep_Demo.exe`** and play!

---

## What's New in `v0.2.0-demo`
* **Visual & Material Overhaul:** Procedural Mid-Qing architecture and terrain now pair with CC0 Poly Haven PBR material arrays, wind-swaying foliage, 64-bone skinned characters & wildlife (Quaternius CC0), antique ceramic/brass hero vessels, and signature moving-silk *Chowder* textile accents.
* **Emotional Storytelling & Musical Character Voices:** Overhauled companion conversations, Lao Gu empathy replies, unlocked **Xiao-He tea margin notes** in *The Analects*, and effortless musical character voices.
* **Wandering Cats & Road Whimsy:** Befriend wandering cats around your tea stall, spot Sika deer in the hills, try riverside fishing, and jump/climb with Lao Gu's updated gait.
* **Smoother Pacing & Soak-Tested Stability:** Tuned Act I progression and economy, cleaner Xuan mulberry-paper HUD, and verified across automated Monte Carlo playthrough soak runs.

---

## Highlights in the Act I Demo
* **3 Live Hand-Painted Art Styles (Toggle Anytime):** Press **`F1`** (*Living Shan-Shui*), **`F2`** (*Selective-Color Sumi-e Ink Wash*), or **`F3`** (*Qing Woodblock Print*).
* **Tactile First-Person Tea Ceremony & Push-Your-Luck Second Steep:** Watch live kettle temperature stages (fan embers with **`F`**), track your water jug cup-by-cup, pair steamed osmanthus **Tea Cakes (`C`)**, light **Sandalwood Incense (`I`)**, and hold-and-release **`SPACE` / Left-Click** inside the golden crest. Press **`Q`** after Steep 1 to gamble 1 extra water on a tighter **Second Steep** crest for bigger rewards — or over-steep into bitter leaves.
* **Roadside Encounters & Act I Companions:** Travelers approach Lao Gu on the road for face-to-face conversations, while recurring souls (**Old Iron-Back Gao**, **Xu Wenyuan**, and **Clerk Lin Cheng**) remember your generosity, share rumors, and gift 3D keepsakes that physically mount to your tea stall.
* **Real-Time Synthesized Chinese Chamber Audio:** Zero-heap stereo physical modeling (*Guzheng*, bowed *Erhu*, bamboo *Xiao/Dizi*, *Bianqing* stone chimes, *Guqin*, *Pipa*), weather-reactive rain, footsteps, and Xiao-He's 5-note lullaby motif.
* **Act I Journey Ledger & Cozy Free-Roam:** Unlock the Northern Pass to finish the Act I Demo and earn your **Act I Journey Ledger**, then press **`Enter`** to keep brewing and exploring Qingxi Valley.

---

## Controls (Keyboard + Mouse)
Most buttons, choice cards, and shop rows can be **clicked directly with the mouse** or triggered with single-key shortcuts:

* **Global:** `F1`–`F3` Switch Art Style · `F11` Fullscreen · `F12` Save PNG Screenshot · `J` Travel Journal & Xiao-He's *Analects* · `M` Caravan Map · `ESC` Pause & Settings
* **Exploring (3rd-Person):**
  * `W A S D` Walk · `Left Shift` Hurry · `SPACE` Jump
  * **Captured Mouse** (or `Q` / `Left` / `Right`) Look & Orbit camera
  * `E` Interact / Preview & Confirm Tea Stall / Refill Spring Water / Inspect Secrets / Speak with travelers
  * `X` Pack Up Stall · `R` Make Roadside Camp (Sleep) · `F` Smuggler's Track (at Northern Pass with 4+ secrets)
* **Brewing Counter (1st-Person):**
  * **Hold `SPACE` or Left-Click, Release in Gold:** Brew Steep 1 or Push-Your-Luck Steep 2
  * `1` / `2` / `3` (or Click) Analects Pricing & Story Choices
  * `Q` Arm Push-Your-Luck **Second Steep** · `C` Plate Steamed **Tea Cake** · `I` Light **Sandalwood Incense** · `F` Fan Brazier Embers
  * `1`–`9` / `[` / `]` / Mouse Wheel Switch Tea Leaf (while idle) · `A` / `D` Switch Customer Seat · `E` / `ESC` Stand Up

---

## Credits & Open Source Snapshot

The `v0.2.0-demo` Windows binary release is built from the latest private full-game repository (Acts I–V). The source files committed in this repository preserve the earlier `v0.1.0` Act I open-source snapshot for reference.

External textures and models bundled in `v0.2.0-demo` are **CC0 1.0 Public Domain** (see `assets/CREDITS_CC0.txt` inside the zip):
* **PBR Material Textures & Antique Ceramic/Brass Vessels:** [Poly Haven](https://polyhaven.com/) (CC0 1.0)
* **Stylized Rigged Characters, Wildlife, Nature & Village Props:** [Quaternius](https://quaternius.com/) (CC0 1.0)

---

*Act I Public Demo — Full 5-province pilgrimage (Qingxi Mist-Valley, Red-Cliff River Ferry, Ya'an Monsoon Lantern Market, Cloud-Ladder Gorge & Snow-Gate Shrine) currently in development. Feedback & bug reports welcome in [Issues](https://github.com/Its-Mr-Y/second-steep-demo/issues) or [Discord](https://discord.gg/4vnbqaAFzq).*
