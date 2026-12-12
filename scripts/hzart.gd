extends RefCounted
## Pincéis dos perigos dos mapas: contorno escuro, volume, brilho, líquidos, feixes, raios e chamas.
## Tudo usa as primitivas em lote de art.gd (leve também na versão web).

const Art := preload("res://scripts/art.gd")
const INK := Color("1c1430")


## Polígono com contorno escuro.
static func opoly(ci: CanvasItem, pts: PackedVector2Array, fill: Color, w := 3.0, line := INK) -> void:
	Art.poly(ci, pts, fill)
	var c := pts.duplicate()
	c.append(pts[0])
	Art.polyline(ci, c, Color(line, line.a * fill.a), w)


static func ocirc(ci: CanvasItem, p: Vector2, r: float, fill: Color, w := 3.0) -> void:
	Art.circ(ci, p, r + w, Color(INK, fill.a))
	Art.circ(ci, p, r, fill)


## Esfera com volume: sombra embaixo e reflexo em cima.
static func ball(ci: CanvasItem, p: Vector2, r: float, col: Color, w := 3.0) -> void:
	Art.circ(ci, p, r + w, Color(INK, col.a))
	Art.circ(ci, p, r, col.darkened(0.35))
	Art.circ(ci, p + Vector2(-r * 0.1, -r * 0.12), r * 0.84, col)
	Art.circ(ci, p + Vector2(-r * 0.24, -r * 0.28), r * 0.52, col.lightened(0.18))
	Art.circ(ci, p + Vector2(-r * 0.36, -r * 0.42), r * 0.2, Color(1, 1, 1, 0.85 * col.a))


static func glow(ci: CanvasItem, p: Vector2, r: float, col: Color) -> void:
	for i in 4:
		Art.circ(ci, p, r * (1.0 - i * 0.2), Color(col, col.a * 0.28))


static func vgrad(ci: CanvasItem, r: Rect2, top: Color, bottom: Color) -> void:
	Art.grad_quad(ci, PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end,
		Vector2(r.position.x, r.end.y)]), PackedColorArray([top, top, bottom, bottom]))


static func hgrad(ci: CanvasItem, r: Rect2, left: Color, right: Color) -> void:
	Art.grad_quad(ci, PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end,
		Vector2(r.position.x, r.end.y)]), PackedColorArray([left, right, right, left]))


## Cilindro de metal visto de frente (claro no meio, escuro nas bordas).
static func tube(ci: CanvasItem, r: Rect2, col: Color, vertical := true) -> void:
	var hi := col.lightened(0.35)
	var lo := col.darkened(0.35)
	if vertical:
		hgrad(ci, Rect2(r.position, Vector2(r.size.x * 0.35, r.size.y)), lo, hi)
		hgrad(ci, Rect2(r.position + Vector2(r.size.x * 0.35, 0), Vector2(r.size.x * 0.65, r.size.y)), hi, lo)
	else:
		vgrad(ci, Rect2(r.position, Vector2(r.size.x, r.size.y * 0.35)), lo, hi)
		vgrad(ci, Rect2(r.position + Vector2(0, r.size.y * 0.35), Vector2(r.size.x, r.size.y * 0.65)), hi, lo)
	Art.polyline(ci, PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end,
		Vector2(r.position.x, r.end.y), r.position]), INK, 3.0)


static func bolt_head(ci: CanvasItem, p: Vector2, r := 3.5) -> void:
	Art.circ(ci, p, r + 1.5, INK)
	Art.circ(ci, p, r, Color("b8c2d2"))
	Art.circ(ci, p + Vector2(-r * 0.3, -r * 0.3), r * 0.4, Color.WHITE)


## Faixa zebrada amarela/preta dentro de um retângulo.
static func stripes(ci: CanvasItem, r: Rect2) -> void:
	Art.fill_rect(ci, r, Color("f4c33a"))
	var h := r.size.y
	var x := r.position.x
	while x < r.end.x:
		var a := minf(x + 9.0, r.end.x)
		Art.poly(ci, PackedVector2Array([Vector2(x, r.end.y), Vector2(a, r.end.y),
			Vector2(minf(a + h, r.end.x), r.position.y), Vector2(minf(x + h, r.end.x), r.position.y)]), INK)
		x += 20.0
	Art.polyline(ci, PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end,
		Vector2(r.position.x, r.end.y), r.position]), INK, 2.5)


## Espinho metálico de duas faces, com contorno.
static func spike(ci: CanvasItem, base: Vector2, tip: Vector2, half: float, col := Color("dbe4ef")) -> void:
	var side := (tip - base).orthogonal().normalized() * half
	Art.poly(ci, PackedVector2Array([base + side, tip, base]), col.darkened(0.28))
	Art.poly(ci, PackedVector2Array([base, tip, base - side]), col)
	Art.polyline(ci, PackedVector2Array([base + side, tip, base - side]), INK, 2.5)
	Art.polyline(ci, PackedVector2Array([base - side * 0.55, base.lerp(tip, 0.7)]), Color(1, 1, 1, 0.8), 1.5)


## Líquido (água, lava, ácido): degradê, onda dupla, linha de espuma e bolhas que estouram.
static func liquid(ci: CanvasItem, x0: float, x1: float, level: float, t: float, top: Color, deep: Color,
		foam: Color, bubble: Color, amp := 5.0, bottom := 760.0) -> void:
	var n := maxi(int((x1 - x0) / 28.0), 3)
	var step := (x1 - x0) / n
	var pts := PackedVector2Array()
	for i in n + 1:
		var x := x0 + i * step
		pts.append(Vector2(x, level + sin(x * 0.035 + t * 2.6) * amp + sin(x * 0.081 - t * 1.7) * amp * 0.45))
	for i in n:
		var a := pts[i]
		var b := pts[i + 1]
		var am := Vector2(a.x, level + 46.0)
		var bm := Vector2(b.x, level + 46.0)
		Art.grad_quad(ci, PackedVector2Array([a, b, bm, am]), PackedColorArray([top, top, top.lerp(deep, 0.6), top.lerp(deep, 0.6)]))
		Art.grad_quad(ci, PackedVector2Array([am, bm, Vector2(b.x, bottom), Vector2(a.x, bottom)]),
			PackedColorArray([top.lerp(deep, 0.6), top.lerp(deep, 0.6), deep, deep]))
	var under := PackedVector2Array()
	for p in pts:
		under.append(p + Vector2(0, 8.0))
	Art.polyline(ci, under, Color(foam, 0.35 * foam.a), 6.0)
	Art.polyline(ci, pts, foam, 4.0)
	var w := x1 - x0
	for i in maxi(int(w / 80.0), 2):
		var k := fposmod(t * (0.45 + fposmod(i * 0.37, 0.5)) + i * 0.61, 1.0)
		var bx := x0 + fposmod(i * 131.0, maxf(w - 20.0, 1.0)) + 10.0
		var br := 3.0 + fposmod(i * 5.3, 6.0)
		if k < 0.82:
			var by := level + 60.0 * (1.0 - k / 0.82) + 4.0
			Art.circ(ci, Vector2(bx, by), br, Color(bubble, 0.55 * bubble.a))
			Art.circ(ci, Vector2(bx - br * 0.3, by - br * 0.3), br * 0.35, Color(1, 1, 1, 0.7))
		else:
			var q := (k - 0.82) / 0.18
			Art.arc(ci, Vector2(bx, level), br + q * 9.0, PI, TAU, 8, Color(foam, 1.0 - q), 2.0)


## Feixe de energia: halo em degradê + núcleo claro.
static func beam(ci: CanvasItem, a: Vector2, b: Vector2, wa: float, wb: float, col: Color, core := Color.WHITE) -> void:
	var s := (b - a).orthogonal().normalized()
	var c0 := Color(col, 0.0)
	var c1 := Color(col, 0.75)
	for side in [1.0, -1.0]:
		Art.grad_quad(ci, PackedVector2Array([a, b, b + s * side * wb, a + s * side * wa]),
			PackedColorArray([c1, c1, c0, c0]))
		Art.grad_quad(ci, PackedVector2Array([a, b, b + s * side * wb * 0.5, a + s * side * wa * 0.5]),
			PackedColorArray([Color(col, 0.95), Color(col, 0.95), Color(col, 0.7), Color(col, 0.7)]))
	Art.grad_quad(ci, PackedVector2Array([a + s * wa * 0.17, b + s * wb * 0.17, b - s * wb * 0.17, a - s * wa * 0.17]),
		PackedColorArray([core, core, core, core]))


## Raio em zigue-zague com galhos. `seedv` muda o desenho.
static func lightning(ci: CanvasItem, a: Vector2, b: Vector2, seedv: float, w: float, col: Color, jag := 18.0,
		branches := true) -> void:
	var n := maxi(int(a.distance_to(b) / 26.0), 3)
	var side := (b - a).orthogonal().normalized()
	var pts := PackedVector2Array([a])
	for i in range(1, n):
		var off := sin(seedv * 13.7 + i * 12.9898) * jag
		pts.append(a.lerp(b, float(i) / n) + side * off)
	pts.append(b)
	Art.polyline(ci, pts, Color(col, 0.22), w * 4.0)
	Art.polyline(ci, pts, col, w * 1.8)
	Art.polyline(ci, pts, Color.WHITE, w * 0.7)
	if branches:
		for i in range(2, n - 1, 3):
			var p := pts[i]
			var dir := 1.0 if int(i + seedv) % 2 == 0 else -1.0
			var q := p + side * dir * 30.0 + (b - a).normalized() * 22.0
			var m := p.lerp(q, 0.5) - side * dir * 8.0
			Art.polyline(ci, PackedVector2Array([p, m, q]), Color(col, 0.9), maxf(w * 0.7, 1.5))


## Língua de fogo apontando para `dir` (três camadas).
static func flame(ci: CanvasItem, base: Vector2, dir: Vector2, w: float, h: float, t: float, a := 1.0) -> void:
	var d := dir.normalized()
	var s := d.orthogonal()
	var layers := [[1.0, Color("e2431c")], [0.7, Color("ff9a2a")], [0.42, Color("ffe36a")]]
	for l in layers:
		var k: float = l[0]
		var wob := sin(t * 17.0 + k * 9.0 + base.x * 0.1) * w * 0.3
		var wob2 := sin(t * 23.0 + k * 5.0) * w * 0.22
		Art.poly(ci, PackedVector2Array([base + s * w * k, base + d * h * k * 0.45 + s * (w * k * 0.75 + wob2),
			base + d * h * k + s * wob, base + d * h * k * 0.5 - s * (w * k * 0.55 - wob2), base - s * w * k,
			base - d * w * k * 0.7]), Color(l[1], a))


## Nuvem fofa e escura, com a barriga mais clara.
static func cloud(ci: CanvasItem, p: Vector2, s: float, col: Color) -> void:
	var puffs := [[-46.0, 8.0, 28.0], [-18.0, -10.0, 38.0], [22.0, -4.0, 34.0], [50.0, 10.0, 24.0], [4.0, 14.0, 32.0]]
	for q in puffs:
		Art.circ(ci, p + Vector2(q[0], q[1]) * s, q[2] * s + 3.0, col.lightened(0.16))
	for q in puffs:
		Art.circ(ci, p + Vector2(q[0], q[1] - 5.0) * s, q[2] * s, col)
	for q in puffs:
		Art.circ(ci, p + Vector2(q[0] - 4.0, q[1] - 12.0) * s, q[2] * s * 0.6, col.darkened(0.22))


## Pedregulho irregular com crateras.
static func boulder(ci: CanvasItem, p: Vector2, r: float, rot: float, col: Color) -> void:
	var pts := PackedVector2Array()
	for k in 11:
		var a := rot + k * TAU / 11.0
		pts.append(p + Vector2(cos(a), sin(a)) * r * (1.0 + 0.16 * sin(k * 4.7)))
	opoly(ci, pts, col.darkened(0.3))
	var inner := PackedVector2Array()
	for q in pts:
		inner.append(p + Vector2(-r * 0.12, -r * 0.14) + (q - p) * 0.76)
	Art.poly(ci, inner, col)
	for k in 3:
		var a := rot + 0.7 + k * TAU / 3.0
		var c := p + Vector2(cos(a), sin(a)) * r * 0.45
		Art.circ(ci, c, r * (0.2 - k * 0.04), col.darkened(0.45))
		Art.circ(ci, c + Vector2(1.0, 1.5), r * (0.13 - k * 0.025), col.darkened(0.15))
