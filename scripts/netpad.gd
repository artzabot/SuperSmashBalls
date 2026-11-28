extends RefCounted
## Controle "virtual" usado nas partidas online: o host lê daqui os botões de cada lutador.
## As entradas são uma máscara de bits (uma por ação de Inputs.ACTIONS).

var held: Dictionary = {}
var just: Dictionary = {}
var _queue: Array = []
var _mask := 0


## Botões apertados agora no dispositivo dado; "" = qualquer teclado ou controle deste aparelho.
static func read_local(device := "") -> int:
	var m := 0
	for i in Inputs.ACTIONS.size():
		var a: String = Inputs.ACTIONS[i]
		for pf in (Inputs.prefixes if device == "" else [device]):
			if Input.is_action_pressed(pf + "_" + a) or Input.is_action_just_pressed(pf + "_" + a):
				m |= 1 << i
				break
	return m


## Guarda uma mudança recebida; tick() aplica uma por quadro de física (um toque curto não se perde).
func push(mask: int) -> void:
	_queue.append(mask)


func tick() -> void:
	var next := _mask
	if not _queue.is_empty():
		next = _queue.pop_front()
		while _queue.size() > 6:   # atrasou demais: pula as mais antigas
			next = _queue.pop_front()
	for i in Inputs.ACTIONS.size():
		var a: String = Inputs.ACTIONS[i]
		var on := (next & (1 << i)) != 0
		just[a] = on and (_mask & (1 << i)) == 0
		held[a] = on
	_mask = next
