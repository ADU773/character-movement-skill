class_name ActiveRagdoll
extends SkeletonModifier3D
## Drives simulated PhysicalBone3D bodies towards the animated pose.
## Drives position as well as rotation: rotation alone cannot hold a torso up against gravity.
## Needs a PhysicalBone3D on the parent of the simulated bones (usually the hips) to hang from.
## Place after the pose and IK modifiers and directly before the PhysicalBoneSimulator3D.

@export var simulator: PhysicalBoneSimulator3D
@export_range(0, 30) var stiffness := 18.0 ## Stable up to 0.5 * physics ticks per second.
@export var recovery_time := 0.5

var _targets := {}
var _previous := {}
var _strength := {}


## Upper body bones for light hits, an empty list for a full knockdown. `strength` 0 is limp, 1 is fully driven.
func hit(bones: Array[StringName], struck: PhysicalBone3D, impulse: Vector3, strength := 0.2) -> void:
	_strength.clear()
	_previous.clear()
	for body in _bodies():
		_strength[body] = strength
	simulator.physical_bones_start_simulation(bones)
	struck.linear_velocity += impulse / struck.mass # apply_central_impulse would be overwritten by the motors this tick


func stop() -> void:
	simulator.physical_bones_stop_simulation()


func _process_modification_with_delta(_dt: float) -> void:
	var skeleton := get_skeleton()
	for body in _bodies():
		_targets[body] = skeleton.global_transform * skeleton.get_bone_global_pose(body.get_bone_id()) * body.body_offset


func _physics_process(dt: float) -> void:
	if not simulator.is_simulating_physics():
		return
	for body in _bodies():
		if not body.is_simulating_physics() or not _targets.has(body):
			continue
		_strength[body] = minf(1.0, _strength.get(body, 1.0) + dt / recovery_time)
		var omega: float = stiffness * _strength[body]
		var target: Transform3D = _targets[body]
		var target_velocity: Vector3 = (target.origin - _previous.get(body, target).origin) / dt
		_previous[body] = target
		body.linear_velocity += ((target.origin - body.global_position) * omega * omega + (target_velocity - body.linear_velocity) * 2 * omega) * dt
		var error := target.basis.get_rotation_quaternion() * body.global_basis.get_rotation_quaternion().inverse()
		if error.w < 0:
			error = -error # shortest way round
		var turn := error.get_axis() * error.get_angle() if error.get_angle() > 1e-4 else Vector3.ZERO
		body.angular_velocity += (turn * omega * omega - body.angular_velocity * 2 * omega) * dt


func _bodies() -> Array[PhysicalBone3D]:
	var found: Array[PhysicalBone3D] = []
	for child in simulator.get_children():
		if child is PhysicalBone3D:
			found.append(child)
	return found
