# [Meridian • Solar site inspection](@id meridian_inspection)

Start with the [solar production dashboard](@ref demo_meridian) in your browser.
Select **Mesa East** and compare the solid production curve with the dashed
forecast. Where do they diverge? Use the desktop inspection form to record
what you noticed.

The two examples share a theme and three simulated sites. They run independently.
The form starts on Mesa East and keeps edits in memory until you reset or close it.

## Run the desktop form

From the root of a Strata checkout with Julia 1.12 or later, run

```sh
julia --project=. -e 'using Pkg; Pkg.instantiate()'
julia --project=. examples/meridian_inspection.jl
```

![Meridian inspection form showing the required inspector and field notes messages](../../assets/manual/meridian_inspection.png)

## Try the validation

1. Leave both text fields blank and select **Check form**. Focus moves to **Inspector**. Type a name.
2. Choose a site and an inspection result. Adjust the two handles on **Output range** to set the low and high percentages.
3. Select **Check form** again. The form brings **Field notes** into view. Enter an observation. Press **Enter** to add another line.
4. Check for **All fields complete**. Use the moon button to compare themes or **Reset sample** to clear your entries.

Press **F9** in either native Meridian window to toggle frame rate, resident
memory and peak Julia allocations. The panel measures the time between frames,
including idle waits. Move the pointer over a control to see how the rate changes.
To open the desktop dashboard, run `./run.sh meridian`.

[Read the inspection source](https://github.com/dustinthomas/Strata.jl/blob/master/examples/meridian_inspection.jl)
to see how the form keeps the submit button outside the scrolling fields and
calls `focus_first_invalid!` only on submission.
