// Rode depois de cada export web:  node tools/ajustar_web.js [pasta]   (padrão: docs)
// O service worker do Godot buscava os arquivos pelo cache HTTP do navegador (o GitHub Pages
// guarda por 10 min) e podia gravar o jogo antigo como se fosse o novo. Este ajuste:
//   1. busca sempre a versão atual no servidor;
//   2. ativa a versão nova na hora, sem esperar fechar todas as abas.
'use strict';

const fs = require('fs');
const path = require('path');

const file = path.join(process.argv[2] || 'docs', 'index.service.worker.js');
let src = fs.readFileSync(file, 'utf8');

const changes = [
	['event.waitUntil(caches.open(CACHE_NAME).then((cache) => cache.addAll(CACHED_FILES)));',
		"self.skipWaiting();\n\tevent.waitUntil(caches.open(CACHE_NAME).then((cache) => cache.addAll(CACHED_FILES.map((f) => new Request(f, { cache: 'reload' })))));"],
	['let response = await event.preloadResponse;',
		'let response = isCacheable ? null : await event.preloadResponse;'],
	['response = await self.fetch(event.request);',
		"response = await self.fetch(event.request, isCacheable ? { cache: 'no-cache' } : undefined);"],
];

for (const [from, to] of changes) {
	if (src.split(from).length !== 2) {
		console.error(`ajustar_web: trecho não encontrado em ${file} (o Godot mudou o service worker?):\n  ${from}`);
		process.exit(1);
	}
	src = src.replace(from, () => to);
}

fs.writeFileSync(file, src);
console.log(`ajustar_web: ${file} ajustado`);
