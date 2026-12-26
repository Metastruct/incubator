AddCSLuaFile()

-- Gamepads and steering wheels for Glide, through the joystick module (gmcl_joystick) which Wire and simfphys use too.
--
-- Xbox pads work without setting anything up. Everything can be bound in joyconfig (category Glide), a wheel needs that.
-- In aircraft the left stick is pitch and roll, the bumpers are the rudder and the triggers the throttle.

local TAG = "glide_gamepad"

-- uid in joyconfig, what it is called there, and where it is on an Xbox pad: axis and direction
local AXES = {
	{"glide_left", "Left, Roll Left", 0, -1},
	{"glide_right", "Right, Roll Right", 0, 1},
	{"glide_forward", "Lean Forward, Nose Down", 1, -1},
	{"glide_back", "Lean Back, Nose Up", 1, 1},
	{"glide_accelerate", "Accelerate, Throttle Up", 2, -1}, -- both triggers are one axis
	{"glide_brake", "Brake, Throttle Down", 2, 1},
	{"glide_yaw_left", "Rudder Left"},
	{"glide_yaw_right", "Rudder Right"}
}

-- the action, uid, name and the button on an Xbox pad. land and air are for which vehicles it is.
local BUTTONS = {
	{"handbrake", "glide_handbrake", "Handbrake", 0, land = true},
	{"horn", "glide_horn", "Horn", 1, land = true},
	{"headlights", "glide_headlights", "Headlights", 2, land = true},
	{"toggle_engine", "glide_engine", "Engine On And Off", 3, land = true, air = true},
	{"shift_down", "glide_shift_down", "Shift Down", 4, land = true},
	{"shift_up", "glide_shift_up", "Shift Up", 5, land = true},
	{"siren", "glide_siren", "Siren", 8, land = true},
	{"attack", "glide_attack", "Attack", 9, land = true},
	{"signal_left", "glide_signal_left", "Signal Left", 6, land = true},
	{"signal_right", "glide_signal_right", "Signal Right", 7, land = true},
	{"attack", "glide_air_attack", "Aircraft Attack", 0, air = true},
	{"attack_alt", "glide_air_attack2", "Aircraft Attack 2", 2, air = true},
	{"countermeasures", "glide_flares", "Countermeasures", 1, air = true},
	{"landing_gear", "glide_landing_gear", "Landing Gear", 8, air = true},
	{"switch_weapon", "glide_weapon", "Switch Weapon", 9, air = true}
}

local function IsAircraft(vehicle)
	return vehicle.VehicleType == Glide.VEHICLE_TYPE.PLANE or vehicle.VehicleType == Glide.VEHICLE_TYPE.HELICOPTER
end

if SERVER then
	util.AddNetworkString(TAG)

	local function Register()
		if not Glide or not jcon or not jcon.register then return end

		for _, axis in ipairs(AXES) do
			jcon.register({uid = axis[1], type = "analog", description = axis[2], category = "Glide"})
		end

		for _, button in ipairs(BUTTONS) do
			jcon.register({uid = button[2], type = "digital", description = button[3], category = "Glide"})
		end
	end

	hook.Add("JoystickInitialize", TAG, Register)
	Register()

	local TIMEOUT = 0.5
	local FLOATS = {"steer", "accelerate", "brake", "lean_pitch", "pitch", "roll", "yaw", "throttle"}
	local active = {} -- by player

	-- The pad was let go or the player left
	local function Release(ply)
		local state = active[ply]
		if not state then return end
		active[ply] = nil

		-- Glide's own mouse steering again
		if state.settings then
			state.settings.mouseSteerMode, state.settings.mouseFlyMode = state.steer_mode, state.fly_mode
		end

		if not IsValid(state.vehicle) then return end

		for _, action in ipairs(FLOATS) do
			state.vehicle:SetInputFloat(1, action, 0)
		end
	end

	local function GetDriven(ply)
		local vehicle = ply:GlideGetVehicle()
		if IsValid(vehicle) and ply:GlideGetSeatIndex() == 1 then return vehicle end
	end

	local function Drive(ply, x, y, yaw, accelerate, brake)
		local vehicle = GetDriven(ply)
		local state = active[ply]
		if state and state.vehicle ~= vehicle then Release(ply) end
		if not vehicle then return end
		if x == 0 and y == 0 and yaw == 0 and accelerate == 0 and brake == 0 then return Release(ply) end
		if hook.Run("Glide_CanPlayerVehicleInput", ply, vehicle, "accelerate", accelerate > 0) == false then return Release(ply) end
		state = active[ply]

		if not state then
			state = {vehicle = vehicle}
			active[ply] = state
			-- or it writes over these every tick
			local settings = Glide.playerSettings[ply]

			if settings then
				state.settings, state.steer_mode, state.fly_mode = settings, settings.mouseSteerMode, settings.mouseFlyMode
				settings.mouseSteerMode, settings.mouseFlyMode = 0, 2
			end
		end

		state.expires = CurTime() + TIMEOUT
		vehicle:AwakePhysics()

		if IsAircraft(vehicle) then
			vehicle:SetInputFloat(1, "roll", x)
			vehicle:SetInputFloat(1, "pitch", y)
			vehicle:SetInputFloat(1, "yaw", yaw)
			vehicle:SetInputFloat(1, "throttle", accelerate - brake)
		else
			vehicle:SetInputFloat(1, "steer", x)
			vehicle:SetInputFloat(1, "lean_pitch", y)
			vehicle:SetInputFloat(1, "accelerate", accelerate)
			vehicle:SetInputFloat(1, "brake", brake)
		end

		-- the engine starts with the press, which the numbers above don't send
		local pressed = accelerate > 0.1

		if pressed ~= state.pressed then
			state.pressed = pressed
			vehicle:OnSeatInput(1, IsAircraft(vehicle) and "throttle_up" or "accelerate", pressed)
		end
	end

	local function Press(ply, button, pressed)
		local vehicle = GetDriven(ply)
		if not button or not vehicle then return end
		if not (IsAircraft(vehicle) and button.air or not IsAircraft(vehicle) and button.land) then return end
		if hook.Run("Glide_CanPlayerVehicleInput", ply, vehicle, button[1], pressed) == false then return end
		vehicle:SetInputBool(1, button[1], pressed)
	end

	net.Receive(TAG, function(_, ply)
		if not Glide then return end
		if net.ReadBool() then return Press(ply, BUTTONS[net.ReadUInt(5)], net.ReadBool()) end
		local x, y, yaw = net.ReadInt(8) / 127, net.ReadInt(8) / 127, net.ReadInt(8) / 127
		Drive(ply, math.Clamp(x, -1, 1), math.Clamp(y, -1, 1), math.Clamp(yaw, -1, 1), net.ReadUInt(8) / 255, net.ReadUInt(8) / 255)
	end)

	hook.Add("Think", TAG, function()
		local time = CurTime()

		for ply, state in pairs(active) do
			if not IsValid(ply) or state.expires < time or GetDriven(ply) ~= state.vehicle then Release(ply) end
		end
	end)

	hook.Add("PlayerDisconnected", TAG, Release)

	return
end

local enabled = CreateClientConVar("glide_gamepad", "1", true, false, "Drive Glide vehicles with a gamepad, needs the joystick module", 0, 1)
local deadzone = CreateClientConVar("glide_gamepad_deadzone", "0.15", true, false, "How far the sticks move before they do something", 0, 0.9)
local look = CreateClientConVar("glide_gamepad_look", "1", true, false, "How fast the right stick turns the camera", 0, 10)
local invert = CreateClientConVar("glide_gamepad_invert_pitch", "0", true, false, "Left stick forward is nose up", 0, 1)

local RATE = 1 / 33
local KEEP_ALIVE = 0.2
local pad -- the number of an Xbox pad

local function FindPad()
	pad = nil

	for i = 0, joystick.count() - 1 do
		local name = tostring(joystick.name(i)):lower()

		if name:find("xbox", 1, true) or name:find("xinput", 1, true) then
			pad = i

			return
		end
	end
end

local function GetBind(uid)
	local bind = jcon and jcon.reg and jcon.reg.uid and jcon.reg.uid[uid]

	return bind and bind:IsBound() and bind or nil
end

-- -1 to 1
local function GetPadAxis(axis)
	return math.Clamp(joystick.axis(pad, axis) / 32767.5 - 1, -1, 1)
end

local function WithDeadzone(value)
	local dead = deadzone:GetFloat()

	return math.max(math.abs(value) - dead, 0) / (1 - dead) * (value < 0 and -1 or 1)
end

local function GetAxis(axis)
	local bind = GetBind(axis[1])
	if bind then return math.Clamp((tonumber(bind:GetValue()) or 0) / bind.max, 0, 1) end
	if not pad or not axis[3] then return 0 end

	return math.max(WithDeadzone(GetPadAxis(axis[3])) * axis[4], 0)
end

local function IsPressed(button)
	local bind = GetBind(button[2])
	if bind then return bind:GetValue() == true end

	return pad ~= nil and joystick.button(pad, button[4]) > 0
end

local last, last_sent = {0, 0, 0, 0, 0}, 0
local down = {}

local function SendAxes(x, y, yaw, accelerate, brake)
	local values = {math.Round(x * 127), math.Round(y * 127), math.Round(yaw * 127), math.Round(accelerate * 255), math.Round(brake * 255)}
	local changed, used = false, false

	for i, value in ipairs(values) do
		changed = changed or value ~= last[i]
		used = used or value ~= 0
	end

	if not changed and not (used and last_sent + KEEP_ALIVE < RealTime()) then return end
	last, last_sent = values, RealTime()
	-- letting go must arrive
	net.Start(TAG, used)
	net.WriteBool(false)
	net.WriteInt(values[1], 8)
	net.WriteInt(values[2], 8)
	net.WriteInt(values[3], 8)
	net.WriteUInt(values[4], 8)
	net.WriteUInt(values[5], 8)
	net.SendToServer()
end

local function SendButton(i, pressed)
	down[i] = pressed or nil
	net.Start(TAG)
	net.WriteBool(true)
	net.WriteUInt(i, 5)
	net.WriteBool(pressed)
	net.SendToServer()
end

local function ReleaseAll()
	SendAxes(0, 0, 0, 0, 0)

	for i in pairs(down) do
		SendButton(i, false)
	end
end

local next_update = 0

local function Update()
	local vehicle = Glide.currentVehicle
	if not IsValid(vehicle) or Glide.currentSeatIndex ~= 1 then return end
	local time = RealTime()

	if pad and look:GetFloat() > 0 and not gui.IsGameUIVisible() then
		local x, y = WithDeadzone(GetPadAxis(3)), WithDeadzone(GetPadAxis(4))
		local speed = look:GetFloat() * 3000 * RealFrameTime() -- like a mouse
		if x ~= 0 or y ~= 0 then Glide.Camera:InputMouseApply(nil, x * speed, y * speed) end
	end

	if next_update > time then return end
	next_update = time + RATE
	if gui.IsGameUIVisible() or not system.HasFocus() then return ReleaseAll() end
	if pad then joystick.refresh(pad) end
	local air = IsAircraft(vehicle)
	local value = {}

	for i, axis in ipairs(AXES) do
		value[i] = GetAxis(axis)
	end

	local yaw = value[8] - value[7]

	-- the bumpers
	if air and pad and yaw == 0 and not GetBind(AXES[7][1]) and not GetBind(AXES[8][1]) then
		yaw = (joystick.button(pad, 5) > 0 and 1 or 0) - (joystick.button(pad, 4) > 0 and 1 or 0)
	end

	local y = value[3] - value[4]
	SendAxes(value[2] - value[1], invert:GetBool() and -y or y, yaw, value[5], value[6])

	for i, button in ipairs(BUTTONS) do
		if air and button.air or not air and button.land then
			local pressed = IsPressed(button)
			if pressed ~= (down[i] or false) then SendButton(i, pressed) end
		end
	end
end

local function Stop()
	hook.Remove("Think", TAG)
	table.Empty(down)
	last = {0, 0, 0, 0, 0}
end

local function HasBinds()
	for _, axis in ipairs(AXES) do
		if GetBind(axis[1]) then return true end
	end

	return false
end

local told

local function Start(_, seat)
	Stop()
	if not enabled:GetBool() or seat ~= 1 or not joystick or not joystick.count then return end
	-- the other addon for this, both at once don't work
	local other = GetConVar("cm_support_disabled")
	if other and not other:GetBool() then return end
	FindPad()
	if not pad and not HasBinds() then return end
	hook.Add("Think", TAG, Update)
	if told then return end
	told = true
	notification.AddLegacy(pad and "Gamepad: left stick steers, triggers are gas and brake. More in joyconfig." or "Driving with your joyconfig binds", NOTIFY_HINT, 6)
	local engine_joystick = GetConVar("joystick")
	if engine_joystick and engine_joystick:GetBool() then notification.AddLegacy("If the gamepad also switches seats, enter joystick 0 in the console", NOTIFY_HINT, 8) end
end

hook.Add("Glide_OnLocalEnterVehicle", TAG, Start)
hook.Add("Glide_OnLocalExitVehicle", TAG, Stop)

cvars.AddChangeCallback("glide_gamepad", function()
	timer.Simple(0, function()
		if Glide and IsValid(Glide.currentVehicle) then
			ReleaseAll()
			Start(Glide.currentVehicle, Glide.currentSeatIndex)
		end
	end)
end, TAG)
