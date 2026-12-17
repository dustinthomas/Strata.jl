# Pure-Core Geometric Vector Icons rendered via DrawList primitives.
# Zero external assets, zero I/O, zero heap allocations, 100% --trim=safe.

@enum IconKind::UInt8 begin
    ICON_NONE          = 0x00
    ICON_PLAY          = 0x01
    ICON_PAUSE         = 0x02
    ICON_STOP          = 0x03
    ICON_SAVE          = 0x04
    ICON_FOLDER        = 0x05
    ICON_SETTINGS      = 0x06
    ICON_RESET         = 0x07
    ICON_ALERT         = 0x08
    ICON_LOCK          = 0x09
    ICON_UNLOCK        = 0x0a
    ICON_SUN           = 0x0b
    ICON_MOON          = 0x0c
    ICON_PLUS          = 0x0d
    ICON_MINUS         = 0x0e
    ICON_CHECK         = 0x0f
    ICON_CLOSE         = 0x10
    ICON_VALVE         = 0x11
    ICON_PUMP          = 0x12
    ICON_ZOOM_IN       = 0x13
    ICON_ZOOM_OUT      = 0x14
    ICON_THERM         = 0x15
    ICON_GAUGE         = 0x16
    ICON_SEARCH        = 0x17
    ICON_FILTER        = 0x18
    ICON_UNDO          = 0x19
    ICON_REDO          = 0x1a
    ICON_COPY          = 0x1b
    ICON_PASTE         = 0x1c
    ICON_CUT           = 0x1d
    ICON_TRASH         = 0x1e
    ICON_EDIT          = 0x1f
    ICON_REFRESH       = 0x20
    ICON_INFO          = 0x21
    ICON_WARNING       = 0x22
    ICON_ERROR         = 0x23
    ICON_EYE           = 0x24
    ICON_EYE_OFF       = 0x25
    ICON_PIN           = 0x26
    ICON_HOME          = 0x27
    ICON_FILE          = 0x28
    ICON_FILE_PLUS     = 0x29
    ICON_DOWNLOAD      = 0x2a
    ICON_UPLOAD        = 0x2b
    ICON_EXPORT        = 0x2c
    ICON_IMPORT        = 0x2d
    ICON_TERMINAL      = 0x2e
    ICON_CODE          = 0x2f
    ICON_BUG           = 0x30
    ICON_LAYERS        = 0x31
    ICON_GRID          = 0x32
    ICON_LIST          = 0x33
    ICON_TABLE         = 0x34
    ICON_CHART         = 0x35
    ICON_SLIDERS       = 0x36
    ICON_CHEVRON_UP    = 0x37
    ICON_CHEVRON_DOWN  = 0x38
    ICON_CHEVRON_LEFT  = 0x39
    ICON_CHEVRON_RIGHT = 0x3a
    ICON_ARROW_UP      = 0x3b
    ICON_ARROW_DOWN    = 0x3c
    ICON_ARROW_LEFT    = 0x3d
    ICON_ARROW_RIGHT   = 0x3e
    ICON_MENU          = 0x3f
    ICON_MORE          = 0x40
    ICON_PACKAGE       = 0x41
    ICON_FUEL          = 0x42
    ICON_ROUTE         = 0x43
    ICON_ROCKET        = 0x44
    ICON_EXPAND        = 0x45
    ICON_COLLAPSE      = 0x46
end
"""
    IconKind
    ICON_NONE
    ICON_PLAY
    ICON_PAUSE
    ICON_STOP
    ICON_SAVE
    ICON_FOLDER
    ICON_SETTINGS
    ICON_RESET
    ICON_ALERT
    ICON_LOCK
    ICON_UNLOCK
    ICON_SUN
    ICON_MOON
    ICON_PLUS
    ICON_MINUS
    ICON_CHECK
    ICON_CLOSE
    ICON_VALVE
    ICON_PUMP
    ICON_ZOOM_IN
    ICON_ZOOM_OUT
    ICON_THERM
    ICON_GAUGE
    ICON_SEARCH
    ICON_FILTER
    ICON_UNDO
    ICON_REDO
    ICON_COPY
    ICON_PASTE
    ICON_CUT
    ICON_TRASH
    ICON_EDIT
    ICON_REFRESH
    ICON_INFO
    ICON_WARNING
    ICON_ERROR
    ICON_EYE
    ICON_EYE_OFF
    ICON_PIN
    ICON_HOME
    ICON_FILE
    ICON_FILE_PLUS
    ICON_DOWNLOAD
    ICON_UPLOAD
    ICON_EXPORT
    ICON_IMPORT
    ICON_TERMINAL
    ICON_CODE
    ICON_BUG
    ICON_LAYERS
    ICON_GRID
    ICON_LIST
    ICON_TABLE
    ICON_CHART
    ICON_SLIDERS
    ICON_CHEVRON_UP
    ICON_CHEVRON_DOWN
    ICON_CHEVRON_LEFT
    ICON_CHEVRON_RIGHT
    ICON_ARROW_UP
    ICON_ARROW_DOWN
    ICON_ARROW_LEFT
    ICON_ARROW_RIGHT
    ICON_MENU
    ICON_MORE
    ICON_PACKAGE
    ICON_FUEL
    ICON_ROUTE
    ICON_ROCKET
    ICON_EXPAND
    ICON_COLLAPSE

Geometric vector icon kind (`UInt8` enum, 70 icons) rendered by [`draw_icon!`](@ref), [`ui_icon!`](@ref), and [`ui_icon_button!`](@ref).
"""
IconKind, ICON_PLAY, ICON_PAUSE, ICON_STOP, ICON_SAVE, ICON_FOLDER, ICON_SETTINGS, ICON_RESET,
ICON_ALERT, ICON_LOCK, ICON_UNLOCK, ICON_SUN, ICON_MOON, ICON_PLUS, ICON_MINUS, ICON_CHECK, ICON_CLOSE,
ICON_VALVE, ICON_PUMP, ICON_ZOOM_IN, ICON_ZOOM_OUT, ICON_THERM, ICON_GAUGE,
ICON_SEARCH, ICON_FILTER, ICON_UNDO, ICON_REDO, ICON_COPY, ICON_PASTE, ICON_CUT, ICON_TRASH,
ICON_EDIT, ICON_REFRESH, ICON_INFO, ICON_WARNING, ICON_ERROR, ICON_EYE, ICON_EYE_OFF, ICON_PIN,
ICON_HOME, ICON_FILE, ICON_FILE_PLUS, ICON_DOWNLOAD, ICON_UPLOAD, ICON_EXPORT, ICON_IMPORT,
ICON_TERMINAL, ICON_CODE, ICON_BUG, ICON_LAYERS, ICON_GRID, ICON_LIST, ICON_TABLE, ICON_CHART,
ICON_SLIDERS, ICON_CHEVRON_UP, ICON_CHEVRON_DOWN, ICON_CHEVRON_LEFT, ICON_CHEVRON_RIGHT,
ICON_ARROW_UP, ICON_ARROW_DOWN, ICON_ARROW_LEFT, ICON_ARROW_RIGHT, ICON_MENU, ICON_MORE,
ICON_PACKAGE, ICON_FUEL, ICON_ROUTE, ICON_ROCKET, ICON_EXPAND, ICON_COLLAPSE

function _draw_icon_media!(list::DrawList, icon::IconKind, x::Float32, y::Float32,
                           s::Float32, col::ColorRGBA)::Nothing
    sw = max(s * 0.11f0, 1.5f0)
    cx = x + s * 0.5f0
    cy = y + s * 0.5f0
    if icon == ICON_PLAY
        draw!(list, Triangle(
            Vec2(x + s * 0.25f0, y + s * 0.18f0),
            Vec2(x + s * 0.82f0, cy),
            Vec2(x + s * 0.25f0, y + s * 0.82f0)
        ), Fill(col))
    elseif icon == ICON_PAUSE
        bw = max(s * 0.20f0, 2.0f0)
        bh = s * 0.64f0
        draw!(list, RoundedRect(x + s * 0.22f0, y + s * 0.18f0, bw, bh, 1.0f0), Fill(col))
        draw!(list, RoundedRect(x + s * 0.58f0, y + s * 0.18f0, bw, bh, 1.0f0), Fill(col))
    elseif icon == ICON_STOP
        draw!(list, RoundedRect(x + s * 0.22f0, y + s * 0.22f0, s * 0.56f0, s * 0.56f0, 1.5f0), Fill(col))
    elseif icon == ICON_RESET
        draw!(list, Circle(cx, cy, s * 0.34f0), Stroke(col, sw))
        draw!(list, Triangle(
            Vec2(x + s * 0.72f0, y + s * 0.14f0),
            Vec2(x + s * 0.90f0, y + s * 0.34f0),
            Vec2(x + s * 0.62f0, y + s * 0.36f0)
        ), Fill(col))
    elseif icon == ICON_PLUS
        draw!(list, Line(x + s * 0.20f0, cy, x + s * 0.80f0, cy), Stroke(col, sw))
        draw!(list, Line(cx, y + s * 0.20f0, cx, y + s * 0.80f0), Stroke(col, sw))
    elseif icon == ICON_MINUS
        draw!(list, Line(x + s * 0.20f0, cy, x + s * 0.80f0, cy), Stroke(col, sw))
    elseif icon == ICON_CHECK
        draw!(list, Line(x + s * 0.20f0, y + s * 0.52f0, x + s * 0.42f0, y + s * 0.74f0), Stroke(col, sw))
        draw!(list, Line(x + s * 0.42f0, y + s * 0.74f0, x + s * 0.82f0, y + s * 0.26f0), Stroke(col, sw))
    else # ICON_CLOSE
        draw!(list, Line(x + s * 0.24f0, y + s * 0.24f0, x + s * 0.76f0, y + s * 0.76f0), Stroke(col, sw))
        draw!(list, Line(x + s * 0.76f0, y + s * 0.24f0, x + s * 0.24f0, y + s * 0.76f0), Stroke(col, sw))
    end
    return nothing
end

function _draw_icon_desktop!(list::DrawList, icon::IconKind, x::Float32, y::Float32,
                             s::Float32, col::ColorRGBA)::Nothing
    sw = max(s * 0.10f0, 1.4f0)
    cx = x + s * 0.5f0
    cy = y + s * 0.5f0
    if icon == ICON_SAVE
        draw!(list, RoundedRect(x + s * 0.16f0, y + s * 0.16f0, s * 0.68f0, s * 0.68f0, 2.0f0), Stroke(col, sw))
        draw!(list, Rect(x + s * 0.28f0, y + s * 0.16f0, s * 0.44f0, s * 0.24f0), Fill(col))
        draw!(list, Rect(x + s * 0.28f0, y + s * 0.56f0, s * 0.44f0, s * 0.24f0), Stroke(col, 1.2f0))
    elseif icon == ICON_FOLDER
        draw!(list, RoundedRect(x + s * 0.14f0, y + s * 0.28f0, s * 0.72f0, s * 0.52f0, 2.0f0), Stroke(col, sw))
        draw!(list, RoundedRect(x + s * 0.14f0, y + s * 0.20f0, s * 0.34f0, s * 0.14f0, 1.5f0), Fill(col))
    elseif icon == ICON_SETTINGS
        draw!(list, Circle(cx, cy, s * 0.24f0), Stroke(col, sw))
        r1 = s * 0.28f0
        r2 = s * 0.40f0
        for k in 0:5
            ang = Float32(k) * Float32(pi / 3.0)
            ca = cos(ang); sa = sin(ang)
            draw!(list, Line(cx + ca * r1, cy + sa * r1, cx + ca * r2, cy + sa * r2), Stroke(col, sw))
        end
    elseif icon == ICON_ALERT
        draw!(list, Triangle(
            Vec2(cx, y + s * 0.16f0),
            Vec2(x + s * 0.86f0, y + s * 0.82f0),
            Vec2(x + s * 0.14f0, y + s * 0.82f0)
        ), Stroke(col, sw))
        draw!(list, Line(cx, y + s * 0.38f0, cx, y + s * 0.60f0), Stroke(col, sw))
        draw!(list, Circle(cx, y + s * 0.72f0, max(sw * 0.6f0, 1.2f0)), Fill(col))
    elseif icon == ICON_LOCK || icon == ICON_UNLOCK
        draw!(list, RoundedRect(x + s * 0.22f0, y + s * 0.46f0, s * 0.56f0, s * 0.38f0, 2.0f0), Fill(col))
        shackle_x = icon == ICON_LOCK ? cx : (cx + s * 0.16f0)
        draw!(list, Circle(shackle_x, y + s * 0.36f0, s * 0.18f0), Stroke(col, sw))
    elseif icon == ICON_SUN
        draw!(list, Circle(cx, cy, s * 0.20f0), Fill(col))
        r1 = s * 0.28f0; r2 = s * 0.42f0
        for k in 0:7
            ang = Float32(k) * Float32(pi / 4.0)
            ca = cos(ang); sa = sin(ang)
            draw!(list, Line(cx + ca * r1, cy + sa * r1, cx + ca * r2, cy + sa * r2), Stroke(col, max(sw * 0.85f0, 1.2f0)))
        end
    else # ICON_MOON
        draw!(list, Circle(cx, cy, s * 0.32f0), Stroke(col, sw))
        draw!(list, Circle(cx - s * 0.08f0, cy, s * 0.24f0), Fill(col))
    end
    return nothing
end

function _draw_icon_controls!(list::DrawList, icon::IconKind, x::Float32, y::Float32,
                              s::Float32, col::ColorRGBA)::Nothing
    sw = max(s * 0.10f0, 1.4f0)
    cx = x + s * 0.5f0
    cy = y + s * 0.5f0
    if icon == ICON_VALVE
        # Classic bowtie P&ID valve symbol
        draw!(list, Triangle(
            Vec2(x + s * 0.16f0, y + s * 0.26f0),
            Vec2(cx, cy),
            Vec2(x + s * 0.16f0, y + s * 0.74f0)
        ), Fill(col))
        draw!(list, Triangle(
            Vec2(x + s * 0.84f0, y + s * 0.26f0),
            Vec2(cx, cy),
            Vec2(x + s * 0.84f0, y + s * 0.74f0)
        ), Fill(col))
        draw!(list, Line(cx, y + s * 0.22f0, cx, cy), Stroke(col, sw))
        draw!(list, Line(x + s * 0.34f0, y + s * 0.22f0, x + s * 0.66f0, y + s * 0.22f0), Stroke(col, sw))
    elseif icon == ICON_PUMP
        draw!(list, Circle(cx, cy, s * 0.34f0), Stroke(col, sw))
        draw!(list, Triangle(
            Vec2(x + s * 0.36f0, y + s * 0.28f0),
            Vec2(x + s * 0.74f0, cy),
            Vec2(x + s * 0.36f0, y + s * 0.72f0)
        ), Fill(col))
    elseif icon == ICON_ZOOM_IN || icon == ICON_ZOOM_OUT
        lcx = x + s * 0.42f0; lcy = y + s * 0.42f0; lr = s * 0.26f0
        draw!(list, Circle(lcx, lcy, lr), Stroke(col, sw))
        draw!(list, Line(lcx + lr * 0.7f0, lcy + lr * 0.7f0, x + s * 0.84f0, y + s * 0.84f0), Stroke(col, sw))
        draw!(list, Line(lcx - lr * 0.48f0, lcy, lcx + lr * 0.48f0, lcy), Stroke(col, max(sw * 0.8f0, 1.2f0)))
        if icon == ICON_ZOOM_IN
            draw!(list, Line(lcx, lcy - lr * 0.48f0, lcx, lcy + lr * 0.48f0), Stroke(col, max(sw * 0.8f0, 1.2f0)))
        end
    elseif icon == ICON_THERM
        draw!(list, Circle(cx, y + s * 0.72f0, s * 0.16f0), Fill(col))
        draw!(list, Line(cx, y + s * 0.18f0, cx, y + s * 0.70f0), Stroke(col, max(sw * 1.1f0, 2.0f0)))
    else # ICON_GAUGE
        draw!(list, Circle(cx, cy, s * 0.36f0), Stroke(col, sw))
        draw!(list, Line(cx, cy, x + s * 0.72f0, y + s * 0.30f0), Stroke(col, sw))
        draw!(list, Circle(cx, cy, max(sw * 0.75f0, 1.5f0)), Fill(col))
    end
    return nothing
end

function _draw_icon_edit!(list::DrawList, icon::IconKind, x::Float32, y::Float32,
                          s::Float32, col::ColorRGBA)::Nothing
    sw = max(s * 0.10f0, 1.4f0)
    cx = x + s * 0.5f0
    cy = y + s * 0.5f0
    if icon == ICON_SEARCH
        draw!(list, Circle(x + s * 0.42f0, y + s * 0.42f0, s * 0.25f0), Stroke(col, sw))
        draw!(list, Line(x + s * 0.60f0, y + s * 0.60f0, x + s * 0.84f0, y + s * 0.84f0), Stroke(col, sw))
    elseif icon == ICON_FILTER
        draw!(list, Triangle(Vec2(x + s * 0.16f0, y + s * 0.22f0), Vec2(x + s * 0.84f0, y + s * 0.22f0), Vec2(cx, y + s * 0.58f0)), Stroke(col, sw))
        draw!(list, Line(cx, y + s * 0.58f0, cx, y + s * 0.84f0), Stroke(col, sw))
    elseif icon == ICON_UNDO || icon == ICON_REDO || icon == ICON_REFRESH
        draw!(list, Circle(cx, cy, s * 0.32f0), Stroke(col, sw))
        ax = icon == ICON_UNDO ? (x + s * 0.20f0) : (x + s * 0.80f0)
        draw!(list, Triangle(Vec2(ax, y + s * 0.22f0), Vec2(ax, y + s * 0.44f0), Vec2(cx, y + s * 0.22f0)), Fill(col))
    elseif icon == ICON_COPY || icon == ICON_PASTE
        draw!(list, RoundedRect(x + s * 0.20f0, y + s * 0.26f0, s * 0.44f0, s * 0.54f0, 1.5f0), Stroke(col, sw))
        draw!(list, RoundedRect(x + s * 0.36f0, y + s * 0.16f0, s * 0.44f0, s * 0.54f0, 1.5f0), Stroke(col, sw))
    elseif icon == ICON_CUT
        draw!(list, Circle(x + s * 0.28f0, y + s * 0.72f0, s * 0.12f0), Stroke(col, sw))
        draw!(list, Circle(x + s * 0.72f0, y + s * 0.72f0, s * 0.12f0), Stroke(col, sw))
        draw!(list, Line(x + s * 0.34f0, y + s * 0.62f0, x + s * 0.72f0, y + s * 0.20f0), Stroke(col, sw))
        draw!(list, Line(x + s * 0.66f0, y + s * 0.62f0, x + s * 0.28f0, y + s * 0.20f0), Stroke(col, sw))
    elseif icon == ICON_TRASH
        draw!(list, Line(x + s * 0.20f0, y + s * 0.26f0, x + s * 0.80f0, y + s * 0.26f0), Stroke(col, sw))
        draw!(list, RoundedRect(x + s * 0.26f0, y + s * 0.26f0, s * 0.48f0, s * 0.56f0, 1.5f0), Stroke(col, sw))
    else # ICON_EDIT
        draw!(list, Line(x + s * 0.22f0, y + s * 0.78f0, x + s * 0.76f0, y + s * 0.24f0), Stroke(col, sw * 1.4f0))
        draw!(list, Line(x + s * 0.18f0, y + s * 0.82f0, x + s * 0.34f0, y + s * 0.80f0), Stroke(col, sw))
    end
    return nothing
end

function _draw_icon_status_files!(list::DrawList, icon::IconKind, x::Float32, y::Float32,
                                  s::Float32, col::ColorRGBA)::Nothing
    sw = max(s * 0.10f0, 1.4f0)
    cx = x + s * 0.5f0
    cy = y + s * 0.5f0
    if icon == ICON_INFO || icon == ICON_WARNING || icon == ICON_ERROR
        draw!(list, Circle(cx, cy, s * 0.36f0), Stroke(col, sw))
        draw!(list, Line(cx, y + s * 0.34f0, cx, y + s * 0.58f0), Stroke(col, sw))
        draw!(list, Circle(cx, y + s * 0.70f0, max(sw * 0.55f0, 1.2f0)), Fill(col))
    elseif icon == ICON_EYE || icon == ICON_EYE_OFF
        draw!(list, Circle(cx, cy, s * 0.14f0), Fill(col))
        draw!(list, RoundedRect(x + s * 0.14f0, y + s * 0.32f0, s * 0.72f0, s * 0.36f0, s * 0.18f0), Stroke(col, sw))
        icon == ICON_EYE_OFF && draw!(list, Line(x + s * 0.20f0, y + s * 0.80f0, x + s * 0.80f0, y + s * 0.20f0), Stroke(col, sw))
    elseif icon == ICON_PIN || icon == ICON_HOME
        if icon == ICON_HOME
            draw!(list, Triangle(Vec2(cx, y + s * 0.16f0), Vec2(x + s * 0.84f0, y + s * 0.46f0), Vec2(x + s * 0.16f0, y + s * 0.46f0)), Fill(col))
            draw!(list, Rect(x + s * 0.26f0, y + s * 0.46f0, s * 0.48f0, s * 0.36f0), Stroke(col, sw))
        else
            draw!(list, Circle(cx, y + s * 0.32f0, s * 0.18f0), Fill(col))
            draw!(list, Line(cx, y + s * 0.50f0, cx, y + s * 0.84f0), Stroke(col, sw))
        end
    elseif icon == ICON_FILE || icon == ICON_FILE_PLUS
        draw!(list, RoundedRect(x + s * 0.22f0, y + s * 0.16f0, s * 0.56f0, s * 0.68f0, 2.0f0), Stroke(col, sw))
        icon == ICON_FILE_PLUS && draw!(list, Line(x + s * 0.36f0, cy, x + s * 0.64f0, cy), Stroke(col, sw))
        icon == ICON_FILE_PLUS && draw!(list, Line(cx, y + s * 0.36f0, cx, y + s * 0.64f0), Stroke(col, sw))
    else # DOWNLOAD / UPLOAD / EXPORT / IMPORT
        up = (icon == ICON_UPLOAD || icon == ICON_EXPORT)
        draw!(list, Line(cx, y + s * 0.20f0, cx, y + s * 0.68f0), Stroke(col, sw))
        ty = up ? (y + s * 0.18f0) : (y + s * 0.70f0)
        by = up ? (y + s * 0.38f0) : (y + s * 0.50f0)
        draw!(list, Triangle(Vec2(cx, ty), Vec2(x + s * 0.32f0, by), Vec2(x + s * 0.68f0, by)), Fill(col))
        draw!(list, Line(x + s * 0.20f0, y + s * 0.80f0, x + s * 0.80f0, y + s * 0.80f0), Stroke(col, sw))
    end
    return nothing
end

function _draw_icon_dev_views!(list::DrawList, icon::IconKind, x::Float32, y::Float32,
                               s::Float32, col::ColorRGBA)::Nothing
    sw = max(s * 0.10f0, 1.4f0)
    cx = x + s * 0.5f0
    cy = y + s * 0.5f0
    if icon == ICON_TERMINAL || icon == ICON_CODE || icon == ICON_BUG
        draw!(list, RoundedRect(x + s * 0.14f0, y + s * 0.20f0, s * 0.72f0, s * 0.60f0, 2.0f0), Stroke(col, sw))
        draw!(list, Line(x + s * 0.26f0, y + s * 0.40f0, x + s * 0.42f0, cy), Stroke(col, sw))
        draw!(list, Line(x + s * 0.42f0, cy, x + s * 0.26f0, y + s * 0.60f0), Stroke(col, sw))
        draw!(list, Line(x + s * 0.48f0, y + s * 0.60f0, x + s * 0.70f0, y + s * 0.60f0), Stroke(col, sw))
    elseif icon == ICON_LAYERS || icon == ICON_GRID || icon == ICON_TABLE
        draw!(list, Rect(x + s * 0.18f0, y + s * 0.20f0, s * 0.64f0, s * 0.60f0), Stroke(col, sw))
        draw!(list, Line(x + s * 0.18f0, cy, x + s * 0.82f0, cy), Stroke(col, sw))
        draw!(list, Line(cx, y + s * 0.20f0, cx, y + s * 0.80f0), Stroke(col, sw))
    elseif icon == ICON_LIST || icon == ICON_SLIDERS
        for r in (0.28f0, 0.50f0, 0.72f0)
            draw!(list, Line(x + s * 0.20f0, y + s * r, x + s * 0.80f0, y + s * r), Stroke(col, sw))
        end
    else # ICON_CHART
        draw!(list, Rect(x + s * 0.20f0, y + s * 0.54f0, s * 0.14f0, s * 0.28f0), Fill(col))
        draw!(list, Rect(x + s * 0.43f0, y + s * 0.34f0, s * 0.14f0, s * 0.48f0), Fill(col))
        draw!(list, Rect(x + s * 0.66f0, y + s * 0.20f0, s * 0.14f0, s * 0.62f0), Fill(col))
    end
    return nothing
end

function _draw_icon_nav!(list::DrawList, icon::IconKind, x::Float32, y::Float32,
                         s::Float32, col::ColorRGBA)::Nothing
    sw = max(s * 0.11f0, 1.5f0)
    cx = x + s * 0.5f0
    cy = y + s * 0.5f0
    if icon == ICON_CHEVRON_UP || icon == ICON_ARROW_UP
        draw!(list, Line(x + s * 0.24f0, y + s * 0.62f0, cx, y + s * 0.34f0), Stroke(col, sw))
        draw!(list, Line(cx, y + s * 0.34f0, x + s * 0.76f0, y + s * 0.62f0), Stroke(col, sw))
    elseif icon == ICON_CHEVRON_DOWN || icon == ICON_ARROW_DOWN
        draw!(list, Line(x + s * 0.24f0, y + s * 0.38f0, cx, y + s * 0.66f0), Stroke(col, sw))
        draw!(list, Line(cx, y + s * 0.66f0, x + s * 0.76f0, y + s * 0.38f0), Stroke(col, sw))
    elseif icon == ICON_CHEVRON_LEFT || icon == ICON_ARROW_LEFT
        draw!(list, Line(x + s * 0.62f0, y + s * 0.24f0, x + s * 0.34f0, cy), Stroke(col, sw))
        draw!(list, Line(x + s * 0.34f0, cy, x + s * 0.62f0, y + s * 0.76f0), Stroke(col, sw))
    elseif icon == ICON_CHEVRON_RIGHT || icon == ICON_ARROW_RIGHT
        draw!(list, Line(x + s * 0.38f0, y + s * 0.24f0, x + s * 0.66f0, cy), Stroke(col, sw))
        draw!(list, Line(x + s * 0.66f0, cy, x + s * 0.38f0, y + s * 0.76f0), Stroke(col, sw))
    elseif icon == ICON_MENU
        for r in (0.28f0, 0.50f0, 0.72f0)
            draw!(list, Line(x + s * 0.18f0, y + s * r, x + s * 0.82f0, y + s * r), Stroke(col, sw))
        end
    else # ICON_MORE
        for r in (0.26f0, 0.50f0, 0.74f0)
            draw!(list, Circle(x + s * r, cy, max(sw * 0.7f0, 1.5f0)), Fill(col))
        end
    end
    return nothing
end

# The outline paths use a 24-unit grid with a two-unit optical margin.
@inline function _icon_outline!(list::DrawList, points::NTuple{N,Tuple{Int,Int}},
                                x::Float32, y::Float32, unit::Float32, stroke::Stroke) where N
    for i in 2:N
        a, b = points[i-1], points[i]
        draw!(list, Line(x + unit*a[1], y + unit*a[2], x + unit*b[1], y + unit*b[2]), stroke)
    end
    return nothing
end

function _draw_icon_instrument!(list::DrawList, icon::IconKind, x::Float32, y::Float32,
                                size::Float32, color::ColorRGBA)::Nothing
    u = size / 24f0
    ink = Stroke(color, max(1f0, 1.8f0*u))
    if icon == ICON_PACKAGE
        _icon_outline!(list, ((3,7),(12,2),(21,7),(21,17),(12,22),(3,17),(3,7)), x,y,u,ink)
        _icon_outline!(list, ((3,7),(12,12),(21,7)), x,y,u,ink)
        _icon_outline!(list, ((12,12),(12,22)), x,y,u,ink)
        _icon_outline!(list, ((8,4),(17,9)), x,y,u,ink)
    elseif icon == ICON_FUEL
        draw!(list, RoundedRect(x+4u, y+3u, 10u, 18u, 2u), ink)
        draw!(list, Rect(x+7u, y+6u, 4u, 5u), Fill(color))
        _icon_outline!(list, ((2,21),(16,21)), x,y,u,ink)
        _icon_outline!(list, ((14,12),(16,12),(17,13),(17,17),(18,18),(20,18),(21,17),(21,8),(17,4)), x,y,u,ink)
    elseif icon == ICON_ROUTE
        draw!(list, Circle(x+5u, y+18u, 2.5f0*u), ink)
        draw!(list, Circle(x+19u, y+6u, 2.5f0*u), ink)
        _icon_outline!(list, ((8,18),(17,18),(20,16),(20,14),(17,12),(7,12),(4,10),(4,8),(7,6),(16,6)), x,y,u,ink)
    elseif icon == ICON_ROCKET
        _icon_outline!(list, ((6,13),(13,6),(17,4),(21,3),(20,8),(18,11),(11,18),(6,13)), x,y,u,ink)
        _icon_outline!(list, ((10,9),(6,9),(2,13),(6,13)), x,y,u,ink)
        _icon_outline!(list, ((15,14),(15,18),(11,22),(11,18)), x,y,u,ink)
        _icon_outline!(list, ((3,21),(7,17)), x,y,u,ink)
        draw!(list, Circle(x+15u, y+9u, 1.9f0*u), Fill(color))
    else
        corner = icon == ICON_EXPAND ? 3f0 : 9f0
        tip = 12f0 - corner
        for dx in (-1f0,1f0), dy in (-1f0,1f0)
            cx = x + (12f0 + dx*tip)*u
            cy = y + (12f0 + dy*tip)*u
            draw!(list, Line(cx, cy, x + (12f0 + dx*corner)*u, cy), ink)
            draw!(list, Line(cx, cy, cx, y + (12f0 + dy*corner)*u), ink)
        end
    end
    return nothing
end

"""
    draw_icon!(list::DrawList, icon::IconKind, x::Float32, y::Float32, size::Float32, color::ColorRGBA)

Draw a pure-Core geometric vector [`IconKind`](@ref) directly into `list` (`0 B` allocation).
"""
function draw_icon!(list::DrawList, icon::IconKind, x::Float32, y::Float32,
                    size::Float32, color::ColorRGBA)::Nothing
    icon == ICON_NONE && return nothing
    s = max(size, 6.0f0)
    v = UInt8(icon)
    if v <= UInt8(ICON_STOP) || (v >= UInt8(ICON_PLUS) && v <= UInt8(ICON_CLOSE)) || icon == ICON_RESET
        _draw_icon_media!(list, icon, x, y, s, color)
    elseif v <= UInt8(ICON_MOON)
        _draw_icon_desktop!(list, icon, x, y, s, color)
    elseif v <= UInt8(ICON_GAUGE)
        _draw_icon_controls!(list, icon, x, y, s, color)
    elseif v <= UInt8(ICON_REFRESH)
        _draw_icon_edit!(list, icon, x, y, s, color)
    elseif v <= UInt8(ICON_IMPORT)
        _draw_icon_status_files!(list, icon, x, y, s, color)
    elseif v <= UInt8(ICON_SLIDERS)
        _draw_icon_dev_views!(list, icon, x, y, s, color)
    elseif v <= UInt8(ICON_MORE)
        _draw_icon_nav!(list, icon, x, y, s, color)
    else
        _draw_icon_instrument!(list, icon, x, y, s, color)
    end
    return nothing
end

@enum AnnunciatorState::UInt8 begin
    STATUS_OFF    = 0x00
    STATUS_OK     = 0x01
    STATUS_WARN   = 0x02
    STATUS_FAULT  = 0x03
    STATUS_LOCKED = 0x04
end
"""
    AnnunciatorState
    STATUS_OFF
    STATUS_OK
    STATUS_WARN
    STATUS_FAULT
    STATUS_LOCKED

Industrial annunciator LED status (`UInt8` enum) used by [`ui_led!`](@ref).
"""
AnnunciatorState, STATUS_OFF, STATUS_OK, STATUS_WARN, STATUS_FAULT, STATUS_LOCKED

"""
    GaugeConfig(; min_val = 0.0, max_val = 100.0, warn_val = 75.0, fault_val = 90.0, units = "", label = "", scientific = false)

Configuration for [`ui_gauge!`](@ref) defining range, warning/fault thresholds, units, and scientific formatting.
"""
struct GaugeConfig
    min_val::Float64
    max_val::Float64
    warn_val::Float64
    fault_val::Float64
    units::String
    label::String
    scientific::Bool
end

function GaugeConfig(; min_val::Float64 = 0.0,
                     max_val::Float64 = 100.0,
                     warn_val::Float64 = 75.0,
                     fault_val::Float64 = 90.0,
                     units::String = "",
                     label::String = "",
                     scientific::Bool = false)
    return GaugeConfig(min_val, max_val, warn_val, fault_val, units, label, scientific)
end

"""
    GaugeRenderReq

Per-frame render request bridging [`ui_gauge!`](@ref) with [`LayoutBuffer`](@ref).
"""
struct GaugeRenderReq
    val::Float64
    cfg::GaugeConfig
end
