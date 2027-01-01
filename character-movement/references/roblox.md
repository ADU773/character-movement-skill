# Roblox

Copy the ModuleScripts from `assets/roblox/` into `ReplicatedStorage`, then fit them to the game. They are for R15. They pass Roblox type checking, and the pose maths was run on a simulated R15 rig. They have not been run in Studio, so playtest each group as you add it.

| Module | Runs on | Covers |
|---|---|---|
| `CharacterMover` | the client that owns the character | hang time, coyote time, jump buffer, motion warping |
| `PoseLayer` | every client, for every visible character | stride warping, foot locking, surface normal (feet), anticipation, landing recovery, counter rotation, additive lean, hand IK, kinetic chain |
| `ActiveRagdoll` | the server, or the owning client | active ragdoll |

## Joints: `Motor6D` is being replaced

With `StarterPlayer.AvatarJointUpgrade` enabled, the default for new experiences, avatars spawn with `AnimationConstraint` joints instead of `Motor6D`. Code that only looks for `Motor6D` finds nothing.

- `PoseLayer` supports both. `ActiveRagdoll` needs the new joints.
- Layer procedural motion by changing `Transform` in `RunService.PreSimulation`. Never write `C0` or `C1`, which are read-only on the new joints.
- Skip the frame when `Animator.EvaluationThrottled` is true. The Animator has not rewritten `Transform`, so edits would pile up.

## Setup

One LocalScript in `StarterPlayerScripts`:

```lua
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CharacterMover = require(ReplicatedStorage.CharacterMover)
local PoseLayer = require(ReplicatedStorage.PoseLayer)

local layers = {}

local function added(player: Player, character: Model)
	if not character:IsDescendantOf(workspace) then
		character.AncestryChanged:Wait()
	end
	layers[character] = PoseLayer.new(character)
	local mover = if player == Players.LocalPlayer then CharacterMover.new(character) else nil
	character.Destroying:Once(function()
		layers[character] = nil
		if mover then
			mover:Destroy()
		end
	end)
end

local function watch(player: Player)
	player.CharacterAdded:Connect(function(character)
		added(player, character)
	end)
	if player.Character then
		added(player, player.Character)
	end
end

Players.PlayerAdded:Connect(watch)
for _, player in Players:GetPlayers() do
	task.spawn(watch, player)
end

RunService.PreSimulation:Connect(function(dt)
	local eye = workspace.CurrentCamera.CFrame.Position
	for character, layer in layers do
		if (character:GetPivot().Position - eye).Magnitude < 150 then
			layer:Step(dt)
		end
	end
end)
```

With StreamingEnabled, a distant character's parts can arrive late or leave. Create the layer once all its parts are present, and create a new one if they stream out and back in.

## All 15 techniques

| Technique | In Roblox |
|---|---|
| Initialisation | `PoseLayer.new` caches the joints. Call `Reset` after a teleport. Preload animations with `ContentProvider:PreloadAsync`. |
| Gait | The Animate script blends walk and run and sets their speed. `PoseLayer` reads the phase from the heaviest looped track. |
| Stride warping | Set `clipSpeed` to the speed at which your run animation does not slide. |
| Foot locking | `contactPart`. If the left foot does not land at the start of the animation, change `touchDown` in `newLeg`. |
| Counter rotation | `pelvisYaw`. Set it to 0 if the animation already has it. |
| Overlapping action | Skinned `Bone`s for hair and tails: run a damped spring on each and write `Bone.Transform`. For simple accessories, use physics constraints. |
| Additive lean | `maxLean` |
| Anticipation | `takeoffDip` for jumps; authored wind-ups for attacks. |
| Hang time | `CharacterMover` cancels part of `workspace.Gravity` with a `VectorForce`. |
| Landing recovery | `maxDip` |
| Motion warping | `startWarp` with a path function. Validate the distance on the server. |
| Surface normal | The Humanoid handles the body; `PoseLayer` handles the feet. |
| Hand IK | Set `layer.handTarget` to an `Attachment` on the held object. |
| Kinetic chain | `layer:ApplyChain` just before `layer:Step`. |
| Active ragdoll | `ActiveRagdoll.hit` or `knockdown` |

`IKControl` is the built-in alternative for hands and looking at things. It is solved with the animation, before `PreSimulation`, so later pelvis and spine edits move the limb off its target. That is why `PoseLayer` solves legs and the hand itself. Do not use both on one limb.

## Traps

- Distances are in studs and default gravity is 196.2. An R15 avatar is roughly 5 studs tall, so do not reuse metre values.
- `Transform` does not replicate. Running `PoseLayer` only for the local player leaves everyone else stiff.
- The client owns its character, so never trust a position, speed or warp from it without checking on the server. Anti-cheat must allow for warps.
- `JumpRequest` fires repeatedly while the button is held. Test that holding jump behaves the way the game wants.
- `AnimationConstraint` avatars also have `BallSocketConstraint` limits, which restrict how far loose limbs can bend.
- Use `AnimationTrack:GetMarkerReachedSignal` for hit frames and footsteps, not `task.wait`.
