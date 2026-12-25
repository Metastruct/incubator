if SERVER then AddCSLuaFile() end

-- Hold mouse1 to pour the water, mouse2 shoves people and throws the water. Look at a bucket close by to fill it again.
-- Jumping spills half of the water, looking too far up or down pours it out.
-- Water which lands runs the hook LadlePour(owner, trace, amount 0-1) on the server. When pouring, until something returns true.

SWEP.Base = "weapon_hl2basebludgeon" -- required, credits to original creators for the base and this file

SWEP.PrintName = "Ladle"
SWEP.Instructions = "Mouse1: pour water\nMouse2: throw water, shove\nLook at a bucket to refill"

SWEP.Spawnable = true

SWEP.Slot = 0
SWEP.SlotPos = 1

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
local SPILL_PITCH = 45
local MODE_IDLE, MODE_POUR, MODE_REFILL, MODE_SPILL = 0, 1, 2, 3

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

    if self:IsPouring() then
        level = level - math.max(passed - TILT_TIME, 0) / POUR_TIME
    elseif mode == MODE_REFILL then
        level = level + passed / REFILL_TIME
    end

    return math.Clamp(level, 0, 1)
end

function SWEP:IsPouring()
    local mode = self:GetWaterMode()

    return mode == MODE_POUR or mode == MODE_SPILL
end

function SWEP:IsWaterFlowing()
    return self:IsPouring() and CurTime() - self:GetWaterTime() > TILT_TIME and self:GetWater() > 0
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

    return IsValid(ent) and buckets[ent:GetModel()] or false
end

-- Where the water leaves the pot, close enough to both views and the same on the server
function SWEP:GetSpout()
    local owner = self:GetOwner()
    local start = owner:GetShootPos()
    local ang = owner:EyeAngles()
    local reach = (self:GetWaterMode() == MODE_POUR and 26 or 14) * math.cos(math.rad(ang.p)) + 13
    local forward = Angle(0, ang.y, 0):Forward()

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
    local mode = MODE_IDLE

    if owner:KeyDown(IN_ATTACK) then
        mode = MODE_POUR
    elseif self:IsAtBucket() then
        mode = MODE_REFILL
    elseif math.abs(math.NormalizeAngle(owner:EyeAngles().p)) > SPILL_PITCH then
        mode = MODE_SPILL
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

    if flowing and not self.poured and self:GetWaterAmount() >= ENOUGH then
        self.poured = hook.Run("LadlePour", owner, self:GetPourTrace(), self:GetWaterAmount())
    end
end

if CLIENT then
    local GRIP = Vector(0, -7.5, 1.5) -- where the pot model is held, the handle points to -y
    local BOWL = Vector(0, 5.41, 0)
    local BOWL_RADIUS = 4.15 -- just inside the wall at the water level, which narrows downwards
    local WATER_TOP, WATER_BOTTOM = 0.9, -2
    local TILT = -115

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

        if not self:IsPouring() then
            tilt = math.Approach(tilt, 0, step * 4)
        elseif mode == MODE_SPILL or extend > 0.8 then
            tilt = math.Approach(tilt, 1, step * 4)
        end

        self.extend, self.tilt = extend, tilt
        -- the arm model ends at the elbow, keep that out of view when swinging
        local swinging = self:GetNextSecondaryFire() - CurTime() > self.Secondary.Delay - 0.7
        self.lower = math.Approach(self.lower or 0, swinging and 1 or 0, step * (swinging and 12 or 3))
    end

    function SWEP:GetPourPose()
        local extend, tilt = self.extend or 0, self.tilt or 0

        return math.EaseInOut(extend, 0.5, 0.5), math.EaseInOut(tilt, 0.5, 0.5)
    end

    -- Always level and turned to where the owner looks, so that both views show the same pose.
    -- The pitch turns the pot around its handle.
    function SWEP:GetPotPose(owner, grip)
        self:UpdatePose()
        local _, tilt = self:GetPourPose()
        local ang = Angle(tilt * TILT, owner:EyeAngles().y - 90, 0)
        local pos = LocalToWorld(-GRIP, angle_zero, grip, ang)

        return pos, ang
    end

    local function DrawWater(pos, ang, level)
        if level <= 0.02 then return end
        local z = Lerp(level, WATER_BOTTOM, WATER_TOP)
        local radius = BOWL_RADIUS * Lerp(level, 0.905, 1)
        local center = LocalToWorld(BOWL + Vector(0, 0, z), angle_zero, pos, ang)
        local right, forward = ang:Forward(), ang:Right()
        local light = render.GetLightColor(center)
        local r, g, b = math.min(light.x * 1.5 + 0.12, 1), math.min(light.y * 1.5 + 0.14, 1), math.min(light.z * 1.5 + 0.16, 1)
        local ripple = math.sin(RealTime() * 3) * 12
        render.SetMaterial(matWater)
        mesh.Begin(MATERIAL_TRIANGLES, 20)

        for i = 0, 19 do
            local a, a2 = i / 10 * math.pi, (i + 1) / 10 * math.pi
            mesh.Position(center)
            mesh.Color(110 * r, 150 * g, 175 * b, 130 + ripple)
            mesh.AdvanceVertex()
            mesh.Position(center + (right * math.cos(a) + forward * math.sin(a)) * radius)
            mesh.Color(190 * r, 220 * g, 235 * b, 170)
            mesh.AdvanceVertex()
            mesh.Position(center + (right * math.cos(a2) + forward * math.sin(a2)) * radius)
            mesh.Color(190 * r, 220 * g, 235 * b, 170)
            mesh.AdvanceVertex()
        end

        mesh.End()
    end

    function SWEP:DrawPot(pos, ang)
        if not IsValid(pot) then
            pot = ClientsideModel(self.WorldModel, RENDERGROUP_OTHER)
            if not IsValid(pot) then return end
            pot:SetNoDraw(true)
        end

        pot:SetPos(pos)
        pot:SetAngles(ang)
        pot:SetupBones()
        render.SetColorModulation(1, 1, 1)
        pot:DrawModel()
        DrawWater(pos, ang, self:GetWater())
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

    local function GetLip(pos, ang)
        return (LocalToWorld(BOWL + Vector(-BOWL_RADIUS, 0, 1.4), angle_zero, pos, ang))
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
        local pos, ang = self:GetPotPose(owner, matrix:GetTranslation() + hand:Forward() * 3.5 + hand:Right() * 1.5)
        self:DrawPot(pos, ang)
        self:EmitWater(GetLip(pos, ang))
    end

    function SWEP:GetViewModelPosition(pos, ang)
        local extend = self:GetPourPose()

        return pos + ang:Up() * ((5 - extend * 1.5) * (1 - (self.lower or 0))) - ang:Right() * (2 + extend * 5) + ang:Forward() * extend * 4, ang
    end

    function SWEP:PostDrawViewModel(vm, ply, wep)
        if not IsValid(vm) then return end
        vm:SetMaterial("engine/occlusionproxy")
        local bone = vm:LookupBone("ValveBiped.Bip01_R_Hand")
        local matrix = bone and vm:GetBoneMatrix(bone)
        if not matrix then return end
        local hand = matrix:GetAngles()
        local pos, ang = self:GetPotPose(ply, matrix:GetTranslation() + hand:Forward() * 3.5 + hand:Right() * 1.5)
        self:DrawPot(pos, ang)

        -- the view model has its own field of view, the water is in the world
        local view = render.GetViewSetup()
        local scale = math.tan(math.rad(view.fov / 2)) / math.tan(math.rad(view.fovviewmodel / 2))
        local lip = WorldToLocal(GetLip(pos, ang), angle_zero, view.origin, view.angles)
        lip.y = lip.y * scale
        lip.z = lip.z * scale
        -- same place on the screen but closer, so that it is not inside of what is in front
        self:EmitWater((LocalToWorld(lip * 0.6, angle_zero, view.origin, view.angles)))
    end
end

function SWEP:OnRemove()
    self:SetFlowSound(false)

    if CLIENT then
        local owner = self:GetOwner() or LocalPlayer()

        if IsValid(owner) then
            local vm = owner:GetViewModel() or NULL
            if IsValid(vm) then vm:SetMaterial() end
        end
    end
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
