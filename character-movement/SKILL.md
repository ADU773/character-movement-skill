---
name: character-movement
description: Build or fix game character movement so it feels fast, responsive and grounded, and runs cheaply, by applying 15 locomotion techniques together - gait, foot locking, counter rotation, overlapping action, additive lean, stride warping, anticipation, hang time, landing recovery, motion warping, surface normal alignment, hand IK, initialisation, kinetic chain and active ragdoll. Use this skill whenever the user is making or improving a player controller, NPC or creature locomotion, walking, running, jumping, climbing, vaulting, melee swings, procedural animation, IK or ragdolls in any engine (Unity, Unreal, Roblox, Godot, three.js, custom), or says a character feels stiff, floaty, slow, robotic, slides its feet, clips into slopes or snaps between animations, even if they name none of these techniques.
---

# Character Movement

Make a character that reacts on the frame the player presses the button and still looks like it has weight.

These two goals conflict only if animation controls movement. So split them:

- **The body** (capsule, character controller, root) obeys input immediately. It owns position, collision and gameplay.
- **The pose** (skeleton) chases the body and explains its motion. Lean, squash, lag and IK live here and never delay the body.

Motion warping and full ragdoll are the two deliberate exceptions, where an action briefly takes over the body.

## Workflow

1. **Look first.** Find the engine and version, rig (biped, quadruped, bone names), existing controller, available clips, and target platform. Extend the existing controller rather than adding a second one that fights it.
2. **Prefer the engine's feature** over custom code when it does the job (see Engine map). Use the snippets below where it does not.
3. **Check what the clips already contain.** Mocap usually has counter rotation, overlap and anticipation baked in. Adding them again makes the character wobble. Measure, then add only what is missing.
4. **Build in this order**, running the game after each group, because later groups hide mistakes in earlier ones:
   - Foundation: initialisation, gait, stride warping
   - Ground contact: surface normal, foot locking
   - Air: anticipation, hang time, landing recovery
   - Upper body: counter rotation, additive lean, overlapping action, kinetic chain
   - Interaction: motion warping, hand IK, active ragdoll
5. **Cover all 15.** They support each other: stride warping without foot locking still slides, and landing recovery without leg IK pushes feet through the floor. If one truly cannot apply (hand IK on a snake, ragdoll in a 2D sprite game), say so and why instead of dropping it silently. For 2D or handless characters, use the nearest equivalent first, such as squash and stretch for landing recovery.
6. **Verify** with the checklist at the end and report the status of each technique.

Put all tuning values in one place the designer can edit. The numbers below are starting points for a 1.8 m human in metres and seconds; scale distances by leg length, and convert units (Unreal uses cm, Roblox uses studs).

## Frame order

Most jitter comes from running correct steps in the wrong order. Each step uses the finished result of the ones above it.

| # | Step | Techniques |
|---|------|------------|
| 1 | Move the body | surface normal (velocity), hang time, motion warping |
| 2 | Advance the cycle, sample clips | gait, stride warping |
| 3 | Offset the pelvis | anticipation, landing recovery |
| 4 | Rotate spine, arms, head | counter rotation, additive lean, kinetic chain, overlapping action |
| 5 | Solve legs | foot locking, surface normal (feet) |
| 6 | Solve arms | hand IK |
| 7 | Drive physics towards the finished pose | active ragdoll |

Legs come after the pelvis because moving the pelvis moves the feet. Hands come after the spine for the same reason.

Run step 1 in the fixed physics step and interpolate the body for rendering. Run steps 2 to 6 once per rendered frame after the engine's animation update, otherwise the animator overwrites them. Step 7 applies the latest pose in the physics step.

## Shared helpers

The snippets are Python-style pseudocode: translate them to the project's language and use its vector and quaternion types. `length`, `normalize` and `dot` are the usual vector functions.

Never smooth with a bare `lerp(a, b, 0.1)` per frame, because it behaves differently at 30 and 144 fps. Use these instead.

```python
from math import exp, sqrt, sin, pi, e

def clamp(x, lo, hi):
    return max(lo, min(hi, x))

def damp(x, target, rate, dt):
    return target + (x - target) * exp(-rate * dt)

# Critically damped spring, exact for any dt. Higher omega = snappier.
def spring(x, v, target, omega, dt):
    d = x - target
    j = (v + omega * d) * dt
    k = exp(-omega * dt)
    return target + (d + j) * k, (v - omega * j) * k

# Returns the knee or elbow position. `pole` is the direction it should bend towards.
def two_bone_ik(root, target, upper, lower, pole):
    to = target - root
    dist = length(to)
    if dist < 1e-5:
        return root + normalize(pole) * upper
    axis = to / dist
    dist = clamp(dist, abs(upper - lower) + 1e-4, (upper + lower) * 0.999)  # never fully straight: stops knee popping
    along = (upper**2 - lower**2 + dist**2) / (2 * dist)
    side = normalize(pole - axis * dot(pole, axis))  # pole must not be parallel to axis
    return root + axis * along + side * sqrt(max(0.0, upper**2 - along**2))
```

## The 15 techniques

### 1. Initialisation

Why: most first-frame T-poses, pops and per-frame hitches come from setup that was skipped or done late.

- On spawn, once: cache bone references, measure limb lengths, record each clip's stride length and ground speed, mark foot contacts, allocate buffers. Look nothing up by name per frame.
- Evaluate one pose before the character is first visible, with springs at rest on their targets and feet placed on the ground.
- On spawn, teleport, respawn, possession or returning from LOD: reset springs, locks and previous positions. Otherwise a teleport reads as enormous velocity.
- Start any new state from the current velocity, gait phase and pose, never from zero.
- If a bone or clip is missing, disable that technique with one warning instead of failing every frame.

### 2. Gait

Why: feet must cycle with distance travelled, not with time. A time-driven cycle slides whenever speed changes.

- Keep one phase from 0 to 1 per full cycle (left step plus right step) and drive every locomotion clip and procedural layer from it. Align all clips so that the same phase means the same foot is down.
- Blend walk, jog and run by actual speed, not by input. Walking naturally turns into running near `speed² / (g * leg_length) = 0.5`, about 2.1 m/s for a human. Use different up and down thresholds to stop flicker.
- Feet are down about 60% of the cycle in a walk, and about 35% in a run, which has an airborne moment.
- Quadrupeds: change footfall pattern too (walk, trot, gallop), not only the rate.
- For a fast feel, reach top speed in roughly 0.1 to 0.2 s and stop slightly faster. Reversing should use the stronger braking rate.

### 3. Stride warping

Why: a clip fits only one speed. Stretch the stride to cover the gap before changing playback rate, since sped-up legs look comical.

```python
def advance_gait(phase, speed, clip_stride, clip_speed, dt):
    scale = clamp(speed / clip_speed, 0.75, 1.25)
    stride = clip_stride * scale  # cadence absorbs whatever the clamp leaves over
    return (phase + speed * dt / stride) % 1.0, scale
```

- Scale each foot's offset from the hip by `scale`, along the movement direction only, then solve the leg with IK. Lower the pelvis if a leg cannot reach.
- `clip_stride` is the distance covered by one full cycle. `clip_speed` is that distance divided by clip length.
- If `scale` sits at a limit for long, the gait blend is choosing the wrong clip. Fix the blend.
- Fade the effect out near zero speed, where idle and start or stop clips take over.

### 4. Foot locking

Why: a planted foot that moves even 2 cm is the clearest sign of cheap animation.

```python
class FootLock:
    def __init__(self, zero):
        self.offset, self.anchor, self.locked, self.was_contact = zero, zero, False, False

    def update(self, foot, contact, dt, max_drift=0.25, release_rate=20):
        if contact and not self.was_contact:  # only on touchdown, so a broken lock cannot re-grab
            self.locked, self.anchor = True, foot + self.offset  # lock where it is shown: no pop
        if self.locked and (not contact or length(self.anchor - foot) > max_drift):
            self.locked = False
        self.offset = self.anchor - foot if self.locked else self.offset * exp(-release_rate * dt)
        self.was_contact = contact
        return foot + self.offset  # world-space IK target
```

- Take `contact` from clip markers or a contact curve. Foot speed and height are a fallback.
- On moving platforms, store the anchor in the platform's local space.
- Lock yaw as well, and release when the foot has twisted more than about 45° from the hips. Let the heel lift around the planted toe.
- Release all locks when airborne or teleporting, and while motion warping unless the clip marks contacts.

### 5. Surface normal

Why: ground is rarely flat. Movement and feet both need its real slope.

```python
def along_surface(velocity, normal):
    flat = velocity - normal * dot(velocity, normal)
    n = length(flat)
    return flat * (length(velocity) / n) if n > 1e-5 else flat  # keep speed on slopes
```

- Apply this to walking velocity only while grounded on a walkable slope (commonly up to 45 to 50°). Skip it on the jump frame or it cancels the jump. Above the limit, slide.
- Snap down a short distance when walking over crests so the character does not hop, but never while rising.
- Cast a ray or small sphere per foot. Move the foot by the ground height difference, tilt it to the normal (limit about 30°), and drop the pelvis by the lowest foot's offset so that leg can reach.
- Smooth heights and normals with `damp`, or stairs and mesh edges will cause jitter.
- Keep a biped's torso nearly upright, taking at most 20 to 30% of the slope. Align quadrupeds and vehicles fully.

### 6. Anticipation

Why: a small opposite movement tells the eye what is coming. On player actions it must not cost response time.

- Player jump: launch the body on the input frame and play a 50 to 80 ms crouch-and-extend on the pose during takeoff.
- Player attack: keep wind-up to about 50 to 120 ms. Buffer the next input during it.
- Enemies and heavy attacks: use 250 to 600 ms. Here the wind-up is fair warning to the player.
- Starts and turns: shift the hips and head towards the new direction a few frames before the feet follow.
- Pair it with input forgiveness: about 100 ms of jump buffering before landing and 100 ms of coyote time after leaving a ledge.

### 7. Hang time

Why: lower gravity near the top gives the player time to aim, and stronger gravity on the way down removes the floaty feel.

```python
# Design by height and time to apex, then derive gravity and launch speed.
def jump_params(height, time_to_apex, hang_speed=1.0, hang_scale=0.5):
    g = 2 * height / time_to_apex**2
    v0 = sqrt(2 * g * height - hang_speed**2 * (1 / hang_scale - 1))  # the hang would otherwise add height
    return g, v0

def air_gravity(vy, g, jump_held, hang_speed=1.0, hang_scale=0.5, fall_scale=1.8, cut_scale=2.5):
    if vy > hang_speed and not jump_held:
        return g * cut_scale  # early release = short hop
    if abs(vy) <= hang_speed:
        return g * hang_scale
    return g * fall_scale if vy < 0 else g
```

- Good start: height 1.2 m, time to apex 0.35 s. Use the same hang values in both functions, and keep `hang_speed` well below the launch speed.
- Integrate with `y += vy*dt - 0.5*gravity*dt*dt`, then `vy -= gravity*dt`. Clamp fall speed.
- Choose the rise, apex and fall poses from `vy`, not from a timer, so that any jump length works.

### 8. Landing recovery

Why: absorbing impact in the knees sells weight, but freezing the player after every jump destroys flow.

```python
# Call once on touchdown. Returns the velocity to add to the pelvis spring.
def landing_kick(impact_speed, omega=12):
    dip = clamp((impact_speed - 2) / 10, 0, 1) * 0.3  # metres
    return -dip * omega * e  # a resting critical spring then peaks at exactly `dip`, after 1/omega seconds
```

- Each frame run `y, v = spring(y, v, 0, 12, dt)` and add `y` to the pelvis height. Leg IK keeps the feet planted, so the knees bend.
- Pass the speed from just before collision resolution. Afterwards it is already zero.
- Carry horizontal speed through the landing. Let move, jump and attack cancel the recovery at any time.
- Reserve a roll or a stagger that takes control away for falls that deserve it, such as those that deal damage.
- Cast downwards while falling to extend the legs just before contact.

### 9. Counter rotation

Why: shoulders turn against the hips to balance the legs. Without it a run looks like a sliding statue.

```python
# Yaw in degrees. Returns pelvis, total spine and head rotation, each relative to its parent.
def counter_rotation(phase, speed01, max_pelvis=8):
    pelvis = max_pelvis * speed01 * sin(2 * pi * phase)
    chest = -pelvis  # relative to the character's facing
    return pelvis, chest - pelvis, -chest
```

- Set the phase offset so that the pelvis turns forward on the side of the leading leg. Arms swing opposite to the legs.
- Spread the spine value across all spine bones. The head value keeps the gaze steady.
- Strafing and aiming: turn the pelvis towards the movement direction and the spine back by the same amount, so that legs run sideways while the chest stays on target. Past about 90°, play backward clips instead.
- Turning in place: hold the feet and let the upper body turn first, then step once the difference passes about 60°.

### 10. Additive lean

Why: a body must tilt towards its acceleration to stay balanced. Lean makes speed and turning visible.

- Angle: `atan(acceleration / g)` in the body's local space, once for sideways and once for forward. For turning, sideways acceleration is `speed * yaw_rate` in radians.
- Use about half the physical angle and clamp to 12 to 15°. Arcade games can go further.
- Lean into the turn, forwards when accelerating and backwards when braking. Test the signs on screen, as axis conventions differ between engines.
- Smooth with `spring` at omega 8 to 12. Raw acceleration is noisy.
- Apply it as an additive layer on top of the current pose, split between pelvis and spine. Pivot near the feet, and keep the head mostly level.

### 11. Overlapping action

Why: when every part starts and stops on the same frame, the character looks like one rigid block.

- Let head, arms, hair, tail, cloth and gear trail the body and settle after it stops. Lag increases along the chain.
- Run `spring` on each part's rotation towards its animated value, lowering omega from about 25 near the body to about 10 at the tip. Clamp the lag angle so parts do not cross the body.
- Gameplay parts (weapon tip on hit frames, aiming arm) get no lag.
- Use the engine's spring bone or cloth feature for hair and cloth.

### 12. Kinetic chain

Why: power travels from the ground through hips, torso, shoulder and elbow to the hand. Overlap is passive trailing; this is the active order that makes a punch, throw or swing look strong.

```python
# Time at which to sample the action curve for each joint. 0 = hips, count - 1 = hand.
def chain_time(t, joint, count, delay=0.025):
    return t + (count - 1 - joint) * delay  # hips lead, the hand stays on schedule
```

- Proximal joints lead so that the hand still arrives on the original hit frame. Delaying the hand instead would add input lag.
- Start the curves early enough that the hips have somewhere to lead from, using the anticipation window.
- Each joint slows as the next speeds up. Plant the front foot first, and extend hips and knees before lifting off in jumps.
- After the hit, recover in the same order, hips first.

### 13. Motion warping

Why: a vault, ledge grab or takedown must end at an exact spot, but clips have a fixed length. Spread the correction over the action instead of teleporting.

```python
# root_now, root_next, root_end: the clip's root position this step, next step and at window end,
# all rotated into world space. time_left: remaining window time, including this step.
def warp_step(pos, target, root_now, root_next, root_end, time_left, dt):
    error = (target - pos) - (root_end - root_now)
    return (root_next - root_now) + error * min(1.0, dt / max(time_left, 1e-6))
```

- Move the body by the returned step. Warp rotation the same way.
- Warp while the character is in the air or moving fast, never while a foot or hand should be planted.
- If the correction exceeds about 30% of the clip's travel, choose another clip or refuse the action. Overstretching looks worse than not starting.
- Sweep for collisions along the warped path before committing. Update the target if it moves, and allow cancelling.

### 14. Hand IK

Why: hands that miss the weapon, ledge or door handle break the illusion at the point the player is looking at.

- Solve with `two_bone_ik`, with the elbow pole pointing down and back. Do it last, after every spine change.
- Store the target in the held or touched object's local space so that it follows.
- Ramp the weight over 0.1 to 0.2 s in both directions. Never switch it on instantly.
- Fade out when the target is beyond about 95% of arm length or behind the shoulder, instead of showing a stretched arm.
- Uses: off-hand on weapons, ledges, ladders, doors, pushing, and brushing nearby walls.

### 15. Active ragdoll

Why: motors pull a physical body towards the animated pose, so hits and stumbles are unique but the character still tries to stand.

- Drive each joint towards the finished pose with the engine's joint motor or drive. These are more stable than adding torques by hand.
- If you must do it by hand: `angular_acceleration = omega² * error - 2 * omega * angular_velocity`. Keep `omega * dt` under 0.5, which means omega below 30 at 60 Hz, or it will explode.
- Keep the capsule in charge during normal play. Use physics on the upper body for light hits, and the full body only for knockdowns and death.
- On impact, drop motor strength near the hit bone to about 10 to 30%, then ramp it back over 0.3 to 0.6 s.
- When recovering: move the capsule to the hips, choose the face-up or face-down get-up clip, and blend from the saved ragdoll pose over about 0.2 s.
- Disable collisions between neighbouring bones. Keep connected masses within about 10:1.
- In multiplayer, sync the capsule and the hit event, and let each client simulate the limbs.

## Keep it cheap

Optimise after profiling, but these are safe from the start:

- Scale the work by distance and visibility. Suggested tiers:

| Tier | Runs |
|------|------|
| Player and close characters | everything |
| Mid distance | gait, stride warping, lean, hang time, landing; no hand IK or ragdoll; animation at half rate |
| Far | gait and body movement only, animation at quarter rate |
| Off screen | body movement only |

- Cast foot rays only while grounded and for characters in the top tier, with a layer mask.
- Allocate nothing per frame. Reuse buffers and ray results.
- Put ragdoll bodies to sleep or remove them when inactive.
- Gameplay must not depend on the tier: hitboxes, speed and jump height stay the same.

## Engine map

Names change between versions, so confirm them against the project's installed version before using them.

| | Unity | Unreal | Roblox | Godot 4 | three.js |
|---|---|---|---|---|---|
| Gait | Blend Tree | Blend Space, sync markers | `AnimationTrack:AdjustSpeed`, `AdjustWeight` | `AnimationTree` BlendSpace | `AnimationMixer`, synced action times |
| Stride warping | custom with IK | Stride Warping node | custom with `IKControl` | custom modifier | custom |
| Lean | additive layer | Apply Additive | `Motor6D.Transform` | Add2 node | `AnimationUtils.makeClipAdditive` |
| Foot and hand IK | Animation Rigging, `OnAnimatorIK` | Foot Placement, Two Bone IK, Control Rig | `IKControl` | `SkeletonModifier3D` | `two_bone_ik` above |
| Overlap | spring bones, Cloth | AnimDynamics, RigidBody node | custom spring | `SpringBoneSimulator3D` | custom spring |
| Motion warping | `Animator.MatchTarget` | Motion Warping plugin | custom | custom | custom |
| Active ragdoll | `ConfigurableJoint` slerp drive | Physical Animation Component | `BallSocketConstraint` with `AlignOrientation` | `PhysicalBoneSimulator3D` | physics library joint motors |
| Pose edits run in | `LateUpdate` | Anim Graph | `RunService.PreSimulation` | `SkeletonModifier3D` | after `mixer.update` |

## Checklist

Test in the running game with debug drawing for foot anchors, normals, velocity and IK targets. If you cannot run the game, say which items are untested.

- [ ] The body moves on the first simulation step after input
- [ ] A locked foot drifts less than 1 cm at walk, run and in-between speeds
- [ ] Jump height and top speed match at 30, 60 and 144 fps
- [ ] Jump height matches the design value, and early release gives a shorter hop
- [ ] No pops on spawn, teleport, start, stop, turn, landing or slope change
- [ ] Feet sit on slopes and stairs without jitter, and knees never snap straight
- [ ] Landing can be cancelled by moving and jumping
- [ ] The warped action ends on target, and refuses when too far or blocked
- [ ] The hand stays on the object while the torso leans
- [ ] The ragdoll stays stable through a hit, a fall and a recovery
- [ ] Frame cost has been measured with the expected number of characters

Finish with a table listing all 15 techniques: done, already in the clip, or not applicable with the reason, plus where its tuning values live.
