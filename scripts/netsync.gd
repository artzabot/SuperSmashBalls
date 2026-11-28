extends RefCounted
## Sincronização da partida online: o host fotografa o estado do jogo e os outros só exibem.
## A foto é genérica (variáveis dos scripts), então campos novos de golpes e mapas vão junto
## automaticamente. Só o que mudou é enviado; de tempos em tempos vai a foto completa.

const ProjScript := preload("res://scripts/projectile.gd")
const Art := preload("res://scripts/art.gd")

const MAX_RAW := 2 * 1024 * 1024
const MAIN_VARS := ["st", "feed", "mut_cur", "wind_cur", "wind_parts", "hunt_t", "round_over", "round_t"]
const STAGE_VARS := ["t", "hz", "objs", "pending", "gr_on"]
const PLAT_KEYS := ["p", "off", "state", "st", "half", "on"]
## Campos do lutador que não viajam (objetos, dados fixos e o que é definido na criação).
const FIGHTER_SKIP := ["ai", "remote", "puppet", "cdata", "prefix", "tag_name", "pid", "color", "char_id",
	"used_slots", "input_locked", "mute_until"]

var _sent: Dictionary = {}       # chave -> bytes do último valor enviado
var _fighter_vars: Array = []
var _proj_vars: Array = []
var _next_proj := 1
var projs: Dictionary = {}       # lado do convidado: id -> nó do projétil
var targets: Array = []          # lado do convidado: posição desejada de cada lutador


static func pack(d: Variant) -> PackedByteArray:
	var raw := var_to_bytes(d)
	var out := PackedByteArray()
	out.resize(4)
	out.encode_u32(0, raw.size())
	out.append_array(raw.compress(FileAccess.COMPRESSION_ZSTD))
	return out


## Nunca decodifica objetos: só dados simples (var_to_bytes / bytes_to_var).
static func unpack(b: PackedByteArray) -> Variant:
	if b.size() < 5:
		return null
	var n := b.decode_u32(0)
	if n <= 0 or n > MAX_RAW:
		return null
	var raw := b.slice(4).decompress(n, FileAccess.COMPRESSION_ZSTD)
	if raw.size() != n:
		return null
	return bytes_to_var(raw)


static func _script_vars(o: Object, skip: Array) -> Array:
	var out: Array = []
	for p in (o.get_script() as Script).get_script_property_list():
		if int(p["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE and not skip.has(p["name"]):
			out.append(String(p["name"]))
	return out


## Troca referências a lutadores por {"~f": índice}; outros objetos viram null.
static func encode(v: Variant, fighters: Array) -> Variant:
	match typeof(v):
		TYPE_OBJECT:
			var i := fighters.find(v) if is_instance_valid(v) else -1
			return {"~f": i} if i >= 0 else null
		TYPE_ARRAY:
			var a: Array = []
			for e in v:
				a.append(encode(e, fighters))
			return a
		TYPE_DICTIONARY:
			var d: Dictionary = {}
			for k in v:
				d[k] = encode(v[k], fighters)
			return d
		TYPE_CALLABLE, TYPE_SIGNAL, TYPE_RID:
			return null
	return v


static func decode(v: Variant, fighters: Array) -> Variant:
	if v is Dictionary:
		if v.has("~f"):
			var i := int(v["~f"])
			return fighters[i] if i >= 0 and i < fighters.size() else null
		var d: Dictionary = {}
		for k in v:
			d[k] = decode(v[k], fighters)
		return d
	if v is Array:
		var a: Array = []
		for e in v:
			a.append(decode(e, fighters))
		return a
	return v


## Guarda em `out[name]` o valor, se mudou desde o último envio.
func _put(out: Dictionary, key: String, name: String, value: Variant, full: bool) -> void:
	var b := var_to_bytes(value)
	if full or _sent.get(key) != b:
		_sent[key] = b
		out[name] = value


func reset() -> void:
	_sent.clear()
	for p in projs.values():
		if is_instance_valid(p):
			p.queue_free()
	projs.clear()
	targets.clear()


# ---------------------------------------------------------------- host

func capture(main: Node, full: bool) -> Dictionary:
	var fs: Array = main.fighters
	var snap := {"m": {}, "f": [], "s": {}, "p": {}, "alive": []}
	for n in MAIN_VARS:
		_put(snap["m"], "m." + n, n, encode(main.get(n), fs), full)
	_put(snap["m"], "m.msg", "msg", [main.msg.text, main.msg.position.y,
		main.msg.get_theme_font_size("font_size")], full)
	_put(snap["m"], "m.gb", "gb", main.gb_rect.visible, full)
	for i in fs.size():
		var f: Node = fs[i]
		if _fighter_vars.is_empty():
			_fighter_vars = _script_vars(f, FIGHTER_SKIP)
		var d: Dictionary = {}
		var key := "f%d." % i
		for n in _fighter_vars:
			_put(d, key + n, n, encode(f.get(n), fs), full)
		for n in ["velocity", "visible", "modulate", "rotation", "scale", "z_index"]:
			_put(d, key + "@" + n, "@" + n, f.get(n), full)
		_put(d, key + "floor", "puppet_floor", f.is_on_floor(), full)
		d["@pos"] = f.position
		snap["f"].append(d)
	var stage: Node = main.stage
	for n in STAGE_VARS:
		_put(snap["s"], "s." + n, n, encode(stage.get(n), fs), full)
	var plats: Array = []
	for pl in stage.plats:
		var d: Dictionary = {}
		for k in PLAT_KEYS:
			if pl.has(k):
				d[k] = pl[k]
		plats.append(d)
	_put(snap["s"], "s.plats", "plats", plats, full)
	_put(snap["s"], "s.art", "art", [Art.lava_danger, Art.grav, Art.fric], full)
	_put(snap, "items", "i", encode(main.items.items, fs), full)
	for p in main.get_tree().get_nodes_in_group("projectiles"):
		if p.is_queued_for_deletion():
			continue
		if not p.has_meta("nid"):
			p.set_meta("nid", _next_proj)
			_next_proj += 1
		var nid: int = p.get_meta("nid")
		if _proj_vars.is_empty():
			_proj_vars = _script_vars(p, [])
		var d: Dictionary = {}
		for n in _proj_vars:
			_put(d, "p%d.%s" % [nid, n], n, encode(p.get(n), fs), full)
		d["@pos"] = p.position
		snap["p"][nid] = d
		snap["alive"].append(nid)
	return snap


# ---------------------------------------------------------------- convidado

func apply(main: Node, snap: Dictionary) -> void:
	var fs: Array = main.fighters
	var m: Dictionary = snap.get("m", {})
	for n in MAIN_VARS:
		if m.has(n):
			var v = decode(m[n], fs)
			if n == "st":
				main.st = int(v)
			elif main.get(n) is Array:
				(main.get(n) as Array).assign(v)
			else:
				main.set(n, v)
	if m.has("msg"):
		var a: Array = m["msg"]
		main.msg.text = String(a[0])
		main.msg.position.y = float(a[1])
		main.msg.add_theme_font_size_override("font_size", int(a[2]))
	if m.has("gb"):
		main.gb_rect.visible = bool(m["gb"])
	var list: Array = snap.get("f", [])
	targets.resize(fs.size())
	for i in mini(list.size(), fs.size()):
		var f: Node = fs[i]
		var d: Dictionary = list[i]
		for n in d:
			var name := String(n)
			if name == "@pos":
				targets[i] = d[n]
			elif name.begins_with("@"):
				f.set(name.substr(1), d[n])
			else:
				_assign(f, name, decode(d[n], fs))
		f.queue_redraw()
	var stage: Node = main.stage
	var s: Dictionary = snap.get("s", {})
	for n in STAGE_VARS:
		if s.has(n):
			_assign(stage, n, decode(s[n], fs))
	if s.has("gr_on"):
		var gl: Array = []
		for j in mini(stage.gr_all.size(), stage.gr_on.size()):
			if stage.gr_on[j]:
				gl.append(stage.gr_all[j])
		Art.grounds = gl
	if s.has("plats"):
		var pls: Array = s["plats"]
		for j in mini(pls.size(), stage.plats.size()):
			(stage.plats[j] as Dictionary).merge(pls[j], true)
	if s.has("art"):
		Art.lava_danger = float(s["art"][0])
		Art.grav = float(s["art"][1])
		Art.fric = float(s["art"][2])
	stage._sync_art()
	if snap.has("i"):
		main.items.items = decode(snap["i"], fs)
	main.items.queue_redraw()
	var alive: Array = snap.get("alive", [])
	for nid in projs.keys():
		if not alive.has(nid):
			if is_instance_valid(projs[nid]):
				projs[nid].queue_free()
			projs.erase(nid)
	var pd: Dictionary = snap.get("p", {})
	for nid in pd:
		var p: Node = projs.get(nid)
		if p == null:
			p = ProjScript.new()
			main.add_child(p)
			p.set_physics_process(false)
			p.position = pd[nid]["@pos"]
			projs[nid] = p
		for n in pd[nid]:
			if String(n) == "@pos":
				p.position = pd[nid][n]
			else:
				_assign(p, String(n), decode(pd[nid][n], fs))
		p.queue_redraw()


## Atribui respeitando arrays tipados e ignorando campos que este jogo não conhece.
func _assign(o: Object, name: String, v: Variant) -> void:
	if not (name in o):
		return
	var cur = o.get(name)
	if cur is Array and v is Array:
		(cur as Array).assign(v)
	else:
		o.set(name, v)


## Convidado: desliza os lutadores até a última posição recebida (a foto chega a 30 por segundo).
func smooth(fighters: Array, delta: float) -> void:
	for i in mini(targets.size(), fighters.size()):
		if targets[i] == null:
			continue
		var f: Node2D = fighters[i]
		var to: Vector2 = targets[i]
		if f.position.distance_to(to) > 220.0:
			f.position = to   # teleporte / respawn
		else:
			f.position = f.position.lerp(to, 1.0 - exp(-30.0 * delta))
