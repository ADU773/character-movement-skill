# Unreal Engine 5

Unreal already ships most of these techniques. Use its nodes for the pose, and add C++ only for jump feel and the values that drive the graph.

**The C++ in `assets/unreal/` has not been compiled.** Function names were checked against Epic's documentation where possible. Build it first, and fix any signature that differs in the project's engine version before tuning.

| File | Covers |
|---|---|
| `FeelCharacter.h/.cpp` | acceleration, hang time, coyote time, jump buffer, surface normal (body), motion warping, active ragdoll |
| `FeelAnimInstance.h/.cpp` | values for anticipation, landing recovery, lean and counter rotation |

## Setup

1. Enable the **Animation Warping** and **Motion Warping** plugins. In the module's `Build.cs`, add `"MotionWarping"` to the public dependencies.
2. Parent the character Blueprint to `FeelCharacter` and the Animation Blueprint to `FeelAnimInstance`.
3. Bind the jump Input Action: Started to `PressJump`, Completed to `ReleaseJump`.
4. Check that the skeleton has IK foot bones (`ik_foot_root`, `ik_foot_l`, `ik_foot_r`), which the warping nodes use. The UE5 Mannequin has them.
5. For ragdolls, give the mesh a Physics Asset and set its collision to Physics Actor.

## Anim Graph order

```
Locomotion state machine (blend spaces in one Sync Group)
→ Orientation Warping          MoveAngle
→ Stride Warping               GroundSpeed
→ action montage slot
→ Modify Bone: pelvis          PelvisOffset, HalfLean, PelvisYaw   (add, component space)
→ Modify Bone: each spine bone HalfLean and SpineYaw, divided by the number of spine bones
→ Foot Placement               locks, slopes and pelvis height
→ Two Bone IK: hand
→ AnimDynamics or Rigid Body   hair, tails, gear
→ Output Pose
```

Foot Placement comes after the pelvis edits, so the feet stay planted while the knees absorb them.

## All 15 techniques

| Technique | In Unreal |
|---|---|
| Initialisation | `NativeInitializeAnimation` caches the character. Call `ResetPose` after a teleport, and teleport with `ETeleportType::TeleportPhysics`. |
| Gait | Blend space by `GroundSpeed`, with sync markers for each foot. |
| Stride warping | Stride Warping node. Graph mode needs root motion in the clips; otherwise set the scale yourself from speed divided by clip speed, clamped to 0.75 to 1.25. |
| Foot locking | Foot Placement node and its plant settings. |
| Counter rotation | `PelvisYaw` and `SpineYaw`, driven by a 0 to 1 `Phase` curve on the clips. Mannequin clips already have it, so leave the curve out for those. Orientation Warping covers strafing. |
| Overlapping action | AnimDynamics or the Rigid Body node; Chaos Cloth for cloth. |
| Additive lean | `HalfLean`, or an additive lean blend space. Use one, not both. |
| Anticipation | `TakeoffDip` for jumps; authored wind-ups for attacks. |
| Hang time | `UFeelMovementComponent::GetGravityZ` |
| Landing recovery | `MaxLandingDip`, which reaches the graph as `PelvisOffset`. |
| Motion warping | Add a Motion Warping notify state with a Skew Warp modifier to a root motion montage. Give it the same name as `WarpTargetName`, then call `TryWarpedAction`. |
| Surface normal | The movement component handles the body, Foot Placement the feet. |
| Hand IK | Two Bone IK towards a socket on the held object, with its alpha blended. |
| Kinetic chain | Control Rig, or one Modify Bone per joint, sampling one curve with `chain_time` offsets. |
| Active ragdoll | `HitReact`, built on the Physical Animation Component. |

## Traps

- Distances are in centimetres. A 1.2 m jump is 120.
- `JumpMaxHoldTime` keeps pushing upwards while the button is held, which fights the gravity used here. Leave it at 0.
- The engine raises `JumpCurrentCount` before asking whether a falling character can jump, so coyote time must not test that count.
- **Multiplayer:** the server does not know `bJumpHeld`, so it will correct short hops. Send it as a custom flag in an `FSavedMove_Character` subclass. Clients must start warped actions through a server call that checks the distance again.
- Foot Placement and Offset Root Bone have changed between 5.x versions, so check the node's own tooltips.
- The distance test in `TryWarpedAction` does not look for blocking geometry. Trace the landing spot before calling it.
- Use the **Update Rate Optimizations** setting on the mesh and the Animation Budget Allocator plugin for crowds.
