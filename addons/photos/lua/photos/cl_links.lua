-- Pictures from other sites, as long as gurl allows the site

local MAX_DOWNLOAD = 8 * 1024 * 1024
local MAX_SIDE, MAX_PIXELS = 8192, 40000000
local TIMEOUT = 15

local PAGE = [[<!DOCTYPE html><html><body><script>
function convert(id, mime, data, wide, tall) {
	var image = new Image();
	image.onload = function () {
		var scale = Math.min(wide / image.naturalWidth, tall / image.naturalHeight, 1);
		var canvas = document.createElement('canvas');
		canvas.width = Math.max(Math.floor(image.naturalWidth * scale), 1);
		canvas.height = Math.max(Math.floor(image.naturalHeight * scale), 1);
		var context = canvas.getContext('2d');
		context.fillStyle = '#fff';
		context.fillRect(0, 0, canvas.width, canvas.height);
		context.drawImage(image, 0, 0, canvas.width, canvas.height);
		photo.converted(id, canvas.toDataURL('image/jpeg', 0.92).split(',')[1]);
	};
	image.onerror = function () { photo.converted(id, ''); };
	image.src = 'data:' + mime + ';base64,' + data;
}
</script></body></html>]]

local function Number(data, at, count, little)
	local value = 0

	for i = 0, count - 1 do
		value = value * 256 + (data:byte(little and at + count - 1 - i or at + i) or 0)
	end

	return value
end

-- What it is and how large, nil when it can't be used. A small file can claim to be a gigantic picture.
local function GetInfo(data)
	if data:sub(1, 8) == "\137PNG\r\n\26\n" then return "image/png", Number(data, 17, 4), Number(data, 21, 4) end
	if data:sub(1, 4) == "GIF8" then return "image/gif", Number(data, 7, 2, true), Number(data, 9, 2, true) end
	if data:sub(1, 4) ~= "RIFF" or data:sub(9, 12) ~= "WEBP" then return end
	local kind = data:sub(13, 16)
	if kind == "VP8X" then return "image/webp", Number(data, 25, 3, true) + 1, Number(data, 28, 3, true) + 1 end
	if kind == "VP8 " then return "image/webp", Number(data, 27, 2, true) % 16384, Number(data, 29, 2, true) % 16384 end

	if kind == "VP8L" then
		local bits = Number(data, 22, 4, true)

		return "image/webp", bits % 16384 + 1, math.floor(bits / 16384) % 16384 + 1
	end
end

local panel
local waiting, last_id = {}, 0

local function Finish(id, data)
	local callback = waiting[id]
	if not callback then return end
	waiting[id] = nil
	timer.Remove("photos_convert_" .. id)
	callback(data)
	-- a browser for nothing
	if next(waiting) or not IsValid(panel) then return end

	timer.Create("photos_convert", 30, 1, function()
		if not next(waiting) and IsValid(panel) then panel:Remove() end
	end)
end

-- Into a JPEG which fits into a slot
local function Convert(data, mime, callback)
	if not IsValid(panel) then
		panel = vgui.Create("DHTML")
		panel:SetSize(8, 8)
		panel:SetPaintedManually(true)
		panel:SetMouseInputEnabled(false)
		panel:SetKeyboardInputEnabled(false)
		panel:AddFunction("photo", "converted", function(id, result) Finish(id, result ~= "" and util.Base64Decode(result) or nil) end)
		panel:SetHTML(PAGE)
	end

	last_id = last_id + 1
	local id = last_id
	waiting[id] = callback
	timer.Create("photos_convert_" .. id, TIMEOUT, 1, function() Finish(id) end)
	panel:QueueJavascript(("convert(%d, '%s', '%s', %d, %d)"):format(id, mime, util.Base64Encode(data, true), photos.SLOT_W, photos.SLOT_H))
end

-- Calls back with a JPEG, or nil and why
function photos.FetchLink(url, callback)
	if not photos.IsLink(url) then return callback(nil, "This site is not on the whitelist") end

	http.Fetch(url, function(body, _, _, code)
		if code ~= 200 then return callback(nil, "The site answered " .. code) end
		if #body > MAX_DOWNLOAD then return callback(nil, "The picture is too large") end
		local mime, w, h = GetInfo(body)

		if not mime then
			local jpeg = photos.jpeg
			local clean, wide, tall = jpeg.clean(body)
			-- Exif can say that it is sideways, the browser knows about that
			if clean and #clean <= photos.MAX_UPLOAD and not body:find("Exif", 1, true) then return callback(clean) end
			local max_side, max_pixels = jpeg.MAX_SIDE, jpeg.MAX_PIXELS
			jpeg.MAX_SIDE, jpeg.MAX_PIXELS = MAX_SIDE, MAX_PIXELS
			clean, wide, tall = jpeg.clean(body)
			jpeg.MAX_SIDE, jpeg.MAX_PIXELS = max_side, max_pixels
			if not clean then return callback(nil, wide == "not a JPEG" and "This is not a picture" or "Can't show this picture: " .. wide) end
			mime, w, h = "image/jpeg", wide, tall
		end

		if w < 1 or h < 1 or w > MAX_SIDE or h > MAX_SIDE or w * h > MAX_PIXELS then return callback(nil, "The picture has too many pixels") end

		Convert(body, mime, function(data)
			if data and photos.jpeg.clean(data) then return callback(data) end
			callback(nil, "Could not read this picture")
		end)
	end, function() callback(nil, "Could not download") end)
end

function photos.AskLink()
	Derma_StringRequest("Present A Picture", "The address of a picture, from a site on the whitelist (Imgur, Discord, Steam, GitHub...)", "", function(text)
		local url = photos.CleanLink(text)
		if not photos.IsLink(url) then return photos.Notify("This site is not on the whitelist, or the address is wrong", NOTIFY_ERROR) end

		photos.Fetch(url, function(data, why)
			local clean, w, h

			if data then
				clean, w, h = photos.jpeg.clean(data)
				why = w
			end

			if not clean then return photos.Notify(tostring(why), NOTIFY_ERROR) end
			photos.Present({file = url, w = w, h = h, time = os.time()})
		end)
	end)
end
