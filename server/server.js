// Servidor de salas e filas do Super Smash Balls.
// Só junta os jogadores e repassa dados: quem roda a partida é o jogador host.
//
// Controle (texto JSON):
//   cliente -> {t:"hello", v, name} | {t:"create", players} | {t:"join", code, players} | {t:"leave"}
//              {t:"queue", size, players, country, state} | {t:"cancel"}
//   grupo: o dono de uma sala privada (ou o líder do grupo, depois da partida) que pede
//   "queue" leva todos juntos; nas filas 2x2 e 3x3 eles ficam no mesmo time.
//              {t:"relay", to, d} | {t:"ping", ts}
//   servidor -> {t:"welcome"}
//              {t:"room", code, you, host, queue, size, bots, party, leader, peers:[{id,name,players,team}]}
//              {t:"searching", size, party, leader}   (o seu grupo entrou na fila)
//              {t:"cancelled", by}                    (o grupo saiu da fila; vem a sala em seguida)
//              {t:"queued", waiting, need, wait, botsIn}
//              {t:"relay", from, d} | {t:"closed", reason} | {t:"error", msg} | {t:"pong", ts}
// Dados do jogo (binário): cliente envia [destino][bytes]; servidor entrega [origem][bytes].
//   destino 0 = todos da sala (só o host); quem não é host só consegue falar com o host.
'use strict';

const http = require('http');
const { WebSocketServer } = require('ws');

const PORT = Number(process.env.PORT) || 8080;
const PROTO = 3;
const MAX_ROOMS = 200;
const ROOM_SEATS = 6;                // sala privada: até 6 jogadores
const MAX_LOCAL = 2;                 // jogadores no mesmo aparelho
const MAX_PAYLOAD = 256 * 1024;
const MAX_TEXT = 4096;
const MAX_MSGS_PER_SEC = 300;
const MAX_BYTES_PER_SEC = 2 * 1024 * 1024;
const CODE_CHARS = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';   // sem 0/O e 1/I

// filas: vagas da partida e mínimo de lutadores quando os bots completam
// team = jogadores por time (0 = sem times)
const QUEUES = {
	'1v1': { seats: 2, fill: 2, team: 0 },
	'2v2': { seats: 4, fill: 4, team: 2 },
	'3v3': { seats: 6, fill: 6, team: 3 },
	ffa: { seats: 6, fill: 4, team: 0 },
};

function createServer(opts = {}) {
	const botWait = Number(opts.botWait ?? process.env.BOT_WAIT ?? 30);   // segundos até completar com bots
	const tickMs = Number(opts.tickMs ?? 1000);
	const rooms = new Map();         // code -> {code, host, peers: Map(id -> ws), queue, size, bots}
	// fila: [{members: [ws], players, size, country, state, since, code}] do mais antigo ao mais novo;
	// um jogador sozinho é um grupo de um
	const queue = [];

	const server = http.createServer((req, res) => {
		res.writeHead(200, { 'content-type': 'text/plain; charset=utf-8' });
		res.end(`Super Smash Balls: servidor ligado. Salas: ${rooms.size}. Na fila: ${queue.length}\n`);
	});
	const wss = new WebSocketServer({ server, maxPayload: MAX_PAYLOAD });

	const send = (ws, obj) => {
		if (ws.readyState === ws.OPEN) ws.send(JSON.stringify(obj));
	};

	const clean = (s, max) => String(s || '').replace(/[\u0000-\u001f\u007f]/g, '').trim().slice(0, max);
	const localCount = (n) => Math.min(Math.max(Number(n) | 0, 1), MAX_LOCAL);
	const seatsOf = (room) => [...room.peers.values()].reduce((n, p) => n + p.players, 0);

	function newCode() {
		let code;
		do {
			code = '';
			for (let i = 0; i < 5; i++) code += CODE_CHARS[Math.floor(Math.random() * CODE_CHARS.length)];
		} while (rooms.has(code));
		return code;
	}

	function newRoom(extra, wanted) {
		const code = wanted && !rooms.has(wanted) ? wanted : newCode();
		const room = { code, host: 0, peers: new Map(), queue: false, size: '', bots: 0, ...extra };
		rooms.set(room.code, room);
		return room;
	}

	function announce(room) {
		const peers = [...room.peers].map(([id, p]) => ({ id, name: p.nick, players: p.players, team: room.queue ? p.team : 0 }));
		for (const [id, p] of room.peers) {
			send(p, { t: 'room', code: room.code, you: id, host: room.host, queue: room.queue,
				size: room.size, bots: room.bots, party: p.party ? p.party.length : 1,
				leader: !p.party || p.party[0] === p, peers });
		}
	}

	// Tira várias conexões das salas de uma vez (um grupo sai junto, sem um derrubar o outro).
	function detach(list) {
		const touched = new Set();
		const hostLeft = new Set();
		for (const ws of list) {
			const room = ws.room;
			if (!room) continue;
			ws.room = null;
			room.peers.delete(ws.pid);
			touched.add(room);
			if (ws.pid === room.host) hostLeft.add(room);
		}
		for (const room of touched) {
			if (hostLeft.has(room)) {
				// ainda sem troca de host: a sala fecha
				for (const p of room.peers.values()) {
					p.room = null;
					send(p, { t: 'closed', reason: 'O host saiu da partida.' });
				}
				rooms.delete(room.code);
			} else if (room.peers.size === 0) {
				rooms.delete(room.code);
			} else {
				announce(room);
			}
		}
	}

	function dropParty(ws) {
		if (!ws.party) return;
		const i = ws.party.indexOf(ws);
		if (i >= 0) ws.party.splice(i, 1);   // a lista é a mesma para o grupo todo
		ws.party = null;
	}

	// Tira o jogador da fila. Se estava em grupo, os que ficam voltam para uma sala com o mesmo código.
	function unqueue(ws, gone) {
		const i = queue.findIndex((e) => e.members.includes(ws));
		if (i < 0) return;
		const [e] = queue.splice(i, 1);
		if (e.members.length < 2) return;
		const back = gone ? e.members.filter((m) => m !== ws) : e.members;
		for (const m of back) send(m, { t: 'cancelled', by: ws.nick });
		const room = newRoom({}, e.code);
		for (const m of back) {
			m.party = null;
			add(m, room);
		}
		announce(room);
	}

	function leave(ws) {
		unqueue(ws, true);
		dropParty(ws);
		detach([ws]);
	}

	function add(ws, room) {
		let id = 1;
		while (room.peers.has(id)) id++;
		ws.pid = id;
		ws.room = room;
		room.peers.set(id, ws);
		if (!room.host) room.host = id;
	}

	// ---------------------------------------------------------------- filas

	// Time (1 ou 2) em que o grupo cabe; sem times, 1 se couber na partida; 0 = não cabe.
	function fit(counts, q, players) {
		if (!q.team) return counts[0] + players <= q.seats ? 1 : 0;
		const first = counts[0] <= counts[1] ? 0 : 1;
		for (const t of [first, 1 - first]) {
			if (counts[t] + players <= q.team) return t + 1;
		}
		return 0;
	}

	// 0 = mesmo estado, 1 = mesmo país, 2 = qualquer lugar
	const distance = (a, b) => (a.country !== b.country ? 2 : a.state !== b.state ? 1 : 0);
	// quanto mais tempo esperando, mais longe se aceita: estado, depois país, depois qualquer um
	const reach = (waited) => (waited < botWait / 3 ? 0 : waited < (botWait * 2) / 3 ? 1 : 2);

	// Grupo que o jogador mais antigo (anchor) consegue formar agora.
	function group(anchor, now) {
		const q = QUEUES[anchor.size];
		const max = reach((now - anchor.since) / 1000);
		const picked = [];
		const counts = [0, 0];
		let seats = 0;
		const others = queue.filter((e) => e !== anchor && e.size === anchor.size && distance(anchor, e) <= max);
		others.sort((a, b) => distance(anchor, a) - distance(anchor, b) || a.since - b.since);
		for (const e of [anchor, ...others]) {
			const team = fit(counts, q, e.players);
			if (!team) continue;
			picked.push({ e, team: q.team ? team : 0 });
			counts[team - 1] += e.players;
			seats += e.players;
		}
		return { picked, seats };
	}

	function matchmake() {
		const now = Date.now();
		for (const anchor of [...queue]) {
			if (!queue.includes(anchor)) continue;
			const q = QUEUES[anchor.size];
			const waited = (now - anchor.since) / 1000;
			const { picked, seats } = group(anchor, now);
			if (seats < q.seats && waited < botWait) continue;
			if (rooms.size >= MAX_ROOMS) break;
			const room = newRoom({ queue: true, size: anchor.size, bots: Math.max(q.fill - seats, 0) });
			picked.sort((a, b) => a.e.since - b.e.since);
			for (const { e, team } of picked) {
				queue.splice(queue.indexOf(e), 1);
				const party = e.members.length > 1 ? [...e.members] : null;
				for (const m of e.members) {
					m.team = team;
					m.party = party;
					add(m, room);
				}
			}
			announce(room);
		}
		for (const e of queue) {
			const waited = (now - e.since) / 1000;
			const msg = { t: 'queued', waiting: group(e, now).seats, need: QUEUES[e.size].seats,
				wait: Math.floor(waited), botsIn: Math.max(Math.ceil(botWait - waited), 0) };
			for (const m of e.members) send(m, msg);
		}
	}

	// Quem vai junto para a fila: a sala privada do dono, o grupo do líder ou só o próprio jogador.
	function company(ws) {
		const room = ws.room;
		if (room && !room.queue && ws.pid === room.host) return [ws, ...[...room.peers.values()].filter((p) => p !== ws)];
		if (ws.party && ws.party[0] === ws) return ws.party.filter((p) => p.readyState === p.OPEN);
		return [ws];
	}

	function enqueue(ws, m) {
		if (!Object.hasOwn(QUEUES, m.size)) return send(ws, { t: 'error', msg: 'Fila indisponível.' });
		unqueue(ws, false);
		const q = QUEUES[m.size];
		const members = company(ws);
		if (members.length === 1) ws.players = m.size === '1v1' ? 1 : localCount(m.players);
		const players = members.reduce((n, p) => n + p.players, 0);
		if (members.length > 1 && (m.size === '1v1' || players > (q.team || q.seats))) {
			return send(ws, { t: 'error', msg: 'O grupo é grande demais para essa fila.' });
		}
		const code = members.length > 1 && ws.room && !ws.room.queue ? ws.room.code : '';
		if (members.length === 1) dropParty(ws);
		detach(members);
		for (const p of members) p.party = null;
		queue.push({ members, players, size: m.size, country: clean(m.country, 3), state: clean(m.state, 3),
			since: Date.now(), code });
		if (members.length > 1) {
			for (const p of members) send(p, { t: 'searching', size: m.size, party: members.length, leader: p === ws });
		}
		return matchmake();
	}

	// ---------------------------------------------------------------- mensagens

	function onText(ws, text) {
		if (text.length > MAX_TEXT) return;
		let m;
		try { m = JSON.parse(text); } catch { return; }
		if (!m || typeof m !== 'object') return;
		if (m.t === 'ping') return send(ws, { t: 'pong', ts: m.ts });
		if (m.t === 'hello') {
			if (m.v !== PROTO) return send(ws, { t: 'error', msg: 'Versão do jogo diferente da do servidor.' });
			ws.nick = clean(m.name, 14) || 'Jogador';
			ws.ready = true;
			return send(ws, { t: 'welcome' });
		}
		if (!ws.ready) return;
		switch (m.t) {
			case 'create': {
				leave(ws);
				if (rooms.size >= MAX_ROOMS) return send(ws, { t: 'error', msg: 'Servidor cheio. Tente mais tarde.' });
				ws.players = localCount(m.players);
				const room = newRoom({});
				add(ws, room);
				return announce(room);
			}
			case 'join': {
				const room = rooms.get(String(m.code || '').toUpperCase().trim());
				if (!room || room.queue) return send(ws, { t: 'error', msg: 'Sala não encontrada.' });
				if (room === ws.room) return;
				const players = localCount(m.players);
				if (seatsOf(room) + players > ROOM_SEATS) return send(ws, { t: 'error', msg: 'A sala está cheia.' });
				leave(ws);
				ws.players = players;
				add(ws, room);
				return announce(room);
			}
			case 'queue':
				return enqueue(ws, m);
			case 'cancel':
				return unqueue(ws, false);
			case 'leave':
				return leave(ws);
			case 'relay': {
				const room = ws.room;
				if (!room || !m.d || typeof m.d !== 'object') return;
				const out = { t: 'relay', from: ws.pid, d: m.d };
				const to = ws.pid === room.host ? Number(m.to) || 0 : room.host;
				for (const [id, p] of room.peers) {
					if (id !== ws.pid && (to === 0 || id === to)) send(p, out);
				}
				return;
			}
		}
	}

	function onBinary(ws, buf) {
		const room = ws.room;
		if (!room || buf.length < 2) return;
		const isHost = ws.pid === room.host;
		const to = isHost ? buf[0] : room.host;
		const out = Buffer.from(buf);
		out[0] = ws.pid;
		for (const [id, p] of room.peers) {
			if (id === ws.pid || (to !== 0 && id !== to)) continue;
			// destino lento: descarta a conexão em vez de acumular memória
			if (p.bufferedAmount > 4 * 1024 * 1024) p.terminate();
			else if (p.readyState === p.OPEN) p.send(out);
		}
	}

	wss.on('connection', (ws) => {
		ws.room = null;
		ws.alive = true;
		ws.nick = 'Jogador';
		ws.players = 1;
		ws.team = 0;
		ws.party = null;
		let windowStart = Date.now();
		let msgs = 0;
		let bytes = 0;
		ws.on('pong', () => { ws.alive = true; });
		ws.on('error', () => {});
		ws.on('message', (data, isBinary) => {
			const now = Date.now();
			if (now - windowStart >= 1000) { windowStart = now; msgs = 0; bytes = 0; }
			msgs++;
			bytes += data.length;
			if (msgs > MAX_MSGS_PER_SEC || bytes > MAX_BYTES_PER_SEC) return ws.terminate();
			if (isBinary) onBinary(ws, data);
			else onText(ws, data.toString('utf8'));
		});
		ws.on('close', () => leave(ws));
	});

	const matcher = setInterval(matchmake, tickMs);
	// derruba conexões mortas
	const beat = setInterval(() => {
		for (const ws of wss.clients) {
			if (!ws.alive) { ws.terminate(); continue; }
			ws.alive = false;
			ws.ping();
		}
	}, 15000);
	const stop = () => { clearInterval(beat); clearInterval(matcher); };

	return {
		rooms,
		queue,
		listen: (port) => new Promise((ok) => server.listen(port, () => ok(server.address().port))),
		close: () => new Promise((ok) => {
			stop();
			for (const ws of wss.clients) ws.terminate();
			wss.close(() => server.close(() => ok()));
		}),
	};
}

module.exports = { createServer, PROTO };

if (require.main === module) {
	createServer().listen(PORT).then((p) => console.log(`Servidor de salas na porta ${p}`));
}
