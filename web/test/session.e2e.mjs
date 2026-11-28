// Headless end-to-end check of the Direct Play chain layer against a local
// gnodev running the Tesse arena:
//   1. a master wallet (gnodev's public test1 key) authorizes a fresh session
//      key with MsgCreateSession scoped to the arena realm (what Adena does),
//   2. the SESSION key creates a match and plays moves as the master,
//   3. out-of-scope calls are refused by the chain.
// Run: gnodev with the arena, then `npm run test:session`.
import assert from "node:assert/strict";
import { GnoWallet, secp256k1PubKeyToAny } from "@gnolang/gno-js-client";
import { TransactionEndpoint } from "@gnolang/tm2-js-client";
import {
  NETWORKS, REALM, SESSION_SECONDS, SESSION_SPEND_LIMIT, createMatchArgs, getMatch, newSessionKeyHex, playMove, fortify,
  provider, sessionCall, sessionWalletFromHex,
} from "../src/chain.js";

const net = NETWORKS.local;
const TEST1 =
  "source bonus chronic canvas draft south burst lottery vacant surface solve popular case indicate oppose farm nothing bullet exhibit title speed wink action roast";

const prov = await provider(net);
const master = await GnoWallet.fromMnemonic(TEST1);
master.connect(prov);
const masterAddr = await master.getAddress();

const session = await sessionWalletFromHex(newSessionKeyHex());
const sessionAddr = await session.getAddress();
console.log("master", masterAddr, "session", sessionAddr);

// 1. Authorize the session key (the one Adena signature in the real app).
const pub = await session.getSigner().getPublicKey();
await master.createSession(
  secp256k1PubKeyToAny(pub),
  BigInt(Math.floor(Date.now() / 1000) + 3600),
  SESSION_SPEND_LIMIT,
  [`vm/exec:${REALM}`],
  TransactionEndpoint.BROADCAST_TX_COMMIT,
  BigInt(SESSION_SECONDS), // never 0: see createSessionMessage in chain.js
  { gas_wanted: 5_000_000n, gas_fee: "100000ugnot" },
);
const info = await prov.getSession(masterAddr, sessionAddr);
assert.deepEqual(info.allow_paths, [`vm/exec:${REALM}`]);
console.log("session created; account", info.account_number, "seq", info.sequence);

// 2. The session key creates a match and moves, as the master.
const created = await sessionCall(prov, session, masterAddr, "CreateMatch", createMatchArgs(100));
const id = /"(\d+)"/.exec(atob(created.deliver_tx.ResponseBase.Data))?.[1];
assert.ok(id, "CreateMatch returned an id");
let m = await getMatch(net, id);
assert.equal(m.Player1, masterAddr, "the realm sees the master, not the session key");
console.log("match", id, "P1 =", m.Player1);

console.log("waiting for an opponent: run `JoinMatch` from another key, e.g. tx.sh coach JoinMatch", id, "1 0 \"\"");
for (let i = 0; i < 120 && !m.Player2; i++) {
  await new Promise((r) => setTimeout(r, 1000));
  m = await getMatch(net, id);
}
assert.ok(m.Player2, "an opponent joined");

await playMove(prov, session, masterAddr, id, 0, 2, 1, 2);
m = await getMatch(net, id);
assert.equal(m.TurnCount, 1);
assert.equal(m.Turn, 2);
assert.equal(m.Grid[2 * 5 + 1], 2, "P1 unit now at (1,2)");
assert.equal(m.P1Score, 1, "territory banked");
console.log("session-signed PlayMove OK; P1Score =", m.P1Score);

// 3. Out-of-scope: a session-signed call to another realm is refused.
await assert.rejects(
  (async () => {
    session.connect(prov);
    const { MsgCall, MsgEndpoint, decodeTxMessages } = await import("@gnolang/gno-js-client");
    const sAddr = await session.getAddress();
    const inf = await prov.getSession(masterAddr, sAddr);
    const tx = {
      messages: [{ type_url: MsgEndpoint.MSG_CALL, value: MsgCall.encode({ caller: masterAddr, send: "", max_deposit: "", pkg_path: "gno.land/r/demo/counter", func: "Increment", args: [] }).finish() }],
      fee: { gas_wanted: 5_000_000n, gas_fee: "10000ugnot" }, signatures: [], memo: "",
    };
    const signed = await session.signTransaction(tx, decodeTxMessages, { accountNumber: String(inf.account_number), sequence: String(inf.sequence) });
    signed.signatures[0].session_addr = sAddr;
    return session.sendTransaction(signed, TransactionEndpoint.BROADCAST_TX_COMMIT);
  })(),
  "out-of-scope call must be rejected",
);
console.log("out-of-scope call rejected by the chain");
console.log("ALL OK");
