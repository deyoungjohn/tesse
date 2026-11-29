// Tesse Direct Play board. See chain.js for the session-key flow.
import {
  BOT_LEVEL_NAMES, botLevel, newCoinSecret, NETWORKS, seatInfo, REALM, SESSION_SECONDS, callMessage, chainHeight, createMatchArgs, createSessionMessage, extractMatchId,
  friendlyError, getMatch, isSessionRefusal, joinMatchArgs, legalMoves, loadSessionKey, newSessionKeyHex, provider,
  revokeSessionMessage, saveSessionKey, sessionBudget, sessionCall, sessionWalletFromHex, waitForTx, wipeSessionKey,
} from "./chain.js";

const $ = (id) => document.getElementById(id);
const store = window.sessionStorage;
const META_KEY = "tesse.session";

const params = new URLSearchParams(location.search);
const state = {
  netName: params.get("net") === "local" ? "local" : "onyx",
  matchId: (params.get("match") || "").replace(/[^0-9a-zA-Z]/g, "").slice(0, 20) || null,
  master: null,
  wallet: null, // session wallet
  prov: null,
  match: null,
  moves: [],
  selected: null,
  height: 0,
  busy: false,
  lastGrid: null,
  budget: null,
  botLevel: 0,
  seats: { pending: false, creatorSeat: 0, side: 1 },
  revealing: false,
};
const coinKey = (id) => `tesse.coin.${state.netName}.${id}`;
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
    try {
      return await sessionCall(state.prov, state.wallet, state.master, func, args);
    } catch (e) {
      if (!isSessionRefusal(e)) throw e;
      // Expired or out of budget: renew with ONE popup that also does the call.
      endLocalSession();
      toast("Session used up or expired: approve one Adena popup to renew it.");
    }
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
  const timeout = Number($("timeout").value);
  const level = Number(document.querySelector('input[name="opp"]:checked')?.value || 0);
  const side = Number(document.querySelector('input[name="side"]:checked')?.value ?? 1);
  // Coin flip: commit to a fresh secret now, reveal it once someone joins.
  const coin = side === 0 ? await newCoinSecret() : { secret: "", commit: "" };
  const res = level > 0
    ? await arenaCall("CreateMatchVsBot", [level, timeout, side, coin.commit])
    : await arenaCall("CreateMatchWithSide", ["0", "0", "", timeout, side, coin.commit]);
  const id = extractMatchId(res);
  if (!id) throw new Error("Match created, but its ID was not found in the result. Check gnoweb.");
  if (coin.secret) store.setItem(coinKey(id), coin.secret);
  openMatch(id);
  toast(level > 0 ? `Match ${id} created. The House Bot (${BOT_LEVEL_NAMES[level]}) joins in a few seconds.` : `Match ${id} created. Share the link with your opponent.`);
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
    const why = { control: "holding the Control Zone", elimination: "eliminating every unit", tiebreak: "the turn-16 tiebreak (Territory Score first)", timeout: "timeout", stalemate: "stalemate" }[m.WinReason] || m.WinReason;
    return `<b>${who} won</b> by ${why} · finished after ${m.TurnCount} of ${m.MaxTurns} turns`;
  }
  if (!m.Player2) {
    const how = state.seats.side === 0 ? "Seats are decided by a coin flip once someone joins." : `The creator plays Player ${state.seats.side}.`;
    return me ? `<b>Waiting for an opponent.</b> ${how}` : `<b>Open match:</b> join it. ${how}`;
  }
  if (state.seats.pending) {
    return state.master && store.getItem(coinKey(m.ID))
      ? "🪙 <b>Flipping the coin…</b> (revealing your secret; keep this tab open)"
      : "🪙 <b>Coin flip:</b> waiting for the match creator to reveal…";
  }
  const left = Math.max(0, m.LastMoveHeight + m.TimeoutBlocks - state.height);
  const toss = state.seats.side === 0 && state.seats.creatorSeat && m.TurnCount < 2
    ? `🪙 The coin decided: ${me ? (myNum() === 1 ? "you are Player 1" : "you are Player 2") : `the creator plays Player ${state.seats.creatorSeat}`} · `
    : "";
  const turn = `${toss}<b>Turn ${m.TurnCount + 1} of ${m.MaxTurns}</b>`;
  const center = m.TurnCount + 1 < 6 ? ` · center win possible from turn 6` : "";
  if (me === m.Turn) return `${turn} · <b>Your move</b> · ${left} blocks left${center}`;
  if (me) return `${turn} · Opponent thinking… · ${left} blocks left${center}`;
  return `${turn} · Player ${m.Turn} to move · ${left} blocks left${center}`;
}

const CZ = [[2, 1], [1, 2], [2, 2], [3, 2], [2, 3]];

function playerFacts(m, p) {
  const units = m.Grid.filter((c) => (p === 1 ? c === 2 || c === 4 : c === 3 || c === 5)).length;
  const cz = CZ.filter(([x, y]) => {
    const c = m.Grid[y * 5 + x];
    return p === 1 ? c === 2 || c === 4 : c === 3 || c === 5;
  }).length;
  const cd = p === 1 ? m.P1FortCooldown : m.P2FortCooldown;
  return { units, cz, fort: cd > 0 ? "recharging" : "ready", score: p === 1 ? m.P1Score : m.P2Score };
}

function drawPlayers() {
  const m = state.match;
  const el = $("players");
  if (!m) return (el.innerHTML = "");
  const me = myNum();
  const winner = m.Winner ? (m.Winner === m.Player1 ? 1 : 2) : 0;
  el.innerHTML = [1, 2].map((p) => {
    const addr = p === 1 ? m.Player1 : m.Player2;
    const mode = p === 1 ? m.Player1Mode : m.Player2Mode;
    const label = me === p ? "You" : me ? "Opponent" : `Player ${p}`;
    // The House Bot takes whichever seat the creator did not: creatorSeat is
    // 1 or 2 once seats are settled; before that (open, or coin pending) the
    // creator still sits in seat 1.
    const botSeat = state.seats.creatorSeat ? 3 - state.seats.creatorSeat : 2;
    const botName = state.botLevel && p === botSeat ? `House Bot · ${BOT_LEVEL_NAMES[state.botLevel]}` : "";
    if (!addr) {
      const wait = botName ? `${botName} is on its way…` : "Share this page's link. The House Bot joins after ~30 blocks if no human does.";
      return `<div class="pcard"><div class="who"><span class="dot p${p}"></span>Player ${p}</div>` +
        `<div class="addr">waiting to join…</div><div class="facts">${wait}</div></div>`;
    }
    const f = playerFacts(m, p);
    const cls = ["pcard", !winner && m.Player2 && m.Turn === p ? "active" : "", winner === p ? "winner" : ""].join(" ");
    return `<div class="${cls}">
      <div class="who"><span class="dot p${p}"></span>${label}
        <span class="badge">${botName || (mode === 1 ? "AI agent" : "Human")}</span>${winner === p ? '<span class="badge">Winner</span>' : ""}</div>
      <div class="addr" title="${addr}">P${p} · ${short(addr)}</div>
      <div class="facts"><span>Units <b>${f.units}</b></span><span>Center <b>${f.cz}/5</b></span>
        <span>Territory <b>${f.score}</b></span><span>Fortify <b>${f.fort}</b></span></div>
    </div>`;
  }).join("");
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
      await arenaCall("PlayMove", [state.matchId, sel.x, sel.y, x, y]);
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
  const b = state.budget;
  const budget = b ? ` · budget ${((b.left) / 1e6).toFixed(2)} of ${(b.limit / 1e6).toFixed(0)} GNOT left (~${Math.floor(b.left / 700000)} matches)` : "";
  el.innerHTML = `Session key active for ${Math.floor(mins / 60)}h ${mins % 60}m, Tesse arena only${budget}. ` +
    `<a href="#" id="revoke">Revoke now</a> · <a href="#" id="forget">Forget in this tab</a>`;
  $("revoke").onclick = (e) => {
    e.preventDefault();
    guarded(async () => {
      const a = await connectWallet();
      const meta = loadMeta();
      const until = meta ? new Date(meta.expiresAt * 1000).toLocaleTimeString() : "its expiry";
      try {
        ok(await a.DoContract({ messages: [await revokeSessionMessage(state.master, state.wallet)], memo: "Tesse: revoke session", commit: true }), "Revoke");
        toast("Session revoked on-chain.");
      } catch (e) {
        toast(`Adena could not revoke it (${friendlyError(e)}). The key is forgotten in this tab; on-chain it can only act in the Tesse arena and expires at ${until}.`, true);
      }
      endLocalSession();
      drawSession();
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
  if (!state.match || state.match.ID !== m.ID) state.botLevel = await botLevel(net(), state.matchId).catch(() => 0);
  state.seats = await seatInfo(net(), state.matchId).catch(() => state.seats);
  // Our own coin flip just got an opponent: reveal the secret (silently).
  const secret = store.getItem(coinKey(m.ID));
  if (state.seats.pending && secret && state.master && !state.revealing) {
    state.revealing = true;
    arenaCall("RevealCoin", [m.ID, secret])
      .then(() => toast("🪙 Coin revealed."))
      .catch((e) => toast(friendlyError(e), true))
      .finally(() => { state.revealing = false; });
  }
  state.match = m;
  state.height = h;
  const me = myNum();
  state.moves = me && me === m.Turn && !m.Winner && m.Player2 ? await legalMoves(net(), state.matchId) : [];
  if (state.selected && !state.moves.some((v) => v.fx === state.selected.x && v.fy === state.selected.y)) state.selected = null;

  $("score").textContent = `Territory Score: P1 ${m.P1Score} – P2 ${m.P2Score}`;
  $("status").innerHTML = statusText();
  $("join").hidden = !(!m.Player2 && !m.Winner && m.Player1 !== state.master);
  $("gameover").hidden = !m.Winner;
  const myFort = me === 1 ? 4 : 5;
  const shieldUp = me && me === m.Turn && !m.Winner && m.Player2 && m.Grid.includes(myFort) &&
    (me === 1 ? m.P1FortCooldown : m.P2FortCooldown) === 1;
  $("hintline").textContent = shieldUp ? "Your shield is up: step the ringed unit to carry its shield (Shielded Step), or it drops after this turn." : "";
  if (state.wallet && state.master) state.budget = await sessionBudget(state.prov, state.master, state.wallet);
  drawPlayers();
  drawBoard();
  drawSession();
}

// ---------------------------------------------------------------------------
// Boot

function toLobby() {
  state.matchId = null;
  state.match = null;
  state.lastGrid = null;
  const u = new URL(location.href);
  u.searchParams.delete("match");
  history.replaceState(null, "", u);
  show();
}

function show() {
  $("lobby").hidden = !!state.matchId;
  $("game").hidden = !state.matchId;
  $("newmatch").hidden = !state.matchId;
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
  $("again").onclick = () => guarded(async () => {
    state.match = null;
    state.lastGrid = null;
    await createMatch();
  });
  $("tolobby").onclick = toLobby;
  $("newmatch").onclick = toLobby;
  $("join").onclick = () => guarded(joinMatch);
  $("fortify").onclick = () => guarded(async () => {
    const s = state.selected;
    if (!s) throw new Error("Select one of your units first.");
    state.selected = null;
    toast("Fortify submitted…");
    await arenaCall("Fortify", [state.matchId, s.x, s.y]);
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
