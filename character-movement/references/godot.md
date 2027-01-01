# Godot 4

Copy the scripts from `assets/godot/` into the project, then fit them to its rig and input. They need Godot 4.5 or later. They were run headless in Godot 4.8 on a test rig at 30, 60 and 144 ticks per second; other versions are untested.

| Script | Attach to | Covers |
|---|---|---|
| `character_mover.gd` | `CharacterBody3D` | acceleration, hang time, surface normal (body), motion warping |
| `pose_layer.gd` | first modifier under `Skeleton3D` | gait, stride warping, foot locking, surface normal (feet), anticipation, landing recovery, counter rotation, additive lean, kinetic chain |
| `active_ragdoll.gd` | modifier just before `PhysicalBoneSimulator3D` | active ragdoll |

## Scene layout

Modifiers run from top to bottom, so this order is the frame order:

```
CharacterMover (CharacterBody3D, origin at the feet)
├── CollisionShape3D
├── AnimationTree
└── Model/Skeleton3D
    ├── PoseLayer
    ├── TwoBoneIK3D               hand IK
    ├── SpringBoneSimulator3D     overlapping action
    ├── ActiveRagdoll
    └── PhysicalBoneSimulator3D
```

Drive the mover from a small input script, or from AI:

```gdscript
func _physics_process(_dt: float) -> void:
	var stick := Input.get_vector("left", "right", "forward", "back")
	mover.wish_dir = Basis(Vector3.UP, camera.global_rotation.y) * Vector3(stick.x, 0, stick.y)

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("jump"): mover.press_jump()
	if event.is_action_released("jump"): mover.release_jump()
```

## All 15 techniques

| Technique | In Godot |
|---|---|
| Initialisation | `PoseLayer._ready` caches bones and switches itself off when names do not match. Call `reset()` after a teleport. |
| Gait | In the `AnimationTree`, put a `TimeSeek` node called `Seek` after a `BlendSpace1D` of idle, walk and run. Give each locomotion clip a custom timeline of 1 second with stretching on, so that `PoseLayer.phase` can drive it. Align the clips so that the left foot lands at phase 0. |
| Stride warping | `PoseLayer`. Measure `clip_speed` and `clip_stride` from the clip. |
| Foot locking | `PoseLayer`. Set `contact_part` and `contact_start` to match the clip. |
| Counter rotation | `pelvis_yaw`. Set it to 0 if the clip already has it. |
| Overlapping action | `SpringBoneSimulator3D` for hair, tails and cloth strips. |
| Additive lean | `max_lean` |
| Anticipation | `takeoff_dip` for jumps; authored wind-ups for attacks. |
| Hang time | `hang_speed` and `hang_scale` on the mover. |
| Landing recovery | `max_dip` |
| Motion warping | `start_warp` with the clip's root position track. |
| Surface normal | `floor_constant_speed` and `floor_snap_length` for the body, `PoseLayer` for the feet. |
| Hand IK | `TwoBoneIK3D` (4.6 and later). Parent the target node to the held object and tween `influence`. |
| Kinetic chain | `PoseLayer.apply_chain` from a modifier placed after `PoseLayer`. |
| Active ragdoll | `ActiveRagdoll.hit(bones, struck, impulse)` |

## Traps

- Godot characters face -Z but many models face +Z. Turn the model node, not the body.
- `get_bone_global_pose` is in skeleton space, not world space.
- Modifier results are discarded each frame, so read the final pose from a modifier at the end of the list, not from `_process`.
- `apply_central_impulse` on a `PhysicalBone3D` is lost when `linear_velocity` is set in the same tick. Change `linear_velocity` instead.
- Create a `PhysicalBone3D` for the hips even when only the upper body goes loose. Without it the chain has nothing to hang from and falls.
- `SkeletonIK3D` is deprecated.
- Turn on physics interpolation in the project settings, or movement stutters when the display is faster than the physics rate.
