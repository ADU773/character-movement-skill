--!strict
-- Procedural pose on top of the playing animations, for R15. Joint transforms do not replicate,
-- so every client runs one PoseLayer for each character it can see.
-- Create a new one if the character is rescaled, because joint offsets are read once.
-- local layer = PoseLayer.new(character); RunService.PreSimulation:Connect(function(dt) layer:Step(dt) end)
local PoseLayer = {}
PoseLayer.__index = PoseLayer

type Joint = { instance: AnimationConstraint | Motor6D, parent: string, C0: CFrame, C1: CFrame }
type Leg = {
	upper: string,
	lower: string,
	foot: string,
	touchDown: number, -- phase at which this foot lands
	offset: Vector3,
	anchor: Vector3,
	locked: boolean,
	wasContact: boolean,
	height: number,
	normal: Vector3,
	target: CFrame,
}

-- Distances in studs.
PoseLayer.defaults = {
	clipSpeed = 16, -- speed at which the run animation does not slide at playback speed 1
	contactPart = 0.4, -- part of the cycle each foot is down: about 0.6 walking, 0.35 running
	maxLean = 14,
	pelvisYaw = 8,
	maxDip = 0.9,
	takeoffDip = 0.25,
	maxSpeed = 20,
}

local SPRING = 12
local UP = Vector3.yAxis

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function damp(x: number, target: number, rate: number, dt: number): number
	return target + (x - target) * math.exp(-rate * dt)
end

local function spring(x: number, v: number, omega: number, dt: number): (number, number)
	local j, k = (v + omega * x) * dt, math.exp(-omega * dt)
	return (x + j) * k, (v - omega * j) * k
end

-- Shortest rotation that takes direction a to direction b.
local function between(a: Vector3, b: Vector3): CFrame
	local ua, ub = a.Unit, b.Unit
	local axis = ua:Cross(ub)
	if axis.Magnitude < 1e-5 then
		return CFrame.new()
	end
	return CFrame.fromAxisAngle(axis.Unit, math.atan2(axis.Magnitude, ua:Dot(ub)))
end

local function rotateAbout(part: CFrame, pivot: Vector3, rotation: CFrame): CFrame
	return CFrame.new(pivot) * rotation * CFrame.new(-pivot) * part
end

local function newLeg(side: string, touchDown: number): Leg
	return {
		upper = side .. "UpperLeg", lower = side .. "LowerLeg", foot = side .. "Foot", touchDown = touchDown,
		offset = Vector3.zero, anchor = Vector3.zero, locked = false, wasContact = false,
		height = 0, normal = UP, target = CFrame.new(),
	}
end

function PoseLayer.new(character: Model, config: typeof(PoseLayer.defaults)?)
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	local root = character:WaitForChild("HumanoidRootPart") :: BasePart
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	params.RespectCanCollide = true

	local joints: { [string]: Joint } = {}
	for _, item in character:GetDescendants() do
		if item:IsA("AnimationConstraint") then -- avatars since the Avatar Joint Upgrade
			local a, b = item.Attachment0, item.Attachment1
			if a and b and a.Parent and b.Parent then
				joints[b.Parent.Name] = { instance = item, parent = a.Parent.Name, C0 = a.CFrame, C1 = b.CFrame }
			end
		elseif item:IsA("Motor6D") and item.Part0 and item.Part1 then -- older avatars and NPC rigs
			joints[item.Part1.Name] = { instance = item, parent = item.Part0.Name, C0 = item.C0, C1 = item.C1 }
		end
	end
	local ready = true
	for _, name in { "LowerTorso", "UpperTorso", "Head", "LeftUpperLeg", "LeftLowerLeg", "LeftFoot", "RightUpperLeg", "RightLowerLeg", "RightFoot" } do
		ready = ready and joints[name] ~= nil
	end
	if not ready then
		warn(`PoseLayer: {character.Name} is not a complete R15 rig, layer disabled`)
	end

	local self = setmetatable({
		config = config or PoseLayer.defaults,
		handTarget = nil :: Attachment?, -- hand IK target, parented to the held or touched object
		_ready = ready,
		_humanoid = humanoid,
		_animator = humanoid:WaitForChild("Animator") :: Animator,
		_root = root,
		_params = params,
		_joints = joints,
		_world = {} :: { [string]: CFrame },
		_legs = { newLeg("Left", 0), newLeg("Right", 0.5) },
		_dip = 0, _dipV = 0, _drop = 0, _handWeight = 0,
		_lean = Vector3.zero, _leanV = Vector3.zero,
		_lastVelocity = Vector3.zero, _lastPosition = root.Position,
		_airborne = false, _fallSpeed = 0,
	}, PoseLayer)
	return self
end

export type PoseLayer = typeof(PoseLayer.new(nil :: any))

-- Call after a teleport, respawn or long time off screen.
function PoseLayer.Reset(self: PoseLayer)
	self._dip, self._dipV, self._drop, self._handWeight = 0, 0, 0, 0
	self._lean, self._leanV = Vector3.zero, Vector3.zero
	self._lastVelocity = flat(self._root.AssemblyLinearVelocity)
	self._lastPosition = self._root.Position
	for _, leg in self._legs do
		leg.offset, leg.normal, leg.height = Vector3.zero, UP, 0
		leg.locked, leg.wasContact = false, false
	end
end

-- Anticipation and landing recovery: dip the pelvis by `amount` studs, then recover.
function PoseLayer.Kick(self: PoseLayer, amount: number)
	self._dipV = -amount * SPRING * math.exp(1)
end

-- Forward kinematics from the Transforms, because part CFrames still hold the previous frame here.
function PoseLayer._pivot(self: PoseLayer, name: string): CFrame
	local joint = self._joints[name]
	return self:_get(joint.parent) * joint.C0
end

function PoseLayer._get(self: PoseLayer, name: string): CFrame
	if name == self._root.Name then
		return self._root.CFrame
	end
	local known = self._world[name]
	if not known then
		local joint = self._joints[name]
		known = self:_pivot(name) * joint.instance.Transform * joint.C1:Inverse()
		self._world[name] = known
	end
	return known
end

function PoseLayer._set(self: PoseLayer, name: string, world: CFrame)
	local joint = self._joints[name]
	joint.instance.Transform = self:_pivot(name):Inverse() * world * joint.C1
	table.clear(self._world) -- children moved too
end

-- The looped animation with the most weight, normally the walk or run from the Animate script.
function PoseLayer._gait(self: PoseLayer): (number, number)
	local best: AnimationTrack? = nil
	for _, track in self._animator:GetPlayingAnimationTracks() do
		if track.Looped and track.Length > 0 and (not best or track.WeightCurrent > best.WeightCurrent) then
			best = track
		end
	end
	if not best then
		return 0, 1
	end
	return best.TimePosition / best.Length % 1, math.max(0.1, math.abs(best.Speed))
end

function PoseLayer.Step(self: PoseLayer, dt: number)
	-- While throttled the Animator does not rewrite Transform, and edits would pile up.
	if not self._ready or dt <= 0 or self._animator.EvaluationThrottled then
		return
	end
	table.clear(self._world)
	local c, root = self.config, self._root
	local full = root.AssemblyLinearVelocity
	local velocity = flat(full)
	local speed = velocity.Magnitude
	if (root.Position - self._lastPosition).Magnitude > 4 + full.Magnitude * dt * 2 then
		self:Reset()
	end
	self._lastPosition = root.Position

	local stand = root.Size.Y / 2 + self._humanoid.HipHeight
	local base = root.Position - UP * stand
	local grounded = full.Y < 10 and workspace:Raycast(root.Position, -UP * (stand + 0.8), self._params) ~= nil
	if grounded and self._airborne then
		self:Kick(math.clamp((self._fallSpeed - 7) / 60, 0, 1) * c.maxDip)
	elseif not grounded and not self._airborne and full.Y > 10 then
		self:Kick(c.takeoffDip)
	end
	self._airborne = not grounded
	self._fallSpeed = if grounded then 0 else -full.Y

	-- 1. Feet, read before the pelvis moves.
	local phase, playback = self:_gait()
	local stride = math.clamp(speed / (c.clipSpeed * playback), 0.75, 1.25)
	local hipCentre = self:_get("LowerTorso").Position
	for _, leg in self._legs do
		local foot = self:_get(leg.foot)
		local position = foot.Position
		if speed > 0.5 and grounded then
			local forward = velocity / speed
			position += forward * forward:Dot(position - hipCentre) * (stride - 1)
		end
		self:_findGround(leg, position, base, grounded, dt)
		position += UP * leg.height
		local contact = grounded and (speed < 0.5 or (phase - leg.touchDown) % 1 < c.contactPart)
		leg.target = CFrame.new(self:_lock(leg, position, contact, dt)) * between(UP, leg.normal) * foot.Rotation
	end

	-- 2. Pelvis and spine.
	self._dip, self._dipV = spring(self._dip, self._dipV, SPRING, dt)
	self._drop = damp(self._drop, math.min(self:_reachDrop(self._legs[1]), self:_reachDrop(self._legs[2])), 25, dt)
	local goal = Vector3.zero
	if grounded then
		goal = (velocity - self._lastVelocity) / dt / workspace.Gravity * 0.5
		local limit = math.tan(math.rad(c.maxLean))
		if goal.Magnitude > limit then
			goal = goal.Unit * limit
		end
	end
	self._lastVelocity = velocity
	local d = self._lean - goal
	local j, k = (self._leanV + d * 10) * dt, math.exp(-10 * dt)
	self._lean, self._leanV = goal + (d + j) * k, (self._leanV - j * 10) * k
	local half = CFrame.new()
	if self._lean.Magnitude > 1e-4 then -- tilts up towards the acceleration
		half = CFrame.fromAxisAngle(UP:Cross(self._lean).Unit, math.atan(self._lean.Magnitude) * 0.5)
	end
	local yaw = if grounded then math.rad(c.pelvisYaw) * math.clamp(speed / c.maxSpeed, 0, 1) * math.sin(2 * math.pi * phase) else 0

	local pelvis = rotateAbout(self:_get("LowerTorso"), base, half)
	pelvis = rotateAbout(pelvis, pelvis.Position, CFrame.fromAxisAngle(UP, yaw)) + UP * (self._dip + self._drop)
	self:_set("LowerTorso", pelvis)
	self:_turn("UpperTorso", half * CFrame.fromAxisAngle(UP, -2 * yaw))
	self:_turn("Head", CFrame.fromAxisAngle(UP, yaw) * half:Inverse())

	-- 3. Legs, then the hand, so both stay where they belong.
	for _, leg in self._legs do
		self:_solve(leg.upper, leg.lower, leg.foot, leg.target, 1, root.CFrame.LookVector)
	end
	self:_hand(dt)
end

function PoseLayer._hand(self: PoseLayer, dt: number)
	local target = self.handTarget
	if not (self._joints.RightUpperArm and self._joints.RightLowerArm and self._joints.RightHand) then
		return
	end
	local look = self._root.CFrame.LookVector
	local reachable = false
	if target then
		local shoulder = self:_pivot("RightUpperArm").Position
		local elbow = self:_pivot("RightLowerArm").Position
		local length = (elbow - shoulder).Magnitude + (self:_pivot("RightHand").Position - elbow).Magnitude
		local to = target.WorldPosition - shoulder
		reachable = to.Magnitude < length * 0.95 and to:Dot(look) > -0.3
	end
	self._handWeight = math.clamp(self._handWeight + (if reachable then dt else -dt) / 0.15, 0, 1)
	if target and self._handWeight > 0 then
		self:_solve("RightUpperArm", "RightLowerArm", "RightHand", target.WorldCFrame, self._handWeight, -UP - look)
	end
end

function PoseLayer._findGround(self: PoseLayer, leg: Leg, foot: Vector3, base: Vector3, grounded: boolean, dt: number)
	local height, normal = 0, UP
	if grounded then
		local hit = workspace:Raycast(Vector3.new(foot.X, base.Y + 1.5, foot.Z), -UP * 3, self._params)
		if hit then
			height = hit.Position.Y - base.Y
			local angle = math.acos(math.clamp(hit.Normal:Dot(UP), -1, 1))
			normal = if angle > math.rad(30) then UP:Lerp(hit.Normal, math.rad(30) / angle).Unit else hit.Normal
		end
	end
	leg.height = damp(leg.height, height, 25, dt)
	leg.normal = leg.normal:Lerp(normal, 1 - math.exp(-15 * dt)).Unit
end

function PoseLayer._lock(_self: PoseLayer, leg: Leg, foot: Vector3, contact: boolean, dt: number): Vector3
	if contact and not leg.wasContact then
		leg.locked, leg.anchor = true, foot + leg.offset
	end
	if leg.locked and (not contact or (leg.anchor - foot).Magnitude > 0.9) then
		leg.locked = false
	end
	leg.offset = if leg.locked then leg.anchor - foot else leg.offset * math.exp(-20 * dt)
	leg.wasContact = contact
	return foot + leg.offset
end

-- How far the pelvis must sink so that a leg can reach its planted foot.
function PoseLayer._reachDrop(self: PoseLayer, leg: Leg): number
	if not leg.wasContact then
		return 0
	end
	local hip, knee, ankle = self:_pivot(leg.upper).Position, self:_pivot(leg.lower).Position, self:_pivot(leg.foot).Position
	local goal = (leg.target * self._joints[leg.foot].C1).Position
	local reach = ((knee - hip).Magnitude + (ankle - knee).Magnitude) * 0.995
	local side = flat(goal - hip).Magnitude
	return math.clamp(goal.Y + math.sqrt(math.max(0, reach ^ 2 - side ^ 2)) - hip.Y, -self.config.maxDip, 0)
end

function PoseLayer._turn(self: PoseLayer, name: string, rotation: CFrame)
	self:_set(name, rotateAbout(self:_get(name), self:_pivot(name).Position, rotation))
end

-- Two-bone IK for a leg or an arm. `target` is the wanted CFrame of the end part.
function PoseLayer._solve(self: PoseLayer, upperName: string, lowerName: string, endName: string, target: CFrame, weight: number, fallbackPole: Vector3)
	local goal = self:_get(endName):Lerp(target, weight)
	local a, b, e = self:_pivot(upperName).Position, self:_pivot(lowerName).Position, self:_pivot(endName).Position
	local wanted = (goal * self._joints[endName].C1).Position
	local upper, lower = (b - a).Magnitude, (e - b).Magnitude
	local axis = (wanted - a).Unit
	local length = math.clamp((wanted - a).Magnitude, math.abs(upper - lower) + 1e-3, (upper + lower) * 0.999)
	local pole = b - (a + e) * 0.5 -- keep the bend the clip already has
	if pole.Magnitude < 0.03 then
		pole = fallbackPole
	end
	pole = (pole - axis * pole:Dot(axis)).Unit
	local along = (upper ^ 2 - lower ^ 2 + length ^ 2) / (2 * length)
	local joint = a + axis * along + pole * math.sqrt(math.max(0, upper ^ 2 - along ^ 2))
	self:_turn(upperName, between(b - a, joint - a))
	local pivot = self:_pivot(lowerName).Position
	self:_turn(lowerName, between(self:_pivot(endName).Position - pivot, a + axis * length - pivot))
	local rest = self._joints[endName].C1
	self:_set(endName, CFrame.new(self:_pivot(endName).Position) * goal.Rotation * rest.Rotation * rest:Inverse())
end

-- Kinetic chain: call before Step. `curve` maps 0..1 of the swing to 0..1, names run from hips to hand,
-- and the hand peaks exactly where the curve does.
function PoseLayer.ApplyChain(self: PoseLayer, names: { string }, axis: Vector3, degrees: { number }, curve: (number) -> number, t: number, duration: number, delay: number?)
	if self._animator.EvaluationThrottled then
		return
	end
	for i, name in names do
		local time = math.clamp((t + (#names - i) * (delay or 0.025)) / duration, 0, 1)
		local joint = self._joints[name]
		if joint then
			joint.instance.Transform *= CFrame.fromAxisAngle(axis, math.rad(degrees[i]) * curve(time))
		end
	end
end

return PoseLayer
