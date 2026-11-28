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

## Hospedar no Render (grátis)

O arquivo `render.yaml`, na raiz do repositório, já descreve o serviço.

1. Crie a conta em https://render.com entrando com o GitHub.
2. No painel: **New > Blueprint**, escolha o repositório `SuperSmashBalls` e confirme (**Apply**).
3. Quando o serviço ficar "Live", copie o endereço (algo como `https://super-smash-balls.onrender.com`).
   Abrindo no navegador deve aparecer "Super Smash Balls: servidor ligado".
4. Troque `https://` por `wss://` e coloque em `DEFAULT_URL`, em `scripts/net.gd`. Depois publique o jogo.
   Para testar antes, cole o endereço `wss://...` no campo "Servidor" da tela ONLINE.

No plano grátis o servidor dorme depois de ~15 min sem uso: a primeira conexão pode levar cerca de
1 minuto (o jogo espera até 70 s). Não há região no Brasil; a mais próxima é a Virgínia (EUA), e todo
o tráfego da partida passa por ela.

Outro serviço que rode Node 18+ com WebSocket também serve (raiz `server`, start `npm start`,
porta pela variável `PORT`). O site em HTTPS só aceita endereço `wss://`.

## Filas e grupos

Filas `1v1`, `2v2`, `3v3` e `ffa`. O dono de uma sala privada pode levar a sala inteira para a fila
(menos 1v1); nas filas com times o grupo fica junto. Se alguém do grupo cancela ou cai, os outros
voltam para a sala com o mesmo código.

## Limites

Salas de até 6 jogadores, 200 salas, 300 mensagens e 2 MB por segundo por conexão.
Não há login: o código da sala é o único controle de acesso.
