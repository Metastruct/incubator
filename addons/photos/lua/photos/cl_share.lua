-- The window for choosing a photo, and the one for looking at one

local MAX_MINE = 30 -- the server keeps as many
local MINE = "photos/mine.json"
local Phrase = photos.Phrase
local GOOD, BAD = NOTIFY_GENERIC, NOTIFY_ERROR

local function Notify(text, kind)
	notification.AddLegacy(text, kind or GOOD, 5)
	surface.PlaySound(kind == BAD and "buttons/button10.wav" or "buttons/button14.wav")
end

photos.Notify = Notify

local function Send(what, write)
	net.Start("photos")
	net.WriteUInt(what, 3)
	if write then write() end
	net.SendToServer()
end

-- What the player has uploaded, the newest first
local mine = util.JSONToTable(file.Read(MINE, "DATA") or "") or {}

local function SaveMine()
	file.Write(MINE, util.TableToJSON(mine))
end

local function ForgetMine(name, deleted)
	for i = #mine, 1, -1 do
		if mine[i].file == name then table.remove(mine, i) end
	end

	SaveMine()
	photos.Forget(name, deleted)
end

local function Spawn(entry)
	Send(photos.SPAWN, function()
		net.WriteString(entry.file)
		net.WriteUInt(entry.w, 13)
		net.WriteUInt(entry.h, 13)
		net.WriteUInt(entry.time, 32)
	end)
end

photos.Present = Spawn

local function Remove(ent)
	Send(photos.REMOVE, function() net.WriteEntity(ent) end)
end

local function Delete(name)
	Send(photos.DELETE, function() net.WriteString(name) end)
	ForgetMine(name, true)
end

function photos.AskDelete(name, done)
	Derma_Query("Delete this photo from the server?", "Delete Photo", Phrase("GameUI_Delete", "Delete"), function()
		Delete(name)
		if done then done() end
	end, Phrase("GameUI_Cancel", "Cancel"))
end

-- The file too if it is theirs
function photos.AskRemove(ent, done)
	if photos.CanDelete(ent:GetFile(), LocalPlayer()) then return photos.AskDelete(ent:GetFile(), done) end
	Remove(ent)
	if done then done() end
end

function photos.Save(name, time)
	photos.Fetch(name, function(data, why)
		if not data then return Notify(why, BAD) end
		local path = "photos/saved/" .. os.date("%Y-%m-%d_%H-%M-%S", time) .. "_" .. util.SHA256(name):sub(1, 8) .. ".jpg"
		file.Write(path, data)
		Notify("Saved to garrysmod/data/" .. path)
	end)
end

function photos.CopyLink(name)
	SetClipboardText(photos.GetLink(name))
	Notify("Link copied")
end

function photos.OpenAuthor(ent)
	if not IsValid(ent) then return end
	gui.OpenURL("https://steamcommunity.com/profiles/[U:1:" .. ent:GetAccount() .. "]")
end

-- Uploading
local uploading

local function Upload(token)
	local job = uploading

	HTTP({
		method = "POST",
		url = photos.URL .. "upload",
		type = "image/jpeg",
		body = job.data,
		headers = {Authorization = "Bearer " .. token},
		success = function(code, body)
			uploading = nil
			local result = util.JSONToTable(body or "")

			if code ~= 200 or not result or not result.ok then
				return Notify("The photo was not uploaded: " .. (result and result.error or "error " .. code), BAD)
			end

			local entry = {file = result.file, w = result.width, h = result.height, time = job.time}
			ForgetMine(entry.file)
			table.insert(mine, 1, entry)
			mine[MAX_MINE + 1] = nil
			SaveMine()
			Spawn(entry)
			Notify("Photo shared. Use it to carry it, right click it in the context menu for more.")
			if job.done then job.done() end
		end,
		failed = function(reason)
			uploading = nil
			Notify("The photo was not uploaded: " .. tostring(reason), BAD)
		end
	})
end

function photos.Upload(data, time, done)
	if uploading and uploading.started > RealTime() - 60 then return Notify("Still uploading the last photo", BAD) end

	uploading = {
		data = data,
		time = time,
		done = done,
		started = RealTime()
	}

	Send(photos.TOKEN)
end

-- Too large ones are made smaller
local loader

local function Shrink(data, w, h)
	local scale = math.min(photos.SLOT_W / w, photos.SLOT_H / h, 1)
	w, h = math.floor(w * scale), math.floor(h * scale)
	local target = GetRenderTargetEx("photos_shrink", photos.SLOT_W, photos.SLOT_H, RT_SIZE_LITERAL, MATERIAL_RT_DEPTH_NONE, 0, 0, IMAGE_FORMAT_RGBA8888)
	loader = loader or photos.MakeTexture("loader")
	photos.LoadTexture(loader, data)
	render.PushRenderTarget(target)
	render.Clear(0, 0, 0, 255)
	cam.Start2D()
	surface.SetDrawColor(255, 255, 255)
	surface.SetMaterial(loader.material)
	surface.DrawTexturedRect(0, 0, w, h)
	cam.End2D()

	local small = render.Capture({
		format = "jpeg",
		quality = 92,
		x = 0,
		y = 0,
		w = w,
		h = h
	})

	render.PopRenderTarget()

	return small
end

local jobs = {}

hook.Add("PostRender", "photos_share", function()
	local job = table.remove(jobs, 1)
	if job then job() end
end)

-- Calls back with data which can be uploaded, or nil and why
function photos.Prepare(data, callback)
	local jpeg = photos.jpeg
	local max_side, max_pixels = jpeg.MAX_SIDE, jpeg.MAX_PIXELS
	jpeg.MAX_SIDE, jpeg.MAX_PIXELS = 32768, 200000000
	local clean, w, h = jpeg.clean(data)
	jpeg.MAX_SIDE, jpeg.MAX_PIXELS = max_side, max_pixels
	if not clean then return callback(nil, w) end
	if w <= max_side and h <= max_side and w * h <= max_pixels and #clean <= photos.MAX_UPLOAD then return callback(clean) end

	jobs[#jobs + 1] = function()
		local small = Shrink(clean, w, h)
		callback(small, "could not make it smaller")
	end
end

-- Where the photos in the window come from. Every entry has read(callback), time and a url for the browser.
local sources = {
	{
		name = "Screenshots",
		icon = "icon16/camera.png",
		none = "No screenshots yet, take a photo with the camera first",
		list = function()
			local entries = {}

			for i, name in ipairs(file.Find("screenshots/*.jpg", "GAME", "datedesc")) do
				local path = "screenshots/" .. name

				entries[i] = {
					title = name,
					time = file.Time(path, "GAME"),
					url = "asset://garrysmod/" .. path,
					read = function(callback) callback(file.Read(path, "GAME")) end
				}
			end

			return entries
		end
	},
	{
		name = "Shared By Me",
		icon = "icon16/world.png",
		none = "You haven't shared photos yet",
		list = function()
			local entries = {}

			for i, data in ipairs(mine) do
				entries[i] = {
					title = "Shared photo",
					time = data.time,
					shared = data,
					url = photos.GetURL(data.file),
					read = function(callback) photos.Fetch(data.file, callback) end
				}
			end

			return entries
		end
	},
	{
		name = "From Friends",
		icon = "icon16/user_go.png",
		none = "Friends can send you photos directly when both have photos_p2p on (experimental)",
		list = function()
			local entries = {}

			for i, name in ipairs(file.Find("photos/friends/*.jpg", "DATA", "datedesc")) do
				local path = "photos/friends/" .. name

				entries[i] = {
					title = name,
					time = file.Time(path, "DATA"),
					url = "asset://garrysmod/data/" .. path,
					read = function(callback) callback(file.Read(path, "DATA")) end
				}
			end

			return entries
		end
	}
}

local window

local function ShareEntry(entry)
	if entry.shared then return Spawn(entry.shared) end

	entry.read(function(data)
		if not data then return Notify("Could not read the photo", BAD) end

		photos.Prepare(data, function(clean, why)
			if not clean then return Notify("This photo can't be shared: " .. tostring(why), BAD) end
			Notify("Uploading...")
			photos.Upload(clean, entry.time, function() if IsValid(window) then window:Reload() end end)
		end)
	end)
end

local function SendEntry(entry)
	entry.read(function(data)
		if not data then return Notify("Could not read the photo", BAD) end
		photos.Prepare(data, function(clean, why)
			if not clean then return Notify("This photo can't be sent: " .. tostring(why), BAD) end
			photos.SendToFriends(clean)
		end)
	end)
end

-- Chromium reads and decodes the pictures in its own processes, the game doesn't wait for them
local PAGE = [[<!DOCTYPE html><html><head><meta charset="utf-8"><style>
html { background: #1b1b1e; color: #ccc; font: 14px Roboto, sans-serif; user-select: none; }
body { margin: 0; padding: 4px; }
::-webkit-scrollbar { width: 12px; }
::-webkit-scrollbar-thumb { background: #55555c; border-radius: 6px; border: 2px solid #1b1b1e; }
#grid { display: grid; grid-template-columns: repeat(4, 1fr); gap: 4px; }
#none { padding-top: 35vh; text-align: center; }
#none:empty { display: none; }
.cell { aspect-ratio: 8 / 5; background: #29292d; border: 3px solid #323236; overflow: hidden; }
.cell:hover { border-color: #828282; }
.cell.chosen { border-color: #5aaaff; }
.cell img { width: 100%; height: 100%; object-fit: contain; display: block; }
</style></head><body><div id="none"></div><div id="grid"></div><script>
var grid = document.getElementById('grid'), chosen;
function choose(cell, i) {
	if (chosen) chosen.classList.remove('chosen');
	chosen = cell;
	cell.classList.add('chosen');
	photos.choose(i);
}
function show(entries, none) {
	chosen = null;
	grid.textContent = '';
	document.getElementById('none').textContent = entries.length ? '' : none;
	scrollTo(0, 0);
	entries.forEach(function (entry, i) {
		var cell = document.createElement('div'), image = document.createElement('img');
		cell.className = 'cell';
		cell.title = entry.title;
		image.loading = 'lazy';
		image.decoding = 'async';
		image.draggable = false;
		image.src = entry.url;
		cell.onclick = function () { choose(cell, i + 1); };
		cell.ondblclick = function () { photos.share(); };
		cell.oncontextmenu = function (event) {
			event.preventDefault();
			choose(cell, i + 1);
			photos.menu();
		};
		cell.appendChild(image);
		grid.appendChild(cell);
	});
}
</script></body></html>]]

function photos.OpenShare()
	if IsValid(window) then window:Remove() end
	local source, entries, selected = sources[1], {}, nil
	window = vgui.Create("DFrame")
	window:SetTitle("Share Photos")
	window:SetIcon("icon16/camera.png")
	window:SetSize(math.min(880, ScrW()), math.min(560, ScrH()))
	window:Center()
	window:MakePopup()
	local tabs = vgui.Create("Panel", window)
	tabs:Dock(TOP)
	tabs:SetTall(26)
	local grid = vgui.Create("DHTML", window)
	grid:Dock(FILL)
	grid:DockMargin(0, 4, 0, 4)
	local bottom = vgui.Create("Panel", window)
	bottom:Dock(BOTTOM)
	bottom:SetTall(28)

	local function Button(parent, text, icon, dock, wide, click, tooltip)
		local button = vgui.Create("DButton", parent)
		button:SetText(text)
		button:SetIcon(icon)
		button:Dock(dock)
		button:SetWide(wide)
		button:DockMargin(0, 0, 4, 0)
		button.DoClick = click
		if tooltip then button:SetTooltip(tooltip) end

		return button
	end

	local share, send, delete

	local function Update()
		share:SetEnabled(selected ~= nil)
		share:SetText(selected and selected.shared and "Present" or "Share And Present")
		send:SetVisible(photos.IsP2PEnabled())
		send:SetEnabled(selected ~= nil)
		delete:SetVisible(selected ~= nil and selected.shared ~= nil)
		bottom:InvalidateLayout()
	end

	function window:Reload()
		entries, selected = source.list(), nil
		local list = {}

		for i, entry in ipairs(entries) do
			list[i] = {title = entry.title .. "\n" .. os.date("%Y-%m-%d %H:%M", entry.time), url = entry.url}
		end

		grid:QueueJavascript(("show(%s, %q)"):format(#list > 0 and util.TableToJSON(list) or "[]", source.none))
		Update()
	end

	for _, tab in ipairs(sources) do
		local button = Button(tabs, tab.name, tab.icon, LEFT, 130, function()
			source = tab
			window:Reload()
		end)

		button.Think = function(self) self:SetToggle(source == tab) end
		button:SetIsToggle(true)
	end

	share = Button(bottom, "Share And Present", "icon16/picture_go.png", RIGHT, 150, function() if selected then ShareEntry(selected) end end, "Uploads the photo to our server and puts it in front of you, everybody can see it")
	send = Button(bottom, "Send To Friends", "icon16/user_go.png", RIGHT, 130, function() if selected then SendEntry(selected) end end, "Straight to your Steam friends on this server who also have photos_p2p on. Not uploaded.")

	Button(bottom, "From Link", "icon16/link_add.png", LEFT, 100, photos.AskLink, "Puts up a picture from another site, if the site is on the whitelist")

	delete = Button(bottom, Phrase("GameUI_Delete", "Delete"), "icon16/bin.png", RIGHT, 80, function()
		if not selected or not selected.shared then return end
		photos.AskDelete(selected.shared.file, function() if IsValid(window) then window:Reload() end end)
	end, "From our server, and everywhere it is presented")

	grid:AddFunction("photos", "choose", function(i)
		selected = entries[i]
		Update()
	end)

	grid:AddFunction("photos", "share", function() if selected then ShareEntry(selected) end end)

	grid:AddFunction("photos", "menu", function()
		if not selected then return end
		local shared = selected.shared
		local menu = DermaMenu()
		menu:AddOption(share:GetText(), share.DoClick):SetIcon("icon16/picture_go.png")
		if photos.IsP2PEnabled() then menu:AddOption(send:GetText(), send.DoClick):SetIcon("icon16/user_go.png") end

		if shared then
			menu:AddOption("Download", function() photos.Save(shared.file, shared.time) end):SetIcon("icon16/disk.png")
			menu:AddOption("Copy Link", function() photos.CopyLink(shared.file) end):SetIcon("icon16/link.png")
			menu:AddOption(delete:GetText(), delete.DoClick):SetIcon("icon16/bin.png")
		end

		menu:Open()
	end)

	grid:SetHTML(PAGE)
	window:Reload()
end

concommand.Add("photos_share", photos.OpenShare, nil, "Choose a screenshot to share")

local function AddSizes(menu, ent)
	for i, size in ipairs(photos.SIZES) do
		menu:AddOption(Phrase(size[3], size[1]), function()
			Send(photos.RESIZE, function()
				net.WriteEntity(ent)
				net.WriteUInt(i, 2)
			end)
		end)
	end
end

-- Looking at one
local viewer

function photos.Open(ent)
	if not IsValid(ent) or ent:GetClass() ~= "sent_photo" then return end
	if IsValid(viewer) then viewer:Remove() end
	local name, author, time = ent:GetFile(), ent:GetAuthor(), ent:GetTime()
	local aspect = math.max(ent:GetAspect(), 0.1)
	local tall = math.min(ScrH() * 0.75, ScrW() * 0.8 / aspect)
	viewer = vgui.Create("DFrame")
	viewer:SetTitle(("Photo by %s, %s"):format(author, os.date("%Y-%m-%d %H:%M", time)))
	viewer:SetIcon("icon16/picture.png")
	viewer:SetSize(math.max(tall * aspect, 560) + 10, tall + 66)
	viewer:Center()
	viewer:MakePopup()
	local bottom = vgui.Create("Panel", viewer)
	bottom:Dock(BOTTOM)
	bottom:SetTall(28)
	bottom:DockMargin(0, 4, 0, 0)
	local picture = vgui.Create("Panel", viewer)
	picture:Dock(FILL)

	picture.Paint = function(_, w, h)
		local material = photos.GetLoaded(name)
		if not material then return draw.SimpleText(Phrase("ugc.loading", "Loading..."), "DermaLarge", w / 2, h / 2, color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER) end
		local wide = math.min(w, h * aspect)
		surface.SetDrawColor(255, 255, 255)
		surface.SetMaterial(material)
		surface.DrawTexturedRect((w - wide) / 2, (h - wide / aspect) / 2, wide, wide / aspect)
	end

	local function Button(text, icon, click, tooltip)
		local button = vgui.Create("DButton", bottom)
		button:SetText(text)
		button:SetIcon(icon)
		button:SizeToContentsX(24)
		button:Dock(LEFT)
		button:DockMargin(0, 0, 4, 0)
		button.DoClick = click
		if tooltip then button:SetTooltip(tooltip) end
	end

	Button("Download", "icon16/disk.png", function() photos.Save(name, time) end)
	Button(Phrase("GameUI_Workshop_CopyToClipboard", "Copy Link"), "icon16/link.png", function() photos.CopyLink(name) end)
	Button("Author", "icon16/user.png", function() photos.OpenAuthor(ent) end, "Steam profile")
	if not photos.CanEdit(ent, LocalPlayer()) then return end

	Button(Phrase("addons.size", "Size"), "icon16/arrow_out.png", function()
		local menu = DermaMenu()
		AddSizes(menu, ent)
		menu:Open()
	end)

	Button(Phrase("remove", "Remove"), "icon16/cross.png", function()
		Remove(ent)
		viewer:Remove()
	end, "Only this one here, the photo stays in Shared By Me")

	if not photos.CanDelete(name, LocalPlayer()) then return end

	Button(Phrase("GameUI_Delete", "Delete"), "icon16/bin.png", function()
		photos.AskDelete(name, function() if IsValid(viewer) then viewer:Remove() end end)
	end, "From our server, and everywhere it is presented")
end

-- In the context menu
local function IsPhoto(_, ent)
	return IsValid(ent) and ent:GetClass() == "sent_photo"
end

local function CanEditPhoto(_, ent)
	return IsPhoto(_, ent) and photos.CanEdit(ent, LocalPlayer())
end

local function CanDeletePhoto(_, ent)
	return IsPhoto(_, ent) and photos.CanDelete(ent:GetFile(), LocalPlayer())
end

for i, property in ipairs({
	{"open", "Open Photo", "picture", IsPhoto, function(ent) photos.Open(ent) end},
	{"save", "Download Photo", "disk", IsPhoto, function(ent) photos.Save(ent:GetFile(), ent:GetTime()) end},
	{"link", "Copy Photo Link", "link", IsPhoto, function(ent) photos.CopyLink(ent:GetFile()) end},
	{"author", "Photo Author", "user", IsPhoto, function(ent) photos.OpenAuthor(ent) end},
	{"size", "Photo Size", "arrow_out", CanEditPhoto, function() end, function(_, option, ent) AddSizes(option:AddSubMenu(), ent) end},
	{"delete", "Delete Photo From Server", "bin", CanDeletePhoto, function(ent) photos.AskDelete(ent:GetFile()) end}
}) do
	properties.Add("photos_" .. property[1], {
		MenuLabel = property[2],
		Order = i,
		MenuIcon = "icon16/" .. property[3] .. ".png",
		Filter = property[4],
		Action = function(_, ent) if IsValid(ent) then property[5](ent) end end,
		MenuOpen = property[6]
	})
end

net.Receive("photos", function()
	local what = net.ReadUInt(3)

	if what == photos.TOKEN then
		local token = net.ReadString()
		if not uploading then return end

		if token == "" then
			uploading = nil

			return Notify("That was a lot of photos, wait a little", BAD)
		end

		Upload(token)
	elseif what == photos.OPEN then
		photos.Open(net.ReadEntity())
	elseif what == photos.SIGNAL then
		local ply = net.ReadEntity()
		photos.OnSignal(ply, net.ReadData(net.ReadUInt(14)))
	end
end)

-- The camera tells when it has taken one
local told

hook.Add("CameraPhotoTaken", "photos", function()
	if told then return end
	told = true
	notification.AddLegacy("Photo taken. Hold the context menu key and choose Share Photos to show it to others.", NOTIFY_HINT, 7)
end)
