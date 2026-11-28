extends Node
## Teste do online com duas instâncias. Precisa do servidor com espera curta pelos bots:
##   cd server && BOT_WAIT=4 node server.js
## Uso: Godot --headless --path . res://tests/test_online.tscn -- host <pasta>
##      Godot --headless --path . res://tests/test_online.tscn -- guest <pasta>
## Com "shots" como 3º argumento (sem --headless), salva capturas das telas na pasta.
## Cobre: sala privada com código, fila 1x1 (com treino), saída no meio da luta (bot assume),
## sala com times e fogo amigo, grupo na fila 2x2 com bots, fila livre com bots e dois
## jogadores no mesmo aparelho.

var main
var on
var role := "host"
var host := true
var dir := "user://"
var shots := false
var fails := 0


func _ready() -> void:
	var a := Array(OS.get_cmdline_user_args()).filter(func(s): return not String(s).begins_with("--"))
	if a.size() > 0:
		role = a[0]
	if a.size() > 1:
		dir = a[1]
	shots = a.size() > 2 and a[2] == "shots"
	host = role == "host"
	main = load("res://main.tscn").instantiate()
	add_child(main)
	await _frames(5)
	on = main.online
	if on == null:
		print("[%s] FALHOU: o jogo não carregou" % role)
		get_tree().quit(1)
		return
	Net.persist = false   # o teste não troca o apelido nem o servidor salvos do jogador
	Net.country = "BR"
	Net.state = "SP"
	await _run()
	print("[%s] %s" % [role, "OK" if fails == 0 else "FALHOU (%d)" % fails])
	get_tree().quit(0 if fails == 0 else 1)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _until(cond: Callable, what: String, secs := 20.0) -> bool:
	var t := 0.0
	while not cond.call():
		await get_tree().physics_frame
		t += 1.0 / 60.0
		if t > secs:
			_check(false, "tempo esgotado: " + what)
			return false
	return true


func _check(ok: bool, what: String) -> void:
	if not ok:
		fails += 1
	print("[%s] %s %s" % [role, "ok " if ok else "ERRO", what])


func _put(name: String, value: Variant) -> void:
	var f := FileAccess.open(dir.path_join(name), FileAccess.WRITE)
	f.store_string(var_to_str(value))
	f.close()


func _read(name: String) -> Variant:
	await _until(func(): return FileAccess.file_exists(dir.path_join(name)), "arquivo " + name, 60.0)
	await _frames(3)
	return str_to_var(FileAccess.get_file_as_string(dir.path_join(name)))


func _shot(name: String) -> void:
	if not shots:
		return
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(dir.path_join("%s_%s.png" % [role, name]))


func _tap(action: String, frames := 4) -> void:
	await get_tree().process_frame   # a tecla vale para o quadro que vai começar
	Input.action_press(action)
	await _frames(frames)
	Input.action_release(action)
	await _frames(4)


func _ready_all(chars: Array) -> void:
	var mine: Array = on._mine()
	for k in mine.size():
		on._set_seat(mine[k], chars[k], true)


func _run() -> void:
	await _shot("0_titulo")
	main.title_sel = 0
	main._title_confirm()
	on._nick.text = "Anfitriao" if host else "Convidado"
	await _frames(3)
	await _shot("1_hub")
	await _private_room()
	if fails == 0:
		await _queue_1v1()
	if fails == 0:
		await _teams_room()
	if fails == 0:
		await _party_2v2()
	if fails == 0 and host:
		await _queue_ffa_two_local()


func _join_room_of(file: String) -> bool:
	if host:
		on._press("create")
		if not await _until(func(): return on.screen == "room", "criar sala"):
			return false
		_put(file, Net.code)
		return await _until(func(): return Net.peers.size() == 2, "convidado entrar", 60.0)
	on._code.text = await _read(file)
	on._press("join")
	return await _until(func(): return on.screen == "room", "entrar na sala")


func _teams_room() -> void:
	print("[%s] -- sala com times" % role)
	on.devices = [""]
	if not await _join_room_of("code_t.txt"):
		return
	if host:
		await _frames(20)
		on._press("format")
		_check(on.teams_on and not on.friendly, "times ligados na sala")
		await _frames(30)
		await _shot("12_sala_times")
		on._press("start")
	else:
		_check(await _until(func(): return on.teams_on, "opção de times chegar", 30.0), "convidado vê os times")
	if not await _until(func(): return on.screen == "pick" and on.seats.size() == 2, "escolha com times"):
		return
	var mine: int = on._mine()[0]
	_check(int(on.seats[0]["team"]) == 1 and int(on.seats[1]["team"]) == 2, "um em cada time")
	# o convidado troca para o time do host: os bots formam o outro
	if not host:
		on._press("swap")
	_check(await _until(func(): return on.seats.all(func(s): return int(s["team"]) == 1), "troca de time"), "os dois no azul")
	await _frames(20)
	await _shot("13_escolha_times")
	on._set_seat(mine, 0, true)
	if not await _until(func(): return on.screen == "match" and main.fighters.size() == 4, "partida 2 x 2 com bots"):
		return
	var t: Array = main.fighters.map(func(f): return f.team)
	_check(t == [1, 1, 2, 2], "times na luta: %s" % [t])
	if host:
		main.stage.hz.clear()
		var a: Node = main.fighters[0]
		var b: Node = main.fighters[1]
		var hit := {"dmg": 5.0, "base": 100.0, "scale": 1.0, "angle": 45.0}
		a.invincible = 0.0
		b.invincible = 0.0
		main.fighters[2].invincible = 0.0
		_check(not b.take_hit(hit, 1, a) and b.percent == 0.0, "sem fogo amigo o parceiro não leva dano")
		_check(a._nearest_enemy().team == 2, "a mira ignora o parceiro")
		_check(main.fighters[2].take_hit(hit, 1, a), "o rival leva dano")
		b.friendly_fire = false
		a.friendly_fire = true
		_check(b.take_hit(hit, 1, a) and b.percent > 0.0, "com fogo amigo o parceiro leva dano")
		await _frames(60)
		await _shot("14_luta_times")
		# um eliminado do azul não acaba a partida; o time vermelho inteiro fora, sim
		for i in [1, 2]:
			main.fighters[i].stocks = 1
			main.fighters[i].invincible = 0.0
			main.fighters[i]._ko()
		await _frames(30)
		_check(main.st == main.S.FIGHT, "a luta segue enquanto os dois times têm alguém")
		main.fighters[3].stocks = 1
		main.fighters[3]._ko()
	await _until(func(): return main.st == main.S.OVER, "fim por times")
	await _frames(20)
	_check(main.msg.text.contains("TIME AZUL"), "vencedor por time: " + main.msg.text)
	await _shot("15_fim_times")
	if host:
		await _read("t_done.txt")
		on._press("leave")
	else:
		_put("t_done.txt", 1)
		await _until(func(): return on.screen == "hub", "sala fechar")


func _party_2v2() -> void:
	print("[%s] -- grupo na fila 2x2" % role)
	if not await _join_room_of("code_p.txt"):
		return
	if host:
		await _frames(30)
		await _shot("16_sala_grupo")
		on._press("party")
		_check(on.screen == "queue" and not on._size_ok("1v1") and on._size_ok("2v2"), "o dono escolhe a fila do grupo")
		on._press("size_2v2")
		on._press("w_wait")
		await _frames(10)
		await _shot("17_fila_grupo")
		on._press("search")
	else:
		on.train_wait = true
		_check(await _until(func(): return on.screen == "search" and on.training, "convidado ir para a busca", 30.0),
			"o convidado vai junto para a busca")
	if not await _until(func(): return on.screen == "pick" and on.seats.size() == 4, "partida 2x2", 40.0):
		return
	var humans: Array = on.seats.filter(func(s): return int(s["bot"]) == 0)
	_check(Net.party_size == 2 and Net.party_leader == host, "grupo de 2 na partida")
	_check(humans.size() == 2 and humans[0]["team"] == humans[1]["team"], "o grupo fica no mesmo time")
	_check(on._team_count(1) == 2 and on._team_count(2) == 2, "bots completam o outro time")
	_ready_all([5 if host else 6])
	if not await _until(func(): return on.screen == "match" and main.fighters.size() == 4, "luta 2x2"):
		return
	if Net.is_host():
		main.stage.hz.clear()
		await _frames(60)
		for f in main.fighters:
			if f.ai != null:
				f.stocks = 1
				f._ko()
	if not await _until(func(): return main.st == main.S.OVER, "fim do 2x2"):
		return
	await _frames(20)
	await _shot("18_fim_grupo")
	# o líder leva o grupo para outra partida; o convidado cancela e os dois voltam para a sala
	if host:
		await _read("p_over.txt")
		on._press("again")
	else:
		_put("p_over.txt", 1)
	if not await _until(func(): return on.screen == "search", "grupo procurar de novo"):
		return
	await _frames(30)
	if not host:
		on._press("cancel")
	_check(await _until(func(): return on.screen == "room" and Net.peers.size() == 2, "voltar para a sala", 20.0),
		"cancelar devolve o grupo à sala")
	_check(not Net.is_queue and not on.training and main.net_role == "", "sala do grupo limpa")
	if host:
		await _read("p_done.txt")
		on._press("back")
	else:
		_put("p_done.txt", 1)
		await _until(func(): return on.screen == "hub", "sala fechar")
	await _frames(10)


func _private_room() -> void:
	print("[%s] -- sala privada" % role)
	if host:
		on._press("create")
		if not await _until(func(): return on.screen == "room", "criar sala"):
			return
		_put("code.txt", Net.code)
		await _until(func(): return Net.peers.size() == 2, "convidado entrar", 40.0)
		await _frames(30)
		await _shot("2_sala")
		on._press("start")
	else:
		on._code.text = await _read("code.txt")
		on._press("join")
		if not await _until(func(): return on.screen == "room", "entrar na sala"):
			return
	if not await _until(func(): return on.screen == "pick" and on.seats.size() == 2, "escolha de personagem"):
		return
	on._set_seat(on._mine()[0], 1 if host else 2, false)
	await _frames(40)
	_check(int(on.seats[0]["cur"]) == 1 and int(on.seats[1]["cur"]) == 2, "escolhas chegam nos dois lados")
	_ready_all([1 if host else 2])
	if not await _until(func(): return on.screen == "match" and main.fighters.size() == 2, "partida começar"):
		return
	_check(main.net_role == ("host" if host else "client"), "papel na partida")
	_check(int(main.fighters[1].char_id) == 2, "personagem do convidado")
	if host:
		main.stage.hz.clear()
		var g: Node = main.fighters[1]
		await _frames(30)
		var x0: float = g.position.x
		_put("go.txt", x0)
		_check(await _until(func(): return g.position.x < x0 - 60.0, "botões do convidado moverem o lutador"), "entrada remota")
		await _until(func(): return int(g.used_slots.size()) > 0, "golpe do convidado")
		await _frames(60)
		_put("state.txt", [main.fighters[0].position, g.position, g.percent])
		g.percent = 77.0
		await _frames(40)
		await _shot("3_luta")
		await _read("seen.txt")
		g.stocks = 1
		g._ko()
		await _until(func(): return main.st == main.S.OVER, "fim de partida")
		await _frames(40)
		await _shot("4_fim")
		on._press("rematch")
		_check(await _until(func(): return on.screen == "pick", "revanche"), "revanche volta para a escolha")
		_check(await _until(func(): return on.screen == "room" and Net.peers.size() == 1, "convidado sair"), "host volta para a sala")
		_check(main.net_role == "" and main.fighters.is_empty(), "partida desmontada")
		on._press("back")
		_check(on.screen == "hub", "host volta ao menu online")
	else:
		await _read("go.txt")
		await _tap("kb1_left", 25)
		await _tap("kb1_attack")
		var state: Array = await _read("state.txt")
		await _frames(20)
		for i in 2:
			var f: Node2D = main.fighters[i]
			_check(f.position.distance_to(state[i]) < 40.0, "posição do lutador %d (%s x %s)" % [i, f.position, state[i]])
		await _until(func(): return absf(main.fighters[1].percent - 77.0) < 0.1, "dano chegar")
		_check(main.fighters[1].tag_name == "Convidado", "apelido no lutador")
		_put("seen.txt", 1)
		await _until(func(): return main.st == main.S.OVER, "fim de partida")
		_check(main.msg.text.contains("VENCEU"), "texto do vencedor: " + main.msg.text)
		await _frames(20)
		on._press("rematch")
		await _until(func(): return on.screen == "pick", "revanche")
		await _frames(30)
		on._press("back")
		_check(on.screen == "hub" and main.net_role == "", "convidado volta ao menu online")


func _queue_1v1() -> void:
	print("[%s] -- fila 1x1" % role)
	on._press("queue")
	await _frames(10)
	await _shot("5_fila")
	on._press("size_1v1")
	# o convidado treina enquanto procura; o host entra um pouco depois
	on._press("w_wait" if host else "w_train")
	if host:
		await _read("q_guest.txt")
		await _frames(30)
		on._press("search")
	else:
		on._press("search")
		await _until(func(): return on.training and main.st == main.S.FIGHT, "treino durante a busca", 10.0)
		_check(on.screen == "search" and main.mode == "training" and main.fighters.size() == 2, "treino durante a busca")
		await _until(func(): return not on.queue_info.is_empty(), "aviso da fila", 3.0)
		await _frames(10)
		await _shot("6_treino")
		_put("q_guest.txt", 1)
	if not await _until(func(): return on.screen == "pick" and on.seats.size() == 2, "partida encontrada", 30.0):
		return
	_check(Net.is_queue and not on.training and on.seats.all(func(s): return int(s["bot"]) == 0), "dois humanos, sem bots")
	_ready_all([3 if host else 4])
	if not await _until(func(): return on.screen == "match" and main.fighters.size() == 2, "partida da fila"):
		return
	_check(main.mode == "versus" and main.fighters[0].tag_name != "", "partida em modo versus")
	# na fila, quem espera há mais tempo é o host da rede (aqui, o processo "guest")
	if Net.is_host():
		await _read("left.txt")
		var bot_ok := await _until(func(): return main.fighters.any(func(f): return f.ai != null), "bot assumir", 10.0)
		_check(bot_ok and on.screen == "match", "quem sai é substituído por um bot")
		await _frames(60)
		on._press("leave")
		_check(on.screen == "hub" and main.net_role == "", "host sai da partida")
	else:
		await _frames(60)
		on._press("leave")
		_check(on.screen == "hub", "sai no meio da luta")
		_put("left.txt", 1)


func _queue_ffa_two_local() -> void:
	print("[%s] -- fila livre, 2 no mesmo PC, com bots" % role)
	on.devices = ["kb1", "kb2"]
	await _frames(5)
	await _shot("7_hub_2p")
	on._press("queue")
	_check(on._size_ok("2v2") and not on._size_ok("1v1"), "dois no PC: 2x2 liberada, 1x1 não")
	on._press("size_ffa")
	on._press("w_wait")
	on._press("search")
	_check(on.queue_size == "ffa", "fila livre com 2 no PC")
	await _frames(40)
	await _shot("8_busca")
	if not await _until(func(): return on.screen == "pick", "bots completarem", 30.0):
		return
	var bots: int = on.seats.filter(func(s): return int(s["bot"]) > 0).size()
	_check(on.seats.size() == 4 and bots == 2, "2 jogadores + 2 bots (%d assentos, %d bots)" % [on.seats.size(), bots])
	await _frames(20)
	await _tap("kb2_right")
	await _tap("kb2_attack")
	_check(bool(on.seats[1]["ready"]) and int(on.seats[1]["cur"]) == 0, "o 2º jogador escolhe com o próprio teclado")
	await _shot("9_escolha")
	await _tap("kb1_attack")
	if not await _until(func(): return on.screen == "match" and main.fighters.size() == 4, "partida com bots"):
		return
	main.stage.hz.clear()
	for f in main.fighters:
		if f.ai != null:
			f.input_locked = true   # bots parados: um golpe deles atrapalharia a medida
	await _frames(90)
	var p2: Node = main.fighters[1]
	var x0: float = p2.position.x
	await _tap("kb2_left", 25)
	_check(p2.position.x < x0 - 40.0, "o 2º teclado move o 2º lutador (%.0f -> %.0f)" % [x0, p2.position.x])
	await _shot("10_luta4")
	for i in range(1, 4):
		main.fighters[i].stocks = 1
		main.fighters[i]._ko()
	await _until(func(): return main.st == main.S.OVER, "fim com bots")
	await _frames(20)
	await _shot("11_fim_fila")
	on._press("again")
	_check(on.screen == "search", "outra partida volta para a fila")
	_check(await _until(func(): return on.screen == "pick", "achar outra", 30.0), "achou outra partida")
	on._press("back")
	_check(on.screen == "hub" and main.net_role == "", "sai pelo menu")
	# cancelar durante o treino
	on.devices = [""]
	on._press("queue")
	on._press("w_train")
	on._press("search")
	await _frames(20)
	_check(on.training, "treino ligado")
	_check(main.online.leave_training() and on.screen == "search" and main.st == main.S.ONLINE, "sair do treino mantém a busca")
	on._press("cancel")
	_check(on.screen == "queue" and not on.training, "cancelar a busca")
	on._press("back")
	on._press("back")
	_check(main.st == main.S.TITLE and on.screen == "", "volta ao título")
