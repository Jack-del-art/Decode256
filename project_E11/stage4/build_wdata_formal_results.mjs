import { readFile, writeFile } from "node:fs/promises";
import { join, resolve } from "node:path";

const [resultsDir] = process.argv.slice(2);
if (!resultsDir) throw new Error("Usage: node build_wdata_formal_results.mjs RESULTS_DIR");
const directory = resolve(resultsDir);
const shapes = ["1x256", "2x128", "4x64", "8x32", "16x16"];
const limits = [32, 40, 64, 128, 256, 0];
const label = (limit) => limit || "unlimited";
const baselineCsv = "decode256_k_sweep_M1_N512_35rows.csv";
const [head, ...lines] = (await readFile(join(directory, baselineCsv), "utf8")).trim().split(/\r?\n/);
const baseline = new Map();
for (const line of lines) {
  const fields = Object.fromEntries(head.split(",").map((key, i) => [key, line.split(",")[i]]));
  if (fields.M === "1" && fields.N === "512" && fields.K === "256") {
    if (baseline.has(fields.shape)) throw new Error(`Duplicate frozen baseline ${fields.shape}`);
    baseline.set(fields.shape, Number(fields.cycles));
  }
}
if (baseline.size !== 5) throw new Error("Expected five Stage 3 baseline entries");

const records = new Map();
const logFields = ["limit","cycles","dut_cycles","waits","external_peak","boundary_peak","words",
  "a_words","b_words","results","tiles","fifo_peak","full_cycles","overlap_cycles"];
const macs = 512 * 256;
for (const shape of shapes) {
  const filename = `sim_${shape}.log`;
  const log = (await readFile(join(directory, filename), "utf8")).split(/\r?\n/);
  if (log.some(line => /^(Fatal:|ERROR:)/.test(line)) ||
      log.filter(line => line === `PASS: Stage 4 WDATA formal shape=${shape} cases=6`).length !== 1) {
    throw new Error(`Missing or failed regression: ${filename}`);
  }
  const cols = Number(shape.split("x")[1]);
  for (const line of log.filter(line => line.startsWith("WDATA_FORMAL "))) {
    const fields = Object.fromEntries(line.split(/\s+/).slice(1).map(token => token.split("=")));
    if (fields.shape !== shape || logFields.some(key => !/^\d+$/.test(fields[key] ?? ""))) {
      throw new Error(`Malformed metric: ${line}`);
    }
    const m = Object.fromEntries(logFields.map(key => [key, Number(fields[key])]));
    const key = `${shape}:${m.limit}`;
    if (records.has(key) || !limits.includes(m.limit) ||
        m.dut_cycles <= 0 || m.dut_cycles !== baseline.get(shape) ||
        m.cycles !== m.dut_cycles + m.waits ||
        m.results !== 512 || m.tiles !== 512/cols ||
        m.a_words !== 256*m.tiles || m.b_words !== macs || m.words !== m.a_words+m.b_words ||
        m.boundary_peak !== cols+1 || m.fifo_peak > 512 ||
        (m.limit ? m.external_peak > m.limit || m.overlap_cycles === 0 :
          m.waits !== 0 || m.external_peak !== m.boundary_peak || m.fifo_peak !== 0)) {
      throw new Error(`Coverage or metric validation failed: ${line}`);
    }
    records.set(key, {
      shape, M: 1, N: 512, K: 256, wdata_fp16_words_per_cycle: label(m.limit),
      cycles: m.cycles, dut_cycles: m.dut_cycles, stall_cycles: m.waits,
      useful_macs: macs, mac_per_cycle: macs/m.cycles,
      end_to_end_pe_utilization: macs/(256*m.cycles),
      external_fp16_words: m.words, external_avg_fp16_words_per_cycle: m.words/m.cycles,
      external_ingress_peak_fp16_words_per_cycle: m.external_peak,
      array_boundary_peak_fp16_words_per_dut_cycle: m.boundary_peak,
      a_fp16_words: m.a_words, b_fp16_words: m.b_words, results: m.results, tiles_done: m.tiles,
      fifo_peak_words: m.fifo_peak, fifo_full_at_cycle_start_count: m.full_cycles,
      prefetch_overlap_cycles: m.overlap_cycles, stage3_baseline_cycles: baseline.get(shape), source_log: filename,
    });
  }
}
if (records.size !== 30) throw new Error(`Expected 30 unique points; got ${records.size}`);
const point = (shape, limit) => records.get(`${shape}:${limit}`);
const rows = shapes.flatMap(shape => limits.map(limit => ({
  ...point(shape, limit), speedup_vs_16x16: point("16x16", limit).cycles/point(shape, limit).cycles,
})));
for (const row of rows) records.set(`${row.shape}:${row.wdata_fp16_words_per_cycle === "unlimited" ? 0 : row.wdata_fp16_words_per_cycle}`, row);
const headers = Object.keys(rows[0]);
const format = value => typeof value === "number" && !Number.isInteger(value) ? value.toFixed(9) : value;
const csv = [headers.join(","), ...rows.map(row => headers.map(key => format(row[key])).join(","))].join("\n");
await writeFile(join(directory, "wdata_formal_30points.csv"), csv + "\n");

const table = (field) => [
  "Shape    " + limits.map(limit => String(label(limit)).padStart(10)).join(""),
  ...shapes.map(shape => shape.padEnd(9) + limits.map(limit => String(point(shape, limit)[field]).padStart(10)).join("")),
].join("\n");
const firstNoStall = shapes.map(shape => `${shape}=${limits.find(limit => limit > 0 && !point(shape, limit).stall_cycles)}`).join(", ");
const summary = [
  "Decode256 Stage 4 formal WDATA sweep | Windows XSim 2024.1 | 30/30 PASS",
  "M=1, N=512, K=256, 256 PE; FIFO capacity 512 FP16 words. Common wave-order ingress, A first, then increasing B column.",
  "Five unlimited points exactly match the frozen Stage 3 formal CSV. Each point passes numeric, coordinate, tile and conservation checks.",
  "", "Total external-clock cycles", table("cycles"), "", "Bandwidth stall cycles", table("stall_cycles"),
  "", `Lowest tested finite WDATA with zero stalls (FP16 words/cycle): ${firstNoStall}.`,
  "Rate = accepted FP16 words / total cycles. MAC/cycle = 131072 / total cycles.",
  "Utilization = MAC/cycle / 256. Speedup = 16x16 total cycles at the same WDATA / total cycles.",
  "External ingress peak includes prefetch; unlimited bypass counts direct ingress. Array boundary peak counts A+B sampled at a DUT edge.",
  "Global DUT clock stalling represents simulation backpressure with an always-available source and concurrent FIFO prefetch.",
  "The wrapper has no claim of synthesizability, physical bandwidth control, or wall-clock hardware speed.",
].join("\n");
await writeFile(join(directory, "wdata_formal_summary.txt"), summary + "\n");

const svg = [
  '<svg xmlns="http://www.w3.org/2000/svg" width="1500" height="1040" viewBox="0 0 1500 1040" role="img" aria-labelledby="figure-title figure-description">',
  '<title id="figure-title">Decode256 WDATA sweep</title>',
  '<desc id="figure-description">Latency, bandwidth stalls, speedup, and mean external ingress for five array shapes at six bandwidth settings.</desc>',
  '<rect width="1500" height="1040" fill="white"/>',
];
const colors = ["#1260a3", "#c45717", "#14755e", "#8a4699", "#5f6471"];
const dash = [[], [9,4], [4,3], [11,4,3,4], [2,4]];
const markers = ["●", "■", "▲", "◆", "✚"];
function drawText(content, x, y, size=19, align="left", color="#263649") {
  const anchor = {left:"start",center:"middle",right:"end"}[align];
  svg.push(`<text x="${x}" y="${y}" dominant-baseline="central" text-anchor="${anchor}" font-family="Arial, sans-serif" font-size="${size}" fill="${color}">${content}</text>`);
}
function line(points, color, width=1, pattern=[]) {
  const coordinates = points.map(([x,y]) => `${x},${y}`).join(" ");
  const dashes = pattern.length ? ` stroke-dasharray="${pattern.join(" ")}"` : "";
  svg.push(`<polyline points="${coordinates}" fill="none" stroke="${color}" stroke-width="${width}"${dashes}/>`);
}
drawText("Decode256 · WDATA sweep", 65, 43, 39);
drawText("M=1, N=512, K=256  |  256 PEs  |  512-word FIFO  |  Windows XSim 2024.1", 65, 86, 23);
for (const [i, shape] of shapes.entries()) {
  const x = 67 + i * 160;
  line([[x, 125], [x+37, 125]], colors[i], 2.5, dash[i]);
  drawText(markers[i], x+18, 125, 16, "center", colors[i]);
  drawText(shape.replace("x","×"), x+46, 125, 21);
}
const panels = [
  ["End-to-end latency (cycles)", "cycles", [0,2000,4000,6000,8000,10000]],
  ["Bandwidth stalls (cycles)", "stall_cycles", [0,1000,2000,3000,4000]],
  ["Speedup vs. 16×16 (×)", "speedup_vs_16x16", [0,2,4,6,8,10,12]],
  ["Mean external ingress (FP16 words/cycle)", "external_avg_fp16_words_per_cycle", [0,40,80,120,160,200]],
];
for (const [i, [title, field, ticks]] of panels.entries()) {
  const left = 98 + (i%2)*730, top = 208 + Math.floor(i/2)*406;
  const width = 607, height = 286, bottom = top + height;
  const x = (index) => left + 16 + index*114;
  const y = (value) => bottom - value/ticks.at(-1)*height;
  drawText(title, left, top-28, 25);
  for (const tick of ticks) {
    line([[left,y(tick)],[left+width,y(tick)]], "#dde4ec");
    drawText(String(tick), left-11, y(tick), 17, "right");
  }
  line([[left,top],[left,bottom],[left+width,bottom]], "#8290a0");
  line([[x(4)+56,top],[x(4)+56,bottom]], "#a2afbd", 1, [4,4]);
  for (const [index, limit] of limits.entries()) drawText(String(label(limit)), x(index), bottom+23, 16, "center");
  drawText("WDATA setting (FP16 words/cycle; categorical)", left+width/2, bottom+55, 17, "center");
  for (const [j, shape] of shapes.entries()) {
    const points = limits.map((limit, index) => [x(index), y(point(shape, limit)[field])]);
    line(points.slice(0,5), colors[j], 2.5, dash[j]);
    for (const [px, py] of points) drawText(markers[j], px, py, 16, "center", colors[j]);
  }
}
svg.push("</svg>");
await writeFile(join(directory, "wdata_formal_curves.svg"), svg.join("\n") + "\n");
console.log(summary);
