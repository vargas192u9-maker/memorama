/* Interfaz del memorama. La base de datos valida cada acción; el navegador solo presenta el estado. */
const createClient = window.supabase?.createClient;
const config = window.MEMORAMA_CONFIG || {};
const root = document.querySelector("#app");
const toast = document.querySelector("#toast");
let client = null;
let channel = null;
let current = { mode: "home", code: "", token: "", playerNumber: null, snapshot: null, busy: false, mismatchTimer: null, onlinePlayers: new Set() };

const esc = (value = "") => String(value).replace(/[&<>"']/g, (char) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[char]);
const makeToken = () => crypto.randomUUID();
const setUrl = (mode, code = "", token = "") => {
  const url = new URL(location.href);
  url.search = "";
  if (mode && mode !== "home") url.searchParams.set("mode", mode);
  if (code) url.searchParams.set("code", code);
  url.hash = token ? `token=${encodeURIComponent(token)}` : "";
  history.replaceState(null, "", url);
};
const query = new URLSearchParams(location.search);
const startingMode = query.get("mode") || "home";
const startingCode = (query.get("code") || "").toUpperCase();
const startingToken = new URLSearchParams(location.hash.slice(1)).get("token") || "";

function notify(message) {
  toast.textContent = message;
  toast.classList.add("show");
  clearTimeout(notify.timer);
  notify.timer = setTimeout(() => toast.classList.remove("show"), 3300);
}

function header() {
  const canGoHome = current.mode !== "admin" && current.mode !== "player";
  return `<header class="topbar"><div class="brand"><span class="brand-mark" aria-hidden="true">✦</span><span>Actividad de ética</span></div>${canGoHome ? '<button class="back-link" data-action="home">Inicio</button>' : ""}</header>`;
}

function homeView() {
  root.innerHTML = `${header()}<section class="home-layout"><div class="home-copy"><p class="eyebrow">Aprender jugando</p><h1>Toma de decisiones éticas</h1><p class="intro">Explora cómo identificar un problema, analizar opciones, evaluar qué es justo y decidir con responsabilidad en instituciones y organizaciones.</p><div class="button-row"><button class="button" data-action="create">Crear partida</button><button class="button secondary" data-action="join-form">Unirse a partida</button></div><p class="form-note">La persona que crea la partida será espectadora.</p></div><div class="home-art" aria-hidden="true"><div class="sample-stack"><div class="sample-card one">Identificar</div><div class="sample-card two">Analizar</div><div class="sample-card three">Elegir con justicia y responsabilidad</div></div></div></section>`;
}

function joinFormView(code = "") {
  root.innerHTML = `${header()}<section class="panel form-panel"><p class="eyebrow">Entra al tablero</p><h2>Unirse a partida</h2><p class="subtle">Pídele el código a la persona que organiza.</p><form id="join-form"><div class="field"><label for="code">Código de partida</label><input id="code" name="code" value="${esc(code)}" maxlength="5" minlength="5" autocomplete="off" placeholder="A7K92" required></div><div class="field"><label for="name">Tu nombre</label><input id="name" name="name" maxlength="30" autocomplete="name" placeholder="Por ejemplo, Gustavo" required></div><button class="button" type="submit">Unirme</button></form><p class="form-note">Solo pueden jugar dos personas por partida.</p></section>`;
  document.querySelector("#code").addEventListener("input", (event) => { event.target.value = event.target.value.toUpperCase().replace(/[^A-Z0-9]/g, ""); });
  document.querySelector("#join-form").addEventListener("submit", joinGame);
}

function waitingView(snapshot) {
  const names = [snapshot.player1_name, snapshot.player2_name];
  const occupied = names.filter(Boolean).length;
  const bothOnline = current.onlinePlayers.has(1) && current.onlinePlayers.has(2);
  const isAdmin = current.mode === "admin";
  root.innerHTML = `${header()}<section><div class="header-row"><div><p class="eyebrow">${isAdmin ? "Vista de organización" : "Sala de espera"}</p><h2>Memorama ético</h2><p class="subtle">Código de partida</p><div class="code-display">${esc(current.code)}</div></div>${isAdmin ? "" : "<span class='status-pill'><span class='status-dot'></span>Jugador</span>"}</div><div class="players">${[1,2].map((n) => { const online = current.onlinePlayers.has(n); return `<div class="player-card"><div class="player-name">Jugador ${n}: ${names[n-1] ? esc(names[n-1]) : "Esperando"}</div><div class="score">${names[n-1] ? (online ? "Conectado" : "Fuera de línea") : "Entra con el código"}</div></div>`; }).join("")}</div><p class="notice">${occupied < 2 ? "Esperando jugadores…" : bothOnline ? "¡Los dos jugadores están conectados! La partida puede comenzar." : "Hay dos jugadores registrados. Esperando que ambos estén conectados…"}</p>${isAdmin ? `<div class="button-row"><button class="button" data-action="start" ${bothOnline ? "" : "disabled"}>Iniciar partida</button><button class="button secondary" data-action="copy">Copiar enlace para jugadores</button></div>` : ""}</section>`;
}

function gameView(snapshot) {
  current.snapshot = snapshot;
  const isAdmin = current.mode === "admin";
  const players = [snapshot.player1_name, snapshot.player2_name];
  const scores = [snapshot.player1_score, snapshot.player2_score];
  const turn = snapshot.turn_player;
  const isMyTurn = current.playerNumber === turn;
  const selectedCount = snapshot.cards.filter(card => card.face_up && !card.matched).length;
  const canFlip = !isAdmin && isMyTurn && !current.busy && selectedCount < 2 && snapshot.status === "active";
  const cards = snapshot.cards.map(card => {
    const open = card.face_up || card.matched;
    const miss = snapshot.cards.filter(item => item.face_up && !item.matched).length === 2 && open && !card.matched;
    return `<button type="button" class="memory-card ${open ? "is-open" : ""} ${card.matched ? "is-match" : ""} ${miss ? "is-miss" : ""}" data-card="${esc(card.id)}" aria-label="${open ? esc(card.text) : "Carta oculta"}" ${!canFlip || open ? "disabled" : ""}>${open ? `<span class="card-text">${esc(card.text)}</span>` : `<span class="card-back" aria-hidden="true">✦</span>`}</button>`;
  }).join("");
  const found = snapshot.found_pairs;
  const finished = snapshot.status === "finished";
  const winner = snapshot.winner === 0 ? "¡Empate!" : players[snapshot.winner - 1];
  const gameStatus = finished ? "Partida terminada" : "En partida";
  const foundList = (snapshot.found_pairs_list || []).map(pair => `<li><strong>${esc(pair.term)}</strong><br>${esc(pair.definition)}</li>`).join("") || `<li>Aún no hay parejas.</li>`;
  root.innerHTML = `${header()}<section><div class="header-row"><div><p class="eyebrow">${isAdmin ? "Modo espectador" : "En juego"}</p><h2>Memorama ético</h2><span class="subtle small">Código: <strong>${esc(current.code)}</strong></span></div><span class="status-pill ${finished ? "" : "live"}"><span class="status-dot"></span>${gameStatus}</span></div><div class="players">${players.map((name, i) => `<div class="player-card ${!finished && turn === i + 1 ? "is-turn" : ""}"><div class="player-name">Jugador ${i+1}: ${esc(name || "Esperando")}</div><div class="score">★ ${scores[i]} ${scores[i] === 1 ? "punto" : "puntos"}</div></div>`).join("")}</div>${finished ? `<div class="winner"><p class="eyebrow">🏆 Partida terminada</p><strong>${esc(winner)}</strong><span>${scores[0]} puntos · ${scores[1]} puntos</span></div>` : `<div class="status-line"><span class="status-pill live"><span class="status-dot"></span>Turno: ${esc(players[turn - 1])}</span><span class="subtle small">${isAdmin ? "Estás observando la partida." : isMyTurn ? "Elige dos cartas." : "Espera el turno de tu rival."}</span></div>`}<div class="game-layout"><section class="board" aria-label="Tablero de 16 cartas">${cards}</section><aside class="side-panel"><div class="panel"><p class="eyebrow">Avance</p><div class="pair-count">${found} <span class="subtle">/ 8</span></div><p class="subtle small">Parejas encontradas</p></div><div class="panel"><h3>Parejas encontradas</h3><ul class="found-list">${foundList}</ul></div>${isAdmin && finished ? `<button class="button soft" data-action="create">Crear nueva partida</button>` : ""}</aside></div></section>`;
}

function lobbyView(snapshot) {
  current.snapshot = snapshot;
  if (snapshot.status === "waiting") return waitingView(snapshot);
  gameView(snapshot);
}

function installRealtime(gameId) {
  if (channel) client.removeChannel(channel);
  channel = client.channel(`game-${gameId}`, { config: { presence: { key: current.token.slice(0, 12) } } })
    .on("postgres_changes", { event: "*", schema: "public", table: "game_pings", filter: `game_id=eq.${gameId}` }, () => refresh())
    .on("presence", { event: "sync" }, () => {
      const state = channel.presenceState();
      current.onlinePlayers = new Set(Object.values(state).flat().map(item => item.playerNumber).filter(number => number === 1 || number === 2));
      if (current.snapshot?.status === "waiting") waitingView(current.snapshot);
    })
    .subscribe(async (status) => {
    if (status === "CHANNEL_ERROR" || status === "TIMED_OUT") notify("La conexión en tiempo real se interrumpió. Reintentando…");
    if (status === "SUBSCRIBED") {
      await channel.track({ playerNumber: current.mode === "player" ? current.playerNumber : null, role: current.mode });
      await refresh();
    }
  });
}

async function refresh() {
  if (!client || !current.code || !current.token) return;
  const { data, error } = await client.rpc("game_snapshot", { p_code: current.code, p_token: current.token });
  if (error) { notify(error.message); return; }
  if (!data) { notify("No se encontró la partida o este enlace ya no tiene acceso."); return; }
  current.snapshot = data;
  if (data.status === "waiting") waitingView(data); else gameView(data);
  if (data.status === "active" && data.cards.filter(card => card.face_up && !card.matched).length === 2) scheduleMismatch(data);
}

function scheduleMismatch(snapshot) {
  if (current.mode !== "player" || current.mismatchTimer) return;
  current.mismatchTimer = setTimeout(async () => {
    current.mismatchTimer = null;
    const { error } = await client.rpc("resolve_mismatch", { p_code: current.code, p_token: current.token });
    if (error && !error.message.includes("No hay")) notify(error.message);
  }, 1150);
}

async function createGame() {
  const { data, error } = await client.rpc("create_game");
  if (error) return notify(error.message);
  current = { ...current, mode: "admin", code: data.code, token: data.token, playerNumber: null, snapshot: null, onlinePlayers: new Set() };
  setUrl("admin", data.code, data.token);
  await refresh();
  if (current.snapshot?.id) installRealtime(current.snapshot.id);
}

async function joinGame(event) {
  event.preventDefault();
  const form = new FormData(event.currentTarget);
  const code = String(form.get("code")).toUpperCase().trim();
  const name = String(form.get("name")).trim();
  const token = makeToken();
  const { data, error } = await client.rpc("join_game", { p_code: code, p_name: name, p_token: token });
  if (error) return notify(error.message);
  current = { ...current, mode: "player", code, token, playerNumber: data.player_number, snapshot: null, onlinePlayers: new Set() };
  setUrl("player", code, token);
  const url = new URL(location.href);
  url.searchParams.set("player", String(data.player_number));
  history.replaceState(null, "", url);
  await refresh();
  if (current.snapshot?.id) installRealtime(current.snapshot.id);
}

async function startGame() {
  const { error } = await client.rpc("start_game", { p_code: current.code, p_token: current.token });
  if (error) notify(error.message); else await refresh();
}

async function playCard(cardId) {
  if (current.busy) return;
  current.busy = true;
  render();
  const { error } = await client.rpc("play_card", { p_code: current.code, p_token: current.token, p_card_id: cardId });
  current.busy = false;
  if (error) notify(error.message);
  await refresh();
}

function render() {
  if (!client) {
    root.innerHTML = `${header()}<section class="panel form-panel"><p class="eyebrow">Configuración necesaria</p><h2>Conecta Supabase</h2><p class="subtle">Completa la configuración siguiendo los pasos de <strong>README.md</strong>, luego publica el sitio de nuevo.</p></section>`;
    return;
  }
  if (current.mode === "home") return homeView();
  if (current.mode === "join") return joinFormView(current.code);
  if (current.mode === "admin" || current.mode === "player") {
    if (!current.token || !current.code) { current.mode = "home"; setUrl("home"); return homeView(); }
    if (current.snapshot) lobbyView(current.snapshot);
    else root.innerHTML = `${header()}<section class="loading">Conectando con la partida…</section>`;
  }
}

document.addEventListener("click", async (event) => {
  const button = event.target.closest("button");
  if (!button) return;
  if (button.dataset.card) return playCard(button.dataset.card);
  switch (button.dataset.action) {
    case "home":
      if (channel) client?.removeChannel(channel);
      current = { mode: "home", code: "", token: "", playerNumber: null, snapshot: null, busy: false, mismatchTimer: null, onlinePlayers: new Set() };
      setUrl("home"); render(); break;
    case "create": createGame(); break;
    case "join-form": current.mode = "join"; render(); break;
    case "start": startGame(); break;
    case "copy":
      await navigator.clipboard.writeText(`${location.origin}${location.pathname}?mode=join&code=${current.code}`);
      notify("Enlace para jugadores copiado."); break;
  }
});

async function boot() {
  if (config.url && config.anonKey && createClient) client = createClient(config.url, config.anonKey);
  if (!client) return render();
  if (startingMode === "join") { current.mode = "join"; current.code = startingCode; render(); return; }
  if ((startingMode === "admin" || startingMode === "player") && startingCode && startingToken) {
    current.mode = startingMode;
    current.code = startingCode;
    current.token = startingToken;
    current.playerNumber = startingMode === "player" ? Number(query.get("player")) || null : null;
    const { data, error } = await client.rpc("game_snapshot", { p_code: current.code, p_token: current.token });
    if (error || !data) { notify("No se pudo abrir esta partida. Comprueba su código y el enlace."); setUrl("home"); current.mode = "home"; return render(); }
    current.snapshot = data;
    if (startingMode === "player") current.playerNumber = data.viewer_player_number;
    setUrl(startingMode, current.code, current.token);
    if (data.status === "waiting") waitingView(data); else gameView(data);
    installRealtime(data.id);
    if (data.cards.filter(card => card.face_up && !card.matched).length === 2) scheduleMismatch(data);
    return;
  }
  current.mode = "home";
  render();
}

boot();

