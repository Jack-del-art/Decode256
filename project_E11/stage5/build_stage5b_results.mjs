import { readFile, writeFile } from "node:fs/promises";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const [newLogs, frozenCsv, resultDir] = process.argv.slice(2);
if (!newLogs || !frozenCsv || !resultDir)
  throw Error("Usage: node build_stage5b_results.mjs WDATA32_LOG_DIR FROZEN_STAGE5_CSV RESULTS_DIR");
const stage = dirname(fileURLToPath(import.meta.url));
const out = resolve(resultDir);
const old = join(stage, "stage5b_pilot_xsim");
const limits = [16,32,0], ms = [1,4];
const ids = ["c11_16x16","e11_16x16","e11_1x256"];
const names = ["C11 Prefill 16×16","E11 Decode 16×16","E11 Decode 1×256"];
const level = n => n || "unlimited";
const readLines = async file => (await readFile(file, "utf8")).trim().split(/\r?\n/);
const [head,...baseLines] = await readLines(frozenCsv);
const base = new Map();
for (const line of baseLines) {
  const parts = line.split(",");
  const row = Object.fromEntries(head.split(",").map((key,i)=>[key,parts[i]]));
  if (row.N !== "256" || row.K !== "16" || !ms.includes(Number(row.M))) continue;
  const key = row.architecture+":"+row.M;
  if (row.result !== "PASS" || row.wdata !== "unlimited" || base.has(key))
    throw Error("Invalid baseline "+key);
  base.set(key,row);
}
if (base.size !== 6) throw Error("Six frozen baseline points required");
const rawFields = ["ext_cycles","array_cycles","array_dut_cycles","drain_cycles","done_cycles",
  "logical_a","logical_b","boundary_a","boundary_b","external_a","external_b",
  "launch_span","external_peak","fifo_peak","input_wait_cycles","overlap_cycles",
  "boundary_peak","tiles","done","useful","emitted"];
const byKey=new Map();
const entry=(m,id,w)=>byKey.get([m,id,w].join(":"));
for (const m of ms) for (const id of ids) for (const w of limits) {
  const folder=w===32?resolve(newLogs):old;
  const file=join(folder,`sim_${id}_m${m}_w${w}.log`);
  const lines=await readLines(file);
  const metrics=lines.filter(s=>s.startsWith("STAGE5B_METRIC "));
  const marker=`PASS: Stage 5B ${id} M${m} wdata=${w}`;
  if (metrics.length!==1 || lines.filter(s=>s===marker).length!==1 ||
      lines.some(s=>/^(Fatal:|ERROR:|%Error)/.test(s))) throw Error("Missing or failed point: "+file);
  const raw=Object.fromEntries(metrics[0].split(/\s+/).slice(1).map(word=>word.split("=")));
  if (raw.impl!==id || Number(raw.M)!==m || raw.N!=="256" || raw.K!=="16" ||
      Number(raw.wdata)!==w || rawFields.some(f=>!/^\d+$/.test(raw[f]??"")))
    throw Error("Malformed point: "+file);
  const v=Object.fromEntries(rawFields.map(f=>[f,Number(raw[f])]));
  const ref=base.get(id+":"+m);
  const native=id==="c11_16x16";
  if (v.logical_a!==m*16 || v.logical_b!==256*16 || v.useful!==m*256 ||
      v.emitted!==Number(ref.emitted_results) ||
      v.tiles!==Number(ref.tiles_launched) || v.done!==Number(ref.tiles_completed) ||
      v.boundary_a!==Number(ref.a_fp16_words) || v.boundary_b!==Number(ref.b_fp16_words) ||
      v.external_a!==v.boundary_a-Number(ref.padding_a_fp16_words) || v.external_b!==v.boundary_b ||
      v.boundary_peak!==Number(ref.array_ab_peak_fp16_words_per_cycle) ||
      v.ext_cycles<v.array_cycles || v.array_cycles<v.array_dut_cycles ||
      v.drain_cycles<v.array_cycles || v.done_cycles<v.drain_cycles || v.fifo_peak>512 ||
      (w && (v.external_peak!==w || v.fifo_peak===0 || v.overlap_cycles===0)) ||
      (!w && (v.fifo_peak!==0 || v.input_wait_cycles!==0 ||
        v.array_cycles!==Number(ref.array_useful_cycles) || v.drain_cycles!==Number(ref.array_all_cycles) ||
        v.done_cycles!==Number(ref.array_done_cycles) ||
        v.launch_span!==(Number(ref.tiles_launched)-1)*Number(ref.launch_ii_cycles))) ||
      (!native && (v.array_dut_cycles!==Number(ref.array_useful_cycles) ||
        v.array_cycles-v.array_dut_cycles!==v.input_wait_cycles)))
    throw Error("Baseline, conservation or cycle reconciliation failed: "+file);
  byKey.set([m,id,w].join(":"),{
    architecture:id, M:m, N:256, K:16, wdata_fp16_words_per_cycle:level(w),
    end_to_end_cycles:v.ext_cycles, array_useful_cycles:v.array_cycles,
    array_dut_enabled_cycles:v.array_dut_cycles, array_drain_cycles:v.drain_cycles,
    array_done_cycles:v.done_cycles, ingress_startup_cycles:v.ext_cycles-v.array_cycles,
    input_wait_cycles:v.input_wait_cycles, wait_definition:native?"ready_without_complete_tile":"paused_dut_edges",
    ingress_dispatch_overlap_cycles:v.overlap_cycles, first_to_last_launch_cycles:v.launch_span,
    logical_a_words:v.logical_a, logical_b_words:v.logical_b, logical_unique_words:v.logical_a+v.logical_b,
    boundary_a_words:v.boundary_a, boundary_b_words:v.boundary_b, boundary_words:v.boundary_a+v.boundary_b,
    padding_a_words:Number(ref.padding_a_fp16_words), external_a_words:v.external_a,
    external_b_words:v.external_b, external_words:v.external_a+v.external_b,
    external_peak_words_per_cycle:v.external_peak, boundary_peak_words_per_dut_cycle:v.boundary_peak,
    fifo_peak_words:v.fifo_peak, tiles_launched:v.tiles, tiles_completed:v.done,
    useful_results:v.useful, emitted_results:v.emitted, useful_macs:m*256*16,
    end_to_end_mac_per_cycle:m*256*16/v.ext_cycles,
    result:"PASS", simulator:"XSim 2024.1", provenance:w===32?"new_log":"reused_log",
    source:relative(stage,file).split(String.fromCharCode(92)).join("/"),
  });
}
if (byKey.size!==18) throw Error("Expected 18 unique points");
const rows=ms.flatMap(m=>ids.flatMap(id=>limits.map(w=>entry(m,id,w))));
for (const r of rows) {
  const ref=entry(r.M,r.architecture,0);
  r.end_to_end_extra_cycles_vs_unlimited=r.end_to_end_cycles-ref.end_to_end_cycles;
  r.array_extra_cycles_vs_unlimited=r.array_useful_cycles-ref.array_useful_cycles;
  const w=r.wdata_fp16_words_per_cycle==="unlimited"?0:r.wdata_fp16_words_per_cycle;
  r.end_to_end_speedup_vs_c11=entry(r.M,ids[0],w).end_to_end_cycles/r.end_to_end_cycles;
}
const columns=Object.keys(rows[0]);
const cell=v=>{
  if (typeof v==="number" && !Number.isInteger(v))return v.toFixed(9);
  const s=String(v);
  return /[,\r\n"]/.test(s)?'"'+s.replaceAll('"','""')+'"':s;
};
await writeFile(join(out,"decode256_stage5b_wdata_18points.csv"),
  [columns.join(","),...rows.map(r=>columns.map(k=>cell(r[k])).join(","))].join("\n")+"\n");
const pair=r=>r.end_to_end_cycles+"/"+r.array_useful_cycles;
const gap=(m,w)=>entry(m,ids[0],w).end_to_end_cycles-entry(m,ids[1],w).end_to_end_cycles;
const summary=[
  "Decode256 Stage 5B bandwidth pilot",
  "18/18 PASS. Six new WDATA=32 points. Six WDATA=16 and six unlimited bypass points reused.",
  "M=1,4; N=256; K=16; 512-word FIFO; common token budget; no cross-tile cache.",
  "The six unlimited bypass points match frozen Stage 5 array latency, drain, launch span and traffic.",
  "Both cycle counts include endpoints and count host clock edges. The first endpoint is the first external accepted word or the first array input. The last endpoint is the last useful output.",
  "C11 generates padding locally and waits for a complete tile. E11 advances only for complete waves. Its whole-DUT pause is a simulation model.",
  "Input wait counts native-ready cycles missing a complete tile for C11 and paused DUT edges for E11.",
  "Boundary inputs include local C11 padding. Model external receives charge repeat feeds and do not measure physical DRAM traffic.",
  "",
  "Useful output cycles shown as end-to-end/array. Last columns show boundary and model external A+B words.",
  "M | Architecture | Unlimited | WDATA=16 | WDATA=32 | Boundary | External",
  ...ms.flatMap(m=>ids.map((id,j)=>{
    const r=entry(m,id,32);
    return [m,names[j],pair(entry(m,id,0)),pair(entry(m,id,16)),pair(r),r.boundary_words,r.external_words].join(" | ");
  })),
  "",
  ...ms.map(m=>`M=${m}: C11 minus E11 square end-to-end gap at WDATA=16/32/unlimited is ${gap(m,16)}/${gap(m,32)}/${gap(m,0)} cycles.`),
].join("\n");
await writeFile(join(out,"decode256_stage5b_summary.txt"),summary+"\n");

const svg=['<svg xmlns="http://www.w3.org/2000/svg" width="1380" height="855" viewBox="0 0 1380 855" role="img" aria-labelledby="title desc">',
  '<title id="title">Decode256 Stage 5B bandwidth pilot</title>',
  '<desc id="desc">End-to-end latency and input wait for three arrays at M=1 and M=4.</desc>',
  '<rect width="1380" height="855" fill="#fff"/>'];
const colors=["#475569","#09629c","#b74c1b"], dash=["","9 6","4 4"];
function text(s,x,y,size=18,anchor="start",color="#24354a") {
  svg.push(`<text x="${x}" y="${y}" font-family="Arial,sans-serif" font-size="${size}" text-anchor="${anchor}" fill="${color}">${s}</text>`);
}
function line(points,c,width,pattern="") {
  svg.push(`<polyline points="${points.map(p=>p.join(",")).join(" ")}" fill="none" stroke="${c}" stroke-width="${width}"${pattern?` stroke-dasharray="${pattern}"`:""}/>`);
}
text("Decode256 Stage 5B bandwidth pilot",60,54,36);
text("N=256, K=16 · 16/32 FP16 words per cycle and unlimited bypass · 512-word FIFO",60,87,20);
ids.forEach((_,j)=>{
  const x=61+j*320;
  line([[x,116],[x+37,116]],colors[j],3,dash[j]);
  text(names[j],x+46,122,18);
});
for (const [col,m] of ms.entries()) for (const row of [0,1]) {
  const lx=90+col*665, right=lx+540, top=190+row*320, bottom=top+216;
  const key=row?"input_wait_cycles":"end_to_end_cycles";
  const ticks=row?[0,20,40,60,80]:(m===1?[280,300,320,340]:[250,300,400,600,800,1100]);
  const logScale=!row&&m===4;
  const scale=v=>logScale?Math.log(v):v;
  const y=v=>bottom-(scale(v)-scale(ticks[0]))/(scale(ticks.at(-1))-scale(ticks[0]))*216;
  const x=i=>lx+62+i*208;
  text(`M=${m} · ${row?"Input wait (cycles)":"End-to-end latency (cycles)"+(logScale?" · log scale":"")}`,lx,top-21,22);
  for (const tick of ticks) {
    line([[lx,y(tick)],[right,y(tick)]],"#e0e6ee",1);
    text(String(tick),lx-10,y(tick)+5,16,"end");
  }
  line([[lx,top],[lx,bottom],[right,bottom]],"#8290a0",1);
  line([[x(1)+105,top],[x(1)+105,bottom]],"#a2afbd",1,"4 4");
  limits.forEach((w,i)=>text(String(level(w)),x(i),bottom+24,17,"middle"));
  ids.forEach((id,j)=>{
    const points=limits.map((w,i)=>[x(i),y(entry(m,id,w)[key])]);
    line(points.slice(0,2),colors[j],3,dash[j]);
    points.forEach(([px,py])=>svg.push(`<circle cx="${px}" cy="${py}" r="${[6,4.2,2.8][j]}" fill="${colors[j]}"/>`));
  });
}
text("Input wait counts native-ready cycles missing a complete tile for C11, and paused DUT edges for E11.",60,807,17);
text("Unlimited is a bypass and is shown as a separate reference point.",60,829,17);
svg.push("</svg>");
await writeFile(join(out,"decode256_stage5b_curves.svg"),svg.join("\n")+"\n");
console.log(summary);
