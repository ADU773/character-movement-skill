# Unity

Copy the scripts from `assets/unity/` into the project, then fit them to its rig and input. They compile against Unity 2021.3 and use no packages. They have not been run in the Unity Editor, so playtest each group as you add it. The pose logic is a port of the Godot version, which was run and measured.

| Script | Attach to | Covers |
|---|---|---|
| `CharacterMover.cs` | root object with a `CharacterController` | acceleration, hang time, surface normal (body), motion warping |
| `PoseLayer.cs` | the object with the `Animator` | gait, stride warping, foot locking, surface normal (feet), anticipation, landing recovery, counter rotation, additive lean, hand IK, kinetic chain |
| `LagBone.cs` | each hair, tail or gear bone, parents first | overlapping action |
| `ActiveRagdoll.cs` | a physics copy of the skeleton | active ragdoll |

## Setup

1. Put the root object's origin at the feet. Leave its own colliders out of `groundMask`.
2. Animator: **Apply Root Motion** off, **Update Mode** Normal. Use **Culling Mode** Always Animate for the player.
3. Use one locomotion state with a 1D Blend Tree driven by real speed. In that state, tick **Motion Time** and choose a float parameter called `Phase`. `PoseLayer` fills it in.
4. Assign the bones on `PoseLayer`. On a Humanoid avatar, get them with `animator.GetBoneTransform(HumanBodyBones.LeftFoot)` and so on.
5. Each frame, set the input. This works with either input system:

```csharp
Vector3 stick = new Vector3(input.x, 0, input.y);
mover.WishDirection = Quaternion.Euler(0, cam.eulerAngles.y, 0) * stick;
if (jumpPressedThisFrame) mover.PressJump();
if (jumpReleasedThisFrame) mover.ReleaseJump();
```

## All 15 techniques

| Technique | In Unity |
|---|---|
| Initialisation | `PoseLayer.Awake` caches bones and disables itself when any are missing. Use `mover.Teleport`, then `ResetPose`. |
| Gait | `Phase` drives Motion Time. Align the clips so that the left foot lands at 0. |
| Stride warping | `clipSpeed` and `clipStride`, measured from the clip. |
| Foot locking | `contactPart` and each leg's `touchDown`. |
| Counter rotation | `pelvisYaw`. Set it to 0 if the clip already has it. |
| Overlapping action | `LagBone`, or the Cloth component for real cloth. |
| Additive lean | `maxLean` |
| Anticipation | `takeoffDip` for jumps; authored wind-ups for attacks. |
| Hang time | `hangSpeed` and `hangScale` on the mover. |
| Landing recovery | `maxDip` |
| Motion warping | `StartWarp`, with curves copied from the clip's root movement. On a Humanoid with root motion on, `Animator.MatchTarget` is the built-in alternative. Use one of them, never both. |
| Surface normal | The mover projects velocity and snaps down; `PoseLayer` tilts the feet. |
| Hand IK | Assign `hand`, then set `handTarget` to a child of the held object. |
| Kinetic chain | `PoseLayer.ApplyChain` in a script with an earlier execution order. |
| Active ragdoll | `ActiveRagdoll.Hit` |

If the project already uses the Animation Rigging package, its `TwoBoneIKConstraint` runs before `LateUpdate`. Do not let it solve the same limbs as `PoseLayer`.

## Traps

- Bones that no clip keys are not reset each frame, so `LateUpdate` rotations pile up and the limb spins. Key them in the clip, or restore their local rotation first.
- `CharacterController.isGrounded` flickers on slopes. The mover probes the ground itself.
- Setting `transform.position` while a `CharacterController` is enabled is ignored. Use `Teleport`.
- `ConfigurableJoint.targetRotation` is in joint space, relative to the starting pose, and inverted. Use the helper in `ActiveRagdoll.cs`.
- Keep `Time.fixedDeltaTime` at 0.02 or lower for ragdolls. Raise the solver iterations if limbs stretch.
- `Rigidbody.velocity` became `linearVelocity` in Unity 6. The script handles both.
