using Test
using Strata

if !@isdefined(GoldenDiffStats)
    include("golden_harness.jl")
end

if !@isdefined(assert_zero_dynamic_dispatch)
    function _gh_is_builtin_or_intrinsic(callee)
        callee isa Core.Builtin && return true
        callee isa Core.IntrinsicFunction && return true
        if callee isa GlobalRef && isdefined(callee.mod, callee.name)
            val = getfield(callee.mod, callee.name)
            return val isa Core.Builtin || val isa Core.IntrinsicFunction
        end
        return false
    end

    function assert_zero_dynamic_dispatch(f, argtypes)
        cts = code_typed(f, argtypes; optimize = true)
        @test length(cts) == 1
        ir, rettype = cts[1]
        @test isconcretetype(rettype) || rettype === Nothing
        dynamic_calls = Any[]
        for stmt in ir.code
            if stmt isa Expr && stmt.head === :call
                callee = stmt.args[1]
                if !_gh_is_builtin_or_intrinsic(callee)
                    push!(dynamic_calls, stmt)
                end
            end
        end
        @test isempty(dynamic_calls)
    end
end

_px(r, g, b, a = 255) = rgba(r, g, b, a).argb

function _gh_lcg_pixels(n::Int, seed::UInt64 = UInt64(0x9e3779b97f4a7c15))::Vector{UInt32}
    px = Vector{UInt32}(undef, n)
    s = seed
    @inbounds for i in 1:n
        s = s * UInt64(6364136223846793005) + UInt64(1442695040888963407)
        px[i] = UInt32((s >> 32) & 0xffffffff) | UInt32(0xff000000)
    end
    return px
end

@testset "Golden Harness (F3a)" begin
    @testset "GoldenDiffStats isbits" begin
        @test isbitstype(GoldenDiffStats)
    end

    @testset "GH-M1: compare_pixels checks R, G, B, A channels independently" begin
        w, h = 4, 3
        base = fill(_px(100, 120, 140, 200), w * h)
        ok0, st0 = compare_pixels(base, base, w, h, w, h)
        @test ok0
        @test !st0.size_mismatch
        @test st0.diff_pixels == 0
        @test st0.max_channel_diff == 0
        @test st0.first_x == 0
        @test st0.first_y == 0

        # Differ at (x=3, y=2) -> linear index (2-1)*4 + 3 = 7
        idx = 7
        deltas = (
            (:R, _px(101, 120, 140, 200)),
            (:G, _px(100, 121, 140, 200)),
            (:B, _px(100, 120, 141, 200)),
            (:A, _px(100, 120, 140, 201)),
        )
        for (_, mod_px) in deltas
            act = copy(base)
            act[idx] = mod_px
            ok, st = compare_pixels(act, base, w, h, w, h)
            @test !ok
            @test !st.size_mismatch
            @test st.diff_pixels == 1
            @test st.max_channel_diff == 1
            @test st.first_x == 3
            @test st.first_y == 2
            @test st.expected_argb == base[idx]
            @test st.actual_argb == mod_px
        end
    end

    @testset "GH-M2: channel_tol boundary (== passes, +1 fails)" begin
        w, h = 4, 4
        exp_px = fill(_px(50, 60, 70, 255), w * h)
        act_eq = copy(exp_px)
        act_eq[5] = _px(53, 60, 70, 255)
        ok_eq, st_eq = compare_pixels(act_eq, exp_px, w, h, w, h; channel_tol = 3)
        @test ok_eq
        @test st_eq.diff_pixels == 0
        @test st_eq.max_channel_diff == 3

        act_gt = copy(exp_px)
        act_gt[5] = _px(54, 60, 70, 255)
        ok_gt, st_gt = compare_pixels(act_gt, exp_px, w, h, w, h; channel_tol = 3)
        @test !ok_gt
        @test st_gt.diff_pixels == 1
        @test st_gt.max_channel_diff == 4
    end

    @testset "GH-M3: max_diff_frac exact threshold (1/100)" begin
        w, h = 10, 10
        exp_px = fill(_px(10, 20, 30, 255), w * h)
        act_px = copy(exp_px)
        act_px[42] = _px(11, 20, 30, 255)

        ok_pass, st_pass = compare_pixels(act_px, exp_px, w, h, w, h; max_diff_frac = 0.01)
        @test ok_pass
        @test st_pass.diff_pixels == 1
        @test st_pass.total_pixels == 100

        ok_fail, st_fail = compare_pixels(act_px, exp_px, w, h, w, h; max_diff_frac = 0.009)
        @test !ok_fail
        @test st_fail.diff_pixels == 1
    end

    @testset "GH-M4: size_mismatch rejected without BoundsError" begin
        a = fill(_px(1, 2, 3, 255), 6)
        b = fill(_px(1, 2, 3, 255), 6)
        ok, st = compare_pixels(a, b, 3, 2, 2, 3)
        @test !ok
        @test st.size_mismatch
        @test st.width == 3 && st.height == 2 && st.total_pixels == 6

        ok_short, st_short = compare_pixels(UInt32[0xff000000], b, 2, 3, 2, 3)
        @test !ok_short
        @test st_short.size_mismatch

        # Zero, negative, Int32-overflow, and Int64-wraparound dimensions
        ok_zero, st_zero = compare_pixels(UInt32[], UInt32[], 0, 0, 0, 0)
        @test !ok_zero && st_zero.size_mismatch

        ok_neg1, st_neg1 = compare_pixels(a, b, -1, 4, -1, 4)
        @test !ok_neg1 && st_neg1.size_mismatch

        ok_neg2, st_neg2 = compare_pixels(a, b, 4, -1, 4, -1)
        @test !ok_neg2 && st_neg2.size_mismatch

        big_dim = Int64(typemax(Int32)) + 1
        ok_big, st_big = compare_pixels(UInt32[0], UInt32[0], big_dim, 1, 1, 1)
        @test !ok_big && st_big.size_mismatch && st_big.width == typemax(Int32) && st_big.total_pixels == 0

        # 274_177 * 67_280_421_310_721 == 1 (mod 2^64)
        w_wrap = Int64(274_177)
        h_wrap = Int64(67_280_421_310_721)
        ok_wrap, st_wrap = compare_pixels(UInt32[0], UInt32[0], w_wrap, h_wrap, w_wrap, h_wrap)
        @test !ok_wrap && st_wrap.size_mismatch
        @test_throws ErrorException build_diff_image(UInt32[0], UInt32[0], w_wrap, h_wrap)
        @test_throws ErrorException build_diff_image(UInt32[], UInt32[], 0, 0)
        @test !write_compact_png(joinpath(tempdir(), "wrap_unused.png"), UInt32[0], w_wrap, h_wrap)
        @test !write_compact_png(joinpath(tempdir(), "zero_unused.png"), UInt32[], 0, 0)
        @test !write_compact_png(joinpath(tempdir(), "big_unused.png"), UInt32[0], big_dim, 1)

        # Out-of-range channel_tol must not throw InexactError
        ok_tol, _ = compare_pixels(a, b, 3, 2, 3, 2; channel_tol = typemax(UInt64))
        @test ok_tol
    end

    @testset "compare_pixels zero-alloc & zero-dynamic-dispatch" begin
        a = fill(_px(12, 34, 56, 255), 32 * 32)
        b = copy(a)
        c = copy(a)
        c[17] = _px(13, 34, 56, 255)
        compare_pixels(a, b, 32, 32, 32, 32) # warmup
        compare_pixels(a, c, 32, 32, 32, 32; channel_tol = 1, max_diff_frac = 0.01) # warmup
        @test (@allocated compare_pixels(a, b, 32, 32, 32, 32)) == 0
        @test (@allocated compare_pixels(a, c, 32, 32, 32, 32)) == 0
        @test (@allocated compare_pixels(a, c, 32, 32, 32, 32; channel_tol = 1, max_diff_frac = 0.01)) == 0
        assert_zero_dynamic_dispatch(
            compare_pixels,
            Tuple{Vector{UInt32}, Vector{UInt32}, Int, Int, Int, Int},
        )
    end

    @testset "GH-M5: build_diff_image dims matches and highlights diffs" begin
        w, h = 4, 2
        exp_px = fill(_px(200, 100, 40, 255), w * h)
        act_px = copy(exp_px)
        act_px[3] = _px(210, 100, 40, 255) # diff = 10

        diff = build_diff_image(act_px, exp_px, w, h)
        @test length(diff) == w * h

        # Matching pixel: exact 25% BT.601 grayscale ((77*200 + 150*100 + 29*40) >> 8) >> 2 == 30
        m = diff[1]
        mr = Int((m >> 16) & 0xff)
        mg = Int((m >> 8) & 0xff)
        mb = Int(m & 0xff)
        ma = Int((m >> 24) & 0xff)
        @test mr == 30 && mg == 30 && mb == 30
        @test ma == 255

        # Differing pixel: bright magenta/red (R=255, G=0, B=clamp(64+4*10, 64, 255)=104, A=255)
        d = diff[3]
        @test ((d >> 16) & 0xff) == 0xff
        @test ((d >> 8) & 0xff) == 0x00
        @test (d & 0xff) == 104
        @test ((d >> 24) & 0xff) == 0xff

        # With channel_tol = 10, pixel 3 is treated as matching
        diff_tol = build_diff_image(act_px, exp_px, w, h; channel_tol = 10)
        @test diff_tol[3] == diff_tol[1]
    end

    @testset "GH-M6: write_compact_png round-trips via Strata.load_png" begin
        mktempdir() do dir
            # 1. Solid buffer (tests RLE >= 258 bytes and compression ratio)
            sw, sh = 120, 80
            solid = fill(_px(30, 41, 59, 255), sw * sh)
            solid_path = joinpath(dir, "solid.png")
            @test write_compact_png(solid_path, solid, sw, sh)
            tex_solid = Strata.load_png(solid_path)
            @test tex_solid.width == sw
            @test tex_solid.height == sh
            @test tex_solid.pixels == solid
            @test filesize(solid_path) < (sw * sh * 4) ÷ 10

            # 2. Checkerboard
            cw, ch = 64, 48
            checker = [((x + y) & 1) == 0 ? _px(240, 240, 240, 255) : _px(20, 30, 40, 255)
                       for y in 1:ch for x in 1:cw]
            checker_path = joinpath(dir, "checker.png")
            @test write_compact_png(checker_path, checker, cw, ch)
            tex_checker = Strata.load_png(checker_path)
            @test tex_checker.pixels == checker

            # 3. Gradient
            gw, gh = 64, 64
            grad = [_px(UInt8((x * 4 - 1) & 0xff), UInt8((y * 4 - 1) & 0xff), UInt8((x + y) & 0xff), UInt8(200))
                    for y in 1:gh for x in 1:gw]
            grad_path = joinpath(dir, "grad.png")
            @test write_compact_png(grad_path, grad, gw, gh)
            tex_grad = Strata.load_png(grad_path)
            @test tex_grad.pixels == grad

            # 4. Random noise (small + 400x240 multi-block > 65535 B stored-block fallback)
            rw, rh = 47, 37
            noise = _gh_lcg_pixels(rw * rh)
            noise_path = joinpath(dir, "noise.png")
            @test write_compact_png(noise_path, noise, rw, rh)
            tex_noise = Strata.load_png(noise_path)
            @test tex_noise.pixels == noise

            nw, nh = 400, 240
            noise_big = _gh_lcg_pixels(nw * nh)
            noise_big_path = joinpath(dir, "noise_400x240.png")
            @test write_compact_png(noise_big_path, noise_big, nw, nh)
            tex_big = Strata.load_png(noise_big_path)
            @test tex_big.width == nw
            @test tex_big.height == nh
            @test tex_big.pixels == noise_big

            # 5. 1x1 edge case
            one = UInt32[_px(123, 45, 67, 89)]
            one_path = joinpath(dir, "one.png")
            @test write_compact_png(one_path, one, 1, 1)
            tex_one = Strata.load_png(one_path)
            @test tex_one.pixels == one
        end
    end

    @testset "GH-M7: check_golden_png artifacts & --update-golden workflow" begin
        @test endswith(normpath(default_golden_artifact_dir()), joinpath("build", "golden_diffs"))
        @test !should_update_goldens(; args = String[], env = Dict{String, String}())
        @test should_update_goldens(; args = String["--update-golden"], env = Dict{String, String}())
        @test should_update_goldens(; args = String[], env = Dict("STRATA_UPDATE_GOLDENS" => "1"))

        mktempdir() do dir
            w, h = 16, 12
            expected = fill(_px(20, 30, 40, 255), w * h)
            golden_path = joinpath(dir, "golden", "widget.png")
            art_dir = joinpath(dir, "diffs")

            # Missing baseline writes .actual.png and returns false
            ok_miss, st_miss = check_golden_png("widget", expected, w, h, golden_path; artifact_dir = art_dir, update = false)
            @test !ok_miss
            @test st_miss.size_mismatch
            @test isfile(joinpath(art_dir, "widget.actual.png"))
            @test !isfile(golden_path)

            # Update failure (e.g. empty buffer / invalid dims) must return false and not claim success
            bad_gp = joinpath(dir, "golden", "bad_update.png")
            ok_bad_upd, st_bad_upd = check_golden_png("bad", UInt32[], 10, 10, bad_gp; artifact_dir = art_dir, update = true)
            @test !ok_bad_upd
            @test st_bad_upd.size_mismatch
            @test !isfile(bad_gp)

            # Update writes baseline
            ok_upd, _ = check_golden_png("widget", expected, w, h, golden_path; artifact_dir = art_dir, update = true)
            @test ok_upd
            @test isfile(golden_path)
            baseline_bytes = read(golden_path)

            # Matching normal run passes without writing diff
            rm(art_dir; recursive = true, force = true)
            ok_match, st_match = check_golden_png("widget", expected, w, h, golden_path; artifact_dir = art_dir, update = false)
            @test ok_match
            @test st_match.diff_pixels == 0
            @test !isfile(joinpath(art_dir, "widget.actual.png"))
            @test !isfile(joinpath(art_dir, "widget.diff.png"))

            # Mismatch writes .actual.png + .diff.png and leaves baseline byte-identical
            actual = copy(expected)
            actual[10] = _px(255, 0, 0, 255)
            ok_bad, st_bad = check_golden_png("widget", actual, w, h, golden_path; artifact_dir = art_dir, update = false)
            @test !ok_bad
            @test st_bad.diff_pixels == 1
            @test read(golden_path) == baseline_bytes
            act_art = joinpath(art_dir, "widget.actual.png")
            diff_art = joinpath(art_dir, "widget.diff.png")
            @test isfile(act_art)
            @test isfile(diff_art)
            @test Strata.load_png(act_art).pixels == actual
            @test Strata.load_png(diff_art).pixels == build_diff_image(actual, expected, w, h)

            # Existing baseline with different dimensions (size_mismatch) cleans stale .diff.png
            wrong_w, wrong_h = 8, 6
            wrong_actual = fill(_px(1, 2, 3, 255), wrong_w * wrong_h)
            ok_sz, st_sz = check_golden_png("widget", wrong_actual, wrong_w, wrong_h, golden_path; artifact_dir = art_dir, update = false)
            @test !ok_sz
            @test st_sz.size_mismatch
            @test st_sz.total_pixels == wrong_w * wrong_h
            @test isfile(act_art)
            @test !isfile(diff_art)
            @test Strata.load_png(act_art).pixels == wrong_actual

            # Passing check cleans stale .actual.png (and .diff.png if present)
            write(diff_art, UInt8[0x00])
            ok_clean, _ = check_golden_png("widget", expected, w, h, golden_path; artifact_dir = art_dir, update = false)
            @test ok_clean
            @test !isfile(act_art)
            @test !isfile(diff_art)

            # Successful update also cleans stale artifacts
            write(act_art, UInt8[0x00])
            write(diff_art, UInt8[0x00])
            ok_upd2, _ = check_golden_png("widget", expected, w, h, golden_path; artifact_dir = art_dir, update = true)
            @test ok_upd2
            @test !isfile(act_art)
            @test !isfile(diff_art)

            # Missing baseline cleans any stale .diff.png while writing .actual.png
            rm(golden_path; force = true)
            write(diff_art, UInt8[0x00])
            ok_miss2, st_miss2 = check_golden_png("widget", expected, w, h, golden_path; artifact_dir = art_dir, update = false)
            @test !ok_miss2
            @test st_miss2.size_mismatch
            @test isfile(act_art)
            @test !isfile(diff_art)
        end
    end

    @testset "OS-specific widget golden baseline fallback" begin
        @test !should_write_os_golden_baseline(; args = String[], env = Dict{String, String}())
        @test should_write_os_golden_baseline(; args = String["--update-os-golden"], env = Dict{String, String}())
        @test should_write_os_golden_baseline(; args = String[], env = Dict("STRATA_GOLDEN_OS_BASELINE" => "1"))

        mktempdir() do dir
            def_path = joinpath(dir, "btn.png")
            win_path = joinpath(dir, "windows", "btn.png")

            # Linux always uses default path in both compare and update modes
            @test resolve_widget_golden_path(dir, "btn"; is_windows = false, update = false, os_baseline = false) == def_path
            @test resolve_widget_golden_path(dir, "btn"; is_windows = false, update = true, os_baseline = true) == def_path

            # Windows compare mode: falls back to default when windows/btn.png is absent
            @test resolve_widget_golden_path(dir, "btn"; is_windows = true, update = false, os_baseline = false) == def_path

            # Windows update mode: writes default unless os_baseline is explicitly requested
            @test resolve_widget_golden_path(dir, "btn"; is_windows = true, update = true, os_baseline = false) == def_path
            @test resolve_widget_golden_path(dir, "btn"; is_windows = true, update = true, os_baseline = true) == win_path

            # Once windows/btn.png exists, Windows compare mode selects it
            mkpath(dirname(win_path))
            write(win_path, UInt8[0x01])
            @test resolve_widget_golden_path(dir, "btn"; is_windows = true, update = false, os_baseline = false) == win_path
            @test resolve_widget_golden_path(dir, "btn"; is_windows = false, update = false, os_baseline = false) == def_path
        end
    end
end
