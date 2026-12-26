-- Hold attack: pets whoever you look at, the hand finds the head by itself.
-- Hold attack2: move the hand with the mouse. Reload puts it down.
-- Sprint + reload: third person.
-- TODO: more natural movement

AddCSLuaFile()

local SWEP = SWEP

SWEP.Author       = ""
SWEP.Contact      = ""
SWEP.Purpose      = "Petting"
SWEP.Instructions = "Hold attack to pet, attack2 to move the hand yourself, reload to stop"
SWEP.PrintName    = "petpet"
SWEP.DrawAmmo       = false
SWEP.DrawCrosshair  = true
SWEP.DrawWeaponInfoBox = false

SWEP.SlotPos = 1
SWEP.Slot    = 1

SWEP.Spawnable = true

SWEP.AutoSwitchTo   = false
SWEP.AutoSwitchFrom = true
SWEP.Weight   = 1
SWEP.IsPetPet = true
SWEP.HoldType = "normal"

SWEP.Primary.ClipSize    = -1
SWEP.Primary.DefaultClip = -1
SWEP.Primary.Automatic   = true
SWEP.Primary.Ammo        = "none"

SWEP.Secondary.ClipSize    = -1
SWEP.Secondary.DefaultClip = -1
SWEP.Secondary.Automatic   = true
SWEP.Secondary.Ammo        = "none"

local PET_START = 85  -- from the eyes to the head
local PET_KEEP  = 110

-- Where the mouse has moved the hand, -1..1
function SWEP:GetX() return self:GetDTFloat(0) end
function SWEP:SetX(v) return self:SetDTFloat(0, v) end
function SWEP:GetY() return self:GetDTFloat(1) end
function SWEP:SetY(v) return self:SetDTFloat(1, v) end
-- Who is being petted
function SWEP:GetPetted() return self:GetDTEntity(0) end
function SWEP:SetPetted(ent) return self:SetDTEntity(0, ent) end
-- Is the hand moved with the mouse right now
function SWEP:GetManual() return self:GetDTBool(0) end
function SWEP:SetManual(b) return self:SetDTBool(0, b) end

function SWEP:Initialize()
	self:SetHoldType(self.HoldType)
	self:DrawShadow(false)
end

function SWEP:PrintWeaponInfo() end
function SWEP:DrawWorldModelTranslucent() end
function SWEP:PreDrawViewModel() return true end
function SWEP:PrimaryAttack() end
function SWEP:SecondaryAttack() end
function SWEP:ShouldDropOnDie() return false end

function SWEP:OnDrop()
	if SERVER then self:Remove() end
end

---------------------------------------------------------------- who to pet

local function RoughHead(ent)
	if ent:IsPlayer() or ent:IsNPC() then return ent:EyePos() end
	return ent:LocalToWorld(ent:OBBCenter())
end

local function CanPet(owner, ent)
	if ent == owner then return false end
	if ent:IsPlayer() then return ent:Alive() and not ent:GetNoDraw() end
	return ent:IsNPC() or ent:IsNextBot() or ent.CanBePetted ~= nil
end

local function FindPettable(owner)
	local eye, aim = owner:EyePos(), owner:GetAimVector()
	local best, bestdot = nil, .85
	for _, ent in ipairs(ents.FindInSphere(eye, PET_START + 40)) do
		if CanPet(owner, ent) then
			local dir = RoughHead(ent) - eye
			local dist = dir:Length()
			dir:Normalize()
			local dot = dir:Dot(aim)
			if dist < PET_START and dot > bestdot then
				local tr = util.TraceLine({ start = eye, endpos = RoughHead(ent), filter = { owner, ent }, mask = MASK_SOLID_BRUSHONLY })
				if not tr.Hit then best, bestdot = ent, dot end
			end
		end
	end
	return best
end

function SWEP:Tick()
	local pl = self:GetOwner()
	if not IsValid(pl) or not pl:IsPlayer() then return end
	if CLIENT and pl ~= LocalPlayer() then return end
	local cmd = pl:GetCurrentCommand()
	if not cmd then return end

	local manual = cmd:KeyDown(IN_ATTACK2)
	if self:GetManual() ~= manual then self:SetManual(manual) end
	if manual then
		self:SetX(math.Clamp(self:GetX() + cmd:GetMouseX() * .003, -1, 1))
		self:SetY(math.Clamp(self:GetY() + cmd:GetMouseY() * .003, -1, 1))
	end

	local ent = self:GetPetted()
	if (cmd:KeyDown(IN_ATTACK) or manual) and not pl:InVehicle() then
		if IsValid(ent) then
			if CanPet(pl, ent) and RoughHead(ent):Distance(pl:EyePos()) < PET_KEEP then return end
			self:SetPetted(NULL)
		elseif CurTime() > (self.NextFind or 0) then
			self.NextFind = CurTime() + .1
			ent = FindPettable(pl)
			if not ent then return end
			self:SetPetted(ent)
			-- things which have an opinion about it, like npc_awebo
			if SERVER and ent.CanBePetted and ent:CanBePetted() then ent:Use(pl, pl) end
		end
	elseif IsValid(ent) then
		self:SetPetted(NULL)
	end
end

function SWEP:FreezeMovement()
	local pl = self:GetOwner()
	return pl:KeyDown(IN_ATTACK2) or pl:KeyReleased(IN_ATTACK2)
end

function SWEP:Reload()
	local pl = self:GetOwner()
	-- called for as long as the key is down
	if not IsValid(pl) or not pl:KeyPressed(IN_RELOAD) then return end

	if pl:KeyDown(IN_SPEED) then
		if CLIENT and IsFirstTimePredicted() then self:ToggleThirdPerson() end
		return
	end

	self:SetX(0)
	self:SetY(0)
end

if SERVER then return end

---------------------------------------------------------------- CLIENT: the arm

require("hookgroup")

function SWEP:DrawWeaponSelection(x, y, w, _, a)
	draw.SimpleText("M", "creditslogo", x + w / 2, y, Color(255, 220, 0, a), TEXT_ALIGN_CENTER)
end

-- Bones to move with the upper arm, forearm and hand. Cached by model.
local armcache = {}
local function GetArm(pl)
	local mdl = pl:GetModel() or ""
	local arm = armcache[mdl]
	if arm ~= nil then return arm end

	local upper = pl:LookupBone("ValveBiped.Bip01_L_UpperArm")
	local fore = pl:LookupBone("ValveBiped.Bip01_L_Forearm")
	local hand = pl:LookupBone("ValveBiped.Bip01_L_Hand")
	if not upper or not fore or not hand then
		if pl:GetBoneCount() > 1 then armcache[mdl] = false end
		return false
	end

	arm = { upper = upper, fore = fore, hand = hand, keep = {}, [1] = {}, [2] = {}, [3] = {},
		middle = pl:LookupBone("ValveBiped.Bip01_L_Finger2"),
		index = pl:LookupBone("ValveBiped.Bip01_L_Finger1"),
		pinky = pl:LookupBone("ValveBiped.Bip01_L_Finger4") }
	local function add(bone, part)
		if bone == fore then part = 2 elseif bone == hand then part = 3 end
		table.insert(arm[part], bone)
		arm.keep[bone] = true
		for _, child in ipairs(pl:GetChildBones(bone)) do add(child, part) end
	end
	add(upper, 1)
	armcache[mdl] = arm
	return arm
end

-- The top of the head and which way it faces
local function HeadTop(ent)
	local yaw = Angle(0, ent:IsPlayer() and ent:EyeAngles().y or ent:GetAngles().y, 0)
	local bone = ent:LookupBone("ValveBiped.Bip01_Head1")
	local m = bone and ent:GetBoneMatrix(bone)
	if m then
		local set = ent:GetHitboxSet() or 0
		for i = 0, (ent:GetHitBoxCount(set) or 0) - 1 do
			if ent:GetHitBoxBone(i, set) == bone then
				local mins, maxs = ent:GetHitBoxBounds(i, set)
				local size, ang = (maxs - mins) * .5, m:GetAngles()
				local h = math.abs(ang:Forward().z) * size.x + math.abs(ang:Right().z) * size.y + math.abs(ang:Up().z) * size.z
				return m * ((mins + maxs) * .5) + Vector(0, 0, h), yaw:Forward()
			end
		end
		return m:GetTranslation() + Vector(0, 0, 8 * ent:GetModelScale()), yaw:Forward()
	end
	local top = ent:OBBCenter()
	top.z = ent:OBBMaxs().z
	return ent:LocalToWorld(top), yaw:Forward()
end

-- Updates once per frame where the hand should be. Returns that and how much it counts, 0..1
local function UpdateHand(wep, pl)
	if wep.HandFrame == FrameNumber() then return wep.HandPos, wep.HandWeight end
	wep.HandFrame = FrameNumber()

	local dt = math.min(FrameTime(), .1)
	local x, y, manual = wep:GetX(), wep:GetY(), wep:GetManual()
	local ent, goal = wep:GetPetted(), nil
	if IsValid(ent) then
		local top, fwd = HeadTop(ent)
		if manual then
			local right = pl:EyeAngles():Right()
			local away = Angle(0, pl:EyeAngles().y, 0):Forward()
			goal = top + right * x * 12 - away * y * 12 + Vector(0, 0, 1)
		else
			-- front to back along the head, then lifted back to the front
			local t = CurTime() * 5.5
			goal = top + fwd * math.cos(t) * 4 + Vector(0, 0, 1 + math.max(0, -math.sin(t)) * 3)
		end
	elseif manual or x ~= 0 or y ~= 0 then
		local ang = pl:EyeAngles()
		goal = pl:EyePos() + ang:Forward() * 21 + ang:Right() * (x * 20 - 3) - ang:Up() * (y * 18 + 5)
	end

	local weight = math.Approach(wep.HandWeight or 0, goal and 1 or 0, dt * 4)
	if goal then
		-- relative to the player, so that walking does not leave the hand behind
		local rel = goal - pl:GetPos()
		wep.HandRel = (wep.HandRel and weight > dt * 4) and LerpVector(1 - math.exp(-dt * 18), wep.HandRel, rel) or rel
	end
	wep.HandWeight = weight
	wep.HandPos = wep.HandRel and pl:GetPos() + wep.HandRel
	return wep.HandPos, weight
end

local function RotationBetween(a, b, amount)
	local axis = a:Cross(b)
	local ang = Angle()
	if axis:LengthSqr() < 1e-8 then return ang end
	local deg = math.deg(math.atan2(axis:Length(), a:Dot(b)))
	axis:Normalize()
	ang:RotateAroundAxis(axis, deg * (amount or 1))
	return ang
end

-- Turns bones around a point and moves that point somewhere else
local function MoveBones(pl, bones, pivot, rot, to)
	local move = Matrix()
	move:Translate(to)
	move:Rotate(rot)
	move:Translate(-pivot)
	for _, bone in ipairs(bones) do
		local m = pl:GetBoneMatrix(bone)
		if m then pl:SetBoneMatrix(bone, move * m) end
	end
end

local function PoseArm(pl, arm, goal, weight)
	local mu, mf, mh = pl:GetBoneMatrix(arm.upper), pl:GetBoneMatrix(arm.fore), pl:GetBoneMatrix(arm.hand)
	if not mu or not mf or not mh then return end
	local shoulder, elbow, hand = mu:GetTranslation(), mf:GetTranslation(), mh:GetTranslation()
	local a, b = shoulder:Distance(elbow), elbow:Distance(hand)
	if a < .1 or b < .1 then return end

	-- the wrist stays behind the point which is touched
	local ease = weight * weight * (3 - 2 * weight)
	local reach = goal - shoulder
	reach.z = 0
	reach:Normalize()
	goal = LerpVector(ease, hand, goal - reach * 4 + Vector(0, 0, 1.5))

	local dir = goal - shoulder
	local dist = dir:Length()
	if dist < .1 then return end
	dir:Normalize()

	-- arms are shorter than the distance between two players: stretch when needed
	local stretch = math.Clamp(dist / ((a + b) * .97), 1, 2.6)
	a, b = a * stretch, b * stretch
	dist = math.Clamp(dist, math.abs(a - b) + .1, (a + b) * .999)

	-- the elbow goes down and a bit out
	local bend = elbow - shoulder
	bend = bend - dir * bend:Dot(dir)
	bend:Normalize()
	local want = Angle(0, pl:EyeAngles().y, 0):Right() * -.5 - Vector(0, 0, 1)
	want = want - dir * want:Dot(dir)
	want:Normalize()
	bend = LerpVector(ease, bend, want)
	bend = bend - dir * bend:Dot(dir)
	bend:Normalize()

	local cos = math.Clamp((a * a + dist * dist - b * b) / (2 * a * dist), -1, 1)
	local elbow2 = shoulder + dir * a * cos + bend * a * math.sqrt(1 - cos * cos)
	local hand2 = shoulder + dir * dist

	MoveBones(pl, arm[1], shoulder, RotationBetween((elbow - shoulder):GetNormalized(), (elbow2 - shoulder):GetNormalized()), shoulder)
	local rot = RotationBetween((hand - elbow):GetNormalized(), (hand2 - elbow2):GetNormalized())
	MoveBones(pl, arm[2], elbow, rot, elbow2)
	MoveBones(pl, arm[3], hand, rot, hand2)

	-- flat hand, palm down. The axes come from the fingers, as models differ.
	local mm = arm.middle and pl:GetBoneMatrix(arm.middle)
	local mi = arm.index and pl:GetBoneMatrix(arm.index)
	local mp = arm.pinky and pl:GetBoneMatrix(arm.pinky)
	if not mm or not mi or not mp then return end
	local fingers = (mm:GetTranslation() - hand2):GetNormalized()
	MoveBones(pl, arm[3], hand2, RotationBetween(fingers, reach, ease), hand2)
	mi, mp = pl:GetBoneMatrix(arm.index), pl:GetBoneMatrix(arm.pinky)
	local thumbside = mi:GetTranslation() - mp:GetTranslation()
	thumbside = thumbside - reach * thumbside:Dot(reach)
	thumbside:Normalize()
	-- left hand: with the palm down the thumb is on the right
	MoveBones(pl, arm[3], hand2, RotationBetween(thumbside, reach:Cross(Vector(0, 0, 1)), ease), hand2)
end

-- Runs whenever the bones of the player are set up. It only changes the bones of that moment,
-- so there is nothing to undo later and nothing to fight about with PAC.
local function BuildBones(pl)
	local wep = pl:GetActiveWeapon()
	if not IsValid(wep) or not wep.IsPetPet then return end
	local arm = GetArm(pl)
	if not arm then return end

	local goal, weight = UpdateHand(wep, pl)
	if goal and weight > 0 then PoseArm(pl, arm, goal, weight) end
end

function SWEP:AddBoneCallback()
	local pl = self:GetOwner()
	if not IsValid(pl) or pl.PetPetCallback then return end
	pl.PetPetCallback = pl:AddCallback("BuildBonePositions", BuildBones)
end

-- Not drawn, but called when others can see the player
function SWEP:DrawWorldModel()
	self:AddBoneCallback()
end

---------------------------------------------------------------- CLIENT: first person

-- The game does not draw the local player in first person, so this is a copy of the model.
-- It takes the arm from the real player, everything else shrinks into the shoulder.
local armmodel
local function RemoveArmModel()
	if IsValid(armmodel) then armmodel:Remove() end
	armmodel = nil
end

local function CopyArm(self)
	local pl = self.Player
	local arm = IsValid(pl) and GetArm(pl)
	local shoulder = arm and pl:GetBoneMatrix(arm.upper)
	if not shoulder then return end
	local gone = Matrix()
	gone:SetTranslation(shoulder:GetTranslation())
	gone:SetScale(vector_origin)
	for i = 0, self:GetBoneCount() - 1 do
		if self:GetBoneMatrix(i) then
			self:SetBoneMatrix(i, arm.keep[i] and pl:GetBoneMatrix(i) or gone)
		end
	end
end

local function DrawArm(pl)
	local mdl = pl:GetModel()
	if not IsValid(armmodel) or armmodel:GetModel() ~= mdl then
		RemoveArmModel()
		armmodel = ClientsideModel(mdl, RENDERGROUP_OPAQUE)
		if not IsValid(armmodel) then return end
		armmodel:SetNoDraw(true)
		armmodel.Player = pl
		armmodel.GetPlayerColor = function() return IsValid(pl) and pl:GetPlayerColor() end
		armmodel:AddCallback("BuildBonePositions", CopyArm)
	end

	armmodel:SetSkin(pl:GetSkin())
	for i = 0, pl:GetNumBodyGroups() - 1 do armmodel:SetBodygroup(i, pl:GetBodygroup(i)) end
	armmodel:SetMaterial(pl:GetMaterial())
	for i = 0, #pl:GetMaterials() - 1 do armmodel:SetSubMaterial(i, pl:GetSubMaterial(i)) end

	pl:InvalidateBoneCache()
	pl:SetupBones()
	armmodel:SetPos(pl:GetPos())
	armmodel:SetAngles(Angle(0, pl:EyeAngles().y, 0))
	armmodel:InvalidateBoneCache()
	armmodel:SetupBones()

	local col = pl:GetColor()
	render.SetColorModulation(col.r / 255, col.g / 255, col.b / 255)
	armmodel:DrawModel()
	render.SetColorModulation(1, 1, 1)
end

-- The hook is there only while the local player holds this weapon
local hooks = hookgroup.NewObj("petpet_firstperson")

hooks:Add("PostDrawOpaqueRenderables", function(depth, _, skybox3d)
	local pl = LocalPlayer()
	local wep = pl:GetActiveWeapon()
	if not IsValid(wep) or not wep.IsPetPet then
		RemoveArmModel()
		hooks:Panic()
		return
	end
	-- the second argument can be true in the normal view as well
	if depth or skybox3d then return end
	if pl:ShouldDrawLocalPlayer() or pl:InVehicle() or not pl:Alive() then return end
	-- only in the player's own view, not in mirrors and cameras
	if render.GetRenderTarget() then return end

	local _, weight = UpdateHand(wep, pl)
	if (weight or 0) > 0 and GetArm(pl) then DrawArm(pl) end
end)

function SWEP:Think()
	if self:GetOwner() ~= LocalPlayer() then return end
	self:AddBoneCallback()
	if not hooks:IsActive() then hooks:Activate(self) end
end

function SWEP:LeaveLocal()
	if hooks:GetActivators()[self] then RemoveArmModel() end
	hooks:Deactivate(self)
	if self.ThirdPerson then
		self.ThirdPerson = nil
		if ctp and ctp:IsEnabled() then ctp:Disable() end
	end
end

function SWEP:Holster()
	if self:GetOwner() == LocalPlayer() then self:LeaveLocal() end
	return true
end

function SWEP:OnRemove()
	self:LeaveLocal()
end

function SWEP:ToggleThirdPerson()
	if not ctp or not ctp.Toggle then return end
	ctp:Toggle()
	self.ThirdPerson = ctp:IsEnabled() or nil
end

function SWEP:DrawHUD()
	local pl = LocalPlayer()
	if IsValid(self:GetPetted()) or self:GetManual() then return end
	if CurTime() > (self.NextHint or 0) then
		self.NextHint = CurTime() + .1
		self.Hint = FindPettable(pl)
	end
	local ent = self.Hint
	if not IsValid(ent) then return end
	local at = (HeadTop(ent) + Vector(0, 0, 9)):ToScreen()
	if not at.visible then return end
	local key = (input.LookupBinding("+attack", true) or "+attack"):upper()
	draw.SimpleTextOutlined("Hold " .. key .. " to pet", "Trebuchet18", at.x, at.y, color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_BOTTOM, 1, Color(0, 0, 0, 200))
end
