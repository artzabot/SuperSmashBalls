extends SceneTree
## Teste do endereço do servidor (headless): Godot --headless --path . -s res://tests/test_url.gd

const NetScript := preload("res://scripts/net.gd")


func _init() -> void:
	var host := "wss://super-smash-balls.onrender.com"
	var cases := {
		host: host,
		"https://super-smash-balls.onrender.com/": host,
		"  super-smash-balls.onrender.com ": host,
		"`wss://super-smash-balls.onrender.com`": host,
		"ws://localhost:8080": "ws://localhost:8080",
		"ws://192.168.0.10:8080": "ws://192.168.0.10:8080",
		"ws:／／localhost:8080": "ws://localhost:8080",
		"endereco ruim": "",
		"AB2CD": "",
		"wss://ws:x": "",
		"": "",
	}
	var fails := 0
	for text in cases:
		var got: String = NetScript.clean_url(text)
		if got != cases[text]:
			fails += 1
			print("ERRO '%s' -> '%s' (esperado '%s')" % [text, got, cases[text]])
	print("OK: endereços do servidor" if fails == 0 else "FALHOU (%d)" % fails)
	quit(0 if fails == 0 else 1)
