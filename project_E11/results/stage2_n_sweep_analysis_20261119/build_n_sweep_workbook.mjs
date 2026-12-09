import fs from "node:fs/promises";
import { dirname } from "node:path";
import { fileURLToPath } from "node:url";
import {
  FileBlob,
  SpreadsheetFile,
  Workbook,
} from "@oai/artifact-tool";

const root = dirname(fileURLToPath(import.meta.url));
const csvPath = `${root}/results/verilator_5.018/n_sweep_v3/decode256_n_sweep_M1_K256_35rows.csv`;
const outputPath = `${root}/Decode256_E11_N_Sweep_Analysis_20261119.xlsx`;
const previewDir = `${root}/previews`;
const archiveSha = "72856d75ba25778520ebfb21d26a58743d65223d9fe3fb2cbb4fd160d86f89f1";

const csvText = (await fs.readFile(csvPath, "utf8")).trim();
const lines = csvText.split(/\r?\n/);
const headers = lines[0].split(",");
const rawRows = lines.slice(1).map((line) => line.split(","));

if (rawRows.length !== 35 || headers.length !== 24) {
  throw new Error(`Unexpected formal CSV dimensions: ${rawRows.length} rows, ${headers.length} columns`);
}

const numericHeaders = new Set(headers.slice(1));
const rows = rawRows.map((row) => row.map((value, index) => {
  if (index === 0) return value;
  const number = Number(value);
  if (!Number.isFinite(number)) throw new Error(`Non-finite source value: ${headers[index]}=${value}`);
  return number;
}));

const shapes = ["1x256", "2x128", "4x64", "8x32", "16x16"];
const nValues = [16, 32, 64, 128, 256, 512, 1024];
const colors = ["#1F77B4", "#FF7F0E", "#2CA02C", "#D62728", "#9467BD"];
const fontFamily = "Arial";

const workbook = Workbook.create();
const summary = workbook.worksheets.add("Summary");
const chartData = workbook.worksheets.add("Chart Data");
const data = workbook.worksheets.add("Data");

summary.showGridLines = false;
chartData.showGridLines = false;
data.showGridLines = false;
summary.tabColor = "#17365D";
chartData.tabColor = "#5B9BD5";

// Raw formal data, preserved as a flat scientific observation table.
data.getRange("A1:Y1").format.font = { name: fontFamily, size: 10 };
data.getRange("A1").values = [[`Source: E11 Stage 2 frozen n_sweep_v3 CSV; archive SHA256 ${archiveSha}`]];
data.getRange("A1").format.font = { name: fontFamily, size: 9, italic: true, color: "#595959" };
data.getRange("A3:Y3").values = [[...headers, "speedup_vs_16x16"]];
data.getRange("A4:X38").values = rows;

const baselineStartRow = 32;
for (let i = 0; i < rows.length; i++) {
  const dataRow = 4 + i;
  const nIndex = i % nValues.length;
  const baselineRow = baselineStartRow + nIndex;
  data.getRange(`Y${dataRow}`).formulas = [[`=$I$${baselineRow}/I${dataRow}`]];
}

data.getRange("A3:Y3").format = {
  fill: "#17365D",
  font: { name: fontFamily, size: 10, bold: true, color: "#FFFFFF" },
  horizontalAlignment: "center",
  verticalAlignment: "center",
  wrapText: true,
};
data.getRange("A4:Y38").format.font = { name: fontFamily, size: 10, color: "#222222" };
data.getRange("B4:M38").format.numberFormat = "#,##0";
data.getRange("N4:N38").format.numberFormat = "0.000";
data.getRange("O4:P38").format.numberFormat = "0.0%";
data.getRange("Q4:U38").format.numberFormat = "#,##0";
data.getRange("V4:X38").format.numberFormat = "0.000";
data.getRange("Y4:Y38").format.numberFormat = "0.00x";
data.getRange("A3:Y38").format.borders = {
  insideHorizontal: { style: "thin", color: "#D9E2F3" },
};
data.getRange("A3:Y38").format.verticalAlignment = "center";
data.getRange("A3:Y38").format.autofitColumns();
data.getRange("A:A").format.columnWidth = 11;
data.getRange("A1").format.columnWidth = 34;
data.freezePanes.freezeRows(3);
data.freezePanes.freezeColumns(1);
const formalTable = data.tables.add("A3:Y38", true, "FormalNSweepData");
formalTable.style = "TableStyleMedium2";

// Formula-linked chart helper blocks. These retain direct traceability to Data.
const metricBlocks = [
  { row: 1, metric: "cycles", sourceCol: "I", title: "Cycles" },
  { row: 12, metric: "mac_per_cycle", sourceCol: "N", title: "MAC per cycle" },
  { row: 23, metric: "end_to_end_utilization", sourceCol: "P", title: "End-to-end utilization" },
  { row: 34, metric: "avg_input_fp16_per_cycle", sourceCol: "X", title: "Input FP16 words per cycle" },
  { row: 45, metric: "speedup_vs_16x16", sourceCol: "Y", title: "Speedup vs 16x16" },
];

for (const block of metricBlocks) {
  chartData.getRange(`A${block.row}:F${block.row}`).values = [["N", ...shapes]];
  for (let nIndex = 0; nIndex < nValues.length; nIndex++) {
    const targetRow = block.row + 1 + nIndex;
    chartData.getRange(`A${targetRow}`).values = [[nValues[nIndex]]];
    for (let shapeIndex = 0; shapeIndex < shapes.length; shapeIndex++) {
      const sourceRow = 4 + shapeIndex * nValues.length + nIndex;
      const targetCol = String.fromCharCode("B".charCodeAt(0) + shapeIndex);
      chartData.getRange(`${targetCol}${targetRow}`).formulas = [[`=Data!${block.sourceCol}${sourceRow}`]];
    }
  }
  chartData.getRange(`A${block.row}:F${block.row}`).format = {
    fill: "#4472C4",
    font: { name: fontFamily, size: 10, bold: true, color: "#FFFFFF" },
    horizontalAlignment: "center",
  };
  chartData.getRange(`A${block.row + 1}:F${block.row + 7}`).format.font = { name: fontFamily, size: 10 };
  chartData.getRange(`A${block.row + 1}:A${block.row + 7}`).format.numberFormat = "#,##0";
}
chartData.getRange("B2:F8").format.numberFormat = "#,##0";
chartData.getRange("B13:F19").format.numberFormat = "0.000";
chartData.getRange("B24:F30").format.numberFormat = "0.0%";
chartData.getRange("B35:F41").format.numberFormat = "0.000";
chartData.getRange("B46:F52").format.numberFormat = "0.00x";
chartData.getRange("A1:F52").format.autofitColumns();
chartData.freezePanes.freezeRows(1);

// Reader-facing summary.
summary.getRange("A2:P2").format.font = { name: fontFamily, size: 10 };
summary.getRange("A2").values = [["Decode256 E11 N Sweep analysis"]];
summary.getRange("A2").format.font = { name: fontFamily, size: 15, bold: true, color: "#17365D" };
summary.getRange("A3").values = [["Formal workload: M=1, K=256, N={16,32,64,128,256,512,1024}; fixed 256 PE hardware."]];
summary.getRange("A3").format.font = { name: fontFamily, size: 10, italic: true, color: "#595959" };
summary.getRange("A4:P4").format.borders = { bottom: { style: "thin", color: "#9EADBA" } };

summary.getRange("A6:F6").values = [[
  "Shape", "N=1024 cycles", "MAC/cycle", "End-to-end utilization", "Input FP16 words/cycle", "Speedup vs 16x16",
]];
summary.getRange("A6:F6").format = {
  fill: "#17365D",
  font: { name: fontFamily, size: 10, bold: true, color: "#FFFFFF" },
  horizontalAlignment: "center",
  verticalAlignment: "center",
  wrapText: true,
};
for (let shapeIndex = 0; shapeIndex < shapes.length; shapeIndex++) {
  const row = 7 + shapeIndex;
  const sourceRow = 10 + shapeIndex * nValues.length;
  summary.getRange(`A${row}`).values = [[shapes[shapeIndex]]];
  summary.getRange(`B${row}:F${row}`).formulas = [[
    `=Data!I${sourceRow}`,
    `=Data!N${sourceRow}`,
    `=Data!P${sourceRow}`,
    `=Data!X${sourceRow}`,
    `=Data!Y${sourceRow}`,
  ]];
}
summary.getRange("A7:F11").format.font = { name: fontFamily, size: 10, color: "#222222" };
summary.getRange("B7:B11").format.numberFormat = "#,##0";
summary.getRange("C7:C11").format.numberFormat = "0.000";
summary.getRange("D7:D11").format.numberFormat = "0.0%";
summary.getRange("E7:E11").format.numberFormat = "0.000";
summary.getRange("F7:F11").format.numberFormat = "0.00x";
summary.getRange("A6:F11").format.borders = {
  insideHorizontal: { style: "thin", color: "#D9E2F3" },
};
summary.getRange("A6:F11").format.autofitColumns();
summary.getRange("D:D").format.columnWidth = 22;
summary.getRange("E:E").format.columnWidth = 23;
summary.getRange("F:F").format.columnWidth = 19;

summary.getRange("H6").values = [["Key observations"]];
summary.getRange("H6").format.font = { name: fontFamily, size: 11, bold: true, color: "#17365D" };
summary.getRange("H7").values = [["At N=1024, 1x256 completes in 1,302 cycles versus 16,422 cycles for 16x16 (12.61x speedup)."]];
summary.getRange("H8").values = [["For N<=16 all shapes use one effective column tile and have the same 294-cycle latency."]];
summary.getRange("H9").values = [["The elongated array sustains 201.34 MAC/cycle at N=1024; 16x16 sustains 15.96 MAC/cycle."]];
summary.getRange("H10").values = [["Input-rate curves are unconstrained demand, not results from a WDATA bandwidth limiter."]];
summary.getRange("H7:H10").format = { font: { name: fontFamily, size: 10, color: "#333333" }, wrapText: true };
summary.getRange("H:H").format.columnWidth = 68;

function addLineChart(sourceRange, positionStart, positionEnd, title, yTitle, numberFormat) {
  const chart = summary.charts.add("line", sourceRange);
  chart.title = title;
  chart.titleTextStyle.fontSize = 12;
  chart.titleTextStyle.typeface = fontFamily;
  chart.legend = { position: "top", textStyle: { typeface: fontFamily, fontSize: 10 } };
  chart.xAxis = { axisType: "textAxis", textStyle: { typeface: fontFamily, fontSize: 10 } };
  chart.yAxis = {
    numberFormatCode: numberFormat,
    numberFormatSourceLinked: false,
    textStyle: { typeface: fontFamily, fontSize: 10 },
  };
  chart.xAxis.title.text = "N";
  chart.yAxis.title.text = yTitle;
  chart.setPosition(positionStart, positionEnd);
  chart.series.items.forEach((series, index) => {
    series.line = { fill: colors[index], style: "solid", width: 2 };
  });
  return chart;
}

addLineChart(chartData.getRange("A1:F8"), "A14", "H30", "Cycles vs N", "Cycles", "#,##0");
addLineChart(chartData.getRange("A12:F19"), "I14", "P30", "MAC throughput vs N", "MAC/cycle", "0.0");
addLineChart(chartData.getRange("A23:F30"), "A32", "H48", "End-to-end utilization vs N", "Utilization", "0%");
addLineChart(chartData.getRange("A34:F41"), "I32", "P48", "Unconstrained input demand vs N", "FP16 words/cycle", "0.0");
addLineChart(chartData.getRange("A45:F52"), "A50", "H66", "Speedup relative to 16x16", "Speedup", "0.0x");

summary.getRange("A2:P66").format.verticalAlignment = "center";

workbook.recalculate();

await fs.mkdir(previewDir, { recursive: true });
for (const sheetName of ["Summary", "Chart Data", "Data"]) {
  const preview = await workbook.render({ sheetName, autoCrop: "all", scale: 1, format: "png" });
  await fs.writeFile(`${previewDir}/${sheetName.replace(/ /g, "_")}.png`, new Uint8Array(await preview.arrayBuffer()));
}

const summaryInspect = await workbook.inspect({
  kind: "table",
  range: "Summary!A2:P11",
  include: "values,formulas",
  tableMaxRows: 12,
  tableMaxCols: 16,
});
console.log(summaryInspect.ndjson);

const errorInspect = await workbook.inspect({
  kind: "match",
  searchTerm: "#REF!|#DIV/0!|#VALUE!|#NAME\\?|#N/A|#NUM!|#NULL!|#SPILL!|#CALC!",
  options: { useRegex: true, maxResults: 100 },
  summary: "final formula error scan",
});
console.log(errorInspect.ndjson);

const output = await SpreadsheetFile.exportXlsx(workbook);
await output.save(outputPath);

const savedBlob = await FileBlob.load(outputPath);
const reopened = await SpreadsheetFile.importXlsx(savedBlob);
const drawingInspect = await reopened.inspect({
  kind: "drawing",
  sheetId: "Summary",
  maxChars: 6000,
});
console.log(drawingInspect.ndjson);
const reopenedPreview = await reopened.render({
  sheetName: "Summary",
  autoCrop: "all",
  scale: 1,
  format: "png",
});
await fs.writeFile(`${previewDir}/Summary_reopened.png`, new Uint8Array(await reopenedPreview.arrayBuffer()));
console.log(`OUTPUT=${outputPath}`);
