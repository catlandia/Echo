# Echo — main menu. First scene the user sees on launch.
# Three options: Play, Customize villagers, Quit. Designed minimal so the
# grand statement is "press play"; the visual polish is in the game itself.
extends Control


@onready var _btn_play: Button = $Center/VBox/Play
@onready var _btn_play_2d: Button = $Center/VBox/Play2D
@onready var _btn_customize: Button = $Center/VBox/Customize
@onready var _btn_quit: Button = $Center/VBox/Quit


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_btn_play.pressed.connect(_on_play)
	_btn_play_2d.pressed.connect(_on_play_2d)
	_btn_customize.pressed.connect(_on_customize)
	_btn_quit.pressed.connect(_on_quit)
	_btn_play.grab_focus()


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_ENTER, KEY_KP_ENTER:
				_on_play()
			KEY_2:
				_on_play_2d()
			KEY_C:
				_on_customize()
			KEY_Q, KEY_ESCAPE:
				_on_quit()


func _on_play() -> void:
	get_tree().change_scene_to_file("res://scenes/main.tscn")


func _on_play_2d() -> void:
	get_tree().change_scene_to_file("res://scenes/main_2d.tscn")


func _on_customize() -> void:
	get_tree().change_scene_to_file("res://scenes/customize.tscn")


func _on_quit() -> void:
	get_tree().quit()
