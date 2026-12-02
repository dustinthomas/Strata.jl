```@meta
CurrentModule = Strata
```

# Docking & Multi-Window Shell

Strata provides an IDE-style binary split-tree [`DockSpace`](@ref) with tab groups, interactive drag-splitters, JSON layout persistence, and a [`WindowManager`](@ref) for multi-window desktop applications.

---

## 1. Binary Split-Tree `DockSpace`

**Concept:** Initialize a [`DockSpace`](@ref), attach panes relative to existing nodes with [`dock_add_pane!`](@ref) (`DOCK_LEFT`, `DOCK_RIGHT`, `DOCK_TOP`, `DOCK_BOTTOM`, `DOCK_CENTER`), and render active pane contents inside [`begin_dock_space!`](@ref) / [`end_dock_space!`](@ref).

```julia
ds = DockSpace()
id_tree = widget_id("dk_tree")
id_ed   = widget_id("dk_editor")
id_plot = widget_id("dk_plot")
id_log  = widget_id("dk_log")
p_tree  = dock_add_pane!(ds, id_tree, "Explorer"; zone = DOCK_LEFT, ratio = 0.25f0)
p_ed    = dock_add_pane!(ds, id_ed, "Editor"; zone = DOCK_RIGHT, target_node = ds.panes[p_tree].node_idx, ratio = 0.28f0)
ed_node = ds.panes[p_ed].node_idx
dock_add_pane!(ds, id_plot, "Telemetry"; zone = DOCK_CENTER, target_node = ed_node)
dock_add_pane!(ds, id_log, "Console"; zone = DOCK_BOTTOM, target_node = ed_node, ratio = 0.70f0)

lb = LogBuffer(16)
push_log_line!(lb, "[INFO] DockSpace initialized (4 panes)")

begin_dock_space!(ui, widget_id("gdk_root"), ds; weight = 1.0f0)
    if begin_dock_pane!(ui, ds, id_tree)
        ui_label!(ui, "Project Files"; bold = true)
        ui_tree_leaf!(ui, widget_id("dkt1"), "main.jl"; selected = true)
        ui_tree_leaf!(ui, widget_id("dkt2"), "ui.sgui")
        end_dock_pane!(ui)
    end
    if begin_dock_pane!(ui, ds, id_ed)
        ui_label!(ui, "Editor Pane — main.jl"; bold = true)
        ui_label!(ui, "run_app!(state, render_fn!; config = cfg)"; mono = true)
        end_dock_pane!(ui)
    end
    if begin_dock_pane!(ui, ds, id_plot)
        ui_label!(ui, "Telemetry Pane"; bold = true)
        ui_progress!(ui, 0.82f0)
        end_dock_pane!(ui)
    end
    if begin_dock_pane!(ui, ds, id_log)
        ui_text_area!(ui, widget_id("dkl_ta"), lb; weight = 1.0f0)
        end_dock_pane!(ui)
    end
end_dock_space!(ui)
```

![DockSpace Binary Split Tree](../assets/manual/guide_dockspace.png)

![DockSpace Tab Switching & Split Ratio Animation](../assets/manual/dockspace_tabs_split.mp4)

**Key Takeaways:**
- Only the active tab inside each [`DockNode`](@ref) executes its `begin_dock_pane!` body, saving CPU/GPU work for hidden tabs.
- Persist and restore user layouts with [`save_dock_layout!`](@ref) and [`load_dock_layout!`](@ref).

---

## 2. Multi-Window Shell (`WindowManager`)

**Concept:** [`WindowManager`](@ref) manages a primary [`ManagedWindow`](@ref) plus auxiliary SDL3 windows, routing events per window ID so inspector/tool windows stay independent.

```julia
wm = WindowManager()
# In platform shell loop, create auxiliary windows on demand and render each ManagedWindow's UIContext.
```

**Key Takeaways:**
- All Core docking types (`DockSpace`, `DockNode`, `DockPane`) live in the Core layer (`0` SDL/OpenGL imports) and can be tested headlessly.
