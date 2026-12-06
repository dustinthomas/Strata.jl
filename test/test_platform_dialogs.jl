using Test
using Strata

@testset "M8-S1: Cross-Platform Layer & Pure-Core File Dialog" begin
    @testset "Platform OS abstraction & command builders" begin
        @test !isempty(Strata.LIBSDL2)
        @test !isempty(Strata.LIBFREETYPE)
        @test !isempty(platform_temp_dir())
        @test platform_os_symbol() in (:linux, :macos, :windows)
        @test length(platform_regular_font_paths()) >= 3
        @test length(platform_mono_font_paths()) >= 3
        @test length(platform_bold_font_paths()) >= 2
        if platform_os_symbol() === :linux
            rpaths = platform_regular_font_paths()
            @test any(p -> occursin("dejavu-sans-fonts/DejaVuSans.ttf", p), rpaths)
            @test any(p -> occursin("truetype/DejaVuSans.ttf", p), rpaths)
        end

        for os in (:linux, :macos, :windows)
            c_open = platform_build_file_dialog_cmd(os, "Open 'Test' \"File\"", "/tmp/work", "jl", 0x00)
            c_save = platform_build_file_dialog_cmd(os, "Save Layout", "/tmp/work", "ini", 0x01; default_name = "studio.ini")
            c_dir  = platform_build_file_dialog_cmd(os, "Pick Folder", "/tmp/work", "", 0x02)
            @test !isempty(c_open) && !isempty(c_save) && !isempty(c_dir)
            if os === :linux
                @test occursin("zenity", c_open) && occursin("kdialog", c_open)
                @test occursin("--save", c_save)
                @test occursin("--directory", c_dir)
            elseif os === :macos
                @test occursin("osascript", c_open)
                @test occursin("choose file name", c_save)
                @test occursin("choose folder", c_dir)
            else
                @test occursin("OpenFileDialog", c_open)
                @test occursin("SaveFileDialog", c_save)
                @test occursin("FolderBrowserDialog", c_dir)
                @test occursin("\$env:STRATA_DIALOG_TITLE", c_open)
                @test !occursin("Open 'Test'", c_open)
                @test !occursin("/tmp/work", c_open)
                @test !occursin("studio.ini", c_save)
            end
        end

        if Sys.iswindows()
            @testset "Windows PowerShell dialog env-var literal round-trip & injection safety" begin
                mktempdir() do td
                    old_pwd = pwd()
                    cd(td)
                    try
                        sentinel = joinpath(td, "pwned_sentinel.txt")
                        real_names = String[
                            "back`tick.txt",
                            "\$(New-Item pwned_sentinel.txt).txt",
                            "single'quote.txt",
                            "uni_rdq\u201dquote.txt",
                            "uni_rsq\u2019quote.txt",
                            "'; New-Item pwned_sentinel.txt; '.txt",
                            "\u2019; New-Item pwned_sentinel.txt; \u2019.txt",
                            "comb`_'_\u2019_\u201d_\$(New-Item pwned_sentinel.txt).txt",
                        ]
                        for nm in real_names
                            p = joinpath(td, nm)
                            write(p, "ok")
                            @test isfile(p)
                            raw_cmd = platform_build_file_dialog_cmd(:windows, p, p, "", 0x01; default_name = nm)
                            @test !occursin(nm, raw_cmd)
                            headless_cmd = replace(raw_cmd, "if(\$d.ShowDialog() -eq 'OK'){Write-Output \$d.FileName}" => "if(Test-Path -LiteralPath \$env:STRATA_DIALOG_DIR){Write-Output \$d.Title}")
                            got = Strata._win_run_ps_with_dialog_env(headless_cmd, p, p, "All Files|*.*", nm)
                            @test Vector{UInt8}(codeunits(got)) == Vector{UInt8}(codeunits(p))
                            @test !isfile(sentinel)
                        end

                        quote_cases = String[
                            joinpath(td, "a\"b.txt"),
                            "\"; New-Item pwned_sentinel.txt; \"",
                            "a\"b`c'd\u2019e\u201df\$(New-Item pwned_sentinel.txt)",
                        ]
                        for s in quote_cases
                            raw_cmd = platform_build_file_dialog_cmd(:windows, s, s, "", 0x01; default_name = s)
                            @test !occursin(s, raw_cmd)
                            headless_cmd = replace(raw_cmd, "if(\$d.ShowDialog() -eq 'OK'){Write-Output \$d.FileName}" => "Write-Output \$d.Title")
                            got = Strata._win_run_ps_with_dialog_env(headless_cmd, s, s, "All Files|*.*", s)
                            @test Vector{UInt8}(codeunits(got)) == Vector{UInt8}(codeunits(s))
                            @test !isfile(sentinel)
                        end
                    finally
                        cd(old_pwd)
                    end
                end
            end
        end
    end

    @testset "Pure-Core ui_file_dialog! & Shell file_dialog_scan_dir!" begin
        atlas = empty_sdf_atlas()
        input = InputState()
        ui = UIContext(atlas, input)
        list = DrawList(4096)
        st = FileDialogState()
        dlg_id = widget_id("m8_fd")

        open_file_dialog!(st; mode = FILE_DIALOG_OPEN, title = "Open Source", start_dir = "/proj", filter_ext = "jl")
        @test st.is_open
        @test st.needs_scan
        file_dialog_set_entries!(st, [
            FileEntry("src", true, Int64(0)),
            FileEntry("main.jl", false, Int64(120)),
            FileEntry("notes.txt", false, Int64(42))
        ])
        @test !st.needs_scan
        @test st.entry_count == Int32(3)

        # Warmup & steady-state 0 B/frame
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
        ui_file_dialog!(ui, dlg_id, st)
        end_frame!(ui, list)

        function _fd_frame(u, l, id, s)
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
            res = ui_file_dialog!(u, id, s)
            end_frame!(u, l)
            return res
        end
        _fd_frame(ui, list, dlg_id, st)
        @test (@allocated _fd_frame(ui, list, dlg_id, st)) == 0

        # Click directory row "src" -> navigates into /proj/src and flags needs_scan
        push_id!(ui, Int32(1))
        r_src = widget_rect(ui, Strata._scoped_id(ui, widget_id("fd_row")))
        pop_id!(ui)
        input.mouse_x = r_src.x + 12.0f0; input.mouse_y = r_src.y + 10.0f0; input.mouse_clicked = true
        acc1, scan1 = _fd_frame(ui, list, dlg_id, st)
        input.mouse_clicked = false
        @test !acc1 && scan1
        @test text_buffer_string(st.dir_buf) == "/proj/src"

        # Click "Up" -> returns to /proj and flags needs_scan
        r_up = widget_rect(ui, widget_id("fd_up"))
        input.mouse_x = r_up.x + 12.0f0; input.mouse_y = r_up.y + 10.0f0; input.mouse_clicked = true
        _, scan2 = _fd_frame(ui, list, dlg_id, st)
        input.mouse_clicked = false
        @test scan2
        @test text_buffer_string(st.dir_buf) == "/proj"

        # Click file row "main.jl" then click Open -> accepted == true
        push_id!(ui, Int32(2))
        r_jl = widget_rect(ui, Strata._scoped_id(ui, widget_id("fd_row")))
        pop_id!(ui)
        input.mouse_x = r_jl.x + 12.0f0; input.mouse_y = r_jl.y + 10.0f0; input.mouse_clicked = true
        _fd_frame(ui, list, dlg_id, st)
        input.mouse_clicked = false
        @test text_buffer_string(st.filename_buf) == "main.jl"

        r_ok = widget_rect(ui, widget_id("fd_ok"))
        input.mouse_x = r_ok.x + 12.0f0; input.mouse_y = r_ok.y + 10.0f0; input.mouse_clicked = true
        acc2, _ = _fd_frame(ui, list, dlg_id, st)
        input.mouse_clicked = false
        @test acc2
        @test !st.is_open
        @test st.result_path == "/proj/main.jl"

        # Save & Folder modes + Esc cancel
        open_file_dialog!(st; mode = FILE_DIALOG_SAVE, title = "Save INI", start_dir = "/tmp", default_name = "out.ini")
        _fd_frame(ui, list, dlg_id, st)
        input.mouse_x = r_ok.x + 12.0f0; input.mouse_y = r_ok.y + 10.0f0; input.mouse_clicked = true
        acc_s, _ = _fd_frame(ui, list, dlg_id, st)
        input.mouse_clicked = false
        @test acc_s && st.result_path == "/tmp/out.ini"

        open_file_dialog!(st; mode = FILE_DIALOG_FOLDER, title = "Select Dir", start_dir = "/tmp")
        _fd_frame(ui, list, dlg_id, st)
        input.last_key = KEY_ESCAPE
        _fd_frame(ui, list, dlg_id, st)
        input.last_key = Int32(0)
        @test !st.is_open && !st.accepted
        # Verify modal_active clears cleanly on the very next frame after close
        _fd_frame(ui, list, dlg_id, st)
        @test !ui.overlays.modal_active

        # Filtered virtualization: 30 .txt + 1 .jl at index 31 must show target.jl on page 1
        many = FileEntry[FileEntry("skip_$k.txt", false, Int64(10)) for k in 1:30]
        push!(many, FileEntry("target.jl", false, Int64(99)))
        open_file_dialog!(st; mode = FILE_DIALOG_OPEN, start_dir = "/proj", filter_ext = "jl")
        file_dialog_set_entries!(st, many)
        @test st.filtered_count == Int32(1)
        _fd_frame(ui, list, dlg_id, st)
        push_id!(ui, Int32(31))
        r_tgt = widget_rect(ui, Strata._scoped_id(ui, widget_id("fd_row")))
        pop_id!(ui)
        @test r_tgt.w > 0.0f0 && r_tgt.h > 0.0f0

        # Real directory scan via Shell helper
        mktempdir() do td
            write(joinpath(td, "alpha.jl"), "x = 1\n")
            mkdir(joinpath(td, "sub"))
            open_file_dialog!(st; start_dir = td)
            cnt = file_dialog_scan_dir!(st)
            @test cnt == Int32(2)
            @test st.entries[1].name == "alpha.jl" && !st.entries[1].is_dir
            @test st.entries[2].name == "sub" && st.entries[2].is_dir
        end

        # _fd_parent_dir: Unix and Windows drive-root semantics
        @test Strata._fd_parent_dir("/proj/src") == "/proj"
        @test Strata._fd_parent_dir("/proj") == "/"
        @test Strata._fd_parent_dir("/:x") == "/"
        @test Strata._fd_parent_dir("/") == "/"
        @test Strata._fd_parent_dir("rel") == "."
        if Sys.iswindows()
            @test Strata._fd_parent_dir("C:\\Users\\a") == "C:\\Users"
            @test Strata._fd_parent_dir("C:\\Users") == "C:\\"
            @test Strata._fd_parent_dir("C:\\") == "C:\\"
            @test Strata._fd_parent_dir("C:/") == "C:/"
            @test Strata._fd_parent_dir("c:") == "c:\\"
            @test !Strata._fd_is_win_drive("/:x", 3)
            @test !Strata._fd_is_win_drive("1:\\foo", 6)
        else
            @test !Strata._fd_is_win_drive("C:\\Users", 8)
        end

        if @isdefined(assert_zero_dynamic_dispatch)
            assert_zero_dynamic_dispatch(ui_file_dialog!, (UIContext, WidgetID, FileDialogState))
        end
    end
end

@testset "M13-S3: Cross-Platform Font Paths, Libs & Dark Mode" begin
    @test platform_os_symbol() in (:linux, :macos, :windows)
    @test !isempty(platform_regular_font_paths())
    @test !isempty(platform_mono_font_paths())
    @test !isempty(platform_bold_font_paths())
    @test !isempty(Strata.LIBSDL2)
    @test !isempty(Strata.LIBFREETYPE)
    @test platform_is_dark_mode() isa Bool
    cmd_mac = platform_build_file_dialog_cmd(:macos, "Save File", "", "png", 0x01)
    @test startswith(cmd_mac, "osascript")
    cmd_win = platform_build_file_dialog_cmd(:windows, "Pick Folder", "", "", 0x02)
    @test occursin("FolderBrowserDialog", cmd_win)

    @testset "_platform_is_valid_unc_rest exact UNC path validation" begin
        @test Strata._platform_is_valid_unc_rest("", 1, false) === false
        @test Strata._platform_is_valid_unc_rest("ab", 3, true) === false

        # !allow_fwd rejects forward slashes anywhere from start_idx
        @test Strata._platform_is_valid_unc_rest("\\\\?\\UNC\\srv\\sh/sub", 9, false) === false
        @test Strata._platform_is_valid_unc_rest("\\\\?\\UNC\\srv/sh", 9, false) === false
        @test Strata._platform_is_valid_unc_rest("\\\\?\\UNC\\srv\\share\\sub", 9, false) === true

        # allow_fwd=true accepts forward and mixed separators
        @test Strata._platform_is_valid_unc_rest("//srv/share", 3, true) === true
        @test Strata._platform_is_valid_unc_rest("\\\\srv/share/dir", 3, true) === true

        # Empty server or missing share separator
        @test Strata._platform_is_valid_unc_rest("\\\\\\share", 3, true) === false
        @test Strata._platform_is_valid_unc_rest("///share", 3, true) === false
        @test Strata._platform_is_valid_unc_rest("\\\\srv", 3, true) === false

        # Rejected server names: ".", "?", ".."
        @test Strata._platform_is_valid_unc_rest("\\\\.\\share", 3, true) === false
        @test Strata._platform_is_valid_unc_rest("\\\\?\\share", 3, true) === false
        @test Strata._platform_is_valid_unc_rest("\\\\..\\share", 3, true) === false

        # Valid 1- and 2-char server names and 3-char "..x" (not rejected as "..")
        @test Strata._platform_is_valid_unc_rest("\\\\a\\sh", 3, true) === true
        @test Strata._platform_is_valid_unc_rest("\\\\.a\\sh", 3, true) === true
        @test Strata._platform_is_valid_unc_rest("\\\\a.\\sh", 3, true) === true
        @test Strata._platform_is_valid_unc_rest("\\\\..x\\sh", 3, true) === true

        # Empty share or rejected share names: ".", ".." (including allow_fwd '/' terminator)
        @test Strata._platform_is_valid_unc_rest("\\\\srv\\", 3, true) === false
        @test Strata._platform_is_valid_unc_rest("\\\\srv\\\\dir", 3, true) === false
        @test Strata._platform_is_valid_unc_rest("\\\\srv\\.", 3, true) === false
        @test Strata._platform_is_valid_unc_rest("\\\\srv\\.\\x", 3, true) === false
        @test Strata._platform_is_valid_unc_rest("\\\\srv\\./x", 3, true) === false
        @test Strata._platform_is_valid_unc_rest("//srv/./x", 3, true) === false
        @test Strata._platform_is_valid_unc_rest("\\\\srv\\..", 3, true) === false
        @test Strata._platform_is_valid_unc_rest("\\\\srv\\..\\x", 3, true) === false
        @test Strata._platform_is_valid_unc_rest("\\\\srv\\../x", 3, true) === false
        @test Strata._platform_is_valid_unc_rest("//srv/../x", 3, true) === false

        # Valid 1-, 2-, and 3-char share names (including "?" and "..x")
        @test Strata._platform_is_valid_unc_rest("\\\\srv\\a", 3, true) === true
        @test Strata._platform_is_valid_unc_rest("\\\\srv\\.a", 3, true) === true
        @test Strata._platform_is_valid_unc_rest("\\\\srv\\a.", 3, true) === true
        @test Strata._platform_is_valid_unc_rest("\\\\srv\\?", 3, true) === true
        @test Strata._platform_is_valid_unc_rest("\\\\srv\\..x", 3, true) === true
    end
end
