// Teste do servidor de salas e filas: npm test
'use strict';

const assert = require('assert');
const WebSocket = require('ws');
const { createServer, PROTO } = require('./server');

function client(url) {
	const ws = new WebSocket(url);
	const queue = [];
	const waiting = [];
	ws.on('message', (data, isBinary) => {
		const msg = isBinary ? { t: 'bin', data: [...data] } : JSON.parse(data.toString());
		if (msg.t === 'queued') return;   // avisos periódicos da fila
		if (waiting.length) waiting.shift()(msg);
		else queue.push(msg);
	});
	return {
		ws,
		open: () => new Promise((ok) => ws.on('open', ok)),
		send: (o) => ws.send(JSON.stringify(o)),
		next: () => new Promise((ok, fail) => {
			if (queue.length) return ok(queue.shift());
			const timer = setTimeout(() => fail(new Error('sem resposta do servidor')), 4000);
			waiting.push((m) => { clearTimeout(timer); ok(m); });
		}),
		idle: () => queue.length === 0,
	};
}

async function join(url, name) {
	const c = client(url);
	await c.open();
	c.send({ t: 'hello', v: PROTO, name });
	assert.strictEqual((await c.next()).t, 'welcome');
	return c;
}

const sleep = (ms) => new Promise((ok) => setTimeout(ok, ms));

(async () => {
	const srv = createServer({ botWait: 0.9, tickMs: 50 });
	const url = `ws://localhost:${await srv.listen(0)}`;
	const a = await join(url, 'Ana');
	const b = await join(url, 'Bia\u0007');
	const c = await join(url, 'Caio');

	// sala privada
	a.send({ t: 'create' });
	const room = await a.next();
	assert.strictEqual(room.t, 'room');
	assert.strictEqual(room.you, room.host);
	assert.strictEqual(room.queue, false);
	assert.match(room.code, /^[A-Z2-9]{5}$/);

	b.send({ t: 'join', code: room.code.toLowerCase(), players: 2 });
	const rb = await b.next();
	assert.deepStrictEqual(rb.peers.map((p) => [p.name, p.players]), [['Ana', 1], ['Bia', 2]]);
	await a.next();
	c.send({ t: 'join', code: 'ZZZZZ' });
	assert.strictEqual((await c.next()).msg, 'Sala não encontrada.');

	// controle e binário: convidado -> host e host -> todos
	b.send({ t: 'relay', to: 0, d: { k: 'pick' } });
	assert.deepStrictEqual(await a.next(), { t: 'relay', from: rb.you, d: { k: 'pick' } });
	b.ws.send(Buffer.from([0, 9, 8]));
	assert.deepStrictEqual((await a.next()).data, [rb.you, 9, 8]);
	a.ws.send(Buffer.from([0, 7]));
	assert.deepStrictEqual((await b.next()).data, [room.you, 7]);

	// host sai: a sala fecha
	a.send({ t: 'leave' });
	assert.strictEqual((await b.next()).t, 'closed');
	assert.strictEqual(srv.rooms.size, 0);

	// fila 1x1 com dois do mesmo estado: junta na hora, sem bots
	a.send({ t: 'queue', size: '1v1', country: 'BR', state: 'SP' });
	b.send({ t: 'queue', size: '1v1', country: 'BR', state: 'SP' });
	const m1 = await a.next();
	const m2 = await b.next();
	assert.strictEqual(m1.code, m2.code);
	assert.deepStrictEqual([m1.queue, m1.size, m1.bots, m1.peers.length], [true, '1v1', 0, 2]);
	assert.strictEqual(m1.you, m1.host);
	c.send({ t: 'join', code: m1.code });
	assert.strictEqual((await c.next()).msg, 'Sala não encontrada.');   // sala de fila não aceita código
	a.send({ t: 'leave' });
	await b.next();

	// estados diferentes: só junta depois que o alcance aumenta
	a.send({ t: 'queue', size: '1v1', country: 'BR', state: 'SP' });
	b.send({ t: 'queue', size: '1v1', country: 'BR', state: 'RJ' });
	await sleep(100);
	assert.ok(a.idle() && b.idle(), 'não deveria juntar estados diferentes na hora');
	assert.strictEqual((await a.next()).peers.length, 2);
	await b.next();
	a.send({ t: 'leave' });
	await b.next();

	// sozinho na fila livre: completa com bots depois da espera
	const t0 = Date.now();
	a.send({ t: 'queue', size: 'ffa', players: 2, country: 'BR', state: 'SP' });
	const solo = await a.next();
	assert.ok(Date.now() - t0 >= 800, 'bots antes da hora');
	assert.deepStrictEqual([solo.bots, solo.peers[0].players], [2, 2]);
	a.send({ t: 'leave' });

	// cancelar tira da fila
	a.send({ t: 'queue', size: '1v1' });
	a.send({ t: 'cancel' });
	await sleep(1100);
	assert.ok(a.idle(), 'não deveria achar partida depois de cancelar');
	assert.strictEqual(srv.queue.length, 0);

	// fila desconhecida
	a.send({ t: 'queue', size: '3x3' });
	assert.strictEqual((await a.next()).msg, 'Fila indisponível.');

	// convidado cai: o host é avisado e a sala continua
	a.send({ t: 'create' });
	const r2 = await a.next();
	b.send({ t: 'join', code: r2.code });
	await b.next();
	await a.next();
	b.ws.close();
	assert.strictEqual((await a.next()).peers.length, 1);

	await srv.close();
	console.log('OK: servidor de salas e filas');
})().catch((e) => { console.error(e); process.exit(1); });
