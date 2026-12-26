if SERVER then AddCSLuaFile() end

-- Hold mouse1 to pour the water, mouse2 shoves people and throws the water. Look at a bucket close by or dip the ladle in to fill it again.
-- Jumping spills half of the water, the pot tilts with the view and holds less the more it is tilted.
-- Moving sideways, starting and stopping fast spills some as well.
-- Whoever gets the water on them gets the effects of weapon_squirtbottle, look up to pour it on yourself.
-- Water which lands runs the hook LadlePour(owner, trace, amount 0-1) on the server. When pouring, until something returns true.

SWEP.Base = "weapon_hl2basebludgeon" -- required, credits to original creators for the base and this file

SWEP.PrintName = "Ladle"
SWEP.Instructions = "Mouse1: pour water\nMouse2: throw water, shove\nRefill at a metal bucket"

SWEP.Spawnable = true

SWEP.Slot = 1
SWEP.SlotPos = 5 -- below weapon_slap

SWEP.HoldType = "slam"
SWEP.PourHoldType = "pistol"

SWEP.ViewModel = "models/weapons/c_crowbar.mdl"
SWEP.WorldModel = "models/props_interiors/pot02a.mdl"

SWEP.Range = 40
SWEP.MELEE_HITWORLD = "Metal_Box.ImpactHard"
SWEP.MELEE_HIT = "Metal_Box.ImpactHard"
SWEP.SINGLE = "WeaponFrag.Roll"

SWEP.Primary.Damage = 0
SWEP.Primary.Delay = 2

SWEP.Secondary.DefaultClip = -1
SWEP.Secondary.ClipSize = -1
SWEP.Secondary.Ammo = "none"
SWEP.Secondary.Automatic = true
SWEP.Secondary.Delay = 2

local GRAVITY = Vector(0, 0, -600)
local TOSS_SPEED = 320
local EXTEND_TIME = 0.2 -- the hand moves forward first
local TILT_TIME = 0.4 -- until the water starts to flow
local POUR_TIME = 2 -- a full ladle
local REFILL_TIME = 1
local REFILL_RANGE = 80
local ENOUGH = 0.3 -- how full it has to be for a proper toss
local LEFTOVER = 0.06 -- stays in the pot after pouring
local LIFT_TIME = 0.6 -- nothing spills right after filling, one has to look down for that
local BOWL_RADIUS = 4.15 -- just inside the wall at the water level, which narrows downwards
local BOWL_RIM = 1.55
local WATER_TOP, WATER_BOTTOM = 0.5, -2 -- full and empty
local MODE_IDLE, MODE_POUR, MODE_REFILL, MODE_SPILL, MODE_LIFT = 0, 1, 2, 3, 4

-- Water in a tilted pot. The pot is cut into strips along the tilt, z is the height of the surface in the middle of
-- the pot and slope how much it rises towards the lower side. Returns how full the pot is.
local strips, strips_weight = {}, 0

for i = 1, 16 do
    local x = (i - 0.5) / 8 - 1
    strips[i] = {x * BOWL_RADIUS, math.sqrt(1 - x * x)}
    strips_weight = strips_weight + strips[i][2]
end

local function GetVolume(z, slope)
    local sum = 0

    for _, strip in ipairs(strips) do
        sum = sum + strip[2] * (math.Clamp(z + slope * strip[1], WATER_BOTTOM, BOWL_RIM) - WATER_BOTTOM)
    end

    return sum / strips_weight / (WATER_TOP - WATER_BOTTOM)
end

local buckets = {
    ["models/props_junk/metalbucket01a.mdl"] = true,
    ["models/props_junk/metalbucket02a.mdl"] = true
}

function SWEP:SetupDataTables()
    self.BaseClass.SetupDataTables(self)
    -- the water level is worked out from the last change
    self:NetworkVar("Int", 1, "WaterMode")
    self:NetworkVar("Bool", 2, "InAir")
    self:NetworkVar("Float", 3, "WaterAmount")
    self:NetworkVar("Float", 4, "WaterTime")
end

function SWEP:Initialize()
    self.BaseClass.Initialize(self)

    if SERVER then
        self:SetWaterAmount(1)
    end
end

function SWEP:GetWater()
    local mode = self:GetWaterMode()
    local level = self:GetWaterAmount()
    local passed = CurTime() - self:GetWaterTime()

    if mode == MODE_POUR then
        -- slower the less there is
        if level > LEFTOVER then
            local left = math.sqrt((level - LEFTOVER) / (1 - LEFTOVER)) - math.max(passed - TILT_TIME, 0) / POUR_TIME
            level = LEFTOVER + (1 - LEFTOVER) * math.max(left, 0) ^ 2
        end
    elseif mode == MODE_SPILL then
        level = level - passed / POUR_TIME
    elseif mode == MODE_REFILL then
        level = level + passed / REFILL_TIME
    end

    return math.Clamp(level, 0, 1)
end

function SWEP:IsWaterFlowing()
    local mode = self:GetWaterMode()
    if self:GetWater() <= (mode == MODE_POUR and LEFTOVER + 0.002 or 0) then return false end

    return mode == MODE_SPILL or mode == MODE_POUR and CurTime() - self:GetWaterTime() > TILT_TIME
end

-- Degrees the pot tips forward, negative when backward
function SWEP:GetTip()
    return math.Clamp(math.NormalizeAngle(self:GetOwner():EyeAngles().p), -85, 85)
end

-- How much water stays in the pot when it is tipped, the surface reaches the edge then
function SWEP:GetHeldWater()
    local tilt = math.sqrt(self:GetTip() ^ 2 + (self.shake or 0) ^ 2)
    local slope = math.tan(math.rad(math.min(tilt, 85)))

    return math.min(GetVolume(BOWL_RIM - BOWL_RADIUS * slope, slope), 1)
end

-- How many degrees of tilt the movement is worth, for the water
function SWEP:UpdateShake(owner)
    if CLIENT and not IsFirstTimePredicted() then return end
    local velocity = owner:GetVelocity()
    velocity.z = 0
    -- follows the real one with a delay, so the difference is how much the speed has changed lately
    self.slow_velocity = LerpVector(math.min(engine.TickInterval() * 3, 1), self.slow_velocity or velocity, velocity)
    local change = (velocity - self.slow_velocity):Length()
    local sideways = math.abs(velocity:Dot(Angle(0, owner:EyeAngles().y, 0):Right()))
    self.shake = math.min(math.max(change - 100, 0) * 0.08 + math.max(sideways - 150, 0) * 0.07, 35)
end

function SWEP:ChangeWater(mode, level)
    self:SetWaterAmount(level or self:GetWater())
    self:SetWaterTime(CurTime())
    self:SetWaterMode(mode)
    self.poured = nil
end

function SWEP:SetFlowSound(play)
    if play and not self.flow_sound then
        self.flow_sound = CreateSound(self, "ambient/water/leak_1.wav")
        self.flow_sound:PlayEx(0.6, 110)
    elseif not play and self.flow_sound then
        self.flow_sound:Stop()
        self.flow_sound = nil
    end
end

function SWEP:IsAtBucket()
    local owner = self:GetOwner()
    local start = owner:GetShootPos()

    local ent = util.TraceLine({
        start = start,
        endpos = start + owner:GetAimVector() * REFILL_RANGE,
        filter = owner
    }).Entity

    if IsValid(ent) and buckets[ent:GetModel()] then return true end
    -- or the ladle is in it, this is about where the pot is seen
    local pot = LocalToWorld(Vector(44, -20, -32), angle_zero, start, owner:EyeAngles())

    for _, near in ipairs(ents.FindInSphere(pot, 14)) do
        if buckets[near:GetModel()] and near:WorldSpaceCenter():DistToSqr(pot) < 14 * 14 then return true end
    end

    return false
end

-- Where the water leaves the pot, close enough to both views and the same on the server
function SWEP:GetSpout()
    local owner = self:GetOwner()
    local start = owner:GetShootPos()
    local ang = owner:EyeAngles()
    local pouring = self:GetWaterMode() == MODE_POUR
    -- the pot is a bit below the middle of the view, and below the eyes when looking far down
    local reach = pouring and 26 * math.cos(math.rad(ang.p)) + 13 or math.max(30 * math.cos(math.rad(ang.p + 13)), 1)
    ang.p = 0
    local forward = ang:Forward()
    -- the hand comes to the middle when pouring
    start = start + ang:Right() * (pouring and 0 or 9)

    local tr = util.TraceLine({
        start = start - Vector(0, 0, 14),
        endpos = start - Vector(0, 0, 14) + forward * reach,
        mask = MASK_SOLID,
        filter = owner
    })

    return tr.HitPos - forward
end

-- Poured water falls straight down
function SWEP:GetPourTrace()
    local spout = self:GetSpout()

    return util.TraceLine({
        start = spout,
        endpos = spout - Vector(0, 0, 500),
        mask = bit.bor(MASK_SOLID, MASK_WATER),
        filter = self:GetOwner()
    })
end

-- Follows thrown water until it hits something, returns the trace and the time it took
local function TraceArc(pos, velocity, filter)
    local step = 0.05
    local tr

    for i = 1, 40 do
        local new = pos + velocity * step + GRAVITY * (step * step * 0.5)

        tr = util.TraceLine({
            start = pos,
            endpos = new,
            mask = bit.bor(MASK_SOLID, MASK_WATER),
            filter = filter
        })

        if tr.Hit then return tr, (i - 1 + tr.Fraction) * step end
        pos = new
        velocity = velocity + GRAVITY * step
    end

    return tr, 2
end

if SERVER then
    util.AddNetworkString("ladle_toss")

    -- Same as being sprayed with weapon_squirtbottle, which has the client side of this
    local function MakeWet(ent, attacker)
        ent:EmitSound("weapons/tw1stal1cky/squirtbottle_use.wav", 68, math.random(85, 95))
        ent:RemoveAllDecals()

        if ent:IsOnFire() then
            ent:Extinguish()
        end

        if ent.OnWatered then
            ent:OnWatered(attacker)
        end

        if not ent:IsPlayer() or not ent:Alive() or util.NetworkStringToID("weapon_squirtbottle") == 0 then return end
        -- it also slows down and prevents attacking, so not from just anybody
        if ent ~= attacker and not attacker:IsAdmin() and not (ent.IsFriend and ent:IsFriend(attacker)) then return end
        ent._SquirtedTime = CurTime() + 1.55
        ent:ViewPunch(Angle(1, 0, math.random() > 0.5 and 5 or -5))
        net.Start("weapon_squirtbottle")
        net.WriteEntity(ent)
        net.Send(ent)
    end

    function SWEP:WetSelf()
        if (self.next_wet or 0) > CurTime() then return end
        self.next_wet = CurTime() + 1
        MakeWet(self:GetOwner(), self:GetOwner())
    end

    function SWEP:WetArea(owner, tr)
        if IsValid(tr.Entity) then
            MakeWet(tr.Entity, owner)
        end

        for _, ent in ipairs(ents.FindInSphere(tr.HitPos, 40)) do
            -- splashed
            if ent.OnWatered and ent ~= tr.Entity then
                MakeWet(ent, owner)
            end

            if hook.Run("ExtinguisherDoExtinguish", ent) == true then continue end

            if ent:GetClass() == "env_fire" then
                ent:Fire("Extinguish")
            elseif ent:IsOnFire() then
                ent:Extinguish()
            end
        end
    end
end

function SWEP:Toss()
    local amount = self:GetWater()
    if amount <= 0.05 then return end
    local owner = self:GetOwner()
    local start = owner:GetShootPos() + owner:GetAimVector() * 20 - Vector(0, 0, 8)
    local velocity = owner:GetAimVector() * TOSS_SPEED + Vector(0, 0, 90) + owner:GetVelocity()
    self:ChangeWater(self:GetWaterMode(), 0)

    if CLIENT then
        if IsFirstTimePredicted() then
            self.tilt = 1
            self:TossEffect(start, velocity, amount)
        end

        return
    end

    self:EmitSound("player/footsteps/slosh1.wav", 70, 90)
    local filter = RecipientFilter()
    filter:AddPVS(start)
    filter:RemovePlayer(owner)
    net.Start("ladle_toss")
    net.WriteEntity(self)
    net.WriteVector(start)
    net.WriteVector(velocity)
    net.WriteFloat(amount)
    net.Send(filter)
    local tr, time = TraceArc(start, velocity, owner)

    timer.Simple(time, function()
        if not tr.Hit then return end
        sound.Play("ambient/water/water_splash" .. math.random(1, 3) .. ".wav", tr.HitPos, 65, 110, 0.6)

        if amount >= ENOUGH and IsValid(owner) then
            if IsValid(self) then
                self:WetArea(owner, tr)
            end

            hook.Run("LadlePour", owner, tr, amount)
        end
    end)
end

-- Pouring is handled in Think since it lasts for as long as the button is held
function SWEP:PrimaryAttack()
end

function SWEP:SecondaryAttack()
    self:GetOwner():LagCompensation(true)
    self:Swing(true)
    self:GetOwner():LagCompensation(false)
    self:Toss()
end

function SWEP:CheckJump(owner)
    local air = not owner:OnGround() and owner:GetMoveType() == MOVETYPE_WALK and owner:WaterLevel() < 2
    if air == self:GetInAir() then return end
    self:SetInAir(air)
    -- not when walking off an edge
    if not air or owner:GetVelocity().z < 100 or self:GetWater() <= 0.05 then return end
    self:ChangeWater(self:GetWaterMode(), self:GetWater() * 0.5)

    if SERVER then
        self:EmitSound("player/footsteps/slosh1.wav", 65, 110, 0.7)
    end

    if CLIENT and IsFirstTimePredicted() then
        self.splash = true
    end
end

function SWEP:Think()
    self.BaseClass.Think(self)
    local owner = self:GetOwner()
    if not IsValid(owner) then return end
    self:CheckJump(owner)
    self:UpdateShake(owner)
    local mode = MODE_IDLE

    if owner:KeyDown(IN_ATTACK) then
        mode = MODE_POUR
    elseif self:IsAtBucket() then
        mode = MODE_REFILL
    elseif self:GetWaterMode() == MODE_REFILL or self:GetWaterMode() == MODE_LIFT and CurTime() - self:GetWaterTime() < LIFT_TIME then
        mode = MODE_LIFT
    else
        -- a bit more before it starts, otherwise it would start and stop all the time
        local held = self:GetHeldWater() + (self:GetWaterMode() == MODE_SPILL and 0 or 0.03)

        if self:GetWater() > held then
            mode = MODE_SPILL
        end
    end

    if mode ~= self:GetWaterMode() then
        if SERVER and mode == MODE_REFILL and self:GetWater() < 0.9 then
            self:EmitSound("ambient/water/water_splash2.wav", 65, 120, 0.5)
        end

        self:ChangeWater(mode)
        self:SetHoldType(mode == MODE_POUR and self.PourHoldType or self.HoldType)
    end

    if CLIENT then return end
    local flowing = self:IsWaterFlowing()
    self:SetFlowSound(flowing)

    self:CheckSpill(owner)

    if flowing and mode == MODE_POUR and not self.poured and self:GetWaterAmount() >= ENOUGH then
        self.poured = hook.Run("LadlePour", owner, self:GetPourTrace(), self:GetWaterAmount())
    end
end

-- Spilling stops and starts while the pot is tipped, it counts as one until there is a pause
function SWEP:CheckSpill(owner)
    local now, level = CurTime(), self:GetWater()
    local last = self.spill_level or level
    self.spill_level = level

    if self:GetWaterMode() ~= MODE_SPILL then
        if now - (self.spill_time or 0) > 2 then
            self.spilled, self.spill_counted = 0, nil
        end

        return
    end

    self.spill_time = now
    self.spilled = (self.spilled or 0) + math.max(last - level, 0)

    if self:GetTip() < -45 and self.spilled > 0.05 then
        self:WetSelf()
    end

    if self.spilled >= ENOUGH and not self.spill_counted then
        local amount = math.min(self.spilled + math.max(level - self:GetHeldWater(), 0), 1)
        self.spill_counted = hook.Run("LadlePour", owner, self:GetPourTrace(), amount)
    end
end

if CLIENT then
    local GRIP = Vector(0, -7.5, 1.5) -- where the pot model is held, the handle points to -y
    local BOWL = Vector(0, 5.41, 0)
    local TILT = -80
    local HAND = Angle(10.8, 86.4, -175.3) -- the pot is level in this angle of the hand

    local pot
    local emitter
    local matDrop = "particle/water/waterdrop_001a"
    local matSplash = "effects/splash2"

    local matWater = CreateMaterial("ladle_water", "UnlitGeneric", {
        ["$basetexture"] = "vgui/white",
        ["$translucent"] = "1",
        ["$vertexcolor"] = "1",
        ["$vertexalpha"] = "1",
        ["$nocull"] = "1"
    })

    -- Shaders can ask for the depth of everything on the screen, which is drawn separately
    local function IsDepthPass(flags)
        return flags ~= nil and bit.band(flags, STUDIO_SSAODEPTHTEXTURE) ~= 0
    end

    -- How far the hand is extended and the pot tilted. The hand goes first and comes back last.
    -- Only call this when drawing: the view model position is also asked for while old ticks are predicted again,
    -- with the old water mode, and the hand would go back and forth for as long as the ping.
    function SWEP:UpdatePose()
        if self.pose_frame == FrameNumber() then return end
        self.pose_frame = FrameNumber()
        local now = RealTime()
        local step = now - (self.pose_time or now)
        self.pose_time = now
        local extend, tilt = self.extend or 0, self.tilt or 0
        local mode = self:GetWaterMode()

        if mode == MODE_POUR then
            extend = math.Approach(extend, 1, step / EXTEND_TIME)
        elseif tilt < 0.3 then
            extend = math.Approach(extend, 0, step / EXTEND_TIME)
        end

        if mode ~= MODE_POUR then
            tilt = math.Approach(tilt, 0, step * 4)
        elseif extend > 0.8 then
            tilt = math.Approach(tilt, 1, step * 4)
        end

        self.extend, self.tilt = extend, tilt
    end

    function SWEP:GetPourPose()
        local extend, tilt = self.extend or 0, self.tilt or 0

        return math.EaseInOut(extend, 0.5, 0.5), math.EaseInOut(tilt, 0.5, 0.5)
    end

    -- Pouring turns the pot around its handle
    function SWEP:GetPotPose(grip, ang)
        self:UpdatePose()
        local _, tilt = self:GetPourPose()
        _, ang = LocalToWorld(vector_origin, Angle(tilt * TILT, 0, 0), vector_origin, ang)

        local pos = LocalToWorld(-GRIP, angle_zero, grip, ang)

        return pos, ang
    end

    -- The other way around than GetVolume
    local function GetSurface(level, slope)
        local low, high = WATER_BOTTOM - BOWL_RADIUS * slope, BOWL_RIM + BOWL_RADIUS * slope

        for _ = 1, 14 do
            local z = (low + high) / 2

            if GetVolume(z, slope) < level then
                low = z
            else
                high = z
            end
        end

        return low
    end

    -- The surface is dragged along when the pot moves or tilts, and then wobbles until it is level again.
    -- Returns which way is up for the water.
    function SWEP:GetSlosh(pos, ang)
        local now = RealTime()
        local step = now - (self.slosh_time or 0)
        if step <= 0 then return self.slosh_up end
        self.slosh_time = now
        local up = ang:Up()
        local offset, speed = self.slosh or Vector(), self.slosh_speed or Vector()

        if step < 0.3 then
            local velocity = (pos - self.slosh_pos) / step
            offset = offset + (up - self.slosh_pot) * 0.4 - (velocity - self.slosh_velocity) * 0.0008
            self.slosh_velocity = velocity

            -- small steps, it would blow up with a low frame rate
            for _ = 1, 4 do
                speed = speed - (offset * 110 + speed * 4) * step / 4
                offset = offset + speed * step / 4
            end

            offset.z = 0

            if offset:LengthSqr() > 0.04 then
                offset = offset:GetNormalized() * 0.2
            end
        else
            offset, speed = Vector(), Vector()
            self.slosh_velocity = Vector()
        end

        self.slosh, self.slosh_speed, self.slosh_pos, self.slosh_pot = offset, speed, pos, up
        self.slosh_up = Vector(offset.x, offset.y, 1)

        return self.slosh_up
    end

    local function DrawWater(pos, ang, level, water_up)
        if level <= 0.005 then return end
        -- The surface stays level when the pot does not
        local right, forward, up = ang:Forward(), -ang:Right(), ang:Up()
        local down = math.max(up:Dot(water_up), 0.05)
        local slope_x, slope_y = -right:Dot(water_up) / down, -forward:Dot(water_up) / down
        local z = GetSurface(level, math.sqrt(slope_x * slope_x + slope_y * slope_y))
        local points = {}
        local last

        -- the surface ends where it meets the bottom
        for i = 0, 24 do
            local a = i / 12 * math.pi
            local x, y = math.cos(a) * BOWL_RADIUS, math.sin(a) * BOWL_RADIUS
            local point = Vector(x, y, z + slope_x * x + slope_y * y)

            if last and (last.z < WATER_BOTTOM) ~= (point.z < WATER_BOTTOM) then
                points[#points + 1] = LerpVector((WATER_BOTTOM - last.z) / (point.z - last.z), last, point)
            end

            if i < 24 and point.z >= WATER_BOTTOM then
                points[#points + 1] = point
            end

            last = point
        end

        if #points < 3 then return end
        local center = Vector()

        for i, point in ipairs(points) do
            point.z = math.min(point.z, BOWL_RIM - 0.1)
            -- the pot narrows downwards
            local scale = 1 + (point.z - 0.9) * 0.0328
            point.x, point.y = point.x * scale, point.y * scale
            points[i] = LocalToWorld(BOWL + point, angle_zero, pos, ang)
            center = center + points[i] / #points
        end

        local light = render.GetLightColor(center)
        local r, g, b = math.min(light.x * 1.5 + 0.12, 1), math.min(light.y * 1.5 + 0.14, 1), math.min(light.z * 1.5 + 0.16, 1)
        local ripple = math.sin(RealTime() * 3) * 12
        local fade = math.min(level / LEFTOVER, 1)
        render.SetMaterial(matWater)
        mesh.Begin(MATERIAL_TRIANGLES, #points)

        for i, point in ipairs(points) do
            mesh.Position(center)
            mesh.Color(110 * r, 150 * g, 175 * b, (130 + ripple) * fade)
            mesh.AdvanceVertex()
            mesh.Position(point)
            mesh.Color(190 * r, 220 * g, 235 * b, 170 * fade)
            mesh.AdvanceVertex()
            mesh.Position(points[i % #points + 1])
            mesh.Color(190 * r, 220 * g, 235 * b, 170 * fade)
            mesh.AdvanceVertex()
        end

        mesh.End()
    end

    function SWEP:DrawPot(pos, ang, flags)
        if not IsValid(pot) then
            pot = ClientsideModel(self.WorldModel, RENDERGROUP_OTHER)
            if not IsValid(pot) then return end
            pot:SetNoDraw(true)
        end

        pot:SetPos(pos)
        pot:SetAngles(ang)
        pot:SetupBones()
        render.SetColorModulation(1, 1, 1)
        pot:DrawModel(flags)
        if IsDepthPass(flags) then return end
        DrawWater(pos, ang, self:GetWater(), self:GetSlosh(pos, ang))
    end

    -- The lighting of particles makes these sprites black
    local function SetWaterColor(particle, pos)
        local light = render.GetLightColor(pos)
        local shade = math.Clamp(math.max(light.x, light.y, light.z) * 3, 0.6, 1)
        particle:SetColor(200 * shade, 225 * shade, 240 * shade)
    end

    local function AddSplash(pos, count, speed)
        for _ = 1, count do
            local drop = emitter:Add(matSplash, pos)

            if drop then
                drop:SetVelocity(Vector(math.Rand(-speed, speed), math.Rand(-speed, speed), math.Rand(0.5, 1.5) * speed))
                drop:SetGravity(GRAVITY)
                drop:SetDieTime(math.Rand(0.2, 0.45))
                drop:SetStartAlpha(130)
                drop:SetEndAlpha(0)
                drop:SetStartSize(math.Rand(0.5, 1))
                drop:SetEndSize(math.Rand(1.5, 3))
                drop:SetRoll(math.Rand(0, 360))
                SetWaterColor(drop, pos)
            end
        end
    end

    local function UseEmitter(pos)
        if not IsValid(emitter) then
            emitter = ParticleEmitter(pos)
        end

        emitter:SetPos(pos)
    end

    local function AddDrop(material, pos, velocity, time, size)
        local drop = emitter:Add(material, pos)
        if not drop then return end
        drop:SetVelocity(velocity)
        drop:SetGravity(GRAVITY)
        drop:SetDieTime(time)
        drop:SetStartAlpha(255)
        drop:SetEndAlpha(190)
        drop:SetStartSize(size)
        drop:SetEndSize(size * 1.3)
        drop:SetStartLength(size * 2)
        drop:SetEndLength(size * 4)
        SetWaterColor(drop, pos)
    end

    -- Water falls from the lower side of the pot
    function SWEP:EmitWater(lip)
        if not self.splash and not self:IsWaterFlowing() then return end
        if not self.splash and (self.next_drop or 0) > RealTime() then return end
        self.next_drop = RealTime() + 0.012
        UseEmitter(lip)

        if self.splash then
            self.splash = nil
            AddSplash(lip, 14, 45)

            return
        end

        local trace = self:GetPourTrace()
        local target = trace.HitPos
        local height = math.max(lip.z - target.z, 2)
        local time = math.sqrt(2 * height / -GRAVITY.z)
        -- the pot is not exactly where the server thinks it is, drift there while falling
        local drift = Vector(target.x - lip.x, target.y - lip.y, 0) / time

        for i = 1, 5 do
            -- spread over the time since the last frame, otherwise it falls in clumps
            local age = math.Rand(0, math.min(RealFrameTime(), time * 0.5))
            local velocity = drift + VectorRand() * 4
            velocity.z = GRAVITY.z * age
            local pos = lip + VectorRand() * 0.5 + drift * age
            pos.z = pos.z + GRAVITY.z * age * age * 0.5
            AddDrop(i > 2 and matSplash or matDrop, pos, velocity, time - age, math.Rand(0.8, 1.3))
        end

        if trace.Hit then
            timer.Simple(time, function()
                UseEmitter(target)
                AddSplash(target + trace.HitNormal, 2, 25)
            end)
        end
    end

    -- All of the water at once: a blob which gets torn apart in the air
    function SWEP:TossEffect(start, velocity, amount)
        UseEmitter(start)
        local owner = self:GetOwner()

        for i = 1, math.ceil(45 * amount) do
            local core = i % 3 ~= 0
            local vel = velocity + VectorRand() * (core and 18 or 45)
            local pos = start + VectorRand() * 3
            local tr, time = TraceArc(pos, vel, owner)
            AddDrop(matSplash, pos, vel, time, core and math.Rand(2, 3.5) or math.Rand(0.8, 1.6))

            if tr.Hit then
                timer.Simple(time, function()
                    UseEmitter(tr.HitPos)
                    AddSplash(tr.HitPos + tr.HitNormal, 2, 50)
                end)
            end
        end
    end

    net.Receive("ladle_toss", function()
        local wep = net.ReadEntity()
        local start, velocity, amount = net.ReadVector(), net.ReadVector(), net.ReadFloat()

        if IsValid(wep) and wep.TossEffect then
            wep.tilt = 1
            wep:TossEffect(start, velocity, amount)
        end
    end)

    -- The lowest point of the rim
    local function GetLip(pos, ang)
        local down = Vector(-ang:Forward().z, ang:Right().z, 0)

        if down:LengthSqr() < 0.01 then
            down = Vector(-1, 0, 0)
        end

        down:Normalize()

        return (LocalToWorld(BOWL + down * BOWL_RADIUS + Vector(0, 0, 1.4), angle_zero, pos, ang))
    end

    function SWEP:DrawWorldModel()
        local owner = self:GetOwner()

        if not IsValid(owner) then
            self:DrawModel()

            return
        end

        self:DrawShadow(false)
        local bone = owner:LookupBone("ValveBiped.Bip01_R_Hand")
        local matrix = bone and owner:GetBoneMatrix(bone)
        if not matrix then return end
        local hand = matrix:GetAngles()
        -- the hand is not held like in first person, turn the pot with the view instead
        local view = owner:EyeAngles()
        local tipped = Angle(0, view.y - 90, 0)
        tipped:RotateAroundAxis(view:Right(), -self:GetTip())
        local pos, ang = self:GetPotPose(matrix:GetTranslation() + hand:Forward() * 3.5 + hand:Right() * 1.5, tipped)
        self:DrawPot(pos, ang)
        self:EmitWater(GetLip(pos, ang))
    end

    -- The arm model is cut off above the elbow. Let the upper arm hang down from the elbow so that the end stays out of
    -- view, also when the view model is turned up. The forearm and the hand do not move.
    local function BendArm(vm)
        local owner = vm:GetOwner()
        local wep = IsValid(owner) and owner:GetActiveWeapon()
        if not IsValid(wep) or wep:GetClass() ~= "ladle" then return end
        local upper, lower = vm:LookupBone("ValveBiped.Bip01_R_UpperArm"), vm:LookupBone("ValveBiped.Bip01_R_Forearm")
        local matrix = upper and vm:GetBoneMatrix(upper)
        local elbow = lower and vm:GetBoneMatrix(lower)
        if not matrix or not elbow then return end
        elbow = elbow:GetTranslation()
        local view = owner:EyeAngles()
        local wanted = view:Up() + view:Forward() * 0.35
        wanted:Normalize()
        local forward = elbow - matrix:GetTranslation()
        local length = forward:Length()
        forward:Normalize()
        local axis = forward:Cross(wanted)
        if axis:LengthSqr() < 0.0001 then return end
        axis:Normalize()
        local ang = matrix:GetAngles()
        ang:RotateAroundAxis(axis, math.deg(math.acos(math.Clamp(forward:Dot(wanted), -1, 1))))
        local bent = Matrix()
        bent:SetTranslation(elbow - wanted * length)
        bent:SetAngles(ang)
        -- the shoulder comes along
        local clavicle = vm:LookupBone("ValveBiped.Bip01_R_Clavicle")
        local shoulder = clavicle and vm:GetBoneMatrix(clavicle)

        if shoulder then
            vm:SetBoneMatrix(clavicle, bent * matrix:GetInverse() * shoulder)
        end

        vm:SetBoneMatrix(upper, bent)
    end

    -- A symbol from the font which HL2 has for its own weapon icons
    local ICON = "|"

    surface.CreateFont("ladle_icon", {
        font = "HalfLife2",
        size = ScreenScale(60),
        weight = 0,
        antialias = true,
        additive = true
    })

    function SWEP:DrawWeaponSelection(x, y, w, h, alpha)
        draw.SimpleText(ICON, "ladle_icon", x + w / 2, y + h / 2, Color(255, 220, 0, alpha), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
    end

    function SWEP:PreDrawViewModel(vm, _, ply, flags)
        if not vm.ladle_bend then
            vm.ladle_bend = vm:AddCallback("BuildBonePositions", BendArm)
        end

        if not IsDepthPass(flags) then return end
        -- The material which hides the crowbar does nothing here, fog and light would show its shape.
        -- Only draw the hands and the pot.
        vm:SetupBones()
        local hands = ply:GetHands()

        if IsValid(hands) and IsValid(hands:GetParent()) then
            hands:DrawModel(flags)
        end

        self:DrawViewPot(vm, flags)

        return true
    end

    -- The view model has its own field of view, returns where in the world something in it is seen
    local function ViewToWorld(view, pos)
        local scale = math.tan(math.rad(view.fov / 2)) / math.tan(math.rad(view.fovviewmodel / 2))
        pos = WorldToLocal(pos, angle_zero, view.origin, view.angles)
        pos.y = pos.y * scale
        pos.z = pos.z * scale

        return (LocalToWorld(pos, angle_zero, view.origin, view.angles))
    end

    local POT_SIZE = 4
    local MAX_PULL = 14

    -- Is the pot against the side or the bottom of a bucket? It can go inside.
    local function TouchesBucket(pos)
        for _, ent in ipairs(ents.FindInSphere(pos, 20)) do
            if buckets[ent:GetModel()] then
                local mins, maxs = ent:OBBMins(), ent:OBBMaxs()
                local point = ent:WorldToLocal(pos) - (mins + maxs) / 2
                local radius, height = (maxs.x - mins.x) / 2, (maxs.z - mins.z) / 2
                local side = math.sqrt(point.x * point.x + point.y * point.y)

                if math.abs(point.z) < height + 1 and math.abs(side - radius) < POT_SIZE or side < radius and math.abs(point.z + height) < 3 then return true end
            end
        end

        return false
    end

    function SWEP:Clank(speed)
        if (self.next_clank or 0) > RealTime() then return end
        self.next_clank = RealTime() + 0.25
        self:EmitSound("physics/metal/metal_canister_impact_soft" .. math.random(1, 3) .. ".wav", 60, math.random(115, 130), math.Clamp(speed / 400, 0.15, 0.6), CHAN_ITEM)
    end

    -- Moves the hand back at walls and plays a sound when the pot hits something. Only for the owner.
    function SWEP:CheckTouch(view, bowl)
        local now = RealTime()
        local step = now - (self.touch_time or 0)
        if step <= 0 then return end
        self.touch_time = now
        local owner = self:GetOwner()
        local pull = self.pull or 0
        local wanted = ViewToWorld(view, bowl) + view.angles:Forward() * pull
        local offset = wanted - view.origin
        local length = offset:Length() + POT_SIZE

        local tr = util.TraceHull({
            start = view.origin,
            endpos = view.origin + offset:GetNormalized() * length,
            mins = Vector(-2, -2, -2),
            maxs = Vector(2, 2, 2),
            mask = MASK_SOLID,
            filter = function(ent) return ent ~= owner and not buckets[ent:GetModel()] end
        })

        self.pull = Lerp(1 - math.exp(-step * 20), pull, math.min((1 - tr.Fraction) * length, MAX_PULL))
        local at_bucket = TouchesBucket(wanted)

        if step < 0.3 then
            local velocity = (wanted - self.touch_pos) / step

            if at_bucket and not self.at_bucket and velocity:Length() > 15 then
                self:Clank(velocity:Length())
            elseif tr.Hit and not self.at_wall and not tr.StartSolid and -velocity:Dot(tr.HitNormal) > 100 then
                self:Clank(-velocity:Dot(tr.HitNormal))
            end
        end

        self.touch_pos, self.at_bucket, self.at_wall = wanted, at_bucket, tr.Hit
    end

    function SWEP:GetViewModelPosition(pos, ang)
        local extend = self:GetPourPose()

        return pos + ang:Up() * (5 - extend * 1.5) - ang:Right() * (2 + extend * 5) + ang:Forward() * (extend * 4 - (self.pull or 0)), ang
    end

    -- All weapons share the view model. The ladle can be gone without knowing who had it, so this is not left to the ladle.
    local function ShowOtherWeapon(vm, _, wep)
        if not vm.ladle_hidden or IsValid(wep) and wep:GetClass() == "ladle" then return end
        vm.ladle_hidden = nil
        vm:SetMaterial("")
        hook.Remove("PreDrawViewModel", "ladle")
    end

    function SWEP:PostDrawViewModel(vm, _, _, flags)
        if not IsValid(vm) then return end
        vm:SetMaterial("engine/occlusionproxy")

        if not vm.ladle_hidden then
            vm.ladle_hidden = true
            hook.Add("PreDrawViewModel", "ladle", ShowOtherWeapon)
        end

        self:DrawViewPot(vm, flags)
    end

    function SWEP:DrawViewPot(vm, flags)
        local bone = vm:LookupBone("ValveBiped.Bip01_R_Hand")
        local matrix = bone and vm:GetBoneMatrix(bone)
        if not matrix then return end
        local hand = matrix:GetAngles()
        local _, held = LocalToWorld(vector_origin, HAND, vector_origin, hand)
        local pos, ang = self:GetPotPose(matrix:GetTranslation() + hand:Forward() * 3.5 + hand:Right() * 1.5, held)
        local view = render.GetViewSetup()

        -- Same place on the screen as the hand but with the depth of the world, so that things in front of it hide it
        cam.Start3D(view.origin, view.angles, view.fovviewmodel, view.x, view.y, view.width, view.height, view.znear, view.zfar)
        render.DepthRange(0, 1)
        self:DrawPot(pos, ang, flags)
        render.DepthRange(0, 0.1)
        cam.End3D()
        if IsDepthPass(flags) then return end
        self:CheckTouch(view, (LocalToWorld(BOWL, angle_zero, pos, ang)))
        -- closer to the eye, so that it is not inside of what is in front
        self:EmitWater(LerpVector(0.6, view.origin, ViewToWorld(view, GetLip(pos, ang))))
    end
end

function SWEP:OnRemove()
    self:SetFlowSound(false)
end

function SWEP:Holster(wep)
    self:ChangeWater(MODE_IDLE)
    self:SetHoldType(self.HoldType)
    self:OnRemove()
    return true
end

function SWEP:OnDrop()
    self:ChangeWater(MODE_IDLE)
    self:OnRemove()
    return true
end
