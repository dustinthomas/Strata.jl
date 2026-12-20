# [Meridian • Solar production](@id demo_meridian)

How well did the forecast predict peak power? Compare a week of simulated five-minute readings across three solar sites. The solid line shows production and the dashed line shows the forecast.

```@raw html
<a class="sg-gallery-cta" href="../../assets/demos/meridian/index.html" target="_blank" rel="noopener">Open Meridian in a new tab &rarr;</a>
<div class="sg-wasm-frame-wrap" style="height: 80vh; min-height: 560px; max-height: 940px;">
  <iframe class="sg-wasm-frame" src="../../assets/demos/meridian/index.html" title="Meridian interactive solar dashboard" loading="lazy"></iframe>
</div>
```

## Try the dashboard

1. Choose **Mesa East** under **Sites**, then select **Thu 11 Jun**. On a narrow screen, scroll below the chart to find the sites and use **11** in the date row.
2. Move over the chart to read the power in kW at a specific time. Toggle **Forecast** to isolate actual production. The daily energy total above the chart is in kWh.
3. Select a different density or use the sun and moon button to change themes. Resize the standalone window to see the cards reflow.

The browser runs the Julia dashboard using WebAssembly garbage collection and WebGL 2. If your browser lacks either feature, [watch the recording and read the source](../../gallery/meridian.md). To run the desktop app from a checkout, use `./run.sh meridian`.

## Inspect a site on desktop

Open the [Meridian site inspection form](@ref meridian_inspection) to record
observations for the same three sites. Try validation on a short window and
press **F9** to see the native performance panel.
