AddCSLuaFile()

-- See autorun/picture_mug.lua

local mug = picture_mug

SWEP.Base = "weapon_base"
SWEP.PrintName = "Picture Mug"
SWEP.Author = "Zeni, Yagira, EgrOnWire, TW1STaL1CKY, Divanios (Coffee Cup), Python1320"
SWEP.Purpose = "Stay hydrated"
SWEP.Instructions = "Mouse1: hold to drink\nMouse2: cheer\nReload: change the picture\nWalk + reload: put it down\nFill it in water or at a bucket"
SWEP.Category = "Fun + Games"
SWEP.Spawnable = false -- it comes from sent_mug
SWEP.AdminOnly = false
SWEP.DisableDuplicator = true

SWEP.ViewModel = "models/weapons/cup_v2/c_cup.mdl" -- only its hands and movement
SWEP.WorldModel = mug.MODEL
SWEP.ViewModelFOV = 50
SWEP.UseHands = false -- drawn in PreDrawViewModel

SWEP.Slot = 1
SWEP.DrawAmmo = false
SWEP.lobbyok = true

SWEP.Primary.ClipSize = -1
SWEP.Primary.DefaultClip = -1
SWEP.Primary.Automatic = false
SWEP.Primary.Ammo = "none"

SWEP.Secondary.ClipSize = -1
SWEP.Secondary.DefaultClip = -1
SWEP.Secondary.Automatic = false
SWEP.Secondary.Ammo = "none"

local DRINK_TIME, FILL_TIME = 5, 0.7 -- the whole mug
local FILL_RANGE = 80
local STATE_IDLE, STATE_BUSY, STATE_RAISE, STATE_DRINK = 0, 1, 2, 3

local cheers = {
	male = {
		"vo/coast/odessa/male01/nlo_cheer01.wav",
		"vo/coast/odessa/male01/nlo_cheer02.wav",
		"vo/coast/odessa/male01/nlo_cheer03.wav",
		"vo/coast/odessa/male01/nlo_cheer04.wav"
	},
	female = {
		"vo/coast/odessa/female01/nlo_cheer01.wav",
		"vo/coast/odessa/female01/nlo_cheer02.wav",
		"vo/coast/odessa/female01/nlo_cheer03.wav"
	}
}

function SWEP:SetupDataTables()
	mug.SetupDataTables(self)
	self:NetworkVar("Int", 1, "State")
	self:NetworkVar("Float", 1, "StateEnd")
end

function SWEP:Initialize()
	self:SetHoldType("slam")

	if SERVER then
		mug.Reset(self)
		mug.Claim(self)
	end
end

function SWEP:PlayState(state, act)
	self:SendWeaponAnim(act)
	self:SetState(state)
	self:SetStateEnd(CurTime() + self:SequenceDuration())
end

function SWEP:Deploy()
	self:PlayState(STATE_BUSY, ACT_VM_DRAW)

	return true
end

function SWEP:PrimaryAttack()
	if self:GetState() ~= STATE_IDLE or self:GetWater() <= 0 then return end
	self:PlayState(STATE_RAISE, ACT_VM_IDLE_TO_LOWERED)
end

function SWEP:SecondaryAttack()
	if self:GetState() ~= STATE_IDLE then return end
	self:PlayState(STATE_BUSY, ACT_VM_SECONDARYATTACK)

	if SERVER then
		local owner = self:GetOwner()
		local sounds = owner:GetModel():find("female", 1, true) and cheers.female or cheers.male
		owner:EmitSound(sounds[math.random(#sounds)], 65)
	end
end

function SWEP:Reload()
	local owner = self:GetOwner()
	if not owner:KeyPressed(IN_RELOAD) then return end

	if owner:KeyDown(IN_WALK) then
		if SERVER then self:PutDown() end
	elseif CLIENT and IsFirstTimePredicted() then
		mug.OpenMenu(self)
	elseif SERVER and game.SinglePlayer() then
		mug.AskPicture(self, owner)
	end
end

function SWEP:Think()
	local state, over = self:GetState(), CurTime() >= self:GetStateEnd()

	if state == STATE_RAISE or state == STATE_DRINK then
		if not self:GetOwner():KeyDown(IN_ATTACK) or self:GetWater() <= 0 then
			self:PlayState(STATE_BUSY, ACT_VM_LOWERED_TO_IDLE)
		elseif over then
			self:PlayState(STATE_DRINK, ACT_VM_IDLE_LOWERED)
		end
	elseif over then
		self:PlayState(STATE_IDLE, ACT_VM_IDLE)
	end

	if SERVER then
		self:UpdateWater()
	end
end

if SERVER then
	function SWEP:SetDrinking(drinking)
		if drinking == (self.drink_sound ~= nil) then return end

		if drinking then
			local index = self:EntIndex()
			self.drink_sound = CreateSound(self, "weapons/cup/drinking_loop.wav")
			self.drink_sound:PlayEx(1, 100)

			-- Think can also just stop, for example in some vehicles or when the player loses the connection
			timer.Create("weapon_mug_" .. index, 0.5, 0, function()
				if IsValid(self) and self.drink_sound and CurTime() - (self.last_water or 0) < 0.5 then return end
				timer.Remove("weapon_mug_" .. index)

				if IsValid(self) then
					self:SetDrinking(false)
				end
			end)
		else
			self.drink_sound:Stop()
			self.drink_sound = nil
			self:EmitSound("weapons/cup/drinking_end.ogg", 65)
		end
	end

	local trace = {}
	local trace_input = {mask = bit.bor(MASK_SOLID, MASK_WATER), output = trace, start = Vector(), endpos = Vector()}

	function SWEP:IsAtWater()
		local owner = self:GetOwner()
		if owner:WaterLevel() >= 2 then return true end
		trace_input.start:Set(owner:GetShootPos())
		trace_input.endpos:Set(owner:GetAimVector())
		trace_input.endpos:Mul(FILL_RANGE)
		trace_input.endpos:Add(trace_input.start)
		trace_input.filter = owner
		util.TraceLine(trace_input)

		return trace.Hit and (bit.band(trace.Contents, MASK_WATER) ~= 0 or mug.IsBucket(trace.Entity))
	end

	function SWEP:UpdateWater()
		local now = CurTime()
		local drinking = self:GetState() == STATE_DRINK
		self:SetDrinking(drinking)
		if (self.next_water or 0) > now then return end
		local step = math.min(now - (self.last_water or now), 0.2)
		self.last_water, self.next_water = now, now + 0.1
		local water = self:GetWater()

		if drinking then
			self:SetWater(math.max(water - step / DRINK_TIME, 0))
		elseif water < 1 and self:IsAtWater() then
			if water < 0.7 and (self.next_fill_sound or 0) < now then
				self.next_fill_sound = now + 1
				self:EmitSound("ambient/water/water_splash2.wav", 60, 130, 0.3)
			end

			self:SetWater(math.min(water + step / FILL_TIME, 1))
		end
	end

	-- Turns back to the entity
	function SWEP:ToEntity(pos, ang)
		if self.mug_gone then return end

		-- the owner has left the server
		if not IsValid(self.mug_owner) then
			self.mug_owner = IsValid(self.mug_holder) and self.mug_holder or nil
		end

		self:SetDrinking(false)
		local ent = ents.Create("sent_mug")
		if not IsValid(ent) then return end
		ent:SetPos(pos)
		ent:SetAngles(ang)
		ent:Spawn()
		ent:Activate()
		mug.Transfer(self, ent)

		if ent.CPPISetOwner and IsValid(ent.mug_owner) then
			ent:CPPISetOwner(ent.mug_owner)
		end

		self:Remove()

		return ent
	end

	-- On what is in front, or below it. It would break if it was dropped.
	function SWEP:PutDown()
		local owner = self:GetOwner()
		local start = owner:GetShootPos()

		local tr = util.TraceHull({
			start = start,
			endpos = start + owner:GetAimVector() * 70,
			mins = Vector(-3.5, -3.5, -3.2),
			maxs = Vector(3.5, 3.5, 3.2),
			filter = owner
		})

		if tr.HitNormal.z < 0.7 then
			tr = util.TraceHull({
				start = tr.HitPos,
				endpos = tr.HitPos - Vector(0, 0, 200),
				mins = Vector(-3.5, -3.5, -3.2),
				maxs = Vector(3.5, 3.5, 3.2),
				filter = owner
			})
		end

		local ent = self:ToEntity(tr.HitPos, Angle(0, owner:EyeAngles().y + 180, 0))
		if not ent then return end

		if tr.HitPos:Distance2D(owner:GetPos()) < 28 then
			ent.mug_avoid = owner
			ent:SetCollisionGroup(COLLISION_GROUP_WEAPON)
		end

		-- back to what they had before
		local previous = self.previous_weapon

		if not previous or not owner:HasWeapon(previous) then
			previous = nil

			for _, wep in ipairs(owner:GetWeapons()) do
				if wep ~= self then
					previous = wep:GetClass()
					break
				end
			end
		end

		if previous then
			owner:SelectWeapon(previous)
		end
	end

	function SWEP:OnDrop()
		-- not while it is being dropped
		timer.Simple(0, function()
			if IsValid(self) and not IsValid(self:GetOwner()) then
				self:ToEntity(self:GetPos(), Angle(0, self:GetAngles().y, 0))
			end
		end)
	end
end

function SWEP:Holster()
	if SERVER then
		self:SetDrinking(false)
	end

	self:SetState(STATE_BUSY)

	return true
end

function SWEP:OnRemove()
	if SERVER and self.drink_sound then
		self.drink_sound:Stop()
	end
end

if SERVER then return end

local model
local matrix, scale_vector = Matrix(), Vector()

local function DrawAt(wep, pos, ang, scale)
	if not IsValid(model) then
		model = ClientsideModel(mug.MODEL, RENDERGROUP_OTHER)
		if not IsValid(model) then return end
		model:SetNoDraw(true)
	end

	model:SetPos(pos)
	model:SetAngles(ang)
	model:SetModelScale(scale)
	model:SetupBones()
	mug.DrawMug(model)

	scale_vector:SetUnpacked(scale, scale, scale)
	matrix:Identity()
	matrix:SetTranslation(pos)
	matrix:SetAngles(ang)
	matrix:Scale(scale_vector)
	mug.DrawContents(wep, matrix)
end

local BONE_OFFSET, BONE_ANGLE, BONE_SCALE = Vector(3.65, 0.3, 0), Angle(0, -90, 180), 1.15
local NO_BONE_OFFSET, NO_BONE_ANGLE = Vector(20, -7, -7), Angle(0, 200, 0)

-- The hands with this mug instead of the coffee cup
function SWEP:PreDrawViewModel(vm)
	vm:SetupBones()
	local hands = self:GetOwner():GetHands()

	if IsValid(hands) then
		hands:DrawModel()
	end

	local bone = vm:LookupBone("mug_base")
	local hold = bone and vm:GetBoneMatrix(bone)

	if hold then
		local pos, ang = LocalToWorld(BONE_OFFSET, BONE_ANGLE, hold:GetTranslation(), hold:GetAngles())
		DrawAt(self, pos, ang, BONE_SCALE)
	else -- does not have the coffee cup
		local pos, ang = LocalToWorld(NO_BONE_OFFSET, NO_BONE_ANGLE, EyePos(), EyeAngles())
		DrawAt(self, pos, ang, BONE_SCALE)
	end

	return true
end

-- Same place in the hand as the coffee cup has
local HAND_ANGLE = Angle(0, 180, 0)
HAND_ANGLE:RotateAroundAxis(HAND_ANGLE:Forward(), -20)
local HAND_OFFSET = HAND_ANGLE:Right() * 4.4 - HAND_ANGLE:Forward() * 1.4 - HAND_ANGLE:Up() * 0.4
HAND_ANGLE:RotateAroundAxis(HAND_ANGLE:Up(), -90)
-- the handle goes inside the fingers
local GRIP_OFFSET, GRIP_ANGLE = Vector(-1.3, 0, 0.9), Angle(0, 85, 0)
HAND_OFFSET, HAND_ANGLE = LocalToWorld(GRIP_OFFSET, GRIP_ANGLE, HAND_OFFSET, HAND_ANGLE)

-- Others see the arm lifting the mug to the mouth, player models have no animation for it.
-- The callback only exists while somebody is drinking.
local RAISE_TIME = 0.6
local RIM_UP, RIM_SIDE = 2.9, 2.2 -- from the middle of the mug to where the lips are
local MUG_TURN = 30 -- how much the hand turns inwards
local MOUTH_OFFSET = Vector(1.5, -6, 0) -- from the head bone, when there is no mouth attachment
local ARM = {"ValveBiped.Bip01_R_UpperArm", "ValveBiped.Bip01_R_Forearm", "ValveBiped.Bip01_R_Hand", "ValveBiped.Bip01_Head1"}
local ELBOW_OUT = Vector(-0.2, -0.45, -1) -- forward, left, up
local origin = Vector()

-- Which bones move with the upper arm (1), the forearm (2) and the hand (3)
local function FindArm(ply)
	local ids = {}

	for i, name in ipairs(ARM) do
		ids[i] = ply:LookupBone(name)
		if not ids[i] then return false end
	end

	local arm = {ids = ids, bones = {}, model = ply:GetModel()}

	for bone = 0, ply:GetBoneCount() - 1 do
		local parent = bone

		while parent and parent >= 0 do
			local part = parent == ids[3] and 3 or parent == ids[2] and 2 or parent == ids[1] and 1

			if part then
				arm.bones[bone] = part
				break
			end

			parent = ply:GetBoneParent(parent)
		end
	end

	return arm
end

local function Frame(pos, dir, up)
	local frame = Matrix()
	frame:SetTranslation(pos)
	frame:SetAngles(dir:AngleEx(up))

	return frame
end

-- The part of vec which is not along the unit vector dir
local function Across(vec, dir)
	return vec - dir * vec:Dot(dir)
end

local function RaiseArm(ply)
	local wep = ply:GetActiveWeapon()
	local arm, raise = wep.mug_arm, wep.mug_raise
	if not arm or not wep.mug_in_hand or not wep.mug_mouth or not raise or raise <= 0 then return end
	local ids = arm.ids
	local upper, fore = ply:GetBoneMatrix(ids[1]), ply:GetBoneMatrix(ids[2])
	local hand, head = ply:GetBoneMatrix(ids[3]), ply:GetBoneMatrix(ids[4])
	if not (upper and fore and hand and head) then return end
	raise = raise * raise * (3 - 2 * raise)

	-- where the mug is and where it should be
	local yaw = Angle(0, ply:EyeAngles().y, 0)
	local forward, left = yaw:Forward(), -yaw:Right()
	local lean = -(20 + 40 * (1 - wep:GetWater())) -- more when there is less left
	-- and with the head, so that it does not go through the face
	lean = lean + math.Clamp(math.deg(math.asin(math.Clamp(-head:GetRight().z, -1, 1))), -40, 70)
	local held = hand * wep.mug_in_hand
	local ang = Angle(0, held:GetAngles().y + MUG_TURN, 0)
	ang:RotateAroundAxis(left, lean)
	local tilt = Angle(yaw)
	tilt:RotateAroundAxis(left, lean)
	local mouth = head * wep.mug_mouth
	local target = Matrix()
	target:SetTranslation(LerpVector(raise, held:GetTranslation(), mouth - tilt:Up() * RIM_UP + tilt:Forward() * RIM_SIDE))
	target:SetAngles(LerpAngle(raise, held:GetAngles(), ang))
	target:Mul(wep.mug_in_hand:GetInverse())

	-- bend the arm so that the hand gets there
	local shoulder, elbow, wrist = upper:GetTranslation(), fore:GetTranslation(), hand:GetTranslation()
	local upper_len, fore_len = shoulder:Distance(elbow), elbow:Distance(wrist)
	local goal = target:GetTranslation()
	local dir = goal - shoulder
	local dist = math.Clamp(dir:Length(), math.abs(upper_len - fore_len) + 0.5, upper_len + fore_len - 0.1)
	dir:Normalize()
	goal = shoulder + dir * dist
	local old_dir = (wrist - shoulder):GetNormalized()
	local old_pole = Across(elbow - shoulder, old_dir):GetNormalized()
	local out = forward * ELBOW_OUT.x + left * ELBOW_OUT.y
	out.z = out.z + ELBOW_OUT.z
	local pole = Across(LerpVector(raise, old_pole, out:GetNormalized()), dir):GetNormalized()
	local along = (upper_len * upper_len - fore_len * fore_len + dist * dist) / (2 * dist)
	local new_elbow = shoulder + dir * along + pole * math.sqrt(math.max(upper_len * upper_len - along * along, 0))
	target:SetTranslation(goal)

	local move_upper = Frame(shoulder, new_elbow - shoulder, pole) * Frame(shoulder, elbow - shoulder, old_pole):GetInverse()
	local move_fore = Frame(new_elbow, goal - new_elbow, pole) * Frame(elbow, wrist - elbow, old_pole):GetInverse()
	local move_hand = target * hand:GetInverse()

	for bone, part in pairs(arm.bones) do
		local mat = ply:GetBoneMatrix(bone)

		if mat then
			ply:SetBoneMatrix(bone, (part == 1 and move_upper or part == 2 and move_fore or move_hand) * mat)
		end
	end
end

local raising = {} -- player = callback

local function StopRaising(ply)
	local id = raising[ply]
	raising[ply] = nil

	if id and IsValid(ply) then
		ply:RemoveCallback("BuildBonePositions", id)
	end
end

function SWEP:UpdateRaise(owner)
	local frame = FrameNumber()
	if self.raise_frame == frame then return end
	local skipped = self.raise_frame ~= frame - 1
	self.raise_frame = frame
	local state = self:GetState()
	local goal = (state == STATE_RAISE or state == STATE_DRINK) and 1 or 0
	local raise = self.mug_raise or 0
	if raise == 0 and goal == 0 then return end
	self.mug_raise = skipped and goal or math.Approach(raise, goal, FrameTime() / RAISE_TIME)

	if self.mug_arm == nil or self.mug_arm and self.mug_arm.model ~= owner:GetModel() then
		self.mug_arm = FindArm(owner)
		self.mug_in_hand, self.mug_mouth = nil, nil
	end

	if raising[owner] or not self.mug_arm or self.mug_raise == 0 then return end

	raising[owner] = owner:AddCallback("BuildBonePositions", function(ply)
		local wep = ply:GetActiveWeapon()

		if IsValid(wep) and wep:GetClass() == "weapon_mug" then
			RaiseArm(ply)
		end
	end)

	local name = "weapon_mug_raise_" .. owner:EntIndex()

	timer.Create(name, 0.2, 0, function()
		local wep = IsValid(owner) and owner:GetActiveWeapon()
		if IsValid(wep) and wep:GetClass() == "weapon_mug" and (wep.mug_raise or 0) > 0 and wep.raise_frame > FrameNumber() - 200 then return end
		timer.Remove(name)
		StopRaising(owner)
	end)
end

-- How the mug is in the hand and where the mouth is, these stay the same when the arm moves
function SWEP:RememberHand(owner, pos, ang)
	if not self.mug_arm or self.mug_in_hand and self.mug_raise > 0 and self.mug_mouth then return end
	local hand, head = owner:GetBoneMatrix(self.mug_arm.ids[3]), owner:GetBoneMatrix(self.mug_arm.ids[4])
	if not hand or not head then return end
	local held = Matrix()
	held:SetTranslation(pos)
	held:SetAngles(ang)
	local in_hand = hand:GetInverse() * held
	local index = owner:LookupAttachment("mouth")
	local mouth = index and index > 0 and owner:GetAttachment(index)
	local offset = mouth and WorldToLocal(mouth.Pos, mouth.Ang, head:GetTranslation(), head:GetAngles())
	self.mug_mouth = offset and offset:DistToSqr(origin) < 30 * 30 and offset or MOUTH_OFFSET
	self.mug_in_hand = in_hand
end

-- for player models without the attachment, from the hand bone
local PALM_OFFSET, PALM_ANGLE = LocalToWorld(GRIP_OFFSET, GRIP_ANGLE, Vector(4.1, -6, -1.1), Angle(20, -90, -180))

function SWEP:DrawInHand(owner, pos, ang)
	if self.mug_arm then
		self:RememberHand(owner, pos, ang)
		local hand = self.mug_raise > 0 and owner:GetBoneMatrix(self.mug_arm.ids[3])

		if hand and self.mug_in_hand then
			local held = hand * self.mug_in_hand
			pos, ang = held:GetTranslation(), held:GetAngles()
		end
	end

	DrawAt(self, pos, ang, 1)
end

function SWEP:DrawWorldModel(flags)
	local owner = self:GetOwner()

	if not IsValid(owner) then
		mug.DrawMug(self, flags)
		mug.DrawContents(self, self:GetWorldTransformMatrix())

		return
	end

	self:UpdateRaise(owner)
	local index = owner:LookupAttachment("anim_attachment_RH")
	local hand = index and index > 0 and owner:GetAttachment(index)

	if hand then
		local pos, ang = LocalToWorld(HAND_OFFSET, HAND_ANGLE, hand.Pos, hand.Ang)
		self:DrawInHand(owner, pos, ang)

		return
	end

	local bone = owner:LookupBone("ValveBiped.Bip01_R_Hand")
	local palm = bone and owner:GetBoneMatrix(bone)
	if not palm then return end
	local pos, ang = LocalToWorld(PALM_OFFSET, PALM_ANGLE, palm:GetTranslation(), palm:GetAngles())
	self:DrawInHand(owner, pos, ang)
end
