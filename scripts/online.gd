extends Node2D
## Modo online: telas (entrada, filas, busca, sala, escolha de personagem) e a partida em rede.
## Filas 1x1, 2x2, 3x3 e Livre com bots, sala privada com código (com ou sem times), grupo na
## fila e até 2 jogadores por aparelho.
## O host roda a partida; os outros enviam os botões e exibem o estado que recebem (netsync.gd).

const Art := preload("res://scripts/art.gd")
const Chars := preload("res://scripts/characters.gd")
const Stages := preload("res://scripts/stages.gd")
const FighterScript := preload("res://scripts/fighter.gd")
const NetPad := preload("res://scripts/netpad.gd")
const NetSync := preload("res://scripts/netsync.gd")

const PICK_TIME := 30.0
const BOT_LEVEL := 5
const FFA_FILL := 4            # na fila livre os bots completam até 4 lutadores
const SNAP_EVERY := 2          # quadros de física entre fotos (30 por segundo)
const FULL_EVERY := 60         # fotos entre duas fotos completas
const PKT_INPUT := 1
const PKT_SNAP := 2
const PKT_START := 3
const PANEL := Color(0.05, 0.09, 0.18, 0.88)
const GOLD := Color("f0c24a")
const INK_UI := Color("14233f")
const GREEN := Color("8affb0")
const COUNTRIES := [["BR", "Brasil"], ["PT", "Portugal"], ["AR", "Argentina"], ["US", "Estados Unidos"], ["XX", "Outro país"]]
const BR_STATES := ["AC", "AL", "AP", "AM", "BA", "CE", "DF", "ES", "GO", "MA", "MT", "MS", "MG", "PA", "PB", "PR", "PE",
	"PI", "RJ", "RN", "RS", "RO", "RR", "SC", "SP", "SE", "TO"]
const SIZE_NAMES := {"1v1": "1x1", "2v2": "2x2", "3v3": "3x3", "ffa": "Livre"}
const SIZE_NEED := {"1v1": 2, "2v2": 4, "3v3": 6, "ffa": 6}
const TEAM_SIZE := {"2v2": 2, "3v3": 3}
const MAX_TEAM := 3           # sala privada com times: no máximo 3 de cada lado

var main: Node                       # main.gd
var screen := ""                     # "" | hub | queue | search | found | room | pick | match
var info := ""                       # aviso mostrado nas telas
var focus := 0

var _fields: CanvasLayer
var _nick: LineEdit
var _code: LineEdit
var _url: LineEdit
var _paste_into: LineEdit             # campo que vai receber o texto colado
var _paste_cb: Variant                # navegador: resposta da área de transferência
var _pending := ""                   # ação a fazer quando o servidor responder
var _opened_frame := -1
var _anim := 0.0
var _copied := 0.0
var _leave_ask := 0.0

# jogadores deste aparelho
var devices: Array = [""]            # "" = qualquer controle; com 2 jogadores, um dispositivo cada
var join_step := 0                   # esperando o 2º jogador: 1 = P1 aperta, 2 = P2 aperta
var _join_p1 := ""
var _last_device := "kb1"

# fila
var queue_size := "1v1"
var train_wait := true               # treinar enquanto procura
var training := false                # treino em andamento por baixo da busca
var search_t := 0.0
var queue_info: Dictionary = {}
var party_mode := false              # o dono da sala está escolhendo a fila para o grupo

# opções do host
var teams_on := false                # sala privada em times
var friendly := false                # fogo amigo

# escolha de personagem: seats = [{peer, local, name, cur, ready, bot, team}]
var seats: Array = []
var stage_pick := 0
var pick_t := PICK_TIME
var _go_t := 0.0
var _lobby_t := 0.0

# partida
var sync := NetSync.new()
var pads: Dictionary = {}            # host: "peer:local" -> NetPad
var order: Array = []                # assento de cada lutador, na ordem de main.fighters
var rematch: Array = []              # aparelhos que aceitaram a revanche
var _tick := 0
var _snaps := 0
var _last_masks: Array = [-1, -1]


func _ready() -> void:
	z_index = 150
	process_physics_priority = -100   # os botões entram antes dos lutadores no mesmo quadro
	_fields = CanvasLayer.new()
	_fields.layer = 2
	add_child(_fields)
	_nick = _field(Rect2(798, 196, 364, 46), "Seu apelido", 14, 24)
	_url = _field(Rect2(798, 548, 270, 40), "wss://...", 200, 14)
	_code = _field(Rect2(90, 436, 380, 56), "CÓDIGO", 5, 30)
	_code.text_submitted.connect(func(_t): _press("join"))
	_code.text_changed.connect(func(t: String):
		var c := _code.caret_column
		_code.text = t.to_upper()
		_code.caret_column = c)
	_show_fields(false)
	Net.welcomed.connect(_on_welcomed)
	Net.room_changed.connect(_on_room)
	Net.left_room.connect(_on_left_room)
	Net.failed.connect(_on_failed)
	Net.disconnected.connect(_on_disconnected)
	Net.relayed.connect(_on_relay)
	Net.packet.connect(_on_packet)
	Net.queued.connect(func(i: Dictionary): queue_info = i)
	Net.searching.connect(_on_searching)
	Net.cancelled.connect(_on_cancelled)


func _field(r: Rect2, placeholder: String, max_len: int, size: int) -> LineEdit:
	var e := LineEdit.new()
	e.position = r.position
	e.size = r.size
	e.placeholder_text = placeholder
	e.max_length = max_len
	e.context_menu_enabled = false
	e.add_theme_font_override("font", Art.font())
	e.add_theme_font_size_override("font_size", size)
	e.add_theme_color_override("font_color", INK_UI)
	e.add_theme_color_override("font_placeholder_color", Color(0.3, 0.36, 0.48))
	e.add_theme_color_override("caret_color", INK_UI)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color.WHITE
	sb.set_corner_radius_all(18)
	sb.content_margin_left = 16.0
	sb.content_margin_right = 16.0
	e.add_theme_stylebox_override("normal", sb)
	var sf := sb.duplicate() as StyleBoxFlat
	sf.draw_center = false
	sf.border_color = GOLD
	sf.set_border_width_all(4)
	e.add_theme_stylebox_override("focus", sf)
	_fields.add_child(e)
	return e


func _show_fields(on: bool) -> void:
	for e in [_nick, _url, _code]:
		e.visible = on
		if not on:
			e.release_focus()


## Botão COLAR. No navegador o Ctrl+V dentro do jogo não é confiável: lê a área de transferência
## pela página e, se o navegador negar, abre uma caixa dele onde dá para colar.
func _paste(into: LineEdit) -> void:
	_paste_into = into
	if not OS.has_feature("web"):
		_apply_paste(DisplayServer.clipboard_get())
		return
	_paste_cb = JavaScriptBridge.create_callback(func(args: Array): _apply_paste(str(args[0])))
	JavaScriptBridge.get_interface("window").ssbPaste = _paste_cb
	JavaScriptBridge.eval("""
		(navigator.clipboard && navigator.clipboard.readText ? navigator.clipboard.readText() : Promise.reject())
			.then(function (t) { window.ssbPaste(t); })
			.catch(function () { window.ssbPaste(window.prompt('Cole aqui (Ctrl+V):') || ''); });
	""", true)


func _apply_paste(text: String) -> void:
	var t := text.strip_edges()
	if t == "" or _paste_into == null:
		return
	if _paste_into == _code:
		t = t.replace(" ", "").to_upper()
	_paste_into.text = t.left(_paste_into.max_length)
	info = ""


## Aceita o endereço como o site de hospedagem mostra (https://) ou sem nada na frente.
static func server_url(text: String) -> String:
	var u := text.strip_edges().trim_suffix("/")
	if u == "":
		return ""
	if u.begins_with("https://"):
		return "wss://" + u.trim_prefix("https://")
	if u.begins_with("http://"):
		return "ws://" + u.trim_prefix("http://")
	return u if u.contains("://") else "wss://" + u


func _typing() -> bool:
	return _nick.has_focus() or _url.has_focus() or _code.has_focus()


# ---------------------------------------------------------------- entrar e sair

func open() -> void:
	main.st = main.S.ONLINE
	_opened_frame = Engine.get_process_frames()
	if Net.nick == "":
		Net.nick = "Bola%d" % (randi() % 900 + 100)
	_nick.text = Net.nick
	_url.text = Net.url
	_code.text = ""
	info = ""
	join_step = 0
	_set_screen("hub")


func _set_screen(s: String) -> void:
	screen = s
	focus = 0
	_show_fields(s == "hub")
	queue_redraw()


## Chamado ao voltar para o título: derruba a busca, a partida e a conexão.
func shutdown() -> void:
	if screen == "":
		return
	_stop_training()
	_end_match()
	_pending = ""
	Net.close()
	_set_screen("")


func _read_profile() -> void:
	var n := _nick.text.strip_edges()
	if n != "" and n != Net.nick:
		Net.nick = n
		Net.close()
	var u := server_url(_url.text)
	if u == "":
		u = Net.DEFAULT_URL
	_url.text = u
	if u != Net.url:
		Net.url = u
		Net.close()
	Net.save_settings()


## Conecta (se preciso) e então cria sala, entra numa sala ou entra na fila.
func _request(action: String) -> void:
	_read_profile()
	if Net.is_online():
		Net.close()   # reconecta para o apelido novo valer
	_pending = action
	info = "Conectando ao servidor... (pode levar até 1 minuto)"
	Net.connect_server()


func _on_welcomed() -> void:
	info = ""
	match _pending:
		"create":
			Net.create_room(devices.size())
		"join":
			Net.join_room(_code.text, devices.size())
		"queue":
			Net.join_queue(queue_size, devices.size())
	_pending = ""


func _on_failed(msg: String) -> void:
	info = msg
	if screen == "search":
		_stop_training()
		_set_screen("queue")


func _on_disconnected(reason: String) -> void:
	if screen == "":
		return
	_pending = ""
	_back_to_hub(reason)


func _on_left_room(reason: String) -> void:
	if screen == "":
		return
	_back_to_hub(reason)


func _back_to_hub(reason: String) -> void:
	_stop_training()
	_end_match()
	info = reason
	party_mode = false
	_nick.text = Net.nick
	_url.text = Net.url
	_set_screen("hub")


# ---------------------------------------------------------------- fila

## Quantos jogadores entram juntos na fila.
func _company() -> int:
	return _seat_count() if party_mode else devices.size()


func _size_ok(size: String) -> bool:
	if size == "1v1":
		return not party_mode and devices.size() == 1
	return _company() <= int(TEAM_SIZE.get(size, 6))


func _fix_size() -> void:
	if not _size_ok(queue_size):
		queue_size = "ffa"


## O dono da sala levou o grupo para a fila (os outros chegam aqui).
func _on_searching(size: String) -> void:
	if screen == "":
		return
	queue_size = size
	party_mode = false
	if screen == "search":
		return
	search_t = 0.0
	queue_info = {}
	info = ""
	_end_match()
	_set_screen("search")
	if train_wait:
		_start_training()


func _on_cancelled(by: String) -> void:
	info = "" if by == Net.nick else "%s cancelou a busca." % by


func _start_search() -> void:
	_fix_size()
	party_mode = false
	info = ""
	search_t = 0.0
	queue_info = {}
	_end_match()
	_set_screen("search")
	if Net.is_online():
		Net.join_queue(queue_size, devices.size())
	else:
		_request("queue")
	if train_wait:
		_start_training()


func _cancel_search() -> void:
	_stop_training()
	_pending = ""
	if Net.party_size > 1 and Net.is_online():
		Net.cancel_queue()   # o grupo inteiro volta para a sala
		return
	Net.close()
	info = ""
	_set_screen("queue")


## Treino de verdade (offline) por baixo da busca; a partida encontrada o interrompe.
func _start_training() -> void:
	if training:
		return
	training = true
	var pf: String = devices[0] if devices[0] != "" else _last_device
	main.mode = "training"
	main.train_ai = 0
	main.slots = [pf]
	main.entries = [
		{"kind": "human", "prefix": pf, "label": "P1", "color": main.COLORS[0], "cursor": 0, "locked": true, "level": 0},
		{"kind": "dummy", "prefix": pf, "label": "BONECO", "color": Color("9aa5b8"), "cursor": 0, "locked": true, "level": 0}]
	var old: int = main.stage_sel
	main.stage_sel = 1
	main._start_match()
	main.stage_sel = old


func _stop_training() -> void:
	if not training:
		return
	training = false
	if main.paused:
		main._close_pause()
	main._clear_fighters()
	main.feed.clear()
	main.msg.text = ""
	main.hint.text = ""
	Art.pal = Stages.palette(0)
	main.st = main.S.ONLINE


## "Sair" no menu de pausa do treino volta para a tela de busca (a busca continua).
func leave_training() -> bool:
	if not training:
		return false
	_stop_training()
	_opened_frame = Engine.get_process_frames()
	return true


func searching() -> bool:
	return screen == "search"


# ---------------------------------------------------------------- sala e escolha

func _on_room() -> void:
	if Net.is_queue:
		if screen == "search":
			_stop_training()
			Sfx.play("menu_ok")
			info = ""
			_set_screen("found")
			if Net.is_host():
				_host_pick()
			return
	elif screen == "hub" or screen == "search":
		if screen == "hub":
			info = ""
		_stop_training()
		_set_screen("room")
		Sfx.play("menu_ok")
	if Net.is_host():
		_host_departures()
		if screen == "room" or screen == "queue":
			_send_opts()


func _send_opts() -> void:
	Net.relay({"k": "opts", "teams": teams_on, "ff": friendly})


func _present(peer: int) -> bool:
	for p in Net.peers:
		if int(p["id"]) == peer:
			return true
	return false


func _seat_count() -> int:
	var n := 0
	for p in Net.peers:
		n += int(p["players"])
	return n


## Host: alguém saiu. Na luta um bot assume; na fila o bot entra na escolha.
func _host_departures() -> void:
	if screen == "pick":
		var lost := false
		for s in seats:
			if int(s["bot"]) == 0 and not _present(int(s["peer"])):
				lost = true
				s["bot"] = BOT_LEVEL
				s["ready"] = true
				s["name"] = "BOT"
				s["peer"] = 0
		var joined := not Net.is_queue and Net.peers.any(func(p): return not seats.any(
			func(s): return int(s["peer"]) == int(p["id"])))
		if joined and not lost:
			_host_pick()
		elif lost and not Net.is_queue:
			if _seat_count() < 2:
				_end_match()
				info = "O outro jogador saiu."
				_set_screen("room")
			else:
				_host_pick()
		elif lost:
			_send_lobby()
	elif screen == "match":
		for i in mini(order.size(), main.fighters.size()):
			var s: Dictionary = order[i]
			var f: Node = main.fighters[i]
			if int(s["bot"]) == 0 and not _present(int(s["peer"])):
				s["bot"] = BOT_LEVEL
				pads.erase(_key(s))
				f.remote = null
				f.prefix = ""
				f.setup_ai(BOT_LEVEL)
				f.tag_name = f.tag_name + " (bot)"
				main.feed.append({"text": "%s saiu: um bot assumiu" % s["name"], "color": GOLD, "t": 0.0})
		for id in rematch.duplicate():
			if not _present(id):
				rematch.erase(id)
		Net.relay({"k": "rematch_state", "ids": rematch})
		if main.st == main.S.OVER and _all_voted():
			_next_round()


func _key(s: Dictionary) -> String:
	return "%d:%d" % [int(s["peer"]), int(s["local"])]


func _team_count(t: int) -> int:
	return seats.filter(func(s): return int(s["team"]) == t).size()


func _team_match() -> bool:
	return seats.any(func(s): return int(s["team"]) > 0)


func _add_bot(team: int) -> void:
	var k := seats.filter(func(s): return int(s["bot"]) > 0).size() + 1
	seats.append({"peer": 0, "local": 0, "name": "BOT %d" % k, "cur": randi() % 16, "ready": true, "bot": BOT_LEVEL, "team": team})


## Host: abre a escolha de personagem para a sala toda.
func _host_pick() -> void:
	_end_match()
	var old_teams: Dictionary = {}
	for s in seats:
		if int(s["bot"]) == 0:
			old_teams[_key(s)] = int(s["team"])
	seats.clear()
	var teams: bool = TEAM_SIZE.has(Net.queue_size) if Net.is_queue else teams_on
	for p in Net.peers:
		for l in int(p["players"]):
			var n := String(p["name"]) + (" 2" if l == 1 else "")
			var s := {"peer": int(p["id"]), "local": l, "name": n, "cur": (seats.size() * 3) % 16, "ready": false, "bot": 0, "team": 0}
			if teams:
				var t: int = int(p["team"]) if Net.is_queue else int(old_teams.get(_key(s), 0))
				if t == 0 or (not Net.is_queue and _team_count(t) >= MAX_TEAM):
					t = 1 if _team_count(1) <= _team_count(2) else 2
				s["team"] = t
			seats.append(s)
	if Net.is_queue:
		if teams:
			for t in [1, 2]:
				while _team_count(t) < int(TEAM_SIZE[Net.queue_size]):
					_add_bot(t)
		else:
			while seats.size() < (2 if Net.queue_size == "1v1" else FFA_FILL):
				_add_bot(0)
	stage_pick = randi() % Stages.count()
	pick_t = PICK_TIME
	_go_t = 0.0
	_set_screen("pick")
	_send_lobby()


func _send_lobby() -> void:
	var list: Array = []
	for s in seats:
		list.append([s["peer"], s["local"], s["name"], s["cur"], s["ready"], s["bot"], s["team"]])
	Net.relay({"k": "lobby", "seats": list, "stage": stage_pick, "time": pick_t, "ff": friendly})


## Índices (em seats) dos jogadores deste aparelho.
func _mine() -> Array:
	var out: Array = []
	for i in seats.size():
		if int(seats[i]["bot"]) == 0 and int(seats[i]["peer"]) == Net.my_id:
			out.append(i)
	return out


func _set_seat(i: int, cur: int, ready: bool) -> void:
	var s: Dictionary = seats[i]
	s["cur"] = cur
	s["ready"] = ready
	if Net.is_host():
		_send_lobby()
	else:
		Net.relay({"k": "pick", "local": s["local"], "cur": cur, "ready": ready})


## Sala privada: troca o jogador de time, se houver vaga do outro lado.
func _switch_team(i: int) -> void:
	var t := 3 - int(seats[i]["team"])
	if _team_count(t) >= MAX_TEAM:
		return
	seats[i]["team"] = t
	_send_lobby()


## Pedido de troca de time de um jogador deste aparelho.
func _ask_switch(i: int) -> void:
	if i < 0 or Net.is_queue or not _team_match():
		return
	Sfx.play("menu_mover")
	if Net.is_host():
		_switch_team(i)
	else:
		Net.relay({"k": "team", "local": seats[i]["local"]})


func _on_relay(from: int, d: Dictionary) -> void:
	var k := String(d.get("k", ""))
	if Net.is_host():
		match k:
			"pick":
				if screen != "pick":
					return
				for s in seats:
					if int(s["peer"]) == from and int(s["local"]) == int(d.get("local", 0)):
						s["cur"] = clampi(int(d.get("cur", 0)), 0, main.RANDOM_ID)
						s["ready"] = bool(d.get("ready", false))
				_send_lobby()
			"team":
				if screen != "pick" or Net.is_queue or not _team_match():
					return
				for i in seats.size():
					if int(seats[i]["peer"]) == from and int(seats[i]["local"]) == int(d.get("local", 0)):
						_switch_team(i)
						break
			"rematch":
				if screen == "match" and main.st == main.S.OVER:
					_add_rematch(from)
		return
	if from != Net.host_id:
		return
	match k:
		"lobby":
			var first := screen != "pick"
			var mine: Dictionary = {}
			if first:
				_stop_training()
				_end_match()
			else:
				for i in _mine():
					mine[int(seats[i]["local"])] = [seats[i]["cur"], seats[i]["ready"]]
			seats.clear()
			for e in d.get("seats", []):
				var s := {"peer": int(e[0]), "local": int(e[1]), "name": String(e[2]), "cur": int(e[3]),
					"ready": bool(e[4]), "bot": int(e[5]), "team": int(e[6])}
				# o meu cursor é o que vale aqui: a resposta atrasada do host não puxa de volta
				if s["peer"] == Net.my_id and s["bot"] == 0 and mine.has(s["local"]):
					s["cur"] = mine[s["local"]][0]
					s["ready"] = mine[s["local"]][1]
				seats.append(s)
			stage_pick = int(d.get("stage", 0))
			pick_t = float(d.get("time", PICK_TIME))
			friendly = bool(d.get("ff", false))
			if first:
				_set_screen("pick")
		"opts":
			teams_on = bool(d.get("teams", false))
			friendly = bool(d.get("ff", false))
		"rematch_state":
			rematch = []
			for id in d.get("ids", []):
				rematch.append(int(id))


# ---------------------------------------------------------------- partida

func _host_start() -> void:
	var teams := _team_match()
	if teams and not Net.is_queue:
		# bots completam o time menor
		var each := maxi(_team_count(1), _team_count(2))
		for t in [1, 2]:
			while _team_count(t) < each:
				_add_bot(t)
	# com times, o azul vem primeiro (lado esquerdo do mapa e do placar)
	var list: Array = seats.duplicate()
	if teams:
		list = seats.filter(func(s): return int(s["team"]) == 1)
		list.append_array(seats.filter(func(s): return int(s["team"]) == 2))
	var players: Array = []
	var in_team := [0, 0, 0]
	for i in list.size():
		var s: Dictionary = list[i]
		var c := int(s["cur"])
		if c >= main.RANDOM_ID:
			c = randi() % 16
		var t := int(s["team"])
		var col: Color = main.COLORS[i % main.COLORS.size()]
		if t > 0:
			col = main.TEAM_COLORS[t][in_team[t] % 3]
			in_team[t] += 1
		players.append({"peer": s["peer"], "local": s["local"], "name": s["name"], "bot": s["bot"], "char": c,
			"color": col, "team": t})
	var proc: Variant = null
	if Stages.is_proc(stage_pick):
		Stages.regenerate()
		proc = Stages.get_stage(stage_pick)
	var cfg := {"players": players, "stage": stage_pick, "pal": Stages.random_palette(), "proc": proc,
		"ff": teams and friendly}
	_send_packet(PKT_START, NetSync.pack(cfg))
	_begin_match(cfg, true)


func _begin_match(cfg: Dictionary, host: bool) -> void:
	_stop_training()
	_end_match()
	main._clear_fighters()
	main._clear_mut()
	main._reset_cheats()
	main.cheats_used = true   # conquistas no online chegam numa etapa futura
	main.mode = "versus"
	main.rule = "classic"
	main.inf_run = false
	main.wins.clear()
	main.items.rate = 1.0
	main.stage.rate = 1.0
	main.net_role = "host" if host else "client"
	var sid := clampi(int(cfg["stage"]), 0, Stages.count() - 1)
	if cfg.get("proc") is Dictionary:
		Stages.set_proc(cfg["proc"])
	main.stage_id = sid
	main.pal_id = int(cfg["pal"])
	Art.pal = Stages.palette(main.pal_id)
	main.stage.load_stage(sid)
	var players: Array = cfg["players"]
	var sp: Array = main._spawns(players.size()).duplicate()
	if players.any(func(p): return int(p.get("team", 0)) > 0):
		sp.sort_custom(func(a, b): return a.x < b.x)
	for i in players.size():
		var p: Dictionary = players[i]
		var bot := int(p["bot"])
		var f = FighterScript.new()
		f.setup(i + 1, "net" if bot == 0 else "", clampi(int(p["char"]), 0, 15), p["color"])
		f.tag_name = String(p["name"])
		f.team = int(p.get("team", 0))
		f.friendly_fire = bool(cfg.get("ff", false))
		if not host:
			f.puppet = true
		elif bot > 0:
			f.setup_ai(bot)
		else:
			var pad = NetPad.new()
			pads[_key(p)] = pad
			f.remote = pad
		f.position = main._spawn_pos(f, sp[i])
		f.facing = 1 if f.position.x < 640.0 else -1
		f.move_used.connect(main._on_move_used)
		main.add_child(f)
		if not host:
			f.set_process(false)
			f.set_physics_process(false)
		main.fighters.append(f)
		order.append({"peer": int(p["peer"]), "local": int(p["local"]), "name": String(p["name"]), "bot": bot})
	if host:
		main._setup_rule()
		main.fxlayer.recording = true
		Sfx.recording = true
		main.fxlayer.rec.clear()
		Sfx.rec.clear()
	else:
		main.stage.set_physics_process(false)
		main.items.set_physics_process(false)
	main.feed.clear()
	main.feed.append({"text": "Mapa: %s" % Stages.get_stage(sid)["name"], "color": GOLD, "t": -2.0})
	for p in players:
		if int(p["peer"]) == Net.my_id and int(p["bot"]) == 0 and int(p.get("team", 0)) > 0:
			var t := int(p["team"])
			main.feed.append({"text": "%s: time %s%s" % [p["name"], main.TEAM_NAMES[t],
				" (fogo amigo!)" if bool(cfg.get("ff", false)) else ""], "color": main.TEAM_COLORS[t][0], "t": -2.0})
	main.msg.text = ""
	main.hint.text = ""
	main.st = main.S.FIGHT
	_tick = 0
	_snaps = 0
	_last_masks = [-1, -1]
	_leave_ask = 0.0
	_set_screen("match")


## Desmonta a partida (se houver) e volta o jogo ao normal.
func _end_match() -> void:
	if main.net_role == "":
		return
	main.net_role = ""
	main.fxlayer.recording = false
	Sfx.recording = false
	main.fxlayer.rec.clear()
	Sfx.rec.clear()
	sync.reset()
	pads.clear()
	order.clear()
	rematch.clear()
	main._clear_fighters()
	main._clear_mut()
	main._reset_cheats()
	main.stage.set_physics_process(true)
	main.items.set_physics_process(true)
	main.feed.clear()
	main.msg.text = ""
	main.hint.text = ""
	main.msg.visible = true
	main.hint.visible = true
	Art.pal = Stages.palette(0)
	main.st = main.S.ONLINE


func _send_packet(type: int, body: PackedByteArray) -> void:
	var b := PackedByteArray([type])
	b.append_array(body)
	Net.send_bytes(b, 0)


func _on_packet(from: int, b: PackedByteArray) -> void:
	if b.size() < 1:
		return
	var type := b[0]
	if Net.is_host():
		if type == PKT_INPUT and b.size() >= 4:
			var key := "%d:%d" % [from, b[1]]
			if pads.has(key):
				pads[key].push(b.decode_u16(2))
		return
	if from != Net.host_id:
		return
	if type == PKT_START:
		var cfg = NetSync.unpack(b.slice(1))
		if cfg is Dictionary and cfg.has("players"):
			_begin_match(cfg, false)
	elif type == PKT_SNAP and main.net_role == "client":
		var snap = NetSync.unpack(b.slice(1))
		if not (snap is Dictionary):
			return
		sync.apply(main, snap)
		for e in snap.get("e", []):
			if String(e[0]) == "s":
				Sfx.play(String(e[1]), float(e[2]))
			elif String(e[1]).ends_with("_fx") and main.fxlayer.has_method(String(e[1])):
				main.fxlayer.callv(String(e[1]), e[2])


func _physics_process(_delta: float) -> void:
	if main.net_role == "":
		return
	var host: bool = main.net_role == "host"
	for l in devices.size():
		var mask := NetPad.read_local(devices[l])
		if host:
			var key := "%d:%d" % [Net.my_id, l]
			if pads.has(key):
				pads[key].push(mask)
		elif mask != _last_masks[l]:
			_last_masks[l] = mask
			var b := PackedByteArray([PKT_INPUT, l, 0, 0])
			b.encode_u16(2, mask)
			Net.send_bytes(b)
	if not host:
		return
	for pad in pads.values():
		pad.tick()
	_tick += 1
	if _tick % SNAP_EVERY != 0:
		return
	var snap := sync.capture(main, _snaps % FULL_EVERY == 0)
	_snaps += 1
	var ev: Array = main.fxlayer.rec.duplicate()
	ev.append_array(Sfx.rec)
	main.fxlayer.rec.clear()
	Sfx.rec.clear()
	snap["e"] = ev
	_send_packet(PKT_SNAP, NetSync.pack(snap))


## Aparelhos que jogaram a partida e continuam aqui (quem entrou depois não vota na revanche).
func _voters() -> Array:
	var out: Array = []
	for s in order:
		var id := int(s["peer"])
		if int(s["bot"]) == 0 and _present(id) and not out.has(id):
			out.append(id)
	return out


func _all_voted() -> bool:
	return not rematch.is_empty() and _voters().all(func(id): return rematch.has(id))


func _add_rematch(id: int) -> void:
	if not rematch.has(id):
		rematch.append(id)
	Net.relay({"k": "rematch_state", "ids": rematch})
	if _all_voted():
		_next_round()


func _next_round() -> void:
	if not Net.is_queue and _seat_count() < 2:
		_end_match()
		_set_screen("room")
		return
	_host_pick()


# ---------------------------------------------------------------- quadro e entrada

func _process(delta: float) -> void:
	var dev := Inputs.any_just("attack")
	if dev == "":
		dev = Inputs.any_just("jump")
	if dev != "":
		_last_device = dev
	if screen == "":
		return
	_anim += delta
	_copied = maxf(_copied - delta, 0.0)
	_leave_ask = maxf(_leave_ask - delta, 0.0)
	if screen == "search":
		search_t += delta
	if main.net_role == "client":
		sync.smooth(main.fighters, delta)
		for p in sync.projs.values():
			if is_instance_valid(p) and p.mode == "fly" and p.boom_t <= 0.0:
				p.position += p.vel * delta
	if screen == "pick":
		_pick_tick(delta)
	if Engine.get_process_frames() != _opened_frame:
		_input_tick()
	queue_redraw()


func _pick_tick(delta: float) -> void:
	pick_t = maxf(pick_t - delta, 0.0)
	if not Net.is_host():
		return
	_lobby_t -= delta
	if _lobby_t <= 0.0:
		_lobby_t = 1.0
		_send_lobby()
	var all := not seats.is_empty()
	for s in seats:
		all = all and bool(s["ready"])
	_go_t = _go_t + delta if all else 0.0
	if _go_t > 0.8 or pick_t <= 0.0:
		_host_start()


func _input_tick() -> void:
	if screen == "match":
		_match_input()
		return
	if screen == "search" and training:
		return   # os controles são do treino; o aviso no topo usa o mouse
	if join_step > 0:
		_join_tick()
		return
	if _typing():
		if Input.is_action_just_pressed("menu_back"):
			_nick.release_focus()
			_url.release_focus()
			_code.release_focus()
		return
	if Input.is_action_just_pressed("menu_back"):
		_press("back")
		return
	if screen == "pick":
		_pick_input()
		return
	_nav()


## Dois no mesmo aparelho: cada jogador aperta ATAQUE no seu teclado ou controle.
func _join_tick() -> void:
	if Input.is_action_just_pressed("menu_back"):
		join_step = 0
		info = ""
		return
	var pf := Inputs.any_just("attack")
	if pf == "":
		return
	if join_step == 1:
		_join_p1 = pf
		join_step = 2
		info = "P2: aperte ATAQUE em outro teclado ou controle  (Esc cancela)"
		Sfx.play("menu_ok")
	elif pf != _join_p1:
		devices = [_join_p1, pf]
		join_step = 0
		info = ""
		Sfx.play("menu_ok")
		_opened_frame = Engine.get_process_frames()


## Navegação por teclado/controle numa lista de botões.
func _nav() -> void:
	var bl := _enabled_buttons()
	if bl.is_empty():
		return
	focus = clampi(focus, 0, bl.size() - 1)
	if Inputs.any_just("up") != "" or Inputs.any_just("left") != "":
		focus = (focus + bl.size() - 1) % bl.size()
		Sfx.play("menu_mover")
	elif Inputs.any_just("down") != "" or Inputs.any_just("right") != "":
		focus = (focus + 1) % bl.size()
		Sfx.play("menu_mover")
	elif Inputs.any_just("attack") != "" or Inputs.any_just("jump") != "" or Input.is_action_just_pressed("start"):
		_press(String(bl[focus]["id"]))


func _match_input() -> void:
	if Input.is_action_just_pressed("menu_back") or (main.st == main.S.FIGHT and Input.is_action_just_pressed("start")):
		if _leave_ask > 0.0 or main.st == main.S.OVER:
			_press("leave")
		else:
			_leave_ask = 3.0
		return
	if main.st == main.S.OVER:
		_nav()


func _just(l: int, a: String) -> bool:
	if devices.size() < 2:
		return Inputs.any_just(a) != ""
	return Inputs.just(devices[l], a)


func _pick_input() -> void:
	for i in _mine():
		var s: Dictionary = seats[i]
		var l := int(s["local"])
		var c := int(s["cur"])
		if s["ready"]:
			if _just(l, "special") or _just(l, "shield"):
				_set_seat(i, c, false)
			continue
		if _just(l, "shield"):
			_ask_switch(i)
			continue
		var n := c
		if c == main.RANDOM_ID:
			if _just(l, "up"):
				n = 12
			elif _just(l, "down"):
				n = 0
		else:
			if _just(l, "left"):
				n = (c / 4) * 4 + (c % 4 + 3) % 4
			if _just(l, "right"):
				n = (c / 4) * 4 + (c % 4 + 1) % 4
			if _just(l, "up"):
				n = c - 4 if c >= 4 else main.RANDOM_ID
			if _just(l, "down"):
				n = c + 4 if c < 12 else main.RANDOM_ID
		if n != c:
			Sfx.play("menu_mover")
			_set_seat(i, n, false)
		elif _just(l, "attack") or _just(l, "jump") or (l == 0 and Input.is_action_just_pressed("start")):
			Sfx.play("personagem")
			_set_seat(i, c, true)


## Assento que o mouse e o botão PRONTO controlam: o primeiro ainda não pronto.
func _mouse_seat() -> int:
	var mine := _mine()
	for i in mine:
		if not seats[i]["ready"]:
			return i
	return mine[mine.size() - 1] if not mine.is_empty() else -1


## Cliques no aviso de busca enquanto se treina (chamado antes dos botões do treino).
func click_overlay(pos: Vector2) -> bool:
	if screen != "search" or not training or main.paused:
		return false
	for b in _buttons():
		if (b["rect"] as Rect2).has_point(pos):
			_press(String(b["id"]))
			return true
	return false


func click(pos: Vector2) -> void:
	if screen == "hub":
		for e in [_nick, _url, _code]:
			if not Rect2(e.position, e.size).has_point(pos):
				e.release_focus()
	if screen == "pick":
		var i := _mouse_seat()
		var c: int = main._cell_at(pos)
		if i >= 0 and c >= 0 and not seats[i]["ready"]:
			Sfx.play("menu_mover")
			_set_seat(i, c, false)
			return
	for b in _enabled_buttons():
		if (b["rect"] as Rect2).has_point(pos):
			_press(String(b["id"]))
			return


func _buttons() -> Array:
	var b: Array = []
	match screen:
		"hub":
			b.append({"id": "queue", "rect": Rect2(90, 140, 640, 140), "text": "ENCONTRAR PARTIDA", "main": true,
				"sub": "Entre na fila: 1x1, 2x2, 3x3 ou Livre"})
			b.append({"id": "create", "rect": Rect2(90, 300, 640, 84), "text": "CRIAR SALA PRIVADA",
				"sub": "Gera um código para chamar amigos (até 6)"})
			b.append({"id": "paste_code", "rect": Rect2(484, 436, 116, 56), "text": "COLAR"})
			b.append({"id": "join", "rect": Rect2(612, 436, 118, 56), "text": "ENTRAR"})
			b.append({"id": "paste_url", "rect": Rect2(1076, 548, 86, 40), "text": "COLAR"})
			b.append({"id": "country-", "rect": Rect2(880, 258, 44, 40), "text": "<"})
			b.append({"id": "country+", "rect": Rect2(1118, 258, 44, 40), "text": ">"})
			if Net.country == "BR":
				b.append({"id": "state-", "rect": Rect2(880, 310, 44, 40), "text": "<"})
				b.append({"id": "state+", "rect": Rect2(1118, 310, 44, 40), "text": ">"})
			b.append({"id": "p1", "rect": Rect2(798, 398, 174, 64), "text": "P1", "off": true,
				"sub": "Qualquer controle" if devices.size() < 2 else Inputs.name_of(devices[0])})
			b.append({"id": "p2", "rect": Rect2(988, 398, 174, 64), "text": "+ P2" if devices.size() < 2 else "P2",
				"sub": "No mesmo PC" if devices.size() < 2 else Inputs.name_of(devices[1])})
			b.append({"id": "back", "rect": Rect2(90, 622, 200, 52), "text": "VOLTAR"})
		"queue":
			var subs := {"1v1": "Duelo", "2v2": "Duplas", "3v3": "Trios", "ffa": "Todos contra todos"}
			var k := 0
			for size in ["1v1", "2v2", "3v3", "ffa"]:
				var ok := _size_ok(size)
				var why := "Só sozinho" if size == "1v1" else "Grupo grande demais"
				b.append({"id": "size_" + size, "rect": Rect2(80 + k * 283, 140, 265, 110), "text": SIZE_NAMES[size],
					"sub": subs[size] if ok else why, "sel": queue_size == size and ok, "off": not ok})
				k += 1
			b.append({"id": "mode", "rect": Rect2(80, 326, 360, 110), "text": "Clássico", "sub": "3 vidas, itens ligados", "sel": true})
			b.append({"id": "w_train", "rect": Rect2(330, 490, 250, 54), "text": "Treinar", "sel": train_wait})
			b.append({"id": "w_wait", "rect": Rect2(600, 490, 250, 54), "text": "Só esperar", "sel": not train_wait})
			b.append({"id": "back", "rect": Rect2(80, 600, 200, 60), "text": "VOLTAR"})
			b.append({"id": "search", "rect": Rect2(734, 592, 460, 78), "text": "PROCURAR", "main": true})
		"search":
			if training:
				b.append({"id": "train_stop", "rect": Rect2(618, 18, 134, 40), "text": "Parar treino"})
				b.append({"id": "cancel", "rect": Rect2(760, 18, 130, 40), "text": "Cancelar"})
			else:
				b.append({"id": "cancel", "rect": Rect2(350, 610, 270, 60), "text": "Cancelar busca"})
				b.append({"id": "train", "rect": Rect2(660, 610, 270, 60), "text": "Ir treinar", "main": true})
		"found":
			b.append({"id": "back", "rect": Rect2(540, 620, 200, 52), "text": "SAIR"})
		"room":
			b.append({"id": "start", "rect": Rect2(790, 622, 400, 62), "text": "COMEÇAR", "main": true,
				"off": not Net.is_host() or _seat_count() < 2})
			b.append({"id": "copy", "rect": Rect2(860, 118, 300, 46), "text": "CÓDIGO COPIADO!" if _copied > 0.0 else "COPIAR CÓDIGO"})
			b.append({"id": "party", "rect": Rect2(860, 174, 300, 46), "text": "BUSCAR COM O GRUPO",
				"off": not Net.is_host() or Net.peers.size() < 2})
			b.append({"id": "format", "rect": Rect2(306, 628, 210, 50), "text": "TIMES: %s" % ("SIM" if teams_on else "NÃO"),
				"off": not Net.is_host()})
			b.append({"id": "ff", "rect": Rect2(532, 628, 220, 50), "text": "FOGO AMIGO: %s" % ("SIM" if friendly else "NÃO"),
				"off": not Net.is_host() or not teams_on})
			b.append({"id": "back", "rect": Rect2(90, 628, 200, 50), "text": "SAIR"})
		"pick":
			var i := _mouse_seat()
			var ready := i >= 0 and bool(seats[i]["ready"])
			b.append({"id": "ready", "rect": Rect2(720, 580, 520, 62), "text": "CANCELAR PRONTO" if ready else "PRONTO!", "main": not ready})
			b.append({"id": "back", "rect": Rect2(720, 654, 200, 44), "text": "SAIR"})
			if _team_match():
				b.append({"id": "ff", "rect": Rect2(940, 654, 300, 44), "text": "FOGO AMIGO: %s" % ("SIM" if friendly else "NÃO"),
					"off": not Net.is_host()})
				if not Net.is_queue:
					b.append({"id": "swap", "rect": Rect2(1068, 510, 160, 46), "text": "TROCAR TIME"})
		"match":
			if main.st == main.S.OVER:
				var mine := rematch.has(Net.my_id)
				b.append({"id": "rematch", "rect": Rect2(400, 330, 480, 62), "main": not mine,
					"text": "REVANCHE  (%d/%d)" % [rematch.size(), _voters().size()], "off": mine})
				if Net.is_queue:
					var again := "OUTRA PARTIDA"
					if Net.party_size > 1:
						again = "OUTRA PARTIDA COM O GRUPO" if Net.party_leader else "SAIR DO GRUPO E PROCURAR"
					b.append({"id": "again", "rect": Rect2(400, 406, 480, 62), "text": again})
				b.append({"id": "leave", "rect": Rect2(400, 482, 480, 58), "text": "SAIR"})
			else:
				b.append({"id": "leave_ask", "rect": Rect2(1110, 12, 150, 40), "text": "SAIR"})
	return b


func _enabled_buttons() -> Array:
	return _buttons().filter(func(b): return not bool(b.get("off", false)))


func _cycle_country(d: int) -> void:
	var i := 0
	for k in COUNTRIES.size():
		if COUNTRIES[k][0] == Net.country:
			i = k
	Net.country = COUNTRIES[wrapi(i + d, 0, COUNTRIES.size())][0]
	Net.state = "SP" if Net.country == "BR" else ""
	Net.save_settings()


func _cycle_state(d: int) -> void:
	Net.state = BR_STATES[wrapi(BR_STATES.find(Net.state) + d, 0, BR_STATES.size())]
	Net.save_settings()


func _press(id: String) -> void:
	match id:
		"queue":
			Sfx.play("menu_ok")
			_read_profile()
			info = ""
			party_mode = false
			_fix_size()
			_set_screen("queue")
		"create":
			Sfx.play("menu_ok")
			teams_on = false
			friendly = false
			_request("create")
		"party":
			if Net.is_host() and Net.peers.size() >= 2:
				Sfx.play("menu_ok")
				info = ""
				party_mode = true
				_fix_size()
				_set_screen("queue")
		"format", "ff":
			if Net.is_host():
				Sfx.play("menu_ok")
				if id == "format":
					teams_on = not teams_on
				else:
					friendly = not friendly
				if screen == "pick":
					_send_lobby()
				else:
					_send_opts()
		"swap":
			_ask_switch(_mouse_seat())
		"join":
			if _code.text.strip_edges().length() < 5:
				info = "Digite o código de 5 letras."
				_code.grab_focus()
			else:
				Sfx.play("menu_ok")
				_code.release_focus()
				_request("join")
		"country-", "country+":
			Sfx.play("menu_mover")
			_cycle_country(-1 if id.ends_with("-") else 1)
		"state-", "state+":
			Sfx.play("menu_mover")
			_cycle_state(-1 if id.ends_with("-") else 1)
		"paste_code", "paste_url":
			Sfx.play("menu_ok")
			_paste(_code if id == "paste_code" else _url)
		"p2":
			Sfx.play("menu_ok")
			if devices.size() > 1:
				devices = [""]
			else:
				join_step = 1
				info = "P1: aperte ATAQUE no seu teclado ou controle  (Esc cancela)"
				_opened_frame = Engine.get_process_frames()
		"size_1v1", "size_2v2", "size_3v3", "size_ffa":
			Sfx.play("menu_ok")
			queue_size = id.trim_prefix("size_")
		"w_train", "w_wait":
			Sfx.play("menu_ok")
			train_wait = id == "w_train"
		"search":
			Sfx.play("menu_ok")
			_start_search()
		"cancel":
			Sfx.play("menu_voltar")
			_cancel_search()
		"train":
			Sfx.play("menu_ok")
			_start_training()
		"train_stop":
			Sfx.play("menu_voltar")
			_stop_training()
			_opened_frame = Engine.get_process_frames()
		"copy":
			DisplayServer.clipboard_set(Net.code)
			_copied = 2.0
			Sfx.play("menu_ok")
		"start":
			if Net.is_host() and _seat_count() >= 2:
				Sfx.play("menu_ok")
				_host_pick()
		"ready":
			var i := _mouse_seat()
			if i >= 0:
				Sfx.play("personagem")
				_set_seat(i, seats[i]["cur"], not bool(seats[i]["ready"]))
		"rematch":
			Sfx.play("menu_ok")
			if Net.is_host():
				_add_rematch(Net.my_id)
			else:
				if not rematch.has(Net.my_id):
					rematch.append(Net.my_id)
				Net.relay({"k": "rematch"})
		"again":
			Sfx.play("menu_ok")
			queue_size = Net.queue_size
			_end_match()
			_start_search()
		"leave_ask":
			if _leave_ask > 0.0:
				_press("leave")
			else:
				_leave_ask = 3.0
		"leave":
			Sfx.play("menu_voltar")
			Net.leave_room()
			_back_to_hub("")
		"back":
			Sfx.play("menu_voltar")
			match screen:
				"hub":
					_read_profile()
					main._go_title()
				"queue":
					info = ""
					_set_screen("room" if party_mode else "hub")
					party_mode = false
				"search":
					_cancel_search()
				_:
					Net.leave_room()
					_back_to_hub("")


# ---------------------------------------------------------------- desenho

func _t(text: String, pos: Vector2, size := 24, col := Color.WHITE, width := -1.0,
		align := HORIZONTAL_ALIGNMENT_LEFT) -> void:
	draw_string_outline(Art.font(), pos, text, align, width, size, maxi(size / 5, 3), Color(0.04, 0.07, 0.14, 0.9))
	draw_string(Art.font(), pos, text, align, width, size, col)


func _tc(text: String, y: float, size := 24, col := Color.WHITE) -> void:
	_t(text, Vector2(0, y), size, col, 1280.0, HORIZONTAL_ALIGNMENT_CENTER)


func _draw_button(b: Dictionary, hot: bool) -> void:
	var r: Rect2 = b["rect"]
	var off: bool = b.get("off", false)
	var gold: bool = (b.get("main", false) or b.get("sel", false)) and not off
	var rad := minf(r.size.y * 0.45, 32.0)
	var fill := GOLD if gold else Color(PANEL, 0.6 if off else 0.9)
	Art.rrect(self, r, rad, fill, Color.WHITE if (hot or gold) else Color(1, 1, 1, 0.25), 4.0 if hot else 2.0, 8)
	var col := INK_UI if gold else Color(1, 1, 1, 0.55 if off else 1.0)
	var size := 34 if r.size.y >= 100.0 else (24 if r.size.y >= 52.0 else 18)
	var sub := String(b.get("sub", ""))
	var sub_size := 18 if r.size.y >= 100.0 else 14
	var y := r.position.y + r.size.y * 0.5 + size * 0.35
	if sub != "":
		y -= sub_size * 0.65
	draw_string(Art.font(), Vector2(r.position.x, y), String(b["text"]), HORIZONTAL_ALIGNMENT_CENTER, r.size.x, size, col)
	if sub != "":
		draw_string(Art.font(), Vector2(r.position.x, y + sub_size + 8.0), sub, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, sub_size, col)
	if hot and r.size.x > 100.0:
		Art.hand(self, Vector2(r.position.x - 22.0 + sin(_anim * 5.0) * 4.0, r.get_center().y), 13.0, GOLD, INK_UI)


func _draw() -> void:
	match screen:
		"hub":
			_draw_hub()
		"queue":
			_draw_queue()
		"search":
			if training:
				_draw_pill()
			else:
				_draw_search()
		"found":
			_tc("PARTIDA ENCONTRADA!", 340, 54, GOLD)
			_tc("Aguardando o host...", 400, 26)
		"room":
			_draw_room()
		"pick":
			_draw_pick()
		"match":
			_draw_match()
		_:
			return
	var bl := _buttons()
	var en := _enabled_buttons()
	var hot_id := ""
	var mouse := get_local_mouse_position()
	for b in en:
		if (b["rect"] as Rect2).has_point(mouse):
			hot_id = b["id"]
	var show_focus: bool = screen != "pick" and not _typing() and not training and (screen != "match" or main.st == main.S.OVER)
	if hot_id == "" and not en.is_empty() and show_focus:
		hot_id = en[clampi(focus, 0, en.size() - 1)]["id"]
	for b in bl:
		_draw_button(b, String(b["id"]) == hot_id)


func _country_name() -> String:
	for c in COUNTRIES:
		if c[0] == Net.country:
			return c[1]
	return Net.country


func _region() -> String:
	return "%s, %s" % [Net.state, _country_name()] if Net.state != "" else _country_name()


func _draw_hub() -> void:
	_tc("JOGAR ONLINE", 90, 54)
	_t("Ou entre numa sala com o código do amigo:", Vector2(90, 420), 20)
	Art.rrect(self, Rect2(770, 130, 420, 478), 30.0, PANEL, Color("6ac3eb"), 3.0, 8)
	_t("SEU PERFIL", Vector2(798, 170), 26, GOLD)
	_t("País", Vector2(798, 286), 20)
	_t(_country_name(), Vector2(924, 286), 20, Color.WHITE, 194.0, HORIZONTAL_ALIGNMENT_CENTER)
	_t("Estado", Vector2(798, 338), 20)
	_t(Net.state if Net.state != "" else "—", Vector2(924, 338), 20, Color.WHITE, 194.0, HORIZONTAL_ALIGNMENT_CENTER)
	_t("Jogadores neste aparelho", Vector2(798, 386), 18)
	_t("Servidor", Vector2(798, 536), 18)
	if info != "":
		_t(info, Vector2(90, 560), 22, GOLD)


func _draw_queue() -> void:
	_tc("ENCONTRAR PARTIDA", 80, 48)
	_t("1. TAMANHO", Vector2(80, 126), 24, GOLD)
	_t("2. MODO", Vector2(80, 312), 24, GOLD)
	_t("Modos especiais (eventos do dia): em breve.", Vector2(470, 388), 20, Color(1, 1, 1, 0.75))
	_t("Enquanto procura:", Vector2(80, 525), 22)
	_t("Região: %s" % _region(), Vector2(880, 525), 18, Color(1, 1, 1, 0.75))
	if party_mode:
		_t("Grupo de %d jogadores: nas filas 2x2 e 3x3 ficam no mesmo time." % _company(), Vector2(80, 286), 18, GREEN)
	elif queue_size == "2v2" or queue_size == "3v3":
		_t("Times azul e vermelho. O dono da partida escolhe o fogo amigo.", Vector2(80, 286), 18, GREEN)
	if info != "":
		_tc(info, 574, 20, GOLD)


func _search_title() -> String:
	return "%s  %d:%02d" % [SIZE_NAMES.get(queue_size, queue_size), int(search_t) / 60, int(search_t) % 60]


func _search_status() -> String:
	if queue_info.is_empty():
		return info if info != "" else "Entrando na fila..."
	return "Jogadores: %d de %d  ·  bots completam em %d s" % [queue_info["waiting"], queue_info["need"], queue_info["bots_in"]]


func _draw_search() -> void:
	_tc("PROCURANDO PARTIDA...", 110, 50)
	_tc("%s  ·  Clássico  ·  %s" % [SIZE_NAMES.get(queue_size, queue_size), _region()], 160, 24, GOLD)
	_tc("%d:%02d" % [int(search_t) / 60, int(search_t) % 60], 260, 80)
	var need: int = queue_info.get("need", SIZE_NEED.get(queue_size, 6))
	var have: int = queue_info.get("waiting", devices.size())
	var w := 150.0
	var x0 := 640.0 - (need * w + (need - 1) * 14.0) / 2.0
	var chars := Chars.all()
	for i in need:
		var r := Rect2(x0 + i * (w + 14.0), 310, w, 180)
		var has := i < have
		Art.rrect(self, r, 28.0, Color(PANEL, 0.9 if has else 0.55), main.COLORS[i] if has else Color(1, 1, 1, 0.35), 4.0, 8)
		if has:
			var cc: Color = chars[(i * 5) % 16]["color"]
			Art.mascot(self, Vector2(r.get_center().x, 386), 52.0, cc, cc.darkened(0.55), _anim, i * 1.3, 1.0, 0, 10.0)
			var who := "Você" if i < devices.size() else "Jogador"
			_t(who, Vector2(r.position.x, 470), 20, GREEN, w, HORIZONTAL_ALIGNMENT_CENTER)
		else:
			_t("...", Vector2(r.position.x, 412), 34, Color(1, 1, 1, 0.6), w, HORIZONTAL_ALIGNMENT_CENTER)
	_tc(_search_status(), 550, 22)


## Aviso pequeno no topo enquanto o jogador treina.
func _draw_pill() -> void:
	Art.rrect(self, Rect2(378, 10, 522, 56), 28.0, Color(0.05, 0.09, 0.18, 0.94), GOLD, 3.0, 8)
	draw_string(Art.font(), Vector2(398, 34), "Procurando %s" % _search_title(), HORIZONTAL_ALIGNMENT_LEFT, 214, 18, GOLD)
	var sub := "entrando..." if queue_info.is_empty() else "%d de %d · bots em %d s" % [queue_info["waiting"], queue_info["need"], queue_info["bots_in"]]
	draw_string(Art.font(), Vector2(398, 56), sub, HORIZONTAL_ALIGNMENT_LEFT, 214, 14, Color.WHITE)


func _draw_room() -> void:
	_tc("SALA PRIVADA", 80, 50)
	Art.rrect(self, Rect2(90, 110, 1100, 120), 32.0, PANEL, Color(1, 1, 1, 0.25), 3.0, 8)
	_t("Código da sala", Vector2(130, 180), 24)
	_t(" ".join(Net.code.split("")), Vector2(360, 196), 60, GOLD)
	var list: Array = []
	for p in Net.peers:
		for l in int(p["players"]):
			list.append([p, l])
	var chars := Chars.all()
	for i in 6:
		var r := Rect2(90.0 + (i % 3) * 372.0, 252.0 + (i / 3) * 166.0, 356, 150)
		var has := i < list.size()
		Art.rrect(self, r, 28.0, Color(PANEL, 0.9 if has else 0.5), main.COLORS[i] if has else Color(1, 1, 1, 0.25), 4.0, 8)
		if not has:
			_t("Vaga livre", Vector2(r.position.x, r.get_center().y + 8.0), 20, Color(1, 1, 1, 0.6), r.size.x, HORIZONTAL_ALIGNMENT_CENTER)
			continue
		var p: Dictionary = list[i][0]
		var l: int = list[i][1]
		var cc: Color = chars[(i * 3) % 16]["color"]
		Art.mascot(self, Vector2(r.position.x + 80.0, r.position.y + 74.0), 54.0, cc, cc.darkened(0.55), _anim, i * 1.7, 1.0, 0, 8.0)
		_t(String(p["name"]) + (" 2" if l == 1 else ""), Vector2(r.position.x + 160.0, r.position.y + 68.0), 24, Color.WHITE, 186.0)
		var tag := "Dono" if int(p["id"]) == Net.host_id else "Convidado"
		if int(p["id"]) == Net.my_id:
			tag += " (você)" if l == 0 else " (mesmo PC)"
		_t(tag, Vector2(r.position.x + 160.0, r.position.y + 102.0), 17, GREEN)
	var ping := "" if Net.ping_ms < 0 else "Ping com o servidor: %d ms" % Net.ping_ms
	_tc(ping, 590, 16, Color(1, 1, 1, 0.75))
	if info != "":
		_tc(info, 614, 18, GOLD)
	elif not Net.is_host():
		_tc("Aguardando o dono começar...", 614, 18)


func _draw_pick() -> void:
	_t("ESCOLHA SEU PERSONAGEM", Vector2(50, 70), 38)
	_t("%d" % ceili(pick_t), Vector2(1130, 72), 48, GOLD, 100.0, HORIZONTAL_ALIGNMENT_CENTER)
	var chars := Chars.all()
	var cursors: Dictionary = {}   # célula -> cor da borda
	for i in _mine():
		var s: Dictionary = seats[i]
		if not cursors.has(int(s["cur"])):
			cursors[int(s["cur"])] = Color.WHITE if int(s["local"]) == 0 else main.COLORS[i % main.COLORS.size()]
	var origin: Vector2 = main.GRID_ORIGIN
	var cell: Vector2 = main.CELL
	for i in 16:
		var pos := origin + Vector2((i % 4) * cell.x, (i / 4) * cell.y)
		var cd: Dictionary = chars[i]
		var cc: Color = cd["color"]
		var hot := cursors.has(i)
		Art.rrect(self, Rect2(pos + Vector2(4, 4), cell - Vector2(8, 8)), 22.0, Color(cc.darkened(0.6), 0.92),
			cursors[i] if hot else Color(cc, 0.45), 4.0 if hot else 2.0, 6)
		Art.mascot(self, pos + Vector2(cell.x / 2.0, 54.0), 38.0, cc, cc.darkened(0.55), _anim * (1.6 if hot else 0.4),
			i * 0.7, 1.0, 0, 9.0 if hot else 2.0, false)
		draw_string(Art.font(), pos + Vector2(0, 88), cd["name"], HORIZONTAL_ALIGNMENT_CENTER, cell.x, 16, Color.WHITE)
	var rr: Rect2 = main.RANDOM_RECT
	Art.rrect(self, rr, 19.0, Color(0.16, 0.1, 0.28, 0.92), cursors.get(main.RANDOM_ID, Color(GOLD, 0.5)), 3.0, 6)
	draw_string(Art.font(), rr.position + Vector2(0, 26), "ALEATÓRIO", HORIZONTAL_ALIGNMENT_CENTER, rr.size.x, 20, GOLD)
	for i in seats.size():
		var s: Dictionary = seats[i]
		var r := Rect2(720, 96.0 + i * 66.0, 520, 60)
		var t := int(s["team"])
		Art.rrect(self, r, 24.0, PANEL, main.TEAM_COLORS[t][0] if t > 0 else main.COLORS[i % main.COLORS.size()],
			4.0 if t > 0 else 3.0, 6)
		var c := int(s["cur"])
		var name_c := "Aleatório" if c >= main.RANDOM_ID else String(chars[c]["name"])
		if c < main.RANDOM_ID:
			var cc: Color = chars[c]["color"]
			Art.mascot(self, Vector2(r.position.x + 48.0, r.position.y + 30.0), 30.0, cc, cc.darkened(0.55), _anim, i * 1.3, 1.0, 0, 3.0, false)
		var who := String(s["name"])
		if int(s["bot"]) == 0 and int(s["peer"]) == Net.my_id:
			who += " (você)" if int(s["local"]) == 0 else " (mesmo PC)"
		_t(who, Vector2(r.position.x + 92.0, r.position.y + (28.0 if t > 0 else 38.0)), 20, Color.WHITE, 196.0)
		if t > 0:
			_t("TIME %s" % main.TEAM_NAMES[t], Vector2(r.position.x + 92.0, r.position.y + 50.0), 14, main.TEAM_COLORS[t][0])
		_t("%s · %s" % [name_c, "pronto" if s["ready"] else "escolhendo..."], Vector2(r.position.x + 290.0, r.position.y + 38.0), 15,
			GREEN if s["ready"] else Color(1, 1, 1, 0.75), 218.0, HORIZONTAL_ALIGNMENT_RIGHT)
	Art.rrect(self, Rect2(720, 498, 520, 70), 24.0, PANEL, Color(1, 1, 1, 0.25), 2.0, 8)
	var kind := "Sala privada" if not Net.is_queue else String(SIZE_NAMES.get(Net.queue_size, Net.queue_size))
	var teams := _team_match()
	_t("%s · Clássico · %s" % [kind, "times" if teams else "itens ligados"], Vector2(742, 526), 18)
	if teams and not Net.is_queue:
		_t("ESCUDO troca de time · bots completam o menor", Vector2(52, 600), 18, GREEN)
	_t("Mapa (aleatório): %s" % Stages.get_stage(stage_pick)["name"], Vector2(742, 556), 18)


func _draw_match() -> void:
	var host_name := Net.name_of(Net.host_id)
	var ping := "" if Net.ping_ms < 0 else "Ping %d ms  ·  " % Net.ping_ms
	var txt := "%sHost: %s" % [ping, host_name]
	if main.st != main.S.OVER:
		var w := Art.font().get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x + 28.0
		Art.rrect(self, Rect2(1100.0 - w, 14, w, 36), 18.0, Color(0.05, 0.09, 0.18, 0.85))
		draw_string(Art.font(), Vector2(1114.0 - w, 38), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, GREEN)
	elif not rematch.is_empty() and not rematch.has(Net.my_id):
		_tc("Tem gente querendo revanche!", 572, 22, GOLD)
	if _leave_ask > 0.0:
		_tc("Aperte Esc/Select (ou SAIR) de novo para sair da partida", 130, 24, GOLD)
