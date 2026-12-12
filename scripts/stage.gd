extends Node2D
## Palco da luta: chão, plataformas (fixas, móveis ou que desmoronam) e os perigos de cada mapa.
## Os dados dos mapas ficam em stages.gd; as cores vêm da paleta atual (Art.pal).

const Art := preload("res://scripts/art.gd")
const Stages := preload("res://scripts/stages.gd")
const Hz := preload("res://scripts/hzart.gd")

const YELLOW := Color("f0c24a")
const DARK := Color("1d1a24")

var id := 0
var data: Dictionary = {}
var running := false      # os perigos só funcionam durante a luta
var t := 0.0
var solids: Array = []    # StaticBody2D do chão
var plats: Array = []     # plataformas em jogo (ver load_stage)
var hz: Array = []        # perigos (cópia dos dados, com estado)
var objs: Array = []      # meteoros, balas, estalactites, explosões
var pending: Array = []
var cds: Dictionary = {}  # recarga de dano por perigo + lutador
var rng := RandomNumberGenerator.new()
var gr_all: Array = []    # retângulos do chão (todos, mesmo os que sumiram)
var gr_on: Array = []     # true = bloco de chão presente (Tabuleiro Instável)
var _sn: Dictionary = {}  # estado dos sons dos perigos (disparo por borda / recarga)


func _ready() -> void:
	z_index = -5
	if data.is_empty():
		load_stage(0)


func _shape(size: Vector2, one_way: bool) -> CollisionShape2D:
	var cs := CollisionShape2D.new()
	var rs := RectangleShape2D.new()
	rs.size = size
	cs.shape = rs
	cs.one_way_collision = one_way
	return cs


func load_stage(i: int) -> void:
	for b in solids:
		(b as Node).queue_free()
	for pl in plats:
		(pl["body"] as Node).queue_free()
	solids.clear()
	plats.clear()
	objs.clear()
	pending.clear()
	cds.clear()
	_sn.clear()
	id = i
	data = Stages.get_stage(i)
	t = 0.0
	rng.randomize()
	var gl: Array = []
	for g in data["ground"]:
		var r := Rect2(float(g[0]), float(g[2]), float(g[1]) - float(g[0]), float(g[3]))
		var b := StaticBody2D.new()
		b.collision_layer = 1
		b.collision_mask = 0
		b.position = r.get_center()
		b.add_child(_shape(r.size, false))
		add_child(b)
		solids.append(b)
		gl.append(r)
	gr_all = gl.duplicate()
	gr_on = []
	for _g in gl:
		gr_on.append(true)
	Art.grounds = gl
	for pd in data["plats"]:
		var half: float = pd["half"]
		var base := Vector2(float(pd["x"]), float(pd["y"]))
		var b := AnimatableBody2D.new()
		b.collision_layer = 4
		b.collision_mask = 0
		b.sync_to_physics = true
		b.position = base
		var cs := _shape(Vector2(half * 2.0, 12.0), true)
		b.add_child(cs)
		add_child(b)
		plats.append({"base": base, "p": base, "half": half, "mx": float(pd["mx"]), "my": float(pd["my"]),
			"sp": float(pd["sp"]), "ph": float(pd["ph"]), "crumble": bool(pd["crumble"]), "circ": bool(pd.get("circ", false)),
			"state": 0, "st": 0.0, "off": 0.0, "fv": 0.0, "body": b, "cs": cs})
	Art.respawn = data["respawn"]
	Art.lava_danger = -1.0
	Art.grav = 1.0
	Art.fric = 1.0
	hz.clear()
	for h in data["hz"]:
		hz.append((h as Dictionary).duplicate(true))
		if String(h["type"]) == "ice":
			Art.fric = float(h["fric"])
	_update_plats(0.0)
	_sync_art()
	queue_redraw()


# ---------------------------------------------------------------- atualização

var rate := 1.0   # velocidade dos perigos e plataformas (modo Frenético > 1)


func _physics_process(delta: float) -> void:
	if running:
		t += delta * rate
		for k in cds.keys():
			cds[k] = float(cds[k]) - delta * rate
	_update_plats(delta)
	if running:
		_update_hazards(delta * rate)
	_sync_art()


func _process(_delta: float) -> void:
	if visible:
		queue_redraw()


func _update_plats(delta: float) -> void:
	for pl in plats:
		var w := t * float(pl["sp"]) + float(pl["ph"])
		# "circ": gira em círculo (roda gigante); senão vai e volta
		var p: Vector2 = (pl["base"] as Vector2) + Vector2(float(pl["mx"]) * (cos(w) if pl["circ"] else sin(w)),
			float(pl["my"]) * sin(w))
		pl["p"] = p
		if pl["crumble"] and running:
			_crumble(pl, delta)
		(pl["body"] as Node2D).position = p + Vector2(0.0, float(pl["off"]))


func _crumble(pl: Dictionary, delta: float) -> void:
	match int(pl["state"]):
		0:
			for f in _alive():
				if _standing_on(f, pl):
					pl["state"] = 1
					pl["st"] = 1.0
					break
		1:
			pl["st"] = float(pl["st"]) - delta
			if float(pl["st"]) <= 0.0:
				pl["state"] = 2
				pl["st"] = 3.0
				pl["fv"] = 0.0
				(pl["cs"] as CollisionShape2D).set_deferred("disabled", true)
				get_tree().call_group("fxlayer", "dust_fx", pl["p"], 8)
		2:
			pl["fv"] = float(pl["fv"]) + 900.0 * delta
			pl["off"] = minf(float(pl["off"]) + float(pl["fv"]) * delta, 900.0)
			pl["st"] = float(pl["st"]) - delta
			if float(pl["st"]) <= 0.0:
				pl["state"] = 3
				pl["st"] = 0.8
				pl["off"] = 0.0
		3:
			pl["st"] = float(pl["st"]) - delta
			if float(pl["st"]) <= 0.0:
				pl["state"] = 0
				(pl["cs"] as CollisionShape2D).set_deferred("disabled", false)


func _standing_on(f: Node, pl: Dictionary) -> bool:
	if not f.is_on_floor():
		return false
	var p: Vector2 = pl["p"]
	var feet := _feet(f)
	return absf(f.global_position.x - p.x) < float(pl["half"]) + float(f.body.x) * 0.5 \
		and absf(feet - (p.y - 6.0)) < 6.0


func _sync_art() -> void:
	var arr: Array = []
	for pl in plats:
		arr.append({"p": (pl["p"] as Vector2) + Vector2(0.0, float(pl["off"])), "half": pl["half"],
			"on": int(pl["state"]) <= 1})
	Art.plats = arr


func _alive() -> Array:
	var out: Array = []
	for f in get_tree().get_nodes_in_group("fighters"):
		if not f.eliminated and f.respawn_t <= 0.0 and f.visible:
			out.append(f)
	return out


func _feet(f: Node) -> float:
	return f.global_position.y + float(f.body.y) / 2.0


func _away(f: Node, x: float) -> int:
	return 1 if f.global_position.x >= x else -1


func _cyc(h: Dictionary) -> float:
	return fposmod(t + float(h.get("ph", 0.0)), float(h["period"]))


func _cnum(h: Dictionary) -> int:
	return int(floor((t + float(h.get("ph", 0.0))) / float(h["period"])))


func _rect_hit(f: Node, r: Rect2) -> bool:
	var br: Rect2 = f.body_rect()
	return br.intersects(r)


func _circ_hit(f: Node, c: Vector2, r: float) -> bool:
	var br: Rect2 = f.body_rect()
	var q := Vector2(clampf(c.x, br.position.x, br.end.x), clampf(c.y, br.position.y, br.end.y))
	return q.distance_to(c) < r


## Dano de perigo (não pode ser bloqueado pelo escudo). Cada perigo tem recarga por lutador.
func _hurt(f: Node, key: String, dmg: float, base: float, sc: float, ang: float, dir_x: int, cd := 0.6, snd := "") -> void:
	var k := "%s#%d" % [key, f.get_instance_id()]
	if float(cds.get(k, 0.0)) > 0.0:
		return
	if f.take_hit({"dmg": dmg, "base": base, "scale": sc, "angle": ang, "ub": true}, dir_x, null):
		cds[k] = cd
		if snd != "":
			Sfx.play(snd, 0.8)


## Empurra um lutador (vento, esteira, buraco negro).
func _push(f: Node, dx: float, dy := 0.0) -> void:
	if f.grabbed_by != null or f.pin_t > 0.0:
		return
	f.global_position += Vector2(dx, dy)


## Toca o som uma vez quando a condição passa de falsa para verdadeira.
func _edge(k: String, on: bool, snd: String, vol := 1.0) -> void:
	if on and not bool(_sn.get(k, false)):
		Sfx.play(snd, vol)
	_sn[k] = on


## Toca o som repetidamente, no máximo a cada `every` segundos.
func _pulse(k: String, every: float, snd: String, vol := 1.0) -> void:
	if t - float(_sn.get(k, -99.0)) >= every:
		_sn[k] = t
		Sfx.play(snd, vol)


func _update_hazards(delta: float) -> void:
	var alive := _alive()
	for i in hz.size():
		var h: Dictionary = hz[i]
		var key := "h%d" % i
		match String(h["type"]):
			"saw":
				var pos := _saw_pos(h)
				for f in alive:
					if f.global_position.distance_to(pos) < 320.0:
						_pulse(key, 1.0, "serra", 0.5)
					if _circ_hit(f, pos, float(h["r"])):
						_hurt(f, key, 10.0, 380.0, 2.6, 55.0, _away(f, pos.x))
			"lava":
				var lv: float = _lava(h)[0]
				var lc := _cyc(h)
				var lp: float = h["period"]
				_edge(key, lc >= lp * 0.5 and lc < lp * 0.5 + 4.5, "lava", 0.8)
				# perigo para a IA: do aviso até a lava baixar de novo
				Art.lava_danger = float(h["high"]) if lc >= lp * 0.5 and lc < lp * 0.5 + 7.5 else lv
				for f in alive:
					if _feet(f) > lv + 6.0:
						# lava é morte imediata (perde uma vida, mesmo invencível)
						get_tree().call_group("fxlayer", "dust_fx", Vector2(f.global_position.x, lv), 12)
						f._ko()
			"laser":
				_edge(key, _laser_state(h) == 2, "laser", 0.7)
				if _laser_state(h) == 2:
					var r := Rect2(float(h["x0"]), float(h["y"]) - 8.0, float(h["x1"]) - float(h["x0"]), 16.0)
					for f in alive:
						if _rect_hit(f, r):
							_hurt(f, key, 12.0, 420.0, 2.6, 50.0, _away(f, 640.0))
			"meteor", "stalactite":
				h["acc"] = float(h["acc"]) + delta
				if float(h["acc"]) >= float(h["every"]):
					h["acc"] = 0.0
					_spawn_falling(h)
			"wind":
				var w := _wind(h)
				var s: float = w[1]
				_edge(key, s > 0.0, "vento", 0.6)
				if s > 0.0:
					for f in alive:
						_push(f, float(w[0]) * s * (1.0 if f.is_on_floor() else 1.5) * delta)
			"train":
				var tr := _train(h)
				_edge(key, int(tr["s"]) == 1, "trem", 0.8)
				if int(tr["s"]) == 2:
					for f in alive:
						if _rect_hit(f, tr["r"]):
							_hurt(f, key, 22.0, 650.0, 3.4, 40.0, int(tr["dir"]), 1.0)
			"crusher":
				var cr := _crusher(h)
				var ph: int = cr[1]
				_edge(key, ph == 2, "prensa", 0.8)
				if ph == 2 or (ph == 3 and _cyc(h) / float(h["period"]) < 0.76):
					for f in alive:
						if _rect_hit(f, _crusher_rect(h, float(cr[0]))):
							_hurt(f, key, 18.0, 430.0, 3.2, 30.0, _away(f, float(h["x"])), 0.8)
			"conveyor":
				for f in alive:
					var fx: float = f.global_position.x
					if f.is_on_floor() and absf(_feet(f) - float(h["y"])) < 6.0 and fx > float(h["x0"]) \
							and fx < float(h["x1"]):
						_push(f, float(h["v"]) * delta)
						_pulse(key, 0.55, "p_esteira", 0.25)
			"electric":
				var n := _cnum(h)
				var segs: Array = h["segs"]
				if int(h.get("n", -999)) != n:
					h["n"] = n
					var cur: Array = [rng.randi() % segs.size()]
					if rng.randf() < 0.35:
						cur.append((int(cur[0]) + 1 + rng.randi() % (segs.size() - 1)) % segs.size())
					h["cur"] = cur
				var c := _cyc(h)
				_edge(key, c >= float(h["warn"]) and c < float(h["warn"]) + float(h["on"]), "eletricidade", 0.7)
				if c >= float(h["warn"]) and c < float(h["warn"]) + float(h["on"]):
					for f in alive:
						if not f.is_on_floor() or absf(_feet(f) - float(h["y"])) > 8.0:
							continue
						for si in h["cur"]:
							var sg: Array = segs[si]
							if f.global_position.x > float(sg[0]) - 10.0 and f.global_position.x < float(sg[1]) + 10.0:
								_hurt(f, key, 9.0, 430.0, 2.2, 80.0, _away(f, (float(sg[0]) + float(sg[1])) / 2.0), 0.5)
			"pendulum":
				var pe := _pendulum(h)
				for f in alive:
					if f.global_position.distance_to(pe[0]) < 300.0:
						_pulse(key + "s", 1.3, "p_pendulo", 0.35)
					if _circ_hit(f, pe[0], float(h["r"])):
						_hurt(f, key, 15.0, 480.0, 3.0, 40.0, int(pe[1]), 0.8)
			"geyser":
				var gr := _geyser_rect(h)
				_edge(key, gr.size.y > 0.0, "geiser", 0.6)
				if gr.size.y > 0.0:
					for f in alive:
						if _rect_hit(f, gr):
							_hurt(f, key, 7.0, 780.0, 1.2, 88.0, _away(f, float(h["x"])), 0.35)
			"cannon":
				var n2 := _cnum(h)
				if not h.has("n"):
					h["n"] = int(floor(float(h["ph"]) / float(h["period"])))
				if n2 != int(h["n"]):
					h["n"] = n2
					var dir: int = h["dir"]
					objs.append({"kind": "ball", "p": (h["pos"] as Vector2) + Vector2(dir * 50.0, 0.0),
						"v": Vector2(dir * float(h["speed"]), 0.0), "r": 15.0})
					h["flash"] = 0.25
					Sfx.play("canhao", 0.8)
				h["flash"] = maxf(float(h.get("flash", 0.0)) - delta, 0.0)
			"vortex":
				var c2 := _cyc(h)
				_edge(key, c2 >= float(h["warn"]) and c2 < float(h["warn"]) + float(h["on"]), "buraco_negro", 0.7)
				if c2 >= float(h["warn"]) and c2 < float(h["warn"]) + float(h["on"]):
					var pos2: Vector2 = h["pos"]
					var R: float = h["r"]
					for f in alive:
						var d: Vector2 = pos2 - f.global_position
						var dist := d.length()
						if dist < float(h["core"]):
							_hurt(f, key, 10.0, 560.0, 2.4, 70.0, -1 if rng.randf() < 0.5 else 1, 1.0)
						elif dist < R and f.hitstun <= 0.0:
							var v := d / dist * float(h["pull"]) * (0.35 + 0.65 * (1.0 - dist / R)) * delta
							_push(f, v.x, 0.0 if f.is_on_floor() else v.y)
			"spikes":
				for f in alive:
					var ft := _feet(f)
					var fx2: float = f.global_position.x
					if ft > float(h["y"]) - 16.0 and ft < float(h["y"]) + 6.0 and fx2 > float(h["x0"]) \
							and fx2 < float(h["x1"]):
						_hurt(f, key, 10.0, 620.0, 1.8, 85.0, _away(f, (float(h["x0"]) + float(h["x1"])) / 2.0), 0.5, "p_espinhos")
			"hub":
				var hp: Vector2 = h["pos"]
				for f in alive:
					if _circ_hit(f, hp, float(h["r"])):
						_hurt(f, key, 10.0, 450.0, 2.4, 50.0, _away(f, hp.x), 0.6)
			"mines":
				h["acc"] = float(h["acc"]) + delta
				if float(h["acc"]) >= float(h["every"]) and _count("mine") < 5:
					h["acc"] = 0.0
					var mx := rng.randf_range(float(h["x0"]), float(h["x1"]))
					var my := Art.surface_below(mx, -100.0)
					if my >= 0.0:
						objs.append({"kind": "mine", "p": Vector2(mx, my), "arm": 0.7, "fuse": 3.0})
						Sfx.play("p_mina_campo", 0.5)
			"tornado":
				var tw := _tornado(h)
				_edge(key, int(tw[1]) == 2, "vento", 0.8)
				if int(tw[1]) == 2:
					var tx: float = tw[0]
					var tr2 := Rect2(tx - 45.0, -100.0, 90.0, float(h["y"]) + 100.0)
					for f in alive:
						if _rect_hit(f, tr2):
							_push(f, (tx - f.global_position.x) * 2.0 * delta)
							_hurt(f, key, 5.0, 560.0, 1.6, 86.0, 1 if rng.randf() < 0.5 else -1, 0.7)
			"snowball":
				h["acc"] = float(h["acc"]) + delta
				if float(h["acc"]) >= float(h["every"]):
					h["acc"] = 0.0
					var sd := 1 if rng.randf() < 0.5 else -1
					objs.append({"kind": "snow", "dir": sd, "warn": 1.0, "x": float(h["x0"]) if sd > 0 else float(h["x1"]),
						"y": float(h["y"]), "vy": 0.0, "r": 16.0, "sp": float(h["speed"])})
					Sfx.play("p_bola_neve", 0.5)
			"lightning":
				h["acc"] = float(h["acc"]) + delta
				if float(h["acc"]) >= float(h["every"]):
					h["acc"] = 0.0
					var lx := rng.randf_range(float(h["x0"]), float(h["x1"]))
					if not alive.is_empty() and rng.randf() < 0.7:
						lx = float(alive[rng.randi() % alive.size()].global_position.x) + rng.randf_range(-40.0, 40.0)
					var ly := Art.surface_below(lx, -100.0)
					objs.append({"kind": "bolt", "x": lx, "y": ly if ly >= 0.0 else 760.0, "warn": 1.1, "on": 0.25})
					Sfx.play("p_raio_aviso", 0.6)
			"tide":
				var lv2 := _tide(h)
				var cur_dir := 1.0 if _cnum(h) % 2 == 0 else -1.0
				if int(_sn.get(key, -1)) != _cnum(h):
					_sn[key] = _cnum(h)
					Sfx.play("p_mare", 0.5)
				for f in alive:
					_edge("w%d" % f.get_instance_id(), _feet(f) > lv2 + 10.0, "p_agua", 0.7)
					if _feet(f) > lv2 + 10.0:
						# na água: boia para cima e a correnteza leva para o lado
						var fv: Vector2 = f.velocity
						fv.y = move_toward(fv.y, -260.0, 2400.0 * delta)
						f.velocity = fv
						_push(f, cur_dir * float(h["current"]) * delta)
			"bumper":
				var bp := _bumper_pos(h)
				for f in alive:
					if _circ_hit(f, bp, float(h["r"])):
						var d: Vector2 = (f.global_position - bp).normalized()
						var ang := rad_to_deg(atan2(-d.y, absf(d.x)))
						_hurt(f, key, 4.0, float(h.get("pow", 700.0)), 1.4, ang, 1 if d.x >= 0.0 else -1, 0.35)
						h["flash"] = 0.25
						_pulse(key, 0.2, "p_bumper", 0.7)
				h["flash"] = maxf(float(h.get("flash", 0.0)) - delta, 0.0)
			"ice":
				for f in alive:
					if f.is_on_floor() and absf(f.velocity.x) > 260.0:
						_pulse(key + "#%d" % f.get_instance_id(), 0.7, "p_gelo", 0.22)
			"gravity":
				var gc := _cyc(h)
				var low: bool = gc >= float(h["warn"]) and gc < float(h["warn"]) + float(h["dur"])
				Art.grav = lerpf(Art.grav, float(h["mult"]) if low else 1.0, minf(6.0 * delta, 1.0))
				if bool(_sn.get(key, false)) and not low:
					Sfx.play("p_gravidade_fim", 0.5)
				_edge(key, low, "p_gravidade", 0.6)
			"vanish":
				_vanish(h)
			"sweeper":
				var sa := t * float(h["speed"]) + float(h["ph"])
				var sdir := Vector2(cos(sa), sin(sa))
				var spos: Vector2 = h["pos"]
				_pulse(key, 1.2, "p_varredor", 0.3)
				for f in alive:
					var sd: Vector2 = f.global_position - spos
					var along := sd.dot(sdir)
					if along > 24.0 and along < float(h["len"]) and absf(sd.cross(sdir)) < 24.0:
						_hurt(f, key, 14.0, 440.0, 2.8, 60.0, _away(f, spos.x), 0.7)
			"walls":
				var wd := _wall_depth(h)
				var dep: float = wd[0]
				if int(wd[1]) >= 2 and dep > 4.0:
					var wl := Rect2(float(h["lx"]) - 80.0, 60.0, 80.0 + dep, 700.0)
					var wr := Rect2(float(h["rx"]) - dep, 60.0, 80.0 + dep, 700.0)
					for f in alive:
						if _rect_hit(f, wl):
							_hurt(f, key + "l", 16.0, 480.0, 3.0, 50.0, 1, 0.8)
						elif _rect_hit(f, wr):
							_hurt(f, key + "r", 16.0, 480.0, 3.0, 50.0, -1, 0.8)
				_edge(key + "a", int(wd[1]) == 1, "p_aviso", 0.6)
				_edge(key, int(wd[1]) == 2, "p_paredes", 0.8)
			"portal":
				var pa: Vector2 = h["a"]
				var pb: Vector2 = h["b"]
				var prr: float = h["r"]
				for f in alive:
					var kp := "portal#%d" % f.get_instance_id()
					if float(cds.get(kp, 0.0)) > 0.0:
						continue
					var fp: Vector2 = f.global_position
					var dest := Vector2.ZERO
					var go := false
					if absf(fp.x - pa.x) < 26.0 and absf(fp.y - pa.y) < prr:
						dest = pb + Vector2(0.0, fp.y - pa.y)
						go = true
					elif absf(fp.x - pb.x) < 26.0 and absf(fp.y - pb.y) < prr:
						dest = pa + Vector2(0.0, fp.y - pb.y)
						go = true
					if go:
						cds[kp] = 1.0
						get_tree().call_group("fxlayer", "dust_fx", fp, 8)
						f.global_position = dest
						get_tree().call_group("fxlayer", "dust_fx", dest, 8)
						Sfx.play("p_portal", 0.6)
			"spring":
				var spx: float = h["x"]
				var spy: float = h["y"]
				var spw: float = h["w"]
				h["anim"] = maxf(float(h.get("anim", 0.0)) - delta, 0.0)
				for f in alive:
					var sft := _feet(f)
					if absf(f.global_position.x - spx) < spw * 0.5 + 8.0 and sft > spy - 10.0 and sft < spy + 12.0 \
							and f.velocity.y > -50.0:
						var ks := "spr#%d" % f.get_instance_id()
						if float(cds.get(ks, 0.0)) <= 0.0:
							cds[ks] = 0.25
							f.velocity.y = -float(h["power"])
							h["anim"] = 0.3
							Sfx.play("p_mola", 0.6)
							get_tree().call_group("fxlayer", "dust_fx", Vector2(spx, spy), 6)
			"acid":
				var amid := (float(h["x0"]) + float(h["x1"])) / 2.0
				for f in alive:
					var afx: float = f.global_position.x
					if afx > float(h["x0"]) and afx < float(h["x1"]) and _feet(f) > float(h["y"]) - 2.0:
						_hurt(f, key, 6.0, 600.0, 1.0, 88.0, -1 if afx < amid else 1, 0.4, "p_acido")
			"stomp":
				h["acc"] = float(h["acc"]) + delta
				if float(h["acc"]) >= float(h["every"]):
					h["acc"] = 0.0
					var fx4 := rng.randf_range(float(h["x0"]), float(h["x1"]))
					if not alive.is_empty() and rng.randf() < 0.6:
						fx4 = clampf(float(alive[rng.randi() % alive.size()].global_position.x), float(h["x0"]), float(h["x1"]))
					var fy4 := Art.surface_below(fx4, -100.0)
					objs.append({"kind": "foot", "x": fx4, "y": fy4 if fy4 >= 0.0 else 780.0, "warn": 1.2, "p": -160.0,
						"v": 0.0, "had": fy4 >= 0.0})
					Sfx.play("p_pisao_aviso", 0.6)
			"orbiter":
				var op := _orbiter_pos(h)
				for f in alive:
					if f.global_position.distance_to(op) < 260.0:
						_pulse(key + "s", 1.5, "p_orbe", 0.3)
					if _circ_hit(f, op, float(h["r"])):
						_hurt(f, key, 12.0, 430.0, 2.8, 50.0, _away(f, op.x), 0.6)
			"fan":
				var fnx: float = h["x"]
				var fnw: float = h["w"]
				for f in alive:
					var fnt := _feet(f)
					if absf(f.global_position.x - fnx) < fnw * 0.5 and fnt < float(h["y"]) + 8.0 \
							and fnt > float(h["y"]) - float(h["h"]):
						if f.velocity.y > -float(h["lift"]):
							f.velocity.y = move_toward(f.velocity.y, -float(h["lift"]), 3400.0 * delta)
						_pulse(key + "s", 1.0, "vento", 0.2)
			"lavapit":
				for f in alive:
					if _feet(f) > float(h["y"]) + 4.0:
						# lava é morte imediata (perde uma vida)
						get_tree().call_group("fxlayer", "dust_fx", Vector2(f.global_position.x, float(h["y"])), 12)
						Sfx.play("lava", 0.7)
						f._ko()
			"fireball":
				h["acc"] = float(h["acc"]) + delta
				if float(h["acc"]) >= float(h["every"]):
					h["acc"] = 0.0
					var fbx := rng.randf_range(float(h["x0"]), float(h["x1"]))
					objs.append({"kind": "fire", "p": Vector2(fbx, float(h["y"])), "warn": 0.7, "y0": float(h["y"]),
						"v": Vector2(rng.randf_range(-140.0, 140.0), -rng.randf_range(700.0, 900.0))})
			"bigwave":
				var bw := _bigwave(h)
				_edge(key, int(bw["s"]) == 1, "p_mare", 0.8)
				if int(bw["s"]) == 2:
					for f in alive:
						if _rect_hit(f, bw["r"]):
							_hurt(f, key, 16.0, 560.0, 3.0, 35.0, int(bw["dir"]), 1.0)
			"spider":
				var spp := _spider_pos(h)
				for f in alive:
					if _circ_hit(f, spp, float(h["r"])):
						_hurt(f, key, 10.0, 420.0, 2.2, 70.0, _away(f, spp.x), 0.7)
			"web":
				var wzr := Rect2(float(h["x0"]), float(h["y0"]), float(h["x1"]) - float(h["x0"]), float(h["y1"]) - float(h["y0"]))
				for f in alive:
					if _rect_hit(f, wzr):
						f.slow_t = maxf(f.slow_t, 0.25)
	# objetos soltos
	var keep: Array = []
	for o in objs:
		if _obj_step(o, delta, alive):
			keep.append(o)
	objs = keep + pending
	pending = []


func _spawn_falling(h: Dictionary) -> void:
	var x := rng.randf_range(float(h["x0"]), float(h["x1"]))
	var ty := Art.surface_below(x, -100.0)
	if ty < 0.0:
		ty = 780.0
	if h["type"] == "meteor":
		Sfx.play("meteoro", 0.7)
		var start := Vector2(x - 180.0, -80.0)
		objs.append({"kind": "meteor", "p": start, "target": Vector2(x, ty), "warn": 1.0,
			"v": (Vector2(x, ty) - start).normalized() * 900.0})
	else:
		var ln := rng.randf_range(34.0, 54.0)
		Sfx.play("p_estalactite_aviso", 0.6)
		objs.append({"kind": "stal", "p": Vector2(x, ln + 6.0), "len": ln, "target": Vector2(x, ty), "warn": 1.0,
			"v": Vector2.ZERO})


func _boom(p: Vector2, radius: float, alive: Array, key: String, dmg: float) -> void:
	Sfx.play("explosao", 0.6)
	for f in alive:
		if _circ_hit(f, p, radius):
			_hurt(f, key, dmg, 430.0, 3.0, 65.0, _away(f, p.x), 0.4)
	pending.append({"kind": "boom", "p": p, "t": 0.35, "r": radius})
	get_tree().call_group("fxlayer", "dust_fx", p, 8)


## Avança um objeto; devolve false quando ele deve sumir.
func _obj_step(o: Dictionary, delta: float, alive: Array) -> bool:
	match String(o["kind"]):
		"boom":
			o["t"] = float(o["t"]) - delta
			return float(o["t"]) > 0.0
		"meteor":
			if float(o["warn"]) > 0.0:
				o["warn"] = float(o["warn"]) - delta
				return true
			o["p"] = (o["p"] as Vector2) + (o["v"] as Vector2) * delta
			var p: Vector2 = o["p"]
			for f in alive:
				if _circ_hit(f, p, 22.0):
					_boom(p, 75.0, alive, "met", 13.0)
					return false
			if p.y >= (o["target"] as Vector2).y:
				_boom(Vector2(p.x, (o["target"] as Vector2).y), 75.0, alive, "met", 13.0)
				return false
			return p.y < 800.0
		"ball":
			o["p"] = (o["p"] as Vector2) + (o["v"] as Vector2) * delta
			var bp: Vector2 = o["p"]
			for f in alive:
				if _circ_hit(f, bp, float(o["r"])):
					_hurt(f, "ball", 12.0, 430.0, 2.8, 35.0, 1 if (o["v"] as Vector2).x > 0.0 else -1, 0.3, "p_bala")
					pending.append({"kind": "boom", "p": bp, "t": 0.25, "r": 30.0})
					return false
			return bp.x > -120.0 and bp.x < 1400.0
		"stal":
			if float(o["warn"]) > 0.0:
				o["warn"] = float(o["warn"]) - delta
				return true
			o["v"] = (o["v"] as Vector2) + Vector2(0.0, 1400.0 * delta)
			o["p"] = (o["p"] as Vector2) + (o["v"] as Vector2) * delta
			var sp: Vector2 = o["p"]
			var ln: float = o["len"]
			var r := Rect2(sp.x - 11.0, sp.y - ln, 22.0, ln)
			for f in alive:
				if _rect_hit(f, r):
					_hurt(f, "stal", 12.0, 400.0, 2.8, 70.0, _away(f, sp.x), 0.4, "p_estalactite")
					pending.append({"kind": "boom", "p": sp, "t": 0.3, "r": 34.0})
					return false
			if sp.y >= (o["target"] as Vector2).y:
				pending.append({"kind": "boom", "p": Vector2(sp.x, (o["target"] as Vector2).y), "t": 0.3, "r": 34.0})
				Sfx.play("p_estalactite", 0.7)
				get_tree().call_group("fxlayer", "dust_fx", Vector2(sp.x, (o["target"] as Vector2).y), 6)
				return false
			return sp.y < 800.0
		"mine":
			if float(o["arm"]) > 0.0:
				o["arm"] = float(o["arm"]) - delta
				return true
			o["fuse"] = float(o["fuse"]) - delta
			var mp: Vector2 = (o["p"] as Vector2) + Vector2(0.0, -8.0)
			var touched := false
			for f in alive:
				if _circ_hit(f, mp, 16.0):
					touched = true
			if touched or float(o["fuse"]) <= 0.0:
				_boom(mp, 85.0, alive, "mine", 14.0)
				return false
			return true
		"snow":
			if float(o["warn"]) > 0.0:
				o["warn"] = float(o["warn"]) - delta
				return true
			var dir: int = o["dir"]
			o["x"] = float(o["x"]) + dir * float(o["sp"]) * delta
			o["r"] = minf(float(o["r"]) + 14.0 * delta, 42.0)
			# sem chão embaixo: cai
			if Art.surface_below(float(o["x"]), float(o["y"]) - 2.0) < 0.0 or float(o["vy"]) > 0.0:
				o["vy"] = float(o["vy"]) + 1400.0 * delta
				o["y"] = float(o["y"]) + float(o["vy"]) * delta
			var c := Vector2(float(o["x"]), float(o["y"]) - float(o["r"]))
			for f in alive:
				if _circ_hit(f, c, float(o["r"])):
					_hurt(f, "snow", 14.0, 450.0, 2.8, 35.0, dir, 0.6, "p_neve_impacto")
					pending.append({"kind": "boom", "p": c, "t": 0.3, "r": float(o["r"]) + 10.0})
					get_tree().call_group("fxlayer", "dust_fx", c, 10)
					return false
			return float(o["y"]) < 800.0 and float(o["x"]) > -100.0 and float(o["x"]) < 1380.0
		"bolt":
			if float(o["warn"]) > 0.0:
				o["warn"] = float(o["warn"]) - delta
				if float(o["warn"]) <= 0.0:
					Sfx.play("p_raio", 0.9)
					get_tree().call_group("fxlayer", "dust_fx", Vector2(float(o["x"]), float(o["y"])), 8)
				return true
			o["on"] = float(o["on"]) - delta
			var br := Rect2(float(o["x"]) - 22.0, -100.0, 44.0, float(o["y"]) + 100.0)
			for f in alive:
				if _rect_hit(f, br):
					_hurt(f, "bolt", 14.0, 450.0, 2.6, 80.0, _away(f, float(o["x"])), 0.5)
			return float(o["on"]) > 0.0
		"foot":
			if float(o["warn"]) > 0.0:
				o["warn"] = float(o["warn"]) - delta
				return true
			o["v"] = float(o["v"]) + 2600.0 * delta
			o["p"] = float(o["p"]) + float(o["v"]) * delta
			var fty: float = o["y"]
			if float(o["p"]) >= fty:
				var ffx: float = o["x"]
				for f in alive:
					if _rect_hit(f, Rect2(ffx - 70.0, fty - 100.0, 140.0, 110.0)):
						_hurt(f, "foot", 20.0, 520.0, 3.4, 70.0, _away(f, ffx), 0.6)
				Sfx.play("p_pisao", 0.9)
				get_tree().call_group("fxlayer", "dust_fx", Vector2(ffx, fty), 12)
				if bool(o["had"]):
					Sfx.play("p_onda", 0.5)
					for dd in [-1, 1]:
						pending.append({"kind": "wave", "x": ffx + dd * 80.0, "y": fty, "dir": dd, "life": 1.0})
				return false
			return true
		"wave":
			o["life"] = float(o["life"]) - delta
			o["x"] = float(o["x"]) + int(o["dir"]) * 430.0 * delta
			if Art.surface_below(float(o["x"]), float(o["y"]) - 2.0) < 0.0:
				return false
			var wrc := Rect2(float(o["x"]) - 22.0, float(o["y"]) - 36.0, 44.0, 36.0)
			for f in alive:
				if _rect_hit(f, wrc):
					_hurt(f, "wave", 8.0, 380.0, 2.0, 60.0, int(o["dir"]), 0.8)
			return float(o["life"]) > 0.0
		"fire":
			if float(o["warn"]) > 0.0:
				o["warn"] = float(o["warn"]) - delta
				return true
			var fbv: Vector2 = o["v"]
			fbv.y += 1500.0 * delta
			o["v"] = fbv
			var fbp: Vector2 = (o["p"] as Vector2) + fbv * delta
			o["p"] = fbp
			for f in alive:
				if _circ_hit(f, fbp, 15.0):
					_hurt(f, "fire", 12.0, 450.0, 2.8, 60.0, _away(f, fbp.x), 0.4)
					return false
			return not (fbp.y > float(o["y0"]) + 20.0 and fbv.y > 0.0)
	return false


func _count(kind: String) -> int:
	var n := 0
	for o in objs:
		if o["kind"] == kind:
			n += 1
	return n


# ---------------------------------------------------------------- estado dos perigos (também usado no desenho)

func _saw_pos(h: Dictionary) -> Vector2:
	var k := 0.5 - 0.5 * cos(t * TAU / float(h["period"]) + float(h["ph"]))
	return (h["a"] as Vector2).lerp(h["b"], k)


## [nível da lava, avisando?]
func _lava(h: Dictionary) -> Array:
	var P: float = h["period"]
	var c := _cyc(h)
	var L: float = h["low"]
	var H: float = h["high"]
	var w0 := P * 0.5
	var r0 := w0 + 2.5
	var r1 := r0 + 2.0
	var f0 := r1 + 2.5
	if c < r0:
		return [L, c >= w0]
	if c < r1:
		return [lerpf(L, H, smoothstep(0.0, 1.0, (c - r0) / 2.0)), false]
	if c < f0:
		return [H, false]
	return [lerpf(H, L, smoothstep(0.0, 1.0, (c - f0) / (P - f0))), false]


## 0 desligado, 1 aviso, 2 disparando
func _laser_state(h: Dictionary) -> int:
	var c := _cyc(h)
	if c < float(h["warn"]):
		return 1
	if c < float(h["warn"]) + float(h["on"]):
		return 2
	return 0


## [direção, força atual (0 = parado), avisando?]
func _wind(h: Dictionary) -> Array:
	var c := _cyc(h)
	var dir := 1.0 if _cnum(h) % 2 == 0 else -1.0
	var wn: float = h["warn"]
	var du: float = h["dur"]
	if c < wn:
		return [dir, 0.0, true]
	if c < wn + du:
		var e := minf(minf((c - wn) / 0.4, (wn + du - c) / 0.4), 1.0)
		return [dir, float(h["force"]) * e, false]
	return [dir, 0.0, false]


## {s: 0 nada | 1 aviso | 2 passando, dir, r}
func _train(h: Dictionary) -> Dictionary:
	var c := _cyc(h)
	var dir := 1 if _cnum(h) % 2 == 0 else -1
	var wn: float = h["warn"]
	if c < wn:
		return {"s": 1, "dir": dir}
	var front := (c - wn) * float(h["speed"])
	var L: float = h["len"]
	var x0 := -200.0 + front - L if dir > 0 else 1480.0 - front
	if (dir > 0 and x0 > 1400.0) or (dir < 0 and x0 + L < -120.0):
		return {"s": 0, "dir": dir}
	return {"s": 2, "dir": dir, "r": Rect2(x0, float(h["y"]) - float(h["h"]), L, float(h["h"]))}


## [base do bloco, fase: 0 parado, 1 tremendo, 2 descendo, 3 embaixo, 4 subindo]
func _crusher(h: Dictionary) -> Array:
	var c := _cyc(h) / float(h["period"])
	var rest: float = h["rest"]
	var gy: float = h["y"]
	if c < 0.52:
		return [rest, 0]
	if c < 0.68:
		return [rest, 1]
	if c < 0.716:
		return [lerpf(rest, gy, (c - 0.68) / 0.036), 2]
	if c < 0.84:
		return [gy, 3]
	return [lerpf(gy, rest, (c - 0.84) / 0.16), 4]


func _crusher_rect(h: Dictionary, bottom: float) -> Rect2:
	var w: float = h["w"]
	return Rect2(float(h["x"]) - w / 2.0, bottom - 90.0, w, 90.0)


## [posição da bola, direção do movimento]
func _pendulum(h: Dictionary) -> Array:
	var w := t * TAU / float(h["period"]) + float(h["ph"])
	var a := float(h["amp"]) * sin(w)
	var pos: Vector2 = (h["pivot"] as Vector2) + Vector2(sin(a), cos(a)) * float(h["len"])
	return [pos, 1 if cos(w) >= 0.0 else -1]


func _geyser_rect(h: Dictionary) -> Rect2:
	var c := _cyc(h)
	var wn: float = h["warn"]
	var on: float = h["on"]
	if c < wn or c >= wn + on:
		return Rect2()
	var k := minf((c - wn) / 0.2, 1.0) * minf((wn + on - c) / 0.25, 1.0)
	var hh := float(h["h"]) * k
	var w: float = h["w"]
	return Rect2(float(h["x"]) - w / 2.0, float(h["y"]) - hh, w, hh)


# ---------------------------------------------------------------- desenho

## Liga/desliga um bloco de chão (colisão + desenho).
func _set_ground(i: int, on: bool) -> void:
	if bool(gr_on[i]) == on:
		return
	gr_on[i] = on
	var cs := (solids[i] as Node).get_child(0) as CollisionShape2D
	cs.set_deferred("disabled", not on)
	var gl: Array = []
	for j in gr_all.size():
		if gr_on[j]:
			gl.append(gr_all[j])
	Art.grounds = gl


## Tabuleiro Instável: a cada ciclo 1-2 blocos piscam (aviso) e somem por um tempo.
func _vanish(h: Dictionary) -> void:
	var tiles := gr_all.size()
	if tiles < 2:
		return
	var n := _cnum(h)
	if int(h.get("n", -999)) != n:
		h["n"] = n
		var cur: Array = []
		var k1 := rng.randi() % tiles
		cur.append(k1)
		if tiles > 3 and rng.randf() < 0.5:
			cur.append((k1 + 2 + rng.randi() % (tiles - 3)) % tiles)
		h["cur"] = cur
	var c := _cyc(h)
	var off := c >= float(h["warn"]) and c < float(h["warn"]) + float(h["off"])
	var cur2: Array = h["cur"]
	for i in tiles:
		_set_ground(i, not (off and cur2.has(i)))
	if bool(_sn.get("vanish", false)) and not off:
		Sfx.play("p_volta", 0.5)
	_edge("vanish", off, "p_some", 0.6)


## [profundidade das paredes, fase: 0 parado | 1 aviso | 2 fechando | 3 fechada | 4 abrindo]
func _wall_depth(h: Dictionary) -> Array:
	var P: float = h["period"]
	var c := _cyc(h)
	var w0 := P - 4.5
	var md: float = h["depth"]
	if c < w0:
		return [0.0, 0]
	if c < w0 + 1.2:
		return [0.0, 1]
	if c < w0 + 1.7:
		return [md * smoothstep(0.0, 1.0, (c - w0 - 1.2) / 0.5), 2]
	if c < w0 + 2.9:
		return [md, 3]
	return [md * (1.0 - smoothstep(0.0, 1.0, (c - w0 - 2.9) / 1.6)), 4]


## Onda gigante: {s: 0 nada | 1 aviso | 2 passando, dir, r}
func _bigwave(h: Dictionary) -> Dictionary:
	var c := _cyc(h)
	var dir := 1 if _cnum(h) % 2 == 0 else -1
	var wn: float = h["warn"]
	if c < wn:
		return {"s": 1, "dir": dir}
	var L := 280.0
	var front := (c - wn) * float(h["speed"])
	var x0 := -200.0 + front - L if dir > 0 else 1480.0 - front
	if (dir > 0 and x0 > 1400.0) or (dir < 0 and x0 + L < -120.0):
		return {"s": 0, "dir": dir}
	return {"s": 2, "dir": dir, "r": Rect2(x0, float(h["y"]) - float(h["h"]), L, float(h["h"]))}


func _spider_pos(h: Dictionary) -> Vector2:
	var k := 0.5 - 0.5 * cos(t * TAU / float(h["period"]) + float(h["ph"]))
	return Vector2(float(h["x"]), lerpf(float(h["top"]), float(h["reach"]), smoothstep(0.0, 1.0, k)))


func _orbiter_pos(h: Dictionary) -> Vector2:
	var a := t * float(h["speed"]) + float(h["ph"])
	return (h["pos"] as Vector2) + Vector2(cos(a), sin(a)) * float(h["orbit"])


## [posição x do tornado, estado: 0 ausente | 1 aviso | 2 ativo]
func _tornado(h: Dictionary) -> Array:
	var c := _cyc(h)
	var wn: float = h["warn"]
	var du: float = h["dur"]
	if c < wn:
		return [h["x0"], 1]
	if c < wn + du:
		var k := 0.5 - 0.5 * cos((c - wn) / du * TAU)
		return [lerpf(float(h["x0"]), float(h["x1"]), k), 2]
	return [h["x0"], 0]


## Altura da superfície da água (maré).
func _tide(h: Dictionary) -> float:
	var k := 0.5 - 0.5 * cos(t * TAU / float(h["period"]) + float(h.get("ph", 0.0)))
	return lerpf(float(h["low"]), float(h["high"]), smoothstep(0.0, 1.0, k))


func _bumper_pos(h: Dictionary) -> Vector2:
	var w := t * TAU / float(h["period"]) + float(h.get("ph", 0.0))
	return (h["pos"] as Vector2) + (h["amp"] as Vector2) * sin(w)


func _draw() -> void:
	var P := Art.pal
	if P.is_empty():
		return
	_draw_back(P)
	var style := String(data.get("style", "grass"))
	if style == "island":
		_island(P)
	else:
		for g in Art.grounds:
			match style:
				"metal":
					_ground_metal(g, P)
				"stone":
					_ground_stone(g, P)
				_:
					_ground_grass(g, P)
	var ps := String(data.get("pstyle", "wood"))
	for pl in plats:
		_plat(pl, ps, P)
	_draw_front(P)


## Placa de aviso (triângulo amarelo que pulsa).
func _bang(p: Vector2, a := 1.0) -> void:
	a = clampf(a, 0.0, 1.0)
	var k := 1.0 + 0.08 * sin(t * 12.0)
	Art.circ(self, p, 28.0 * k, Color(1.0, 0.45, 0.1, 0.22 * a))
	var pts := PackedVector2Array([p + Vector2(0, -22) * k, p + Vector2(4, -20) * k, p + Vector2(22, 11) * k, p + Vector2(19, 16) * k,
		p + Vector2(-19, 16) * k, p + Vector2(-22, 11) * k, p + Vector2(-4, -20) * k])
	Art.poly(self, pts, Color(1.0, 0.8, 0.14, a))
	Art.poly(self, PackedVector2Array([pts[0], pts[6], pts[5]]), Color(1.0, 0.95, 0.55, a))
	pts.append(pts[0])
	Art.polyline(self, pts, Color(Hz.INK, a), 3.5)
	Art.rrect(self, Rect2(p.x - 3.0, p.y - 10.0, 6.0, 15.0), 3.0, Color(Hz.INK, a))
	Art.circ(self, p + Vector2(0, 10.0), 3.4, Color(Hz.INK, a))


func _blink(speed := 12.0) -> float:
	return 0.5 + 0.5 * sin(t * speed)


# --- terreno

func _under_rock(r: Rect2, P: Dictionary) -> void:
	var x0 := r.position.x
	var x1 := r.end.x
	var w := r.size.x
	var top := r.position.y
	var bot := r.end.y
	var cx := x0 + w / 2.0
	var depth := clampf(w * 0.3, 50.0, 190.0)
	var rock := PackedVector2Array([Vector2(x0, top + 10.0), Vector2(x1, top + 10.0), Vector2(x1 - w * 0.06, bot + depth * 0.35),
		Vector2(x1 - w * 0.25, bot + depth * 0.75), Vector2(cx, bot + depth), Vector2(x0 + w * 0.25, bot + depth * 0.75),
		Vector2(x0 + w * 0.06, bot + depth * 0.35)])
	Art.poly(self, rock, P["rock1"])
	var inner := PackedVector2Array()
	for q in rock:
		inner.append(Vector2(cx, top + 10.0).lerp(q, 0.78))
	Art.poly(self, inner, P["rock2"])


func _ground_grass(r: Rect2, P: Dictionary) -> void:
	_under_rock(r, P)
	var x0 := r.position.x
	var w := r.size.x
	var top := r.position.y
	var n := int(w / 70.0)
	for i in n:
		var dx := x0 + 30.0 + i * (w - 60.0) / maxf(n - 1, 1)
		var dl := 14.0 + 10.0 * sin(dx * 0.13)
		Art.rrect(self, Rect2(dx - 5.0, top + r.size.y - 4.0, 10.0, dl + 10.0), 5.0, P["moss"])
	Art.rrect(self, Rect2(x0, top, w, r.size.y + 4.0), 16.0, P["dirt"], P["dirt_dark"], 2.0, 10)
	Art.rrect(self, Rect2(x0 - 6.0, top - 6.0, w + 12.0, 28.0), 14.0, P["grass1"])
	Art.rrect(self, Rect2(x0 - 6.0, top - 8.0, w + 12.0, 20.0), 10.0, P["grass2"])
	Art.rrect(self, Rect2(x0 + 4.0, top - 6.0, w - 8.0, 5.0), 3.0, Color(1, 1, 1, 0.3))
	var nb := int((w - 20.0) / 14.0)
	for i in nb:
		var gx := x0 + 10.0 + i * 14.0
		var hh := 7.0 + 4.0 * sin(i * 0.9)
		var sw := sin(t * 2.2 + i * 0.35) * 2.5 + sin(Time.get_ticks_msec() * 0.002 + i * 0.35) * 1.5
		Art.poly(self, PackedVector2Array([Vector2(gx - 4, top - 4), Vector2(gx + 4, top - 4),
			Vector2(gx + sw, top - 4 - hh)]), P["grass3"])


func _ground_stone(r: Rect2, P: Dictionary) -> void:
	_under_rock(r, P)
	var x0 := r.position.x
	var w := r.size.x
	var top := r.position.y
	Art.rrect(self, Rect2(x0, top, w, r.size.y), 8.0, P["rock2"], P["rock1"], 2.0, 8)
	var line: Color = Color(P["rock1"], 0.9)
	var row := 0
	var y := top + 12.0
	while y < r.end.y - 6.0:
		draw_line(Vector2(x0 + 4.0, y), Vector2(r.end.x - 4.0, y), line, 2.0)
		var y2 := minf(y + 18.0, r.end.y - 4.0)
		var bx := x0 + (24.0 if row % 2 == 0 else 48.0)
		while bx < r.end.x - 8.0:
			draw_line(Vector2(bx, y), Vector2(bx, y2), line, 2.0)
			bx += 48.0
		y += 18.0
		row += 1
	Art.rrect(self, Rect2(x0 - 4.0, top - 4.0, w + 8.0, 14.0), 6.0, P["rock3"])
	Art.rrect(self, Rect2(x0, top - 3.0, w, 4.0), 2.0, Color(1, 1, 1, 0.22))


func _ground_metal(r: Rect2, P: Dictionary) -> void:
	var x0 := r.position.x
	var w := r.size.x
	var top := r.position.y
	# vigas de sustentação
	for k in 3:
		var sx := x0 + w * (0.2 + 0.3 * k)
		Art.rrect(self, Rect2(sx - 12.0, r.end.y - 4.0, 24.0, 760.0 - r.end.y), 4.0, P["metal2"])
		draw_line(Vector2(sx - 12.0, r.end.y + 10.0), Vector2(sx + 12.0, r.end.y + 60.0), Color(P["metal1"], 0.6), 3.0)
	Art.rrect(self, Rect2(x0, top, w, r.size.y), 6.0, P["metal1"], P["metal2"], 3.0, 8)
	# faixa zebrada
	var sy := top + 16.0
	var sx2 := x0 + 8.0
	while sx2 < r.end.x - 22.0:
		Art.poly(self, PackedVector2Array([Vector2(sx2, sy + 12.0), Vector2(sx2 + 8.0, sy), Vector2(sx2 + 18.0, sy),
			Vector2(sx2 + 10.0, sy + 12.0)]), YELLOW)
		sx2 += 22.0
	draw_line(Vector2(x0 + 6.0, sy), Vector2(r.end.x - 6.0, sy), Color(0, 0, 0, 0.3), 1.5)
	draw_line(Vector2(x0 + 6.0, sy + 12.0), Vector2(r.end.x - 6.0, sy + 12.0), Color(0, 0, 0, 0.3), 1.5)
	Art.rrect(self, Rect2(x0 - 3.0, top - 3.0, w + 6.0, 10.0), 4.0, P["metal3"])
	var rx := x0 + 14.0
	while rx < r.end.x - 10.0:
		Art.circ(self, Vector2(rx, top + 2.0), 2.0, P["metal2"])
		rx += 40.0


# --- plataformas

func _plat(pl: Dictionary, style: String, P: Dictionary) -> void:
	var st: int = pl["state"]
	var p: Vector2 = (pl["p"] as Vector2) + Vector2(0.0, float(pl["off"]))
	var half: float = pl["half"]
	var a := 1.0
	if st == 1:
		p += Vector2(sin(t * 70.0) * 2.5, cos(t * 55.0) * 1.5)
	elif st == 2:
		a = clampf(1.0 - float(pl["off"]) / 400.0, 0.0, 1.0)
	elif st == 3:
		a = 1.0 - float(pl["st"]) / 0.8
	if a <= 0.01:
		return
	match style:
		"metal":
			_plat_metal(p, half, P)
		"stone":
			_plat_stone(p, half, P, a, bool(pl["crumble"]), st)
		"rock":
			_plat_rock(p, half, P)
		_:
			_plat_wood(p, half, P)


func _plat_wood(p: Vector2, half: float, P: Dictionary) -> void:
	var r := Rect2(p.x - half, p.y - 6.0, half * 2.0, 12.0)
	Art.ellipse(self, Vector2(p.x, p.y + 20.0), half * 0.92, 14.0, Color(0.7, 0.85, 1.0, 0.1))
	for f in [-0.72, -0.24, 0.38, 0.8]:
		var vx: float = f * half
		var vl := 18.0 + 10.0 * sin(vx * 0.3 + p.x)
		var sw := sin(t * 1.6 + vx) * 3.0
		var a := Vector2(p.x + vx, p.y + 4.0)
		var b := Vector2(p.x + vx + sw, p.y + 4.0 + vl)
		draw_line(a, b, P["moss"], 3.0, true)
		Art.circ(self, b, 4.5, P["grass2"])
		Art.circ(self, a.lerp(b, 0.5) + Vector2(4, 0), 3.5, P["grass3"])
	Art.rrect(self, r, 6.0, P["plank"], P["plank_dark"], 2.0, 6)
	Art.rrect(self, Rect2(r.position + Vector2(5, 1.5), Vector2(r.size.x - 10.0, 3.5)), 2.0, P["plank_light"])
	var lx := -half + 50.0
	while lx < half - 20.0:
		draw_line(Vector2(p.x + lx, r.position.y + 4.0), Vector2(p.x + lx, r.end.y - 1.0), Color(P["plank_dark"], 0.6), 1.5, true)
		lx += 50.0
	var cr: Color = P["crystal1"]
	for ex in [-half + 8.0, half - 8.0]:
		var pulse := 0.5 + 0.5 * sin(t * 2.4 + ex)
		Art.circ(self, Vector2(p.x + ex, p.y - 12.0), 12.0, Color(cr, 0.1 + 0.1 * pulse))
		Art.poly(self, PackedVector2Array([Vector2(p.x + ex - 5, p.y - 6), Vector2(p.x + ex + 5, p.y - 6),
			Vector2(p.x + ex, p.y - 20)]), cr)


func _plat_metal(p: Vector2, half: float, P: Dictionary) -> void:
	var r := Rect2(p.x - half, p.y - 6.0, half * 2.0, 14.0)
	draw_line(Vector2(p.x - half * 0.6, p.y + 8.0), Vector2(p.x - half * 0.3, p.y + 26.0), P["metal2"], 4.0)
	draw_line(Vector2(p.x + half * 0.6, p.y + 8.0), Vector2(p.x + half * 0.3, p.y + 26.0), P["metal2"], 4.0)
	Art.rrect(self, r, 4.0, P["metal1"], P["metal2"], 2.0, 6)
	Art.rrect(self, Rect2(r.position + Vector2(4, 1.5), Vector2(r.size.x - 8.0, 3.0)), 2.0, P["metal3"])
	for ex in [-half + 8.0, half - 8.0]:
		Art.circ(self, Vector2(p.x + ex, p.y + 2.0), 2.5, P["metal2"])
	var cr: Color = P["crystal1"]
	var blink := 0.5 + 0.5 * sin(t * 3.0 + p.x)
	Art.circ(self, Vector2(p.x, p.y + 2.0), 3.5, Color(cr, 0.5 + 0.5 * blink))


func _plat_stone(p: Vector2, half: float, P: Dictionary, a: float, crumble: bool, st: int) -> void:
	var r := Rect2(p.x - half, p.y - 6.0, half * 2.0, 16.0)
	var under := PackedVector2Array([Vector2(p.x - half + 6.0, p.y + 8.0), Vector2(p.x + half - 6.0, p.y + 8.0),
		Vector2(p.x + half * 0.4, p.y + 26.0), Vector2(p.x - half * 0.3, p.y + 30.0)])
	Art.poly(self, under, Color(P["rock1"], a))
	Art.rrect(self, r, 5.0, Color(P["rock2"], a), Color(P["rock1"], a), 2.0)
	Art.rrect(self, Rect2(r.position + Vector2(3, 1), Vector2(r.size.x - 6.0, 4.0)), 2.0, Color(P["rock3"], a))
	if crumble:
		var cc := Color(P["rock1"], a)
		Art.polyline(self, PackedVector2Array([Vector2(p.x - half * 0.5, p.y - 5.0), Vector2(p.x - half * 0.42, p.y + 2.0),
			Vector2(p.x - half * 0.5, p.y + 9.0)]), cc, 1.5, true)
		Art.polyline(self, PackedVector2Array([Vector2(p.x + half * 0.3, p.y - 5.0), Vector2(p.x + half * 0.38, p.y + 3.0),
			Vector2(p.x + half * 0.28, p.y + 9.0)]), cc, 1.5, true)
		if st == 1:
			Art.rrect(self, r, 5.0, Color(1.0, 0.3, 0.2, 0.25 + 0.25 * _blink(30.0)))


func _plat_rock(p: Vector2, half: float, P: Dictionary) -> void:
	var rock := PackedVector2Array([Vector2(p.x - half, p.y), Vector2(p.x + half, p.y), Vector2(p.x + half * 0.6, p.y + half * 0.28),
		Vector2(p.x + half * 0.15, p.y + half * 0.5), Vector2(p.x - half * 0.2, p.y + half * 0.4), Vector2(p.x - half * 0.65, p.y + half * 0.25)])
	Art.poly(self, rock, P["rock1"])
	var inner := PackedVector2Array()
	for q in rock:
		inner.append(Vector2(p.x, p.y).lerp(q, 0.7))
	Art.poly(self, inner, P["rock2"])
	var cr: Color = P["crystal2"]
	var tip := Vector2(p.x + half * 0.1, p.y + half * 0.5)
	Art.circ(self, tip + Vector2(0, 12), 10.0, Color(cr, 0.15 + 0.1 * sin(t * 2.0 + p.x)))
	Art.poly(self, PackedVector2Array([tip + Vector2(-6, -4), tip + Vector2(6, -4), tip + Vector2(0, 18)]), cr)
	Art.rrect(self, Rect2(p.x - half - 4.0, p.y - 8.0, half * 2.0 + 8.0, 18.0), 9.0, P["grass1"])
	Art.rrect(self, Rect2(p.x - half - 4.0, p.y - 9.0, half * 2.0 + 8.0, 12.0), 6.0, P["grass2"])
	Art.rrect(self, Rect2(p.x - half + 4.0, p.y - 8.0, half * 2.0 - 8.0, 3.0), 2.0, Color(1, 1, 1, 0.3))


# --- ilha original (mapa 0)

func _island(P: Dictionary) -> void:
	for i in 4:
		Art.circ(self, Vector2(640, 585), 300.0 + i * 70.0, Color(0.6, 0.8, 1.0, 0.03))
	for cr in [[404.0, 624.0, 36.0, 0], [466.0, 660.0, 46.0, 1], [560.0, 690.0, 32.0, 0], [724.0, 690.0, 40.0, 1],
			[816.0, 660.0, 48.0, 0], [880.0, 624.0, 34.0, 1]]:
		var cx: float = cr[0]
		var cy: float = cr[1]
		var cl: float = cr[2]
		var col: Color = P["crystal1"] if cr[3] == 0 else P["crystal2"]
		var pulse := 0.5 + 0.5 * sin(t * 2.0 + cx * 0.05 + Time.get_ticks_msec() * 0.001)
		Art.circ(self, Vector2(cx, cy + cl * 0.6), cl * 0.9, Color(col, 0.1 + 0.1 * pulse))
		Art.poly(self, PackedVector2Array([Vector2(cx - 9, cy), Vector2(cx + 9, cy), Vector2(cx + 3, cy + cl)]),
			col.lerp(Color.WHITE, 0.2 * pulse))
		Art.poly(self, PackedVector2Array([Vector2(cx - 9, cy), Vector2(cx, cy), Vector2(cx + 3, cy + cl)]),
			col.lightened(0.3))
	var rock := PackedVector2Array([Vector2(340, 534), Vector2(352, 590), Vector2(398, 636), Vector2(470, 672),
		Vector2(560, 702), Vector2(640, 738), Vector2(720, 702), Vector2(810, 672), Vector2(882, 636),
		Vector2(928, 590), Vector2(940, 534)])
	Art.poly(self, rock, P["rock1"])
	var inner := PackedVector2Array()
	for p in rock:
		inner.append(Vector2(640, 540).lerp(p, 0.9))
	Art.poly(self, inner, P["rock2"])
	var inner2 := PackedVector2Array()
	for p in rock:
		inner2.append(Vector2(640, 520).lerp(p, 0.62))
	Art.poly(self, inner2, P["rock3"])
	for dx in [370.0, 440.0, 520.0, 610.0, 700.0, 780.0, 860.0, 915.0]:
		var dl := 14.0 + 10.0 * sin(dx * 0.13)
		Art.rrect(self, Rect2(dx - 5.0, 540.0, 10.0, dl + 20.0), 5.0, P["moss"])
	Art.rrect(self, Rect2(340, 520, 600, 44), 16.0, P["dirt"], P["dirt_dark"], 2.0, 10)
	Art.rrect(self, Rect2(334, 514, 612, 28), 14.0, P["grass1"])
	Art.rrect(self, Rect2(334, 512, 612, 20), 10.0, P["grass2"])
	Art.rrect(self, Rect2(344, 514, 592, 5), 3.0, Color(1, 1, 1, 0.3))
	var tt := Time.get_ticks_msec() * 0.001
	for i in 43:
		var gx := 344.0 + i * 14.0
		var h := 7.0 + 4.0 * sin(i * 0.9)
		var sw := sin(tt * 2.2 + i * 0.35) * 2.5
		Art.poly(self, PackedVector2Array([Vector2(gx - 4, 516), Vector2(gx + 4, 516), Vector2(gx + sw, 516 - h)]),
			P["grass3"])
	var fcols := [Color("e8b04a"), Color("f3e3b0"), Color("7fb8d8"), Color("ffffff"), Color("d98a4a")]
	var k := 0
	for fx in [372.0, 410.0, 495.0, 590.0, 700.0, 790.0, 850.0, 896.0]:
		var sw := sin(tt * 2.0 + fx) * 2.0
		var top := Vector2(fx + sw, 498.0)
		draw_line(Vector2(fx, 516), top, (P["grass1"] as Color).darkened(0.2), 2.5, true)
		var fc: Color = fcols[k % fcols.size()]
		for q in 5:
			var a := q * TAU / 5.0 + tt * 0.3
			Art.circ(self, top + Vector2(cos(a), sin(a)) * 4.5, 3.4, fc)
		Art.circ(self, top, 3.0, Color("fff3a0"))
		k += 1
	var mp := Vector2(560, 513)
	Art.rrect(self, Rect2(mp.x - 3.0, mp.y - 8.0, 6.0, 10.0), 3.0, Color("fff3e0"))
	var cap := PackedVector2Array()
	for q in 13:
		var a := PI + q * PI / 12.0
		cap.append(mp + Vector2(cos(a) * 11.0, sin(a) * 9.0 - 7.0))
	Art.poly(self, cap, Color("c8553d"))
	Art.circ(self, mp + Vector2(-4, -12), 2.0, Color.WHITE)
	Art.circ(self, mp + Vector2(4, -10), 1.6, Color.WHITE)
	for lx in [368.0, 912.0]:
		Art.rrect(self, Rect2(lx - 2.5, 452.0, 5.0, 64.0), 2.0, Color("5a3d4a"))
		Art.arc(self, Vector2(lx, 452.0), 9.0, PI, TAU, 10, Color("5a3d4a"), 3.0, true)
		var pulse := 0.5 + 0.5 * sin(tt * 3.0 + lx)
		Art.circ(self, Vector2(lx, 462.0), 34.0, Color(1.0, 0.85, 0.4, 0.07 + 0.06 * pulse))
		Art.circ(self, Vector2(lx, 462.0), 20.0, Color(1.0, 0.85, 0.4, 0.16 + 0.1 * pulse))
		Art.rrect(self, Rect2(lx - 8.0, 454.0, 16.0, 20.0), 7.0, Color("ffe08a"), Color("5a3d4a"), 2.0)
		Art.circ(self, Vector2(lx, 463.0), 4.0, Color(1, 1, 1, 0.8))


# --- perigos: fundo

func _draw_back(P: Dictionary) -> void:
	for h in hz:
		match String(h["type"]):
			"saw":
				_rail(h["a"], h["b"])
			"laser":
				for side: float in [-1.0, 1.0]:
					_turret(h, side, P)
			"cannon":
				_tower(h["pos"], P)
			"vortex":
				_vortex(h)
			"pendulum":
				var pv: Vector2 = h["pivot"]
				var top := Rect2(pv.x - 64.0, pv.y - 34.0, 128.0, 30.0)
				Art.rrect(self, top, 8.0, P["rock2"], Hz.INK, 3.0)
				Art.rrect(self, Rect2(top.position + Vector2(6, 4), Vector2(116, 6)), 3.0, P["rock3"])
				for q: float in [-48.0, 48.0]:
					Hz.bolt_head(self, pv + Vector2(q, -18.0))
			"stalactite":
				_cave_ceiling(P)
			"hub":
				if h.has("orbit"):
					_wheel(h)
			"lightning":
				var flash := maxf(sin(t * 2.3) * sin(t * 7.1) - 0.8, 0.0) * 4.0
				for q in 10:
					Hz.cloud(self, Vector2(20.0 + q * 142.0 + sin(t * 0.4 + q) * 14.0, 22.0 + 8.0 * sin(t * 0.7 + q * 2.1)), 1.35,
						Color("3a3a58").lerp(Color("9aa0d8"), flash if q % 3 == 0 else 0.0))
			"sweeper":
				_lighthouse(h["pos"])
			"orbiter":
				if float(h["orbit"]) > 0.0:
					var oc: Vector2 = h["pos"]
					var orb: float = h["orbit"]
					for q in 48:
						var a := q * TAU / 48.0 + t * 0.05
						Art.circ(self, oc + Vector2(cos(a), sin(a)) * orb, 2.2, Color(1, 1, 1, 0.3))
			"gravity":
				if Art.grav < 0.9:
					for i in 16:
						var gx := fposmod(i * 89.0 + sin(t * 0.7 + i) * 24.0, 1280.0)
						var gy := 720.0 - fposmod(i * 53.0 + t * (34.0 + i * 2.0), 720.0)
						if i % 4 == 0:
							Hz.boulder(self, Vector2(gx, gy), 9.0 + i % 3 * 3.0, t * 0.6 + i, Color("8a8aa8"))
						else:
							Hz.glow(self, Vector2(gx, gy), 14.0, Color(0.7, 0.6, 1.0, 0.45))
							Art.circ(self, Vector2(gx, gy), 3.0, Color(0.92, 0.88, 1.0, 0.9))
							Art.polyline(self, PackedVector2Array([Vector2(gx - 5, gy + 14), Vector2(gx, gy + 8), Vector2(gx + 5, gy + 14)]),
								Color(0.85, 0.8, 1.0, 0.6), 2.0)
			"web":
				_web_draw(h)
			"train":
				_track(float(h["y"]))


# --- perigos: frente

func _draw_front(P: Dictionary) -> void:
	for h in hz:
		match String(h["type"]):
			"saw":
				_saw(_saw_pos(h), float(h["r"]))
			"lava":
				_lava_draw(h)
			"laser":
				_laser_draw(h)
			"wind":
				_wind_draw(h)
			"train":
				_train_draw(h)
			"crusher":
				_crusher_draw(h, P)
			"conveyor":
				_conveyor_draw(h)
			"electric":
				_electric_draw(h)
			"pendulum":
				_pendulum_draw(h)
			"geyser":
				_geyser_draw(h, P)
			"cannon":
				_cannon_draw(h)
			"spikes":
				var sx0: float = h["x0"]
				var sx1: float = h["x1"]
				var y4: float = h["y"]
				var n := int((sx1 - sx0) / 20.0)
				for q in n:
					var bx0 := sx0 + q * 20.0 + 10.0
					var tall := 20.0 if q % 2 == 0 else 16.0
					Hz.spike(self, Vector2(bx0, y4), Vector2(bx0, y4 - tall), 9.0)
					Art.circ(self, Vector2(bx0, y4 - tall + 2.0), 2.0, Color("e8384a"))
				Art.rrect(self, Rect2(sx0, y4 - 3.0, sx1 - sx0, 8.0), 3.0, Color("6a7488"), Hz.INK, 2.0)
			"hub":
				_hub_draw(h)
			"tornado":
				_tornado_draw(h)
			"tide":
				_tide_draw(h)
			"bumper":
				_bumper_draw(h)
			"ice":
				_ice_draw()
			"gravity":
				if _cyc(h) < float(h["warn"]):
					_bang(Vector2(640, 150), 0.5 + 0.5 * _blink(10.0))
			"vanish":
				_vanish_draw(h)
			"sweeper":
				_sweeper_draw(h)
			"walls":
				_walls_draw(h, P)
			"portal":
				_portal_draw(h["a"], Color("2f9cff"), float(h["r"]), 1.0)
				_portal_draw(h["b"], Color("ff8a1f"), float(h["r"]), -1.0)
			"spring":
				_spring_draw(h)
			"acid":
				_acid_draw(h)
			"orbiter":
				_planet_draw(h)
			"fan":
				_fan_draw(h, P)
			"lavapit":
				_molten(-20.0, 1300.0, float(h["y"]))
			"bigwave":
				_wave_draw(h)
			"spider":
				_spider_draw(h)
	for o in objs:
		_obj_draw(o, P)


# --- serra

func _rail(a: Vector2, b: Vector2) -> void:
	var s := (b - a).normalized().orthogonal()
	Art.polyline(self, PackedVector2Array([a, b]), Hz.INK, 8.0)
	Art.polyline(self, PackedVector2Array([a, b]), Color("7d879c"), 5.0)
	Art.polyline(self, PackedVector2Array([a + s * 0.5, b + s * 0.5]), Color("2a2438"), 1.5)
	var n := int(a.distance_to(b) / 34.0)
	for i in range(1, n):
		Art.circ(self, a.lerp(b, float(i) / n), 1.8, Color("d5deea"))
	for e in [a, b]:
		Hz.ocirc(self, e, 11.0, Color("5a6478"))
		Hz.bolt_head(self, e, 4.0)


func _saw(p: Vector2, r: float) -> void:
	var rot := t * 14.0 + Time.get_ticks_msec() * 0.002
	var teeth := 12
	Hz.glow(self, p, r + 16.0, Color(1, 0.35, 0.25, 0.4))
	var pts := PackedVector2Array()
	for k in teeth:
		var a := rot + k * TAU / teeth
		pts.append(p + Vector2(cos(a), sin(a)) * r * 0.76)
		pts.append(p + Vector2(cos(a + 0.12), sin(a + 0.12)) * (r + 2.0))
		pts.append(p + Vector2(cos(a + 0.3), sin(a + 0.3)) * r * 0.86)
	Hz.opoly(self, pts, Color("e4ebf5"), 3.0)
	Art.circ(self, p, r * 0.7, Color("8d99ad"))
	Art.circ(self, p + Vector2(-r * 0.06, -r * 0.06), r * 0.62, Color("bdc7d8"))
	for k in 4:
		var a := rot * 0.5 + k * TAU / 4.0
		Art.circ(self, p + Vector2(cos(a), sin(a)) * r * 0.43, r * 0.13, Color("565f73"))
	Hz.ocirc(self, p, r * 0.22, Color("c8553d"), 2.0)
	Art.circ(self, p + Vector2(-2, -2), r * 0.08, Color.WHITE)
	# reflexo do giro (fixo na tela)
	Art.arc(self, p, r * 0.54, -2.6, -1.4, 8, Color(1, 1, 1, 0.8), 3.0)
	Art.arc(self, p, r + 7.0, rot, rot + 1.1, 8, Color(1, 1, 1, 0.35), 2.0)
	Art.arc(self, p, r + 7.0, rot + PI, rot + PI + 1.1, 8, Color(1, 1, 1, 0.35), 2.0)


# --- laser

func _turret(h: Dictionary, side: float, P: Dictionary) -> void:
	var ex: float = h["x0"] if side < 0.0 else h["x1"]
	var y: float = h["y"]
	var inw := -side   # direção para dentro do palco
	Art.rrect(self, Rect2(ex - 20.0, y - 21.0, 40.0, 42.0), 10.0, P["metal1"], Hz.INK, 3.0)
	Art.rrect(self, Rect2(ex - 14.0, y - 17.0, 28.0, 8.0), 4.0, P["metal3"])
	Hz.tube(self, Rect2(ex + (10.0 if inw > 0.0 else -24.0), y - 9.0, 14.0, 18.0), P["metal1"], false)
	for q: float in [-12.0, 12.0]:
		Hz.bolt_head(self, Vector2(ex - inw * 10.0, y + q), 2.5)
	var on := _laser_state(h)
	var lc := Color("6a2430")
	if on == 2:
		lc = Color("ff2a45")
	elif on == 1:
		lc = Color("ffae2a").lerp(Color("ff3a2a"), _blink(20.0))
	if on > 0:
		Hz.glow(self, Vector2(ex + inw * 24.0, y), 20.0, Color(lc, 0.9))
	Hz.ocirc(self, Vector2(ex + inw * 24.0, y), 7.0, lc, 2.0)
	Art.circ(self, Vector2(ex + inw * 22.0, y - 2.0), 2.0, Color.WHITE)


func _laser_draw(h: Dictionary) -> void:
	var st := _laser_state(h)
	var a := Vector2(float(h["x0"]) + 28.0, float(h["y"]))
	var b := Vector2(float(h["x1"]) - 28.0, float(h["y"]))
	if st == 1:
		var al := 0.35 + 0.6 * _blink(18.0)
		var x := a.x + fposmod(t * 90.0, 28.0)
		while x < b.x - 12.0:
			Art.rrect(self, Rect2(x, a.y - 2.0, 14.0, 4.0), 2.0, Color(1, 0.35, 0.35, al))
			x += 28.0
		for e in [a, b]:
			Art.sparkle(self, e, 9.0 + 6.0 * _blink(14.0), Color(1, 0.8, 0.6, al), t * 5.0)
	elif st == 2:
		var w := 15.0 + 3.0 * sin(t * 55.0)
		Hz.beam(self, a, b, w, w, Color("ff1f4b"), Color("fff0f5"))
		var wavy := PackedVector2Array()
		var x2 := a.x
		while x2 < b.x:
			wavy.append(Vector2(x2, a.y + sin(x2 * 0.09 - t * 40.0) * 7.0))
			x2 += 18.0
		wavy.append(b)
		Art.polyline(self, wavy, Color(1, 0.7, 0.8, 0.8), 2.0)
		for e in [a, b]:
			Hz.glow(self, e, 28.0, Color(1, 0.5, 0.6, 0.9))
			Art.sparkle(self, e, 20.0, Color.WHITE, t * 8.0)


# --- vento

func _wind_draw(h: Dictionary) -> void:
	var w := _wind(h)
	var dir: float = w[0]
	if w[2]:
		var al := 0.45 + 0.55 * _blink(10.0)
		for q in 3:
			_chevron(Vector2(640.0 + (q - 1) * 56.0 * dir, 86.0), dir, Color(0.85, 0.95, 1.0, al * (0.5 + q * 0.25)))
		return
	if float(w[1]) <= 0.0:
		return
	var s: float = float(w[1]) / float(h["force"])
	for i in 16:
		var y := fposmod(i * 67.0, 500.0) + 50.0
		var x := fposmod(i * 211.0 + t * (850.0 + i * 25.0) * dir, 1600.0) - 160.0
		var ln := 90.0 + fposmod(i * 37.0, 70.0)
		var pts := PackedVector2Array()
		for q in 7:
			var k := q / 6.0
			pts.append(Vector2(x - dir * ln * (1.0 - k), y + sin(k * 3.6 + i) * 6.0))
		if i % 3 == 0:   # redemoinho na ponta
			var c := pts[6] + Vector2(0, -11.0)
			for q in 9:
				var a := PI / 2.0 - dir * q * 0.55
				pts.append(c + Vector2(cos(a), sin(a)) * (11.0 - q * 0.7))
		Art.polyline(self, pts, Color(1, 1, 1, 0.55 * s), 3.0)
	for i in 9:   # folhas arrastadas
		var lp := Vector2(fposmod(i * 163.0 + t * 700.0 * dir, 1500.0) - 110.0,
			120.0 + fposmod(i * 89.0, 380.0) + sin(t * 5.0 + i) * 22.0)
		var la := t * 9.0 + i
		var u := Vector2(cos(la), sin(la))
		var lc := Color("9ad06a") if i % 2 == 0 else Color("e8a04a")
		Art.poly(self, PackedVector2Array([lp + u * 8.0, lp + u.orthogonal() * 3.5, lp - u * 8.0, lp - u.orthogonal() * 3.5]),
			Color(lc, s))


# --- trem

func _track(y: float) -> void:
	var sx := 244.0
	while sx < 1030.0:
		Art.rrect(self, Rect2(sx, y - 7.0, 18.0, 8.0), 2.0, Color("7a5236"), Hz.INK, 1.5)
		sx += 30.0
	Art.fill_rect(self, Rect2(240.0, y - 10.0, 800.0, 5.0), Hz.INK)
	Art.fill_rect(self, Rect2(240.0, y - 9.0, 800.0, 3.0), Color("c8d0de"))


func _train_draw(h: Dictionary) -> void:
	var tr := _train(h)
	var dir: int = tr["dir"]
	var y: float = h["y"]
	var warn := int(tr["s"]) == 1
	for sx: float in [226.0, 1054.0]:   # semáforos
		Hz.tube(self, Rect2(sx - 4.0, y - 108.0, 8.0, 108.0), Color("6a7488"))
		Art.rrect(self, Rect2(sx - 14.0, y - 150.0, 28.0, 46.0), 9.0, Color("2a2436"), Hz.INK, 3.0)
		for q in 2:
			var lit := warn and (int(t * 6.0) % 2 == q)
			var lp := Vector2(sx, y - 138.0 + q * 21.0)
			if lit:
				Hz.glow(self, lp, 24.0, Color(1, 0.2, 0.2, 0.9))
			Art.circ(self, lp, 7.5, Color("ff3a3a") if lit else Color("5a1c22"))
			Art.circ(self, lp + Vector2(-2.5, -2.5), 2.0, Color(1, 1, 1, 0.8 if lit else 0.25))
	if warn:
		var al := 0.5 + 0.5 * _blink(10.0)
		var ex := 200.0 if dir > 0 else 1080.0
		_bang(Vector2(ex, y - 190.0), al)
		_chevron(Vector2(ex + dir * 52.0, y - 190.0), float(dir), Color(1, 0.35, 0.25, al))
		return
	if int(tr["s"]) != 2:
		return
	var r: Rect2 = tr["r"]
	var car := 150.0
	var n := int(r.size.x / car)
	for i in n:
		var cx := r.position.x + i * car
		var loco := (dir > 0 and i == n - 1) or (dir < 0 and i == 0)
		Art.fill_rect(self, Rect2(cx - 6.0, y - 30.0, 12.0, 6.0), Hz.INK)   # engate
		if loco:
			_loco(cx, y, r.size.y, dir)
		else:
			var col := Color("3d78b8") if i % 2 == 0 else Color("3f9a78")
			var body := Rect2(cx + 4.0, r.position.y + 10.0, car - 8.0, r.size.y - 26.0)
			Art.rrect(self, Rect2(body.position + Vector2(-2, -8), Vector2(body.size.x + 4.0, 16.0)), 7.0, col.darkened(0.3), Hz.INK, 3.0)
			Art.rrect(self, body, 7.0, col, Hz.INK, 3.0)
			Art.fill_rect(self, Rect2(body.position.x + 3.0, body.end.y - 14.0, body.size.x - 6.0, 7.0), Color("f4c33a"))
			for q in 3:
				var wr := Rect2(body.position.x + 12.0 + q * 43.0, body.position.y + 12.0, 31.0, 22.0)
				Art.rrect(self, wr, 5.0, Color("ffe9a0"), Hz.INK, 2.5)
				Art.poly(self, PackedVector2Array([wr.position + Vector2(5, 19), wr.position + Vector2(17, 3),
					wr.position + Vector2(23, 3), wr.position + Vector2(11, 19)]), Color(1, 1, 1, 0.55))
		for wx in [cx + 30.0, cx + car - 30.0]:
			_train_wheel(Vector2(wx, y - 13.0), r.position.x / 13.0)
	for i in 7:   # riscos de velocidade
		var tail := r.position.x if dir > 0 else r.end.x
		var sx2 := tail - dir * (20.0 + fposmod(i * 61.0, 90.0))
		Art.polyline(self, PackedVector2Array([Vector2(sx2, r.position.y + 6.0 + i * 11.0),
			Vector2(sx2 - dir * 70.0, r.position.y + 6.0 + i * 11.0)]), Color(1, 1, 1, 0.45), 3.0)


## Locomotiva (desenhada de frente para `dir`).
func _loco(cx: float, y: float, hh: float, dir: int) -> void:
	var top := y - hh
	var red := Color("d6483a")
	var cab_x := cx + 4.0 if dir > 0 else cx + 150.0 - 62.0
	var boil_x := cx + 60.0 if dir > 0 else cx + 150.0 - 138.0
	var cab := Rect2(cab_x, top, 58.0, hh - 16.0)
	var boiler := Rect2(boil_x, top + 24.0, 78.0, hh - 40.0)
	var mx := cx if dir > 0 else cx + 150.0
	Hz.opoly(self, PackedVector2Array([Vector2(mx + dir * 136.0, y - 34.0), Vector2(mx + dir * 166.0, y - 8.0),
		Vector2(mx + dir * 136.0, y - 8.0)]), Color("f4c33a"))
	var ch := mx + dir * 108.0
	Hz.opoly(self, PackedVector2Array([Vector2(ch - 9.0, top + 26.0), Vector2(ch + 9.0, top + 26.0), Vector2(ch + 15.0, top - 2.0),
		Vector2(ch - 15.0, top - 2.0)]), Color("3a3450"))
	for q in 5:
		var k := fposmod(t * 2.4 + q * 0.2, 1.0)
		Art.circ(self, Vector2(ch - dir * k * 120.0, top - 12.0 - k * 50.0), 10.0 + k * 20.0, Color(0.92, 0.92, 0.96, 0.75 * (1.0 - k)))
	Hz.tube(self, boiler, red, false)
	for q in 3:
		Art.fill_rect(self, Rect2(boiler.position.x + 14.0 + q * 24.0, boiler.position.y + 1.5, 5.0, boiler.size.y - 3.0), Color("f4c33a"))
	Art.rrect(self, cab, 9.0, red.darkened(0.12), Hz.INK, 3.0)
	Art.rrect(self, Rect2(cab.position + Vector2(-4, -7), Vector2(66, 13)), 6.0, Color("3a3450"), Hz.INK, 3.0)
	Art.rrect(self, Rect2(cab.position + Vector2(13, 13), Vector2(32, 24)), 6.0, Color("bfe6f8"), Hz.INK, 2.5)
	var lp := Vector2(mx + dir * 140.0, boiler.get_center().y)
	Hz.beam(self, lp, lp + Vector2(dir * 130.0, 0), 8.0, 36.0, Color(1, 0.9, 0.5), Color(1, 1, 0.9, 0.35))
	Hz.ocirc(self, lp, 10.0, Color("fff3a0"))


func _train_wheel(c: Vector2, spin: float) -> void:
	Hz.ocirc(self, c, 12.0, Color("4a4460"), 2.5)
	Art.circ(self, c, 7.5, Color("9aa4b8"))
	for q in 3:
		var a := spin + q * PI / 3.0
		var u := Vector2(cos(a), sin(a)) * 7.0
		Art.polyline(self, PackedVector2Array([c - u, c + u]), Color("4a4460"), 2.0)
	Art.circ(self, c, 2.5, Color.WHITE)


# --- prensa, esteira, choque

func _crusher_draw(h: Dictionary, P: Dictionary) -> void:
	var cr := _crusher(h)
	var bottom: float = cr[0]
	var ph: int = cr[1]
	var x: float = h["x"]
	var w: float = h["w"]
	var gy: float = h["y"]
	if ph == 1:
		var a := 0.3 + 0.5 * _blink(18.0)
		Hz.vgrad(self, Rect2(x - w / 2.0, bottom, w, gy - bottom), Color(1, 0.2, 0.15, 0.0), Color(1, 0.2, 0.15, a * 0.6))
		_bang(Vector2(x, gy - 50.0), 0.6 + 0.4 * _blink(10.0))
	var jit := Vector2(sin(t * 80.0) * 3.0, 0.0) if ph == 1 else Vector2.ZERO
	var r := _crusher_rect(h, bottom)
	r.position += jit
	Hz.tube(self, Rect2(x - 20.0 + jit.x, -20.0, 40.0, 50.0), P["metal2"])
	Hz.tube(self, Rect2(x - 12.0 + jit.x, 20.0, 24.0, maxf(r.position.y - 12.0, 4.0)), Color("c4cede"))
	var ry := 50.0
	while ry < r.position.y - 20.0:
		Art.rrect(self, Rect2(x - 16.0 + jit.x, ry, 32.0, 8.0), 3.0, P["metal1"], Hz.INK, 2.0)
		ry += 46.0
	Art.rrect(self, Rect2(x - 26.0 + jit.x, r.position.y - 12.0, 52.0, 18.0), 6.0, P["metal2"], Hz.INK, 3.0)
	Art.rrect(self, r, 10.0, P["metal1"], Hz.INK, 3.0, 8)
	Art.rrect(self, Rect2(r.position + Vector2(7, 6), Vector2(r.size.x - 14.0, 12.0)), 5.0, P["metal3"])
	Art.rrect(self, Rect2(r.position + Vector2(12, 26), Vector2(r.size.x - 24.0, 28.0)), 6.0, Color(0, 0, 0, 0.18))
	var eye := Color("ff4a3a") if ph >= 1 and ph <= 3 else Color("7affc0")
	var ec := Vector2(r.get_center().x, r.position.y + 40.0)
	Hz.glow(self, ec, 18.0, Color(eye, 0.8))
	Hz.ocirc(self, ec, 7.0, eye, 2.0)
	Hz.stripes(self, Rect2(r.position.x + 3.0, r.end.y - 26.0, r.size.x - 6.0, 16.0))
	var nt := int(w / 19.0)
	for q in nt:
		var tx := r.position.x + (q + 0.5) * r.size.x / nt
		Hz.spike(self, Vector2(tx, r.end.y - 9.0), Vector2(tx, r.end.y + 2.0), 8.0)
	for q in 2:
		Hz.bolt_head(self, Vector2(r.position.x + 12.0 + q * (w - 24.0), r.position.y + 34.0))
		Hz.bolt_head(self, Vector2(r.position.x + 12.0 + q * (w - 24.0), r.position.y + 50.0))


func _conveyor_draw(h: Dictionary) -> void:
	var y: float = h["y"]
	var x0: float = h["x0"]
	var x1: float = h["x1"]
	var v: float = h["v"]
	var span := x1 - x0
	Art.rrect(self, Rect2(x0 - 4.0, y - 7.0, span + 8.0, 20.0), 10.0, Color("2c2a3a"), Hz.INK, 3.0)
	var x := x0 + fposmod(t * v, 22.0)
	while x < x1 - 8.0:
		Art.fill_rect(self, Rect2(x, y - 5.0, 8.0, 5.0), Color("5c5a70"))
		x += 22.0
	for e in [x0 + 8.0, x0 + span / 3.0, x0 + span * 2.0 / 3.0, x1 - 8.0]:
		var c := Vector2(e, y + 4.0)
		Hz.ocirc(self, c, 7.0, Color("9aa4b8"), 2.0)
		var a := t * v / 8.0
		var u := Vector2(cos(a), sin(a)) * 5.0
		Art.polyline(self, PackedVector2Array([c - u, c + u]), Hz.INK, 2.0)
		Art.polyline(self, PackedVector2Array([c - u.orthogonal(), c + u.orthogonal()]), Hz.INK, 2.0)
	var d := signf(v)
	for q in int(span / 56.0):
		var cx := x0 + 8.0 + fposmod(q * 56.0 + t * v, span - 16.0)
		var pts := PackedVector2Array([Vector2(cx - d * 6.0, y - 16.0), Vector2(cx + d * 3.0, y - 11.0), Vector2(cx - d * 6.0, y - 6.0)])
		Art.polyline(self, pts, Hz.INK, 6.0)
		Art.polyline(self, pts, YELLOW, 3.0)


func _electric_draw(h: Dictionary) -> void:
	var y: float = h["y"]
	var segs: Array = h["segs"]
	var c := _cyc(h)
	var wn: float = h["warn"]
	var on: float = h["on"]
	var cur: Array = h.get("cur", [])
	for i in segs.size():
		var sg: Array = segs[i]
		var x0: float = sg[0]
		var x1: float = sg[1]
		var act := cur.has(i)
		var live := act and c >= wn and c < wn + on
		var warn := act and c < wn
		var al := 0.3 + 0.7 * _blink(16.0)
		Art.rrect(self, Rect2(x0 + 4.0, y - 5.0, x1 - x0 - 8.0, 9.0), 4.0, Color("24506e"), Hz.INK, 2.0)
		var gx := x0 + 14.0
		while gx < x1 - 14.0:
			Art.fill_rect(self, Rect2(gx, y - 2.0, 8.0, 3.0), Color(1, 0.9, 0.3, al) if warn else Color("4fd0ff"))
			gx += 17.0
		if live:
			Hz.vgrad(self, Rect2(x0, y - 76.0, x1 - x0, 76.0), Color(0.3, 0.8, 1, 0.0), Color(0.3, 0.8, 1, 0.45))
			var seedv := floorf(t * 18.0)
			Hz.lightning(self, Vector2(x0 + 6.0, y - 48.0), Vector2(x1 - 6.0, y - 48.0), seedv + i, 3.0, Color("6fe0ff"), 20.0, false)
			var x := x0 + 28.0
			while x < x1 - 20.0:
				Hz.lightning(self, Vector2(x, y - 3.0), Vector2(x + sin(seedv + x) * 22.0, y - 62.0), seedv * 1.7 + x, 2.2,
					Color("6fe0ff"), 11.0, false)
				x += 46.0
		elif warn:
			for q in 5:
				var sx := x0 + fposmod(q * 43.0 + t * 190.0, x1 - x0)
				Art.sparkle(self, Vector2(sx, y - 8.0 - 8.0 * _blink(23.0 + q)), 8.0 * al, Color(1, 1, 0.55, al), t * 6.0)
			_bang(Vector2((x0 + x1) / 2.0, y - 76.0), al)
		for ex in [x0 + 6.0, x1 - 6.0]:   # bobinas
			Hz.tube(self, Rect2(ex - 4.0, y - 46.0, 8.0, 42.0), Color("8d99ad"))
			for q in 3:
				Art.rrect(self, Rect2(ex - 9.0, y - 38.0 + q * 11.0, 18.0, 7.0), 3.0, Color("d98a4a"), Hz.INK, 2.0)
			var tip := Vector2(ex, y - 50.0)
			if live:
				Hz.glow(self, tip, 22.0, Color(0.5, 0.9, 1.0, 0.9))
			elif warn:
				Hz.glow(self, tip, 22.0, Color(1, 0.9, 0.3, al))
			Hz.ball(self, tip, 7.0, Color("bff4ff") if live else Color("7ab8d8"), 2.0)


# --- pêndulo, eixo, gêiser

func _chain(a: Vector2, b: Vector2) -> void:
	var d := (b - a).normalized()
	var s := d.orthogonal()
	var n := int(a.distance_to(b) / 15.0)
	for i in n:
		var c := a + d * (i * 15.0 + 8.0)
		var wide := 7.0 if i % 2 == 0 else 2.5
		var ring := PackedVector2Array([c - d * 10.0, c - d * 6.0 + s * wide, c + d * 6.0 + s * wide, c + d * 10.0,
			c + d * 6.0 - s * wide, c - d * 6.0 - s * wide, c - d * 10.0])
		Art.polyline(self, ring, Hz.INK, 6.0)
		Art.polyline(self, ring, Color("b8c2d2") if i % 2 == 0 else Color("8d99ad"), 3.0)


func _pendulum_draw(h: Dictionary) -> void:
	var pe := _pendulum(h)
	var pv: Vector2 = h["pivot"]
	var bp: Vector2 = pe[0]
	var r: float = h["r"]
	var spin := (bp - pv).angle()
	for k in 2:   # rastro do balanço
		var back := pv + (bp - pv).rotated(float(int(pe[1])) * 0.07 * (k + 1))
		Art.circ(self, back, r * (0.95 - k * 0.2), Color(0.8, 0.85, 1.0, 0.14 - k * 0.05))
	_chain(pv, bp)
	Hz.ocirc(self, pv, 11.0, YELLOW)
	Hz.bolt_head(self, pv, 4.0)
	for k in 10:
		var a := k * TAU / 10.0 + spin
		var d := Vector2(cos(a), sin(a))
		Hz.spike(self, bp + d * r * 0.8, bp + d * (r + 14.0), 8.0)
	Hz.ball(self, bp, r, Color("66607a"))
	Art.arc(self, bp, r * 0.72, spin + 0.3, spin + 2.8, 12, Color("3a3450"), 4.0)
	for k in 4:
		var a := spin + 0.5 + k * 0.65
		Art.circ(self, bp + Vector2(cos(a), sin(a)) * r * 0.72, 2.0, Color("c8d0de"))


func _hub_draw(h: Dictionary) -> void:
	var p: Vector2 = h["pos"]
	var r: float = h["r"]
	Hz.glow(self, p, r + 36.0, Color(1, 0.35, 0.25, 0.4))
	for k in 6:
		var a := t * 3.0 + k * TAU / 6.0
		var d := Vector2(cos(a), sin(a))
		var s := d.orthogonal()
		Hz.opoly(self, PackedVector2Array([p + d * r * 0.7 - s * 9.0, p + d * (r + 8.0) - s * 8.0, p + d * (r + 24.0) + s * 7.0,
			p + d * (r + 4.0) + s * 5.0, p + d * r * 0.7 + s * 8.0]), Color("dbe4ef"), 2.5)
		Art.polyline(self, PackedVector2Array([p + d * (r - 2.0) - s * 5.0, p + d * (r + 20.0) + s * 5.0]), Color(1, 1, 1, 0.85), 1.5)
	Hz.ball(self, p, r, Color("66607a"))
	for k in 6:
		var a := -t * 1.5 + k * TAU / 6.0
		Art.circ(self, p + Vector2(cos(a), sin(a)) * r * 0.7, 2.5, Color("c8d0de"))
	Hz.glow(self, p, r * 0.8, Color(1, 0.4, 0.2, 0.6 + 0.4 * _blink(6.0)))
	Hz.ball(self, p, r * 0.42, Color("e8453a"), 2.5)


## Estrutura da roda gigante (atrás das plataformas).
func _wheel(h: Dictionary) -> void:
	var c: Vector2 = h["pos"]
	var r: float = h["orbit"]
	for sd: float in [-90.0, 90.0]:
		var leg := PackedVector2Array([c, Vector2(c.x + sd, 520.0)])
		Art.polyline(self, leg, Hz.INK, 8.0)
		Art.polyline(self, leg, Color("8d99ad"), 4.0)
	for q in 8:
		var a := q * TAU / 8.0 + t * 0.5
		Art.polyline(self, PackedVector2Array([c, c + Vector2(cos(a), sin(a)) * r]), Color(0.75, 0.8, 0.95, 0.4), 4.0)
	Art.arc(self, c, r, 0.0, TAU, 56, Color(0.11, 0.08, 0.19, 0.8), 8.0)
	Art.arc(self, c, r, 0.0, TAU, 56, Color("d6483a"), 4.0)
	for q in 24:
		var a := q * TAU / 24.0 + t * 0.5
		var on := (q + int(t * 5.0)) % 3 == 0
		var p := c + Vector2(cos(a), sin(a)) * r
		if on:
			Hz.glow(self, p, 11.0, Color(1, 0.9, 0.4, 0.9))
		Art.circ(self, p, 3.2, Color("fff3a0") if on else Color("a8803a"))


func _geyser_draw(h: Dictionary, P: Dictionary) -> void:
	var x: float = h["x"]
	var y: float = h["y"]
	var w: float = h["w"]
	var c := _cyc(h)
	var wn: float = h["warn"]
	var r := _geyser_rect(h)
	Art.ellipse(self, Vector2(x, y - 7.0), w * 0.42, 7.0, Hz.INK)
	if c < wn:
		var a := c / wn
		Art.ellipse(self, Vector2(x, y - 7.0), w * 0.34, 5.0, Color(0.4, 0.8, 1.0, 0.4 + 0.5 * a))
		for i in 8:
			var k := fposmod(t * (1.4 + i * 0.13) + i * 0.31, 1.0)
			var bp := Vector2(x + sin(t * 5.0 + i * 2.0) * w * 0.32, y - 10.0 - k * (20.0 + 60.0 * a))
			Art.circ(self, bp, 3.0 + 4.0 * a * (1.0 - k), Color(0.85, 0.97, 1.0, 0.85 * (1.0 - k)))
		_bang(Vector2(x, y - 104.0), 0.4 + 0.6 * _blink(12.0))
	if r.size.y > 1.0:
		var top := r.position.y
		var left := PackedVector2Array()
		var right := PackedVector2Array()
		var n := maxi(int(r.size.y / 30.0), 1)
		for i in n + 1:
			var k := float(i) / n
			var yy := lerpf(y - 6.0, top, k)
			var hw := w * (0.38 + 0.12 * k) + sin(yy * 0.07 + t * 22.0) * 4.0
			left.append(Vector2(x - hw, yy))
			right.append(Vector2(x + hw, yy))
		var edge := Color(0.2, 0.55, 0.95, 0.88)
		var mid := Color(0.86, 0.97, 1.0, 0.96)
		for i in n:
			var m0 := Vector2(x, left[i].y)
			var m1 := Vector2(x, left[i + 1].y)
			Art.grad_quad(self, PackedVector2Array([left[i], m0, m1, left[i + 1]]), PackedColorArray([edge, mid, mid, edge]))
			Art.grad_quad(self, PackedVector2Array([m0, right[i], right[i + 1], m1]), PackedColorArray([mid, edge, edge, mid]))
		Art.polyline(self, left, Hz.INK, 3.0)
		Art.polyline(self, right, Hz.INK, 3.0)
		for i in 9:
			var yy := y - fposmod(i * 61.0 + t * 620.0, maxf(r.size.y, 30.0))
			var xx := x + sin(i * 2.4) * w * 0.28
			Art.polyline(self, PackedVector2Array([Vector2(xx, yy), Vector2(xx, minf(yy + 26.0, y))]), Color(1, 1, 1, 0.9), 3.0)
		for i in 7:
			var a2 := i * TAU / 7.0 + t * 3.0
			Hz.ocirc(self, Vector2(x + cos(a2) * w * 0.55, top + sin(a2) * 9.0), 12.0 + 4.0 * sin(t * 9.0 + i), Color("e8f8ff"), 2.0)
		for i in 10:
			var k := fposmod(t * 1.9 + i * 0.1, 1.0)
			var side := -1.0 if i % 2 == 0 else 1.0
			Art.circ(self, Vector2(x + side * (w * 0.4 + k * 54.0), top - sin(k * PI) * 40.0 + k * 50.0), 4.0 * (1.0 - k * 0.5),
				Color(0.8, 0.95, 1.0, 1.0 - k))
	# boca de pedra
	for sd: float in [-1.0, 1.0]:
		Hz.opoly(self, PackedVector2Array([Vector2(x + sd * w * 0.86, y), Vector2(x + sd * w * 0.62, y - 12.0),
			Vector2(x + sd * w * 0.4, y - 9.0), Vector2(x + sd * w * 0.34, y - 2.0), Vector2(x + sd * w * 0.4, y)]),
			P["rock3"] if sd < 0.0 else P["rock2"], 2.5)


# --- canhão

func _tower(cp: Vector2, P: Dictionary) -> void:
	var body := Rect2(cp.x - 38.0, cp.y + 22.0, 76.0, 740.0 - cp.y)
	Art.rrect(self, body, 4.0, P["rock2"], Hz.INK, 3.0)
	Art.fill_rect(self, Rect2(body.position.x + 52.0, body.position.y + 3.0, 21.0, body.size.y), Color(0, 0, 0, 0.22))
	var row := 0
	var y := body.position.y + 22.0
	while y < 730.0:
		Art.fill_rect(self, Rect2(body.position.x + 3.0, y, 70.0, 2.5), P["rock1"])
		for q in 2:
			Art.fill_rect(self, Rect2(body.position.x + (20.0 if row % 2 == 0 else 38.0) + q * 30.0, y - 20.0, 2.5, 20.0), P["rock1"])
		y += 22.0
		row += 1
	Art.rrect(self, Rect2(cp.x - 46.0, cp.y + 17.0, 92.0, 14.0), 3.0, P["rock3"], Hz.INK, 3.0)
	for q in 4:
		Art.rrect(self, Rect2(cp.x - 46.0 + q * 25.4, cp.y + 31.0, 15.0, 10.0), 2.0, P["rock3"], Hz.INK, 2.0)


func _cannon_draw(h: Dictionary) -> void:
	var cp: Vector2 = h["pos"]
	var dir: int = h["dir"]
	var c := _cyc(h)
	var per: float = h["period"]
	var fl: float = h.get("flash", 0.0)
	var b := cp + Vector2(-dir * fl * 40.0, 0.0)   # recuo
	var back := b.x - dir * 28.0
	var front := b.x + dir * 54.0
	var barrel := PackedVector2Array([Vector2(back, b.y - 18.0), Vector2(front, b.y - 13.0), Vector2(front, b.y + 13.0),
		Vector2(back, b.y + 18.0)])
	Hz.ocirc(self, Vector2(back, b.y), 17.0, Color("3a3450"))
	Art.poly(self, barrel, Color("4c4666"))
	Art.poly(self, PackedVector2Array([Vector2(back, b.y - 13.0), Vector2(front, b.y - 9.0), Vector2(front, b.y - 4.0),
		Vector2(back, b.y - 6.0)]), Color("8a86a8"))
	barrel.append(barrel[0])
	Art.polyline(self, barrel, Hz.INK, 3.0)
	Hz.ocirc(self, Vector2(back - dir * 18.0, b.y), 5.0, Color("d9a84a"), 2.0)
	for q: float in [4.0, 30.0]:
		Hz.tube(self, Rect2(b.x + dir * q - 4.0, b.y - 18.0, 8.0, 36.0), Color("d9a84a"))
	Hz.tube(self, Rect2(front - 6.0, b.y - 18.0, 12.0, 36.0), Color("565072"))
	var wc := cp + Vector2(-dir * 8.0, 14.0)
	Hz.ocirc(self, wc, 16.0, Color("8a5a36"))
	Art.circ(self, wc, 11.0, Color("5a3a24"))
	for q in 3:
		var a := q * PI / 3.0 + fl * 8.0
		var u := Vector2(cos(a), sin(a)) * 13.0
		Art.polyline(self, PackedVector2Array([wc - u, wc + u]), Color("c08a56"), 3.0)
	Hz.bolt_head(self, wc, 4.0)
	var muzzle := cp + Vector2(dir * 60.0, 0.0)
	if c > per - 0.8:   # pavio aceso
		var a := (c - (per - 0.8)) / 0.8
		Hz.glow(self, muzzle, 14.0 + 18.0 * a, Color(1, 0.6, 0.2, 0.5 + 0.5 * a * _blink(20.0)))
		Art.sparkle(self, Vector2(back, b.y - 24.0), 8.0 + 5.0 * _blink(30.0), Color("ffe36a"), t * 9.0)
	if fl > 0.0:
		var k := fl / 0.25
		Hz.flame(self, muzzle, Vector2(dir, 0), 22.0 * k, 74.0 * k, t)
		Art.sparkle(self, muzzle + Vector2(dir * 8.0, 0.0), 40.0 * k, Color(1, 0.95, 0.6), 0.4)
		for q in 5:
			Art.circ(self, muzzle + Vector2(dir * (10.0 + q * 9.0), -14.0 + sin(q * 2.2) * 18.0 - (1.0 - k) * 20.0),
				8.0 + (1.0 - k) * 12.0, Color(0.8, 0.78, 0.82, 0.7 * k))


# --- buraco negro

func _vortex(h: Dictionary) -> void:
	var pos: Vector2 = h["pos"]
	var c := _cyc(h)
	var wn: float = h["warn"]
	var on: float = h["on"]
	var k := 0.0
	if c < wn:
		k = c / wn * 0.35
	elif c < wn + on:
		k = minf(1.0, 0.35 + (c - wn) / 0.4)
		k *= minf(1.0, (wn + on - c) / 0.5)
	if k <= 0.01:
		return
	var core: float = h["core"]
	Hz.glow(self, pos, (core + 190.0) * k, Color(0.5, 0.2, 0.9, 0.5))
	var cols := [Color("ff7ad8"), Color("b26aff"), Color("6a8aff"), Color("ffb45e")]
	for arm in 8:
		var col: Color = cols[arm % 4]
		var base := arm * TAU / 8.0 - t * 2.6
		var p0 := pos
		var p1 := pos
		for q in 17:
			var f := q / 16.0
			var rr := (core * 0.9 + f * 170.0) * k
			var a := base + f * 3.2
			var half := (1.0 - f) * 0.2 + 0.02
			var q0 := pos + Vector2(cos(a - half), sin(a - half)) * rr
			var q1 := pos + Vector2(cos(a + half), sin(a + half)) * rr
			if q > 0:
				var al0 := (1.0 - (q - 1) / 16.0) * 0.75
				var al1 := (1.0 - f) * 0.75
				Art.grad_quad(self, PackedVector2Array([p0, p1, q1, q0]),
					PackedColorArray([Color(col, al0), Color(col, al0), Color(col, al1), Color(col, al1)]))
			p0 = q0
			p1 = q1
	if c >= wn:
		for i in 30:
			var rr2 := fposmod(-t * 170.0 + i * 37.0, 320.0) * k + core
			var a2 := i * 2.4 + t * (2.0 + 300.0 / rr2)
			var u := Vector2(cos(a2), sin(a2))
			Art.polyline(self, PackedVector2Array([pos + u * rr2, pos + u.rotated(-0.16) * (rr2 + 8.0)]), Color(1, 0.9, 1.0, 0.85), 2.0)
	Art.circ(self, pos, core * k + 12.0, Color(1, 0.6, 0.9, 0.5))
	Art.circ(self, pos, core * k + 6.0, Color("fff0ff"))
	Art.circ(self, pos, core * k + 2.0, Color("b26aff"))
	Art.circ(self, pos, core * k, Color("08020f"))
	Art.arc(self, pos, core * k * 0.7, t * 5.0, t * 5.0 + 2.2, 12, Color(0.6, 0.3, 0.9, 0.6), 3.0)
	if c < wn:
		_bang(pos + Vector2(0, 80), 0.5 + 0.5 * _blink(10.0))


# --- teto de caverna, farol

func _cave_ceiling(P: Dictionary) -> void:
	for layer in 2:
		var pts := PackedVector2Array()
		var col: Color = (P["rock2"] as Color).darkened(0.35) if layer == 0 else P["rock1"]
		var base := 30.0 if layer == 0 else 14.0
		var x := -20.0
		var i := 0
		while x <= 1300.0:
			var deep := base + 4.0 * sin(i * 1.7)
			if i % 2 == 1:
				deep = base + 22.0 + 16.0 * absf(sin(i * 2.3 + layer))
			pts.append(Vector2(x + layer * 11.0, deep))
			x += 24.0
			i += 1
		for q in pts.size() - 1:
			Art.grad_quad(self, PackedVector2Array([Vector2(pts[q].x, -20.0), Vector2(pts[q + 1].x, -20.0), pts[q + 1], pts[q]]),
				PackedColorArray([col.darkened(0.3), col.darkened(0.3), col, col]))
		Art.polyline(self, pts, Hz.INK, 3.0)
	for q in 7:   # gotas
		var k := fposmod(t * 0.4 + q * 0.31, 1.0)
		Art.circ(self, Vector2(90.0 + q * 183.0, 34.0 + k * k * 260.0), 3.0, Color(0.7, 0.9, 1.0, 0.8 * (1.0 - k)))


func _lighthouse(tp: Vector2) -> void:
	var base := 520.0
	var top := tp.y + 14.0
	for i in 4:
		var y0 := lerpf(base, top, i / 4.0)
		var y1 := lerpf(base, top, (i + 1) / 4.0)
		var w0 := lerpf(30.0, 15.0, i / 4.0)
		var w1 := lerpf(30.0, 15.0, (i + 1) / 4.0)
		var col := Color("f2ede4") if i % 2 == 0 else Color("d6483a")
		Art.poly(self, PackedVector2Array([Vector2(tp.x - w0, y0), Vector2(tp.x + w0, y0), Vector2(tp.x + w1, y1),
			Vector2(tp.x - w1, y1)]), col)
		Art.poly(self, PackedVector2Array([Vector2(tp.x + w0 * 0.35, y0), Vector2(tp.x + w0, y0), Vector2(tp.x + w1, y1),
			Vector2(tp.x + w1 * 0.35, y1)]), col.darkened(0.25))
	Art.polyline(self, PackedVector2Array([Vector2(tp.x - 15.0, top), Vector2(tp.x - 30.0, base), Vector2(tp.x + 30.0, base),
		Vector2(tp.x + 15.0, top)]), Hz.INK, 3.0)
	Art.rrect(self, Rect2(tp.x - 8.0, base - 24.0, 16.0, 24.0), 7.0, Color("5a3a24"), Hz.INK, 2.0)
	Art.rrect(self, Rect2(tp.x - 24.0, top - 4.0, 48.0, 9.0), 3.0, Color("3a3450"), Hz.INK, 2.0)
	Hz.opoly(self, PackedVector2Array([Vector2(tp.x - 22.0, tp.y - 18.0), Vector2(tp.x, tp.y - 36.0),
		Vector2(tp.x + 22.0, tp.y - 18.0)]), Color("d6483a"))


func _sweeper_draw(h: Dictionary) -> void:
	var sa := t * float(h["speed"]) + float(h["ph"])
	var sdir := Vector2(cos(sa), sin(sa))
	var p: Vector2 = h["pos"]
	var tip := p + sdir * float(h["len"])
	Hz.beam(self, p, tip, 20.0, 38.0, Color("ffcf3a"), Color("fffbe0"))
	for q in 6:
		var k := fposmod(t * 1.8 + q / 6.0, 1.0)
		Art.sparkle(self, p.lerp(tip, k) + sdir.orthogonal() * sin(q * 7.0 + t * 9.0) * 14.0, 6.0, Color(1, 1, 0.85, 1.0 - k), t * 3.0)
	Hz.glow(self, p, 40.0, Color(1, 0.9, 0.4, 0.8))
	Hz.ocirc(self, p, 16.0, Color("fff3a0"))
	Art.circ(self, p, 8.0, Color.WHITE)


# --- teia, aranha

func _web_draw(h: Dictionary) -> void:
	var x0: float = h["x0"]
	var x1: float = h["x1"]
	var y0: float = h["y0"]
	var y1: float = h["y1"]
	var c := Vector2((x0 + x1) / 2.0, (y0 + y1) / 2.0 + 4.0)
	var hw := (x1 - x0) / 2.0
	var hh := (y1 - y0) / 2.0
	var ends: Array = []
	for a in [-PI, -2.45, -1.85, -1.25, -0.65, 0.0, 0.65, 1.3, 1.9, 2.5]:
		ends.append(Vector2(clampf(cos(a) * hw * 1.45, -hw, hw), clampf(sin(a) * hh * 1.45, -hh - 6.0, hh)))
	Hz.glow(self, c, hw * 0.9, Color(0.8, 0.85, 1.0, 0.18))
	for e in ends:
		Art.polyline(self, PackedVector2Array([c, c + e]), Color(0.93, 0.95, 1.0, 0.85), 2.0)
	for ring: float in [0.22, 0.42, 0.64, 0.88]:
		for i in ends.size():
			var a: Vector2 = c + (ends[i] as Vector2) * ring
			var b: Vector2 = c + (ends[(i + 1) % ends.size()] as Vector2) * ring
			var m := a.lerp(b, 0.5).lerp(c, 0.14)   # fio que cede
			Art.polyline(self, PackedVector2Array([a, a.lerp(m, 0.6), m, b.lerp(m, 0.6), b]), Color(0.93, 0.95, 1.0, 0.7), 1.5)
	for i in 6:   # orvalho
		var p: Vector2 = c + (ends[(i * 3) % ends.size()] as Vector2) * (0.42 if i % 2 == 0 else 0.88)
		Art.circ(self, p, 2.6, Color(0.75, 0.92, 1.0, 0.9))
		Art.sparkle(self, p, 6.0 * maxf(sin(t * 2.0 + i * 1.7), 0.0), Color.WHITE)


func _spider_draw(h: Dictionary) -> void:
	var sp := _spider_pos(h)
	var r: float = h["r"]
	Art.polyline(self, PackedVector2Array([Vector2(sp.x, -20.0), Vector2(sp.x + sin(t * 2.0 + sp.x) * 3.0, sp.y * 0.5),
		sp + Vector2(0, -r)]), Color(0.93, 0.95, 1.0, 0.8), 2.0)
	var body := Color("4a2a66")
	for k in 4:
		for sd: float in [-1.0, 1.0]:
			var wig := sin(t * 9.0 + k * 1.7 + sd) * 3.0
			var root := sp + Vector2(sd * r * 0.5, -r * 0.35 + k * 4.0)
			var knee := sp + Vector2(sd * r * (1.35 + 0.1 * k), -r * 1.25 + k * 11.0 + wig)
			var foot := sp + Vector2(sd * r * (1.9 - 0.12 * k), -r * 0.35 + k * 13.0 + wig * 0.5)
			var leg := PackedVector2Array([root, knee, foot])
			Art.polyline(self, leg, Hz.INK, 7.0)
			Art.polyline(self, leg, body, 3.5)
			Art.circ(self, knee, 3.5, body.lightened(0.15))
	Hz.ball(self, sp + Vector2(0.0, -r * 0.2), r, body)
	var m := sp + Vector2(0, -r * 0.45)
	Art.poly(self, PackedVector2Array([m + Vector2(-6, -7), m + Vector2(6, -7), m]), Color("e8384a"))
	Art.poly(self, PackedVector2Array([m + Vector2(-6, 7), m + Vector2(6, 7), m]), Color("e8384a"))
	var head := sp + Vector2(0.0, r * 0.72)
	Hz.ball(self, head, r * 0.6, body.lightened(0.08), 2.5)
	for sd: float in [-1.0, 1.0]:
		Hz.ocirc(self, head + Vector2(sd * 4.8, -1.0), 3.6, Color("ff3a4a"), 1.5)
		Art.circ(self, head + Vector2(sd * 4.8 - 1.0, -2.2), 1.3, Color.WHITE)
		Art.circ(self, head + Vector2(sd * 9.0, -6.0), 1.8, Color("ff8a8a"))
		Hz.opoly(self, PackedVector2Array([head + Vector2(sd * 2.0, r * 0.4), head + Vector2(sd * 7.0, r * 0.42),
			head + Vector2(sd * 2.5, r * 0.82)]), Color("f6f2e8"), 1.5)


# --- paredes, portal, mola

func _walls_draw(h: Dictionary, P: Dictionary) -> void:
	var wd := _wall_depth(h)
	var dep: float = wd[0]
	if int(wd[1]) == 1:
		dep = 6.0 + 4.0 * sin(t * 60.0)
	var lin := float(h["lx"]) + dep
	var rin := float(h["rx"]) - dep
	for side: float in [1.0, -1.0]:
		var edge: float = lin if side > 0.0 else rin
		var outer: float = -60.0 if side > 0.0 else 1340.0
		Art.rrect(self, Rect2(minf(edge, outer), 40.0, absf(edge - outer), 720.0), 0.0, P["metal1"], Hz.INK, 3.0)
		var shade := Color(0, 0, 0, 0.0)
		var lite := Color(1, 1, 1, 0.22)
		Hz.hgrad(self, Rect2(minf(edge, edge - side * 60.0), 44.0, 60.0, 716.0),
			shade if side > 0.0 else lite, lite if side > 0.0 else shade)
		var y := 52.0
		while y < 730.0:
			var px := edge - side * 150.0
			var plate := Rect2(minf(px, px + side * 90.0), y, 90.0, 92.0)
			Art.rrect(self, plate, 6.0, Color(0, 0, 0, 0.12), Color(0.11, 0.08, 0.19, 0.55), 2.0)
			for bx: float in [10.0, 80.0]:
				Hz.bolt_head(self, plate.position + Vector2(bx, 10.0), 2.5)
				Hz.bolt_head(self, plate.position + Vector2(bx, 82.0), 2.5)
			y += 104.0
		var sy := 62.0
		while sy < 730.0:
			Hz.spike(self, Vector2(edge, sy + 17.0), Vector2(edge + side * 28.0, sy + 17.0), 16.0)
			sy += 36.0
		Art.rrect(self, Rect2(minf(edge, edge - side * 12.0), 40.0, 12.0, 720.0), 0.0, P["metal2"], Hz.INK, 2.0)
		Hz.stripes(self, Rect2(minf(edge - side * 40.0, edge - side * 12.0), 40.0, 28.0, 16.0))
	if int(wd[1]) == 1:
		_bang(Vector2(lin + 76.0, 300.0), 0.5 + 0.5 * _blink(12.0))
		_bang(Vector2(rin - 76.0, 300.0), 0.5 + 0.5 * _blink(12.0))


func _portal_draw(p: Vector2, col: Color, r: float, spin: float) -> void:
	var rx := 25.0
	var ry := r + 4.0
	for q in 3:
		Art.ellipse(self, p, rx + 20.0 - q * 6.0, ry + 20.0 - q * 6.0, Color(col, 0.13))
	Art.ellipse(self, p, rx + 6.0, ry + 6.0, Hz.INK)
	Art.ellipse(self, p, rx + 3.0, ry + 3.0, col.lightened(0.35))
	Art.ellipse(self, p, rx - 2.0, ry - 3.0, col)
	Art.ellipse(self, p, rx - 7.0, ry - 10.0, col.darkened(0.6))
	for arm in 3:
		var pts := PackedVector2Array()
		for q in 12:
			var f := q / 11.0
			var a := arm * TAU / 3.0 + t * 5.0 * spin + f * 3.4 * spin
			pts.append(p + Vector2(cos(a) * (rx - 5.0), sin(a) * (ry - 7.0)) * (1.0 - f * 0.9))
		Art.polyline(self, pts, Color(col.lightened(0.55), 0.9), 3.0)
	Art.ellipse(self, p, 6.0, 12.0, Color(1, 1, 1, 0.9))
	for i in 9:
		var k := fposmod(t * 0.9 + i / 9.0, 1.0)
		var a := i * 2.4 + t * 2.0 * spin
		Art.sparkle(self, p + Vector2(cos(a) * (rx + 24.0), sin(a) * (ry + 22.0)) * (1.0 - k * 0.55), 5.0 * sin(k * PI),
			col.lightened(0.6), a)


func _spring_draw(h: Dictionary) -> void:
	var x: float = h["x"]
	var y: float = h["y"]
	var w: float = h["w"]
	var an: float = float(h.get("anim", 0.0)) / 0.3
	var coil := 22.0 * (1.0 - 0.6 * an) + sin(an * 22.0) * 5.0 * an
	Art.rrect(self, Rect2(x - w / 2.0 - 2.0, y - 8.0, w + 4.0, 10.0), 3.0, Color("6a7488"), Hz.INK, 2.0)
	for q in 4:
		var yy := y - 8.0 - coil * (q + 0.5) / 4.0
		var ring := PackedVector2Array()
		for i in 17:
			var a := i * TAU / 16.0
			ring.append(Vector2(x + cos(a) * w * 0.32, yy + sin(a) * 4.5 + cos(a) * 1.5))
		Art.polyline(self, ring, Hz.INK, 7.0)
		Art.polyline(self, ring, Color("e4ebf5"), 3.5)
	var cap := Rect2(x - w / 2.0 - 5.0, y - 18.0 - coil, w + 10.0, 12.0)
	Art.rrect(self, cap, 6.0, Color("e8453a"), Hz.INK, 3.0)
	Art.rrect(self, Rect2(cap.position + Vector2(6, 3), Vector2(cap.size.x - 12.0, 3.0)), 1.5, Color(1, 0.75, 0.7, 0.95))
	var up := Vector2(x, cap.position.y - 12.0 - 4.0 * _blink(6.0))
	var chev := PackedVector2Array([up + Vector2(-10, 7), up, up + Vector2(10, 7)])
	Art.polyline(self, chev, Hz.INK, 7.0)
	Art.polyline(self, chev, YELLOW, 3.5)


# --- líquidos: água, ácido, lava

func _tide_draw(h: Dictionary) -> void:
	var lv := _tide(h)
	Hz.liquid(self, -20.0, 1300.0, lv, t, Color(0.35, 0.82, 0.98, 0.55), Color(0.05, 0.18, 0.5, 0.88),
		Color(0.93, 0.99, 1.0, 0.95), Color(0.7, 0.93, 1.0, 0.8))
	for i in 7:   # raios de luz na água
		var rx := fposmod(i * 197.0 + sin(t * 0.5 + i) * 40.0, 1280.0)
		Art.grad_quad(self, PackedVector2Array([Vector2(rx, lv + 8.0), Vector2(rx + 24.0, lv + 8.0), Vector2(rx - 26.0, lv + 190.0),
			Vector2(rx - 76.0, lv + 190.0)]),
			PackedColorArray([Color(1, 1, 1, 0.16), Color(1, 1, 1, 0.16), Color(1, 1, 1, 0), Color(1, 1, 1, 0)]))
	var dir := 1.0 if _cnum(h) % 2 == 0 else -1.0
	for i in 8:   # peixinhos levados pela correnteza
		var f := Vector2(fposmod(i * 173.0 + t * 80.0 * dir, 1360.0) - 40.0,
			lv + 36.0 + fposmod(i * 47.0, 110.0) + sin(t * 3.0 + i) * 6.0)
		var col := Color("ffb45e") if i % 2 == 0 else Color("ff7a9a")
		var tail := sin(t * 12.0 + i) * 4.0
		Hz.opoly(self, PackedVector2Array([f + Vector2(-dir * 9.0, 0), f + Vector2(-dir * 20.0, -8.0 + tail),
			f + Vector2(-dir * 20.0, 8.0 + tail)]), col, 2.0)
		Hz.opoly(self, PackedVector2Array([f + Vector2(-dir * 12.0, 0), f + Vector2(-dir * 4.0, -8.0), f + Vector2(dir * 8.0, -6.0),
			f + Vector2(dir * 14.0, 0), f + Vector2(dir * 8.0, 6.0), f + Vector2(-dir * 4.0, 8.0)]), col, 2.0)
		Art.circ(self, f + Vector2(dir * 7.0, -2.0), 2.5, Color.WHITE)
		Art.circ(self, f + Vector2(dir * 8.0, -2.0), 1.4, Hz.INK)


## Mar de lava com crostas boiando e fagulhas.
func _molten(x0: float, x1: float, lv: float) -> void:
	Hz.vgrad(self, Rect2(x0, lv - 90.0, x1 - x0, 90.0), Color(1, 0.45, 0.1, 0.0), Color(1, 0.45, 0.1, 0.38))
	Hz.liquid(self, x0, x1, lv, t * 0.6, Color("ff7a1e"), Color("7a1008"), Color("ffe36a"), Color("ffb347"), 6.0)
	for i in 11:
		var cx := fposmod(i * 127.0 + t * (8.0 + i % 3 * 5.0), x1 - x0) + x0
		var cy := lv + 22.0 + fposmod(i * 37.0, 70.0) + sin(t * 1.7 + i) * 3.0
		var cw := 20.0 + fposmod(i * 11.0, 22.0)
		var pts := PackedVector2Array([Vector2(cx - cw, cy), Vector2(cx - cw * 0.5, cy - 7.0), Vector2(cx + cw * 0.4, cy - 9.0),
			Vector2(cx + cw, cy - 1.0), Vector2(cx + cw * 0.45, cy + 8.0), Vector2(cx - cw * 0.45, cy + 7.0)])
		Art.poly(self, pts, Color("5a1c14"))
		pts.append(pts[0])
		Art.polyline(self, pts, Color("ffb347"), 2.5)
		Art.polyline(self, PackedVector2Array([Vector2(cx - cw * 0.4, cy), Vector2(cx, cy - 2.0), Vector2(cx + cw * 0.3, cy + 2.0)]),
			Color("ff6a1e"), 2.0)
	for i in 18:
		var k := fposmod(t * (0.35 + fposmod(i * 0.13, 0.4)) + i * 0.27, 1.0)
		var p := Vector2(fposmod(i * 89.0, x1 - x0) + x0 + sin(t * 2.0 + i) * 14.0, lv - k * 120.0)
		Art.sparkle(self, p, 5.0 * (1.0 - k) + 1.5, Color(1, 0.8 - k * 0.4, 0.2, 1.0 - k), t * 3.0 + i)


func _lava_draw(h: Dictionary) -> void:
	var info := _lava(h)
	var lv: float = info[0]
	_molten(-20.0, 1300.0, lv)
	for i in 9:   # labaredas na superfície
		var fx := 70.0 + i * 145.0 + sin(i * 4.0) * 30.0
		var k := maxf(sin(t * 1.9 + i * 2.1), 0.0)
		if k > 0.05:
			Hz.flame(self, Vector2(fx, lv + 6.0), Vector2.UP, 11.0 * k + 3.0, 34.0 * k, t + i)
	if info[1]:
		var a := _blink(10.0)
		for i in 14:
			Hz.flame(self, Vector2(fposmod(i * 97.0, 1280.0), lv + 4.0), Vector2.UP, 9.0, 22.0 + 20.0 * a, t * 1.3 + i, 0.85)
		for bx: float in [200.0, 640.0, 1080.0]:
			_bang(Vector2(bx, minf(lv - 60.0, 560.0)), 0.5 + 0.5 * a)


func _acid_draw(h: Dictionary) -> void:
	var y: float = h["y"]
	var x0: float = h["x0"]
	var x1: float = h["x1"]
	Hz.vgrad(self, Rect2(x0, y - 70.0, x1 - x0, 70.0), Color(0.6, 1, 0.2, 0.0), Color(0.6, 1, 0.2, 0.32))
	Hz.liquid(self, x0, x1, y, t * 0.8, Color("a8f53a"), Color("14501e"), Color("e8ff9a"), Color("d8ff6a"), 4.0)
	for ex in [x0, x1]:
		Art.polyline(self, PackedVector2Array([Vector2(ex, y - 4.0), Vector2(ex, 760.0)]), Hz.INK, 4.0)
	var sk := Vector2((x0 + x1) / 2.0, y + 46.0 + sin(t * 2.0) * 4.0)   # caveira boiando
	Hz.ocirc(self, sk, 15.0, Color("e8f0d8"), 2.5)
	Art.rrect(self, Rect2(sk.x - 8.0, sk.y + 9.0, 16.0, 11.0), 4.0, Color("e8f0d8"), Hz.INK, 2.0)
	for sd: float in [-1.0, 1.0]:
		Art.circ(self, sk + Vector2(sd * 6.0, 0.0), 4.2, Hz.INK)
	Art.poly(self, PackedVector2Array([sk + Vector2(-2.5, 8), sk + Vector2(0, 4), sk + Vector2(2.5, 8)]), Hz.INK)
	for i in 8:   # vapores
		var k := fposmod(t * 0.45 + i / 8.0, 1.0)
		Art.circ(self, Vector2(fposmod(i * 71.0, x1 - x0 - 20.0) + x0 + 10.0 + sin(t * 2.0 + i) * 8.0, y - k * 90.0),
			4.0 + k * 11.0, Color(0.75, 1.0, 0.35, 0.4 * (1.0 - k)))


# --- tornado, bumper, gelo, chão que some

func _tornado_draw(h: Dictionary) -> void:
	var tw := _tornado(h)
	var x: float = tw[0]
	var y: float = h["y"]
	var st: int = tw[1]
	if st == 0:
		return
	if st == 1:
		_bang(Vector2(x, y - 76.0), 0.5 + 0.5 * _blink(10.0))
		for i in 3:
			var a0 := t * 9.0 + i * 2.1
			Art.arc(self, Vector2(x, y - 8.0 - i * 9.0), 18.0 + i * 8.0, a0, a0 + 3.6, 14, Color(0.9, 0.92, 1.0, 0.8), 3.0)
		for i in 10:
			Art.circ(self, Vector2(x + sin(t * 9.0 + i * 1.7) * (10.0 + i * 3.0), y - 4.0 - fposmod(t * 70.0 + i * 11.0, 44.0)),
				3.5, Color(0.8, 0.7, 0.55, 0.85))
		return
	var n := 17
	var cx: Array = []
	var cw: Array = []
	for i in n + 1:
		cx.append(x + sin(t * 4.0 - i * 0.55) * (3.0 + i * 2.2))
		cw.append(14.0 + i * 5.6)
	var edge := Color(0.36, 0.4, 0.54, 0.7)
	var mid := Color(0.74, 0.78, 0.9, 0.62)
	for i in n:
		var y0 := y - i * 35.0
		var y1 := y0 - 35.0
		var m0 := Vector2(cx[i], y0)
		var m1 := Vector2(cx[i + 1], y1)
		Art.grad_quad(self, PackedVector2Array([Vector2(cx[i] - cw[i], y0), m0, m1, Vector2(cx[i + 1] - cw[i + 1], y1)]),
			PackedColorArray([edge, mid, mid, edge]))
		Art.grad_quad(self, PackedVector2Array([m0, Vector2(cx[i] + cw[i], y0), Vector2(cx[i + 1] + cw[i + 1], y1), m1]),
			PackedColorArray([mid, edge, edge, mid]))
	for i in n:   # anéis girando
		var c := Vector2(cx[i], y - i * 35.0 - 12.0)
		var rx: float = float(cw[i]) + 4.0
		var a0 := fposmod(t * 11.0 + i * 1.4, TAU)
		var pts := PackedVector2Array()
		for q in 13:
			var a := a0 + q * 0.28
			pts.append(c + Vector2(cos(a) * rx, sin(a) * 11.0))
		Art.polyline(self, pts, Color(0.2, 0.2, 0.34, 0.75), 5.0)
		Art.polyline(self, pts, Color(0.96, 0.97, 1.0, 0.9), 2.5)
	for i in 14:   # destroços
		var yy := y - fposmod(i * 41.0 + t * 130.0, 560.0)
		var rad := 24.0 + (y - yy) * 0.15
		var a := t * 6.0 + i * 1.9
		var p := Vector2(x + cos(a) * rad, yy + sin(a) * 9.0)
		if i % 3 == 0:
			Hz.boulder(self, p, 7.0, a, Color("8a6a4a"))
		else:
			var u := Vector2(cos(a * 2.0), sin(a * 2.0))
			Hz.opoly(self, PackedVector2Array([p + u * 9.0, p + u.orthogonal() * 4.0, p - u * 9.0, p - u.orthogonal() * 4.0]),
				Color("7ac05a") if i % 2 == 0 else Color("d8a04a"), 1.5)
	Art.ellipse(self, Vector2(x, y - 2.0), 54.0, 9.0, Color(0.85, 0.8, 0.7, 0.55))


func _bumper_draw(h: Dictionary) -> void:
	var p := _bumper_pos(h)
	var r: float = h["r"]
	var fl: float = float(h.get("flash", 0.0)) / 0.25
	var rr := r * (1.0 + 0.1 * fl)
	Hz.glow(self, p, rr + 22.0 + 18.0 * fl, Color(1, 0.3, 0.75, 0.55 + 0.45 * fl))
	Hz.ball(self, p, rr, Color("c4cede"))
	for k in 10:
		var a := k * TAU / 10.0
		var on := (k + int(t * 8.0)) % 2 == 0 or fl > 0.0
		Art.circ(self, p + Vector2(cos(a), sin(a)) * rr * 0.84, 3.2, Color("fff3a0") if on else Color("7a6a3a"))
	Hz.ball(self, p, rr * 0.68, Color("ff3f9e").lerp(Color.WHITE, fl * 0.6), 2.5)
	var star := PackedVector2Array()
	for k in 10:
		var a := -PI / 2.0 + k * PI / 5.0 + sin(t * 3.0) * 0.2
		star.append(p + Vector2(cos(a), sin(a)) * rr * (0.46 if k % 2 == 0 else 0.2))
	Hz.opoly(self, star, Color("ffe36a"), 2.0)
	if fl > 0.0:
		Art.arc(self, p, rr + 8.0 + (1.0 - fl) * 26.0, 0.0, TAU, 28, Color(1, 0.9, 1.0, fl), 4.0)


func _ice_draw() -> void:
	for g in Art.grounds:
		var gr: Rect2 = g
		var x := gr.position.x
		var w := gr.size.x
		var y := gr.position.y
		Art.rrect(self, Rect2(x - 5.0, y - 7.0, w + 10.0, 20.0), 8.0, Color("a8e4fa"), Hz.INK, 2.0)
		Art.rrect(self, Rect2(x + 2.0, y - 4.0, w - 4.0, 6.0), 3.0, Color("eefcff"))
		var sx := x + 30.0
		while sx < x + w - 30.0:
			Art.poly(self, PackedVector2Array([Vector2(sx, y + 12.0), Vector2(sx + 10.0, y - 5.0), Vector2(sx + 22.0, y - 5.0),
				Vector2(sx + 12.0, y + 12.0)]), Color(1, 1, 1, 0.5))
			sx += 96.0
		var ix := x + 6.0
		var i := 0
		while ix < x + w - 12.0:
			var ln := 5.0 + fposmod(i * 13.0, 9.0)
			Art.rrect(self, Rect2(ix + 2.0, y + 9.0, 7.0, ln + 4.0), 3.5, Color("cdf2ff"))
			ix += 23.0
			i += 1
		for q in 6:
			Art.sparkle(self, Vector2(x + fposmod(q * 97.0 + t * 12.0, w), y - 3.0), 4.0 + 5.0 * maxf(sin(t * 3.0 + q * 1.3), 0.0),
				Color.WHITE, 0.0)


func _vanish_draw(h: Dictionary) -> void:
	var c := _cyc(h)
	var warn := c < float(h["warn"])
	var off: bool = not warn and c < float(h["warn"]) + float(h["off"])
	var cur: Array = h.get("cur", [])
	for vi in cur:
		var r: Rect2 = gr_all[vi]
		if warn:
			var a := 0.35 + 0.65 * _blink(20.0)
			Art.rrect(self, Rect2(r.position.x + 1.0, r.position.y - 4.0, r.size.x - 2.0, r.size.y + 4.0), 6.0,
				Color(1, 0.2, 0.15, 0.4 * a), Color(1, 0.55, 0.2, a), 3.0)
			var m := r.position + Vector2(r.size.x * 0.5, 0.0)
			for br in [[Vector2(-34, 16), Vector2(-12, 8), Vector2(-20, 34)], [Vector2(36, 12), Vector2(10, 18), Vector2(22, 38)],
					[Vector2(4, 30), Vector2(-4, 14), Vector2(0, 0)]]:
				var pts := PackedVector2Array([m + br[0], m + br[1], m + br[2]])
				Art.polyline(self, pts, Hz.INK, 5.0)
				Art.polyline(self, pts, Color(1, 0.8, 0.3, a), 2.0)
		elif off:
			var x := r.position.x + 6.0
			while x < r.end.x - 14.0:
				for yy in [r.position.y + 2.0, r.end.y - 4.0]:
					Art.fill_rect(self, Rect2(x, yy, 9.0, 2.5), Color(1, 1, 1, 0.4))
				x += 17.0
			for q in 5:
				var k := fposmod(t * 1.1 + q * 0.2, 1.0)
				Hz.boulder(self, Vector2(r.position.x + 14.0 + q * (r.size.x - 28.0) / 4.0, r.end.y + k * 130.0), 8.0 * (1.0 - k) + 2.0,
					q + t * 3.0, Color("8a8aa8"))


# --- planeta, ventilador, onda

func _planet_draw(h: Dictionary) -> void:
	var p := _orbiter_pos(h)
	var r: float = h["r"]
	if float(h["orbit"]) <= 0.0:   # sol
		Hz.glow(self, p, r + 48.0 + 4.0 * sin(t * 3.0), Color(1, 0.7, 0.15, 0.75))
		for q in 14:
			var a := q * TAU / 14.0 + t * 0.5
			var ln := r + 10.0 + 8.0 * absf(sin(t * 4.0 + q * 1.9))
			var u := Vector2(cos(a), sin(a))
			Art.poly(self, PackedVector2Array([p + u.rotated(0.2) * r, p + u * ln, p + u.rotated(-0.2) * r]), Color("ff9a2a"))
		Hz.ocirc(self, p, r, Color("ffb52a"), 2.0)
		Art.circ(self, p + Vector2(-2, -2), r * 0.82, Color("ffd84a"))
		Art.circ(self, p + Vector2(-r * 0.2, -r * 0.22), r * 0.48, Color("fff3a0"))
		for q in 3:
			var a := t * 0.7 + q * 2.1
			Art.circ(self, p + Vector2(cos(a), sin(a * 1.3)) * r * 0.5, r * 0.14, Color("ff8a1f"))
		return
	var col := Color(String(h.get("col", "7fb8d8")))
	var ringed := r >= 19.0
	var ring := PackedVector2Array()
	if ringed:
		for q in 33:
			var a := q * TAU / 32.0
			ring.append(p + Vector2(cos(a) * r * 1.85, sin(a) * r * 0.55).rotated(-0.35))
		Art.polyline(self, ring, Hz.INK, 7.0)
		Art.polyline(self, ring, Color("f0d8a8"), 3.5)
	Hz.glow(self, p, r + 14.0, Color(col, 0.55))
	Hz.ball(self, p, r, col, 2.5)
	for q: float in [-0.35, 0.18, 0.55]:
		var yy: float = q * r
		var half := sqrt(maxf(r * r - yy * yy, 1.0)) * 0.92
		Art.polyline(self, PackedVector2Array([p + Vector2(-half, yy - 2.0), p + Vector2(-half * 0.3, yy + 1.5),
			p + Vector2(half * 0.35, yy - 1.0), p + Vector2(half, yy + 2.0)]), Color(col.darkened(0.3), 0.8), maxf(r * 0.14, 2.0))
	Art.circ(self, p + Vector2(-r * 0.36, -r * 0.42), r * 0.18, Color(1, 1, 1, 0.8))
	if ringed:
		var front := ring.slice(0, 17)
		Art.polyline(self, front, Hz.INK, 7.0)
		Art.polyline(self, front, Color("f0d8a8"), 3.5)


func _fan_draw(h: Dictionary, P: Dictionary) -> void:
	var x: float = h["x"]
	var w: float = h["w"]
	var y: float = h["y"]
	var hh: float = h["h"]
	var faint := Color(0.7, 0.9, 1.0, 0.0)
	for side: float in [-1.0, 1.0]:
		Art.grad_quad(self, PackedVector2Array([Vector2(x, y - hh), Vector2(x + side * w * 0.5, y - hh),
			Vector2(x + side * w * 0.5, y), Vector2(x, y)]),
			PackedColorArray([faint, faint, Color(0.7, 0.9, 1.0, 0.16), Color(0.7, 0.9, 1.0, 0.34)]))
	for i in 6:   # fitas de ar em espiral
		var base := fposmod(i * hh / 6.0 + t * 260.0, hh)
		var pts := PackedVector2Array()
		for q in 8:
			var yy := minf(base + q * 9.0, hh)
			pts.append(Vector2(x + sin(yy * 0.045 + i * 2.1 + t * 2.0) * w * 0.36, y - yy))
		Art.polyline(self, pts, Color(1, 1, 1, 0.85 * (1.0 - base / hh)), 3.5)
	var arrow := fposmod(t * 150.0, 120.0)
	for q in 3:
		var yy := y - 70.0 - q * 120.0 - arrow
		var al := clampf((yy - (y - hh)) / 90.0, 0.0, 1.0) * 0.6
		Art.polyline(self, PackedVector2Array([Vector2(x - 14, yy + 10), Vector2(x, yy - 2), Vector2(x + 14, yy + 10)]),
			Color(1, 1, 1, al), 4.0)
	var box := Rect2(x - w / 2.0 - 8.0, y - 20.0, w + 16.0, 24.0)
	Art.rrect(self, box, 6.0, P["metal2"], Hz.INK, 3.0)
	Art.rrect(self, Rect2(box.position + Vector2(8, 3), Vector2(box.size.x - 16.0, 14.0)), 5.0, Color("171226"))
	var c := Vector2(x, y - 10.0)
	for q in 4:
		var a := t * 15.0 + q * PI / 2.0
		var tipx := cos(a) * w * 0.44
		Art.poly(self, PackedVector2Array([c, c + Vector2(tipx, sin(a) * 6.0 - 3.0), c + Vector2(tipx * 0.8, sin(a) * 6.0 + 3.0)]),
			Color("b8c2d2"))
	Hz.ocirc(self, c, 4.0, YELLOW, 2.0)
	for q in 5:
		var bx := box.position.x + 18.0 + q * (box.size.x - 36.0) / 4.0
		Art.fill_rect(self, Rect2(bx - 1.5, box.position.y + 3.0, 3.0, 14.0), P["metal1"])
	Art.rrect(self, Rect2(box.position.x, box.position.y - 3.0, box.size.x, 6.0), 3.0, P["metal3"], Hz.INK, 2.0)


func _wave_draw(h: Dictionary) -> void:
	var bw := _bigwave(h)
	var dir: int = bw["dir"]
	var y: float = h["y"]
	var hh: float = h["h"]
	if int(bw["s"]) == 1:
		var ex := 190.0 if dir > 0 else 1090.0
		_bang(Vector2(ex, y - hh - 30.0), 0.5 + 0.5 * _blink(10.0))
		_chevron(Vector2(ex + dir * 50.0, y - hh - 30.0), float(dir), Color(0.6, 0.85, 1.0, 0.8))
		for i in 14:
			var sx := ex + dir * fposmod(i * 37.0 + t * 200.0, 130.0)
			Hz.ocirc(self, Vector2(sx, y - 8.0 - fposmod(i * 29.0 + t * 90.0, 54.0)), 3.0 + float(i % 3), Color("cdf2ff"), 1.5)
		return
	if int(bw["s"]) != 2:
		return
	var r: Rect2 = bw["r"]
	var back := r.position.x if dir > 0 else r.end.x
	var d := float(dir)
	var k := hh / 150.0
	# contorno da onda, de trás (x=0) para a frente (x=280), com a crista enrolando
	var shape := [Vector2(-30, 0), Vector2(40, -42), Vector2(100, -88), Vector2(160, -134), Vector2(210, -154),
		Vector2(256, -146), Vector2(290, -118), Vector2(296, -88), Vector2(270, -104), Vector2(244, -102), Vector2(228, -80),
		Vector2(236, -48), Vector2(262, -20), Vector2(290, 0)]
	var pts := PackedVector2Array()
	for q in shape:
		var s: Vector2 = q
		var wob := sin(t * 9.0 + s.x * 0.05) * 3.0 if s.y < 0.0 else 0.0
		pts.append(Vector2(back + d * s.x, y + s.y * k + wob))
	Art.poly(self, pts, Color("1f6fd0"))
	var inner := PackedVector2Array()
	for q in [Vector2(10, 0), Vector2(90, -56), Vector2(166, -108), Vector2(220, -124), Vector2(216, -88), Vector2(212, -50),
			Vector2(240, 0)]:
		var s: Vector2 = q
		inner.append(Vector2(back + d * s.x, y + s.y * k))
	Art.poly(self, inner, Color("3f9ae8"))
	for i in 4:   # linhas de correnteza
		var line := PackedVector2Array()
		for q in 7:
			var f := q / 6.0
			line.append(Vector2(back + d * (40.0 + i * 34.0 + f * 150.0),
				y - (14.0 + i * 2.0 + sin(f * PI * 0.5) * (90.0 - i * 20.0)) * k))
		Art.polyline(self, line, Color(0.72, 0.92, 1.0, 0.65), 3.0)
	var outline := pts.duplicate()
	outline.append(pts[0])
	Art.polyline(self, outline, Hz.INK, 4.0)
	Art.polyline(self, pts.slice(2, 8), Color("eefcff"), 7.0)
	for i in range(2, 8):
		Hz.ocirc(self, pts[i] + Vector2(sin(t * 12.0 + i) * 4.0, cos(t * 10.0 + i) * 3.0), 8.0 + float(i % 3) * 3.0, Color("f4fdff"), 2.0)
	for i in 12:
		var f := fposmod(t * 1.6 + i / 12.0, 1.0)
		Art.circ(self, pts[6] + Vector2(d * (f * 70.0 + sin(i * 3.0) * 10.0), -40.0 * sin(f * PI) + f * 90.0 + sin(i * 5.0) * 20.0),
			4.5 * (1.0 - f * 0.6), Color(0.88, 0.97, 1.0, 1.0 - f))


# --- avisos

func _chevron(p: Vector2, dir: float, col: Color) -> void:
	var pts := PackedVector2Array([p + Vector2(-dir * 14.0, -20.0), p + Vector2(dir * 10.0, 0.0), p + Vector2(-dir * 14.0, 20.0),
		p + Vector2(-dir * 2.0, 20.0), p + Vector2(dir * 22.0, 0.0), p + Vector2(-dir * 2.0, -20.0)])
	Hz.opoly(self, pts, col, 3.0)


# --- objetos soltos

func _obj_draw(o: Dictionary, P: Dictionary) -> void:
	match String(o["kind"]):
		"mine":
			_mine_draw(o)
		"snow":
			_snow_draw(o)
		"bolt":
			_bolt_draw(o)
		"foot":
			_foot_draw(o)
		"wave":
			_shock_draw(o)
		"fire":
			_fire_draw(o)
		"boom":
			_boom_draw(o)
		"meteor":
			_meteor_draw(o)
		"ball":
			_ball_draw(o)
		"stal":
			_stal_draw(o, P)


func _mine_draw(o: Dictionary) -> void:
	var mp: Vector2 = o["p"]
	var a := 0.6 if float(o["arm"]) > 0.0 else 1.0
	var blink := _blink(6.0 if float(o["fuse"]) > 1.2 else 26.0)
	var c := mp + Vector2(0, -10)
	Art.ellipse(self, mp + Vector2(0, 1), 17.0, 4.0, Color(0, 0, 0, 0.35 * a))
	for q in 5:
		var u := Vector2.UP.rotated((q - 2) * 0.72)
		Art.polyline(self, PackedVector2Array([c, c + u * 18.0]), Color(Hz.INK, a), 7.0)
		Art.polyline(self, PackedVector2Array([c, c + u * 17.0]), Color(0.6, 0.65, 0.75, a), 3.0)
		Hz.ocirc(self, c + u * 18.0, 2.5, Color(0.8, 0.84, 0.9, a), 1.5)
	Hz.ball(self, c, 12.0, Color(0.3, 0.28, 0.4, a), 2.5)
	Art.rrect(self, Rect2(mp.x - 16.0, mp.y - 6.0, 32.0, 7.0), 3.0, Color(0.42, 0.4, 0.52, a), Color(Hz.INK, a), 2.0)
	if float(o["arm"]) <= 0.0:
		Hz.glow(self, c + Vector2(0, -2), 20.0, Color(1, 0.2, 0.2, blink))
	Art.circ(self, c + Vector2(0, -2), 4.0, Color(1, 0.25, 0.2, a * (0.4 + 0.6 * blink)))
	Art.circ(self, c + Vector2(-1.2, -3.2), 1.3, Color(1, 1, 1, a * blink))


func _snow_draw(o: Dictionary) -> void:
	var r: float = o["r"]
	var dir: int = o["dir"]
	if float(o["warn"]) > 0.0:
		var ex := 300.0 if dir > 0 else 980.0
		_bang(Vector2(ex, float(o["y"]) - 70.0), 0.5 + 0.5 * _blink(12.0))
		_chevron(Vector2(ex + dir * 46.0, float(o["y"]) - 70.0), float(dir), Color(0.9, 0.97, 1.0, 0.9))
		return
	var c := Vector2(float(o["x"]), float(o["y"]) - r)
	for i in 7:   # rastro de neve
		Art.circ(self, c - Vector2(dir * (r + 6.0 + i * 11.0), -r * 0.75 + absf(sin(t * 14.0 + i)) * 12.0), 7.0 - i * 0.8,
			Color(1, 1, 1, 0.8 - i * 0.1))
	var rot := float(o["x"]) / r
	var pts := PackedVector2Array()
	for q in 14:
		var a := rot + q * TAU / 14.0
		pts.append(c + Vector2(cos(a), sin(a)) * r * (1.0 + 0.07 * sin(q * 5.3)))
	Hz.opoly(self, pts, Color("a8c4e0"))
	Art.circ(self, c + Vector2(-r * 0.1, -r * 0.12), r * 0.82, Color("e4f2ff"))
	Art.circ(self, c + Vector2(-r * 0.28, -r * 0.3), r * 0.42, Color.WHITE)
	for q in 4:
		var a := rot + q * 1.7
		var sp := c + Vector2(cos(a), sin(a)) * r * (0.35 + 0.1 * q)
		Art.circ(self, sp, r * 0.14, Color("b8d4ee"))
		Art.circ(self, sp + Vector2(-1, -1.5), r * 0.09, Color("eef8ff"))


func _bolt_draw(o: Dictionary) -> void:
	var bx: float = o["x"]
	var by: float = o["y"]
	if float(o["warn"]) > 0.0:
		var al := 0.35 + 0.65 * _blink(16.0)
		Art.ellipse(self, Vector2(bx, by), 34.0, 8.0, Color(1, 0.9, 0.2, al * 0.55))
		for q in 3:
			var a := t * 7.0 + q * TAU / 3.0
			Hz.lightning(self, Vector2(bx, by - 3.0), Vector2(bx + cos(a) * 34.0, by - 3.0 + sin(a) * 9.0),
				floorf(t * 16.0) + q, 1.5, Color(1, 0.9, 0.3, al), 5.0, false)
		var yy := 50.0 + fposmod(t * 120.0, 30.0)
		while yy < by - 90.0:
			Art.fill_rect(self, Rect2(bx - 1.5, yy, 3.0, 12.0), Color(1, 0.9, 0.35, al * 0.6))
			yy += 30.0
		_bang(Vector2(bx, minf(by, 560.0) - 60.0), al + 0.2)
		return
	var seedv := floorf(float(o["on"]) * 30.0)
	Hz.hgrad(self, Rect2(bx - 60.0, 0.0, 60.0, by), Color(1, 1, 0.7, 0), Color(1, 1, 0.7, 0.3))
	Hz.hgrad(self, Rect2(bx, 0.0, 60.0, by), Color(1, 1, 0.7, 0.3), Color(1, 1, 0.7, 0))
	Hz.lightning(self, Vector2(bx, 20.0), Vector2(bx, by), seedv, 7.0, Color("ffe84a"), 22.0)
	Hz.glow(self, Vector2(bx, by), 60.0, Color(1, 1, 0.6, 0.95))
	Art.sparkle(self, Vector2(bx, by), 46.0, Color.WHITE, seedv)


## Pé gigante.
func _foot_draw(o: Dictionary) -> void:
	var fx: float = o["x"]
	var fy: float = o["y"]
	if float(o["warn"]) > 0.0:
		var g := clampf(1.0 - float(o["warn"]) / 1.2, 0.0, 1.0)
		Art.ellipse(self, Vector2(fx, fy), 34.0 + 40.0 * g, 6.0 + 6.0 * g, Color(0.1, 0.05, 0.1, 0.3 + 0.35 * g))
		Art.ellipse(self, Vector2(fx, fy), 70.0, 10.0, Color(1, 0.15, 0.1, 0.2 + 0.3 * _blink(14.0)))
		_bang(Vector2(fx, minf(fy, 560.0) - 120.0), 0.5 + 0.5 * _blink(12.0))
		return
	var fp: float = o["p"]
	var skin := Color("e0a46c")
	Hz.tube(self, Rect2(fx - 32.0, -300.0, 64.0, fp - 62.0 + 300.0), skin)
	for q in 9:   # pelos
		var py := fp - 90.0 - q * 30.0
		var sx := fx - 18.0 + fposmod(q * 23.0, 36.0)
		Art.polyline(self, PackedVector2Array([Vector2(sx, py), Vector2(sx + 5.0, py - 7.0), Vector2(sx + 4.0, py - 12.0)]),
			Color("5a3a22"), 2.0)
	Art.rrect(self, Rect2(fx - 40.0, fp - 86.0, 80.0, 24.0), 8.0, Color("7a4a9a"), Hz.INK, 3.0)
	Art.rrect(self, Rect2(fx - 68.0, fp - 66.0, 136.0, 62.0), 28.0, skin, Hz.INK, 4.0, 8)
	Art.rrect(self, Rect2(fx - 50.0, fp - 58.0, 90.0, 14.0), 7.0, skin.lightened(0.22))
	for q in 4:
		var tx := fx - 48.0 + q * 32.0
		Hz.ocirc(self, Vector2(tx, fp - 16.0), 18.0 - absf(q - 1.0) * 1.5, skin.lightened(0.08))
		Art.rrect(self, Rect2(tx - 8.0, fp - 14.0, 16.0, 13.0), 6.0, Color("ffd8c8"), Hz.INK, 2.0)


## Onda de choque no chão.
func _shock_draw(o: Dictionary) -> void:
	var wx: float = o["x"]
	var wy: float = o["y"]
	var wdir: int = o["dir"]
	var wa := clampf(float(o["life"]), 0.0, 1.0)
	for i in 4:
		Art.circ(self, Vector2(wx - wdir * (14.0 + i * 17.0), wy - 9.0 + i), 13.0 - i * 2.0, Color(0.92, 0.86, 0.76, wa * (0.8 - i * 0.16)))
	for i in 3:
		var bx := wx - wdir * i * 17.0
		Hz.opoly(self, PackedVector2Array([Vector2(bx - 12.0, wy), Vector2(bx + wdir * 4.0, wy - 40.0 + i * 11.0), Vector2(bx + 12.0, wy)]),
			Color(0.62, 0.5, 0.4, wa), 2.5)
	for i in 4:
		var k := fposmod(t * 3.0 + i * 0.25, 1.0)
		Art.circ(self, Vector2(wx + wdir * (k * 20.0 - 10.0), wy - 20.0 - sin(k * PI) * 26.0 - i * 3.0), 3.5, Color(0.5, 0.4, 0.32, wa))


func _fire_draw(o: Dictionary) -> void:
	var p: Vector2 = o["p"]
	if float(o["warn"]) > 0.0:
		Hz.glow(self, p, 30.0, Color(1, 0.6, 0.15, 0.6 + 0.4 * _blink(14.0)))
		for q in 5:
			var k := fposmod(t * 2.2 + q * 0.2, 1.0)
			Hz.ocirc(self, Vector2(p.x + sin(q * 2.4) * 16.0, p.y - k * 26.0), 6.0 * (1.0 - k) + 2.0, Color("ff9a2a"), 1.5)
		return
	var v: Vector2 = o["v"]
	var back := -v.normalized() if v.length() > 1.0 else Vector2.DOWN
	Hz.glow(self, p, 34.0, Color(1, 0.5, 0.1, 0.8))
	Hz.flame(self, p, back, 15.0, 52.0, t + p.x * 0.01)
	Hz.ocirc(self, p, 12.0, Color("ff8a2a"), 2.0)
	Art.circ(self, p - back * 2.0, 8.0, Color("ffd04a"))
	Art.circ(self, p - back * 4.0, 4.0, Color("fffbe0"))


func _boom_draw(o: Dictionary) -> void:
	var f := clampf(1.0 - float(o["t"]) / 0.35, 0.0, 1.0)
	var p: Vector2 = o["p"]
	var r: float = o["r"]
	var al := 1.0 - f
	if al <= 0.02:
		return
	Hz.glow(self, p, r * (0.9 + 0.7 * f), Color(1, 0.6, 0.15, al))
	var burst := PackedVector2Array()
	for q in 18:
		var a := q * TAU / 18.0 + r
		var rr := r * (0.4 + 0.65 * f) * (1.0 if q % 2 == 0 else 0.55)
		burst.append(p + Vector2(cos(a), sin(a)) * rr)
	Art.poly(self, burst, Color(1, 0.55, 0.1, al))
	Art.circ(self, p, r * (0.36 + 0.2 * f), Color(1, 0.85, 0.3, al))
	Art.circ(self, p, r * 0.22 * al, Color(1, 1, 0.9, al))
	Art.arc(self, p, r * (0.5 + 0.8 * f), 0.0, TAU, 28, Color(1, 0.95, 0.7, al), 5.0 * al + 1.0)
	for q in 8:
		var a := q * TAU / 8.0 + 0.4
		var u := Vector2(cos(a), sin(a))
		var d0 := r * (0.5 + 0.9 * f)
		var drop := Vector2(0, f * f * 24.0)
		Art.polyline(self, PackedVector2Array([p + u * d0 + drop, p + u * (d0 + 13.0 * al) + drop]), Color(1, 0.9, 0.4, al), 3.0)


func _meteor_draw(o: Dictionary) -> void:
	var tg: Vector2 = o["target"]
	var w: float = o["warn"]
	var g := clampf(1.0 - w, 0.0, 1.0)
	if tg.y < 760.0:
		var al := 0.35 + 0.65 * _blink(16.0)
		Art.ellipse(self, tg, 20.0 + 30.0 * g, 6.0 + 4.0 * g, Color(1, 0.15, 0.1, 0.45 * al))
		for q in 4:
			var a := q * PI / 2.0 + t * 3.0
			var u := Vector2(cos(a), sin(a) * 0.28)
			Art.polyline(self, PackedVector2Array([tg + u * 36.0, tg + u * 58.0]), Color(1, 0.35, 0.2, al), 4.0)
	if w > 0.0:
		_bang(Vector2(tg.x, minf(tg.y, 560.0) - 50.0), 0.5 + 0.5 * _blink(14.0))
		return
	var p: Vector2 = o["p"]
	var d: Vector2 = (o["v"] as Vector2).normalized()
	Hz.beam(self, p, p - d * 150.0, 22.0, 3.0, Color(1, 0.45, 0.1), Color(1, 0.8, 0.3, 0.6))
	Hz.glow(self, p, 42.0, Color(1, 0.5, 0.1, 0.8))
	Hz.flame(self, p, -d, 24.0, 74.0, t)
	Hz.boulder(self, p, 20.0, t * 5.0, Color("8a5a48"))
	Art.arc(self, p, 23.0, d.angle() - 1.1, d.angle() + 1.1, 12, Color("ffd04a"), 4.0)


## Bala de canhão.
func _ball_draw(o: Dictionary) -> void:
	var p: Vector2 = o["p"]
	var u: Vector2 = (o["v"] as Vector2).normalized()
	var r: float = o["r"]
	for i in 6:
		Art.circ(self, p - u * (r + 6.0 + i * 13.0) + Vector2(0, sin(t * 17.0 + i) * 4.0), 10.0 - i * 1.2,
			Color(0.85, 0.83, 0.88, 0.6 - i * 0.09))
	for sd: float in [-1.0, 1.0]:
		Art.polyline(self, PackedVector2Array([p + Vector2(0, sd * r), p - u * 52.0 + Vector2(0, sd * r)]), Color(1, 1, 1, 0.5), 2.5)
	Hz.ball(self, p, r, Color("4a4462"))
	Art.arc(self, p, r * 0.66, 0.2, 2.2, 10, Color(0.7, 0.72, 0.9, 0.5), 2.5)


## Estalactite caindo.
func _stal_draw(o: Dictionary, P: Dictionary) -> void:
	var sp: Vector2 = o["p"]
	var ln: float = o["len"]
	var warn := float(o["warn"]) > 0.0
	if warn:
		sp.x += sin(t * 70.0) * 2.0
	var top := sp.y - ln
	var shape := PackedVector2Array([Vector2(sp.x - 14.0, top), Vector2(sp.x + 14.0, top), Vector2(sp.x + 8.0, top + ln * 0.36),
		Vector2(sp.x + 6.0, top + ln * 0.6), sp, Vector2(sp.x - 5.0, top + ln * 0.62), Vector2(sp.x - 10.0, top + ln * 0.3)])
	Hz.opoly(self, shape, P["rock3"])
	Art.poly(self, PackedVector2Array([Vector2(sp.x + 2.0, top + 2.0), Vector2(sp.x + 12.0, top + 2.0),
		Vector2(sp.x + 6.0, top + ln * 0.4), sp]), P["rock1"])
	Art.polyline(self, PackedVector2Array([Vector2(sp.x - 8.0, top + 4.0), Vector2(sp.x - 5.0, top + ln * 0.34),
		Vector2(sp.x - 2.0, top + ln * 0.66)]), Color(1, 1, 1, 0.65), 2.5)
	if warn:
		for q in 3:
			var k := fposmod(t * 2.0 + q * 0.33, 1.0)
			Art.circ(self, Vector2(sp.x - 10.0 + q * 10.0, top + 6.0 + k * 46.0), 2.5, Color(0.8, 0.75, 0.7, 1.0 - k))
		var tg: Vector2 = o["target"]
		if tg.y < 760.0:
			Art.ellipse(self, tg, 22.0, 6.0, Color(1, 0.15, 0.1, 0.2 + 0.35 * _blink(16.0)))
	else:
		for sd: float in [-8.0, 8.0]:
			Art.polyline(self, PackedVector2Array([Vector2(sp.x + sd, top - 4.0), Vector2(sp.x + sd, top - 36.0)]),
				Color(1, 1, 1, 0.45), 2.5)
