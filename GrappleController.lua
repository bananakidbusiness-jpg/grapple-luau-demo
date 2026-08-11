-- Discord: j4kezero | Roblox: j4kezero

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local remote = ReplicatedStorage:FindFirstChild("GrappleRemote")

if not remote then
	remote = Instance.new("RemoteEvent")
	remote.Name = "GrappleRemote"
	remote.Parent = ReplicatedStorage
end

local CONFIG = {
	MaxDistance = 65,
	MinDistance = 8,

	PullSpeed = 95,
	MaxPullForce = 35000,

	Cooldown = 0.8,

	-- How close we get before switching from pulling to hanging.
	HangDistance = 12,

	-- Extra rope length lets the character move naturally.
	RopeSlack = 1.5,

	BeamWidth = 0.12,

	TargetFolderName = "GrappleTargets",
}

type GrappleState = "Idle" | "Pulling" | "Hanging"

type GrappleData = {
	Player: Player,
	Character: Model?,
	Humanoid: Humanoid?,
	Root: BasePart?,

	State: GrappleState,

	Target: BasePart?,

	RootAttachment: Attachment?,
	TargetAttachment: Attachment?,
	Beam: Beam?,
	Velocity: LinearVelocity?,
	Rope: RopeConstraint?,

	LastGrapple: number,
	CharacterConnection: RBXScriptConnection?,
}

local GrappleController = {}
GrappleController.__index = GrappleController

function GrappleController.new(player: Player)
	local self = setmetatable({}, GrappleController)

	self.Player = player
	self.Character = nil
	self.Humanoid = nil
	self.Root = nil

	self.State = "Idle"
	self.Target = nil

	self.RootAttachment = nil
	self.TargetAttachment = nil
	self.Beam = nil
	self.Velocity = nil
	self.Rope = nil

	self.LastGrapple = 0
	self.CharacterConnection = nil

	return self
end

-- CHARACTER

function GrappleController:IsAlive(): boolean
	return self.Character ~= nil
		and self.Humanoid ~= nil
		and self.Root ~= nil
		and self.Humanoid.Health > 0
end

function GrappleController:SetupCharacter(character: Model)
	self:Release()

	self.Character = character

	local humanoid = character:WaitForChild("Humanoid", 5)
	local root = character:WaitForChild("HumanoidRootPart", 5)

	if not humanoid or not root then
		self.Character = nil
		return
	end

	self.Humanoid = humanoid
	self.Root = root :: BasePart

	if self.CharacterConnection then
		self.CharacterConnection:Disconnect()
	end

	self.CharacterConnection = humanoid.Died:Connect(function()
		self:Release()
	end)
end

function GrappleController:BindPlayer()
	self.Player.CharacterAdded:Connect(function(character)
		self:SetupCharacter(character)
	end)

	if self.Player.Character then
		task.defer(function()
			if self.Player.Character then
				self:SetupCharacter(self.Player.Character)
			end
		end)
	end
end

-- TARGET VALIDATION

function GrappleController:GetTargetFolder(): Folder?
	local folder = workspace:FindFirstChild(CONFIG.TargetFolderName)

	if folder and folder:IsA("Folder") then
		return folder
	end

	return nil
end

function GrappleController:IsTargetValid(target: Instance?): boolean
	if not target then
		return false
	end

	if not target:IsA("BasePart") then
		return false
	end

	local folder = self:GetTargetFolder()

	if not folder then
		return false
	end

	return target:IsDescendantOf(folder)
end

function GrappleController:GetDistance(target: BasePart): number
	if not self.Root then
		return math.huge
	end

	return (target.Position - self.Root.Position).Magnitude
end

-- The ray has to reach the grapple target without hitting
-- a platform, wall, or other object first.
function GrappleController:HasLineOfSight(target: BasePart): boolean
	if not self.Root then
		return false
	end

	local origin = self.Root.Position
	local direction = target.Position - origin

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude

	params.FilterDescendantsInstances = {
		self.Character,
	}

	params.IgnoreWater = true

	local result = workspace:Raycast(
		origin,
		direction,
		params
	)

	if not result then
		return true
	end

	return result.Instance == target
end

function GrappleController:CanGrapple(target: Instance): boolean
	if not self:IsAlive() then
		return false
	end

	if self.State ~= "Idle" then
		return false
	end

	if not self:IsTargetValid(target) then
		return false
	end

	if not target:IsA("BasePart") then
		return false
	end

	local distance = self:GetDistance(target)

	if distance > CONFIG.MaxDistance then
		return false
	end

	if distance < CONFIG.MinDistance then
		return false
	end

	if not self:HasLineOfSight(target) then
		return false
	end

	if os.clock() - self.LastGrapple < CONFIG.Cooldown then
		return false
	end

	return true
end

-- VISUAL CABLE

function GrappleController:CreateBeam(target: BasePart)
	if not self.Root then
		return
	end

	self:DestroyBeam()

	local rootAttachment = Instance.new("Attachment")
	rootAttachment.Name = "GrappleAttachment"
	rootAttachment.Parent = self.Root

	local targetAttachment = Instance.new("Attachment")
	targetAttachment.Name = "GrappleTargetAttachment"
	targetAttachment.Parent = target

	local beam = Instance.new("Beam")
	beam.Name = "GrappleBeam"

	beam.Attachment0 = rootAttachment
	beam.Attachment1 = targetAttachment

	beam.Width0 = CONFIG.BeamWidth
	beam.Width1 = CONFIG.BeamWidth

	beam.FaceCamera = true
	beam.Segments = 10
	beam.LightEmission = 1

	beam.Parent = self.Root

	self.RootAttachment = rootAttachment
	self.TargetAttachment = targetAttachment
	self.Beam = beam
end

function GrappleController:DestroyBeam()
	if self.Beam then
		self.Beam:Destroy()
		self.Beam = nil
	end

	if self.RootAttachment then
		self.RootAttachment:Destroy()
		self.RootAttachment = nil
	end

	if self.TargetAttachment then
		self.TargetAttachment:Destroy()
		self.TargetAttachment = nil
	end
end

-- PULLING

function GrappleController:CreateVelocity()
	if not self.Root or not self.RootAttachment then
		return
	end

	if self.Velocity then
		self.Velocity:Destroy()
	end

	local velocity = Instance.new("LinearVelocity")

	velocity.Name = "GrapplePull"
	velocity.Attachment0 = self.RootAttachment

	velocity.RelativeTo = Enum.ActuatorRelativeTo.World
	velocity.MaxForce = CONFIG.MaxPullForce
	velocity.VectorVelocity = Vector3.zero

	velocity.Parent = self.Root

	self.Velocity = velocity
end

function GrappleController:UpdatePull()
	if not self.Root or not self.Target then
		self:Release()
		return
	end

	local offset = self.Target.Position - self.Root.Position
	local distance = offset.Magnitude

	if distance <= CONFIG.HangDistance then
		self:StartHanging()
		return
	end

	if distance > CONFIG.MaxDistance * 1.2 then
		self:Release()
		return
	end

	if distance <= 0.1 then
		self:StartHanging()
		return
	end

	local direction = offset.Unit

	if self.Velocity then
		self.Velocity.VectorVelocity =
			direction * CONFIG.PullSpeed
	end
end

-- REAL ROPE HANGING

function GrappleController:StartHanging()
	if self.State == "Hanging" then
		return
	end

	if not self.Root or not self.Target then
		self:Release()
		return
	end

	self.State = "Hanging"

	if self.Velocity then
		self.Velocity:Destroy()
		self.Velocity = nil
	end

	if not self.RootAttachment or not self.TargetAttachment then
		self:Release()
		return
	end

	local currentDistance =
		(self.Root.Position - self.Target.Position).Magnitude

	local ropeLength = math.max(
		currentDistance + CONFIG.RopeSlack,
		CONFIG.HangDistance + CONFIG.RopeSlack
	)

	local rope = Instance.new("RopeConstraint")

	rope.Name = "GrappleRope"

	rope.Attachment0 = self.RootAttachment
	rope.Attachment1 = self.TargetAttachment

	rope.Length = ropeLength

	-- The rope limits distance. 
	rope.Restitution = 0
	rope.Thickness = 0.08
	rope.Visible = false

	rope.Parent = self.Root

	self.Rope = rope
end

-- UPDATE

function GrappleController:UpdatePhysics()
	if self.State == "Idle" then
		return
	end

	if not self:IsAlive() then
		self:Release()
		return
	end

	if not self.Target then
		self:Release()
		return
	end

	if self.State == "Pulling" then
		self:UpdatePull()

	elseif self.State == "Hanging" then
		-- The RopeConstraint handles the hanging physics.
		-- We intentionally don't force the player's position here.
		if not self.Rope then
			self:StartHanging()
		end
	end
end

-- START

function GrappleController:Grapple(target: Instance)
	if not self:CanGrapple(target) then
		return
	end

	if not target:IsA("BasePart") then
		return
	end

	self.LastGrapple = os.clock()

	self.Target = target
	self.State = "Pulling"

	self:CreateBeam(target)
	self:CreateVelocity()
end

-- RELEASE

function GrappleController:Release()
	if self.Velocity then
		self.Velocity:Destroy()
		self.Velocity = nil
	end

	if self.Rope then
		self.Rope:Destroy()
		self.Rope = nil
	end

	self:DestroyBeam()

	self.Target = nil
	self.State = "Idle"
end

-- CLEANUP

function GrappleController:Destroy()
	self:Release()

	if self.CharacterConnection then
		self.CharacterConnection:Disconnect()
		self.CharacterConnection = nil
	end

	self.Character = nil
	self.Humanoid = nil
	self.Root = nil
end

-- PLAYER CONTROLLERS

local controllers: {[Player]: GrappleData} = {}

local function getController(player: Player)
	local controller = controllers[player]

	if not controller then
		controller = GrappleController.new(player)

		controllers[player] = controller

		controller:BindPlayer()
	end

	return controller
end

-- REMOTE

remote.OnServerEvent:Connect(function(
	player: Player,
	action: string,
	target: Instance?
)
	local controller = getController(player)

	if action == "Grapple" then
		if target then
			controller:Grapple(target)
		end

	elseif action == "Release" then
		controller:Release()
	end
end)

-- PLAYERS

Players.PlayerAdded:Connect(function(player)
	getController(player)
end)

Players.PlayerRemoving:Connect(function(player)
	local controller = controllers[player]

	if controller then
		controller:Destroy()
		controllers[player] = nil
	end
end)

for _, player in Players:GetPlayers() do
	getController(player)
end

-- HEARTBEAT

RunService.Heartbeat:Connect(function()
	for _, controller in pairs(controllers) do
		controller:UpdatePhysics()
	end
end)