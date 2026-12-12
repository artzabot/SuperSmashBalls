extends Node2D
# Captura (precisa de janela): todos os itens ampliados e em tamanho de jogo. Uso: -- <pasta de saída>

const ItemArt := preload("res://scripts/item_art.gd")
const Art := preload("res://scripts/art.gd")
const IDS := ["spikeball", "bomb", "mine", "heal", "star", "speed", "power", "mana", "bubble", "orb"]


func _draw() -> void:
	draw_rect(Rect2(0, 0, 1280, 720), Color("5b7fa8"))
	draw_rect(Rect2(0, 560, 1280, 160), Color("c4553a"))
	for i in IDS.size():
		var c := Vector2(130 + (i % 5) * 255, 140 + (i / 5) * 250)
		Art.circ(self, c, 100.0, Color(1, 1, 1, 0.14))
		ItemArt.draw(self, IDS[i], c, 0.3, 4.8)
		ItemArt.draw(self, IDS[i], Vector2(130 + i * 112, 620), 0.3, 1.25)


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	queue_redraw()
	for i in 4:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(String(args[0]).path_join("itens.png"))
	get_tree().quit()
