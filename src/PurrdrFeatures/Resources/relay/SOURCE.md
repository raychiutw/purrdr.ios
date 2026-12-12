# jose 6.2.15(中繼程式內的憑證驗證)

- 打包進 `index.js`:purrdr.server 的 `relay/` 以 `jose` 驗憑證(`jwtVerify`、`importJWK`),`npm run build:relay` 連同它一起 minify。
- 來源:<https://registry.npmjs.org/jose/-/jose-6.2.15.tgz>;專案 <https://github.com/panva/jose>。版本以 purrdr.server 的 `package.json` 為準(`scripts/sync-purrdr-relay.sh` 同步時核對)。
- 授權:MIT,全文在同資料夾 `LICENSE`(Copyright (c) 2018 Filip Skokan)。
- `index.js`、`manifest.json`、`VERSION` 由 `scripts/sync-purrdr-relay.sh` 產生,不要手改;其餘 purrdr-relay 本身的程式是 Purrdr 自己的。
