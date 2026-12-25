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
-- for player models without the attachment
local PALM_OFFSET, tmpang = Vector(4.5, -3, 0), Angle()

function SWEP:DrawWorldModel(flags)
	local owner = self:GetOwner()

	if not IsValid(owner) then
		mug.DrawMug(self, flags)
		mug.DrawContents(self, self:GetWorldTransformMatrix())

		return
	end

	local index = owner:LookupAttachment("anim_attachment_RH")
	local hand = index and index > 0 and owner:GetAttachment(index)

	if hand then
		local pos, ang = LocalToWorld(HAND_OFFSET, HAND_ANGLE, hand.Pos, hand.Ang)
		DrawAt(self, pos, ang, 1)

		return
	end

	local bone = owner:LookupBone("ValveBiped.Bip01_R_Hand")
	local palm = bone and owner:GetBoneMatrix(bone)
	if not palm then return end
	tmpang:SetUnpacked(0, owner:EyeAngles().y - 90, 0)
	DrawAt(self, palm * PALM_OFFSET, tmpang, 1)
end
