extends Node
## Teste do online com duas instâncias. Precisa do servidor com espera curta pelos bots:
##   cd server && BOT_WAIT=4 node server.js
## Uso: Godot --headless --path . res://tests/test_online.tscn -- host <pasta>
##      Godot --headless --path . res://tests/test_online.tscn -- guest <pasta>
## Com "shots" como 3º argumento (sem --headless), salva capturas das telas na pasta.
## Cobre: sala privada com código, fila 1x1 (com treino), saída no meio da luta (bot assume),
## fila livre com bots e dois jogadores no mesmo aparelho.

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
	if fails == 0 and host:
		await _queue_ffa_two_local()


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
	on._press("w_wait")
	on._press("search")
	_check(on.queue_size == "ffa", "com 2 no PC a fila é a livre")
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
