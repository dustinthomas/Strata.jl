```@meta
CurrentModule = Strata
```

# Scientific Plots, Heatmaps & Data UI

Strata provides zero-allocation scientific plotting (`Plot v3`/`v4`), perceptual colormap heatmaps, virtualized sortable tables, tree views, HSV color pickers, syntax-highlighted code editors, and file dialogs.

---

## 1. Plot v3: Dual-Y, Markers & Linked C1/C2 Cursors

**Concept:** Configure [`PlotConfig`](@ref) with `y2_label` and [`PlotMarker`](@ref) thresholds, bind series with `y_axis = 0x01` for the secondary Y-axis, and attach a [`PlotLinkGroup`](@ref) for synchronized `C1`/`C2` delta cursors.

```julia
xs = collect(0.0:0.1:20.0)
y1 = [sin(x) * exp(-0.05 * x) + 1.2 for x in xs]
y2 = [25.0 + 40.0 * (1.0 - exp(-0.15 * x)) for x in xs]

s1 = PlotSeriesView(xs, y1, rgba(56, 189, 248); label = "Signal (V)", y_axis = 0x00, stroke_w = 2.5f0)
s2 = PlotSeriesView(xs, y2, rgba(245, 158, 11); label = "Temp (C)", y_axis = 0x01, stroke_w = 2.5f0)

cfg = PlotConfig(;
    x_label = "Time (s)", y_label = "Amplitude (V)", y2_label = "Temp (C)",
    markers = [PlotMarker(0x01, 1.5; color = rgba(239, 68, 68), label = "Limit")],
)
ps = PlotState()
lg = PlotLinkGroup(; cursors_enabled = true, c1_x = 4.2, c2_x = 12.6)

begin_panel!(ui, "Plot v3: Dual-Y & Linked C1/C2 Cursors"; padding = Edges(14.0f0), gap = 8.0f0, weight = 1.0f0)
    ui_plot!(ui, widget_id("gp_v3"), ps, [s1, s2], cfg; weight = 1.0f0, link = lg)
end_container!(ui)
```

![Plot v3 Dual-Y & Linked C1/C2 Cursors](../assets/manual/guide_plot_v3.png)

**Key Takeaways:**
- Preallocate the series `Vector{PlotSeriesView}` outside the frame loop to keep [`ui_plot!`](@ref) at `0 B/frame`.
- `PlotLinkGroup` synchronizes zoom/pan X-ranges and `C1`/`C2` measurement cursors across multiple stacked plots.

---

## 2. Live Streaming Strip Chart (`StripBuffer`)

**Concept:** [`StripBuffer`](@ref) is a fixed-capacity ring buffer for real-time telemetry. Push samples with [`strip_push!`](@ref) and obtain a zero-copy [`PlotSeriesView`](@ref) via [`strip_view`](@ref).

```julia
sb1 = StripBuffer(256)
sb2 = StripBuffer(256)
# Inside step_fn / render loop:
strip_push!(sb1, t, sin(t * 2.0) + 0.25 * cos(t * 5.0))
strip_push!(sb2, t, 0.7 * cos(t * 1.5))

v1 = strip_view(sb1, rgba(56, 189, 248); label = "Sensor A")
v2 = strip_view(sb2, rgba(52, 211, 153); label = "Sensor B")
ui_plot!(ui, widget_id("gp_strip"), ps, [v1, v2], cfg; weight = 1.0f0)
```

![Live Streaming StripBuffer Video](../assets/manual/streaming_strip_plot.mp4)

**Key Takeaways:**
- [`strip_push!`](@ref) and [`strip_view`](@ref) perform zero heap allocations once the `StripBuffer` is initialized.

---

## 3. Perceptual Colormap Heatmaps (`ui_heatmap!`)

**Concept:** Create a [`HeatmapState`](@ref) with one of the built-in perceptual colormaps (`CMAP_VIRIDIS`, `CMAP_INFERNO`, `CMAP_PLASMA`, `CMAP_GRAYSCALE`), update its `Texture2D` via [`update_heatmap!`](@ref), and display it with [`ui_heatmap!`](@ref).

```julia
mat = [sin(x * 0.18) * cos(y * 0.18) + 0.3 * sin((x + y) * 0.12) for y in 1:48, x in 1:48]
hs1 = HeatmapState(48, 48; cmap = CMAP_VIRIDIS);   update_heatmap!(hs1, mat)
hs2 = HeatmapState(48, 48; cmap = CMAP_INFERNO);   update_heatmap!(hs2, mat)
hs3 = HeatmapState(48, 48; cmap = CMAP_PLASMA);    update_heatmap!(hs3, mat)
hs4 = HeatmapState(48, 48; cmap = CMAP_GRAYSCALE); update_heatmap!(hs4, mat)

begin_grid!(ui, 2; gap = 12.0f0, weight = 1.0f0)
    ui_heatmap!(ui, widget_id("hm_v"), hs1, mat; title = "CMAP_VIRIDIS", height = 180.0f0)
    ui_heatmap!(ui, widget_id("hm_i"), hs2, mat; title = "CMAP_INFERNO", height = 180.0f0)
    ui_heatmap!(ui, widget_id("hm_p"), hs3, mat; title = "CMAP_PLASMA", height = 180.0f0)
    ui_heatmap!(ui, widget_id("hm_g"), hs4, mat; title = "CMAP_GRAYSCALE", height = 180.0f0)
end_container!(ui)
```

![Perceptual Colormap Heatmaps](../assets/manual/guide_heatmaps.png)

**Key Takeaways:**
- Hovering over [`ui_heatmap!`](@ref) automatically populates `hs.hover_row`, `hs.hover_col`, and `hs.hover_val`.

---

## 4. Tables, Tree Views, Color Picker & Code Editor

**Concept:** Combine [`begin_table!`](@ref) / [`table_row!`](@ref), [`begin_tree_node!`](@ref) / [`ui_tree_leaf!`](@ref), [`ui_color_picker!`](@ref), and [`ui_code_editor!`](@ref) for full desktop engineering tools.

```julia
cols = [TableColumn("Mass"; width = 80.0f0, mono = true), TableColumn("Species"; weight = 1.0f0), TableColumn("Torr"; width = 110.0f0, mono = true)]
trows = [["2", "H2", "1.2e-8"], ["18", "H2O", "4.5e-7"], ["28", "N2", "8.1e-8"]]
tst = TableState(; sort_col = Int32(2))

vis = begin_table!(ui, widget_id("gd_tbl"), tst, cols, length(trows); weight = 1.0f0)
for ri in vis
    table_row!(ui, widget_id("gd_tbl"), tst, ri, trows[ri], cols)
end
end_table!(ui, length(trows), vis)

open_r, _ = begin_tree_node!(ui, widget_id("gd_t1"), "src"; default_open = true)
if open_r
    ui_tree_leaf!(ui, widget_id("gd_t2"), "types.jl"; selected = true)
    end_tree_node!(ui)
end

ui_code_editor!(ui, widget_id("gd_ed"), cbuf; syntax = SYNTAX_JULIA, weight = 1.0f0)
ui_color_picker!(ui, widget_id("gd_cp"), cpick; width = 260.0f0, height = 150.0f0)
```

![Tables, Tree, ColorPicker & CodeEditor](../assets/manual/guide_data_widgets.png)

**Table v2 & Code Editor Highlights:**
- `begin_table!`, `table_row!`, and `end_table!` support `Shift+Click`/`Ctrl+Click` multi-row selection (`table_select_row!`, `table_is_row_selected`), automatic `…` ellipsis truncation with hover tooltips, right-click header column visibility toggles (`table_set_col_visible!`), and double-click inline cell editing (`editable = true` on `table_row!`).
- `ui_code_editor!` includes mouse click/drag/double-click/triple-click selection, `Ctrl+Arrow` word navigation, right-click edit context menus, and an in-editor `Ctrl+F`/`Ctrl+H` Find & Replace bar.

---

## 5. File Dialogs & CSV/PNG Export

**Concept:** Open modal file pickers with [`open_file_dialog!`](@ref) and [`ui_file_dialog!`](@ref), and export plots or framebuffers via [`export_plot_csv`](@ref) and [`export_png`](@ref).

```julia
fds = FileDialogState()
open_file_dialog!(fds; mode = FILE_DIALOG_OPEN, title = "Open RGA Scan", start_dir = "/data/scans", filter_ext = ".csv")
file_dialog_set_entries!(fds, [
    FileEntry("archive", true, 0),
    FileEntry("baseline_scan.csv", false, 48_120),
])
# Inside render_fn!:
ui_file_dialog!(ui, widget_id("gfd_dlg"), fds; width = 560.0f0, height = 380.0f0)
```

![File Dialog Modal](../assets/manual/guide_file_dialog.png)

**Key Takeaways:**
- `ui_file_dialog!` updates `fds.is_open` and stores the confirmed path in `fds.result_path`.

### Localize dialog controls

Construct one [`DialogLabels`](@ref) per language and pass it to file, input
and confirmation dialogs. The application supplies the title and prompt.
Existing `confirm_label` and `cancel_label` arguments override individual
actions. Switching label sets preserves widget IDs.

```julia
french = DialogLabels(; confirm = "Valider", cancel = "Annuler",
                      up = "Parent", open = "Ouvrir", save = "Enregistrer",
                      select = "Sélectionner", directory = "Dossier...",
                      filename = "Nom du fichier...")
open_file_dialog!(fds; title = "Ouvrir un rapport", start_dir = ".")

# During a frame
accepted, needs_scan = ui_file_dialog!(ui, widget_id("files"), fds; labels = french)
```

Use an atlas containing the translated glyphs. Check long labels at your
target densities. The label set supplies strings only. It does not select
fonts, shape text or change layout direction.
