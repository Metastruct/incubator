AddCSLuaFile()

-- Photos: share screenshots from the camera and spawn them in the world.
--
-- photos/cl_textures.lua   downloads, and the few textures all photos share
-- photos/cl_links.lua      pictures from other sites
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

-- Instead of such a name it can also be a picture on another site
function photos.CleanLink(url)
	url = url:Trim()
	if not url:find("^%w+://") then url = "https://" .. url end

	return gurl and gurl.make_downloadable(url) or url
end

function photos.IsLink(url)
	return #url <= 400 and url:find("^https?://[%w%.%-]+/[%w!#%$%%&%(%)%*%+,%-%./:;=%?@%[%]_~]+$") ~= nil and gurl ~= nil and gurl.check_url(url) == true
end

function photos.CanEdit(ent, ply)
	local account = ply:AccountID()

	return ply:IsAdmin() or photos.GetOwner(ent:GetFile()) == account or ent:GetSpawner() == account or SERVER and ent.photo_owner == ply
end

-- From our server, not only out of the world
function photos.CanDelete(name, ply)
	local owner = photos.GetOwner(name)

	return owner ~= nil and (ply:IsAdmin() or owner == ply:AccountID())
end

if CLIENT then
	photos.jpeg = include("photos/jpeg.lua")
	include("photos/cl_textures.lua")
	include("photos/cl_links.lua")
	include("photos/cl_share.lua")
	include("photos/cl_p2p.lua")

	return
end

AddCSLuaFile("photos/jpeg.lua")
AddCSLuaFile("photos/cl_textures.lua")
AddCSLuaFile("photos/cl_links.lua")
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

-- Not in the world yet. ply can be nil, for saves.
local function Create(ply, name, aspect, size, author, time)
	if IsValid(ply) then
		local ok, reason = CanSpawn(ply)

		if not ok then
			-- a dupe can have many
			if reason and Take(ply, "reason", 1, 0.5) then ply:ChatPrint(reason) end

			return
		end
	end

	local ent = ents.Create("sent_photo")
	if not IsValid(ent) then return end
	ent:SetFile(name)
	ent:SetAspect(math.Clamp(aspect, 0.4, 2.5))
	ent:SetSize(size)
	ent:SetAuthor(utf8.force(author:sub(1, 64)))
	ent:SetTime(math.Clamp(time, 0, os.time()))

	if IsValid(ply) then
		ent.photo_owner = ply
		ent:SetSpawner(ply:AccountID() or 0)
	end

	return ent
end

local function Finish(ply, ent)
	ent:Spawn()
	ent:Activate()
	if not IsValid(ply) then return end
	if ent.CPPISetOwner then ent:CPPISetOwner(ply) end
	hook.Run("PlayerSpawnedSENT", ply, ent)

	if not photos.GetOwner(ent:GetFile()) then
		ServerLog(("[Photos] %s <%s> presents %s\n"):format(ply:Nick(), ply:SteamID(), ent:GetFile()))
	end
end

function photos.Spawn(ply, name, w, h, time)
	local ent = Create(ply, name, w / h, photos.SIZES[2][2], ply:Nick(), time)
	if not ent then return end
	local pos, ang = FindPlace(ply, ent:GetPhotoSize())
	ent:SetPos(pos)
	ent:SetAngles(ang)
	Finish(ply, ent)
	undo.Create("Photo")
	undo.AddEntity(ent)
	undo.SetPlayer(ply)
	undo.Finish()
	ply:AddCleanup("sents", ent)

	return ent
end

local function IsNumber(value)
	return isnumber(value) and value == value and math.abs(value) < math.huge
end

-- Everything in a dupe can be written by the player
duplicator.RegisterEntityClass("sent_photo", function(ply, data)
	local vars = istable(data.DT) and data.DT or {}
	local name = vars.File
	if not isstring(name) or not photos.GetOwner(name) and not photos.IsLink(name) then return end
	if not isvector(data.Pos) or not isangle(data.Angle) then return end
	local size = photos.SIZES[2][2]

	for _, known in ipairs(photos.SIZES) do
		if known[2] == vars.Size then size = known[2] end
	end

	-- links are by whoever puts them up
	local owner = photos.GetOwner(name)
	local author = owner and player.GetByAccountID(owner) or not owner and ply
	author = IsValid(author) and author:Nick() or isstring(vars.Author) and vars.Author or "?"
	local ent = Create(ply, name, IsNumber(vars.Aspect) and vars.Aspect or 1.5, size, author, IsNumber(vars.Time) and vars.Time or os.time())
	if not ent then return end
	ent:SetPos(data.Pos)
	ent:SetAngles(data.Angle)
	Finish(ply, ent)

	return ent
end, "Data")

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
		-- only their own ones, or from a site gurl allows
		if photos.GetOwner(name) ~= ply:AccountID() and not photos.IsLink(name) or w < 16 or h < 16 then return end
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
