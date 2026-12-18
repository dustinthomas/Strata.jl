using Test
using Strata

module _TrimBuildHelperTest
    include(joinpath(@__DIR__, "..", "scripts", "trim_build_helper.jl"))
end

@testset "Issue #76: Trim Build & Test Tempdir Cleanup" begin
    # 1. platform_temp_dir() honors valid TMPDIR/TEMP/TMP overrides and rejects untrusted ones
    mktempdir() do td
        withenv("TMPDIR" => td, "TEMP" => td, "TMP" => td) do
            @test platform_temp_dir() == td
        end
        if !Sys.iswindows()
            withenv("TMPDIR" => td * "/") do
                @test platform_temp_dir() == td
            end
            withenv("TMPDIR" => nothing) do
                @test platform_temp_dir() == "/tmp"
            end
            for bad in ("", "/", "///", "rel_tmp", ".", "..", "/tmp/../tmp",
                        joinpath(td, ".."), joinpath(td, "missing"))
                withenv("TMPDIR" => bad) do
                    @test platform_temp_dir() == "/tmp"
                end
            end

            reg_file = joinpath(td, "not_a_dir.txt")
            write(reg_file, "x")
            withenv("TMPDIR" => reg_file) do
                @test platform_temp_dir() == "/tmp"
            end

            target_dir = joinpath(td, "real_target")
            mkdir(target_dir)
            sym_dir = joinpath(td, "sym_target")
            symlink(target_dir, sym_dir)
            dangling = joinpath(td, "dangling_sym")
            symlink(joinpath(td, "missing_target"), dangling)
            for bad_sym in (sym_dir, sym_dir * "/", dangling)
                withenv("TMPDIR" => bad_sym) do
                    @test platform_temp_dir() == "/tmp"
                end
            end

            if ccall(:geteuid, UInt32, ()) != UInt32(0)
                ro_dir = joinpath(td, "ro_dir")
                mkdir(ro_dir)
                chmod(ro_dir, 0o555)
                try
                    withenv("TMPDIR" => ro_dir) do
                        @test platform_temp_dir() == "/tmp"
                    end
                finally
                    chmod(ro_dir, 0o755)
                end
            end
        end
        @test Strata._platform_valid_temp_dir("/tmp/a\0b") == ""
    end

    # 2. trim_build_helper.jl rejects untrusted parents, cleans up on error/interrupt, and enforces inode ownership
    mktempdir() do td
        withenv("TMPDIR" => td, "TEMP" => td, "TMP" => td) do
            @test _TrimBuildHelperTest._safe_temp_parent() == td
        end
        if !Sys.iswindows()
            sym = joinpath(td, "sym")
            mkdir(joinpath(td, "real"))
            symlink(joinpath(td, "real"), sym)
            expected_fallback = Sys.isapple() ? "/private/tmp" : "/tmp"
            @test !islink(expected_fallback)
            for bad in ("", "rel_path", joinpath(td, ".."), joinpath(td, "missing"), sym, sym * "/")
                withenv("TMPDIR" => bad) do
                    @test _TrimBuildHelperTest._safe_temp_parent() == expected_fallback
                end
            end

            # Trusted system temp symlink validation: requires symlink -> exact target, sticky bit, non-symlink target, and root ownership
            sticky_dir = joinpath(td, "sticky_dir")
            nosticky_dir = joinpath(td, "nosticky_dir")
            mkdir(sticky_dir)
            mkdir(nosticky_dir)
            chmod(sticky_dir, 0o1700)
            chmod(nosticky_dir, 0o700)
            sym_sticky = joinpath(td, "sym_sticky")
            sym_nosticky = joinpath(td, "sym_nosticky")
            sym_dangling = joinpath(td, "sym_dangling_trusted")
            symlink(sticky_dir, sym_sticky)
            symlink(nosticky_dir, sym_nosticky)
            symlink(joinpath(td, "missing_sticky"), sym_dangling)
            try
                real_sticky = realpath(sticky_dir)
                @test _TrimBuildHelperTest._trusted_system_temp_symlink(sym_sticky, real_sticky; require_root = false) == real_sticky
                @test _TrimBuildHelperTest._trusted_system_temp_symlink(sym_sticky, joinpath(td, "other"); require_root = false) == ""
                @test _TrimBuildHelperTest._trusted_system_temp_symlink(sym_nosticky, realpath(nosticky_dir); require_root = false) == ""
                @test _TrimBuildHelperTest._trusted_system_temp_symlink(sticky_dir, real_sticky; require_root = false) == ""
                @test _TrimBuildHelperTest._trusted_system_temp_symlink(sym_dangling, joinpath(td, "missing_sticky"); require_root = false) == ""
                if ccall(:geteuid, UInt32, ()) != UInt32(0)
                    @test _TrimBuildHelperTest._trusted_system_temp_symlink(sym_sticky, real_sticky) == ""
                end
            finally
                chmod(sticky_dir, 0o755)
                chmod(nosticky_dir, 0o755)
            end

            # Ownership/inode guard: if workdir is swapped for a symlink to victim_dir, victim_dir must not be deleted
            victim_dir = joinpath(td, "victim_dir")
            mkdir(victim_dir)
            sentinel = joinpath(victim_dir, "keep.txt")
            write(sentinel, "do_not_delete")
            mktempdir() do private_tmp
                swapped_path = Ref("")
                withenv("TMPDIR" => private_tmp) do
                    _TrimBuildHelperTest.with_clean_tempdir(; prefix = "strata_own_") do workdir
                        swapped_path[] = workdir
                        rm(workdir; recursive = true, force = true)
                        symlink(victim_dir, workdir)
                    end
                end
                @test islink(swapped_path[])
                @test isdir(victim_dir) && isfile(sentinel) && read(sentinel, String) == "do_not_delete"
                rm(swapped_path[]; force = true)
                @test isempty(readdir(private_tmp))
            end
        end

        # Cleanup on ErrorException and InterruptException inside private TMPDIR
        mktempdir() do private_tmp
            withenv("TMPDIR" => private_tmp, "TEMP" => private_tmp, "TMP" => private_tmp) do
                captured_err = Ref("")
                @test_throws ErrorException _TrimBuildHelperTest.with_clean_tempdir(; prefix = "strata_err_") do w
                    captured_err[] = w
                    error("boom")
                end
                @test !isdir(captured_err[])
                @test isempty(readdir(private_tmp))

                captured_int = Ref("")
                @test_throws InterruptException _TrimBuildHelperTest.with_clean_tempdir(; prefix = "strata_int_") do w
                    captured_int[] = w
                    throw(InterruptException())
                end
                @test !isdir(captured_int[])
                @test isempty(readdir(private_tmp))
            end
        end
    end

    # 3. run_in_clean_tmpdir isolates and removes juliac-style mktempdir(cleanup=false) inside private TMPDIR
    julia_exe = first(Base.julia_cmd().exec)
    mktempdir() do marker_dir
        child_script = joinpath(marker_dir, "fake_juliac.jl")
        marker_ok = joinpath(marker_dir, "leaked_ok.txt")
        marker_fail = joinpath(marker_dir, "leaked_fail.txt")
        write(child_script, """
        marker = ARGS[1]
        should_fail = ARGS[2] == "fail"
        d = mktempdir(; cleanup = false)
        write(joinpath(d, "img.a"), b"fake_img_a")
        write(marker, d)
        should_fail && exit(1)
        """)

        mktempdir() do private_tmp
            withenv("TMPDIR" => private_tmp, "TEMP" => private_tmp, "TMP" => private_tmp) do
                _TrimBuildHelperTest.run_in_clean_tmpdir(`$julia_exe --startup-file=no $child_script $marker_ok ok`)
            end
            leaked_ok = read(marker_ok, String)
            @test !isdir(leaked_ok)
            @test !isdir(dirname(leaked_ok))
            @test startswith(leaked_ok, private_tmp)
            @test isempty(readdir(private_tmp))
        end

        mktempdir() do private_tmp
            withenv("TMPDIR" => private_tmp, "TEMP" => private_tmp, "TMP" => private_tmp) do
                @test_throws Base.ProcessFailedException _TrimBuildHelperTest.run_in_clean_tmpdir(
                    `$julia_exe --startup-file=no $child_script $marker_fail fail`
                )
            end
            leaked_fail = read(marker_fail, String)
            @test !isdir(leaked_fail)
            @test !isdir(dirname(leaked_fail))
            @test startswith(leaked_fail, private_tmp)
            @test isempty(readdir(private_tmp))
        end

        if !Sys.iswindows()
            marker_bad = joinpath(marker_dir, "leaked_bad_tmp.txt")
            withenv("TMPDIR" => "relative_bad_dir") do
                _TrimBuildHelperTest.run_in_clean_tmpdir(`$julia_exe --startup-file=no $child_script $marker_bad ok`)
            end
            leaked_bad = read(marker_bad, String)
            @test !isdir(leaked_bad)
            @test !isdir(dirname(leaked_bad))
        end
    end

    # 4. Our own helpers & crap_score.jl coverage-failure exit propagation leave private TMPDIR empty
    mktempdir() do private_tmp
        recorded_td = Ref("")
        withenv("TMPDIR" => private_tmp, "TEMP" => private_tmp, "TMP" => private_tmp) do
            _TrimBuildHelperTest.with_clean_tempdir(; prefix = "strata_helper_") do td
                recorded_td[] = td
                fb = Framebuffer(16, 16)
                clear!(fb, rgba(10, 20, 30))
                cap_p = joinpath(td, "app_cap.png")
                @test dev_capture_frame_png!(fb, cap_p) && isfile(cap_p)

                png_p = joinpath(td, "export.png")
                @test export_png(png_p, fb) && isfile(png_p)

                sc = DesignScene("cleanup_test")
                sgui_p = joinpath(td, "scene.sgui")
                @test sgui_save_file(sgui_p, sc) && isfile(sgui_p)
                @test !isfile(sgui_p * ".tmp")

                ini_p = joinpath(td, "theme.ini")
                @test save_theme_ini(ini_p, dark_theme()) && isfile(ini_p)

                geom_p = joinpath(td, "geom.ini")
                @test save_window_geometry!(geom_p, 10, 20, 800, 600) && isfile(geom_p)
            end
        end
        @test !isdir(recorded_td[])
        @test !isfile(joinpath(recorded_td[], "app_cap.png"))
        @test isempty(readdir(private_tmp))

        # scripts/crap_score.jl must propagate non-zero coverage exit code and clean up its tempdir
        root_dir = normpath(joinpath(@__DIR__, ".."))
        crap_script = joinpath(root_dir, "scripts", "crap_score.jl")
        cmd = addenv(
            `$julia_exe --startup-file=no --project=$root_dir $crap_script --strict-core`,
            "TMPDIR" => private_tmp, "TEMP" => private_tmp, "TMP" => private_tmp,
            "STRATA_CRAP_COV_EXPR" => "exit(7)"
        )
        proc = run(pipeline(cmd; stdout = devnull, stderr = devnull); wait = false)
        wait(proc)
        @test proc.exitcode == 7
        @test isempty(readdir(private_tmp))
    end

    # 5. run.sh safe_temp_dir & run_in_clean_tmp reject untrusted TMPDIR and clean up on error/SIGTERM (POSIX)
    if !Sys.iswindows() && Sys.which("bash") !== nothing
        run_sh = normpath(joinpath(@__DIR__, "..", "run.sh"))
        mktempdir() do td
            sym = joinpath(td, "sym")
            mkdir(joinpath(td, "real"))
            symlink(joinpath(td, "real"), sym)
            helper_script = joinpath(td, "run_helpers.sh")
            lines = readlines(run_sh)
            i_start = findfirst(l -> startswith(l, "_STRATA_TMP_BASE="), lines)
            i_end = findfirst(l -> startswith(l, "check_zero_alloc_headless()"), lines)
            @test i_start !== nothing && i_end !== nothing
            write(helper_script, join(lines[i_start:(i_end - 1)], "\n") * "\n")

            bash_test = """
            set -euo pipefail
            source "$helper_script"
            for bad in "" "rel" "/tmp/../tmp" "$(joinpath(td, "missing"))" "$sym" "$sym/" "-rf"; do
                got="\$(TMPDIR="\$bad" safe_temp_dir)"
                [[ "\$got" == "/tmp" ]] || { echo "BAD:\$bad->\$got"; exit 1; }
            done
            [[ "\$(TMPDIR="$td/" safe_temp_dir)" == "$td" ]] || exit 2
            marker="$td/created_dir.txt"
            set +e
            TMPDIR="$td" run_in_clean_tmp strata_sh_test bash -c 'echo "\$TMPDIR" > "'"\$marker"'"; exit 1'
            rc=\$?
            set -e
            [[ "\$rc" -eq 1 ]] || exit 3
            d="\$(cat "\$marker")"
            [[ -n "\$d" && ! -d "\$d" ]] || exit 4

            marker_sig="$td/created_sig.txt"
            TMPDIR="$td" run_in_clean_tmp strata_sh_sig bash -c 'echo "\$TMPDIR" > "'"\$marker_sig"'"; sleep 30' &
            bpid=\$!
            for _ in {1..50}; do [[ -s "\$marker_sig" ]] && break; sleep 0.05; done
            kill -TERM "\$bpid"
            wait "\$bpid" || true
            dsig="\$(cat "\$marker_sig")"
            [[ -n "\$dsig" && ! -d "\$dsig" ]] || exit 5
            """
            @test success(`bash -c $bash_test`)
        end
    end

    # 5b. run.sh check_dark_mode_setsid_cleanup must fail when setsid fails/is fake/misses/leaks (Issue #87)
    if Sys.islinux() && Sys.which("bash") !== nothing && Sys.which("setsid") !== nothing
        run_sh = normpath(joinpath(@__DIR__, "..", "run.sh"))
        mktempdir() do td
            lines = readlines(run_sh)
            i_start = findfirst(l -> startswith(l, "strata_stat_session_is_leader()"), lines)
            i_end = findfirst(l -> startswith(l, "cmd="), lines)
            @test i_start !== nothing && i_end !== nothing
            fn_script = joinpath(td, "setsid_check.sh")
            write(fn_script, join(lines[i_start:(i_end - 1)], "\n") * "\n")

            work = joinpath(td, "work")
            mkdir(work)
            mkdir(joinpath(work, "build"))
            mock_probe = joinpath(work, "build", "strata_dark_mode_probe")
            write(mock_probe, """
            #!/usr/bin/env bash
            set -euo pipefail
            gsettings >/dev/null 2>&1 &
            gpid=\$!
            for _ in \$(seq 1 30); do
                if ! kill -0 "\$gpid" 2>/dev/null; then
                    break
                fi
                if [[ -n "\${STRATA_TEST_GCPID_FILE:-}" && -s "\$STRATA_TEST_GCPID_FILE" ]]; then
                    if [[ -z "\${STRATA_TEST_GCALIVE_FILE:-}" || -s "\$STRATA_TEST_GCALIVE_FILE" ]]; then
                        break
                    fi
                fi
                sleep 0.005
            done
            kill -9 "\$gpid" 2>/dev/null || true
            wait "\$gpid" 2>/dev/null || true
            if [[ "\${STRATA_MOCK_LEAK_GC:-0}" != "1" && -n "\${STRATA_TEST_GCPID_FILE:-}" && -s "\$STRATA_TEST_GCPID_FILE" ]]; then
                gcpid="\$(cat "\$STRATA_TEST_GCPID_FILE" 2>/dev/null || true)"
                if [[ "\$gcpid" =~ ^[0-9]+\$ && "\$gcpid" -gt 1 ]]; then
                    kill -9 "\$gcpid" 2>/dev/null || true
                fi
            fi
            if [[ "\${STRATA_MOCK_DEAD_NO_ALIVE:-0}" == "1" ]]; then
                true &
                dpid=\$!
                wait "\$dpid" 2>/dev/null || true
                printf '%s\\n' "\$dpid" > "\$STRATA_TEST_GCPID_FILE"
                rm -f "\$STRATA_TEST_GCALIVE_FILE"
            elif [[ -n "\${STRATA_MOCK_OVERRIDE_PID:-}" ]]; then
                printf '%s\\n' "\$STRATA_MOCK_OVERRIDE_PID" > "\$STRATA_TEST_GCPID_FILE"
                printf 'alive\\n' > "\$STRATA_TEST_GCALIVE_FILE"
            fi
            printf '%s\\n' "\${STRATA_MOCK_STDOUT:-dark_mode=0}"
            if [[ "\${STRATA_MOCK_EXIT_CODE:-0}" != "0" ]]; then
                exit "\${STRATA_MOCK_EXIT_CODE}"
            fi
            """)
            chmod(mock_probe, 0o755)

            function pid_dead_or_zombie(pid::Int)::Bool
                if ccall(:kill, Cint, (Cint, Cint), Cint(pid), Cint(0)) != Cint(0)
                    return true
                end
                stat_path = "/proc/$pid/stat"
                isfile(stat_path) || return true
                try
                    s = read(stat_path, String)
                    m = match(r"\)\s+([A-Za-z])", s)
                    return m === nothing || m.captures[1] in ("Z", "X")
                catch
                    return true
                end
            end

            function wait_pid_dead_or_zombie(pid::Int; max_wait_s::Float64 = 2.0)::Bool
                t0 = time_ns()
                while (time_ns() - t0) / 1e9 < max_wait_s
                    pid_dead_or_zombie(pid) && return true
                    sleep(0.005)
                end
                return pid_dead_or_zombie(pid)
            end

            real_setsid_dir = dirname(Sys.which("setsid"))

            # 1) Broken setsid (exit 1) first in PATH -> must fail (Issue #87 repro)
            td1 = joinpath(td, "case1")
            mkdir(td1)
            write(joinpath(td1, "setsid"), "#!/bin/sh\nexit 1\n")
            chmod(joinpath(td1, "setsid"), 0o755)
            out1 = IOBuffer()
            rc1 = run(pipeline(ignorestatus(`bash -c "set -euo pipefail; source '$fn_script'; cd '$work'; PATH='$td1:'\"\$PATH\" TMPDIR='$td1' check_dark_mode_setsid_cleanup"`); stdout = out1, stderr = out1)).exitcode
            @test rc1 != 0
            @test occursin("ERROR: trimmed dark_mode probe failed setsid timeout cleanup", String(take!(out1)))

            # 2) No-op setsid (exit 0) first in PATH -> must fail
            td2 = joinpath(td, "case2")
            mkdir(td2)
            write(joinpath(td2, "setsid"), "#!/bin/sh\nexit 0\n")
            chmod(joinpath(td2, "setsid"), 0o755)
            out2 = IOBuffer()
            rc2 = run(pipeline(ignorestatus(`bash -c "set -euo pipefail; source '$fn_script'; cd '$work'; PATH='$td2:'\"\$PATH\" TMPDIR='$td2' check_dark_mode_setsid_cleanup"`); stdout = out2, stderr = out2)).exitcode
            @test rc2 != 0
            @test occursin("ERROR: trimmed dark_mode probe failed setsid timeout cleanup", String(take!(out2)))

            # 3) Fake setsid (exec "$@" without creating a new session) -> must fail
            td3 = joinpath(td, "case3")
            mkdir(td3)
            write(joinpath(td3, "setsid"), "#!/bin/sh\nexec \"\$@\"\n")
            chmod(joinpath(td3, "setsid"), 0o755)
            out3 = IOBuffer()
            rc3 = run(pipeline(ignorestatus(`bash -c "set -euo pipefail; source '$fn_script'; cd '$work'; PATH='$td3:'\"\$PATH\" TMPDIR='$td3' check_dark_mode_setsid_cleanup"`); stdout = out3, stderr = out3)).exitcode
            @test rc3 != 0
            @test occursin("ERROR: trimmed dark_mode probe failed setsid timeout cleanup", String(take!(out3)))
            # Session leadership is checked before the pidfile write (kills pidfile-before-check).
            @test !isfile(joinpath(td3, "setsid_gc.pid"))

            # 4) Missing setsid in PATH -> must fail with setsid required error
            td4 = joinpath(td, "case4")
            mkdir(td4)
            out4 = IOBuffer()
            rc4 = run(pipeline(ignorestatus(`bash -c "set -euo pipefail; source '$fn_script'; cd '$work'; PATH='' TMPDIR='$td4' check_dark_mode_setsid_cleanup"`); stdout = out4, stderr = out4)).exitcode
            @test rc4 != 0
            @test occursin("setsid is required on Linux", String(take!(out4)))

            # 5) Real setsid + probe that leaks grandchild -> must fail and fallback kill -9 cleans up
            td5 = joinpath(td, "case5")
            mkdir(td5)
            out5 = IOBuffer()
            rc5 = run(pipeline(ignorestatus(`bash -c "set -euo pipefail; source '$fn_script'; cd '$work'; STRATA_MOCK_LEAK_GC=1 PATH='$real_setsid_dir:/bin:/usr/bin' TMPDIR='$td5' check_dark_mode_setsid_cleanup"`); stdout = out5, stderr = out5)).exitcode
            s5 = String(take!(out5))
            @test rc5 != 0
            @test occursin("alive='alive'", s5)
            @test occursin("dead=0", s5)
            pid5 = parse(Int, strip(read(joinpath(td5, "setsid_gc.pid"), String)))
            @test pid5 > 1
            @test wait_pid_dead_or_zombie(pid5)

            # 6) Real setsid + probe that kills grandchild -> must pass
            td6 = joinpath(td, "case6")
            mkdir(td6)
            out6 = IOBuffer()
            rc6 = run(pipeline(ignorestatus(`bash -c "set -euo pipefail; source '$fn_script'; cd '$work'; PATH='$real_setsid_dir:/bin:/usr/bin' TMPDIR='$td6' check_dark_mode_setsid_cleanup"`); stdout = out6, stderr = out6)).exitcode
            s6 = String(take!(out6))
            @test rc6 == 0
            @test occursin("dark_mode_probe_setsid: out=dark_mode=0", s6)
            @test occursin("alive=alive dead=1", s6)
            pid6 = parse(Int, strip(read(joinpath(td6, "setsid_gc.pid"), String)))
            @test pid6 > 1
            @test wait_pid_dead_or_zombie(pid6)

            # 7) Dead numeric grandchild pid with no alive record -> must fail (kills M5)
            td7 = joinpath(td, "case7")
            mkdir(td7)
            out7 = IOBuffer()
            rc7 = run(pipeline(ignorestatus(`bash -c "set -euo pipefail; source '$fn_script'; cd '$work'; STRATA_MOCK_DEAD_NO_ALIVE=1 PATH='$real_setsid_dir:/bin:/usr/bin' TMPDIR='$td7' check_dark_mode_setsid_cleanup"`); stdout = out7, stderr = out7)).exitcode
            s7 = String(take!(out7))
            @test rc7 != 0
            @test occursin("ERROR: trimmed dark_mode probe failed setsid timeout cleanup", s7)
            @test occursin("alive='none'", s7)

            # 8) setpgid-only impostor (new pgrp, same sid) -> must fail (kills M2)
            if Sys.which("python3") !== nothing
                td8 = joinpath(td, "case8")
                mkdir(td8)
                write(joinpath(td8, "setsid"), "#!/bin/sh\nexec python3 -c 'import os, sys; os.setpgid(0, 0); os.execvp(sys.argv[1], sys.argv[1:])' \"\$@\"\n")
                chmod(joinpath(td8, "setsid"), 0o755)
                out8 = IOBuffer()
                rc8 = run(pipeline(ignorestatus(`bash -c "set -euo pipefail; source '$fn_script'; cd '$work'; PATH='$td8:'\"\$PATH\" TMPDIR='$td8' check_dark_mode_setsid_cleanup"`); stdout = out8, stderr = out8)).exitcode
                @test rc8 != 0
                @test occursin("ERROR: trimmed dark_mode probe failed setsid timeout cleanup", String(take!(out8)))
                @test !isfile(joinpath(td8, "setsid_gc.pid"))
            else
                @test_skip Sys.which("python3") !== nothing
            end

            # 9) Invalid grandchild pids must fail without calling kill.
            # 0, 1, 010, and a zero-prefixed live pid reject octal/leading-zero acceptance.
            # "1+1" and "12 " match ^[1-9][0-9]* and compare > 1, so they reject a loop regex that drops `$`.
            for (idx, bad_pid) in enumerate(("0", "1", "010", "0" * string(getpid()), "1+1", "12 ", "notapid"))
                td_bad = joinpath(td, "case9_$idx")
                mkdir(td_bad)
                kill_log = joinpath(td_bad, "kill.log")
                # Log only. Never forward to the real kill: a 7-digit pid is not padded by lpad(..., 7),
                # and an unanchored "12 " can still name a live process.
                kill_wrapper = "kill() { printf '%s\\n' \"\$*\" >> '$kill_log'; }; "
                out_bad = IOBuffer()
                rc_bad = run(pipeline(ignorestatus(`bash -c "set -euo pipefail; $kill_wrapper source '$fn_script'; cd '$work'; STRATA_MOCK_OVERRIDE_PID='$bad_pid' PATH='$real_setsid_dir:/bin:/usr/bin' TMPDIR='$td_bad' check_dark_mode_setsid_cleanup"`); stdout = out_bad, stderr = out_bad)).exitcode
                s_bad = String(take!(out_bad))
                @test rc_bad != 0
                @test occursin("ERROR: trimmed dark_mode probe failed setsid timeout cleanup", s_bad)
                @test occursin("dead=0", s_bad)
                kill_log_txt = isfile(kill_log) ? read(kill_log, String) : ""
                @test isempty(strip(kill_log_txt))
            end

            # 10) Probe stdout other than exactly dark_mode=0 must fail even when cleanup succeeded.
            td10 = joinpath(td, "case10")
            mkdir(td10)
            out10 = IOBuffer()
            rc10 = run(pipeline(ignorestatus(`bash -c "set -euo pipefail; source '$fn_script'; cd '$work'; STRATA_MOCK_STDOUT='dark_mode=1' PATH='$real_setsid_dir:/bin:/usr/bin' TMPDIR='$td10' check_dark_mode_setsid_cleanup"`); stdout = out10, stderr = out10)).exitcode
            s10 = String(take!(out10))
            @test rc10 != 0
            @test occursin("out='dark_mode=1'", s10)
            @test occursin("alive='alive'", s10)
            @test occursin("dead=1", s10)

            # 11) Kernel comm containing ") " is split after the last ") " (session leader still accepted).
            td11 = joinpath(td, "case11")
            mkdir(td11)
            out11 = IOBuffer()
            rc11 = run(pipeline(ignorestatus(`bash -c "set -euo pipefail; source '$fn_script'; cd '$work'; STRATA_TEST_PAREN_COMM=1 PATH='$real_setsid_dir:/bin:/usr/bin' TMPDIR='$td11' check_dark_mode_setsid_cleanup"`); stdout = out11, stderr = out11)).exitcode
            s11 = String(take!(out11))
            @test rc11 == 0
            @test occursin("dark_mode_probe_setsid: out=dark_mode=0", s11)
            @test occursin("alive=alive dead=1", s11)
            pid11 = parse(Int, strip(read(joinpath(td11, "setsid_gc.pid"), String)))
            @test pid11 > 1
            @test wait_pid_dead_or_zombie(pid11)

            # 12) Nonzero probe exit fails the check even when pid/alive/dead/stdout look clean.
            td12 = joinpath(td, "case12")
            mkdir(td12)
            out12 = IOBuffer()
            rc12 = run(pipeline(ignorestatus(`bash -c "set -euo pipefail; source '$fn_script'; cd '$work'; STRATA_MOCK_EXIT_CODE=1 PATH='$real_setsid_dir:/bin:/usr/bin' TMPDIR='$td12' check_dark_mode_setsid_cleanup"`); stdout = out12, stderr = out12)).exitcode
            s12 = String(take!(out12))
            @test rc12 != 0
            @test !occursin("dark_mode_probe_setsid:", s12)

            # 13) Mocked stat line: session > pid is not a leader. No spawned subject process.
            m08_script = joinpath(td, "m08_stat.sh")
            write(m08_script, """
            set -euo pipefail
            source "$fn_script"
            set +e
            strata_stat_session_is_leader '50 (sh) S 1 40 80 0 0' 50
            rc=\$?
            set -e
            if [[ "\$rc" -eq 0 ]]; then
                printf 'leader=1\\n'
            else
                printf 'leader=0\\n'
            fi
            """)
            out13 = IOBuffer()
            rc13 = run(pipeline(ignorestatus(`bash $m08_script`); stdout = out13, stderr = out13)).exitcode
            @test rc13 == 0
            @test strip(String(take!(out13))) == "leader=0"
        end
    else
        @info "run.sh setsid cleanup probe skipped: requires Linux with bash and setsid"
        @test_skip Sys.islinux() && Sys.which("bash") !== nothing && Sys.which("setsid") !== nothing
    end

    # 6. Derive all trim build scripts from run.sh and verify every juliac-invoking script routes through trim_build_helper.jl
    run_sh_src = read(normpath(joinpath(@__DIR__, "..", "run.sh")), String)
    derived_builds = sort!(unique([
        String(m.captures[1]) for m in eachmatch(r"scripts/(build_[a-z0-9_]+\.jl)", run_sh_src)
        if m.captures[1] != "build_sysimage.jl"
    ]))
    @test !isempty(derived_builds)
    scripts_dir = normpath(joinpath(@__DIR__, "..", "scripts"))
    for f in derived_builds
        p = joinpath(scripts_dir, f)
        @test isfile(p)
        src = read(p, String)
        @test occursin("trim_build_helper.jl", src)
        @test occursin("build_trimmed_exe", src) || occursin("run_in_clean_tmpdir", src)
    end
    for f in readdir(scripts_dir)
        endswith(f, ".jl") || continue
        f == "trim_build_helper.jl" && continue
        src = read(joinpath(scripts_dir, f), String)
        if occursin("juliac.jl", src)
            @test occursin("trim_build_helper.jl", src)
        end
    end

    probe_src = read(joinpath(@__DIR__, "trim_png_probe.jl"), String)
    @test !occursin("/tmp/probe_png_trim.png", probe_src)
    @test !occursin("strata_probe_png_trim.png", probe_src)
    @test !occursin("mktemp -d)", run_sh_src)
end

include(joinpath(@__DIR__, "..", "scripts", "StrataBuild.jl"))

function _probe_native_library(path)
    # Pkg.test restricts LOAD_PATH to the test environment, which omits Libdl.
    probe = "using Libdl; Libdl.dlopen(ARGS[1], Libdl.RTLD_NOW)"
    cmd = `$(Base.julia_cmd()) --startup-file=no -e $probe $path`
    return success(run(ignorestatus(addenv(cmd, "JULIA_LOAD_PATH" => "@stdlib"))))
end

@testset "Downstream JuliaC bundle" begin
    if Sys.islinux()
        withenv("JULIA_LOAD_PATH" => "@") do
            @test _probe_native_library("libjulia")
        end
    end
    mktempdir() do bundle
        root = dirname(@__DIR__)
        stage() = StrataBuild.bundle_native_dependencies!(bundle; project = root)
        @test_throws ArgumentError stage()
        @test isempty(readdir(bundle))
        mkdir(joinpath(bundle, "bin"))
        lib = mkdir(joinpath(bundle, "lib"))
        if Sys.isapple()
            files = stage()
            @test stage() == files
            for name in ("libSDL2-2.0.0.dylib", "libfreetype.6.dylib")
                @test name in files
                path = joinpath(lib, name)
                @test success(`codesign --verify $path`)
                @test _probe_native_library(path)
            end
        else
            @test_throws ArgumentError stage()
            @test isempty(readdir(lib))
        end
    end
end

@testset "macOS trimmed binary dylib bundling helpers" begin
    @test _TrimBuildHelperTest._macos_is_system_dylib("/System/Library/Frameworks/Cocoa.framework/Versions/A/Cocoa")
    @test _TrimBuildHelperTest._macos_is_system_dylib("/usr/lib/libSystem.B.dylib")
    @test !_TrimBuildHelperTest._macos_is_system_dylib("@rpath/libfreetype.6.dylib")
    @test !_TrimBuildHelperTest._macos_is_system_dylib("/opt/homebrew/lib/libfreetype.6.dylib")

    otool_sample = """
    /tmp/jll/libfreetype.6.dylib:
    \t@rpath/libfreetype.6.dylib (compatibility version 27.0.0, current version 27.2.0)
    \t@rpath/libpng16.16.dylib (compatibility version 57.0.0, current version 57.0.0)
    \t@rpath/libbz2.1.0.8.dylib (compatibility version 1.0.0, current version 1.0.8)
    \t/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation (compatibility version 150.0.0, current version 2202.0.0)
    \t/usr/lib/libSystem.B.dylib (compatibility version 1.0.0, current version 1345.0.0)
    \t/tmp/dir with spaces/libextra.dylib (compatibility version 1.0.0, current version 1.0.0)
    """
    @test _TrimBuildHelperTest._macos_parse_otool_deps(otool_sample) == [
        "@rpath/libfreetype.6.dylib",
        "@rpath/libpng16.16.dylib",
        "@rpath/libbz2.1.0.8.dylib",
        "/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation",
        "/usr/lib/libSystem.B.dylib",
        "/tmp/dir with spaces/libextra.dylib",
    ]

    otool_l_sample = """
    Load command 12
          cmd LC_LOAD_DYLIB
      cmdsize 56
         name @rpath/libjulia.1.12.dylib (offset 24)
    Load command 13
          cmd LC_RPATH
      cmdsize 40
         path @executable_path/lib (offset 12)
    Load command 14
          cmd LC_RPATH
      cmdsize 48
         path /opt/julia/lib/julia (offset 12)
    """
    @test _TrimBuildHelperTest._macos_parse_rpaths(otool_l_sample) == [
        "@executable_path/lib",
        "/opt/julia/lib/julia",
    ]

    mktempdir() do td
        art1 = joinpath(td, "art1")
        art2 = joinpath(td, "art2")
        src_dir = joinpath(td, "src")
        lib_dir = joinpath(td, "build_lib")
        mkpath(art1); mkpath(art2); mkpath(src_dir)

        ft_src = joinpath(art1, "libfreetype.6.dylib")
        png_src = joinpath(art2, "libpng16.16.dylib")
        z_src = joinpath(art2, "libz.1.dylib")
        bz_src = joinpath(art2, "libbz2.1.0.8.dylib")
        sdl_real = joinpath(art1, "libSDL2-2.0.0.dylib")
        sdl_link = joinpath(art1, "libSDL2.dylib")
        local_only = joinpath(src_dir, "liblocal.dylib")
        for f in (ft_src, png_src, z_src, bz_src, sdl_real, local_only)
            write(f, "FAKE_DYLIB_" * basename(f))
            chmod(f, 0o444)
        end
        symlink(sdl_real, sdl_link)

        @test _TrimBuildHelperTest._macos_resolve_dylib_source("@rpath/libpng16.16.dylib", src_dir, [art1, art2]) == png_src
        @test _TrimBuildHelperTest._macos_resolve_dylib_source("@rpath/liblocal.dylib", src_dir, [art1, art2]) == local_only
        @test _TrimBuildHelperTest._macos_resolve_dylib_source("@rpath/libmissing.dylib", src_dir, [art1, art2]) == ""

        fake_otool = Dict(
            ft_src => [
                "@rpath/libfreetype.6.dylib",
                "@rpath/libpng16.16.dylib",
                "@rpath/libbz2.1.0.8.dylib",
                "@rpath/libgcc_s.1.1.dylib",
                "/usr/lib/libSystem.B.dylib",
            ],
            png_src => [
                "@rpath/libpng16.16.dylib",
                "@rpath/libz.1.dylib",
            ],
            z_src => ["@rpath/libz.1.dylib"],
            bz_src => ["@rpath/libbz2.1.0.8.dylib"],
            sdl_link => [
                "@rpath/libSDL2-2.0.0.dylib",
                "/System/Library/Frameworks/Cocoa.framework/Versions/A/Cocoa",
            ],
        )
        patched = Dict{String, Tuple{String, Vector{Tuple{String, String}}}}()
        signed = String[]
        staged = _TrimBuildHelperTest._macos_stage_dylib_closure!(
            lib_dir,
            [("libfreetype.6.dylib", ft_src), ("libSDL2-2.0.0.dylib", sdl_link)],
            [art1, art2];
            otool_fn = p -> fake_otool[p],
            patch_fn = (dst, new_id, rewrites) -> (patched[basename(dst)] = (new_id, rewrites)),
            sign_fn = dst -> push!(signed, basename(dst)),
        )
        @test staged == ["libSDL2-2.0.0.dylib", "libbz2.1.0.8.dylib", "libfreetype.6.dylib", "libpng16.16.dylib", "libz.1.dylib"]
        @test sort!(signed) == staged
        # On Windows, NTFS/libuv chmod only toggles the read-only attribute (owner write 0o200);
        # the execute bit (0o100) is only synthesized for .exe/.bat/.cmd/.com, never .dylib.
        expected_mode = Sys.iswindows() ? 0o600 : 0o700
        for f in staged
            p = joinpath(lib_dir, f)
            @test isfile(p) && !islink(p)
            @test (filemode(p) & expected_mode) == expected_mode
        end
        @test patched["libfreetype.6.dylib"] == ("@rpath/libfreetype.6.dylib", [
            ("@rpath/libpng16.16.dylib", "@loader_path/libpng16.16.dylib"),
            ("@rpath/libbz2.1.0.8.dylib", "@loader_path/libbz2.1.0.8.dylib"),
        ])
        @test patched["libpng16.16.dylib"] == ("@rpath/libpng16.16.dylib", [
            ("@rpath/libz.1.dylib", "@loader_path/libz.1.dylib"),
        ])
        @test patched["libSDL2-2.0.0.dylib"] == ("@rpath/libSDL2-2.0.0.dylib", Tuple{String, String}[])

        # _macos_patch_exe_rpath! adds when absent and skips when present
        added = String[]
        exe_signed = Int[0]
        @test _TrimBuildHelperTest._macos_patch_exe_rpath!(
            "/tmp/fake_bin";
            otool_l_fn = _ -> "Load command 0\n  cmd LC_LOAD_DYLIB\n",
            add_rpath_fn = (p, rp) -> push!(added, "$p:$rp"),
            sign_fn = _ -> (exe_signed[1] += 1),
        )
        @test added == ["/tmp/fake_bin:@executable_path/lib"]
        @test exe_signed[1] == 1
        @test !_TrimBuildHelperTest._macos_patch_exe_rpath!(
            "/tmp/fake_bin";
            otool_l_fn = _ -> otool_l_sample,
            add_rpath_fn = (_, _) -> error("should not run"),
            sign_fn = _ -> error("should not sign"),
        )
    end

    # End-to-end JLL discovery runs cleanly inside an isolated private TMPDIR without leaking
    root_dir = normpath(joinpath(@__DIR__, ".."))
    mktempdir() do private_tmp
        ft_p, sdl_p, lib_dirs = withenv("TMPDIR" => private_tmp, "TEMP" => private_tmp, "TMP" => private_tmp) do
            _TrimBuildHelperTest._macos_discover_jll_dylibs(root_dir)
        end
        @test !isempty(ft_p) && isfile(ft_p)
        @test !isempty(sdl_p) && isfile(sdl_p)
        @test !isempty(lib_dirs)
        @test isempty(readdir(private_tmp))
    end
end

@testset "Issue #82: Windows platform_temp_dir validation & UNC paths" begin
    if Sys.iswindows()
        for good in ("C:\\Temp", "c:/temp", "\\\\server\\share", "\\\\server\\share\\tmp",
                     "//server/share/tmp", "\\\\?\\C:\\Temp", "\\\\?\\UNC\\server\\share\\tmp")
            @test Strata._platform_is_abs_path(good)
        end
        for bad in ("", "rel\\tmp", "C:", "C:foo", "\\root_rel", "\\\\", "\\\\server", "\\\\server\\",
                    "\\\\\\server\\share", "\\\\.\\pipe\\x", "\\\\?\\C:/Temp",
                    "\\\\?\\Volume{0000}\\tmp", "\\\\?\\C:\\a/b")
            @test !Strata._platform_is_abs_path(bad)
        end

        mktempdir() do td
            ok_dir = joinpath(td, "ok_temp")
            mkdir(ok_dir)
            ro_dir = joinpath(td, "ro_temp")
            mkdir(ro_dir)

            sr_ok = joinpath(td, "sr_ok")
            mkdir(sr_ok)
            sr_ok_temp = joinpath(sr_ok, "Temp")
            mkdir(sr_ok_temp)

            sr_no_temp = joinpath(td, "sr_no_temp")
            mkdir(sr_no_temp)

            sr_file_temp = joinpath(td, "sr_file_temp")
            mkdir(sr_file_temp)
            write(joinpath(sr_file_temp, "Temp"), "not a dir")

            sr_junc = joinpath(td, "sr_junc")
            mkdir(sr_junc)
            sr_junc_temp = joinpath(sr_junc, "Temp")
            @test success(`cmd /c mklink /J $sr_junc_temp $ok_dir`)

            junc_temp = joinpath(td, "junc_temp")
            @test success(`cmd /c mklink /J $junc_temp $ok_dir`)

            sr_ro = joinpath(td, "sr_ro")
            mkdir(sr_ro)
            sr_ro_temp = joinpath(sr_ro, "Temp")
            mkdir(sr_ro_temp)

            @test success(`icacls $ro_dir /deny "*S-1-1-0:(W)"`)
            @test success(`icacls $sr_ro_temp /deny "*S-1-1-0:(W)"`)
            try
                # 1. Valid SystemRoot\Temp fallback when TEMP/TMP are missing or invalid
                withenv("TEMP" => nothing, "TMP" => nothing, "SystemRoot" => sr_ok) do
                    @test platform_temp_dir() == sr_ok_temp
                end
                @test isempty(readdir(sr_ok_temp))

                # 2. Invalid SystemRoot values or missing/non-dir/junction/read-only Temp must throw
                for bad_sr in ("", "Windows", joinpath(td, ".."), joinpath(td, "missing"),
                               sr_no_temp, sr_file_temp, sr_junc, sr_ro)
                    withenv("TEMP" => nothing, "TMP" => nothing, "SystemRoot" => bad_sr) do
                        @test_throws ErrorException platform_temp_dir()
                    end
                end

                # 3. Read-only TEMP is rejected and falls through to valid TMP or throws if no valid fallback
                withenv("TEMP" => ro_dir, "TMP" => ok_dir, "SystemRoot" => sr_no_temp) do
                    @test platform_temp_dir() == ok_dir
                end
                withenv("TEMP" => ro_dir, "TMP" => nothing, "SystemRoot" => sr_no_temp) do
                    @test_throws ErrorException platform_temp_dir()
                end
                @test isempty(readdir(ok_dir))

                # 4. Junction TEMP is rejected
                withenv("TEMP" => junc_temp, "TMP" => ok_dir, "SystemRoot" => sr_no_temp) do
                    @test platform_temp_dir() == ok_dir
                end

                # 5. Extended-length \\?\ and UNC \\localhost\C$\... TEMP paths are accepted
                ext_ok = "\\\\?\\" * ok_dir
                withenv("TEMP" => ext_ok, "TMP" => nothing, "SystemRoot" => sr_no_temp) do
                    @test platform_temp_dir() == ext_ok
                end
                @test isempty(readdir(ok_dir))

                if length(ok_dir) >= 3 && uppercase(ok_dir[1:3]) == "C:\\"
                    unc_ok = "\\\\localhost\\C\$" * ok_dir[3:end]
                    @test isdir(unc_ok)
                    withenv("TEMP" => unc_ok, "TMP" => nothing, "SystemRoot" => sr_no_temp) do
                        @test platform_temp_dir() == unc_ok
                    end
                    @test isempty(readdir(ok_dir))
                end
            finally
                run(pipeline(`icacls $ro_dir /remove:d "*S-1-1-0"`; stdout = devnull, stderr = devnull))
                run(pipeline(`icacls $sr_ro_temp /remove:d "*S-1-1-0"`; stdout = devnull, stderr = devnull))
            end
            @test isempty(readdir(ro_dir))
            @test isempty(readdir(sr_ro_temp))
        end
    else
        # Non-Windows: backslash-prefixed and Windows paths must NOT be treated as absolute
        @test Strata._platform_is_abs_path("/tmp")
        @test !Strata._platform_is_abs_path("\\foo")
        @test !Strata._platform_is_abs_path("\\\\server\\share")
        @test !Strata._platform_is_abs_path("C:\\Temp")
        # Explicit visibility on non-Windows that Windows-only SystemRoot\Temp, ACL, junction, and UNC runtime checks did not run
        @test_skip Sys.iswindows()
    end
end
