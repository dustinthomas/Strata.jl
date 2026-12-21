```@meta
CurrentModule = Strata
```

# Layout & Widgets Cookbook

Strata uses a **flat 2-pass immediate-mode layout engine** (`measure` → `arrange`) paired with a retained `WidgetID` state store (`WidgetStateStore`), achieving `0 B/frame` steady-state allocations.

---

## 1. Layout Containers

**Concept:** Compose responsive interfaces with [`begin_hstack!`](@ref), [`begin_vstack!`](@ref), [`begin_grid!`](@ref), [`begin_form!`](@ref), [`begin_split!`](@ref), and virtualized [`begin_scroll!`](@ref) (`10,000+` rows via [`scroll_visible_range`](@ref)).

```julia
begin_vstack!(ui; gap = 8.0f0, padding = Edges(12.0f0), weight = 1.0f0)
    begin_split!(ui, widget_id("gc_split"); vertical = false, default_ratio = 0.46f0, weight = 1.0f0)
        begin_panel!(ui, "Form & 2-Column Grid"; weight = 1.0f0)
            begin_form!(ui; label_width = 110.0f0)
                begin_form_row!(ui, "Host")
                    ui_label!(ui, "127.0.0.1:9449"; mono = true)
                end_form_row!(ui)
                begin_form_row!(ui, "Sampling")
                    ui_slider!(ui, widget_id("gc_rate"), "", 60.0f0, 10.0f0, 120.0f0; width = 180.0f0)
                end_form_row!(ui)
            end_form!(ui)
            begin_grid!(ui, 2; gap = 8.0f0)
                ui_button!(ui, widget_id("gc_b1"), "Connect")
                ui_button!(ui, widget_id("gc_b2"), "Calibrate")
                ui_button!(ui, widget_id("gc_b3"), "Snapshot")
                ui_button!(ui, widget_id("gc_b4"), "Reset")
            end_container!(ui)
        end_container!(ui)
    split_second!(ui)
        begin_panel!(ui, "Virtualized ScrollArea (10,000 Rows @ 0 B/frame)"; weight = 1.0f0)
            vis = scroll_visible_range(ui, widget_id("gc_scroll"), 10_000, 24.0f0)
            begin_scroll!(ui, widget_id("gc_scroll"); weight = 1.0f0)
                first(vis) > 1 && ui_spacer!(ui; weight = 0.0f0, min_px = Float32(first(vis) - 1) * 24.0f0)
                for row in vis
                    push_id!(ui, Int32(row))
                    ui_label!(ui, "Row #" * string(row) * " — Telemetry Packet OK"; mono = true)
                    pop_id!(ui)
                end
                last(vis) < 10_000 && ui_spacer!(ui; weight = 0.0f0, min_px = Float32(10_000 - last(vis)) * 24.0f0)
            end_scroll!(ui)
        end_container!(ui)
    end_split!(ui)
end_container!(ui)
```

![Layout Containers Screenshot](../assets/manual/guide_containers.png)

**Key Takeaways:**
- [`scroll_visible_range`](@ref) restricts widget emission to only the visible viewport rows, keeping `10,000+` item lists at `0 B/frame`.
- `weight = 1.0f0` distributes remaining flex space along the parent container's main axis.

---

### Compose a responsive page

Choose dimensions in logical pixels. Reserve persistent UI first so an open
navigation rail can move the page into a narrower class. The four padding
values correspond to small, medium, large and wide. A single `Edges` value
works at every size.

```julia
cuts = Breakpoints(640f0, 1024f0, 1440f0)
rail = Edges(56f0, 0f0, 72f0, 88f0)
pads = (Edges(12f0), Edges(16f0, 24f0), Edges(24f0, 40f0), Edges(32f0, 64f0))
limits = SizeLimits(; min_width = 320f0, max_width = 1280f0)
begin_frame!(ui, viewport, dt)
page = begin_page!(ui, widget_id("content"); reserved = rail, padding = pads,
                   breakpoints = cuts, limits, overflow = PAGE_SCROLL)
ui_label!(ui, page.breakpoint >= BP_MEDIUM ? "Equipment overview" : "Equipment")
end_page!(ui)
end_frame!(ui, list)
```

The page is a direct child of the frame root. Its bounds describe the visible
body before scrollbar space. Use `PAGE_CLIP` for a fixed header and a separate
scrolling child, as in Meridian. Use `PAGE_SCROLL` for a single scrollable
column. Both clip input and rendering. Place persistent controls outside the
page. For a nested pane use `ui_breakpoint(ui, pane_id; breakpoints = cuts)`.

A painter can use the same geometry without building widgets. A preferred
width or height is clamped to the supplied limits. If a minimum cannot fit,
the available space wins. The content stays centered horizontally and top
aligned. Reuse the resolved rectangle for pointer tests.

```julia
page = page_geometry(viewport; reserved = rail, padding = pads, breakpoints = cuts, limits)
banner = constrained_rect(page.bounds, SizeLimits(; max_height = 48f0))
draw!(list, banner, Fill(rgba(30, 60, 90)))
hovered = hit_test(banner, pointer)
```

### Responsive grids

Use [`begin_responsive_grid!`](@ref) when a pane can change width. The grid
uses the width its parent assigns in the current frame. For example, three
240-pixel columns with two 12-pixel gaps and 8 pixels of padding on each side
fit at 760 logical pixels. At 759 pixels the same grid has two columns.

```julia
begin_responsive_grid!(ui; min_column_width = 240f0, max_columns = 4,
                       gap = 12f0, padding = Edges(8f0))
for channel in ("Pressure", "Flow", "Temperature", "Power")
    begin_card!(ui)
    ui_label!(ui, channel)
    end_card!(ui)
end
end_container!(ui)
```

Put the grid inside [`begin_scroll!`](@ref) if narrow layouts can exceed the
available height. Keep each cell's widget IDs stable when rows change.

### Changing the composition

Use [`ui_breakpoint`](@ref) for larger changes, such as showing an inspector
beside a plot. The viewport class is immediate. For a named pane, query under
the same ID scope that creates it. Its class follows the last resolved width
and starts at `BP_SMALL`. A class change schedules a follow-up frame even in
idle mode. Keep the pane mounted and let the parent assign its width.

```julia
pane = widget_id("workspace")
begin_hstack!(ui; id = pane, weight = 1f0)
ui_label!(ui, "Signal"; weight = 1f0)
if ui_breakpoint(ui, pane) >= BP_LARGE
    ui_label!(ui, "Inspector")
end
end_container!(ui)
```

### Span tracks and reflow a toolbar

Wrap a group of controls in [`begin_grid_cell!`](@ref) to share one cell.
A two-column group moves to the next row if only one track remains. In a
single-column grid it shrinks to one track. A normal child uses one track.

```julia
begin_responsive_grid!(ui; min_column_width = 300f0, max_columns = 3, gap = 12f0)
begin_grid_cell!(ui; span = 2)
begin_reflow!(ui; stack_below = 480f0, gap = 8f0)
ui_label!(ui, "Equipment"; weight = 1f0)
ui_button!(ui, widget_id("filter"), "Filters")
end_container!(ui)  # toolbar
end_container!(ui)  # two-track group
ui_label!(ui, "Maintenance queue")
end_container!(ui)  # grid
```

[`begin_reflow!`](@ref) measures the width its parent assigns after padding
in the current frame. At the threshold the children form a row. Below it
they stack in source order with their natural heights. A weight on a child
only divides the row's spare horizontal space. Use an inner stack to group
controls that must stay together.

A custom painter can use [`grid_columns`](@ref) and [`grid_cell_rect`](@ref)
to match the grid. Supply the row rectangle after padding, including its
chosen height. Indices start at one.

```julia
cols = grid_columns(row.w, 300f0; max_columns = 3, gap = 12f0)
region = grid_cell_rect(row, cols, 1; span = 2, gap = 12f0)
draw!(list, region, Fill(rgba(20, 42, 55)))
hovered = hit_test(region, pointer)
```

### Try the cooling loop dashboard

From the repository root, run `julia --project=. examples/responsive_dashboard.jl`.
Resize the window from 900 to 1440, 1920 and 2560 logical pixels to see
one, two, three and four columns. The grid fills the space left by the
navigation and inspector. Each plot keeps its own zoom as the rows change.

Choose **Systems** on a narrow window to filter the simulated channels.
Select **Inspect** to see the current value and the range over the last
30 seconds. The inspector appears above the plots on small screens and
beside them on large screens. **Pause** freezes the simulated samples.

## 2. Interactive Widget Gallery

**Concept:** Strata includes buttons (with [`IconKind`](@ref) vector icons), checkboxes, toggles, sliders, text inputs, dropdowns, tab bars, segmented controls, spinboxes, rotary gauges, and status LEDs.

```julia
tb = TextBuffer("Channel-04 Ready")
sb = SpinBoxState(1.25e-6; scientific = true)
gcfg = GaugeConfig(; min_val = 0.0, max_val = 100.0, warn_val = 70.0, fault_val = 88.0, units = "C", label = "Heater")

ui_tab_bar!(ui, widget_id("gw_tabs"), Int32(1), ["Controls", "Instrumentation", "Diagnostics"])
ui_button!(ui, widget_id("gw_btn"), "Primary Action")
ui_checkbox!(ui, widget_id("gw_chk"), "Enable Interlock", true)
ui_toggle!(ui, widget_id("gw_tog"), "Auto-Zero", true)
ui_slider!(ui, widget_id("gw_sld"), "Gain", 0.68f0, 0.0f0, 1.0f0; width = 260.0f0)
# Optional step snapping, tick marks, and vertical orientation:
ui_slider!(ui, widget_id("gw_sld_step"), "Trim", 50.0f0, 0.0f0, 100.0f0; step = 10.0f0, ticks = Int32(11), vertical = true)
ui_range_slider!(ui, widget_id("gw_rng"), 20.0f0, 80.0f0, 0.0f0, 100.0f0; label = "Band", step = 10.0f0, ticks = Int32(11))
ui_text_input!(ui, widget_id("gw_txt"), tb; width = 260.0f0)
ui_dropdown!(ui, widget_id("gw_dd"), Int32(2), ["Linear", "Log10", "Normalized"]; width = 220.0f0)
ui_segmented!(ui, widget_id("gw_seg"), ["OFF", "IDLE", "RUN", "AUTO"], Int32(3))
ui_spinbox!(ui, widget_id("gw_sb"), sb, 1.25e-6, 1e-9, 1e-3; step = 1e-7, units = "Torr", scientific = true, width = 240.0f0)
ui_gauge!(ui, widget_id("gw_g1"), 62.4, gcfg; width = 160.0f0, height = 130.0f0)
ui_led!(ui, "TURBO OK", STATUS_OK)
ui_icon_button!(ui, widget_id("gw_i1"), ICON_PLAY, "Start")
```

### Action states

Both [`ui_button!`](@ref) and [`ui_icon_button!`](@ref) accept the same state
keywords. Keep selection in application state. The focus ring follows keyboard
navigation independently. An invalid action remains available for corrections.
Disabled and loading actions ignore activation and leave the tab order. A
loading ellipsis takes priority over the invalid warning icon.

```julia
ui_icon_button!(ui, widget_id("pin"), ICON_PIN; selected = pinned)
ui_button!(ui, widget_id("review"), "Review"; invalid = has_errors)
ui_button!(ui, widget_id("apply"), saving ? "Saving" : "Apply";
           disabled = has_errors, loading = saving)
```


Tab and Shift+Tab follow the previous frame's enabled controls in declaration
order. In a radio group, Tab lands on the selected option and arrow keys wrap
through the options. Tab again leaves the group. A range slider has two stops,
lower thumb first. Arrow keys move the focused thumb by one step or 5% of the
range. Home and End stop at the other thumb or the range boundary. Knobs use
the same arrow keys, with Shift reducing movement to 1% of the range.

For custom controls, use [`is_focused`](@ref) to handle keys and
[`is_focus_visible`](@ref) to draw the keyboard ring. A click hides the ring
while retaining focus. A key press or [`request_focus!`](@ref) restores it.
Moving the pointer alone leaves the ring visible. Text inputs continue to
show the caret and selection after a click.

Open a dropdown with Enter or Space. Up and Down wrap through the options.
Home and End move to the first and last entries. The returned index updates
as you navigate, so a chart or theme can preview the change. Escape restores
the index from when the popup opened. If the options shrank, the index is
clamped to the remaining entries. Enter, Space or a pointer selection keeps
focus on the trigger. Tab accepts the preview and advances focus. Long dropdowns
show whole rows above or below the trigger. Scroll over the list to browse
without changing the selection.

### Equipment filter popovers

Keep the open flag between frames. Give the popover a stable ID and emit it
after its trigger. Its input area can extend outside a parent scroll view.
The first control receives focus on opening and Tab cycles inside the panel.
Escape closes a child dropdown first. A second Escape or a click outside
the filter dismisses the panel and restores the prior focus.

```julia
trigger = widget_id("filters")
if ui_button!(ui, trigger, "Filters")
    filters_open = true
end
filters_open = begin_popover!(ui, widget_id("filter-panel"),
                              widget_rect(ui, trigger), filters_open;
                              width = 240f0, height = 140f0)
if filters_open
    status = ui_dropdown!(ui, widget_id("status"), status, status_options)
    if ui_button!(ui, widget_id("done"), "Done")
        filters_open = false
    end
    end_popover!(ui)
end
```

For a compact quantity row, keep a `SpinBoxState` in your application state
and pass `horizontal = true`. Click the center to edit or use Up and Down
while focused. Shift multiplies the step by ten and Ctrl divides it by ten.
The minus and plus buttons dim at their respective bounds. Short units
share a fixed column. If space runs out the number takes priority.

```julia
# Initialize once
mass = 140.0
mass_edit = SpinBoxState(mass)

# Each frame
mass, committed = ui_spinbox!(ui, widget_id("mass"), mass_edit, mass, 0.0, 300.0;
                              horizontal = true, step = 10.0, units = "kg",
                              width = 150f0, height = 30f0)
```

The gallery's Controls tab pairs a horizontal spinbox with a seek slider
for large changes. Its playback group uses `begin_button_group!` with
a stable ID for Play and Pause so keyboard focus follows the action.
Playback disables both editing controls while leaving Pause and Reset available.

![Interactive Widget Gallery](../assets/manual/guide_widgets_gallery.png)

Strata draws icons with geometric primitives and needs no icon font. Use
`ICON_PACKAGE`, `ICON_FUEL` and `ICON_ROUTE` next to quantities or map labels.
Pair `ICON_ROCKET` with a launch action. Use `ICON_EXPAND` and `ICON_COLLAPSE`
to show the available view action. Keep the text label for keyboard users
and for anyone unfamiliar with the symbol.

```julia
ui_icon_button!(ui, widget_id("launch"), ICON_ROCKET, "Launch")
```

---

## 2b. UTF-8 Text Editing & IME Preedit

**Concept:** [`TextBuffer`](@ref) and [`ui_text_input!`](@ref) operate on UTF-8 byte offsets that always land on valid codepoint and UAX #29 grapheme-cluster boundaries (`Left`, `Right`, `Backspace`, `Delete`, `Home`, `End`, `Shift` selection, pointer click/drag, and `Ctrl` word movement). Active IME composition (`text_edit` events) is stored in preallocated fixed-capacity storage (`256` bytes, truncated at a codepoint boundary) and rendered inline at the caret with an underline without mutating the committed buffer.

- **Native SDL2:** [`decode_sdl_event!`](@ref) decodes `SDL_TEXTEDITING` (`0x302`) and `SDL_TEXTEDITING_EXT` (`0x305`) into [`InputState`](@ref) preedit state, and the interactive loop calls [`sdl_set_text_input_rect!`](@ref) when the focused caret rectangle changes so the OS IME candidate window tracks the caret.
- **Host Injection & Caret Query:** Hosts driving Strata without SDL (for example, a Web/Wasm host) inject composition updates with [`input_text_edit!`](@ref), commit text with [`input_push_text!`](@ref), and query the active caret rectangle in logical window pixels with [`ui_caret_rect`](@ref):

```julia
# Host frame: inject IME preedit (or committed text via input_push_text!)
input_text_edit!(input, "测试", Int32(3), Int32(3))

# After end_frame!(ui, list), position the host's IME candidate window / hidden textarea
caret_r, focused = ui_caret_rect(ui)
if focused
    # Place candidate window at (caret_r.x, caret_r.y + caret_r.h)
end
```

---

## 2c. Multiline form fields

Give [`ui_text_area!`](@ref) a persistent [`CodeBuffer`](@ref) to edit plain text.
The `LogBuffer` overload remains a read-only log viewer.

```julia
# Initialize once in application state
notes = CodeBuffer(""; capacity = 4096)

# While building the form
ui_label!(ui, "Inspection notes")
changed = ui_text_area!(ui, widget_id("notes"), notes;
                        height = 136f0, placeholder = "Add observations")
```

Enter inserts a newline. Tab and Shift+Tab move between fields. Select text
with Shift and the arrow keys or drag with the pointer. The caret follows
explicit lines and scrolls horizontally on long lines. Use `read_only = true`
for selectable text that users can copy. Call `code_buffer_string(notes)`
when saving to avoid constructing a string on every frame. This field handles
committed UTF-8 input. Inline IME preedit is available in `ui_text_input!`.

## 2d. Field hints and validation

Use a stacked field when a control needs a label and space for feedback.
Keep the buffers and submission flag in application state. In this example
`app.name` is a `TextBuffer`, `app.notes` is a `CodeBuffer` and
`app.checked` starts as `false`. The button stays above the scrolling fields.

```julia
submit = ui_button!(ui, widget_id("check"), "Check form")
app.checked |= submit
begin_scroll!(ui, widget_id("inspection"))
    begin_field!(ui, "Inspector")
        ui_text_input!(ui, widget_id("inspector"), app.name)
    end_field!(ui; hint = "Use your full name.",
               error = app.checked && app.name.len == 0 ? "Enter your name." : "")

    begin_field!(ui, "Field notes")
        ui_text_area!(ui, widget_id("notes"), app.notes)
    end_field!(ui; hint = "Include the site condition.",
               error = app.checked && app.notes.len == 0 ? "Add an observation." : "")
end_scroll!(ui)
submit && focus_first_invalid!(ui)
```

A nonempty error replaces the hint. Describe how to fix the input in words
so the feedback also works without color. Set `message_width` to the available
content width for long messages. Reuse strings to avoid per-frame allocations.

Call `focus_first_invalid!` only on submission, after emitting the fields.
It considers all fields emitted so far in this frame, in declaration order.
It skips fields without an enabled tab stop and returns whether it queued
focus. Keep the validation decision in the app. On the next frame the first
eligible control receives focus and its enclosing vertical scroll areas
reveal the field. Corrections can then clear errors without moving focus.

## Inspect visible controls

Allocate an [`AccessibilitySnapshot`](@ref) once per window. Capture it after
[`end_frame!`](@ref) so geometry, control state and focus all describe the same
frame. The language tag describes the strings supplied by the application.

```julia
# At startup
snapshot = AccessibilitySnapshot(128; language = "fr-CA")
save_id = widget_id("save")

# During a frame
begin_field!(ui, "Équipement")
ui_text_input!(ui, widget_id("equipment"), equipment)
end_field!(ui; error = missing_id ? "Identifiant requis" : "")
ui_icon_button!(ui, save_id, ICON_SAVE)
end_frame!(ui, list)

# After layout
accessibility_snapshot!(snapshot, ui)
for i in 1:length(snapshot)
    node = snapshot[i]
    if node.id == save_id
        set_accessible_name!(snapshot, i, "Enregistrer")
    end
end
```

Use [`accessible_name`](@ref) for the field label, [`accessible_description`](@ref)
for a hint or error and [`accessible_value`](@ref) for a dropdown selection.
Text input contents stay private. For repeated controls, use the scoped ID
in the snapshot. Call `request_focus!(ui, node)` to move focus to an enabled
tab stop on the next frame. Indices can change after scrolling, so apply overrides
again after each capture.

The snapshot covers labels, buttons, text inputs, checkboxes, toggles,
sliders, progress indicators, dropdown triggers, dialogs and popovers.
It omits fully clipped nodes and restricts results to the frontmost dialog
when one is open. Custom DrawList content and popup option rows require
separate semantics. Platform screen readers need an adapter to consume
these records.

## [Rich virtualized tables](@id rich_tables)

[Watch Equipment Status and Active Lots](../gallery/fab.md) or run
`./run.sh fab` from a checkout. Pass `--dark` for dark mode. Collapse a bay,
choose **View** on a lot, then **Select record**. Narrow the window and
use Shift-wheel to see the identifier stay in place.

Build the columns and data once, outside the frame loop. A group controls
the rows up to the next group. Header and body columns share minimum widths
and divide any extra space by weight.

```julia
columns = [
    TableColumn("Tool"; width = 190f0, weight = 1f0, sortable = false),
    TableColumn("Status"; width = 140f0, sortable = false),
    TableColumn("Wafers"; width = 100f0, align = ALIGN_END, mono = true, sortable = false),
    TableColumn("Cycle"; width = 180f0, sortable = false),
    TableColumn("Actions"; width = 110f0, sortable = false),
]
details = widget_id("view")
rows = [
    table_group("Bay A"),
    TableRow([
        TableCell("Etcher"; icon = ICON_GAUGE, secondary = "EQ-101"),
        TableCell("Running"; badge = true),
        TableCell("125"),
        TableCell("84%"; progress = 0.84f0),
        TableCell("View"; action = details),
    ]),
]
tools = RichTable(columns, rows; sticky_columns = 1)
```

Keep `tools` in application state. Inside a vertical stack, emit the table once
each frame. Row and column numbers refer to the source vectors, including group
rows, even when some records are collapsed or scrolled out of view.

```julia
event = ui_table!(ui, widget_id("tools"), tools; height = 280f0)
if event.action == details
    app.detail_row = event.row
end
```

- **Row actions.** Activating a cell returns a [`TableEvent`](@ref) and leaves
  selection alone. Use `event.anchor` to open a [`begin_popover!`](@ref) menu.
  For a menu that stays open, use [`table_cell_rect`](@ref) each frame with the
  saved row and column. Close it if either dimension becomes zero.
- **Navigation.** Tab reaches visible sortable headings, rows, groups and
  actions. Enter or Space activates the focused item. Up and Down move between
  rows. Ctrl-click toggles selection and Shift-click selects a source range.
  Read `tools.state.selected_row` or call [`table_is_row_selected`](@ref).
- **Sizing.** A secondary label adds a second line. Badges and actions reserve
  their own height. Use `TableRow(cells; min_height = 60f0)` for extra room.
  Long individual lines truncate. The first `sticky_columns` visible columns
  pin while at least 48 logical pixels remain for scrolling.
- **Updating data.** Replace preformatted cells in `tools.rows[i].cells`.
  Call [`table_refresh!`](@ref) after reordering, changing group membership or
  modifying a cell in a way that changes its height. Density, row count,
  column visibility and disclosure clicks invalidate the index automatically.
  For sortable columns, handle `tools.state.sort_changed` in your app and
  preserve group boundaries. Selection is positional, so clear or remap it
  after sorting. Use [`begin_table!`](@ref) for editable string cells.

The first frame builds an index of expanded rows and cumulative heights.
Steady frames use a binary search and emit only visible rows. Reuse the table,
rows, labels and buffers to avoid frame allocations. Run `./run.sh fab-trim`
to verify the native example on CPU, tiled CPU and OpenGL.

## 3. Themes & Scoped Styling

**Concept:** Switch globally between [`dark_theme`](@ref), [`light_theme`](@ref), [`starship_theme`](@ref), or [`theme_from_seed`](@ref) (paired with [`ThemeTokens`](@ref)), and override colors or corner radii locally for a subtree using [`push_style!`](@ref) / [`pop_style!`](@ref), [`push_theme!`](@ref), [`with_style!`](@ref), or [`@with_style`](@ref). Controls accept [`ControlVariant`](@ref), [`ControlSize`](@ref), leading [`IconKind`](@ref) (`ICON_NONE` default), and per-element [`TextAlign`](@ref) (`text_align` keyword).

```julia
ui_button!(ui, widget_id("gt_b1"), "Default Accent")
push_style!(ui; accent = ui.theme.danger, accent_hover = ui.theme.danger)
ui_button!(ui, widget_id("gt_b2"), "Danger Override")
pop_style!(ui)

# Variant, size, leading icon, and per-element text alignment
ui_button!(ui, widget_id("gt_b3"), "Deploy"; variant = VARIANT_SUBTLE, size = SIZE_SM, icon = ICON_PLAY, text_align = TEXT_START)
```

<div class="sg-grid-2">

![Dark Theme Preview](../assets/manual/guide_theme_dark.png)

![Light Theme Preview](../assets/manual/guide_theme_light.png)

</div>

**Key Takeaways:**
- [`push_style!`](@ref) / [`push_theme!`](@ref) / [`pop_style!`](@ref) operate on preallocated theme and token stacks inside `UIContext` (`0 B/frame`).
- Use `with_style!(ui, (accent = ...,)) do ... end` or [`@with_style`](@ref) for `0 B` scoped overrides; use `control_size` on [`ui_icon_button!`](@ref) (`size` remains icon pixel size).

---

## 3b. Flow Wrap, Drag-and-Drop, Markdown & Standard Dialogs

**Concept:** Strata supports flow-wrapping layouts ([`begin_wrap!`](@ref) / [`end_wrap!`](@ref)), zero-alloc widget drag-and-drop ([`begin_drag_source!`](@ref) / [`begin_drop_target!`](@ref)), [`ui_markdown!`](@ref) rich text with clickable links, [`ui_spinner!`](@ref), [`ui_breadcrumbs!`](@ref), [`ui_date_picker!`](@ref), and standard modals ([`ui_confirm_dialog!`](@ref), [`ui_input_dialog!`](@ref)).

```julia
begin_wrap!(ui; gap = 6.0f0, row_gap = 6.0f0)
ui_spinner!(ui; size = 18.0f0)
ui_breadcrumbs!(ui, widget_id("bc"), ["Workspace", "src", "Strata.jl"])
end_wrap!(ui)
url = ui_markdown!(ui, widget_id("md"), "## Notes\n- **Bold**, `code`, [Docs](https://strata.dev)")
```

---

## 4. Chrome, Overlays & Command Palette

**Concept:** Build desktop application chrome with [`begin_menu_bar!`](@ref), [`begin_status_bar!`](@ref), collapsible [`begin_section!`](@ref), modal dialogs (`Z_MODAL`), [`ToastQueue`](@ref), and the `Ctrl+K` [`CommandPaletteState`](@ref).

```julia
begin_menu_bar!(ui)
    if begin_menu!(ui, widget_id("gm_f"), "File")
        ui_menu_item!(ui, widget_id("gm_open"), "Open"; icon = ICON_FOLDER, shortcut = "Ctrl+O")
        ui_menu_separator!(ui)
        if begin_submenu!(ui, widget_id("gm_recent"), "Recent"; icon = ICON_FILE)
            ui_menu_item!(ui, widget_id("gm_r1"), "session_01.ini")
            ui_menu_separator!(ui)
            ui_menu_item!(ui, widget_id("gm_rclr"), "Clear Recent"; disabled = true)
            end_submenu!(ui)
        end
        end_menu!(ui)
    end
    if begin_menu!(ui, widget_id("gm_v"), "View")
        ui_menu_item!(ui, widget_id("gm_grid"), "Show Grid"; checkable = true, checked = show_grid) && (show_grid = !show_grid)
        end_menu!(ui)
    end
    begin_menu!(ui, widget_id("gm_h"), "Help") && end_menu!(ui)
end_menu_bar!(ui)
```

### Nested Submenus, Separators, and Rich Menu Items

[`begin_submenu!`](@ref) and [`end_submenu!`](@ref) work inside both [`begin_menu!`](@ref) and [`begin_context_menu!`](@ref) up to 4 nested submenu levels (`0 B/frame`); deeper nesting degrades safely as a disabled row. Child popups render at `Z_POPUP` in parent-to-child order, flip left when they would cross the right viewport edge, and clamp vertically.

- **Hover & dwell:** Hovering a submenu row opens it after a short dwell (`0.12 s`), and clicking opens it immediately. Moving diagonally across a sibling row into the open child rect keeps the child open; leaving the chain for the dwell closes it. Clicking outside closes the chain, and `KEY_ESCAPE` closes one level at a time.
- **Keyboard traversal:** `KEY_RIGHT` on a focused submenu row opens it and focuses its first enabled item; `KEY_LEFT` closes the child and returns focus to its parent row; `KEY_UP` and `KEY_DOWN` skip [`ui_menu_separator!`](@ref) and `disabled = true` items.
- **Rich items & column reservation:** `ui_menu_item!` accepts `icon`, `checkable`, `checked`, and `disabled` (the caller owns the `Bool` and toggles it when `ui_menu_item!` returns `true`). Leading check and icon columns are reserved only on items that set `checkable = true` or `icon != ICON_NONE`, keeping plain and shortcut-only menus byte-identical.

```julia
if begin_section!(ui, widget_id("gm_sec1"), "Vacuum Chamber Parameters"; default_open = true)
    ui_label!(ui, "Base Pressure: 1.4e-7 Torr"; mono = true)
    end_section!(ui)
end

begin_status_bar!(ui)
    ui_status_item!(ui, "READY")
    ui_status_item!(ui, "0 B/frame"; mono = true)
end_status_bar!(ui)

if begin_modal!(ui, widget_id("gm_modal"), "Confirm Bakeout Cycle"; width = 420.0f0, height = 200.0f0)
    ui_label!(ui, "Start 150 C thermal bakeout for 4 hours?")
    ui_button!(ui, widget_id("gm_ok"), "Confirm"; min_w = 90.0f0)
    end_modal!(ui)
end
ui_toasts!(ui, tq)
```

<div class="sg-grid-2">

![Menu Bar, Modal & Toast Overlay](../assets/manual/guide_chrome_modal.png)

![Command Palette (Ctrl+K)](../assets/manual/guide_command_palette.png)

</div>

**Key Takeaways:**
- Overlays (`Z_POPUP`, `Z_MODAL`, `Z_TOOLTIP`) render into the [`OverlayQueue`](@ref) so they always composite cleanly above scrolled panels.

---

## 5. Custom 2D Canvas Drawing

**Concept:** Reserve a layout region with [`ui_canvas!`](@ref) and issue clipped immediate-mode 2D primitives (`draw!(list, Shape, Fill(...)/Stroke(...))`) inside [`begin_canvas!`](@ref) / [`end_canvas!`](@ref) after `end_base!`.

```julia
begin_panel!(ui, "Custom 2D Canvas (begin_canvas! / end_canvas!)"; weight = 1.0f0)
    ui_canvas!(ui, widget_id("gcv_id"); width = 680.0f0, height = 300.0f0, weight = 1.0f0)
end_container!(ui)
end_base!(ui, list)

r, _ = begin_canvas!(ui, list, widget_id("gcv_id"))
if r.w > 0.0f0
    draw!(list, Rect(r.x, r.y, r.w, r.h), Fill(rgba(15, 23, 42)))
    draw!(list, RoundedRect(r.x + 24.0f0, r.y + 24.0f0, 180.0f0, 110.0f0, 12.0f0), Fill(rgba(30, 58, 138)))
    draw!(list, RoundedRect(r.x + 24.0f0, r.y + 24.0f0, 180.0f0, 110.0f0, 12.0f0), Stroke(rgba(96, 165, 250), 2.0f0))
    draw!(list, Circle(r.x + 340.0f0, r.y + 150.0f0, 68.0f0), Fill(rgba(16, 185, 129, 180)))
    draw!(list, Circle(r.x + 340.0f0, r.y + 150.0f0, 68.0f0), Stroke(rgba(52, 211, 153), 2.5f0))
    draw!(list, Triangle(Vec2(r.x + 520.0f0, r.y + 230.0f0), Vec2(r.x + 600.0f0, r.y + 60.0f0), Vec2(r.x + 680.0f0, r.y + 230.0f0)), Fill(rgba(245, 158, 11, 200)))
    draw!(list, DrawCrosshair(Vec2(r.x + 340.0f0, r.y + 150.0f0), 28.0f0, 8.0f0), Stroke(rgba(248, 250, 252), 2.0f0))
    end_canvas!(ui, list)
end
end_overlays!(ui, list)
```

![Custom 2D Canvas Primitives](../assets/manual/guide_canvas_2d.png)

**Key Takeaways:**
- [`begin_canvas!`](@ref) automatically pushes the widget's clip rectangle so shapes never bleed into adjacent panels.

---

## Coordinated motion

Run `julia --project=. examples/motion.jl` to try the dock. Sweep the pointer
between adjacent tools, click to select one and press Space to toggle reduced
motion. Each tool keeps its original hit area while its icon lifts and grows.

Create one [`MotionTransition`](@ref) per moving item at startup. Store it in
application state across frames. A [`MotionValue`](@ref) carries the drawing
offset in logical pixels, centered scale, opacity and tint.

```julia
# At startup
pose = MotionTransition(MotionValue(theme.surface))
curve = CubicBezier(0.24f0, 1.48f0, 0.48f0, 1f0)

# Once per frame after begin_frame!
hover = hit_test(slot, Vec2(ui.input.mouse_x, ui.input.mouse_y))
target = hover ? MotionValue(ui.theme.accent; scale = 1.2f0, offset = Vec2(0f0, -8f0)) :
                 MotionValue(ui.theme.surface)
pose = ui_transition!(ui, pose, target, motion_settings(ui).dock, curve)
r = motion_rect(slot, pose.value)
draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 12f0), Fill(motion_color(pose.value)))
```

When a target changes, the next leg begins at the current displayed pose.
[`CubicBezier`](@ref) takes two control points. The first and third arguments
are time coordinates between zero and one. The vertical coordinates can
produce overshoot. Opacity and color stay bounded. Scale stays nonnegative.
For a single number, use [`ScalarTransition`](@ref) with the same timing API.

[`MotionSettings`](@ref) provides durations in seconds for press, hover, menu,
card, dock and page transitions. Pass `delay = stagger_delay(i, 0.04f0)` to
[`ui_transition!`](@ref) to start each successive item 40 ms later. Apply a
delay only to entrances if hover feedback should start immediately.

Set `set_motion!(ui, MotionSettings(; reduced = true))` before building the
frame to skip delays and snap transitions to their targets. The setting also
disables hover and press interpolation, smooth scrolling and spinner rotation
for that context. It leaves input timing and tooltip dwell timers alone.

Interactive frames should use [`ui_transition!`](@ref) so the idle loop
redraws through delays and overshoot, then stops. For deterministic sampling
without a UI context, use [`step_transition`](@ref) with an explicit time delta.
A settled transition has `state.start == state.target`. An overshooting curve
can reach the target value before it settles.

## 6. Glass Panels

**Concept:** Render frosted-glass containers with [`begin_glass_panel!`](@ref) / [`end_container!`](@ref), leaf backgrounds inside [`begin_zstack!`](@ref) with [`ui_glass_panel!`](@ref), or low-level rectangles with [`draw_glass!`](@ref). Derive theme-matched defaults via [`glass_style`](@ref) or customize [`GlassStyle`](@ref) directly (`0 B/frame`). See the [Glassmorphism](@ref guide_glassmorphism) guide for the full backend support matrix and low-level primitives.

```julia
style = glass_style(ui.theme)
begin_glass_panel!(ui, style; padding = Edges(14.0f0), gap = 8.0f0, weight = 1.0f0)
    ui_label!(ui, "Frosted Glass Container")
end_container!(ui)

# Leaf background in a ZStack:
card_style = glass_style(ui.theme; reuse_backdrop = true)
begin_zstack!(ui; weight = 1.0f0)
    ui_glass_panel!(ui, card_style)
    begin_vstack!(ui; padding = Edges(14.0f0))
        ui_label!(ui, "Overlay Content")
    end_container!(ui)
end_container!(ui)
```

**Backend & Budget Semantics:**
- **OpenGL 3.3 Core:** Captures and blurs the backdrop using Dual Kawase (with saturation, frost grain, and rounded SDF masking) before compositing the gradient tint and diagonal specular border.
- **CPU & Tiled CPU:** Never blur (preserving tile independence and determinism); [`draw_glass!`](@ref) renders the analytic shadow/glow, flat tint fallback at `fallback_alpha`, gradient sheen, and specular border. Similarly, [`set_rounded_clip!`](@ref) masks corners on OpenGL and applies bounding-box scissor clipping on CPU/Tiled.
- **Blur Budget & Snapshot Reuse:** OpenGL caps capturing backdrop blurs at `8` per frame; extra panels fall back to `fallback_alpha`. Set `reuse_backdrop = true` (e.g. `glass_style(ui.theme; reuse_backdrop = true)`) so sibling cards in the same layer reuse the previous blur snapshot.

## Explore a complete responsive application

Run `./run.sh meridian` or `julia --project=. examples/meridian.jl` to open
a solar production dashboard. The simulation covers three sites over a week
in June 2026. It uses five-minute samples and requires no data service.

- Select a day to compare its generation, peak power and capacity factor.
  The highlighted bar in each weekly series follows the selected date.
- Pick a site to filter the chart and figures. Choose **All sites** to return
  to the fleet. The share bars always use the fleet total.
- Move over the power chart to inspect samples. Toggle **Forecast** to hide
  the dashed comparison line.
- Change density or switch themes. Resize the window to move the site
  selector below the chart and reflow the metrics without losing selection.

The view lives in `examples/meridian/dashboard.jl`. It precomputes the sample
data and labels when the app starts. Each frame builds the controls, draws
the charts inside the scroll clip and emits overlays last. Run
`./run.sh meridian-trim` to compile a standalone executable and check
steady-state allocations on all three renderers.
