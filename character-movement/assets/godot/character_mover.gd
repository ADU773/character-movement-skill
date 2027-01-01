class_name CharacterMover
extends CharacterBody3D
## Body movement. Set wish_dir every frame and call press_jump / release_jump from input or AI code.

signal jumped
signal landed(impact_speed: float)

@export var max_speed := 5.5
@export var time_to_speed := 0.15
@export var time_to_stop := 0.1
@export var air_control := 0.4
@export var turn_rate := 14.0
@export_group("Jump")
@export var jump_height := 1.2
@export var time_to_apex := 0.35
@export var hang_speed := 1.0
@export var hang_scale := 0.5
@export var fall_scale := 1.8
@export var cut_scale := 2.5
@export var max_fall_speed := 30.0
@export var coyote_time := 0.1
@export var buffer_time := 0.1

var wish_dir := Vector3.ZERO ## World space, flat, length 0 to 1.
var warping := false
var _held := false
var _coyote := 0.0
var _buffer := 0.0
var _warp := {}


func _ready() -> void:
	floor_constant_speed = true # surface normal: same speed up and down slopes
	floor_snap_length = 0.3
	floor_max_angle = deg_to_rad(48)


func press_jump() -> void:
	_held = true
	_buffer = buffer_time


func release_jump() -> void:
	_held = false


func _physics_process(dt: float) -> void:
	if warping:
		_step_warp(dt)
		return
	var grounded := is_on_floor()
	_coyote = coyote_time if grounded else _coyote - dt
	_buffer -= dt

	var flat := Vector3(velocity.x, 0, velocity.z)
	var goal := wish_dir.limit_length() * max_speed
	var braking := goal.is_zero_approx() or flat.dot(goal) < 0
	var rate := max_speed / (time_to_stop if braking else time_to_speed)
	flat = flat.move_toward(goal, rate * (1.0 if grounded else air_control) * dt)
	velocity.x = flat.x
	velocity.z = flat.z

	var g := 2 * jump_height / time_to_apex ** 2
	if _buffer > 0 and _coyote > 0:
		velocity.y = sqrt(2 * g * jump_height - hang_speed ** 2 * (1 / hang_scale - 1))
		_buffer = 0
		_coyote = 0
		grounded = false
		jumped.emit()

	var fall := 0.0 if grounded else _gravity(g)
	velocity.y = maxf(velocity.y - fall * dt * 0.5, -max_fall_speed) # half before, half after: same height at any tick rate
	var impact := -velocity.y
	move_and_slide()
	if is_on_floor():
		if not grounded:
			landed.emit(impact)
	else:
		velocity.y -= fall * dt * 0.5

	if not wish_dir.is_zero_approx():
		var yaw := atan2(-wish_dir.x, -wish_dir.z) # Godot faces -Z
		rotation.y = lerp_angle(rotation.y, yaw, 1 - exp(-turn_rate * dt))


func _gravity(g: float) -> float:
	if velocity.y > hang_speed and not _held:
		return g * cut_scale
	if absf(velocity.y) <= hang_speed:
		return g * hang_scale
	return g * fall_scale if velocity.y < 0 else g


## Motion warping. Plays the root track of `anim` from start to end and lands exactly on `target`.
## Returns false when the clip would be stretched too far or the target is blocked. Play the clip only on true.
func start_warp(anim: Animation, root_track: int, start: float, end: float, target: Transform3D, max_stretch := 0.3) -> bool:
	var frame := global_basis.orthonormalized()
	var travel := frame * (anim.position_track_interpolate(root_track, end) - anim.position_track_interpolate(root_track, start))
	if ((target.origin - global_position) - travel).length() > travel.length() * max_stretch:
		return false
	if test_move(target.translated(Vector3.UP * 0.05), Vector3.ZERO):
		return false
	_warp = {anim = anim, track = root_track, t = start, end = end, target = target, frame = frame}
	warping = true
	return true


func cancel_warp() -> void:
	warping = false


func _step_warp(dt: float) -> void:
	var left: float = _warp.end - _warp.t
	var step := minf(dt, left)
	var now: Vector3 = _warp.frame * _warp.anim.position_track_interpolate(_warp.track, _warp.t)
	var next: Vector3 = _warp.frame * _warp.anim.position_track_interpolate(_warp.track, _warp.t + step)
	var last: Vector3 = _warp.frame * _warp.anim.position_track_interpolate(_warp.track, _warp.end)
	var part := step / maxf(left, 1e-6)
	var error: Vector3 = (_warp.target.origin - global_position) - (last - now)
	var move := (next - now) + error * part
	global_position += move
	global_basis = global_basis.orthonormalized().slerp(_warp.target.basis.orthonormalized(), part)
	velocity = move / maxf(step, 1e-6) # leave the warp with its own momentum
	_warp.t += step
	if left <= dt:
		warping = false
