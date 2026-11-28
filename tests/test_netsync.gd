extends Node
## Teste da sincronização online sem rede (headless): em todos os mapas, com 2 CPUs e itens,
## fotografa a partida, empacota, desempacota e aplica de volta. Mostra o tamanho dos dados.

const NetSync := preload("res://scripts/netsync.gd")
const Stages := preload("res://scripts/stages.gd")


func _ready() -> void:
	Engine.time_scale = 4.0
	Engine.max_physics_steps_per_frame = 32
	var main = load("res://main.tscn").instantiate()
	add_child(main)
	await get_tree().physics_frame
	var worst := 0
	var worst_kbs := 0.0
	for s in Stages.count():
		main.mode = "versus"
		main.cfg_mode = 0
		main.entries = []
		for k in 2:
			main.entries.append({"kind": "cpu", "prefix": "", "label": "", "color": main.COLORS[k],
				"cursor": (s + k * 7) % 16, "locked": true, "level": 9})
		main.stage_sel = s + 1
		main._start_match()
		main.cheats_used = true
		main.items.timer = 0.1
		var sync := NetSync.new()
		var total := 0
		var packets := 0
		for i in 600:
			await get_tree().physics_frame
			if i % 2 != 0 or main.st != main.S.FIGHT:
				continue
			var b := NetSync.pack(sync.capture(main, packets % 60 == 0))
			total += b.size()
			worst = maxi(worst, b.size())
			packets += 1
			var back = NetSync.unpack(b)
			assert(back is Dictionary and back["f"].size() == 2)
		var kbs := total / 1024.0 / (maxi(packets, 1) / 30.0)
		worst_kbs = maxf(worst_kbs, kbs)
		# aplica uma foto completa num "convidado" (o próprio jogo, com os lutadores parados)
		var full = NetSync.unpack(NetSync.pack(sync.capture(main, true)))
		for f in main.fighters:
			f.puppet = true
			f.set_process(false)
			f.set_physics_process(false)
		main.stage.set_physics_process(false)
		main.items.set_physics_process(false)
		var client := NetSync.new()
		client.apply(main, full)
		for i in 4:
			await get_tree().process_frame
		client.reset()
		main.stage.set_physics_process(true)
		main.items.set_physics_process(true)
		print("mapa %2d %-22s %.0f KB/s" % [s, Stages.get_stage(s)["name"], kbs])
	print("maior foto: %d bytes   pior média: %.0f KB/s" % [worst, worst_kbs])
	print("== FIM")
	get_tree().quit()
