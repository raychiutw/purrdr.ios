# pele 1.13.0(Mermaid 繪製)

- 檔案:`pele.global.js`,733,670 bytes,原樣取自 npm 套件 `pele@1.13.0`。
- 來源:<https://registry.npmjs.org/pele/-/pele-1.13.0.tgz>(`package/dist/pele.global.js`);專案 <https://github.com/obsidianmd/pele>。
- 完整性：npm `dist.integrity` 為 `sha512-Ie8UKY9x00MsuR3jO6AzUwzK2Z6MIV3Tf4EDdITiuk8Uaz8K7g0R082WqsqNaSU8DdgkrRvZThzhit83mi/uiw==`,與下載的 tarball 相符。
- 授權:MIT,全文在同資料夾 `LICENSE`(Copyright (c) 2026 kepano)。
- 用法:`MermaidEngine` 在 `JSContext` 載入並呼叫 `pele.render`(`images: false`、`links: false`,字寬由 Core Text 量),輸出的 SVG 由 `MermaidDrawing.parse`(核心)轉成繪製指令，再由 `MermaidRenderer` 畫成 Core Graphics(#771)。
