extends Node
## Autoload `Net`: conexão com o servidor de salas (pasta server/).
## Só este arquivo sabe como os dados viajam (hoje: WebSocket com repasse pelo servidor).
## Para um servidor dedicado ou WebRTC no futuro, troque o transporte aqui e mantenha os sinais.

signal welcomed                          # conectou e o servidor aceitou
signal room_changed                      # entrou na sala ou a lista de jogadores mudou
signal left_room(reason: String)         # a sala fechou
signal failed(msg: String)               # erro do servidor (sala não existe, cheia...)
signal disconnected(reason: String)      # caiu a conexão com o servidor
signal relayed(from: int, d: Dictionary) # mensagem de controle de outro jogador
signal packet(from: int, bytes: PackedByteArray)   # dados do jogo
signal queued(info: Dictionary)          # andamento da fila
signal searching(size: String)           # o grupo entrou na fila (o dono pediu)
signal cancelled(by: String)             # o grupo saiu da fila; em seguida volta a sala

const PROTO := 3
const LOCAL_URL := "ws://localhost:8080"
const DEFAULT_URL := "wss://super-smash-balls.onrender.com"   # servidor hospedado (render.yaml)
const CFG := "user://online.cfg"
const CONNECT_TIMEOUT := 70.0            # plano grátis pode demorar ~1 min para acordar

var nick := ""
var url := DEFAULT_URL
var country := "BR"                      # região usada para juntar jogadores próximos
var state := "SP"
var code := ""
var my_id := 0
var host_id := 0
var peers: Array = []                    # [{id, name, players}]
var is_queue := false                    # a sala veio de uma fila
var queue_size := ""
var queue_bots := 0
var party_size := 1                      # aparelhos no meu grupo (1 = sozinho)
var party_leader := true
var ping_ms := -1
var persist := true                      # os testes desligam para não mexer no perfil salvo

var _ws: WebSocketPeer = null
var _open := false
var _ready_srv := false
var _wait := 0.0
var _ping_t := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = -100
	var cf := ConfigFile.new()
	if cf.load(CFG) == OK:
		nick = String(cf.get_value("online", "nick", ""))
		url = clean_url(String(cf.get_value("online", "url", "")))
		# vazio, mal formado ou o endereço local antigo = o servidor padrão desta versão do jogo
		if url == "" or url == LOCAL_URL:
			url = DEFAULT_URL
		country = String(cf.get_value("online", "country", "BR"))
		state = String(cf.get_value("online", "state", "SP"))
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--servidor="):
			url = a.trim_prefix("--servidor=")


## Arruma o endereço digitado ou colado; devolve "" se não der para usar.
static func clean_url(text: String) -> String:
	var u := text.strip_edges()
	for junk in [" ", "`", "\"", "'", "<", ">"]:
		u = u.replace(junk, "")
	u = u.replace("／", "/").trim_suffix("/")   # barras "largas" que vêm de alguns chats
	if u == "":
		return ""
	if u.begins_with("https://"):
		u = "wss://" + u.trim_prefix("https://")
	elif u.begins_with("http://"):
		u = "ws://" + u.trim_prefix("http://")
	elif not u.contains("://"):
		u = "wss://" + u
	var re := RegEx.create_from_string(
		"^wss?://(localhost|[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+|\\[[0-9a-fA-F:]+\\])(:[0-9]{1,5})?(/[!-~]*)?$")
	return u if re.search(u) != null else ""


func save_settings() -> void:
	if not persist:
		return
	var cf := ConfigFile.new()
	cf.set_value("online", "nick", nick)
	cf.set_value("online", "url", "" if url == DEFAULT_URL else url)
	cf.set_value("online", "country", country)
	cf.set_value("online", "state", state)
	cf.save(CFG)


func is_online() -> bool:
	return _ready_srv


func is_connecting() -> bool:
	return _ws != null and not _ready_srv


func in_room() -> bool:
	return code != ""


func is_host() -> bool:
	return in_room() and my_id == host_id


func name_of(id: int) -> String:
	for p in peers:
		if int(p["id"]) == id:
			return String(p["name"])
	return "Jogador"


func connect_server() -> void:
	close()
	_ws = WebSocketPeer.new()
	_ws.inbound_buffer_size = 1 << 20
	_ws.outbound_buffer_size = 1 << 20
	_ws.max_queued_packets = 4096
	_wait = 0.0
	if _ws.connect_to_url(url) != OK:
		_ws = null
		disconnected.emit("Endereço do servidor inválido.")


func close() -> void:
	if _ws != null:
		_ws.close()
	_ws = null
	_open = false
	_ready_srv = false
	_clear_room()


func _clear_room() -> void:
	code = ""
	my_id = 0
	host_id = 0
	peers = []
	is_queue = false
	queue_size = ""
	queue_bots = 0
	party_size = 1
	party_leader = true


func create_room(players := 1) -> void:
	_send({"t": "create", "players": players})


func join_room(room_code: String, players := 1) -> void:
	_send({"t": "join", "code": room_code.strip_edges().to_upper(), "players": players})


func join_queue(size: String, players := 1) -> void:
	# o dono de uma sala privada continua nela até o servidor mandar o grupo para a fila
	if not (in_room() and not is_queue):
		_clear_room()
	_send({"t": "queue", "size": size, "players": players, "country": country, "state": state})


func cancel_queue() -> void:
	_send({"t": "cancel"})


func leave_room() -> void:
	if in_room():
		_send({"t": "leave"})
	_clear_room()


## Mensagem de controle (pequena, em JSON). to = 0: todos; quem não é host só fala com o host.
func relay(d: Dictionary, to := 0) -> void:
	_send({"t": "relay", "to": to, "d": d})


## Dados do jogo. to = 0: todos (host); os demais sempre mandam para o host.
func send_bytes(bytes: PackedByteArray, to := 0) -> void:
	if _ws == null or not in_room():
		return
	var out := PackedByteArray([to])
	out.append_array(bytes)
	_ws.send(out, WebSocketPeer.WRITE_MODE_BINARY)


func _send(d: Dictionary) -> void:
	if _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send_text(JSON.stringify(d))


func _process(delta: float) -> void:
	if _ws == null:
		return
	_ws.poll()
	var state := _ws.get_ready_state()
	if not _ready_srv:
		_wait += delta
		if _wait > CONNECT_TIMEOUT:
			_drop("O servidor não respondeu.")
			return
	if state == WebSocketPeer.STATE_OPEN:
		if not _open:
			_open = true
			_send({"t": "hello", "v": PROTO, "name": nick})
		_ping_t -= delta
		if _ping_t <= 0.0:
			_ping_t = 2.0
			_send({"t": "ping", "ts": Time.get_ticks_msec()})
		while _ws != null and _ws.get_available_packet_count() > 0:
			var raw := _ws.get_packet()
			if _ws.was_string_packet():
				_on_text(raw.get_string_from_utf8())
			elif raw.size() >= 2:
				packet.emit(raw[0], raw.slice(1))
	elif state == WebSocketPeer.STATE_CLOSED:
		_drop("Não foi possível falar com o servidor." if not _ready_srv else "A conexão com o servidor caiu.")


func _drop(reason: String) -> void:
	close()
	disconnected.emit(reason)


func _on_text(text: String) -> void:
	var m = JSON.parse_string(text)
	if not (m is Dictionary):
		return
	match String(m.get("t", "")):
		"welcome":
			_ready_srv = true
			welcomed.emit()
		"room":
			code = String(m.get("code", ""))
			my_id = int(m.get("you", 0))
			host_id = int(m.get("host", 0))
			is_queue = bool(m.get("queue", false))
			queue_size = String(m.get("size", ""))
			queue_bots = int(m.get("bots", 0))
			party_size = int(m.get("party", 1))
			party_leader = bool(m.get("leader", true))
			peers = []
			for p in m.get("peers", []):
				peers.append({"id": int(p["id"]), "name": String(p["name"]), "players": clampi(int(p.get("players", 1)), 1, 2),
					"team": clampi(int(p.get("team", 0)), 0, 2)})
			room_changed.emit()
		"relay":
			if m.get("d") is Dictionary:
				relayed.emit(int(m.get("from", 0)), m["d"])
		"searching":
			_clear_room()
			party_size = int(m.get("party", 2))
			party_leader = bool(m.get("leader", false))
			searching.emit(String(m.get("size", "ffa")))
		"cancelled":
			party_size = 1
			party_leader = true
			cancelled.emit(String(m.get("by", "Alguém")))
		"queued":
			queued.emit({"waiting": int(m.get("waiting", 1)), "need": int(m.get("need", 2)), "bots_in": int(m.get("botsIn", 0))})
		"closed":
			_clear_room()
			left_room.emit(String(m.get("reason", "A sala fechou.")))
		"error":
			failed.emit(String(m.get("msg", "Erro no servidor.")))
		"pong":
			ping_ms = int(Time.get_ticks_msec() - int(m.get("ts", 0)))
