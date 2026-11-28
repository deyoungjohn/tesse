// @gnolang/tm2-js-client and gno-js-client call Node's global Buffer for
// base64 (e.g. when encoding a transaction). Provide it in the browser.
export { Buffer } from "buffer";
