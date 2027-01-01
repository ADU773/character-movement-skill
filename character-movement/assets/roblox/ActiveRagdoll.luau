--!strict
-- Active ragdoll for avatars that use AnimationConstraint joints (StarterPlayer.AvatarJointUpgrade enabled).
-- The Animator keeps writing Transform, and the joints chase it with limited strength.
-- Knockdowns: call on the server, or on the client that owns the character, so that everyone sees them.
local RunService = game:GetService("RunService")

local ActiveRagdoll = {}

local DRIVEN = 0.05 -- AngularStrength is frequency / 60, so this is 3 Hz

-- parts: names of the parts whose joints go loose, for example { "UpperTorso", "Head", "RightUpperArm" }.
-- strength: 0 is limp, 1 is fully driven. It climbs back to 1 over `recovery` seconds, then the joints lock again.
function ActiveRagdoll.hit(character: Model, parts: { string }, struck: BasePart, impulse: Vector3, strength: number?, recovery: number?): boolean
	local joints: { AnimationConstraint } = {}
	for _, item in character:GetDescendants() do
		if item:IsA("AnimationConstraint") then
			local attachment = item.Attachment1
			local part = attachment and attachment.Parent
			if part and table.find(parts, part.Name) then
				table.insert(joints, item)
			end
		end
	end
	if #joints == 0 then
		warn("ActiveRagdoll: no AnimationConstraint joints found. Enable StarterPlayer.AvatarJointUpgrade.")
		return false
	end
	local token = (character:GetAttribute("RagdollHit") :: number? or 0) + 1 -- a newer hit takes over
	character:SetAttribute("RagdollHit", token)

	local level = strength or 0.2
	for _, joint in joints do
		joint.MaxTorque = math.huge
		joint.AngularDamping = 1
		joint.AngularStrength = DRIVEN * level
		joint.IsKinematic = false
	end
	struck:ApplyImpulse(impulse)

	local connection: RBXScriptConnection
	connection = RunService.PreSimulation:Connect(function(dt: number)
		if not character.Parent or character:GetAttribute("RagdollHit") ~= token then
			connection:Disconnect()
			return
		end
		level = math.min(1, level + dt / (recovery or 0.5))
		for _, joint in joints do
			joint.AngularStrength = DRIVEN * level
			joint.IsKinematic = level >= 1
		end
		if level >= 1 then
			connection:Disconnect()
		end
	end)
	return true
end

-- Full knockdown: every joint loose and the Humanoid stops balancing. Call getUp to recover.
function ActiveRagdoll.knockdown(character: Model, struck: BasePart, impulse: Vector3)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid:ChangeState(Enum.HumanoidStateType.Physics)
	end
	character:SetAttribute("RagdollHit", (character:GetAttribute("RagdollHit") :: number? or 0) + 1)
	for _, item in character:GetDescendants() do
		if item:IsA("AnimationConstraint") then
			item.AngularStrength = DRIVEN * 0.1
			item.IsKinematic = false
		end
	end
	struck:ApplyImpulse(impulse)
end

function ActiveRagdoll.getUp(character: Model)
	for _, item in character:GetDescendants() do
		if item:IsA("AnimationConstraint") then
			item.IsKinematic = true
		end
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
	end
end

return ActiveRagdoll
