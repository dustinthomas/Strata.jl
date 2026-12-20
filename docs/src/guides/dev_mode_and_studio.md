```@meta
CurrentModule = Strata
```

# Engineer Dev Mode, Visual Designer & Studio

Strata ships built-in introspection and authoring tools: press **`F12`** in any `run_app!` window to open **Engineer Dev Mode**, or launch **Strata Studio** (`./run.sh studio`) for IDE editing, visual `.sgui` design, and remote live attach.

---

## Window performance panel

Press **F9** in a native Strata window to show or hide its performance panel.
It starts hidden and works independently in each window, including secondary
windows, live editing and the standalone demo. Apps using `run_app!` or
`WindowManager` need no setup. F12 still controls Dev Mode.

- **Frame rate** measures how often the window presents frames, including idle waits.
- **RAM** shows resident memory for the entire process in MiB.
- **Alloc peak** shows the largest number of Julia heap bytes allocated between
  two consecutive presentations during the sample. Other windows and background
  work in the same process can contribute.

Samples update on presentation roughly every half second. A dash indicates
a pending or unavailable reading. The panel leaves idle waiting enabled.

## 1. Engineer Dev Mode (`F12` Overlay)

**Concept:** [`DevState`](@ref) overlays a live node inspector, pixel rulers (`R`), grid overlay (`G`), box-model padding visualization, and live dev-knob sliders directly on top of your running app (`0 B/frame` when closed).

```julia
# Dev Mode activates automatically in run_app! on F12,
# or can be driven explicitly via Strata.Dev.DevState():
dev = Strata.Dev.DevState()
dev.enabled = true
dev.show_grid = true
dev.show_rulers = true
dev.show_padding = true
dev.selected_node = 4
```

![Engineer Dev Mode (F12) Overlay](../assets/manual/guide_dev_overlay.png)

**Key Takeaways:**
- Toggle **Pick / Mask App Input** to inspect hover boxes and nudge layout offsets (`-X`/`+X`, `-Y`/`+Y`) without triggering underlying app buttons.

---

## 2. Visual `.sgui` Designer (Edit & Play Modes)

**Concept:** Author layouts visually in Strata Studio's **Design** mode (`DesignerState`), toggle between **Edit** and live **Play** preview, save to `.sgui`, and generate clean Julia code via [`design_generate_julia`](@ref).

<div class="sg-grid-2">

![Visual Designer Edit Canvas](../assets/manual/guide_designer_edit.png)

![Visual Designer Live Play Preview](../assets/manual/guide_designer_play.png)

</div>

**Key Takeaways:**
- `.sgui` files serialize declaratively ([`sgui_save_file`](@ref) / [`sgui_load_file!`](@ref)) and compile to zero-allocation Julia `render_*!` functions.
- Both **Design** and **Attach** workspaces in Studio feature draggable split resize bars (`begin_split!`) so you can resize Palette, Canvas, Codegen, Live Tree, and Knobs panels freely.

---

## 3. Strata Studio IDE & Remote Live Attach

**Concept:** Strata Studio combines a workspace tree, syntax-highlighted [`ui_code_editor!`](@ref) ([`CodeBuffer`](@ref)), HSV theme inspector, and a TCP **Remote Live Attach** client (`DevProtocol`) that connects to any running trimmed binary (`127.0.0.1:9449`) to inspect its layout tree and tweak [`DevKnobEntry`](@ref) / [`DevKnobTable`](@ref) values live.

<div class="sg-grid-2">

![Strata Studio IDE Mode](../assets/manual/app_studio.png)

![Strata Studio Remote Live Attach](../assets/manual/guide_studio_attach.png)

</div>

```bash
./run.sh studio   # Launch Strata Studio
```

**Key Takeaways:**
- Use `Attach` mode in Studio to inspect `juliac --trim=safe` production binaries without recompiling.
- Targets wired with `run_app!(...; dev_slot_scene = ...)` and [`dev_slot!`](@ref) (like `ProcessHMI`) accept live widget hot-injection directly from Studio via **Push Target** / **Push Design** (and **Clear Target**) at `0 B/frame`.
