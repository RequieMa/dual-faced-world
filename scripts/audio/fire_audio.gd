extends Node
## Procedural campfire audio: brown-noise roar + random crackle pops, level driven by the fire's
## light output (the reference couples its sound to the extracted light intensity).

var energy := 0.6
var player: AudioStreamPlayer
var _playback: AudioStreamGeneratorPlayback
var _brown := 0.0
var _crackle := 0.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.seed = 20261129
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = 22050.0
	gen.buffer_length = 0.12
	player = AudioStreamPlayer.new()
	player.stream = gen
	player.volume_db = -14.0
	add_child(player)
	player.play()
	_playback = player.get_stream_playback() as AudioStreamGeneratorPlayback


func set_energy(value: float) -> void:
	energy = clampf(value, 0.0, 1.0)


func _process(_delta: float) -> void:
	if _playback == null:
		return
	var frames := _playback.get_frames_available()
	if frames <= 0:
		return
	var buf := PackedVector2Array()
	buf.resize(frames)
	var loud := 0.35 + 0.65 * energy
	for i in frames:
		_brown = clampf(_brown * 0.994 + _rng.randf_range(-1.0, 1.0) * 0.03, -1.0, 1.0)
		if _rng.randf() < 0.0009 * loud:
			_crackle = _rng.randf_range(0.25, 1.0)
		_crackle *= 0.87
		var s := _brown * (0.16 + 0.22 * energy) + _crackle * 0.3
		s = clampf(s, -1.0, 1.0)
		buf[i] = Vector2(s, s)
	_playback.push_buffer(buf)
