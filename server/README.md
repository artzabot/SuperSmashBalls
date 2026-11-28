# Servidor de salas e filas

Junta os jogadores (por código ou fila) e repassa os dados. Quem roda a partida é o jogador host.

## Rodar no seu PC

```
npm install
npm start      # ws://localhost:8080 (mude com a variável PORT)
npm test
```

`BOT_WAIT` (segundos, padrão 30) é a espera até os bots completarem a fila.

No jogo: ONLINE > campo "Servidor". No mesmo PC use `ws://localhost:8080`.

## Hospedar (etapa de publicação, ainda não feita)

Qualquer serviço que rode Node 18+ com WebSocket serve (ex.: Render: raiz `server`,
build `npm install`, start `npm start`). A porta vem de `PORT`.
O site em HTTPS só aceita endereço `wss://`.

## Limites

Salas de até 6 jogadores, filas 1x1 e Livre, 200 salas, 300 mensagens e 2 MB por segundo por conexão.
Não há login: o código da sala é o único controle de acesso.
