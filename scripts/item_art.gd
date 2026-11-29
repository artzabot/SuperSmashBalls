extends RefCounted
## Desenho dos itens agarráveis (no chão, na mão e arremessados). Tudo por código.
## Não usa draw_set_transform: quem chama escolhe posição e escala (s), e o transform dele é preservado.
## Cada ícone é desenhado num quadrado de ~36x36 em volta de (0,0), multiplicado por s.

const Art := preload("res://scripts/art.gd")

const LINE := 2.0   # espessura do contorno


static func draw(ci: CanvasItem, id: String, c: Vector2, age: float, s := 1.0) -> void:
	match id:
		"spikeball":
			_spikeball(ci, c, s, age * 1.2)
		"bomb":
			_bomb(ci, c, s, age)
		"mine":
			_mine(ci, c, s, age)
		"heal":
			_apple(ci, c, s)
		"star":
			_star(ci, c, s, age)
		"speed":
			_boot(ci, c, s, age)
		"power":
			_glove(ci, c, s)
		"mana":
			_crystal(ci, c, s, age)
		"bubble":
			_bubble(ci, c, s, age)
		"orb":
			_orb(ci, c, s, age)


# ---------------------------------------------------------------- formas

## Pontos (x, y, x, y...) no espaço do ícone -> tela.
static func _pts(c: Vector2, s: float, xy: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in range(0, xy.size(), 2):
		out.append(c + Vector2(float(xy[i]), float(xy[i + 1])) * s)
	return out


## Curva fechada suave passando pelos pontos de controle (Catmull-Rom).
static func _smooth(c: Vector2, s: float, xy: Array, steps := 6) -> PackedVector2Array:
	var p := _pts(c, s, xy)
	var n := p.size()
	var out := PackedVector2Array()
	for i in n:
		for k in steps:
			out.append(p[i].cubic_interpolate(p[(i + 1) % n], p[(i - 1 + n) % n], p[(i + 2) % n], float(k) / steps))
	return out


static func _ell(center: Vector2, rx: float, ry: float, rot := 0.0, n := 28) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in n:
		var a := i * TAU / n
		out.append(center + Vector2(cos(a) * rx, sin(a) * ry).rotated(rot))
	return out


static func _fill(ci: CanvasItem, pts: PackedVector2Array, col: Color) -> void:
	Art.poly(ci, pts, col)


static func _edge(ci: CanvasItem, pts: PackedVector2Array, col: Color, w: float) -> void:
	var loop := pts.duplicate()
	loop.append(pts[0])
	ci.draw_polyline(loop, col, w, true)


## Forma preenchida com contorno suave.
static func _shape(ci: CanvasItem, pts: PackedVector2Array, col: Color, s: float, ink := Art.INK) -> void:
	_fill(ci, pts, col)
	_edge(ci, pts, ink, LINE * s)


## Esfera com sombra em duas camadas e brilho.
static func _ball(ci: CanvasItem, c: Vector2, r: float, col: Color, s: float) -> void:
	Art.circ(ci, c, r + LINE * s, Art.INK)
	Art.circ(ci, c, r, col.darkened(0.28))
	Art.circ(ci, c + Vector2(-0.11, -0.12) * r, r * 0.83, col)
	Art.circ(ci, c + Vector2(-0.2, -0.24) * r, r * 0.55, col.lightened(0.14))
	_fill(ci, _ell(c + Vector2(-0.4, -0.45) * r, r * 0.27, r * 0.17, -0.7, 14), Color(1, 1, 1, 0.9))
	Art.circ(ci, c + Vector2(-0.58, -0.12) * r, r * 0.08, Color(1, 1, 1, 0.8))


# ---------------------------------------------------------------- itens

static func _spikeball(ci: CanvasItem, c: Vector2, s: float, rot: float) -> void:
	for k in 9:
		var d := Vector2.from_angle(rot + k * TAU / 9.0)
		var o := d.orthogonal()
		var base := c + d * 8.0 * s
		var tip := c + d * 19.0 * s
		var tri := PackedVector2Array([base + o * 4.5 * s, tip, base - o * 4.5 * s])
		_shape(ci, tri, Color("e4e9f2"), s)
		_fill(ci, PackedVector2Array([base, tip - d * 1.5 * s, base - o * 3.4 * s]), Color("9aa6ba"))
	_ball(ci, c, 11.0 * s, Color("6c7890"), s)
	for k in 3:
		var p := c + Vector2.from_angle(rot + k * TAU / 3.0 + 0.4) * 6.5 * s
		Art.circ(ci, p, 1.9 * s, Art.INK)
		Art.circ(ci, p - Vector2(0.4, 0.4) * s, 1.1 * s, Color("c3cbdb"))


static func _bomb(ci: CanvasItem, c: Vector2, s: float, age: float) -> void:
	var body := c + Vector2(-1, 2) * s
	# pavio (curva) por trás da tampa
	var fuse := PackedVector2Array()
	for i in 9:
		var t := i / 8.0
		fuse.append(c + Vector2(6, -11).bezier_interpolate(Vector2(8, -18), Vector2(13, -17), Vector2(14, -12), t) * s)
	ci.draw_polyline(fuse, Art.INK, 4.2 * s, true)
	ci.draw_polyline(fuse, Color("d9b27c"), 1.8 * s, true)
	_ball(ci, body, 13.0 * s, Color("454a68"), s)
	_shape(ci, _pts(c, s, [1, -11, 7, -15, 11, -8.5, 5, -5]), Color("8d93ab"), s)
	# olhos bravos
	for side in [-1.0, 1.0]:
		var e := body + Vector2(side * 4.2 + 1.0, 2.0) * s
		_fill(ci, _ell(e, 2.7 * s, 3.4 * s, 0.0, 16), Color.WHITE)
		Art.circ(ci, e + Vector2(0.5, 0.7) * s, 1.5 * s, Art.INK)
		ci.draw_line(e + Vector2(-side * -3.2, -5.4) * s, e + Vector2(-side * 3.0, -2.8) * s, Art.INK, 2.0 * s, true)
	# faísca
	var sp := c + Vector2(14, -12) * s
	var k := 0.5 + 0.5 * sin(age * 22.0)
	Art.circ(ci, sp, (4.5 + 1.5 * k) * s, Color(1.0, 0.55, 0.15, 0.4))
	Art.sparkle(ci, sp, (6.5 + 2.0 * k) * s, Color("ff8a2a"), age * 7.0)
	Art.sparkle(ci, sp, (4.0 + 1.0 * k) * s, Color("ffe45c"), -age * 9.0)
	Art.circ(ci, sp, 1.6 * s, Color.WHITE)


static func _mine(ci: CanvasItem, c: Vector2, s: float, age: float) -> void:
	var blink := int(age * 4.0) % 2 == 0
	# antenas
	for a in [-2.55, -PI / 2.0, -0.59]:
		var d := Vector2.from_angle(a)
		var from := c + Vector2(0, 3) * s
		var tip := from + d * 15.5 * s
		ci.draw_line(from, tip, Art.INK, 5.0 * s, true)
		ci.draw_line(from, tip, Color("aab2c8"), 2.0 * s, true)
		Art.circ(ci, tip, 3.3 * s, Art.INK)
		Art.circ(ci, tip, 2.0 * s, Color("ff5470"))
	# cúpula
	var dome := PackedVector2Array()
	for i in 21:
		var a := PI + i * PI / 20.0
		dome.append(c + Vector2(cos(a) * 12.5, sin(a) * 12.0 + 7.0) * s)
	_shape(ci, dome, Color("8f55d6"), s)
	_fill(ci, _ell(c + Vector2(-4.5, -0.5) * s, 5.0 * s, 2.6 * s, -0.6, 16), Color("c7a0ff"))
	# base metálica
	_shape(ci, _pts(c, s, [-14, 6, 14, 6, 17, 10, 14, 13.5, -14, 13.5, -17, 10]), Color("5b6178"), s)
	ci.draw_line(c + Vector2(-13, 8.2) * s, c + Vector2(13, 8.2) * s, Color("98a0bb"), 1.6 * s, true)
	for x in [-9.0, 0.0, 9.0]:
		Art.circ(ci, c + Vector2(x, 11.0) * s, 1.2 * s, Art.INK)
	# luz
	var l := c + Vector2(0, 1) * s
	if blink:
		Art.circ(ci, l, 7.0 * s, Color(1.0, 0.25, 0.3, 0.35))
	Art.circ(ci, l, 4.2 * s, Art.INK)
	Art.circ(ci, l, 2.9 * s, Color("ff3b55") if blink else Color("6e2438"))
	Art.circ(ci, l + Vector2(-0.9, -0.9) * s, 0.9 * s, Color(1, 1, 1, 0.9))


static func _apple(ci: CanvasItem, c: Vector2, s: float) -> void:
	var skin := _smooth(c, s, [0, -7, 7, -11, 14, -5, 13.5, 6, 7, 15, 0, 13, -7, 15, -13.5, 6, -14, -5, -7, -11])
	_shape(ci, skin, Color("c4243f"), s)
	_fill(ci, _smooth(c, s, [-1, -6, 6, -9, 11, -5, 10, 4, 4, 10, -2, 9, -8, 10, -12, 3, -12, -4, -7, -9]), Color("ee3f57"))
	_fill(ci, _ell(c + Vector2(-6.5, -3.5) * s, 2.6 * s, 4.6 * s, 0.6, 16), Color(1, 1, 1, 0.85))
	Art.circ(ci, c + Vector2(-8.0, 3.5) * s, 1.2 * s, Color(1, 1, 1, 0.7))
	# cabo e folha
	var stem := _pts(c, s, [0, -6.5, 0.3, -11, 2.6, -15])
	ci.draw_polyline(stem, Art.INK, 4.6 * s, true)
	ci.draw_polyline(stem, Color("8a5a34"), 2.0 * s, true)
	_shape(ci, _smooth(c, s, [2, -11, 7, -16.5, 14, -15.5, 9, -10]), Color("54c867"), s)
	ci.draw_line(c + Vector2(3.5, -11.4) * s, c + Vector2(11, -14.6) * s, Color("2f8f48"), 1.2 * s, true)


static func _star_pts(c: Vector2, ro: float, ri: float, rot: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in 5:   # pontas levemente arredondadas
		var a := rot - PI / 2.0 + i * TAU / 5.0
		out.append(c + Vector2.from_angle(a - 0.09) * ro * 0.93)
		out.append(c + Vector2.from_angle(a) * ro)
		out.append(c + Vector2.from_angle(a + 0.09) * ro * 0.93)
		out.append(c + Vector2.from_angle(a + PI / 5.0) * ri)
	return out


static func _star(ci: CanvasItem, c: Vector2, s: float, age: float) -> void:
	var rot := sin(age * 3.0) * 0.14
	_shape(ci, _star_pts(c, 18.0 * s, 9.0 * s, rot), Color("ffb21f"), s)
	_fill(ci, _star_pts(c + Vector2(-0.6, -0.9) * s, 13.5 * s, 7.4 * s, rot), Color("ffdc3d"))
	for side in [-1.0, 1.0]:   # olhinhos
		var e := c + Vector2(side * 3.3, 0.8).rotated(rot) * s
		_fill(ci, _ell(e, 1.5 * s, 2.9 * s, rot, 14), Art.INK)
		Art.circ(ci, e + Vector2(0.2, -1.2) * s, 0.7 * s, Color.WHITE)
	_fill(ci, _ell(c + Vector2(-3.2, -8.0) * s, 1.4 * s, 3.2 * s, 0.7, 12), Color(1, 1, 1, 0.9))
	Art.sparkle(ci, c + Vector2(13, -12) * s, (3.0 + 2.0 * absf(sin(age * 5.0))) * s, Color.WHITE)


static func _boot(ci: CanvasItem, c: Vector2, s: float, age: float) -> void:
	var flap := sin(age * 12.0) * 1.8
	# bota
	var boot := _pts(c, s, [-7, -13, 3, -13, 4, -2, 8, 1, 14, 3, 16.5, 7, 15.5, 10, -8, 10, -9, 4])
	_shape(ci, boot, Color("2f9fe8"), s)
	_fill(ci, _pts(c, s, [-5.5, -11, -1.5, -11, -1, -1, -3, 6, -6.5, 5]), Color("66c8ff"))
	_shape(ci, _pts(c, s, [-8.5, -15.5, 4.5, -15.5, 4.5, -10.5, -8.5, -10.5]), Color("f4f7ff"), s)   # cano
	_shape(ci, _pts(c, s, [-9, 9, 16, 9, 16.5, 12.5, 13, 14.5, -7, 14.5, -10, 12]), Color("f4f7ff"), s)   # sola
	for i in 3:
		ci.draw_line(c + Vector2(-0.5 + i * 0.9, -7.0 + i * 3.4) * s, c + Vector2(4.5 + i * 2.0, -6.0 + i * 3.4) * s,
			Color("ffd23f"), 1.8 * s, true)
	# asa batendo
	var wing := _smooth(c, s, [-4, -1, -9, -8 - flap, -18, -11 - flap, -15, -5 - flap * 0.5, -18, -3, -13, 0, -15, 4, -8, 4])
	_shape(ci, wing, Color.WHITE, s)
	ci.draw_line(c + Vector2(-6, 0) * s, c + Vector2(-14, -4.5 - flap * 0.5) * s, Color("a9c4e8"), 1.2 * s, true)
	ci.draw_line(c + Vector2(-6, 2) * s, c + Vector2(-13, 1) * s, Color("a9c4e8"), 1.2 * s, true)


static func _glove(ci: CanvasItem, c: Vector2, s: float) -> void:
	# punho (faixa branca)
	_shape(ci, _pts(c, s, [-9, 7, 7, 7, 8, 16, -10, 16]), Color("f4f1ea"), s)
	ci.draw_line(c + Vector2(-9.2, 11.5) * s, c + Vector2(7.2, 11.5) * s, Color("ff6b35"), 2.4 * s, true)
	# luva
	var mitt := _smooth(c, s, [-10, 8, -14, -2, -11, -12, -1, -16, 10, -13, 14, -4, 11, 5, 7, 8, -1, 8])
	_shape(ci, mitt, Color("d9381e"), s)
	_fill(ci, _smooth(c, s, [-9, 3, -11, -4, -8, -11, 0, -13.5, 8, -11, 11, -5, 8, 1, 0, 3]), Color("ff5a36"))
	# polegar
	var thumb := _smooth(c, s, [3, -4, 10, -3, 15, 2, 12, 7, 5, 6, 1, 1])
	_shape(ci, thumb, Color("f0482a"), s)
	_fill(ci, _ell(c + Vector2(-6, -8.5) * s, 3.8 * s, 2.2 * s, -0.7, 16), Color(1, 1, 1, 0.85))
	Art.circ(ci, c + Vector2(-9.2, -3.5) * s, 1.1 * s, Color(1, 1, 1, 0.7))
	ci.draw_polyline(_pts(c, s, [-7, 4.5, -3, 5.5, 1, 4.5]), Color("8c1f12"), 1.4 * s, true)


static func _crystal(ci: CanvasItem, c: Vector2, s: float, age: float) -> void:
	# lasquinhas laterais
	_shape(ci, _pts(c, s, [-15, 1, -10, -5, -6, 11, -11, 13]), Color("6fa4ff"), s)
	_shape(ci, _pts(c, s, [15, 3, 10, -3, 6, 12, 11, 13]), Color("3c68e0"), s)
	# cristal principal, em facetas
	var outline := _pts(c, s, [0, -18, 10, -8, 9, 9, 0, 17, -9, 9, -10, -8])
	_fill(ci, outline, Color("4d7cff"))
	_fill(ci, _pts(c, s, [0, -18, -10, -8, -4, -6]), Color("b9d6ff"))
	_fill(ci, _pts(c, s, [0, -18, -4, -6, 4, -6]), Color("e4f1ff"))
	_fill(ci, _pts(c, s, [0, -18, 4, -6, 10, -8]), Color("8bb4ff"))
	_fill(ci, _pts(c, s, [-10, -8, -4, -6, -4, 7, -9, 9]), Color("7aa6ff"))
	_fill(ci, _pts(c, s, [4, -6, 10, -8, 9, 9, 4, 7]), Color("2f55c8"))
	_fill(ci, _pts(c, s, [-4, 7, 4, 7, 0, 17]), Color("345fd4"))
	_fill(ci, _pts(c, s, [4, 7, 9, 9, 0, 17]), Color("233f9e"))
	_fill(ci, _pts(c, s, [-9, 9, -4, 7, 0, 17]), Color("5b8bff"))
	ci.draw_polyline(_pts(c, s, [-10, -8, -4, -6, 4, -6, 10, -8]), Color(1, 1, 1, 0.7), 1.0 * s, true)
	ci.draw_polyline(_pts(c, s, [-4, -6, -4, 7, 4, 7, 4, -6]), Color(1, 1, 1, 0.45), 1.0 * s, true)
	_edge(ci, outline, Art.INK, LINE * s)
	var t := fmod(age * 0.8, 1.0)
	Art.sparkle(ci, c + Vector2(-5, -8) * s, 6.0 * sin(t * PI) * s, Color.WHITE)


static func _bubble(ci: CanvasItem, c: Vector2, s: float, age: float) -> void:
	var r := (17.0 + sin(age * 4.0) * 0.6) * s
	Art.circ(ci, c, r, Color(0.45, 0.95, 0.85, 0.28))
	# escudo dentro da bolha
	var shield := _smooth(c, s, [0, -9, 4, -7.5, 8.5, -7, 7.5, 1, 4, 7, 0, 10, -4, 7, -7.5, 1, -8.5, -7, -4, -7.5])
	_shape(ci, shield, Color("23b894"), s)
	_fill(ci, _pts(c, s, [0, -6.5, -5.8, -4.8, -5, 1, 0, 6.8]), Color("7af0c8"))
	ci.draw_line(c + Vector2(2.6, -4.5) * s, c + Vector2(4.8, -4.2) * s, Color(1, 1, 1, 0.9), 1.8 * s, true)
	# película e reflexos
	ci.draw_arc(c, r, 0.0, TAU, 48, Art.INK, 1.6 * s, true)
	ci.draw_arc(c, r - 1.8 * s, 0.0, TAU, 48, Color("b8fff0"), 1.8 * s, true)
	ci.draw_arc(c, r - 3.6 * s, 0.2, 1.7, 16, Color(1.0, 0.55, 0.85, 0.8), 1.8 * s, true)
	ci.draw_arc(c, r - 4.2 * s, PI * 1.08, PI * 1.48, 14, Color(1, 1, 1, 0.95), 2.8 * s, true)
	Art.circ(ci, c + Vector2(-11.5, -0.5) * s, 1.3 * s, Color(1, 1, 1, 0.9))


## Chama em gota: base arredondada e ponta que balança.
static func _flame(base: Vector2, w: float, h: float, sway: float) -> PackedVector2Array:
	var tip := base + Vector2(sway, -h)
	var out := PackedVector2Array()
	for i in 9:   # lado esquerdo, subindo
		out.append((base + Vector2(-w * 0.6, 0)).bezier_interpolate(base + Vector2(-w * 1.3, -h * 0.35),
			base + Vector2(sway * 0.2 - w * 0.1, -h * 0.55), tip, i / 8.0))
	for i in range(1, 9):   # lado direito, descendo
		out.append(tip.bezier_interpolate(base + Vector2(sway * 0.5 + w * 0.5, -h * 0.5),
			base + Vector2(w * 1.3, -h * 0.3), base + Vector2(w * 0.6, 0), i / 8.0))
	out.append(base + Vector2(0, w * 0.45))
	return out


static func _orb(ci: CanvasItem, c: Vector2, s: float, age: float) -> void:
	Art.circ(ci, c, (25.0 + sin(age * 6.0) * 2.0) * s, Color(0.25, 0.6, 1.0, 0.18))
	# fogo azul atrás do vidro: três línguas grandes que tremulam
	var flames := [[-11.0, 6.0, 22.0, 0.0, 9.0], [11.0, 6.0, 23.0, 2.1, 9.0], [0.0, 9.0, 28.0, 4.2, 0.0]]   # x, largura, altura, fase, y
	for f in flames:
		var ph: float = age * 8.0 + f[3]
		var base := c + Vector2(f[0], f[4]) * s
		var h: float = (f[2] + sin(ph) * 3.0) * s
		var sway: float = (sin(ph * 0.7) * 3.5 + f[0] * 0.35) * s
		_fill(ci, _flame(base, f[1] * s, h, sway), Color(0.12, 0.4, 1.0, 0.95))
		_fill(ci, _flame(base, f[1] * 0.62 * s, h * 0.78, sway * 0.7), Color(0.35, 0.75, 1.0))
		_fill(ci, _flame(base, f[1] * 0.3 * s, h * 0.52, sway * 0.4), Color(0.88, 0.98, 1.0))
	# esfera de vidro
	var o := c + Vector2(0, 2) * s
	var r := 12.5 * s
	Art.circ(ci, o, r + LINE * s, Art.INK)
	Art.circ(ci, o, r, Color("123a9c"))
	Art.circ(ci, o + Vector2(0, 0.8) * s, r * 0.84, Color("1f63e0"))
	var inner := o + Vector2(sin(age * 5.0) * 1.2, 5.0) * s
	_fill(ci, _flame(inner, 4.5 * s, (12.0 + sin(age * 11.0) * 1.5) * s, sin(age * 7.0) * 2.5 * s), Color("5cc8ff"))
	_fill(ci, _flame(inner, 2.4 * s, 7.5 * s, sin(age * 7.0) * 1.5 * s), Color("effdff"))
	ci.draw_arc(o, r - 1.4 * s, 0.25, PI - 0.5, 18, Color(0.6, 0.9, 1.0, 0.85), 1.8 * s, true)
	ci.draw_arc(o, r - 3.0 * s, PI * 1.05, PI * 1.5, 12, Color(1, 1, 1, 0.95), 2.8 * s, true)
	Art.circ(ci, o + Vector2(-8.6, 1.6) * s, 1.2 * s, Color.WHITE)
	# brasas subindo
	for k in 3:
		var t := fmod(age * 0.9 + k / 3.0, 1.0)
		Art.sparkle(ci, c + Vector2((k - 1) * 11.0 + sin(age * 3.0 + k) * 3.0, -6.0 - t * 22.0) * s,
			3.5 * (1.0 - t) * s, Color(0.75, 0.95, 1.0))
