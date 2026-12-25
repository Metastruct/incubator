-- EXPERIMENTAL: sends a photo straight to the Steam friends on the server, with WebRTC in a hidden browser panel.
-- The game server only carries the messages with which the two find each other (photos.SIGNAL), never the photo.
--
-- Off by default. Both need photos_p2p 1 and to be friends on Steam. A direct connection tells each of them the
-- IP address of the other one, and the STUN server sees the address too.

local enabled = CreateClientConVar("photos_p2p", "0", true, false, "EXPERIMENTAL: send and receive photos directly with Steam friends. Your friends and the STUN server can see your IP address.", 0, 1)
local stun = CreateClientConVar("photos_p2p_stun", "stun:stun.l.google.com:19302", true, false, "Tells the public address of this computer, empty: only works in the same network")
local PIECE = 60000 -- characters to and from the browser at once
local MAX_FRIENDS = 8
local MAX_KEPT = 100 -- files
local COOLDOWN = 5 -- between photos from the same friend

local PAGE = [[<html><body><script>
var peers = {}, MAX = %d;
function drop(id) { var p = peers[id]; if (p) { delete peers[id]; clearTimeout(p.timer); p.pc.close(); } }
function end(id, why) { if (peers[id]) { drop(id); photo.done(id, why); } }
function make(id, stun) {
	drop(id);
	var p = peers[id] = { pc: new RTCPeerConnection({ iceServers: stun ? [{ urls: stun }] : [] }) };
	p.timer = setTimeout(function() { end(id, "no answer"); }, 45000);
	p.pc.onconnectionstatechange = function() { if (p.pc.connectionState == "failed") end(id, "could not connect"); };
	return p;
}
// all addresses in one message
async function describe(id, p, description) {
	await p.pc.setLocalDescription(description);
	if (p.pc.iceGatheringState != "complete") await new Promise(function(done) {
		setTimeout(done, 4000);
		p.pc.addEventListener("icegatheringstatechange", function() { if (p.pc.iceGatheringState == "complete") done(); });
	});
	if (peers[id] == p) photo.signal(id, JSON.stringify(p.pc.localDescription));
}
var data = "";
function piece(s) { data += s; }
function bytes() { var s = atob(data), b = new Uint8Array(s.length); for (var i = 0; i < s.length; i++) b[i] = s.charCodeAt(i); return b; }
var picture;
function loaded() { picture = bytes(); data = ""; }
async function send(id, stun) {
	try {
		var p = make(id, stun), c = p.pc.createDataChannel("photo"), b = picture, at = 0;
		c.binaryType = "arraybuffer"; c.bufferedAmountLowThreshold = 65536;
		function more() { while (at < b.length && c.bufferedAmount < 262144) { c.send(b.subarray(at, at + 16384)); at += 16384; } }
		c.onopen = function() { c.send(String(b.length)); more(); };
		c.onbufferedamountlow = more;
		c.onmessage = function() { end(id, "ok"); };
		c.onclose = function() { end(id, "closed"); };
		await describe(id, p, await p.pc.createOffer());
	} catch (e) { end(id, String(e)); }
}
async function offered(id, stun, offer) {
	try {
		var p = make(id, stun), size = 0, got = 0, parts = [];
		p.pc.ondatachannel = function(e) {
			var c = e.channel; c.binaryType = "arraybuffer";
			c.onmessage = function(m) {
				if (typeof m.data == "string") { if (!size) size = Number(m.data) || 0; if (size < 1 || size > MAX) end(id, "too large"); return; }
				got += m.data.byteLength;
				if (!size || got > size) return end(id, "wrong size");
				parts.push(new Uint8Array(m.data));
				if (got < size) return;
				var s = ""; parts.forEach(function(b) { s += String.fromCharCode.apply(null, b); });
				s = btoa(s);
				for (var i = 0; i < s.length; i += %d) photo.piece(id, s.substr(i, %d));
				c.send("ok");
				photo.received(id);
				setTimeout(function() { if (peers[id] == p) drop(id); }, 2000);
			};
		};
		await p.pc.setRemoteDescription(offer);
		await describe(id, p, await p.pc.createAnswer());
	} catch (e) { end(id, String(e)); }
}
async function answered(id, answer) { try { if (peers[id]) await peers[id].pc.setRemoteDescription(answer); } catch (e) { end(id, String(e)); } }
// the functions of Lua can be here later than the page
(function wait() { if (typeof photo == "undefined" || !photo.done) setTimeout(wait, 50); else photo.ready(); })();
</script></body></html>]]

function photos.IsP2PEnabled()
	return enabled:GetBool()
end

local function IsFriend(ply)
	return IsValid(ply) and ply:IsPlayer() and ply ~= LocalPlayer() and ply:GetFriendStatus() == "friend"
end

local panel, waiting
local incoming, last = {}, {}
local names = {}

local function GetPlayer(id)
	return player.GetByAccountID(tonumber(id) or 0)
end

local function Signal(id, data)
	local ply = GetPlayer(id)
	data = util.Compress(data)
	if not IsFriend(ply) or not data or #data > photos.MAX_SIGNAL then return end
	net.Start("photos")
	net.WriteUInt(photos.SIGNAL, 3)
	net.WriteEntity(ply)
	net.WriteUInt(#data, 14)
	net.WriteData(data, #data)
	net.SendToServer()
end

local function Received(id)
	local data = util.Base64Decode(table.concat(incoming[id] or {}))
	incoming[id] = nil
	local ply = GetPlayer(id)
	if not data or not IsFriend(ply) then return end
	-- nobody has checked this one
	data = photos.jpeg.clean(data)
	if not data then return end
	file.Write(("photos/friends/%d_%s.jpg"):format(os.time(), id), data)
	local files = file.Find("photos/friends/*.jpg", "DATA", "datedesc")

	for i = MAX_KEPT + 1, #files do
		file.Delete("photos/friends/" .. files[i])
	end

	photos.Notify(ply:Nick() .. " sent you a photo, it is in Share Photos > From Friends")
end

local function WithPanel(callback)
	if IsValid(panel) then
		if waiting then
			waiting[#waiting + 1] = callback
		else
			callback()
		end

		return
	end

	waiting = {callback}
	panel = vgui.Create("DHTML")
	panel:SetSize(8, 8)
	panel:SetPaintedManually(true)
	panel:SetMouseInputEnabled(false)
	panel:SetKeyboardInputEnabled(false)

	panel:AddFunction("photo", "ready", function()
		local callbacks = waiting or {}
		waiting = nil

		for _, func in ipairs(callbacks) do
			func()
		end
	end)

	panel:AddFunction("photo", "signal", Signal)

	panel:AddFunction("photo", "piece", function(id, data)
		local pieces = incoming[id] or {}
		incoming[id] = pieces
		if #pieces * PIECE < photos.MAX_UPLOAD * 1.5 then pieces[#pieces + 1] = data end
	end)

	panel:AddFunction("photo", "received", Received)

	panel:AddFunction("photo", "done", function(id, why)
		if not names[id] then return end
		photos.Notify(why == "ok" and "Photo sent to " .. names[id] or ("Photo not sent to %s: %s"):format(names[id], why), why ~= "ok" and NOTIFY_ERROR or nil)
		names[id] = nil
	end)

	panel:SetHTML(PAGE:format(photos.MAX_UPLOAD, PIECE, PIECE))
end

local function Run(name, ...)
	local args = {...}

	for i, arg in ipairs(args) do
		args[i] = '"' .. string.JavascriptSafe(tostring(arg)) .. '"'
	end

	panel:RunJavascript(name .. "(" .. table.concat(args, ",") .. ")")
end

function photos.SendToFriends(data)
	if not enabled:GetBool() then return end
	local friends = {}

	for _, ply in ipairs(player.GetHumans()) do
		if IsFriend(ply) and #friends < MAX_FRIENDS then friends[#friends + 1] = ply end
	end

	if #friends == 0 then return photos.Notify("None of your Steam friends is here", NOTIFY_ERROR) end

	WithPanel(function()
		local text = util.Base64Encode(data, true)

		for i = 1, #text, PIECE do
			Run("piece", text:sub(i, i + PIECE - 1))
		end

		Run("loaded")

		for _, ply in ipairs(friends) do
			if IsValid(ply) then
				local id = tostring(ply:AccountID())
				names[id] = ply:Nick()
				Run("send", id, stun:GetString())
			end
		end
	end)
end

function photos.OnSignal(ply, data)
	if not enabled:GetBool() or not IsFriend(ply) then return end
	data = util.Decompress(data or "", 65536)
	local message = data and util.JSONToTable(data)
	if not message or not isstring(message.sdp) then return end
	local id = tostring(ply:AccountID())
	-- only these two fields, as JSON it is also JavaScript
	local description = util.TableToJSON({type = message.type, sdp = message.sdp})

	if message.type == "offer" then
		if (last[id] or 0) > RealTime() - COOLDOWN then return end
		last[id] = RealTime()
		incoming[id] = nil

		WithPanel(function()
			panel:RunJavascript(('offered("%s","%s",%s)'):format(id, string.JavascriptSafe(stun:GetString()), description))
		end)
	elseif message.type == "answer" and IsValid(panel) and names[id] then
		panel:RunJavascript(('answered("%s",%s)'):format(id, description))
	end
end
