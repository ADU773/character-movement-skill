--!strict
-- Jump feel and motion warping on top of the Humanoid. Run on the client that owns the character.
-- local mover = CharacterMover.new(character); call mover:Destroy() when the character is removed.
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local CharacterMover = {}
CharacterMover.__index = CharacterMover

export type Config = {
	walkSpeed: number,
	jumpHeight: number, -- studs
	timeToApex: number,
	hangSpeed: number,
	hangScale: number,
	fallScale: number,
	cutScale: number,
	coyoteTime: number,
	bufferTime: number,
}

CharacterMover.defaults = {
	walkSpeed = 20,
	jumpHeight = 7.2,
	timeToApex = 0.35,
	hangSpeed = 6,
	hangScale = 0.5,
	fallScale = 1.8,
	cutScale = 2.5,
	coyoteTime = 0.1,
	bufferTime = 0.1,
} :: Config

function CharacterMover.jumpParams(c: Config): (number, number)
	local g = 2 * c.jumpHeight / c.timeToApex ^ 2
	return g, math.sqrt(2 * g * c.jumpHeight - c.hangSpeed ^ 2 * (1 / c.hangScale - 1))
end

function CharacterMover.airGravity(c: Config, vy: number, g: number, held: boolean): number
	if vy > c.hangSpeed and not held then
		return g * c.cutScale
	elseif math.abs(vy) <= c.hangSpeed then
		return g * c.hangScale
	end
	return if vy < 0 then g * c.fallScale else g
end

function CharacterMover.new(character: Model, config: Config?)
	local c = config or CharacterMover.defaults
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	local root = character:WaitForChild("HumanoidRootPart") :: BasePart
	local g, launch = CharacterMover.jumpParams(c)

	humanoid.WalkSpeed = c.walkSpeed
	humanoid.UseJumpPower = false
	humanoid.JumpHeight = launch ^ 2 / (2 * workspace.Gravity) -- gives exactly `launch` as take-off speed

	local attachment = Instance.new("Attachment")
	attachment.Name = "AirGravity"
	attachment.Parent = root
	local force = Instance.new("VectorForce")
	force.ApplyAtCenterOfMass = true
	force.RelativeTo = Enum.ActuatorRelativeTo.World
	force.Attachment0 = attachment
	force.Force = Vector3.zero
	force.Parent = attachment

	local self = setmetatable({
		humanoid = humanoid,
		root = root,
		warping = false,
		_attachment = attachment,
		_connections = {} :: { RBXScriptConnection },
		_warp = nil :: any,
	}, CharacterMover)

	local lastGrounded, lastPress, jumping = 0, -1, false
	local function jump()
		jumping = true
		lastPress = -1
		humanoid:ChangeState(Enum.HumanoidStateType.Jumping)
	end

	table.insert(self._connections, UserInputService.JumpRequest:Connect(function()
		lastPress = os.clock()
		if not jumping and humanoid:GetState() == Enum.HumanoidStateType.Freefall and os.clock() - lastGrounded < c.coyoteTime then
			jump()
		end
	end))

	table.insert(self._connections, humanoid.StateChanged:Connect(function(_, new)
		if new == Enum.HumanoidStateType.Jumping then
			jumping = true
		elseif new == Enum.HumanoidStateType.Landed or new == Enum.HumanoidStateType.Running then
			jumping = false
			if os.clock() - lastPress < c.bufferTime then
				task.defer(jump)
			end
		end
	end))

	table.insert(self._connections, RunService.PreSimulation:Connect(function(dt: number)
		if self.warping then
			force.Force = Vector3.zero
			self:_stepWarp(dt)
			return
		end
		local state = humanoid:GetState()
		local airborne = state == Enum.HumanoidStateType.Freefall or state == Enum.HumanoidStateType.Jumping
		if not airborne then
			lastGrounded = os.clock()
			force.Force = Vector3.zero
			return
		end
		-- After walking off a ledge there is no button to release, so only a jump can be cut short.
		local held = humanoid.Jump or not jumping
		local wanted = CharacterMover.airGravity(c, root.AssemblyLinearVelocity.Y, g, held)
		force.Force = Vector3.yAxis * root.AssemblyMass * (workspace.Gravity - wanted)
	end))

	return self
end

export type CharacterMover = typeof(CharacterMover.new(nil :: any))

-- Motion warping. `path(t)` returns the clip's root offset in character space for t from 0 to 1, for example
-- function(t) return Vector3.new(0, 4 * math.min(1, t * 2), -7 * t) end
-- Play the clip only when this returns true. The server should check the same distance before trusting it.
function CharacterMover.startWarp(self: CharacterMover, path: (number) -> Vector3, duration: number, target: CFrame, maxStretch: number?): boolean
	local frame = self.root.CFrame.Rotation
	local travel = frame * (path(1) - path(0))
	if ((target.Position - self.root.Position) - travel).Magnitude > travel.Magnitude * (maxStretch or 0.3) then
		return false
	end
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Exclude
	overlap.FilterDescendantsInstances = { self.root.Parent :: Instance }
	overlap.RespectCanCollide = true
	if #workspace:GetPartBoundsInBox(target, self.root.Size * 0.95, overlap) > 0 then
		return false
	end
	self._warp = { path = path, duration = duration, time = 0, target = target, frame = frame }
	self.warping = true
	self.humanoid:ChangeState(Enum.HumanoidStateType.Physics)
	return true
end

function CharacterMover.cancelWarp(self: CharacterMover)
	self.warping = false
	self.humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
end

function CharacterMover._stepWarp(self: CharacterMover, dt: number)
	local w, root = self._warp, self.root
	local left = w.duration - w.time
	local step = math.min(dt, left)
	local part = step / math.max(left, 1e-6)
	local now = w.frame * w.path(w.time / w.duration)
	local nextOffset = w.frame * w.path((w.time + step) / w.duration)
	local error = (w.target.Position - root.Position) - (w.frame * w.path(1) - now)
	local move = (nextOffset - now) + error * part
	root.CFrame = CFrame.new(root.Position + move) * root.CFrame.Rotation:Lerp(w.target.Rotation, part)
	root.AssemblyAngularVelocity = Vector3.zero
	w.time += step
	if left <= dt then
		root.AssemblyLinearVelocity = move / math.max(step, 1e-6) -- leave with its own momentum
		self:cancelWarp()
	else
		root.AssemblyLinearVelocity = Vector3.zero
	end
end

function CharacterMover.Destroy(self: CharacterMover)
	for _, connection in self._connections do
		connection:Disconnect()
	end
	self._attachment:Destroy()
end

return CharacterMover
