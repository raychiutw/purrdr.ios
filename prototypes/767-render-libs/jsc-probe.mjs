// PROTOTYPE(#767,可丟):在 JavaScriptCore(Bun 內建的 JSC)上,模擬 iOS JSContext 沒有 DOM 的環境,
// 跑 pele／highlight.js／Prism／Temml／KaTeX,量時間並把輸出寫到 out/。
// 執行:bash fetch-libs.sh && bun jsc-probe.mjs;關 JIT 比照 iOS:BUN_JSC_useJIT=0 bun jsc-probe.mjs
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const libs = join(here, '.libs');
const outDir = join(here, 'out');
mkdirSync(outDir, { recursive: true });

// iOS JSContext 沒有這些全域;以同名參數遮蔽成 undefined,讓套件只看得到純 ECMAScript。
const hiddenGlobals = ['window', 'document', 'navigator', 'self', 'OffscreenCanvas', 'process', 'require',
  'module', 'exports', 'define', 'setTimeout', 'setInterval', 'queueMicrotask', 'fetch', 'XMLHttpRequest',
  'Bun', 'Buffer', 'TextEncoder', 'TextDecoder', 'requestAnimationFrame', 'performance'];

const loadTimings = {};
function loadLikeJSContext(relativePath, exportName) {
  const source = readFileSync(join(libs, relativePath), 'utf8');
  const start = performance.now();
  const factory = new Function(...hiddenGlobals, `${source}\n;return ${exportName};`);
  const library = factory(...hiddenGlobals.map(() => undefined));
  loadTimings[exportName] = +(performance.now() - start).toFixed(2);
  return library;
}

function timeIt(label, iterations, body) {
  const first = performance.now();
  let result = body();
  const firstMs = performance.now() - first;
  const start = performance.now();
  for (let i = 1; i < iterations; i++) { result = body(); }
  const avgMs = iterations > 1 ? (performance.now() - start) / (iterations - 1) : firstMs;
  return { label, firstMs: +firstMs.toFixed(2), avgMs: +avgMs.toFixed(3), result };
}

const report = {
  engine: `Bun ${Bun.version} (JavaScriptCore)`,
  jitDisabled: process.env.BUN_JSC_useJIT === '0',
  globalsSeenByHost: { document: typeof globalThis.document, OffscreenCanvas: typeof globalThis.OffscreenCanvas },
  results: [],
};

// ---- pele(Mermaid)----
const pele = loadLikeJSContext('pele/dist/pele.global.js', 'pele');
const diagrams = {
  flowchart: 'flowchart LR\n  A[手機 App] -->|HTTPS| B(主機服務)\n  A -->|SSH 橋接| B\n  B --> C{herdr}\n  C -->|事件| D[(事件日誌)]',
  sequence: 'sequenceDiagram\n  participant P as Phone\n  participant H as Host\n  P->>H: subscribe(fromSeq: 42)\n  H-->>P: events 42..60\n  H-->>P: approval request\n  P->>H: allow once',
  classDiagram: 'classDiagram\n  class Transport {\n    +send(Request) Response\n  }\n  Transport <|-- HTTPSTransport\n  Transport <|-- SSHBridge\n  Transport <|-- DemoTransport',
  state: 'stateDiagram-v2\n  [*] --> Idle\n  Idle --> Working: prompt\n  Working --> Waiting: needs approval\n  Waiting --> Working: allow\n  Working --> Done\n  Done --> [*]',
  er: 'erDiagram\n  HOST ||--o{ PANE : has\n  PANE ||--o{ EVENT : logs',
  gantt: 'gantt\n  title 0.56\n  dateFormat YYYY-MM-DD\n  section App\n  列表重做 :a1, 2026-12-01, 10d\n  上色數學 :after a1, 5d',
  pie: 'pie title 連線方式\n  "HTTPS" : 60\n  "SSH" : 40',
  mindmap: 'mindmap\n  root((聊天))\n    上色\n    數學\n    Mermaid\n    HTML',
  xychart: 'xychart-beta\n  title "延遲"\n  x-axis [a, b, c, d]\n  y-axis "ms" 0 --> 100\n  bar [10, 40, 25, 80]\n  line [10, 40, 25, 80]',
};

// iOS 上的 measurer 會是 Swift 區塊(CTLine 量寬);這裡用固定寬度示範回呼路徑與呼叫次數。
let measurerCalls = 0;
const hostMeasurer = {
  width(text, size, style) {
    measurerCalls++;
    let units = 0;
    for (const ch of text) { units += ch.codePointAt(0) > 0x2e80 ? 1.0 : 0.55; }
    return units * size * ((style & 1) ? 1.06 : 1);
  },
};

const svgFeatures = (svg) => ({
  bytes: svg.length,
  styleTag: (svg.match(/<style/g) || []).length,
  cssVariables: (svg.match(/var\(--/g) || []).length,
  foreignObject: (svg.match(/<foreignObject/g) || []).length,
  textNodes: (svg.match(/<text/g) || []).length,
  markers: (svg.match(/<marker/g) || []).length,
  classAttrs: (svg.match(/ class="/g) || []).length,
});

for (const [name, source] of Object.entries(diagrams)) {
  for (const [measurerName, measurer] of [['builtinMetrics', undefined], ['hostCallback', hostMeasurer]]) {
    measurerCalls = 0;
    try {
      const timed = timeIt(`pele ${name} (${measurerName})`, 20, () => pele.render(source, measurer ? { measurer } : {}));
      const rendered = timed.result;
      if (measurerName === 'hostCallback') {
        writeFileSync(join(outDir, `pele-${name}.svg`), rendered.svg);
      }
      report.results.push({ label: timed.label, firstMs: timed.firstMs, avgMs: timed.avgMs,
        size: `${Math.round(rendered.width)}x${Math.round(rendered.height)}`, measurerCallsPerRender: measurerCalls / 20,
        svg: svgFeatures(rendered.svg) });
    } catch (error) {
      report.results.push({ label: `pele ${name} (${measurerName})`, error: String(error) });
    }
  }
}

// ---- highlight.js ----
const hljs = loadLikeJSContext('highlightjs-cdn-assets/highlight.min.js', 'hljs');
const swiftSample = 'struct Pane: Identifiable {\n  let id: String\n  var title: String? // 可能沒有\n  func send(_ keys: [Key]) async throws -> Int { 42 }\n}';
const tsSample = 'export async function render(source: string): Promise<string> {\n  const { svg } = pele.render(source);\n  return `<div>${svg}</div>`;\n}';
{
  const timed = timeIt('hljs swift', 50, () => hljs.highlight(swiftSample, { language: 'swift' }).value);
  report.results.push({ label: timed.label, firstMs: timed.firstMs, avgMs: timed.avgMs, languages: hljs.listLanguages().length, sample: timed.result.slice(0, 160) });
  // 不經 NSAttributedString 的 HTML 匯入(要主執行緒、慢):把 span 轉成 (scope, 位置, 長度),Swift 端直接套屬性。
  const decodeEntities = (text) => text.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#x27;/g, "'").replace(/&amp;/g, '&');
  const spansToRanges = (html) => {
    const ranges = []; const openScopes = []; let plain = '';
    for (const piece of html.split(/(<span class="[^"]*">|<\/span>)/)) {
      if (piece.startsWith('<span')) { openScopes.push({ scope: piece.slice(13, -2), start: plain.length }); }
      else if (piece === '</span>') { const open = openScopes.pop(); ranges.push({ scope: open.scope, start: open.start, length: plain.length - open.start }); }
      else { plain += decodeEntities(piece); }
    }
    return { plain, ranges };
  };
  const converted = spansToRanges(hljs.highlight(swiftSample, { language: 'swift' }).value);
  report.results.push({ label: 'hljs spans→ranges', plainMatchesSource: converted.plain === swiftSample, rangeCount: converted.ranges.length, scopes: [...new Set(converted.ranges.map((range) => range.scope))].join(',') });
  const auto = timeIt('hljs auto-detect', 20, () => hljs.highlightAuto(tsSample).language);
  report.results.push({ label: auto.label, firstMs: auto.firstMs, avgMs: auto.avgMs, detected: auto.result });
}

// ---- Prism ----
const Prism = loadLikeJSContext('prismjs/prism.js', 'Prism');
{
  const timed = timeIt('prism javascript', 50, () => Prism.highlight(tsSample, Prism.languages.javascript, 'javascript'));
  report.results.push({ label: timed.label, firstMs: timed.firstMs, avgMs: timed.avgMs, bundledLanguages: Object.keys(Prism.languages).filter((key) => typeof Prism.languages[key] === 'object').length, sample: timed.result.slice(0, 160) });
}

// ---- 數學:LaTeX → MathML ----
const texSamples = ['e^{i\\pi} + 1 = 0', '\\int_0^\\infty e^{-x^2}\\,dx = \\frac{\\sqrt{\\pi}}{2}', '\\begin{pmatrix} a & b \\\\ c & d \\end{pmatrix}', 'O(n \\log n)'];
const temml = loadLikeJSContext('temml/dist/temml.min.js', 'temml');
const katex = loadLikeJSContext('katex/dist/katex.min.js', 'katex');
for (const [index, tex] of texSamples.entries()) {
  const temmlTimed = timeIt(`temml #${index}`, 50, () => temml.renderToString(tex, { displayMode: true }));
  const katexTimed = timeIt(`katex(mathml) #${index}`, 50, () => katex.renderToString(tex, { output: 'mathml', displayMode: true }));
  writeFileSync(join(outDir, `math-${index}-temml.html`), temmlTimed.result);
  writeFileSync(join(outDir, `math-${index}-katex.html`), katexTimed.result);
  report.results.push({ label: temmlTimed.label, avgMs: temmlTimed.avgMs, bytes: temmlTimed.result.length });
  report.results.push({ label: katexTimed.label, avgMs: katexTimed.avgMs, bytes: katexTimed.result.length });
}

// pele 的 math 解析器:回 html 會以 foreignObject 放進 SVG,只有 WebKit 畫得出來。
{
  const withMath = 'flowchart LR\n  A["$$x^2$$"] --> B["$$\\\\frac{a}{b}$$"]';
  try {
    const rendered = pele.render(withMath, { measurer: hostMeasurer, math: (tex, size) => ({ html: temml.renderToString(tex), width: tex.length * size * 0.6, height: size * 1.6 }) });
    writeFileSync(join(outDir, 'pele-flowchart-math.svg'), rendered.svg);
    report.results.push({ label: 'pele flowchart + math resolver(temml)', svg: svgFeatures(rendered.svg) });
  } catch (error) {
    report.results.push({ label: 'pele flowchart + math resolver(temml)', error: String(error) });
  }
}

const reportName = report.jitDisabled ? 'report-nojit.json' : 'report-jit.json';
writeFileSync(join(outDir, reportName), JSON.stringify(report, null, 2));
for (const row of report.results) {
  console.log(row.error ? `${row.label}: ERROR ${row.error}` : `${row.label}: first=${row.firstMs ?? '-'}ms avg=${row.avgMs ?? '-'}ms ${row.svg ? JSON.stringify(row.svg) : ''}${row.measurerCallsPerRender !== undefined ? ` measurerCalls=${row.measurerCallsPerRender}` : ''}${row.detected ? ` detected=${row.detected}` : ''}`);
}
report.loadTimingsMs = loadTimings;
writeFileSync(join(outDir, reportName), JSON.stringify(report, null, 2));
console.log(JSON.stringify({ loadTimingsMs: loadTimings, engine: report.engine, jitDisabled: report.jitDisabled, globalsSeenByHost: report.globalsSeenByHost }));
