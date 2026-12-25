AddCSLuaFile()

-- See autorun/picture_mug.lua

local mug = picture_mug

ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Picture Mug"
ENT.Author = "Python1320, Statek"
ENT.Information = "Use: drink from it, walk + use: pick it up. Choose the picture from the context menu."
ENT.Category = "Fun + Games"
ENT.Spawnable = true
ENT.AdminOnly = false
-- there can only be a few of them
ENT.DoNotDuplicate = true
ENT.DisableDuplicator = true
ENT.RenderGroup = RENDERGROUP_BOTH

function ENT:SetupDataTables()
	mug.SetupDataTables(self)
	self:NetworkVar("Bool", 0, "Pouring")
end

if CLIENT then
	function ENT:Draw(flags)
		mug.DrawMug(self, flags)
	end

	function ENT:DrawTranslucent()
		if self:GetPos():DistToSqr(EyePos()) > mug.DRAW_DISTANCE then return end
		mug.DrawContents(self, self:GetWorldTransformMatrix())
	end

	function ENT:Think()
		if self:GetPouring() then mug.PourEffect(self) end
	end

	return
end

local HEALTH = 5
local BREAK_SPEED = 140 -- the same as the prop, a fall of about 17 units
local POUR_TIME, FILL_TIME = 1.2, 0.7 -- the whole mug

function ENT:SpawnFunction(ply, tr, class)
	if not tr.Hit then return end

	local ok, reason = mug.CanSpawn(ply)

	if not ok then
		ply:ChatPrint(reason)

		return
	end

	local ent = ents.Create(class)
	ent:SetPos(tr.HitPos + tr.HitNormal * 3.2)
	ent:SetAngles(Angle(0, ply:EyeAngles().y + 180, 0)) -- the picture towards the player
	ent.mug_owner = ply
	ent:Spawn()
	ent:Activate()
	mug.AskPicture(ent, ply, true)

	return ent
end

function ENT:Initialize()
	self:SetModel(mug.MODEL)
	self:PhysicsInit(SOLID_VPHYSICS)
	self:SetMoveType(MOVETYPE_VPHYSICS)
	self:SetSolid(SOLID_VPHYSICS)
	self:SetUseType(SIMPLE_USE)
	self:SetHealth(HEALTH)
	self:PrecacheGibs()
	mug.Reset(self)
	mug.Claim(self)
	self:PhysWake()
end

-- To the hand, returns the weapon
function ENT:Equip(ply)
	if self.mug_gone or ply:HasWeapon("weapon_mug") then return end
	-- needs the content of the coffee cup
	if not file.Exists(weapons.GetStored("weapon_mug").ViewModel, "GAME") then return end
	local previous = ply:GetActiveWeapon()
	local wep = ply:Give("weapon_mug")
	if not IsValid(wep) then return end

	-- was not allowed to take it
	if wep:GetOwner() ~= ply then
		wep:Remove()

		return
	end

	mug.Transfer(self, wep)
	wep.mug_holder = ply
	wep.previous_weapon = IsValid(previous) and previous:GetClass()
	ply:SelectWeapon("weapon_mug")
	self:Remove()

	return wep
end

function ENT:Use(ply)
	if not ply:IsPlayer() or self:IsPlayerHolding() or self.mug_gone then return end

	if ply:KeyDown(IN_WALK) or not self:Equip(ply) then
		ply:PickupObject(self)
	end
end

function ENT:Break(attacker)
	if self.mug_gone then return end
	self.mug_gone = true
	hook.Run("PropBreak", attacker, self)
	self:EmitSound("Pottery.Break")

	if self:GetWater() > 0.2 then
		self:EmitSound("ambient/water/water_splash" .. math.random(1, 3) .. ".wav", 65, 120, 0.4)
	end

	self:GibBreakClient(self:GetVelocity())
	self:Remove()
end

function ENT:OnTakeDamage(dmg)
	self:TakePhysicsDamage(dmg)
	self:SetHealth(self:Health() - dmg:GetDamage())

	if self:Health() <= 0 then
		self:Break(dmg:GetAttacker())
	end
end

function ENT:PhysicsCollide(data)
	if data.Speed < BREAK_SPEED or self.mug_breaking then return end
	self.mug_breaking = true
	local other = data.HitEntity

	-- not during the collision
	timer.Simple(0, function()
		if not IsValid(self) then return end
		self.mug_breaking = nil
		if not IsValid(other) then other = game.GetWorld() end
		local dmg = DamageInfo()
		dmg:SetDamage(HEALTH)
		dmg:SetDamageType(DMG_CRUSH)
		dmg:SetAttacker(other)
		dmg:SetInflictor(other)
		self:TakeDamageInfo(dmg)
	end)
end

-- The ladle or another mug was poured on it
function ENT:OnWatered(_, amount)
	if self:GetUp().z < 0.5 then return end
	self:SetWater(math.min(self:GetWater() + (amount or 1), 1))
end

function ENT:SetPourSound(play)
	if play and not self.pour_sound then
		self.pour_sound = CreateSound(self, "ambient/water/leak_1.wav")
		self.pour_sound:PlayEx(0.4, 130)
	elseif not play and self.pour_sound then
		self.pour_sound:Stop()
		self.pour_sound = nil
	end
end

local trace = {}
local trace_input = {mask = bit.bor(MASK_SOLID, MASK_WATER), output = trace, start = Vector(), endpos = Vector()}

-- Same effect as pouring with the ladle, but a mug only has half as much
function ENT:PourOn(amount)
	local owner = self.mug_owner
	if not IsValid(owner) then return end
	trace_input.start:Set(self:WorldSpaceCenter())
	trace_input.endpos:Set(trace_input.start)
	trace_input.endpos.z = trace_input.start.z - 500
	trace_input.filter = self
	util.TraceLine(trace_input)
	if not trace.Hit then return end
	local ent = trace.Entity

	if IsValid(ent) then
		if ent:IsOnFire() then ent:Extinguish() end
		if ent.OnWatered then ent:OnWatered(owner, amount) end
	end

	if amount >= 0.3 then
		hook.Run("LadlePour", owner, table.Copy(trace), amount * 0.5)
	end
end

function ENT:Think()
	local now = CurTime()
	local step = math.min(now - (self.last_think or now), 0.3)
	self.last_think = now
	local water = self:GetWater()
	local new = water

	-- does not touch who put it down at their own feet until they have moved
	if self.mug_avoid and (not IsValid(self.mug_avoid) or self:GetPos():Distance2D(self.mug_avoid:GetPos()) > 28) then
		self.mug_avoid = nil
		self:SetCollisionGroup(COLLISION_GROUP_NONE)
	end

	local up = self:GetUp().z
	local in_water = self:WaterLevel() > 0
	local pouring = false

	if in_water or water < 0.98 and up > 0.5 and self:IsMoving() and mug.IsNearBucket(self:WorldSpaceCenter()) then
		new = math.min(water + step / FILL_TIME, 1)
	elseif water > 0 then
		local held = mug.GetHeldWater(up)
		pouring = water > held + (self:GetPouring() and 0 or 0.02)

		if pouring then
			new = math.max(water - step / POUR_TIME, held)
		end
	end

	if new ~= water then
		self:SetWater(new)

		if new > water and water < 0.7 and (self.next_fill_sound or 0) < now then
			self.next_fill_sound = now + 1
			self:EmitSound("ambient/water/water_splash2.wav", 60, 130, 0.3)
		end
	end

	if pouring then
		self.poured = (self.poured or 0) + water - new
	end

	if self.poured and (not pouring or self.poured >= 0.6 or new == 0) then
		self:PourOn(self.poured)
		self.poured = nil
	end

	if pouring ~= self:GetPouring() then
		self:SetPouring(pouring)
		self:SetPourSound(pouring)
	end

	self:NextThink(now + (self:IsMoving() and 0.05 or 0.25))

	return true
end

function ENT:IsMoving()
	local phys = self:GetPhysicsObject()

	return self:IsPlayerHolding() or self:GetPouring() or IsValid(phys) and not phys:IsAsleep()
end

function ENT:OnRemove()
	self:SetPourSound(false)
end
