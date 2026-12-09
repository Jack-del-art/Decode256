import { readFile, writeFile } from "node:fs/promises";
import { createHash } from "node:crypto";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const [newLogs, results] = process.argv.slice(2);
if (!newLogs || !results) throw Error("Usage: node build_stage5_k16_results.mjs NEW_LOGS RESULTS_DIR");
const stage = dirname(fileURLToPath(import.meta.url));
const newDir = resolve(newLogs);
const out = resolve(results);
const ids = ["c11_16x16", "e11_16x16", "e11_1x256"];
const names = ["C11 Prefill 16×16", "E11 Decode 16×16", "E11 Decode 1×256"];
const ms = [1,4,16], ns = [16,256,512];
const added = [[4,16],[1,256],[4,256],[16,256],[4,512]];
const table = new Map();
const at = (id,m,n) => table.get(`${id}:${m}:${n}`);
const expect = (condition,message) => { if (!condition) throw Error(message); };

for (const dir of ["m1_n16_k16_verilator_20261123","m1_n512_k16_verilator_20261123"]) {
  const hashes = (await readFile(join(stage,dir,"SHA256SUMS.txt"),"utf8")).trim().split(/\r?\n/);
  for (const line of hashes) {
    const [sha,file] = line.trim().split(/\s+/);
    const h = createHash("sha256").update(await readFile(join(stage,dir,file))).digest("hex");
    expect(h === sha, `Historical SHA256 mismatch: ${dir}/${file}`);
  }
}

async function load(id, m, n, simulator, status, file, marker) {
  const log = (await readFile(file,"utf8")).split(/\r?\n/);
  expect(log.filter(line => line === marker).length === 1 &&
    !log.some(line => /^(Fatal:|ERROR:|%Error)/.test(line)), `Missing PASS or error: ${file}`);
  const metrics = log.filter(line => /^(C11|E11)(?:_M1|_ROWS|_WIDE)?_METRIC /.test(line));
  expect(metrics.length === 1, `Expected one metric: ${file}`);
  const f = Object.fromEntries(metrics[0].split(/\s+/).slice(1).map(token => token.split("=")));
  const get = key => {
    expect(/^\d+$/.test(f[key] ?? ""), `${file}: invalid or missing ${key}`);
    return Number(f[key]);
  };
  const native = id === "c11_16x16";
  const rows = id === "e11_1x256" ? 1 : 16;
  const cols = 256 / rows;
  expect(get("M") === m && get("N") === n && get("K") === 16 &&
    (!f.shape || f.shape === `${rows}x${cols}`), `Unexpected workload/shape: ${file}`);
  const rt = Math.ceil(m/rows), ct = Math.ceil(n/cols), tiles = rt*ct;
  const ii = f.ii ? get("ii") : cols;
  const launched = f.launched ? get("launched") : 1;
  const done = f.done ? get("done") : 1;
  const useful = get(f.useful_results ? "useful_results" : "results");
  const emitted = get(f.emitted_results ? "emitted_results" : "results");
  const cycles = get(f.array_useful_cycles ? "array_useful_cycles" : "array_cycles");
  const all = get(f.array_all_cycles ? "array_all_cycles" : "array_cycles");
  const finish = f.array_done_cycles ? get("array_done_cycles") :
    get("done_edge")-get("first_boundary_edge")+1;
  const a = get("a_words"), b = get("b_words");
  const pad = f.padding_a_words ? get("padding_a_words") : 0;
  const usefulMacs = m*n*16;
  expect(launched === tiles && done === tiles && ii === cols &&
    useful === m*n && emitted === (native ? 16*n : m*n) &&
    a === (native ? 16*16*ct : m*16*ct) && b === n*16*rt &&
    pad === (native ? (16-m)*16*ct : 0) &&
    cycles > 0 && finish >= all && all >= cycles && get("array_ab_peak") > 0,
    `Cycle or conservation mismatch: ${file}`);
  if (f.first_boundary_edge && f.last_output_edge)
    expect(all === get("last_output_edge")-get("first_boundary_edge")+1, `Drain measurement mismatch: ${file}`);
  if (f.first_boundary_edge && f.last_useful_edge)
    expect(cycles === get("last_useful_edge")-get("first_boundary_edge")+1, `Useful measurement mismatch: ${file}`);
  const key = `${id}:${m}:${n}`;
  expect(!table.has(key), `Duplicate point: ${key}`);
  table.set(key, {
    architecture:id, M:m, N:n, K:16, wdata:"unlimited", pe_count:256,
    row_tiles:rt, col_tiles:ct, tiles_launched:launched, tiles_completed:done,
    launch_ii_cycles:ii, launch_ii_observed:tiles>1,
    array_useful_cycles:cycles, array_all_cycles:all, array_done_cycles:finish,
    useful_results:useful, emitted_results:emitted, padded_results:emitted-useful,
    a_fp16_words:a, b_fp16_words:b, total_fp16_words:a+b, padding_a_fp16_words:pad,
    array_ab_peak_fp16_words_per_cycle:get("array_ab_peak"),
    useful_macs:usefulMacs, useful_mac_per_cycle:usefulMacs/cycles,
    vector_family:n===16?"legacy_n16":"legacy_n512_prefix", simulator, provenance:status,
    source:relative(stage,file).replaceAll("\\","/"), result:"PASS",
  });
}

const shortMarkers = {
  c11_16x16:"C11 native padded M=1", e11_16x16:"E11 16x16 M=1", e11_1x256:"E11 1x256 M=1",
};
const marker = (id,m,n) => `PASS: Stage 5 ${id.slice(0,3).toUpperCase()} ${id.slice(4)} M${m} N${n} K16`;
for (const id of ids) {
  await load(id,1,16,"Verilator 5.018","reused_log",
    join(stage,"m1_n16_k16_verilator_20261123",`sim_${id}.log`),`PASS: Stage 5 ${shortMarkers[id]}`);
  await load(id,1,512,"Verilator 5.018","reused_log",
    join(stage,"m1_n512_k16_verilator_20261123",`sim_${id}.log`),marker(id,1,512));
  await load(id,16,512,"XSim 2024.1","reused_log",
    join(stage,"m16_n512_k16_xsim_20261123_r2",`sim_${id}.log`),marker(id,16,512));
}
await load("c11_16x16",16,16,"XSim 2024.1","reused_log",
  join(stage,"../../project_C11/stage5/c11_prefill16_recheck_20261123_095315/c11_prefill16.log"),
  "PASS: Stage 5 C11 native prefill 16x16");
await load("e11_16x16",16,16,"Verilator 5.018","reused_terminal_excerpt",
  join(stage,"e11_m16_n16_verilator_terminal_excerpt.txt"),"PASS: Stage 5 E11 16x16 equal workload");
await load("e11_1x256",16,16,"XSim 2024.1","reused_log",
  join(stage,"m16_n16_k16_e11_1x256_xsim/sim.log"),"PASS: Stage 5 E11 1x256 M=16 row tiles");
expect(table.size===12,"Expected 12 reusable points");
for (const [m,n] of added) for (const id of ids)
  await load(id,m,n,"XSim 2024.1","new_log",join(newDir,`sim_${id}_m${m}_n${n}.log`),
    marker(id,m,n));
const records = ms.flatMap(m => ns.flatMap(n => ids.map(id => at(id,m,n))));
expect(table.size===27 && records.every(Boolean),"Incomplete 27-point matrix");
for (const record of records) {
  const base = at(ids[0],record.M,record.N);
  record.speedup_vs_c11 = base.array_useful_cycles/record.array_useful_cycles;
}
const headers = Object.keys(records[0]);
const csvCell = value => {
  if (typeof value==="number") return Number.isInteger(value)?String(value):value.toFixed(9);
  return /[,\r\n"]/.test(String(value)) ? `"${String(value).replaceAll('"','""')}"` : String(value);
};
await writeFile(join(out,"decode256_stage5_k16_formal_27points.csv"),
  [headers.join(","),...records.map(r=>headers.map(k=>csvCell(r[k])).join(","))].join("\n")+"\n");

const m4 = n => ids.map(id=>at(id,4,n));
const rowRec = r => `${r.array_useful_cycles}/${r.array_all_cycles}; ${r.total_fp16_words}; ${r.useful_mac_per_cycle.toFixed(2)}`;
const rows = ms.flatMap(m=>ns.map(n=>`M=${m} N=${n} | ${ids.map(id=>rowRec(at(id,m,n))).join(" | ")}`));
const n256 = m => at("e11_1x256",m,256);
const summary = [
  "Decode256 Stage 5 K=16 formal comparison",
  "27/27 PASS. 12 prior points reused and 15 new points verified in XSim 2024.1.",
  "All workloads use WDATA=unlimited and local zero seeds. Metrics are measured at the array boundary.",
  "Latency includes the first boundary input edge and the last useful output edge.",
  "Drain ends on the last physical output edge. Tile done cycles are recorded separately.",
  "Useful MAC/cycle is M*N*K divided by useful latency. Ingress counts A+B FP16 words, including C11 padding and repeated operand delivery.",
  "C11 output coordinates are determined by native column and per-column row/tile order. E11 checks explicit result tags.",
  "All implementations share identical FP16 operands within each workload. N=16 retains legacy small vectors; N=256/512 use the wide-vector prefix family.",
  "The reused E11 16x16 M=16,N=16 point is sourced from the user's Verilator terminal transcript. Other rows cite their simulator logs.",
  "All E11 points use the Stage 3 frozen RTL. The C11 source set was hash-matched to the original Stage 5 bundles and XSim source copies.",
  "",
  "Each cell: useful cycles/drain cycles; input words; useful MAC/cycle.",
  "Workload | C11 Prefill 16x16 | E11 Decode 16x16 | E11 Decode 1x256",
  ...rows,
  "",
  ...ns.map(n=>`M=4,N=${n}: useful cycles ${m4(n).map(r=>r.array_useful_cycles).join("/")}; C11 padding A=${m4(n)[0].padding_a_fp16_words} words, E11 wide repeats B ${m4(n)[2].row_tiles} times.`),
  ...ms.map(m=>`N=256,M=${m}: E11 1x256 uses ${n256(m).col_tiles} column tile and ${n256(m).row_tiles} row tile(s), ${n256(m).array_useful_cycles} useful cycles, A=${n256(m).a_fp16_words}, B=${n256(m).b_fp16_words}.`),
  "Scope: these are K=16, unlimited-bandwidth RTL cycle and boundary-traffic results. Other K, capped WDATA, PPA, and physical-memory traffic require separate evidence.",
].join("\n");
await writeFile(join(out,"decode256_stage5_k16_summary.txt"),summary+"\n");

const svg = ['<svg xmlns="http://www.w3.org/2000/svg" width="1370" height="850" viewBox="0 0 1370 850" role="img" aria-labelledby="title desc">',
  '<title id="title">Decode256 Stage 5 K=16 performance</title>',
  '<desc id="desc">Six panels showing useful latency and array input traffic versus M, for N of 16, 256, and 512.</desc>',
  '<rect width="1370" height="850" fill="white"/>'];
const colors=["#475569","#095f9b","#b64b1d"];
const dash=["","9 6","4 4"];
function text(label,x,y,size=17,anchor="start",color="#24354a") {
  svg.push(`<text x="${x}" y="${y}" font-family="Arial,sans-serif" font-size="${size}" text-anchor="${anchor}" fill="${color}">${label}</text>`);
}
function drawLine(points,color,width,pattern="") {
  svg.push(`<polyline points="${points.map(pair=>pair.join(",")).join(" ")}" fill="none" stroke="${color}" stroke-width="${width}"${pattern?` stroke-dasharray="${pattern}"`:""}/>`);
}
text("Decode256 Stage 5: K=16 at unlimited bandwidth",55,54,35);
text("Latency from first array input to last useful output · A+B traffic at the array boundary",55,87,20);
ids.forEach((id,j)=>{
  const x=58+j*294;
  drawLine([[x,111],[x+37,111]],colors[j],3,dash[j]);
  text(names[j],x+45,117,18);
});
const panels=[
  ["array_useful_cycles","Useful latency (cycles)",[50,100,250,1000,4000,10000]],
  ["total_fp16_words","Array input (FP16 words)",[250,512,2000,8000,32000,160000]],
];
for (const [row,[field,title,ticks]] of panels.entries()) {
  const top=190+row*326, bottom=top+218;
  text(title+" · log scale",54,top-39,20);
  for (const [col,n] of ns.entries()) {
    const left=95+440*col, width=350;
    const x=i=>left+17+158*i;
    const y=v=>bottom-(Math.log(v)-Math.log(ticks[0]))/(Math.log(ticks.at(-1))-Math.log(ticks[0]))*218;
    text(`N=${n}`,left+width/2,top-11,17,"middle");
    for (const tick of ticks) {
      drawLine([[left,y(tick)],[left+width,y(tick)]],"#e0e6ee",1);
      text(String(tick),left-8,y(tick)+5,14,"end");
    }
    drawLine([[left,top],[left,bottom],[left+width,bottom]],"#8090a3",1);
    ids.forEach((id,j)=>{
      const coords=ms.map((m,i)=>[x(i),y(at(id,m,n)[field])]);
      drawLine(coords,colors[j],j===0?4:2.7,dash[j]);
      coords.forEach(([a,b])=>svg.push(`<circle cx="${a}" cy="${b}" r="${j===0?5.8:j===1?3.8:2.5}" fill="${colors[j]}"/>`));
    });
    ms.forEach((m,i)=>text(String(m),x(i),bottom+22,16,"middle"));
    text("M",left+width/2,bottom+45,17,"middle");
  }
}
text("Coincident curves indicate equal measurements. See the CSV for exact values and provenance.",55,824,16);
svg.push("</svg>");
await writeFile(join(out,"decode256_stage5_k16_curves.svg"),svg.join("\n")+"\n");
console.log(summary);
