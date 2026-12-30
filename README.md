# Second Steep — Act I Public Demo

**A Mid-Qing China (~1740s) story-driven traveling tea merchant 3D RPG built from scratch in Odin + SDL3 GPU (Direct3D 12) & WebGPU (Browser) + custom HLSL / WGSL shaders.**

> *"The first steep wakes the bitter leaf and is poured away in haste; only in the second steep does the mountain open its sweetness."*

You play as **Lao Gu (*Gu Fuyuan*, age 61)** — a poor village letter-writer from Qionglai who steps onto the Tea Horse Road carrying his last five copper, one coarse tea brick, a battered margin-annotated copy of *The Analects*, and his late son **Xiao-He's ("Little Crane")** cloth-wrapped chipped clay cup. Brew mountain teas across **Qingxi Mist-Valley** and **Pine-Mist Road**, weigh Confucian righteousness (**Yi**) against worldly profit (**Li**), adopt your stall cat **Cha-Bao**, and carry travelers' stories north.

![Second Steep — Act I Demo Showcase](docs/demo_showcase.png)

![Second Steep — A Tea Horse Road Pilgrimage](docs/world_showcase.png)

---

## Play in Your Browser (WebGPU · Zero Download)

Play the exact same `v0.3.0-demo` Act I build directly in a desktop WebGPU browser (Chrome, Edge, Brave, or Safari):

* **Direct Web Host:** [mr-y.dev/second-steep/](https://mr-y.dev/second-steep/)
* **OpenGame:** [opengame.io/g/q3cjjh5ckw](https://opengame.io/g/q3cjjh5ckw)
* **itch.io:** [its-mr-y.itch.io/second-steep](https://its-mr-y.itch.io/second-steep)

## Play the Windows Demo (`v0.3.0-demo` · ~65.5 MB · Zero Dependencies)

1. Download **`SecondSteep_Demo.zip`** from the [**Latest Release**](https://github.com/Its-Mr-Y/second-steep-demo/releases/latest).
2. Extract the `.zip` folder anywhere on Windows 10/11 (Direct3D 12 GPU required).
3. Double-click **`SecondSteep_Demo.exe`** and play!

---

## What's New in `v0.3.0-demo`
* **Tea Brewing & Tutorial Overhaul:** Rebuilt Old Lu's interactive Cup #1 walkthrough with exact highlight alignment, restored the golden cup fill zone with overfill feedback (never wasting extra water), diversified tea heat and pour-height pairings across all four quadrants, compacted stocked teas sequentially (`1`–`N`), and added selectable tea-cake provisions (`V` or counter `<` / `>` arrows).
* **Major Geometry & Performance Cut (`-52.7%` Triangles):** Cut procedural world geometry by over half while keeping full Mid-Qing silhouettes, alongside big reductions to shared props, waterfalls, carts, and cats for smoother framerates on both desktop and WebGPU.
* **Camera, Movement & Pine-Mist Road Polish:** Upgraded 3rd-person building collision with a 5-ray frustum sweep, unlocked the Handcart (with trailer-hitch tow kinematics) and the 100m **Pine-Mist Road** in the Act I Demo, smoothed the village-to-road transition with an ink-wash fade and grounded southern valley hills, and improved wind-advected valley mist.
* **Story, Journal & UI Scaling:** Rewrote the 3-slide opening prologue and Act I dialogue for clean continuity, added resizable UI scaling (`75%`–`130%` via `-` / `=` or the Pause Menu), added a dedicated **Road Rumors** journal tab (`1`–`5`), softened drowsy mode with a daytime tea-brewing hint, and polished Chinese chamber audio and SFX headroom across the game.
* **Soak-Tested Stability:** Verified across 74/74 automated Full & Demo unit/regression tests and headless Monte Carlo playthrough soaks.

---

## Highlights in the Act I Demo
* **3 Live Hand-Painted Art Styles (Toggle Anytime):** Press **`F1`** (*Living Shan-Shui*), **`F2`** (*Selective-Color Sumi-e Ink Wash*), or **`F3`** (*Qing Woodblock Print*).
* **Tactile First-Person Tea Ceremony & Twin-Koi Swirl Brewing:** Tend your charcoal brazier (`F`), adjust pour height and kettle temperature, hold **`SPACE` / Left-Click** to fill into the golden band, guide the **twin golden koi** swirl as real 3D tea leaves unfurl, pair steamed **Tea Cakes (`C`, cycle with `V`)**, light **Sandalwood Incense (`I`)**, or gamble on a tighter **Second Steep (`Q`)**.
* **Roadside Encounters, Stall Cat & Act I Companions:** Travelers approach Lao Gu for face-to-face conversations while **Old Iron-Back Gao**, **Xu Wenyuan**, and **Clerk Lin Cheng** remember your choices, share road rumors, and gift 3D keepsakes that mount to your stall — with your stall cat **Cha-Bao** keeping you company.
* **Real-Time Synthesized Chinese Chamber Audio:** Zero-heap stereo physical modeling (*Guzheng*, bowed *Erhu*, bamboo *Xiao/Dizi*, *Bianqing* stone chimes, *Guqin*, *Pipa*), weather-reactive rain, footsteps, and Xiao-He's 5-note lullaby motif.
* **Act I Journey Ledger & Cozy Free-Roam:** Cross the Northern Pass onto Pine-Mist Road to reach the Act I Demo finale card and **Act I Journey Ledger**, then continue exploring and brewing across Qingxi Valley.

---

## Controls (Keyboard + Mouse)
Most buttons, choice cards, and shop rows can be **clicked directly with the mouse** or triggered with single-key shortcuts:

* **Global:** `F1`–`F3` Switch Art Style · `-` / `=` UI Scale (`75%`–`130%`) · `F11` Fullscreen · `F12` Save PNG Screenshot · `J` Travel Journal & *Analects* (Tabs `1`–`5`, incl. Road Rumors) · `M` Caravan Map · `ESC` Pause & Settings
* **Exploring (3rd-Person):**
  * `W A S D` Walk · `Left Shift` Hurry · `SPACE` Jump
  * **Captured Mouse** (or `Q` / `Left` / `Right`) Look & Orbit camera · Mouse Wheel Zoom
  * `E` Interact / Preview & Confirm Tea Stall / Refill Spring Water / Forage / Inspect Secrets / Speak with travelers
  * `X` Pack Up Stall · `R` Make Roadside Camp (Sleep at dusk/night) · `F` Smuggler's Track (at Northern Pass with 4+ secrets)
* **Brewing Counter (1st-Person):**
  * `F` Fan Brazier Embers · **Hold `SPACE` or Left-Click** Pour into Gold Band · **Move Mouse** Follow Twin-Koi Swirl
  * `1` / `2` / `3` (or Click) Analects Pricing & Story Choices · `T` Brew & Sip Your Own Cup
  * `Q` Arm Push-Your-Luck **Second Steep** · `C` Plate **Tea Cake** · `V` Cycle Tea-Cake Provision · `I` Light **Sandalwood Incense**
  * `1`–`N` / `[` / `]` / Mouse Wheel Switch Stocked Tea (while idle) · `A` / `D` Switch Customer Seat · `E` / `ESC` Stand Up

---

## Credits & Open Source Snapshot

The `v0.3.0-demo` Windows and WebGPU binary releases are built from the latest private full-game repository (Acts I–VI). The source files committed in this repository preserve the earlier `v0.1.0` Act I open-source snapshot for reference.

External textures and models bundled in `v0.3.0-demo` are **CC0 1.0 Public Domain** (see `assets/CREDITS_CC0.txt` inside the zip):
* **PBR Material Textures & Antique Ceramic/Brass Vessels:** [Poly Haven](https://polyhaven.com/) (CC0 1.0)
* **Stylized Rigged Characters, Wildlife, Nature & Village Props:** [Quaternius](https://quaternius.com/) (CC0 1.0)

---

*Act I Public Demo — Full 6-Act / 13-Zone pilgrimage (Qingxi Mist-Valley, Red-Cliff River Ferry, Ya'an Monsoon Lantern Market, Cloud-Ladder Gorge, Frost-Cedar Relay Post & Snow-Gate Summit Shrine) currently in development. Feedback & bug reports welcome in [Issues](https://github.com/Its-Mr-Y/second-steep-demo/issues) or [Discord](https://discord.gg/4vnbqaAFzq).*
