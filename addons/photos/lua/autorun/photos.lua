AddCSLuaFile()

-- Photos: share screenshots from the camera and spawn them in the world.
--
-- photos/cl_textures.lua   downloads, and the few textures all photos share
-- photos/cl_share.lua      the window for choosing, uploading, looking and saving
-- photos/cl_p2p.lua        experimental, sends a photo straight to friends, off by default
-- entities/sent_photo.lua  the photo in the world
--
-- The pictures are uploaded to scripts/photos of our nginx (metastruct/ops/nginx) with a token this server signs.
-- Based on the photos of mesta.

photos = photos or {}
photos.URL = "https://g3cf.metastruct.net/photos/"
photos.MAX = 48 -- on the whole server
photos.MAX_PLAYER = 8
photos.MAX_UPLOAD = 4 * 1024 * 1024 -- the same as in nginx
photos.SIZES = {{"Small", 24, "GameUI_Small"}, {"Medium", 48, "GameUI_Medium"}, {"Large", 96, "GameUI_Large"}} -- the longest side
photos.THICK = 0.5

-- What the messages are, in both directions
photos.TOKEN, photos.SPAWN, photos.REMOVE, photos.DELETE, photos.RESIZE, photos.SIGNAL, photos.OPEN = 0, 1, 2, 3, 4, 5, 6
photos.MAX_SIGNAL = 12000

-- "accountid/hash.jpg", returns the accountid
function photos.GetOwner(name)
	local account, hash = name:match("^(%d+)/(%x+)%.jpg$")

	return hash and #hash == 32 and #account <= 10 and tonumber(account) or nil
end

function photos.CanEdit(ent, ply)
	return ply:IsAdmin() or photos.GetOwner(ent:GetFile()) == ply:AccountID() or SERVER and ent.photo_owner == ply
end

if CLIENT then
	photos.jpeg = include("photos/jpeg.lua")
	include("photos/cl_textures.lua")
	include("photos/cl_share.lua")
	include("photos/cl_p2p.lua")

	return
end

AddCSLuaFile("photos/jpeg.lua")
AddCSLuaFile("photos/cl_textures.lua")
AddCSLuaFile("photos/cl_share.lua")
AddCSLuaFile("photos/cl_p2p.lua")
util.AddNetworkString("photos")

local function GetKey()
	for _, name in ipairs({"cfg/ingameauth2.cfg", "cfg/ingameauth.cfg"}) do
		local secret = string.Trim(file.Read(name, "GAME") or "")
		-- these tokens are good for nothing else
		if #secret >= 5 then return util.SHA256("photos:" .. secret) end
	end
end

local function MakeToken(act, account, name)
	local key = GetKey()
	if not key or not JWT then return end
	local id = {}

	for i = 1, 4 do
		id[i] = ("%08x"):format(math.random(0, 0x7fffffff))
	end

	return JWT({
		aud = "photos",
		act = act,
		sub = tostring(account),
		file = name,
		jti = util.SHA256(table.concat(id) .. SysTime() .. key):sub(1, 32),
		iat = os.time(),
		exp = os.time() + 120
	}, key)
end

-- Stays when the player comes back. Returns if there was one left.
local buckets = {}

local function Take(ply, what, size, per_second)
	local key = what .. ply:SteamID()
	local bucket = buckets[key]

	if not bucket then
		bucket = {size, CurTime()}
		buckets[key] = bucket
	end

	bucket[1] = math.min(size, bucket[1] + (CurTime() - bucket[2]) * per_second)
	bucket[2] = CurTime()
	if bucket[1] < 1 then return false end
	bucket[1] = bucket[1] - 1

	return true
end

local function CanSpawn(ply)
	local all, own = ents.FindByClass("sent_photo"), 0
	if #all >= photos.MAX then return false, "There are already " .. photos.MAX .. " photos" end

	for _, ent in ipairs(all) do
		if ent.photo_owner == ply then own = own + 1 end
	end

	if own >= photos.MAX_PLAYER then return false, "You already have " .. own .. " photos out" end
	if not ply:Alive() then return false, "Not while dead" end

	return hook.Run("PlayerSpawnSENT", ply, "sent_photo") ~= false
end

-- On the wall in front of the player, or in the air
local function FindPlace(ply, w, h)
	local tr = util.TraceLine({
		start = ply:EyePos(),
		endpos = ply:EyePos() + ply:GetAimVector() * 110,
		filter = ply,
		mask = MASK_SOLID
	})

	if tr.Hit and not tr.StartSolid and math.abs(tr.HitNormal.z) < 0.7 and not IsValid(tr.Entity) then
		return tr.HitPos + tr.HitNormal * (photos.THICK / 2 + 0.2), tr.HitNormal:Angle()
	end

	local pos = ply:EyePos() + ply:GetAimVector() * (tr.Hit and math.max(tr.Fraction * 110 - 4, 20) or 80)
	-- not into the ground
	local ground = util.TraceLine({start = pos, endpos = pos - Vector(0, 0, h / 2 + 1), filter = ply, mask = MASK_SOLID})
	if ground.Hit and not ground.StartSolid then pos.z = ground.HitPos.z + h / 2 + 1 end

	return pos, Angle(0, ply:EyeAngles().y + 180, 0)
end

function photos.Spawn(ply, name, w, h, time)
	local ok, reason = CanSpawn(ply)

	if not ok then
		if reason then ply:ChatPrint(reason) end

		return
	end

	local ent = ents.Create("sent_photo")
	if not IsValid(ent) then return end
	local aspect = math.Clamp(w / h, 0.4, 2.5)
	local size = photos.SIZES[2][2]
	ent:SetFile(name)
	ent:SetAspect(aspect)
	ent:SetSize(size)
	ent:SetAuthor(utf8.force(ply:Nick()):sub(1, 64))
	ent:SetTime(math.Clamp(time, 0, os.time()))
	local pos, ang = FindPlace(ply, ent:GetPhotoSize())
	ent:SetPos(pos)
	ent:SetAngles(ang)
	ent.photo_owner = ply
	ent:Spawn()
	ent:Activate()
	if ent.CPPISetOwner then ent:CPPISetOwner(ply) end
	hook.Run("PlayerSpawnedSENT", ply, ent)
	undo.Create("Photo")
	undo.AddEntity(ent)
	undo.SetPlayer(ply)
	undo.Finish()
	ply:AddCleanup("sents", ent)

	return ent
end

-- From the upload server and from the world
local function Delete(ply, name)
	local account = photos.GetOwner(name)
	if not account or account ~= ply:AccountID() and not ply:IsAdmin() then return end
	local token = MakeToken("delete", account, name)
	if not token then return end

	if account ~= ply:AccountID() then
		ServerLog(("[Photos] %s <%s> deletes %s\n"):format(ply:Nick(), ply:SteamID(), name))
	end

	for _, ent in ipairs(ents.FindByClass("sent_photo")) do
		if ent:GetFile() == name then ent:Remove() end
	end

	local function Done(ok)
		if IsValid(ply) then ply:ChatPrint(ok and "The photo was deleted" or "The photo could not be deleted, try again later") end
	end

	HTTP({
		method = "POST",
		url = photos.URL .. "delete",
		body = "",
		type = "text/plain",
		headers = {Authorization = "Bearer " .. token},
		success = function(code) Done(code == 200) end,
		failed = function() Done(false) end
	})
end

local receivers = {
	[photos.TOKEN] = function(ply)
		local token = Take(ply, "token", 10, 0.1) and MakeToken("upload", ply:AccountID()) or ""
		net.Start("photos")
		net.WriteUInt(photos.TOKEN, 3)
		net.WriteString(token)
		net.Send(ply)
	end,
	[photos.SPAWN] = function(ply)
		local name, w, h, time = net.ReadString(), net.ReadUInt(13), net.ReadUInt(13), net.ReadUInt(32)
		-- only their own ones
		if photos.GetOwner(name) ~= ply:AccountID() or w < 16 or h < 16 then return end
		if Take(ply, "spawn", 4, 0.5) then photos.Spawn(ply, name, w, h, time) end
	end,
	[photos.REMOVE] = function(ply)
		local ent = net.ReadEntity()
		if IsValid(ent) and ent:GetClass() == "sent_photo" and photos.CanEdit(ent, ply) then ent:Remove() end
	end,
	[photos.RESIZE] = function(ply)
		local ent, size = net.ReadEntity(), photos.SIZES[net.ReadUInt(2)]
		if not size or not IsValid(ent) or ent:GetClass() ~= "sent_photo" or not photos.CanEdit(ent, ply) then return end
		if Take(ply, "resize", 4, 1) then ent:Resize(size[2]) end
	end,
	[photos.DELETE] = function(ply)
		if Take(ply, "delete", 10, 0.5) then Delete(ply, net.ReadString()) end
	end,
	-- Only carries the messages with which two players find each other, not the photos.
	-- The one who gets it ignores it unless both are friends and have it on.
	[photos.SIGNAL] = function(ply)
		local target, len = net.ReadEntity(), net.ReadUInt(14)
		if len > photos.MAX_SIGNAL or not IsValid(target) or not target:IsPlayer() or target == ply then return end
		if not Take(ply, "signal", 40, 0.5) then return end
		local data = net.ReadData(len)
		net.Start("photos")
		net.WriteUInt(photos.SIGNAL, 3)
		net.WriteEntity(ply)
		net.WriteUInt(#data, 14)
		net.WriteData(data, #data)
		net.Send(target)
	end
}

net.Receive("photos", function(bits, ply)
	if bits > (photos.MAX_SIGNAL + 64) * 8 then return end
	local receive = receivers[net.ReadUInt(3)]
	if receive then receive(ply) end
end)

-- Stays where it is let go
hook.Add("PhysgunDrop", "photos", function(_, ent)
	if ent:GetClass() ~= "sent_photo" then return end
	local phys = ent:GetPhysicsObject()
	if IsValid(phys) then phys:EnableMotion(false) end
end)
