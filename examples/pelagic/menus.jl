function choose(ui, labels, value)
    for i in 1:3
        label = labels[i]
        if ui_menu_item!(ui, widget_id(label), label; checkable=true, checked=i==value)
            value = i
        end
    end
    return value
end

function toggle(ui, label, value)
    clicked = ui_menu_item!(ui, widget_id(label), label; checkable=true, checked=value)
    return clicked ? !value : value
end

function menus!(ui, a)
    begin_menu_bar!(ui; height=42f0)
    if begin_menu!(ui, widget_id("survey"), "Survey"; width=222f0)
        if begin_submenu!(ui, widget_id("region"), "Survey area"; icon=ICON_FOLDER, width=205f0)
            area = choose(ui, REGIONS, a.selected)
            if area != a.selected
                a.selected = area
                rebuild!(a)
            end
            end_submenu!(ui)
        end
        if begin_submenu!(ui, widget_id("path"), "Route"; icon=ICON_ROUTE, width=200f0)
            a.route = choose(ui, ROUTES, a.route)
            end_submenu!(ui)
        end
        ui_menu_separator!(ui)
        if ui_menu_item!(ui, widget_id("restart"), "Restart pass"; icon=ICON_RESET, shortcut="R")
            a.t = 0f0
            a.pinned = false
        end
        end_menu!(ui)
    end
    if begin_menu!(ui, widget_id("sonar"), "Sonar"; width=206f0)
        if begin_submenu!(ui, widget_id("width"), "Beam width"; width=194f0)
            a.width = choose(ui, ("Narrow","Standard","Wide"), a.width)
            end_submenu!(ui)
        end
        a.beam = toggle(ui, "Show footprint", a.beam)
        ui_menu_separator!(ui)
        if ui_menu_item!(ui, widget_id("follow"), "Follow vessel"; disabled=!a.pinned)
            a.pinned = false
        end
        end_menu!(ui)
    end
    if begin_menu!(ui, widget_id("layers"), "Layers"; width=221f0)
        if begin_submenu!(ui, widget_id("style"), "Depth palette"; icon=ICON_LAYERS)
            style = choose(ui, STYLES, a.style)
            if style != a.style
                a.style = style
                shade!(a)
            end
            end_submenu!(ui)
        end
        ui_menu_separator!(ui)
        a.grid = toggle(ui, "Reference grid", a.grid)
        a.track = toggle(ui, "Planned route", a.track)
        contour = toggle(ui, "25 m contours", a.contours)
        if contour != a.contours
            a.contours = contour
            shade!(a)
        end
        end_menu!(ui)
    end
    if begin_menu!(ui, widget_id("time"), "Playback"; width=220f0)
        if ui_menu_item!(ui, widget_id("pause"), a.running ? "Pause" : "Resume"; shortcut="Space")
            a.running = !a.running
        end
        ui_menu_separator!(ui)
        a.speed = choose(ui, ("1×   Real time","2×   Cruise","3×   Fast scan"), a.speed)
        end_menu!(ui)
    end
    if begin_menu!(ui, widget_id("stations"), "Stations"; width=220f0)
        if begin_submenu!(ui, widget_id("store"), "Save sounding"; icon=ICON_PIN)
            for i in 1:4
                label = STATIONS[i]
                if ui_menu_item!(ui, widget_id(label), label; checkable=true, checked=a.marks[i].area!=0)
                    u, z = a.pinned ? (a.x,a.y) : route_position(a.route,a.t)
                    a.marks[i] = Station(a.selected,u,z)
                end
            end
            end_submenu!(ui)
        end
        if begin_submenu!(ui, widget_id("recall"), "Return to"; icon=ICON_ROUTE)
            for i in 1:4
                label = STATIONS[i]
                mark = a.marks[i]
                if ui_menu_item!(ui, widget_id(label), label; disabled=mark.area==0)
                    a.x, a.y, a.pinned = mark.x, mark.y, true
                    if a.selected != mark.area
                        a.selected = mark.area
                        rebuild!(a)
                    end
                end
            end
            end_submenu!(ui)
        end
        ui_menu_separator!(ui)
        if ui_menu_item!(ui, widget_id("erase"), "Clear stations"; icon=ICON_TRASH)
            fill!(a.marks,Station(0,0f0,0f0))
        end
        end_menu!(ui)
    end
    end_menu_bar!(ui)
    return nothing
end

function interact!(v, a, input)
    key = input.last_key
    if key == 32 || (input.mouse_clicked && hover(v,1078,60,114,40))
        a.running = !a.running
    elseif key == 114
        a.t = 0f0
        a.pinned = false
    elseif key == 115 || (input.mouse_clicked && hover(v,1200,60,96,40))
        a.speed = mod1(a.speed+1,3)
    elseif 49 <= key <= 51
        a.selected = Int(key)-48
        rebuild!(a)
    elseif input.mouse_clicked && hover(v,28,126,900,432)
        a.x = (v.mx-28)/900f0
        a.y = (v.my-126)/432f0
        a.pinned = true
    elseif key == KEY_ESCAPE || (input.mouse_clicked && hover(v,974,480,294,52))
        a.pinned = false
    end
end
