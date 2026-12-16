using Test
using Strata

# `names` returns public bindings (exported and `public`) and omits deprecated aliases.
# `using` imports only exported names.

@testset "API freeze name pin" begin
    public_names = Set(names(Strata))

    for n in (
        :DrawPanel, :DrawPanelStyle, :DrawButton, :DrawButtonStyle,
        :DrawProgressBar, :DrawProgressBarStyle, :DrawCrosshair,
        :KEY_ESCAPE, :KEY_R, :CmdKind, :CMD_IMAGE_QUAD, :CMD_SPRITE_QUAD,
        :dark_theme, :dev_knob!, :dev_command!, :SHM_VERSION,
        :run_live!, :stop_live!, :LiveHandle, :GlassStyle, :draw_glass!,
        :begin_glass_panel!, :ui_button!, :begin_panel!, :export_plot_png, :export_plot_png!,
    )
        @test n in public_names
        @test Base.isexported(Strata, n)
    end

    for n in (:Glyph, :draw_text!, :draw_int!, :draw_fixed2!, :sdl_key_down, :NodeKind)
        @test n in public_names
        @test Base.ispublic(Strata, n)
        @test !Base.isexported(Strata, n)
    end

    hidden = (
        :SDL_WINDOWEVENT_DISPLAY_CHANGED,
        :SDL_SCANCODE_A, :SDL_SCANCODE_D, :SDL_SCANCODE_R, :SDL_SCANCODE_S, :SDL_SCANCODE_W,
        :SDL_SCANCODE_1, :SDL_SCANCODE_2, :SDL_SCANCODE_3, :SDL_SCANCODE_SPACE, :SDL_SCANCODE_F9,
        :SDL_SCANCODE_RIGHT, :SDL_SCANCODE_LEFT, :SDL_SCANCODE_DOWN, :SDL_SCANCODE_UP,
        :GLProcs,
        :platform_build_file_dialog_cmd, :platform_parse_ipv4_be, :platform_pack_sockaddr_in!,
        :state_find_slot, :state_update_rect!, :state_update_scroll!, :state_update_content_h!,
        :state_update_split!, :state_update_flags!,
        :NODE_HSTACK, :NODE_VSTACK, :NODE_ZSTACK, :NODE_PANEL, :NODE_BUTTON, :NODE_GLASS_PANEL,
        :NODE_WRAP, :NODE_GRID, :NODE_FORM,
        :CMD_FILL_RECT, :CMD_SDF_GLYPH, :CMD_SET_CLIP, :CMD_GLYPH, :CMD_RESET_CLIP,
    )
    for n in hidden
        @test !(n in public_names)
        @test !Base.isexported(Strata, n)
        @test !Base.ispublic(Strata, n)
        @test isdefined(Strata, n)
    end

    cmd_exported = Symbol[n for n in names(Strata; all = true) if startswith(string(n), "CMD_") && Base.isexported(Strata, n)]
    @test sort!(cmd_exported) == [:CMD_IMAGE_QUAD, :CMD_SPRITE_QUAD]

    node_exported = Symbol[n for n in names(Strata; all = true) if startswith(string(n), "NODE_") && Base.isexported(Strata, n)]
    @test isempty(node_exported)

    @test Strata.CMD_FILL_RECT isa CmdKind
    @test Strata.CMD_SDF_GLYPH isa CmdKind
    @test Strata.CMD_SET_CLIP isa CmdKind
    @test Strata.SHM_MAGIC == 0x5347465853484d31
    @test Strata.SHM_VERSION == 0x00000001
    @test Strata.DEV_PROTO_MAGIC == 0x5347

    aliases = (
        :Panel => :DrawPanel,
        :PanelStyle => :DrawPanelStyle,
        :Button => :DrawButton,
        :ButtonStyle => :DrawButtonStyle,
        :ProgressBar => :DrawProgressBar,
        :ProgressBarStyle => :DrawProgressBarStyle,
        :Crosshair => :DrawCrosshair,
        :SDLK_ESCAPE => :KEY_ESCAPE,
        :SDLK_SPACE => :KEY_SPACE,
        :SDLK_1 => :KEY_1,
        :SDLK_2 => :KEY_2,
        :SDLK_3 => :KEY_3,
        :SDLK_4 => :KEY_4,
        :SDLK_PLUS => :KEY_PLUS,
        :SDLK_MINUS => :KEY_MINUS,
        :SDLK_R => :KEY_R,
    )
    redirect_stderr(devnull) do
        for (old, new) in aliases
            @test !(old in public_names)
            @test !Base.isexported(Strata, old)
            @test Base.isdeprecated(Strata, old)
            @test getproperty(Strata, old) === getproperty(Strata, new)
        end
        sample = DrawPanel(Rect(0.0f0, 0.0f0, 4.0f0, 4.0f0), "t")
        @test sample isa Strata.Panel
        @test sample isa DrawPanel
    end

    pin = Module(:APIFreezeUsing)
    Core.eval(pin, :(using Strata))
    for n in (:DrawPanel, :KEY_R, :CMD_IMAGE_QUAD, :CmdKind, :dev_knob!, :dev_command!, :SHM_VERSION, :dark_theme, :LiveHandle, :export_plot_png, :export_plot_png!)
        @test isdefined(pin, n)
    end
    for n in (:Panel, :PanelStyle, :Button, :ButtonStyle, :ProgressBar, :ProgressBarStyle, :Crosshair,
              :Glyph, :draw_text!, :draw_int!, :draw_fixed2!, :sdl_key_down, :NodeKind,
              :SDLK_R, :NODE_HSTACK, :CMD_FILL_RECT, :GLProcs, :state_find_slot,
              :SHM_MAGIC, :DevServer, :DesignScene, :dev_capture_frame_png!, :compute_shm_layout)
        @test !isdefined(pin, n)
    end

    @test Strata.Dev isa Module
    @test Strata.Shm isa Module
    for modname in (:Dev, :Shm)
        @test modname in public_names
        @test Base.ispublic(Strata, modname)
        @test !Base.isexported(Strata, modname)
    end
    for n in (:SHM_MAGIC, :compute_shm_layout, :shm_validate_header, :shm_is_alive,
              :ShmLayout, :ShmSlotMeta, :ShmCommand, :ShmRpcState)
        @test !Base.isexported(Strata, n)
        @test Base.ispublic(Strata, n)
        @test n in public_names
        @test Base.isexported(Strata.Shm, n)
        @test getproperty(Strata.Shm, n) === getproperty(Strata, n)
    end
    dev_names = Symbol[n for n in names(Strata.Dev) if n !== :Dev]
    @test length(dev_names) >= 100
    for n in dev_names
        @test Base.isexported(Strata.Dev, n)
        @test Base.ispublic(Strata, n)
        @test n in public_names
        if n in (:dev_knob!, :dev_command!)
            @test Base.isexported(Strata, n)
        else
            @test !Base.isexported(Strata, n)
        end
        @test getproperty(Strata.Dev, n) === getproperty(Strata, n)
    end
    @test Strata.dev_capture_frame_png! isa Function

    devpin = Module(:APIFreezeDev)
    Core.eval(devpin, :(using Strata.Dev))
    for n in (:DevServer, :dev_capture_frame_png!, :dev_knob!, :dev_command!, :DesignScene)
        @test isdefined(devpin, n)
    end
    shmpin = Module(:APIFreezeShm)
    Core.eval(shmpin, :(using Strata.Shm))
    for n in (:SHM_MAGIC, :compute_shm_layout, :ShmCommand)
        @test isdefined(shmpin, n)
    end
    @test !isdefined(shmpin, :SHM_VERSION)
    @test !isdefined(shmpin, :shm_create)

    # Layer cache (PRs #103/#104): product names stay exported. The scroll-hint
    # command and its payload bytes stay defined and unexported.
    for n in (
        :LayerCache, :LayerCacheStats, :layer_cache_stats, :execute_cached!,
        :RetainedLayer, :render_layer!, :resize_layer!, :layer_texture, :composite_layer!,
        :begin_scroll_hint!, :end_scroll_hint!,
    )
        @test n in public_names
        @test Base.isexported(Strata, n)
        @test isdefined(pin, n)
    end
    for n in (:CMD_SCROLL_HINT, :SCROLL_HINT_BEGIN, :SCROLL_HINT_END)
        @test !(n in public_names)
        @test !Base.isexported(Strata, n)
        @test !Base.ispublic(Strata, n)
        @test isdefined(Strata, n)
        @test !isdefined(pin, n)
    end
    @test Strata.CMD_SCROLL_HINT isa CmdKind
    @test Integer(Strata.CMD_SCROLL_HINT) == 0x16
    @test Strata.SCROLL_HINT_BEGIN == 0x01
    @test Strata.SCROLL_HINT_END == 0x02

    # P1-A styling enums, presets, tokens, and scoped style API
    for n in (
        :ControlVariant, :VARIANT_PRIMARY, :VARIANT_SECONDARY, :VARIANT_OUTLINE,
        :VARIANT_GHOST, :VARIANT_DESTRUCTIVE, :VARIANT_SUBTLE, :VARIANT_GLASS,
        :ControlSize, :SIZE_XS, :SIZE_SM, :SIZE_MD, :SIZE_LG,
        :ThemeTokens, :theme_tokens, :with_tokens, :set_tokens!, :elevation_shadow, :load_theme_ini_tokens,
        :ElevationLevel, :ELEV_NONE, :ELEV_SM, :ELEV_MD, :ELEV_LG,
        :starship_theme, :theme_from_seed, :wcag_contrast_ratio, :push_theme!, :with_style!, Symbol("@with_style"),
        :ICON_NONE,
        :TextAlignH, :TEXT_ALIGN_START, :TEXT_ALIGN_CENTER, :TEXT_ALIGN_END,
        :TextAlignV, :TEXT_VALIGN_TOP, :TEXT_VALIGN_CENTER, :TEXT_VALIGN_BOTTOM,
        :TextAlign, :TEXT_START, :TEXT_CENTER, :TEXT_END,
        :TEXT_TOP_START, :TEXT_TOP_CENTER, :TEXT_TOP_END,
        :TEXT_BOTTOM_START, :TEXT_BOTTOM_CENTER, :TEXT_BOTTOM_END,
        :begin_submenu!, :end_submenu!, :ui_menu_separator!,
        :ui_chip!, :begin_button_group!, :end_button_group!, :begin_card!, :end_card!,
    )
        @test n in public_names
        @test Base.isexported(Strata, n)
        @test isdefined(pin, n)
    end
    for deferred in (:TEXT_ALIGN_JUSTIFY, :TEXT_VALIGN_BASELINE)
        @test !isdefined(Strata, deferred)
        @test !(deferred in public_names)
    end
end
