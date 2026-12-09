import fs from "node:fs/promises";
import { dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { Canvas } from "skia-canvas";

const root = dirname(fileURLToPath(import.meta.url));
const csvPath = `${root}/results/verilator_5.018/n_sweep_v3/decode256_n_sweep_M1_K256_35rows.csv`;
const figureDir = `${root}/publication_figures`;
const reportPath = `${root}/N_SWEEP_RESULTS_ANALYSIS.md`;

const shapes = ["1x256", "2x128", "4x64", "8x32", "16x16"];
const nValues = [16, 32, 64, 128, 256, 512, 1024];
const colors = ["#1f77b4", "#ff7f0e", "#2ca02c", "#d62728", "#9467bd"];
const markers = ["circle", "square", "triangle", "diamond", "cross"];

const csvText = (await fs.readFile(csvPath, "utf8")).trim();
const lines = csvText.split(/\r?\n/);
const headers = lines[0].split(",");
const records = lines.slice(1).map((line) => {
  const values = line.split(",");
  return Object.fromEntries(headers.map((header, index) => [
    header,
    header === "shape" ? values[index] : Number(values[index]),
  ]));
});

if (records.length !== 35) throw new Error(`Expected 35 records, got ${records.length}`);
for (const record of records) {
  if (!Number.isFinite(record.cycles) || record.cycles <= 0) throw new Error(`Invalid cycles: ${JSON.stringify(record)}`);
  if (!Number.isFinite(record.mac_per_cycle) || !Number.isFinite(record.end_to_end_utilization)) {
    throw new Error(`Invalid finite metric: ${JSON.stringify(record)}`);
  }
}

const byShapeN = new Map(records.map((record) => [`${record.shape}:${record.N}`, record]));
const baselineCycles = new Map(nValues.map((n) => [n, byShapeN.get(`16x16:${n}`).cycles]));
for (const record of records) record.speedup_vs_16x16 = baselineCycles.get(record.N) / record.cycles;

const metrics = [
  {
    key: "cycles",
    stem: "fig01_cycles_vs_n",
    title: "Decode latency vs N",
    yLabel: "Cycles",
    yMax: 18000,
    yTicks: [0, 4000, 8000, 12000, 16000],
    format: (v) => Math.round(v).toLocaleString("en-US"),
    note: "Lower is better",
  },
  {
    key: "mac_per_cycle",
    stem: "fig02_mac_per_cycle_vs_n",
    title: "Effective MAC throughput vs N",
    yLabel: "MAC/cycle",
    yMax: 220,
    yTicks: [0, 50, 100, 150, 200],
    format: (v) => v.toFixed(0),
    note: "Higher is better",
  },
  {
    key: "end_to_end_utilization",
    stem: "fig03_utilization_vs_n",
    title: "End-to-end PE utilization vs N",
    yLabel: "Utilization",
    yMax: 0.85,
    yTicks: [0, 0.2, 0.4, 0.6, 0.8],
    format: (v) => `${Math.round(v * 100)}%`,
    note: "Useful MACs / (cycles x 256 PEs)",
  },
  {
    key: "avg_input_fp16_per_cycle",
    stem: "fig04_input_demand_vs_n",
    title: "Unconstrained input demand vs N",
    yLabel: "FP16 words/cycle",
    yMax: 220,
    yTicks: [0, 50, 100, 150, 200],
    format: (v) => v.toFixed(0),
    note: "Demand without a WDATA bandwidth limiter",
  },
  {
    key: "speedup_vs_16x16",
    stem: "fig05_speedup_vs_16x16",
    title: "Speedup relative to 16x16",
    yLabel: "Speedup",
    yMax: 14,
    yTicks: [0, 2, 4, 6, 8, 10, 12, 14],
    format: (v) => `${v.toFixed(0)}x`,
    note: "16x16 baseline = 1.0x",
  },
];

function drawMarker(ctx, x, y, marker, color, size = 7) {
  ctx.save();
  ctx.fillStyle = color;
  ctx.strokeStyle = color;
  ctx.lineWidth = 2;
  ctx.beginPath();
  if (marker === "circle") ctx.arc(x, y, size, 0, Math.PI * 2);
  else if (marker === "square") ctx.rect(x - size, y - size, size * 2, size * 2);
  else if (marker === "triangle") {
    ctx.moveTo(x, y - size - 1); ctx.lineTo(x + size + 1, y + size); ctx.lineTo(x - size - 1, y + size); ctx.closePath();
  } else if (marker === "diamond") {
    ctx.moveTo(x, y - size - 1); ctx.lineTo(x + size + 1, y); ctx.lineTo(x, y + size + 1); ctx.lineTo(x - size - 1, y); ctx.closePath();
  } else {
    ctx.moveTo(x - size, y - size); ctx.lineTo(x + size, y + size);
    ctx.moveTo(x + size, y - size); ctx.lineTo(x - size, y + size);
    ctx.stroke(); ctx.restore(); return;
  }
  ctx.fill();
  ctx.restore();
}

function drawPlot(ctx, rect, metric, options = {}) {
  const { x, y, width, height } = rect;
  const compact = options.compact ?? false;
  const margin = compact
    ? { left: 95, right: 34, top: 100, bottom: 82 }
    : { left: 130, right: 55, top: 135, bottom: 115 };
  const px = x + margin.left;
  const py = y + margin.top;
  const pw = width - margin.left - margin.right;
  const ph = height - margin.top - margin.bottom;

  ctx.save();
  ctx.fillStyle = "#ffffff";
  ctx.fillRect(x, y, width, height);

  ctx.fillStyle = "#172b4d";
  ctx.font = compact ? "bold 26px Arial" : "bold 38px Arial";
  ctx.textAlign = "left";
  ctx.fillText(metric.title, x + margin.left, y + (compact ? 38 : 50));
  ctx.fillStyle = "#5b6573";
  ctx.font = compact ? "17px Arial" : "22px Arial";
  ctx.fillText("M=1, K=256, fixed 256 PEs", x + margin.left, y + (compact ? 65 : 82));
  ctx.textAlign = "right";
  ctx.fillText(metric.note, x + width - margin.right, y + (compact ? 65 : 82));

  ctx.strokeStyle = "#d9dee7";
  ctx.lineWidth = 1;
  ctx.setLineDash([5, 5]);
  ctx.fillStyle = "#4d5663";
  ctx.font = compact ? "16px Arial" : "21px Arial";
  ctx.textAlign = "right";
  ctx.textBaseline = "middle";
  for (const tick of metric.yTicks) {
    const yy = py + ph - (tick / metric.yMax) * ph;
    ctx.beginPath(); ctx.moveTo(px, yy); ctx.lineTo(px + pw, yy); ctx.stroke();
    ctx.fillText(metric.format(tick), px - 13, yy);
  }
  ctx.setLineDash([]);

  ctx.strokeStyle = "#59636f";
  ctx.lineWidth = 1.5;
  ctx.beginPath(); ctx.moveTo(px, py); ctx.lineTo(px, py + ph); ctx.lineTo(px + pw, py + ph); ctx.stroke();

  const xAt = (index) => px + (index / (nValues.length - 1)) * pw;
  const yAt = (value) => py + ph - (value / metric.yMax) * ph;
  ctx.fillStyle = "#4d5663";
  ctx.font = compact ? "16px Arial" : "21px Arial";
  ctx.textAlign = "center";
  ctx.textBaseline = "top";
  for (let i = 0; i < nValues.length; i++) {
    ctx.fillText(String(nValues[i]), xAt(i), py + ph + 13);
  }

  ctx.fillStyle = "#303844";
  ctx.font = compact ? "18px Arial" : "24px Arial";
  ctx.fillText("N (log2-spaced samples)", px + pw / 2, py + ph + (compact ? 49 : 66));
  ctx.save();
  ctx.translate(x + (compact ? 25 : 32), py + ph / 2);
  ctx.rotate(-Math.PI / 2);
  ctx.fillText(metric.yLabel, 0, 0);
  ctx.restore();

  for (let shapeIndex = 0; shapeIndex < shapes.length; shapeIndex++) {
    const shape = shapes[shapeIndex];
    const series = nValues.map((n) => byShapeN.get(`${shape}:${n}`)[metric.key]);
    ctx.strokeStyle = colors[shapeIndex];
    ctx.lineWidth = compact ? 3 : 4;
    ctx.beginPath();
    series.forEach((value, index) => {
      const xx = xAt(index), yy = yAt(value);
      if (index === 0) ctx.moveTo(xx, yy); else ctx.lineTo(xx, yy);
    });
    ctx.stroke();
    series.forEach((value, index) => drawMarker(ctx, xAt(index), yAt(value), markers[shapeIndex], colors[shapeIndex], compact ? 5 : 7));
  }

  const legendY = y + (compact ? 86 : 108);
  const legendWidth = compact ? 115 : 165;
  const legendStartX = px + Math.max(0, (pw - legendWidth * shapes.length) / 2);
  ctx.font = compact ? "15px Arial" : "20px Arial";
  ctx.textAlign = "left";
  ctx.textBaseline = "middle";
  shapes.forEach((shape, index) => {
    const lx = legendStartX + index * legendWidth;
    ctx.strokeStyle = colors[index]; ctx.lineWidth = compact ? 3 : 4;
    ctx.beginPath(); ctx.moveTo(lx, legendY); ctx.lineTo(lx + (compact ? 27 : 38), legendY); ctx.stroke();
    drawMarker(ctx, lx + (compact ? 13 : 19), legendY, markers[index], colors[index], compact ? 4 : 6);
    ctx.fillStyle = "#303844";
    ctx.fillText(shape, lx + (compact ? 35 : 50), legendY);
  });
  ctx.restore();
}

async function saveCanvas(canvas, stem) {
  await fs.writeFile(`${figureDir}/${stem}.png`, await canvas.png);
  await fs.writeFile(`${figureDir}/${stem}.svg`, await canvas.svg);
}

await fs.mkdir(figureDir, { recursive: true });

for (const metric of metrics) {
  const canvas = new Canvas(1600, 1000);
  const ctx = canvas.getContext("2d");
  drawPlot(ctx, { x: 0, y: 0, width: 1600, height: 1000 }, metric);
  await saveCanvas(canvas, metric.stem);
}

const overview = new Canvas(2400, 2600);
const overviewCtx = overview.getContext("2d");
overviewCtx.fillStyle = "#ffffff";
overviewCtx.fillRect(0, 0, 2400, 2600);
overviewCtx.fillStyle = "#172b4d";
overviewCtx.font = "bold 46px Arial";
overviewCtx.fillText("Decode256 E11 N Sweep overview", 90, 65);
overviewCtx.fillStyle = "#5b6573";
overviewCtx.font = "24px Arial";
overviewCtx.fillText("Formal RTL simulation: M=1, K=256, N={16,32,64,128,256,512,1024}; fixed 256 PEs", 90, 105);

const overviewRects = [
  { x: 40, y: 130, width: 1160, height: 760 },
  { x: 1200, y: 130, width: 1160, height: 760 },
  { x: 40, y: 890, width: 1160, height: 760 },
  { x: 1200, y: 890, width: 1160, height: 760 },
  { x: 620, y: 1650, width: 1160, height: 760 },
];
metrics.forEach((metric, index) => drawPlot(overviewCtx, overviewRects[index], metric, { compact: true }));
overviewCtx.fillStyle = "#5b6573";
overviewCtx.font = "22px Arial";
overviewCtx.textAlign = "center";
overviewCtx.fillText("Input demand is measured without bandwidth throttling; it is not a WDATA-constrained result.", 1200, 2500);
await saveCanvas(overview, "fig00_n_sweep_overview");

const n1024 = shapes.map((shape) => byShapeN.get(`${shape}:1024`));
const tableRows = n1024.map((record) => {
  return `| ${record.shape} | ${record.cycles.toLocaleString("en-US")} | ${record.mac_per_cycle.toFixed(3)} | ${(record.end_to_end_utilization * 100).toFixed(1)}% | ${record.avg_input_fp16_per_cycle.toFixed(3)} | ${record.speedup_vs_16x16.toFixed(2)}x |`;
}).join("\n");

const report = `# E11 Decode256 N Sweep results analysis

## Scope

This analysis uses the frozen E11 Stage 2 RTL simulation results. All designs contain 256 PEs and execute \`M=1\`, \`K=256\`, with \`N={16,32,64,128,256,512,1024}\`. The five physical shapes are \`1x256\`, \`2x128\`, \`4x64\`, \`8x32\`, and \`16x16\`.

The source contains exactly 35 finite metric rows. Every run passed numerical-result, output-count, coordinate, collision, and tile-completion checks. The authoritative source is the frozen \`n_sweep_v3\` CSV.

![N Sweep overview](publication_figures/fig00_n_sweep_overview.png)

## N=1024 comparison

| Shape | Cycles | MAC/cycle | End-to-end utilization | Input FP16 words/cycle | Speedup vs 16x16 |
| --- | ---: | ---: | ---: | ---: | ---: |
${tableRows}

## Findings

1. **The useful parallelism for M=1 is primarily the column count.** Only one output row is active. The long shapes expose more active columns, while the remaining PE rows in taller arrays cannot contribute useful MACs to this workload.

2. **Tile boundaries explain the piecewise curves.** At \`N=16\`, every shape needs one effective column tile and all designs take 294 cycles. At \`N=32\`, \`16x16\` needs two tiles while the other shapes still need one. Similar separations occur when N exceeds 32, 64, and 128 columns.

3. **At N=1024, 1x256 is 12.61x faster than 16x16.** Latency falls from 16,422 to 1,302 cycles. The ratio remains below the asymptotic 16x column-count ratio because fixed pipeline/startup overhead is still visible at this problem size.

4. **Throughput approaches the available column parallelism.** At \`N=1024\`, the measured rates are 201.339, 119.265, 62.684, 31.790, and 15.963 MAC/cycle as the shapes move from \`1x256\` to \`16x16\`.

5. **End-to-end utilization follows the same geometry.** At \`N=1024\`, utilization is 78.6% for \`1x256\` and 6.2% for \`16x16\`. For long N, the expected geometry ceilings are approximately 100%, 50%, 25%, 12.5%, and 6.25%; the difference from each ceiling is pipeline and finite-workload overhead.

6. **The input-rate curve is a demand curve, not a bandwidth-constrained result.** The \`1x256\` configuration requests about 202.126 FP16 words/cycle at \`N=1024\`. A later WDATA limiter may reduce realized throughput if the available interface bandwidth is below this demand.

## Interpretation for the research objective

These data support the narrow conclusion that, under fixed 256-PE hardware and a decode-style \`M=1\` workload, elongated physical arrays reduce column tiling and provide substantially better PE utilization than a square 16x16 array. They do not yet establish a general Tensor Core versus TPU comparison. Such a claim would additionally require matched dataflow definitions, memory/bandwidth constraints, frequency, area, and power comparisons.

## Limitations

- Results are RTL cycle measurements, not post-layout time, energy, or area-normalized performance.
- The experiment fixes \`M=1\` and \`K=256\`; it does not cover K Sweep or Prefill.
- Inputs are supplied without WDATA throttling or memory stalls.
- All arrays contain 256 PEs, but only useful MACs are counted in utilization.
- The figures show deterministic points from one verified RTL configuration, so error bars are not applicable.

## Figure files

- \`fig01_cycles_vs_n\`: latency comparison.
- \`fig02_mac_per_cycle_vs_n\`: effective compute throughput.
- \`fig03_utilization_vs_n\`: useful end-to-end PE utilization.
- \`fig04_input_demand_vs_n\`: unconstrained input demand.
- \`fig05_speedup_vs_16x16\`: relative latency speedup.

Each figure is provided as PNG for direct viewing and SVG for vector use in papers and reports.
`;

await fs.writeFile(reportPath, report, "utf8");
console.log(`records=${records.length}`);
console.log(`figures=${metrics.length + 1}`);
console.log(`report=${reportPath}`);
