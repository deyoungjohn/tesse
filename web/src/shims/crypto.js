// Browser shim for the one Node "crypto" call in @gnolang/tm2-js-client
// (randomFillSync, used for mnemonic entropy): back it with Web Crypto.
export default {
  randomFillSync(array) {
    return globalThis.crypto.getRandomValues(array);
  },
};
