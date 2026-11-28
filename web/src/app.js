// Tesse Direct Play board. See chain.js for the session-key flow.
import {
  NETWORKS, REALM, SESSION_SECONDS, callMessage, chainHeight, createMatchArgs, createSessionMessage, extractMatchId,
  fortify, friendlyError, getMatch, joinMatchArgs, legalMoves, loadSessionKey, newSessionKeyHex, playMove, provider,
  revokeSessionMessage, saveSessionKey, sessionCall, sessionWalletFromHex, waitForTx, wipeSessionKey,
} from "./chain.js";

const $ = (id) => document.getElementById(id);
const store = window.sessionStorage;
const META_KEY = "tesse.session";

const params = new URLSearchParams(location.search);
const state = {
  netName: params.get("net") === "local" ? "local" : "onyx",
  matchId: (params.get("match") || "").replace(/\D/g, "").slice(0, 20) || null,
  master: null,
  wallet: null, // session wallet
  prov: null,
  match: null,
  moves: [],
  selected: null,
  height: 0,
  busy: false,
  lastGrid: null,
};
const net = () => NETWORKS[state.netName];

// ---------------------------------------------------------------------------
// UI helpers

let toastTimer;
function toast(msg, isError = false) {
  const t = $("toast");
  t.textContent = msg;
  t.className = "toast" + (isError ? " error" : "");
  t.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => (t.hidden = true), isError ? 7000 : 3500);
}

function short(a) {
  return a ? a.slice(0, 7) + "…" + a.slice(-4) : "";
}

function setBusy(b) {
  state.busy = b;
  for (const id of ["create", "join", "fortify", "connect"]) $(id).disabled = b;
}

async function guarded(fn) {
  if (state.busy) return;
  setBusy(true);
  try {
    await fn();
  } catch (e) {
    console.error(e);
    toast(friendlyError(e), true);
  } finally {
    setBusy(false);
  }
}

// ---------------------------------------------------------------------------
// Wallet + session

async function waitForAdena(ms) {
  const deadline = Date.now() + ms;
  while (!window.adena && Date.now() < deadline) await new Promise((r) => setTimeout(r, 100));
  return !!window.adena;
}

function adena() {
  if (!window.adena) throw new Error("Adena wallet not found. Install it from adena.app and reload.");
  return window.adena;
}

function ok(res, what) {
  if (!res || res.status !== "success") {
    const reason = res?.data ? friendlyError(res.data) : "";
    throw new Error(`${what}: ${reason && reason !== "[object Object]" ? reason : res?.message || res?.type || "rejected"}`);
  }
  return res;
}

async function ensureNetwork(a) {
  const n = await a.GetNetwork();
  if (n?.data?.chainId === net().chainId) return;
  let r = await a.SwitchNetwork(net().chainId);
  if (r?.status !== "success" && r?.type !== "REDUNDANT_CHANGE_REQUEST") {
    ok(await a.AddNetwork({
      chainId: net().chainId,
      chainName: state.netName === "local" ? "Local gnodev" : "Onyx testnet",
      rpcUrl: net().rpc,
    }), "Add network");
    r = await a.SwitchNetwork(net().chainId);
  }
}

async function connectWallet() {
  const a = adena();
  await a.AddEstablish("Tesse");
  await ensureNetwork(a);
  const acc = ok(await a.GetAccount(), "Wallet account");
  state.master = acc.data.address;
  $("connect").textContent = short(state.master);
  await loadExistingSession();
  return a;
}

function loadMeta() {
  try {
    return JSON.parse(store.getItem(META_KEY) || "null");
  } catch {
    return null;
  }
}

async function loadExistingSession() {
  const meta = loadMeta();
  const key = loadSessionKey(store);
  const now = Math.floor(Date.now() / 1000);
  if (key && meta && meta.master === state.master && meta.net === state.netName && meta.expiresAt > now + 60) {
    state.wallet = await sessionWalletFromHex(key);
    return true;
  }
  state.wallet = null;
  return false;
}

function endLocalSession() {
  wipeSessionKey(store);
  store.removeItem(META_KEY);
  state.wallet = null;
}

/**
 * Runs func on the arena. With a live session this is silent; otherwise ONE
 * Adena popup both authorizes a fresh session key and performs the call.
 */
async function arenaCall(func, args) {
  const a = await connectWallet();
  if (state.wallet) {
    return sessionCall(state.prov, state.wallet, state.master, func, args);
  }
  const keyHex = newSessionKeyHex();
  const w = await sessionWalletFromHex(keyHex);
  const now = Math.floor(Date.now() / 1000);
  // commit: true makes Adena wait for the block and return events (it
  // broadcasts in sync mode otherwise, which carries only the hash).
  const res = ok(await a.DoContract({
    messages: [await createSessionMessage(state.master, w, now), callMessage(state.master, func, args)],
    memo: `Tesse: authorize session key + ${func}`,
    commit: true,
  }), func);
  saveSessionKey(store, keyHex);
  store.setItem(META_KEY, JSON.stringify({ master: state.master, net: state.netName, expiresAt: now + SESSION_SECONDS }));
  state.wallet = w;
  const data = res.data ?? res;
  // Fallback: if the wallet returned only a hash, read the result from the chain.
  if (!extractMatchId(data) && data?.hash) {
    toast("Waiting for the transaction to be included…");
    return waitForTx(net(), data.hash);
  }
  return data;
}

// ---------------------------------------------------------------------------
// Lobby

async function createMatch() {
  const res = await arenaCall("CreateMatch", createMatchArgs(Number($("timeout").value)));
  const id = extractMatchId(res);
  if (!id) throw new Error("Match created, but its ID was not found in the result. Check gnoweb.");
  openMatch(id);
  toast(`Match ${id} created. Share the link with your opponent.`);
}

async function joinMatch() {
  await arenaCall("JoinMatch", joinMatchArgs(state.matchId));
  toast("Joined. Good luck!");
  await refresh();
}

function openMatch(id) {
  state.matchId = id;
  const u = new URL(location.href);
  u.searchParams.set("match", id);
  if (state.netName === "local") u.searchParams.set("net", "local");
  history.replaceState(null, "", u);
  show();
}

// ---------------------------------------------------------------------------
// Game

function myNum() {
  const m = state.match;
  if (!m || !state.master) return 0;
  if (m.Player1 === state.master) return 1;
  if (m.Player2 === state.master) return 2;
  return 0;
}

function statusText() {
  const m = state.match;
  const me = myNum();
  if (!m) return "Loading…";
  if (m.Winner) {
    const w = m.Winner === m.Player1 ? 1 : 2;
    const who = me === 0 ? `Player ${w}` : w === me ? "You" : "Your opponent";
    return `<b>${who} won</b> by ${m.WinReason}.`;
  }
  if (!m.Player2) return me === 1 ? "<b>Waiting for an opponent.</b> Share this page's link." : "<b>Open match:</b> join as Player 2.";
  const left = Math.max(0, m.LastMoveHeight + m.TimeoutBlocks - state.height);
  const turn = `Turn ${m.TurnCount + 1} / ${m.MaxTurns}`;
  if (me === m.Turn) return `${turn} · <b>Your move</b> · ${left} blocks left`;
  if (me) return `${turn} · Opponent to move · ${left} blocks left`;
  return `${turn} · Player ${m.Turn} to move · ${left} blocks left`;
}

function drawBoard() {
  const m = state.match;
  const board = $("board");
  board.innerHTML = "";
  if (!m) return;
  const me = myNum();
  const myTurn = me && me === m.Turn && !m.Winner && m.Player2;
  const sel = state.selected;
  const targets = sel ? state.moves.filter((x) => !x.fortify && x.fx === sel.x && x.fy === sel.y) : [];
  const czs = new Set(["2,1", "1,2", "2,2", "3,2", "2,3"]);

  for (let y = 0; y < 5; y++) {
    for (let x = 0; x < 5; x++) {
      const c = m.Grid[y * 5 + x];
      const cell = document.createElement("button");
      cell.className = "cell";
      cell.setAttribute("role", "gridcell");
      cell.setAttribute("aria-label", `(${x},${y})`);
      if (c === 1) cell.classList.add("pillar");
      else if (czs.has(`${x},${y}`)) cell.classList.add("cz");
      if (state.lastGrid && state.lastGrid[y * 5 + x] !== c) cell.classList.add("last");
      cell.innerHTML = `<span class="coord">${x},${y}</span>`;
      if (c >= 2) {
        const owner = c === 2 || c === 4 ? 1 : 2;
        const u = document.createElement("span");
        u.className = `unit p${owner}` + (c >= 4 ? " fort" : "");
        u.textContent = `P${owner}`;
        cell.appendChild(u);
      }
      const mine = myTurn && (c === me + 1 || c === me + 3);
      const t = targets.find((v) => v.tx === x && v.ty === y);
      if (sel && sel.x === x && sel.y === y) cell.classList.add("selected");
      if (t) cell.classList.add(c >= 2 ? "capture" : "target");
      if (mine || t) cell.classList.add("clickable");
      cell.onclick = () => onCell(x, y, t);
      board.appendChild(cell);
    }
  }
  const canFortify = sel && state.moves.some((v) => v.fortify && v.fx === sel.x && v.fy === sel.y);
  $("fortify").hidden = !canFortify;
}

function onCell(x, y, target) {
  if (target) {
    const sel = state.selected;
    state.selected = null;
    guarded(async () => {
      toast("Move submitted…");
      await playMove(state.prov, state.wallet, state.master, state.matchId, sel.x, sel.y, x, y);
      await refresh();
    });
    return;
  }
  const m = state.match;
  const me = myNum();
  const c = m?.Grid[y * 5 + x];
  if (me && me === m.Turn && (c === me + 1 || c === me + 3)) {
    state.selected = state.selected && state.selected.x === x && state.selected.y === y ? null : { x, y };
  } else {
    state.selected = null;
  }
  drawBoard();
}

function drawSession() {
  const meta = loadMeta();
  const el = $("session-note");
  if (!state.wallet || !meta) {
    el.textContent = myNum() ? "No active session in this tab: your next action asks Adena once." : "";
    return;
  }
  const mins = Math.max(0, Math.round((meta.expiresAt - Date.now() / 1000) / 60));
  el.innerHTML = `Session key active for ${Math.floor(mins / 60)}h ${mins % 60}m (Tesse arena only, 3 GNOT gas cap). ` +
    `<a href="#" id="revoke">Revoke now</a> · <a href="#" id="forget">Forget in this tab</a>`;
  $("revoke").onclick = (e) => {
    e.preventDefault();
    guarded(async () => {
      const a = await connectWallet();
      ok(await a.DoContract({ messages: [await revokeSessionMessage(state.master, state.wallet)], memo: "Tesse: revoke session" }), "Revoke");
      endLocalSession();
      drawSession();
      toast("Session revoked on-chain.");
    });
  };
  $("forget").onclick = (e) => {
    e.preventDefault();
    endLocalSession();
    drawSession();
  };
}

async function refresh() {
  if (!state.matchId) return;
  const [m, h] = await Promise.all([getMatch(net(), state.matchId), chainHeight(net())]);
  if (state.match && JSON.stringify(state.match.Grid) !== JSON.stringify(m.Grid)) state.lastGrid = state.match.Grid;
  state.match = m;
  state.height = h;
  const me = myNum();
  state.moves = me && me === m.Turn && !m.Winner && m.Player2 ? await legalMoves(net(), state.matchId) : [];
  if (state.selected && !state.moves.some((v) => v.fx === state.selected.x && v.fy === state.selected.y)) state.selected = null;

  $("score").textContent = `Territory Score: P1 ${m.P1Score} – P2 ${m.P2Score}`;
  $("status").innerHTML = statusText();
  $("join").hidden = !(!m.Player2 && !m.Winner && m.Player1 !== state.master);
  drawBoard();
  drawSession();
}

// ---------------------------------------------------------------------------
// Boot

function show() {
  $("lobby").hidden = !!state.matchId;
  $("game").hidden = !state.matchId;
  if (state.matchId) {
    $("canonical").href = `${net().web}/r/nym-tesse001/tesse/v0:match/${state.matchId}`;
    refresh().catch((e) => toast(e.message, true));
  }
}

async function boot() {
  $("network").value = state.netName;
  $("network").onchange = () => {
    const u = new URL(location.href);
    u.searchParams.set("net", $("network").value);
    location.href = u.toString();
  };
  state.prov = await provider(net());
  $("connect").onclick = () => guarded(async () => {
    await connectWallet();
    await refresh();
  });
  $("create").onclick = () => guarded(createMatch);
  $("join").onclick = () => guarded(joinMatch);
  $("fortify").onclick = () => guarded(async () => {
    const s = state.selected;
    if (!s) throw new Error("Select one of your units first.");
    state.selected = null;
    toast("Fortify submitted…");
    await fortify(state.prov, state.wallet, state.master, state.matchId, s.x, s.y);
    await refresh();
  });
  show();
  setInterval(() => {
    if (!state.busy && state.matchId && !document.hidden) refresh().catch(() => {});
  }, 2000);
  // Adena injects window.adena shortly AFTER page scripts start, so wait for
  // it before deciding it is missing or trying a silent reconnect.
  const hasAdena = await waitForAdena(3000);
  $("lobby-hint").textContent = hasAdena ? "" : "Adena not detected: install it to play (you can still spectate a match link).";
  // Reconnect silently if this tab already established with Adena.
  if (hasAdena) {
    try {
      const acc = await window.adena.GetAccount();
      if (acc?.status === "success") {
        state.master = acc.data.address;
        $("connect").textContent = short(state.master);
        await loadExistingSession();
        if (state.matchId) await refresh();
      }
    } catch {}
  }
}

boot();
