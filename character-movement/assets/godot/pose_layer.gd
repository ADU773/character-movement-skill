class_name PoseLayer
extends SkeletonModifier3D
## Procedural pose on top of the clips. Make it the first modifier under the Skeleton3D.

@export var mover: CharacterMover
@export var animation_tree: AnimationTree
@export var seek_parameter := "parameters/Seek/seek_request" ## Locomotion clips use a 1 second custom timeline.
@export_flags_3d_physics var ground_mask := 1
@export_group("Gait")
@export var clip_speed := 4.0 ## Speed in m/s at which the locomotion clip does not slide.
@export var clip_stride := 2.6 ## Metres covered by one full cycle.
@export var contact_part := 0.4 ## Part of the cycle each foot is down: about 0.6 walking, 0.35 running.
@export var contact_start := Vector2(0.0, 0.5) ## Phase at which the left and right foot touch down.
@export_group("Body")
@export var max_lean := 14.0
@export var pelvis_yaw := 8.0
@export var max_dip := 0.3
@export var takeoff_dip := 0.08
@export_group("Bones")
@export var hips := "Hips"
@export var spine: PackedStringArray = ["Spine", "Chest"]
@export var head := "Head"
@export var left_leg: PackedStringArray = ["LeftUpperLeg", "LeftLowerLeg", "LeftFoot"]
@export var right_leg: PackedStringArray = ["RightUpperLeg", "RightLowerLeg", "RightFoot"]

const SPRING := 12.0

var phase := 0.0
var _stride := 1.0
var _dip := 0.0
var _dip_v := 0.0
var _drop := 0.0
var _lean := Vector3.ZERO
var _lean_v := Vector3.ZERO
var _last_velocity := Vector3.ZERO
var _last_position := Vector3.ZERO
var _legs: Array[Leg] = []
var _spine: Array[int] = []
var _hips := -1
var _head := -1


class Leg:
	var bones: Array[int] = []
	var offset := Vector3.ZERO
	var anchor := Vector3.ZERO
	var locked := false
	var was_contact := false
	var height := 0.0
	var normal := Vector3.UP

	## Foot locking: returns the world position the foot should be shown at.
	func lock(foot: Vector3, contact: bool, dt: float) -> Vector3:
		if contact and not was_contact:
			locked = true
			anchor = foot + offset
		if locked and (not contact or anchor.distance_to(foot) > 0.25):
			locked = false
		offset = anchor - foot if locked else offset * exp(-20 * dt)
		was_contact = contact
		return foot + offset


func _ready() -> void:
	process_priority = -1 # set the phase before the AnimationTree samples it
	var skeleton := get_skeleton()
	_hips = skeleton.find_bone(hips)
	_head = skeleton.find_bone(head)
	for bone in spine:
		_spine.append(skeleton.find_bone(bone))
	for names in [left_leg, right_leg]:
		var leg := Leg.new()
		for bone in names:
			leg.bones.append(skeleton.find_bone(bone))
		_legs.append(leg)
	if _hips < 0 or _head < 0 or _spine.has(-1) or _legs[0].bones.has(-1) or _legs[1].bones.has(-1):
		push_warning("PoseLayer: bone names do not match the skeleton, layer disabled")
		active = false
		return
	mover.jumped.connect(func(): kick(takeoff_dip))
	mover.landed.connect(func(speed: float): kick(clampf((speed - 2) / 10, 0, 1) * max_dip))
	reset()


## Call after a teleport, respawn or long time off screen.
func reset() -> void:
	_dip = 0
	_dip_v = 0
	_drop = 0
	_lean = Vector3.ZERO
	_lean_v = Vector3.ZERO
	_last_velocity = mover.velocity
	_last_position = mover.global_position
	for leg in _legs:
		leg.offset = Vector3.ZERO
		leg.locked = false
		leg.was_contact = false
		leg.height = 0
		leg.normal = Vector3.UP


## Anticipation and landing recovery: dip the pelvis by `amount` metres, then recover.
func kick(amount: float) -> void:
	_dip_v = -amount * SPRING * exp(1)


func _process(dt: float) -> void:
	var speed := Vector2(mover.velocity.x, mover.velocity.z).length()
	_stride = lerpf(1.0, clampf(speed / clip_speed, 0.75, 1.25), clampf(speed, 0, 1))
	if mover.is_on_floor():
		phase = fposmod(phase + speed * dt / (clip_stride * _stride), 1.0)
	if animation_tree:
		animation_tree.set(seek_parameter, phase)


func _process_modification_with_delta(dt: float) -> void:
	if dt <= 0:
		return
	var skeleton := get_skeleton()
	var world := skeleton.global_transform
	var to_local := world.affine_inverse()
	var velocity := Vector3(mover.velocity.x, 0, mover.velocity.z)
	var speed := velocity.length()
	var grounded := mover.is_on_floor() and not mover.warping
	if mover.global_position.distance_to(_last_position) > 1.0 + mover.velocity.length() * dt * 2:
		reset()
	_last_position = mover.global_position

	# 1. Feet in world space, read before the pelvis moves.
	var feet: Array[Transform3D] = []
	var hip_centre := world * skeleton.get_bone_global_pose(_hips).origin
	for i in 2:
		var leg := _legs[i]
		var foot := world * skeleton.get_bone_global_pose(leg.bones[2])
		if speed > 0.1 and grounded:
			var forward := velocity / speed
			foot.origin += forward * forward.dot(foot.origin - hip_centre) * (_stride - 1)
		_find_ground(leg, foot.origin, grounded, dt)
		foot.origin.y += leg.height
		var contact := grounded and (speed < 0.1 or fposmod(phase - contact_start[i], 1.0) < contact_part)
		foot.origin = leg.lock(foot.origin, contact, dt)
		foot.basis = Basis(Quaternion(Vector3.UP, leg.normal)) * foot.basis
		feet.append(foot)

	# 2. Pelvis and spine.
	var spring := _spring(_dip, _dip_v, 0.0, SPRING, dt)
	_dip = spring[0]
	_dip_v = spring[1]
	var drop := 0.0
	for i in 2:
		drop = minf(drop, _reach_drop(skeleton, _legs[i], feet[i].origin))
	_drop = _damp(_drop, drop, 25, dt)
	var acceleration := (velocity - _last_velocity) / dt
	_last_velocity = velocity
	var goal := acceleration / 9.8 * 0.5
	goal = goal.limit_length(tan(deg_to_rad(max_lean)))
	spring = _spring(_lean, _lean_v, goal if grounded else Vector3.ZERO, 10.0, dt)
	_lean = spring[0]
	_lean_v = spring[1]
	var base := mover.global_position
	var half_lean := _lean_rotation(atan(_lean.length()) * 0.5)
	var yaw := deg_to_rad(pelvis_yaw) * clampf(speed / mover.max_speed, 0, 1) * sin(TAU * phase) if grounded else 0.0

	var pelvis := world * skeleton.get_bone_global_pose(_hips)
	pelvis.origin = base + half_lean * (pelvis.origin - base) + Vector3.UP * (_dip + _drop)
	pelvis.basis = Basis(half_lean * Quaternion(Vector3.UP, yaw)) * pelvis.basis
	skeleton.set_bone_global_pose(_hips, to_local * pelvis)
	var share := 1.0 / _spine.size()
	for bone in _spine:
		_turn(skeleton, bone, Quaternion.IDENTITY.slerp(half_lean, share) * Quaternion(Vector3.UP, -2 * yaw * share))
	_turn(skeleton, _head, Quaternion(Vector3.UP, yaw) * half_lean.inverse())

	# 3. Legs last, so the feet stay where step 1 put them.
	for i in 2:
		_solve_leg(skeleton, _legs[i].bones, feet[i])


func _find_ground(leg: Leg, foot: Vector3, grounded: bool, dt: float) -> void:
	var height := 0.0
	var normal := Vector3.UP
	if grounded:
		var from := Vector3(foot.x, mover.global_position.y + 0.5, foot.z)
		var query := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN, ground_mask, [mover.get_rid()])
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		if hit:
			height = hit.position.y - mover.global_position.y
			normal = hit.normal
			if normal.angle_to(Vector3.UP) > deg_to_rad(30):
				normal = Vector3.UP.slerp(normal, deg_to_rad(30) / normal.angle_to(Vector3.UP))
	leg.height = _damp(leg.height, height, 25, dt)
	leg.normal = leg.normal.lerp(normal, 1 - exp(-15 * dt)).normalized()


## How far the pelvis must sink so that a leg can reach its planted foot.
func _reach_drop(skeleton: Skeleton3D, leg: Leg, foot: Vector3) -> float:
	if not leg.was_contact:
		return 0.0
	var hip := skeleton.global_transform * skeleton.get_bone_global_pose(leg.bones[0]).origin
	var knee := skeleton.global_transform * skeleton.get_bone_global_pose(leg.bones[1]).origin
	var ankle := skeleton.global_transform * skeleton.get_bone_global_pose(leg.bones[2]).origin
	var reach := (hip.distance_to(knee) + knee.distance_to(ankle)) * 0.995
	var side := Vector2(foot.x - hip.x, foot.z - hip.z).length()
	return clampf(foot.y + sqrt(maxf(0, reach * reach - side * side)) - hip.y, -max_dip, 0)


func _solve_leg(skeleton: Skeleton3D, bones: Array[int], foot_world: Transform3D) -> void:
	var foot := skeleton.global_transform.affine_inverse() * foot_world
	var a := skeleton.get_bone_global_pose(bones[0])
	var b := skeleton.get_bone_global_pose(bones[1])
	var c := skeleton.get_bone_global_pose(bones[2])
	var upper := a.origin.distance_to(b.origin)
	var lower := b.origin.distance_to(c.origin)
	var to := foot.origin - a.origin
	var axis := to.normalized()
	var length := clampf(to.length(), absf(upper - lower) + 1e-4, (upper + lower) * 0.999)
	var pole := b.origin - (a.origin + c.origin) * 0.5 # keep the bend the clip already has
	if pole.length() < 0.01:
		pole = skeleton.global_basis.inverse() * -mover.global_basis.z
	pole = (pole - axis * pole.dot(axis)).normalized()
	var along := (upper * upper - lower * lower + length * length) / (2 * length)
	var knee := a.origin + axis * along + pole * sqrt(maxf(0, upper * upper - along * along))
	var ankle := a.origin + axis * length
	a.basis = Basis(Quaternion((b.origin - a.origin).normalized(), (knee - a.origin).normalized())) * a.basis
	skeleton.set_bone_global_pose(bones[0], a)
	b = skeleton.get_bone_global_pose(bones[1])
	c = skeleton.get_bone_global_pose(bones[2])
	b.basis = Basis(Quaternion((c.origin - b.origin).normalized(), (ankle - b.origin).normalized())) * b.basis
	skeleton.set_bone_global_pose(bones[1], b)
	skeleton.set_bone_global_pose(bones[2], Transform3D(foot.basis, ankle))


## Kinetic chain: call from a modifier placed after this one. `curve` is a Curve of 0..1 over the swing,
## bones run from hips to hand, and the hand peaks exactly where the curve does.
static func apply_chain(skeleton: Skeleton3D, bones: Array[int], axis: Vector3, degrees: PackedFloat32Array, curve: Curve, t: float, duration: float, delay := 0.025) -> void:
	for i in bones.size():
		var joint_time := t + (bones.size() - 1 - i) * delay
		var angle := deg_to_rad(degrees[i]) * curve.sample_baked(clampf(joint_time / duration, 0, 1))
		skeleton.set_bone_pose_rotation(bones[i], skeleton.get_bone_pose_rotation(bones[i]) * Quaternion(axis, angle))


func _lean_rotation(angle: float) -> Quaternion:
	if _lean.length() < 1e-4:
		return Quaternion.IDENTITY
	return Quaternion(Vector3.UP.cross(_lean).normalized(), angle) # tilts up towards the acceleration


func _turn(skeleton: Skeleton3D, bone: int, rotation_world: Quaternion) -> void:
	var pose := skeleton.get_bone_global_pose(bone)
	var q := skeleton.global_basis.get_rotation_quaternion()
	pose.basis = Basis(q.inverse() * rotation_world * q) * pose.basis
	skeleton.set_bone_global_pose(bone, pose)


static func _damp(x: float, target: float, rate: float, dt: float) -> float:
	return target + (x - target) * exp(-rate * dt)


static func _spring(x: Variant, v: Variant, target: Variant, omega: float, dt: float) -> Array:
	var d: Variant = x - target
	var j: Variant = (v + omega * d) * dt
	var k := exp(-omega * dt)
	return [target + (d + j) * k, (v - omega * j) * k]
