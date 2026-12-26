-- npc_awebo: a very territorial willow ptarmigan in winter plumage.
-- Warns with soft clucks, flies at your face, backs off, sometimes perches on your head.
-- Turn your back on it for a while and it calms down.
-- Can be petted with +use, at your own risk. Running at it may startle it away.
AddCSLuaFile()

require("hookgroup")

-- Hooks that are only needed while there is a bird around. Every bird activates the
-- group with itself as the id: the first one adds the hooks, the last one removes them.
--   server: while a bird exists
--   client: while a bird is in PVS
local hooks = hookgroup.NewObj("npc_awebo")

ENT.Type      = "anim"
ENT.Base      = "base_anim"
ENT.PrintName = "Awebo"
ENT.Category  = "Animals"
ENT.Model     = "models/pigeon.mdl"
ENT.Spawnable = false -- spawned from the NPC tab
ENT.AutomaticFrameAdvance = true

list.Set("NPC", "npc_awebo", {
	Name = "Awebo",
	Class = "npc_awebo",
	Category = "Animals",
})

local ST_IDLE, ST_WARN, ST_CHARGE, ST_BACKOFF, ST_TOLATCH, ST_LATCHED, ST_LAND, ST_DEAD = 0, 1, 2, 3, 4, 5, 6, 7
local ST_PET, ST_FLEE = 8, 9
local FLYING = { [ST_CHARGE] = true, [ST_BACKOFF] = true, [ST_TOLATCH] = true, [ST_LAND] = true, [ST_FLEE] = true }

local SCALE = 1.35
local MATNAME = "awebo_sheet_v1" -- created on the client from the URLImage texture

function ENT:SetupDataTables()
	self:NetworkVar("Int", 0, "AweboState")
	self:NetworkVar("Float", 0, "Anger") -- 0..1
	self:NetworkVar("Float", 1, "NextPet")
	self:NetworkVar("Entity", 0, "Target")
end

local PET_RANGE = 100

function ENT:CanBePetted()
	local state = self:GetAweboState()
	return (state == ST_IDLE or state == ST_WARN) and CurTime() >= self:GetNextPet()
end

-- The bird this player would pet with +use. The HUD hint and the server both ask this.
-- The activators of the hook group are the birds to choose from.
-- It is small and low, so looking roughly at it is enough.
local function petTarget(ply)
	if not ply:Alive() or ply:InVehicle() then return end
	local eye, aim = ply:EyePos(), ply:GetAimVector()
	local best, bestdot = nil, .93
	for ent in pairs(hooks:GetActivators()) do
		local dir = IsValid(ent) and ent:WorldSpaceCenter() - eye
		if dir and dir:Length() < PET_RANGE and ent:CanBePetted() then
			dir:Normalize()
			local dot = dir:Dot(aim)
			if dot > bestdot then best, bestdot = ent, dot end
		end
	end
	if not best then return end
	local tr = util.TraceLine({ start = eye, endpos = best:WorldSpaceCenter(), filter = ply, mask = MASK_SOLID })
	if tr.Hit and tr.Entity ~= best then return end
	return best
end

if SERVER then

local cv_damage = CreateConVar("awebo_damage", "2", FCVAR_ARCHIVE, "Most HP one awebo peck takes (random from 1 up to this)", 0, 100)
local cv_range  = CreateConVar("awebo_range", "420", FCVAR_ARCHIVE, "Awebo territory radius", 50, 4000)
local cv_ignore = GetConVar("ai_ignoreplayers")

local HULL_MIN, HULL_MAX = Vector(-7, -7, 0), Vector(7, 7, 15)
local GIVE_UP_AWAY = 4     -- seconds of being faced away from before it stops
local CALM_TIME    = 8     -- seconds it then stays calm
local PET_LIKES    = .2    -- chance that petting makes it turn to you and stay
local PET_ATTACKS  = .4    -- chance that it attacks; otherwise it flies away
local STARTLE      = .35   -- chance to fly away when someone runs at it
local STARTLE_DIST, STARTLE_SPEED = 190, 240

function ENT:SpawnFunction(ply, tr, class)
	if not tr.Hit then return end
	local ent = ents.Create(class)
	ent:SetPos(tr.HitPos + tr.HitNormal * 4)
	ent:Spawn()
	ent:Activate()
	return ent
end

function ENT:Initialize()
	self:SetModel("models/pigeon.mdl")
	self:SetModelScale(SCALE)
	self:SetSubMaterial(0, "!" .. MATNAME) -- networked, so it has to be set here
	self:SetMoveType(MOVETYPE_FLY)
	self:SetSolid(SOLID_BBOX)
	self:SetCollisionBounds(HULL_MIN, HULL_MAX)
	self:SetCollisionGroup(COLLISION_GROUP_WEAPON) -- shootable, never blocks players
	self:SetHealth(30)
	self:SetMaxHealth(30)
	self:SetUseType(SIMPLE_USE)
	hooks:Activate(self)
	self:SetAngles(Angle(0, self:GetAngles().y, 0))
	self.AwayTime, self.NextScan, self.CalmUntil, self.NextWander = 0, 0, 0, 0
	self:EnterState(ST_IDLE)
end

function ENT:OnRemove()
	hooks:Deactivate(self)
end

function ENT:Anim(name, rate)
	if self.CurAnim ~= name then
		local seq = self:LookupSequence(name)
		if seq and seq >= 0 then
			self:ResetSequence(seq)
			self:SetCycle(0)
		end
		self.CurAnim = name
	end
	self:SetPlaybackRate(rate or 1)
end

function ENT:EnterState(state)
	local old = self:GetAweboState()
	if old == ST_LATCHED and state ~= ST_LATCHED then self:SetOwner(NULL) end
	self:SetAweboState(state)
	self.StateStart = CurTime()
	self.Goal = nil
end

function ENT:StateTime() return CurTime() - self.StateStart end

function ENT:ValidTarget(ply)
	return IsValid(ply) and ply:IsPlayer() and ply:Alive()
		and (not IsValid(self.OnlyTarget) or self.OnlyTarget == ply)
		and ply:GetObserverMode() == OBS_MODE_NONE
		and (ply:GetMoveType() ~= MOVETYPE_NOCLIP or ply:InVehicle())
		and not ply:IsFlagSet(FL_NOTARGET)
		and not (ply.IsAFK and ply:IsAFK())
		and not (cv_ignore and cv_ignore:GetBool())
end

function ENT:CanSeePlayer(ply)
	local tr = util.TraceLine({
		start = self:WorldSpaceCenter(), endpos = ply:EyePos(),
		filter = { self, ply, ply:GetVehicle() }, mask = MASK_SOLID_BRUSHONLY,
	})
	return not tr.Hit
end

function ENT:FindTarget()
	local best, bestd = nil, cv_range:GetFloat() ^ 2
	local pos = self:GetPos()
	for _, ply in ipairs(player.GetAll()) do
		local d = ply:GetPos():DistToSqr(pos)
		if d < bestd and self:ValidTarget(ply) and self:CanSeePlayer(ply) then best, bestd = ply, d end
	end
	return best
end

local function facing(ply, pos)
	local dir = pos - ply:EyePos()
	dir:Normalize()
	return ply:GetAimVector():Dot(dir)
end

function ENT:CalmDown()
	self.CalmUntil = CurTime() + CALM_TIME
	self.AwayTime = 0
	self:SetAnger(0)
	self:SetTarget(NULL)
	self:EnterState(self:Grounded() and ST_IDLE or ST_LAND)
end

function ENT:Attack(ply)
	self:SetTarget(ply)
	self:SetAnger(1)
	self.AwayTime, self.CalmUntil = 0, 0
	self.Flurry = nil
	self.Charges = math.random(2, 4)
	self:EnterState(ST_CHARGE)
end

-- Fly off, away from pos, to the most open spot that has dry ground under it.
function ENT:Flee(pos)
	local from = self:GetPos() + Vector(0, 0, 4)
	local away = from - pos
	away.z = 0
	if away:LengthSqr() < 1 then away = self:GetForward() end
	away:Normalize()
	local best, bestscore = from + Vector(0, 0, 60), -1
	for _ = 1, 10 do
		local dir = Vector(away)
		dir:Rotate(Angle(0, math.Rand(-70, 70), 0))
		local tr = util.TraceHull({ start = from, endpos = from + dir * math.Rand(400, 650) + Vector(0, 0, math.Rand(90, 190)),
			mins = HULL_MIN, maxs = HULL_MAX, filter = self, mask = MASK_SOLID })
		local down = util.TraceLine({ start = tr.HitPos, endpos = tr.HitPos - Vector(0, 0, 1500),
			filter = self, mask = bit.bor(MASK_SOLID, MASK_WATER) })
		local score = tr.HitPos:Distance(from) * (tr.StartSolid and 0 or 1)
		if not down.Hit or down.HitSky or bit.band(util.PointContents(down.HitPos - Vector(0, 0, 2)), MASK_WATER) ~= 0 then
			score = score * .1
		end
		if score > bestscore then best, bestscore = tr.HitPos, score end
	end
	self:SetTarget(NULL)
	self:SetAnger(0)
	self.Flurry = nil
	self:EnterState(ST_FLEE)
	self.Goal = best
end

function ENT:Use(ply)
	if not (IsValid(ply) and ply:IsPlayer()) or self.Held or not self:CanBePetted() then return end
	self:SetNextPet(CurTime() + 2)
	ply:DoAnimationEvent(ACT_GMOD_GESTURE_ITEM_GIVE)
	local roll = math.random()
	if roll < PET_LIKES then
		self:SetTarget(ply)
		self:SetAnger(0)
		self.PetFor = math.Rand(4, 7)
		self:EnterState(ST_PET)
	elseif roll < PET_LIKES + PET_ATTACKS and self:ValidTarget(ply) then
		self:Attack(ply)
	else
		self:Flee(ply:GetPos())
	end
end

-- Someone running straight at it? One roll per run-up.
function ENT:CheckStartle(now)
	if now < (self.NextStartleCheck or 0) then return end
	self.NextStartleCheck = now + .1
	if cv_ignore and cv_ignore:GetBool() then return end
	local pos = self:GetPos()
	for _, ply in ipairs(player.GetAll()) do
		local to = pos - ply:GetPos()
		if to:LengthSqr() < STARTLE_DIST ^ 2 and ply:Alive() and ply:GetMoveType() == MOVETYPE_WALK
			and not ply:IsFlagSet(FL_NOTARGET) then
			to.z = 0
			to:Normalize()
			if ply:GetVelocity():Dot(to) > STARTLE_SPEED and self:CanSeePlayer(ply) then
				self.NextStartleCheck = now + 2
				if math.random() < STARTLE then
					self:Flee(ply:GetPos())
					return true
				end
				return
			end
		end
	end
end

function ENT:Grounded()
	local p = self:GetPos()
	local tr = util.TraceHull({ start = p + Vector(0, 0, 2), endpos = p - Vector(0, 0, 3),
		mins = HULL_MIN, maxs = HULL_MAX, filter = self, mask = MASK_SOLID })
	return tr.Hit, tr
end

function ENT:TurnTo(yaw, speed, dt)
	self:SetAngles(Angle(0, math.ApproachAngle(self:GetAngles().y, yaw, speed * dt), 0))
end

-- Steer the velocity toward a goal; flapping birds overshoot a bit.
function ENT:FlyTo(goal, speed, accel, dt)
	local want = goal - self:GetPos()
	local dist = want:Length()
	want:Normalize()
	want:Mul(math.min(speed, dist * 6))
	local vel = self:GetVelocity()
	vel = vel + (want - vel) * math.min(accel * dt, 1)
	self:SetLocalVelocity(vel)
	return dist
end

function ENT:Peck(ply)
	local dmg = cv_damage:GetInt()
	if dmg > 0 then
		local info = DamageInfo()
		info:SetDamage(math.random(1, dmg))
		info:SetDamageType(DMG_SLASH)
		info:SetAttacker(self)
		info:SetInflictor(self)
		info:SetDamagePosition(ply:EyePos())
		ply:TakeDamageInfo(info)
	end
	ply:ViewPunch(Angle(math.Rand(-3, 1), math.Rand(-3, 3), math.Rand(-2, 2)))
end

function ENT:PickBackoff(ply)
	local eye = ply:EyePos()
	local away = self:GetPos() - eye
	away.z = 0
	if away:LengthSqr() < 1 then away = ply:GetForward() end
	away:Normalize()
	away:Rotate(Angle(0, math.Rand(-50, 50), 0))
	local goal = eye + away * math.Rand(90, 170) + Vector(0, 0, math.Rand(-10, 35))
	local tr = util.TraceHull({ start = self:GetPos(), endpos = goal, mins = HULL_MIN, maxs = HULL_MAX,
		filter = { self, ply }, mask = MASK_SOLID })
	return tr.HitPos
end

local think = {}

think[ST_IDLE] = function(self, dt)
	local grounded = self:Grounded()
	if not grounded then return self:EnterState(ST_LAND) end

	local now = CurTime()
	if now > self.NextWander then
		self.WalkUntil = now + math.Rand(.6, 2)
		self.NextWander = self.WalkUntil + math.Rand(2, 6)
		self.WalkYaw = self:GetAngles().y + math.Rand(-120, 120)
		self.IdleAnim = math.random() < .4 and "Eat_A" or "Idle01"
	end
	if self.WalkUntil and now < self.WalkUntil then
		self:TurnTo(self.WalkYaw, 200, dt)
		local dir = self:GetForward() * 18
		local p = self:GetPos() + dir * .8 + Vector(0, 0, 4)
		-- don't walk off ledges or into walls
		local down = util.TraceLine({ start = p, endpos = p - Vector(0, 0, 24), filter = self, mask = MASK_SOLID })
		if down.Hit and not down.StartSolid then
			self:SetLocalVelocity(dir)
			self:Anim("Walk", 1)
		else
			self.WalkUntil = 0
		end
	else
		self:SetLocalVelocity(vector_origin)
		self:Anim(self.IdleAnim or "Idle01", 1)
	end

	if now > self.NextScan then
		self.NextScan = now + .4
		if now > self.CalmUntil then
			local ply = self:FindTarget()
			if ply then
				self:SetTarget(ply)
				self:SetAnger(.1)
				self.AwayTime = 0
				self:EnterState(ST_WARN)
			end
		end
	end
end

think[ST_WARN] = function(self, dt, ply, dist)
	if not self:Grounded() then return self:EnterState(ST_LAND) end
	local range = cv_range:GetFloat()
	self:SetLocalVelocity(vector_origin)
	self:TurnTo((ply:GetPos() - self:GetPos()):Angle().y, 360, dt)
	self:Anim("Idle01", 1.4)

	-- The closer you are and the more you stare, the angrier it gets.
	local close = 1 - math.Clamp(dist / range, 0, 1)
	local gain = facing(ply, self:WorldSpaceCenter()) > .3 and (.03 + close * .16) or -.06
	if dist > range * 1.2 then gain = -.15 end
	local anger = math.Clamp(self:GetAnger() + gain * dt, 0, 1)
	self:SetAnger(anger)

	if anger <= 0 then return self:CalmDown() end
	if anger >= 1 and self:CanSeePlayer(ply) then
		self.Charges = math.random(2, 4)
		self:EnterState(math.random() < .25 and ST_TOLATCH or ST_CHARGE)
	end
end

think[ST_CHARGE] = function(self, dt, ply, dist)
	local eye = ply:EyePos()
	-- aim at the face, from the front
	local goal = eye + ply:GetAimVector() * 10 - Vector(0, 0, 8)
	local d = self:FlyTo(goal, 420, 7, dt)
	self:TurnTo((eye - self:GetPos()):Angle().y, 720, dt)
	self:Anim("Fly01", 2.4)

	if d < 26 then
		self.Flurry = self.Flurry or CurTime()
		if CurTime() > (self.NextPeck or 0) then
			self.NextPeck = CurTime() + .3
			self:Peck(ply)
		end
	end
	-- beat its wings in your face for a moment, then back off
	if (self.Flurry and CurTime() - self.Flurry > .75) or self:StateTime() > 3.5 then
		self.Flurry = nil
		self.Charges = (self.Charges or 1) - 1
		self:EnterState(ST_BACKOFF)
	end
end

think[ST_BACKOFF] = function(self, dt, ply)
	self.Goal = self.Goal or self:PickBackoff(ply)
	local bob = Vector(0, 0, math.sin(CurTime() * 7) * 5)
	local d = self:FlyTo(self.Goal + bob, 260, 5, dt)
	self:TurnTo((ply:EyePos() - self:GetPos()):Angle().y, 540, dt)
	self:Anim("Fly01", 1.7)
	if (d < 22 and self:StateTime() > .9) or self:StateTime() > 2 then
		if (self.Charges or 0) <= 0 then
			self:SetAnger(.45)
			self:EnterState(ST_LAND)
		elseif math.random() < .3 then
			self:EnterState(ST_TOLATCH)
		else
			self:EnterState(ST_CHARGE)
		end
	end
end

think[ST_TOLATCH] = function(self, dt, ply)
	local top = ply:EyePos() + Vector(0, 0, 9)
	-- come in from above
	local over = self:StateTime() < .7 and Vector(0, 0, 40) or vector_origin
	local d = self:FlyTo(top + over, 380, 8, dt)
	self:TurnTo(ply:EyeAngles().y, 540, dt)
	self:Anim("Fly01", 2)
	if d < 14 and self:StateTime() > .7 and not ply:InVehicle() then
		self:EnterState(ST_LATCHED)
		self:SetLocalVelocity(vector_origin)
		self:SetOwner(ply) -- your own shots go past it: shake it off instead
		self.LatchFor = math.Rand(6, 12)
		self.Shake, self.LastYaw = 0, ply:EyeAngles().y
		self.NextPeck = CurTime() + math.Rand(1.5, 3)
	elseif self:StateTime() > 4 then
		self.Charges = 0
		self:EnterState(ST_BACKOFF)
	end
end

think[ST_LATCHED] = function(self, dt, ply)
	-- clients draw it on the head bone; the server position only has to be close
	self:SetPos(ply:EyePos() + Vector(0, 0, 7))
	self:SetLocalVelocity(vector_origin)
	local yaw = ply:EyeAngles().y
	self:SetAngles(Angle(0, yaw, 0))
	self:Anim("Idle01", 1.2)

	self.Shake = math.max(0, self.Shake + math.abs(math.AngleDifference(yaw, self.LastYaw)) - 260 * dt)
	self.LastYaw = yaw
	if CurTime() > self.NextPeck then
		self.NextPeck = CurTime() + math.Rand(1.5, 3.5)
		self:Peck(ply)
	end
	if self:StateTime() > self.LatchFor or self.Shake > 500 or ply:InVehicle() then
		self.Charges = 0
		self:EnterState(ST_BACKOFF)
	end
end

think[ST_LAND] = function(self, dt)
	local grounded = self:Grounded()
	if grounded and self:StateTime() > .1 then
		self:SetLocalVelocity(vector_origin)
		return self:EnterState(IsValid(self:GetTarget()) and ST_WARN or ST_IDLE)
	end
	local vel = self:GetVelocity()
	vel = vel + (Vector(0, 0, -130) - vel) * math.min(3 * dt, 1)
	self:SetLocalVelocity(vel)
	self:Anim("Fly01", 1.3)
end

-- Enjoying it: turns to you and keeps looking.
think[ST_PET] = function(self, dt)
	if not self:Grounded() then return self:EnterState(ST_LAND) end
	local ply = self:GetTarget()
	if not IsValid(ply) or not ply:Alive() or self:StateTime() > self.PetFor
		or ply:GetPos():Distance(self:GetPos()) > 250 then
		return self:CalmDown()
	end
	self:SetLocalVelocity(vector_origin)
	self:TurnTo((ply:GetPos() - self:GetPos()):Angle().y, 270, dt)
	self:Anim("Idle01", .8)
end

think[ST_FLEE] = function(self, dt)
	local d = self:FlyTo(self.Goal, 430, 4, dt)
	local vel = self:GetVelocity()
	if vel:Length2DSqr() > 100 then self:TurnTo(vel:Angle().y, 720, dt) end
	self:Anim("Fly01", 2.2)
	if d < 40 or self:StateTime() > 3.5 then self:CalmDown() end
end

function ENT:Think()
	local now = CurTime()
	local dt = math.Clamp(now - (self.LastThink or now), 0, .1)
	self.LastThink = now
	self:NextThink(now)

	local state = self:GetAweboState()
	if state == ST_DEAD then return true end
	-- held by a physgun or gravity gun, or frozen: just sit there
	if self.Held then self:SetLocalVelocity(vector_origin) return true end

	if (state == ST_IDLE or state == ST_WARN or state == ST_PET) and self:CheckStartle(now) then return true end

	local ply = self:GetTarget()
	if state ~= ST_IDLE and state ~= ST_PET and state ~= ST_FLEE and (state ~= ST_LAND or IsValid(ply)) then
		local dist = IsValid(ply) and ply:GetPos():Distance(self:GetPos()) or math.huge
		if not self:ValidTarget(ply) or dist > cv_range:GetFloat() * 3 then
			self:CalmDown()
			return true
		end
		-- Turned your back on it? It loses interest after a while.
		if state ~= ST_LATCHED then
			if facing(ply, self:WorldSpaceCenter()) < .15 then
				self.AwayTime = self.AwayTime + dt
			else
				self.AwayTime = math.max(0, self.AwayTime - dt * 2)
			end
			if self.AwayTime > GIVE_UP_AWAY then
				self:CalmDown()
				return true
			end
		end
		think[state](self, dt, ply, dist)
	else
		think[state](self, dt)
	end
	return true
end

function ENT:OnTakeDamage(dmg)
	if self:GetAweboState() == ST_DEAD then return end
	self:SetHealth(self:Health() - dmg:GetDamage())
	if self:Health() <= 0 then
		self:EnterState(ST_DEAD)
		self:SetLocalVelocity(vector_origin)
		self:SetSolid(SOLID_NONE)
		SafeRemoveEntityDelayed(self, .5) -- clients turn it into a ragdoll meanwhile
		return
	end
	local att = dmg:GetAttacker()
	if self:ValidTarget(att) then -- now you've done it
		self.CalmUntil, self.AwayTime = 0, 0
		if self:GetAweboState() ~= ST_LATCHED then self:SetTarget(att) end
		self:SetAnger(1)
		local state = self:GetAweboState()
		if state == ST_IDLE or state == ST_PET or state == ST_FLEE then self:EnterState(ST_WARN) end
	end
end

-- +use normally needs you to look right at it
hooks:Add("FindUseEntity", function(ply, ent)
	if IsValid(ent) then return end
	return petTarget(ply)
end)

-- after a Lua reload the group is new, but the birds are not
for _, ent in ipairs(ents.FindByClass("npc_awebo")) do hooks:Activate(ent) end

hook.Add("PhysgunPickup", "npc_awebo", function(_, ent)
	-- a kinematic bird on someone's head can't be grabbed
	if ent:GetClass() == "npc_awebo" and ent:GetAweboState() == ST_LATCHED then return false end
end)
hook.Add("OnPhysgunPickup", "npc_awebo", function(_, ent)
	if ent:GetClass() == "npc_awebo" then ent.Held = true end
end)
hook.Add("PhysgunDrop", "npc_awebo", function(_, ent)
	if ent:GetClass() == "npc_awebo" then ent.Held = nil end
end)

return end

---------------------------------------------------------------- CLIENT

-- No scheme: URLImage puts sv_downloadurl in front.
-- The CDN caches for a year, so bump the name to change it.
local TEXTURE = "materials/awebo/awebo_sheet_v1.png"

local SND_VERSION = "1" -- bump when a sound changes
local SND_CACHE = "cache/sound/awebo/" -- in data/, safe to delete at any time

local function downloadURL(path)
	local url = GetConVar("sv_downloadurl"):GetString():gsub("/+$", "")
	if url == "" then return end
	if not url:find("^https?://") then url = "http://" .. url end
	return url .. "/" .. path
end

local cv_volume = CreateClientConVar("awebo_volume", "1", true, false, "Awebo bird volume", 0, 1)

-- Texture: the URLImage png feeds a normal model material, so lighting and alphatest work
local birdmat = CreateMaterial(MATNAME, "VertexLitGeneric", {
	["$basetexture"] = "models/pigeon/pigeon_sheet",
	["$alphatest"]   = 1,
	["$nocull"]      = 1,
	["$halflambert"] = 1,
})
local texready, urlmat = false, nil
local function loadTexture()
	if texready or not render.URLMaterial then return end
	urlmat = urlmat or render.URLMaterial(TEXTURE, "alphatest mips smooth")
	local w, _, mat = urlmat()
	if not w or not mat then return end
	local tex = mat:GetTexture("$basetexture")
	if not tex or tex:IsError() then return end
	birdmat:SetTexture("$basetexture", tex)
	texready = true
end

-- Sounds: fetched once from fastdl, kept in data/cache/sound/awebo/, played as 3D channels
local COUNTS = { cluck = 8, app = 6, awa = 2, ewwoe = 2, awebo = 4, rattle = 1, grumble = 2, flap = 4 }
local ready, requested = {}, false
local function fetchSounds()
	if requested then return end
	requested = true
	file.CreateDir(SND_CACHE:sub(1, -2))
	for name, n in pairs(COUNTS) do
		for i = 1, n do
			local id = name .. i
			local src = "sound/awebo/" .. id .. ".ogg"
			local cached = SND_CACHE .. id .. "_v" .. SND_VERSION .. ".ogg"
			local url = downloadURL(src .. "?v=" .. SND_VERSION)
			if file.Exists(src, "GAME") then -- addon installed locally
				ready[id] = src
			elseif file.Exists(cached, "DATA") then
				ready[id] = "data/" .. cached
			elseif url then
				http.Fetch(url, function(body, _, _, code)
					if code ~= 200 or body:sub(1, 4) ~= "OggS" then return end
					file.Write(cached, body)
					ready[id] = "data/" .. cached
				end)
			end
		end
	end
end

function ENT:PlayNote(name, vol, rate)
	local path = ready[name .. math.random(COUNTS[name])]
	vol = vol * cv_volume:GetFloat()
	if not path or vol <= 0 then return end
	self.Channels = self.Channels or {}
	for i = #self.Channels, 1, -1 do
		local c = self.Channels[i]
		if not IsValid(c) or c:GetState() == GMOD_CHANNEL_STOPPED then
			if IsValid(c) then c:Stop() end
			table.remove(self.Channels, i)
		end
	end
	if #self.Channels > 10 then return end
	sound.PlayFile(path, "3d noplay", function(chan)
		if not IsValid(chan) then return end
		if not IsValid(self) then chan:Stop() return end
		chan:SetPos(self:SoundPos())
		chan:Set3DFadeDistance(110, 3000)
		chan:SetVolume(vol)
		chan:SetPlaybackRate((rate or 1) * math.Rand(.96, 1.05))
		chan:Play()
		table.insert(self.Channels, chan)
	end)
end

function ENT:SoundPos()
	return self.RenderPos or self:WorldSpaceCenter()
end

-- Phrases are { delay before note, sound }. The cluck timings are the real bird's.
local SOFT = {
	{ {0,"cluck"}, {.25,"cluck"}, {.22,"cluck"}, {.19,"cluck"}, {.30,"cluck"}, {.20,"cluck"} },
	{ {0,"cluck"}, {.20,"cluck"}, {.20,"cluck"} },
	{ {0,"cluck"}, {.18,"cluck"}, {.17,"cluck"}, {.17,"cluck"}, {.16,"cluck"}, {.34,"cluck"}, {.18,"cluck"} },
	{ {0,"cluck"}, {.21,"cluck"}, {.56,"cluck"}, {.19,"cluck"} },
}
local FIRM = {
	{ {0,"app"}, {.16,"app"}, {.16,"app"}, {.16,"app"}, {.16,"app"}, {.14,"app"} },
	{ {0,"app"}, {.14,"app"}, {.14,"app"}, {.18,"app"}, {.16,"app"}, {.30,"awa"} },
	{ {0,"awa"}, {.58,"awa"}, {.60,"app"}, {.18,"app"}, {.16,"app"} },
	{ {0,"app"}, {.18,"app"}, {.16,"ewwoe"} },
}
local FURIOUS = {
	{ {0,"awebo"}, {.50,"awebo"}, {.68,"rattle"} },
	{ {0,"awa"}, {.40,"awebo"}, {.55,"awebo"} },
	{ {0,"rattle"} },
	{ {0,"awebo"}, {.60,"ewwoe"} },
}
local PERCHED = {
	{ {0,"grumble"}, {.75,"grumble"} },
	{ {0,"cluck"}, {.2,"cluck"}, {.2,"cluck"}, {.35,"grumble"} },
	{ {0,"grumble"}, {.6,"cluck"}, {.2,"cluck"} },
}
local LENGTH = { cluck = .12, app = .12, awa = .24, ewwoe = .55, awebo = .4, rattle = 2.3, grumble = .47 }

function ENT:Vocalise(state, now)
	if state == ST_IDLE or state == ST_DEAD or state == ST_LAND then self.Phrase = nil return end

	if not self.Phrase then
		if now < (self.NextPhrase or 0) then return end
		local anger, set = self:GetAnger(), nil
		if state == ST_LATCHED or state == ST_PET then set = PERCHED
		elseif state == ST_FLEE then set = FIRM
		elseif state ~= ST_WARN then set = FURIOUS
		elseif anger < .45 then set = SOFT
		elseif anger < .8 then set = FIRM
		else set = math.random() < .5 and FIRM or FURIOUS end
		self.Phrase = set[math.random(#set)]
		self.NoteIdx = 1
		self.NoteAt = now
		self.Tempo = Lerp(anger, 1.15, .85)
	end

	local note = self.Phrase[self.NoteIdx]
	if now < self.NoteAt then return end
	local name = note[2]
	self:PlayNote(name, name == "cluck" and .75 or 1)
	self.BobStart, self.BobLen = now, LENGTH[name]
	self.NoteIdx = self.NoteIdx + 1
	local nxt = self.Phrase[self.NoteIdx]
	if nxt then
		self.NoteAt = now + math.max(nxt[1] * self.Tempo, LENGTH[name] * .9) + math.Rand(-.012, .012)
	else
		self.Phrase = nil
		self.NextPhrase = now + LENGTH[name] + Lerp(self:GetAnger(), math.Rand(1, 2.2), math.Rand(.3, .8))
	end
end

function ENT:Initialize()
	hooks:Activate(self)
	fetchSounds()
	loadTexture()
	self:SetRenderBounds(Vector(-40, -40, -20), Vector(40, 40, 50))
	self.HeadBone = self:LookupBone("Crow.Head")
	-- ptarmigans are round
	local body = self:LookupBone("Crow.Body")
	if body then self:ManipulateBoneScale(body, Vector(1.1, 1.28, 1.2)) end
	for _, name in ipairs{ "Femur", "Tibia", "Talon" } do -- feathered legs
		for _, side in ipairs{ "_L", "_R" } do
			local b = self:LookupBone("Crow." .. name .. side)
			if b then self:ManipulateBoneScale(b, Vector(1.15, 1.7, 1.7)) end
		end
	end
end

function ENT:Feathers(n)
	local em = ParticleEmitter(self:SoundPos())
	if not em then return end
	for _ = 1, n do
		local p = em:Add("particle/snow", self:SoundPos() + VectorRand() * 6)
		if p then
			p:SetVelocity(VectorRand() * 60 + Vector(0, 0, 20))
			p:SetDieTime(math.Rand(.6, 1.6))
			p:SetStartAlpha(230) p:SetEndAlpha(0)
			p:SetStartSize(math.Rand(.6, 1.6)) p:SetEndSize(.4)
			p:SetRoll(math.Rand(0, 360)) p:SetRollDelta(math.Rand(-4, 4))
			p:SetAirResistance(140)
			p:SetGravity(Vector(0, 0, -60))
			p:SetColor(245, 247, 255)
		end
	end
	em:Finish()
end

function ENT:Die()
	if self.Died then return end
	self.Died = true
	self:Feathers(40)
	self:PlayNote("ewwoe", 1, 1.15)
	local rag = self:BecomeRagdollOnClient()
	if IsValid(rag) then
		rag:SetSubMaterial(0, "!" .. MATNAME)
		SafeRemoveEntityDelayed(rag, 12)
	end
end

function ENT:Think()
	local now = CurTime()
	local state = self:GetAweboState()
	if not texready then loadTexture() end
	if state == ST_DEAD then self:Die() return end

	-- keep looping sounds and channels stuck to the bird
	if self.Channels then
		local pos = self:SoundPos()
		for _, c in ipairs(self.Channels) do if IsValid(c) then c:SetPos(pos) end end
	end
	if self:IsDormant() then return end

	if state ~= self.LastState then
		if state == ST_FLEE then -- off it goes
			self:Feathers(7)
			self.Phrase, self.NextPhrase = nil, 0
		elseif state == ST_PET then
			self.Phrase, self.NextPhrase = nil, 0
		end
		self.LastState = state
	end

	self:Vocalise(state, now)

	if FLYING[state] and now > (self.NextFlap or 0) then
		local fast = state == ST_CHARGE
		self.NextFlap = now + (fast and .1 or .15) -- 10 beats a second in the reference clip
		self:PlayNote("flap", fast and .9 or .5)
		if fast and math.random() < .25 then self:Feathers(1) end
	end

	-- head: stretch up when alert, jerk on every note
	if self.HeadBone then
		local jerk = 0
		if self.BobStart then
			local t = (now - self.BobStart) / math.max(self.BobLen, .1)
			if t < 1 then
				jerk = math.sin(t * math.pi)
				if self.BobLen > 1 then jerk = math.abs(math.sin((now - self.BobStart) * 26)) end
			end
		end
		self:ManipulateBoneAngles(self.HeadBone, Angle(0, jerk * -14, 0))
		self:ManipulateBonePosition(self.HeadBone, Vector(jerk * .6, 0, 0))
	end
end

function ENT:PerchTransform()
	if self:GetAweboState() ~= ST_LATCHED then return end
	local ply = self:GetTarget()
	if not IsValid(ply) then return end
	local pos
	local bone = ply:LookupBone("ValveBiped.Bip01_Head1")
	local m = bone and ply:GetBoneMatrix(bone)
	if m and not (ply == LocalPlayer() and not ply:ShouldDrawLocalPlayer()) then
		pos = m:GetTranslation() + Vector(0, 0, 8 * ply:GetModelScale())
	else
		pos = ply:EyePos() + Vector(0, 0, 7)
	end
	local yaw = ply:EyeAngles().y + math.sin(CurTime() * .9) * 25
	return pos, Angle(0, yaw, math.sin(CurTime() * 2.3) * 4)
end

function ENT:Draw()
	local pos, ang = self:PerchTransform()
	self.RenderPos = pos
	self:SetRenderOrigin(pos)
	self:SetRenderAngles(ang)
	self:SetupBones()
	self:DrawModel()
end

function ENT:OnRemove(fullUpdate)
	if not fullUpdate then hooks:Deactivate(self) end
	local chans = self.Channels
	if not chans then return end
	timer.Simple(self.Died and 1 or 0, function()
		for _, c in ipairs(chans) do if IsValid(c) then c:Stop() end end
	end)
end

surface.CreateFont("AweboHint", { font = "Roboto", size = 20, weight = 600, extended = true })

-- The one hook that always stays: tells when a bird enters or leaves PVS.
hook.Add("NotifyShouldTransmit", "npc_awebo", function(ent, inside)
	if ent:GetClass() ~= "npc_awebo" then return end
	if inside then hooks:Activate(ent) else hooks:Deactivate(ent) end
end)

hooks:Add("HUDPaint", function()
	local ply = LocalPlayer()
	if not IsValid(ply) then return end
	local ent = petTarget(ply)
	if not ent then return end
	local at = (ent:WorldSpaceCenter() + Vector(0, 0, 16)):ToScreen()
	if not at.visible then return end

	local key = (input.LookupBinding("+use", true) or "+use"):upper()
	surface.SetFont("AweboHint")
	local kw, h = surface.GetTextSize(key)
	local text = "Pet"
	local tw = surface.GetTextSize(text)
	local box = math.max(kw + 12, h + 4)
	local x, y = math.Round(at.x - (box + 8 + tw) / 2), math.Round(at.y - h)
	draw.RoundedBox(4, x, y - 2, box, h + 4, Color(245, 247, 255, 230))
	draw.SimpleText(key, "AweboHint", x + box / 2, y, Color(30, 32, 40), TEXT_ALIGN_CENTER)
	draw.SimpleTextOutlined(text, "AweboHint", x + box + 8, y, color_white, TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP, 1, Color(0, 0, 0, 200))
end)

-- after a Lua reload the group is new, but the birds are not
for _, ent in ipairs(ents.FindByClass("npc_awebo")) do
	if not ent:IsDormant() then hooks:Activate(ent) end
end
