// chain.js: everything the Direct Play board needs from the chain.
//
// Flow (one wallet popup per match):
//   1. A fresh session key is generated in the browser (sessionStorage only).
//   2. The player signs ONE Adena transaction holding two messages:
//      MsgCreateSession (authorizes the session key, scoped to the Tesse
//      arena realm only, with an expiry and a small spend cap for gas) and
//      CreateMatch / JoinMatch.
//   3. Every move is then signed silently by the session key "as" the player.
//      The chain authenticates it as the master account, enforces the scope
//      and spend cap, and the realm sees the player's own address. No dust
//      funding, nothing to sweep back.
import {
  GnoJSONRPCProvider,
  GnoWallet,
  MsgCall,
  MsgEndpoint,
  decodeTxMessages,
  secp256k1PubKeyToAny,
} from "@gnolang/gno-js-client";
import { TransactionEndpoint } from "@gnolang/tm2-js-client";

export const REALM = "gno.land/r/nym-tesse001/tesse/v0";

// Match IDs are seqid strings in Crockford base32 ("0000009", "000000a", ...;
// 13 upper-case characters for very large IDs), not plain numbers.
export const MATCH_ID_RE = /^[0-9a-zA-Z]{1,20}$/;
const ID = "[0-9a-zA-Z]{1,20}";

export const NETWORKS = {
  onyx: { chainId: "onyx-1", rpc: "https://rpc.onyx.testnets.gno.land:443", web: "https://onyx.testnets.gno.land" },
  local: { chainId: "dev", rpc: "http://127.0.0.1:26657", web: "http://127.0.0.1:8888" },
};

// Gas: CreateMatch measured ~10.1M, a move ~7.3-7.9M on gnodev (gas price
// 1ugnot / 1000 gas on Onyx). Generous limits, small fees.
export const MOVE_GAS = { wanted: 14_000_000n, fee: "14000ugnot" };
export const SETUP_GAS = { wanted: 25_000_000, fee: "25000ugnot" };
// The cap covers gas AND storage deposits: creating a match locks ~0.52 GNOT
// of storage (refunded later to whoever prunes it), so budget per match is
// ~0.7 GNOT. 10 GNOT is about 14 matches per session.
export const SESSION_SPEND_LIMIT = "10000000ugnot";
export const SESSION_HOURS = 6;
export const SESSION_SECONDS = SESSION_HOURS * 3600;

// ---------------------------------------------------------------------------
// Session key (lives only in this tab's sessionStorage)

const KEY_STORAGE = "tesse.sessionKey";

function hex(bytes) {
  return Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
}

function unhex(s) {
  const out = new Uint8Array(s.length / 2);
  for (let i = 0; i < out.length; i++) out[i] = parseInt(s.substr(i * 2, 2), 16);
  return out;
}

export async function sessionWalletFromHex(privHex) {
  return GnoWallet.fromPrivateKey(unhex(privHex));
}

export function newSessionKeyHex() {
  const k = new Uint8Array(32);
  globalThis.crypto.getRandomValues(k);
  return hex(k);
}

export function loadSessionKey(storage) {
  return storage?.getItem(KEY_STORAGE) || null;
}

export function saveSessionKey(storage, privHex) {
  storage?.setItem(KEY_STORAGE, privHex);
}

export function wipeSessionKey(storage) {
  storage?.removeItem(KEY_STORAGE);
}

// ---------------------------------------------------------------------------
// Setup transaction (signed once by the player's wallet)

/** The Adena DoContract message that authorizes the session key. */
export async function createSessionMessage(master, sessionWallet, nowSeconds) {
  const pub = await sessionWallet.getSigner().getPublicKey();
  const anyKey = secp256k1PubKeyToAny(pub);
  return {
    type: MsgEndpoint.MSG_CREATE_SESSION,
    value: {
      creator: master,
      session_key: { type_url: anyKey.type_url, value: Array.from(anyKey.value) },
      expires_at: nowSeconds + SESSION_SECONDS,
      allow_paths: [`vm/exec:${REALM}`],
      spend_limit: SESSION_SPEND_LIMIT,
      // Non-zero on purpose: the chain's amino JSON omits a zero spend_period
      // from the sign bytes while some JS encoders write "0", which breaks the
      // signature. A period equal to the session lifetime is a lifetime cap.
      spend_period: SESSION_SECONDS,
    },
  };
}

/** An Adena DoContract MsgCall message. */
export function callMessage(caller, func, args) {
  return {
    type: MsgEndpoint.MSG_CALL,
    value: { caller, send: "", max_deposit: "", pkg_path: REALM, func, args: args.map(String) },
  };
}

// CreateMatch(mode, stance, delegate, timeoutBlocks): Direct Play, no delegate.
export const createMatchArgs = (timeoutBlocks = 100) => ["0", "0", "", String(timeoutBlocks)];
// JoinMatch(matchID, mode, stance, delegate)
export const joinMatchArgs = (id) => [id, "0", "0", ""];

// ---------------------------------------------------------------------------
// Session-signed moves

export async function provider(net) {
  return GnoJSONRPCProvider.create(net.rpc);
}

/**
 * Signs and broadcasts a realm call with the session key on behalf of master.
 * Mirrors gnokey's `-master`: sign with the SESSION account's number/sequence,
 * the message caller is the master, and the signature carries session_addr.
 */
export async function sessionCall(prov, sessionWallet, master, func, args) {
  sessionWallet.connect(prov);
  const sessionAddr = await sessionWallet.getAddress();
  const info = await prov.getSession(master, sessionAddr);

  const tx = {
    messages: [
      {
        type_url: MsgEndpoint.MSG_CALL,
        value: MsgCall.encode({
          caller: master,
          send: "",
          max_deposit: "",
          pkg_path: REALM,
          func,
          args: args.map(String),
        }).finish(),
      },
    ],
    fee: { gas_wanted: MOVE_GAS.wanted, gas_fee: MOVE_GAS.fee },
    signatures: [],
    memo: "",
  };
  const signed = await sessionWallet.signTransaction(tx, decodeTxMessages, {
    accountNumber: String(info.account_number ?? "0"),
    sequence: String(info.sequence ?? "0"),
  });
  signed.signatures[signed.signatures.length - 1].session_addr = sessionAddr;
  return sessionWallet.sendTransaction(signed, TransactionEndpoint.BROADCAST_TX_COMMIT);
}

export const playMove = (prov, w, master, id, fx, fy, tx, ty) =>
  sessionCall(prov, w, master, "PlayMove", [id, fx, fy, tx, ty]);
export const fortify = (prov, w, master, id, x, y) => sessionCall(prov, w, master, "Fortify", [id, x, y]);

// ---------------------------------------------------------------------------
// Reads (free queries)

async function abciQuery(net, path, data) {
  const res = await fetch(net.rpc, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({
      jsonrpc: "2.0",
      id: 1,
      method: "abci_query",
      params: { path, data: btoa(unescape(encodeURIComponent(data))) },
    }),
  });
  const body = await res.json();
  const rb = body?.result?.response?.ResponseBase;
  if (!rb) throw new Error("bad RPC response");
  if (rb.Error) throw new Error(rb.Log || "query failed");
  return rb.Data ? decodeURIComponent(escape(atob(rb.Data))) : "";
}

/** Returns the arena's value copy of a match as a plain object. */
export async function getMatch(net, id) {
  if (!MATCH_ID_RE.test(id)) throw new Error("bad match id");
  const raw = await abciQuery(net, "vm/qeval_json", `${REALM}.GetMatch("${id}")`);
  return parseMatch(JSON.parse(raw));
}

export async function chainHeight(net) {
  const res = await fetch(net.rpc + "/status");
  const body = await res.json();
  return Number(body.result.sync_info.latest_block_height);
}

// --- Amino JSON TypedValue decoding (qeval_json) ---------------------------

const MATCH_FIELDS = [
  "ID", "Player1", "Player2", "Player1Delegate", "Player2Delegate", "Player1Mode", "Player2Mode",
  "Player1Stance", "Player2Stance", "Turn", "TurnCount", "MaxTurns", "P1FortCooldown", "P2FortCooldown",
  "P1Score", "P2Score", "LastMoveHeight", "TimeoutBlocks", "Grid", "Winner", "WinReason",
];

function b64bytes(s) {
  return Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
}

const isStringType = (t) =>
  (t?.["@type"] === "/gno.PrimitiveType" && t.value === "16") ||
  (t?.["@type"] === "/gno.RefType" && t.ID === ".uverse.address");

// prim decodes one Amino-JSON TypedValue. Zero values carry neither V nor N.
function prim(tv) {
  if (tv?.V?.["@type"] === "/gno.StringValue") return tv.V.value;
  if (tv?.N !== undefined) {
    const b = b64bytes(tv.N); // little-endian
    let v = 0n;
    for (let i = b.length - 1; i >= 0; i--) v = (v << 8n) | BigInt(b[i]);
    return Number(v);
  }
  return isStringType(tv?.T) ? "" : 0;
}

export function parseMatch(json) {
  const fields = json.results[0].V.Fields;
  if (!fields || fields.length !== MATCH_FIELDS.length) throw new Error("unexpected Match layout");
  const m = {};
  MATCH_FIELDS.forEach((name, i) => {
    if (name === "Grid") {
      const av = fields[i].V || {};
      m.Grid = av.Data ? Array.from(b64bytes(av.Data)) : (av.List || []).map(prim);
      while (m.Grid.length < 25) m.Grid.push(0);
    } else {
      m[name] = prim(fields[i]);
    }
  });
  return m;
}

/**
 * Legal moves for the player to move, parsed from the realm's machine-readable
 * "Legal moves" block (the same surface AI agents read via gno_render).
 */
export async function legalMoves(net, id) {
  if (!MATCH_ID_RE.test(id)) throw new Error("bad match id");
  const md = await abciQuery(net, "vm/qrender", `${REALM}:match/${id}`);
  const out = [];
  for (const m of md.matchAll(new RegExp(`PlayMove\\("(${ID})", (\\d), (\\d), (\\d), (\\d)\\)`, "g"))) {
    if (m[1] === id) out.push({ fx: +m[2], fy: +m[3], tx: +m[4], ty: +m[5], fortify: false });
  }
  for (const m of md.matchAll(new RegExp(`Fortify\\("(${ID})", (\\d), (\\d)\\)`, "g"))) {
    if (m[1] === id) out.push({ fx: +m[2], fy: +m[3], tx: +m[2], ty: +m[3], fortify: true });
  }
  return out;
}

/** Adena DoContract message that revokes the session key early. */
export async function revokeSessionMessage(master, sessionWallet) {
  const anyKey = secp256k1PubKeyToAny(await sessionWallet.getSigner().getPublicKey());
  return {
    type: MsgEndpoint.MSG_REVOKE_SESSION,
    value: { creator: master, session_key: { type_url: anyKey.type_url, value: Array.from(anyKey.value) } },
  };
}

/** Finds a CreateMatch result id in any tx result shape (events or return data). */
export function extractMatchId(result) {
  const s = JSON.stringify(result, (_, v) => (typeof v === "bigint" ? v.toString() : v));
  const ev = new RegExp(`"MatchCreated"[^\\]]*?"key":"id","value":"(${ID})"`).exec(s);
  if (ev) return ev[1];
  const data = result?.deliver_tx?.ResponseBase?.Data ?? result?.data?.deliver_tx?.ResponseBase?.Data ??
    result?.tx_result?.ResponseBase?.Data;
  if (data) {
    const m = new RegExp(`\\("(${ID})" string\\)`).exec(atob(data));
    if (m) return m[1];
  }
  return null;
}

/** The realm's own reason for a rejected transaction, e.g. "fortify on cooldown". */
export function friendlyError(e) {
  const text = [e?.log, e?.data?.log, e?.data?.error, e?.message, typeof e === "string" ? e : ""].filter(Boolean).join("\n");
  const m = /VM panic: ([^\n]+)/.exec(text) || /panic: ([^\n]+)/.exec(text) || /Data: errors\.FmtError\{format:"([^"]+)"/.exec(text);
  if (m) return m[1].trim();
  if (/session not allowed|SessionNotAllowed/.test(text)) return "the session key is not allowed to do that (expired, out of scope or over its gas cap)";
  return e?.message || String(e);
}

/** Polls the RPC until a transaction (base64 or hex hash) is in a block. */
export async function waitForTx(net, hash, timeoutMs = 45000) {
  const b64 = /^[0-9a-fA-F]{64}$/.test(hash)
    ? btoa(String.fromCharCode(...hash.match(/../g).map((h) => parseInt(h, 16))))
    : hash;
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const res = await fetch(net.rpc, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tx", params: { hash: b64 } }),
    }).then((r) => r.json()).catch(() => null);
    if (res?.result) return res.result;
    await new Promise((r) => setTimeout(r, 1000));
  }
  throw new Error("transaction not found in a block yet; check gnoweb in a moment");
}

/** True when the chain refused a session-signed tx because of the session (expired, scope, budget). */
export function isSessionRefusal(e) {
  const text = [e?.log, e?.message, String(e)].filter(Boolean).join("\n");
  return /session not allowed|SessionNotAllowed|session (has )?expired|spend limit|ObjectNotFound|session[^\n]*not found|not found[^\n]*session/i.test(text);
}

/** Remaining session budget in ugnot, or null if unknown. */
export async function sessionBudget(prov, master, sessionWallet) {
  try {
    const info = await prov.getSession(master, await sessionWallet.getAddress());
    const lim = parseInt(String(info.spend_limit || "0"), 10);
    const used = parseInt(String(info.spend_used || "0"), 10);
    return { limit: lim, used, left: Math.max(0, lim - used), expiresAt: Number(info.expires_at || 0) };
  } catch {
    return null;
  }
}

/** House Bot level a match requested at creation: 0 none, 1 Easy, 2 Medium, 3 Hard. */
export async function botLevel(net, id) {
  if (!MATCH_ID_RE.test(id)) return 0;
  const out = await abciQuery(net, "vm/qeval", `${REALM}.BotLevel("${id}")`);
  const m = /^\((\d+) uint8\)/.exec(out);
  return m ? Number(m[1]) : 0;
}

export const BOT_LEVEL_NAMES = ["", "Easy", "Medium", "Hard"];

// ---------------------------------------------------------------------------
// Seats and the fair coin flip (commit-reveal, see seats.gno in the realm)

/** A fresh 32-byte random secret (hex) and its commitment hex(sha256(secret)). */
export async function newCoinSecret() {
  const b = new Uint8Array(32);
  globalThis.crypto.getRandomValues(b);
  const secret = hex(b);
  const digest = await globalThis.crypto.subtle.digest("SHA-256", new TextEncoder().encode(secret));
  return { secret, commit: hex(new Uint8Array(digest)) };
}

async function evalExpr(net, expr) {
  return abciQuery(net, "vm/qeval", `${REALM}.${expr}`);
}

/** {pending, creatorSeat, side} for a match. */
export async function seatInfo(net, id) {
  if (!MATCH_ID_RE.test(id)) return { pending: false, creatorSeat: 0, side: 1 };
  const [p, c, s] = await Promise.all([
    evalExpr(net, `CoinPending("${id}")`),
    evalExpr(net, `CreatorSeat("${id}")`),
    evalExpr(net, `SidePreference("${id}")`),
  ]);
  const num = (out) => Number((/^\((\d+) uint8\)/.exec(out) || [0, 0])[1]);
  return { pending: /^\(true bool\)/.test(p), creatorSeat: num(c), side: num(s) };
}
