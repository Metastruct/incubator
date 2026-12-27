AddCSLuaFile()

-- Gamepads and steering wheels for Glide, through the joystick module (gmcl_joystick) which Wire and simfphys use too.
--
-- Xbox pads work without setting anything up. For wheels, pedals and other sticks there is glide_gamepad_setup, which
-- also maps how far they are moved. Buttons can be bound in joyconfig (category Glide), sticks too.
-- In aircraft the left stick is pitch and roll, the bumpers are the rudder and the triggers the throttle.
--
-- The same controls drive the Half-Life 2 cars and airboat, and the vehicles in KEY_VEHICLES which only know keys.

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
	local turning = {} -- by vehicle, who drives it with their own turn speed

	-- How fast the wheels follow the stick, from the driver's glide_gamepad_turn_speed. The vehicle's own setting stays as it is.
	local function SetTurnSpeed(vehicle, ply)
		if turning[vehicle] or not vehicle.GetSteerConeChangeRate then return end
		local original = vehicle.GetSteerConeChangeRate
		turning[vehicle] = {ply = ply, original = original}

		vehicle.GetSteerConeChangeRate = function(self)
			local speed = IsValid(ply) and ply:GetInfoNum("glide_gamepad_turn_speed", 1) or 1

			return original(self) * math.Clamp(speed, 0.2, 3)
		end
	end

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
		SetTurnSpeed(vehicle, ply)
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

		for vehicle, turn in pairs(turning) do
			if not IsValid(vehicle) then
				turning[vehicle] = nil
			elseif not IsValid(turn.ply) or GetDriven(turn.ply) ~= vehicle then
				vehicle.GetSteerConeChangeRate = turn.original
				turning[vehicle] = nil
			end
		end
	end)

	hook.Add("PlayerDisconnected", TAG, Release)

	return
end

local enabled = CreateClientConVar("glide_gamepad", "1", true, false, "Drive vehicles with a gamepad, needs the joystick module", 0, 1)
local deadzone = CreateClientConVar("glide_gamepad_deadzone", "0.15", true, false, "How far the sticks move before they do something", 0, 0.9)
local sensitivity = CreateClientConVar("glide_gamepad_sensitivity", "1", true, false, "How quickly the left stick steers, lower is finer near the middle. All the way is always full", 0.2, 3)
CreateClientConVar("glide_gamepad_turn_speed", "1", true, true, "How fast the wheels of Glide cars and bikes follow the stick", 0.2, 3)
local look = CreateClientConVar("glide_gamepad_look", "1", true, false, "How fast the right stick turns the camera", 0, 10)
local follow = CreateClientConVar("glide_gamepad_follow", "1", true, false, "Outside of Glide the camera turns to where you drive when the right stick isn't used", 0, 1)
local face_forward = CreateClientConVar("glide_gamepad_face_forward", "1", true, false, "In first person the camera faces forward, the right stick looks to the sides while it's held", 0, 1)
local invert = CreateClientConVar("glide_gamepad_invert_pitch", "0", true, false, "Left stick forward is nose up", 0, 1)

local vibration = CreateClientConVar("glide_gamepad_vibration", "1", true, false, "The gamepad vibrates in Glide vehicles", 0, 1)
local vibration_strength = CreateClientConVar("glide_gamepad_vibration_strength", "1", true, false, "How strongly the gamepad vibrates", 0, 2)

local SETUP = "glide_gamepad.json"

-- What can be mapped in the setup window: the numbers of both directions in AXES, and what to do for them
local CONTROLS = {
	{id = "steer", name = "Steering, Roll", negative = 1, positive = 2, first = "as far left as you want to use", second = "as far right as you want to use"},
	{id = "accelerate", name = "Accelerate", positive = 5, second = "pressed as far as you want to use"},
	{id = "brake", name = "Brake", positive = 6, second = "pressed as far as you want to use"},
	{id = "lean", name = "Lean, Pitch", negative = 3, positive = 4, first = "as far forward as you want to use", second = "as far back as you want to use"},
	{id = "yaw", name = "Rudder", negative = 7, positive = 8, first = "as far left as you want to use", second = "as far right as you want to use"}
}

-- By id: guid, name and axis of the device, the raw values where it rests and at both ends, and the deadzone
local maps = util.JSONToTable(file.Read(SETUP, "DATA") or "") or {}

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

-- Which device it is this time, nil when it isn't plugged in
local function FindDevices()
	for _, map in pairs(maps) do
		map.device = nil

		for i = 0, joystick.count() - 1 do
			local guid = joystick.guid(i) == map.guid
			if guid or not map.device and joystick.name(i) == map.name then map.device = i end
			if guid then break end
		end
	end
end

local function GetMap(id)
	local map = maps[id]

	return map and map.device and map or nil
end

-- -1 to 1, or 0 to 1 when it has only one direction
local function GetMapped(map)
	local moved = joystick.axis(map.device, map.axis) - map.rest
	local value = 0

	if map.first and moved * (map.first - map.rest) > 0 then
		value = -moved / (map.first - map.rest)
	elseif moved * (map.second - map.rest) > 0 then
		value = moved / (map.second - map.rest)
	end

	value = math.Clamp(value, -1, 1)
	local dead = math.Clamp(map.dead or 0, 0, 0.9)

	return math.max(math.abs(value) - dead, 0) / (1 - dead) * (value < 0 and -1 or 1)
end

local function RefreshAll()
	for i = 0, joystick.count() - 1 do
		joystick.refresh(i)
	end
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

-- How far each of AXES is moved, 0 to 1
local function ReadControls()
	RefreshAll()
	local value = {}

	for i, axis in ipairs(AXES) do
		value[i] = GetAxis(axis)
	end

	for _, control in ipairs(CONTROLS) do
		local map = GetMap(control.id)

		if map then
			local mapped = GetMapped(map)
			value[control.positive] = math.max(mapped, 0)
			if control.negative then value[control.negative] = math.max(-mapped, 0) end
		end
	end

	-- steering and lean, a curve so that all the way stays full
	local curve = 1 / math.Clamp(sensitivity:GetFloat(), 0.2, 3)

	for i = 1, 4 do
		value[i] = value[i] ^ curve
	end

	return value
end

local next_update = 0
local window

local SIDE_LOOK = 100 -- degrees with the stick all the way
local UP_LOOK = 40
local SIDE_LOOK_RATE = 8
local FOLLOW_AFTER = 1.5 -- seconds after looking around with the mouse

local ahead -- where the camera looks in first person, relative to the vehicle
local using_pad = false

-- from 0 to 1, how much of the way to go this frame
local function GetSideLookAmount(passed)
	return 1 - math.exp(-SIDE_LOOK_RATE * passed)
end

-- First person in Glide, returns false when the camera is free
local function FaceForward(vehicle, x, y)
	local camera = Glide.Camera

	if not face_forward:GetBool() or not camera.isActive or not camera.isInFirstPerson or camera.mode == Glide.CAMERA_TYPE.TURRET then
		ahead = nil

		return false
	end

	if x ~= 0 or y ~= 0 then
		using_pad = true
	elseif camera.lastMouseMoveTime + FOLLOW_AFTER > RealTime() then
		using_pad = false
	end

	if not using_pad then
		ahead = nil

		return false
	end

	local fixed = camera:IsFixed() -- then its angles are relative already
	ahead = ahead or fixed and Angle(camera.angles) or vehicle:WorldToLocalAngles(camera.angles)
	if Glide.Config.cameraInvertX then x = -x end
	if Glide.Config.cameraInvertY then y = -y end
	local amount = GetSideLookAmount(RealFrameTime())
	ahead.p = Lerp(amount, math.NormalizeAngle(ahead.p), y * UP_LOOK)
	ahead.y = Lerp(amount, math.NormalizeAngle(ahead.y), -x * SIDE_LOOK)
	ahead.r = 0
	camera.angles = fixed and Angle(ahead) or vehicle:LocalToWorldAngles(ahead)
	camera.centerStrength = 0

	return true
end

-- Vibration, through the browser of the game because the joystick module can't do it.
-- The browser only sees a gamepad after a button was pressed on it.

local BROWSER = [[<script>
function vibrate(strong, weak) {
	var pads = navigator.getGamepads ? navigator.getGamepads() : [];
	for (var i = 0; i < pads.length; i++) {
		var motors = pads[i] && pads[i].vibrationActuator;
		if (!motors) continue;
		// stops by itself when the game hangs
		var done = strong + weak > 0 ? motors.playEffect("dual-rumble", {duration: 400, strongMagnitude: strong, weakMagnitude: weak}) : motors.reset();
		if (done) done.catch(function() {});
	}
}
</script>]]

local VIBRATION_RATE = 0.1
local VIBRATION_KEEP = 0.25 -- sent again before it stops by itself
local CRASH_MIN, CRASH_FULL = 100, 700 -- how much the speed changes at once, in units per second
local CRASH_FADE = 3 -- per second
local SHIFT = 0.35

-- Only real slides, it would vibrate all the time otherwise
local SIDE_SLIP_MIN = 0.4
local FORWARD_SLIP_MIN = 0.4

local browser
local next_vibration, last_vibration, last_strong, last_weak = 0, 0, 0, 0
local bump, last_velocity, last_health, last_gear = 0

local function SendVibration(strong, weak)
	if not IsValid(browser) then return end
	local scale = vibration_strength:GetFloat()
	strong, weak = math.Round(math.Clamp(strong * scale, 0, 1), 2), math.Round(math.Clamp(weak * scale, 0, 1), 2)
	local time = RealTime()
	local on = strong + weak > 0
	if strong == last_strong and weak == last_weak and not (on and last_vibration + VIBRATION_KEEP < time) then return end
	last_strong, last_weak, last_vibration = strong, weak, time
	browser:QueueJavascript(("vibrate(%.2f, %.2f)"):format(strong, weak))
end

local function StartVibration()
	bump, last_velocity, last_health, last_gear = 0, nil, nil, nil
	if IsValid(browser) then return end
	browser = vgui.Create("DHTML")
	browser:SetSize(1, 1)
	browser:SetMouseInputEnabled(false)
	browser:SetKeyboardInputEnabled(false)
	browser:SetHTML(BROWSER)
	last_strong, last_weak = 0, 0
end

local function StopVibration()
	timer.Remove(TAG .. "_vibration")
	if not IsValid(browser) then return end
	SendVibration(0, 0)
	browser:Remove()
end

local function Vibrate(vehicle, time)
	if not pad or not vibration:GetBool() then return StopVibration() end
	if not IsValid(browser) then StartVibration() end

	-- crashes, landings and bumps
	local velocity = vehicle:GetVelocity()
	local hit = last_velocity and velocity:Distance(last_velocity) or 0
	last_velocity = velocity
	bump = math.max(bump - CRASH_FADE * RATE, 0)
	if hit > CRASH_MIN then bump = math.max(bump, math.Remap(math.min(hit, CRASH_FULL), CRASH_MIN, CRASH_FULL, 0.25, 1)) end

	local health = vehicle:GetChassisHealth()
	if last_health and health < last_health then bump = math.max(bump, math.Clamp((last_health - health) / 200, 0.3, 1)) end
	last_health = health

	if vehicle.GetGear then
		local gear = vehicle:GetGear()
		if last_gear and gear ~= last_gear then bump = math.max(bump, SHIFT) end
		last_gear = gear
	end

	if next_vibration > time then return end
	next_vibration = time + VIBRATION_RATE
	local slip = 0

	for _, wheel in ipairs(vehicle.wheels or {}) do
		if IsValid(wheel) and wheel.GetContactSurface and wheel:GetContactSurface() > 0 then
			slip = math.max(slip, math.abs(wheel:GetSideSlip()) - SIDE_SLIP_MIN, math.abs(wheel:GetForwardSlip()) * 0.04 - FORWARD_SLIP_MIN)
		end
	end

	slip = math.min(slip, 0.5)
	SendVibration(math.max(bump, slip * 0.5), math.max(bump * 0.7, slip))
end

-- Also works without a vehicle
local function TestVibration()
	if IsValid(Glide and Glide.currentVehicle) then return notification.AddLegacy("Get out of the vehicle to test the vibration", NOTIFY_HINT, 4) end
	StartVibration()
	notification.AddLegacy("Press a button on the gamepad, it should vibrate every second", NOTIFY_HINT, 6)
	local time = 0

	timer.Create(TAG .. "_vibration", 0.1, 80, function()
		time = time + 1
		local on = time % 10 < 5
		SendVibration(on and 0.6 or 0, on and 0.6 or 0)
		if time >= 80 then StopVibration() end
	end)
end

concommand.Add("glide_gamepad_vibration_test", TestVibration, nil, "Vibrates the gamepad for a few seconds")

local function Update()
	local vehicle = Glide.currentVehicle
	if not IsValid(vehicle) or Glide.currentSeatIndex ~= 1 then return end
	local time = RealTime()

	if not gui.IsGameUIVisible() then
		local x, y = 0, 0
		if pad and look:GetFloat() > 0 then x, y = WithDeadzone(GetPadAxis(3)), WithDeadzone(GetPadAxis(4)) end

		if not FaceForward(vehicle, x, y) and (x ~= 0 or y ~= 0) then
			local speed = look:GetFloat() * 3000 * RealFrameTime() -- like a mouse
			Glide.Camera:InputMouseApply(nil, x * speed, y * speed)
		end
	end

	if next_update > time then return end
	next_update = time + RATE

	if gui.IsGameUIVisible() or not system.HasFocus() or IsValid(window) then
		SendVibration(0, 0)

		return ReleaseAll()
	end

	Vibrate(vehicle, time)
	local air = IsAircraft(vehicle)
	local value = ReadControls()
	local yaw = value[8] - value[7]

	-- the bumpers
	if air and pad and yaw == 0 and not GetMap("yaw") and not GetBind(AXES[7][1]) and not GetBind(AXES[8][1]) then
		yaw = (joystick.button(pad, 5) > 0 and 1 or 0) - (joystick.button(pad, 4) > 0 and 1 or 0)
	end

	if value[1] + value[2] + value[5] + value[6] > 0 and Glide.Camera.lastMouseMoveTime + FOLLOW_AFTER < time then using_pad = true end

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
	StopVibration()
	table.Empty(down)
	last = {0, 0, 0, 0, 0}
	ahead, using_pad = nil, false
end

local function HasBinds()
	for _, axis in ipairs(AXES) do
		if GetBind(axis[1]) then return true end
	end

	return false
end

local function HasMaps()
	for id in pairs(maps) do
		if GetMap(id) then return true end
	end

	return false
end

local told

-- Looks for the devices, returns whether there is something to drive with
local function Prepare()
	if not enabled:GetBool() then return end

	if not joystick or not joystick.count then
		-- the game itself knows about Xbox pads
		local found = GetConVar("joy_xcontroller_found")
		if told or not found or not found:GetBool() then return end
		told = true

		return notification.AddLegacy("To drive with your gamepad enter glide_gamepad_setup in the console", NOTIFY_HINT, 8)
	end

	-- the other addon for this, both at once don't work
	local other = GetConVar("cm_support_disabled")
	if other and not other:GetBool() then return end
	FindPad()
	FindDevices()
	local ready = pad or HasBinds() or HasMaps()
	if told or not ready and joystick.count() == 0 then return ready end
	told = true
	if not ready then return notification.AddLegacy("To drive with your " .. joystick.name(0) .. " enter glide_gamepad_setup in the console", NOTIFY_HINT, 8) end
	notification.AddLegacy(HasMaps() and "Driving with the controls from glide_gamepad_setup" or pad and "Gamepad: left stick steers, triggers are gas and brake. To change it: glide_gamepad_setup" or "Driving with your joyconfig binds", NOTIFY_HINT, 6)
	local engine_joystick = GetConVar("joystick")
	if engine_joystick and engine_joystick:GetBool() then notification.AddLegacy("If the gamepad also switches seats, enter joystick 0 in the console", NOTIFY_HINT, 8) end

	return true
end

local function Start(_, seat)
	Stop()
	if seat == 1 and Prepare() then hook.Add("Think", TAG, Update) end
end

-- Other vehicles, these get it as normal movement

-- take any amount of steering and gas
local ANALOG_VEHICLES = {
	prop_vehicle_jeep = true,
	prop_vehicle_jeep_old = true,
	prop_vehicle_airboat = true
}

-- only know pressed keys. Their seat is parented to them.
local KEY_VEHICLES = {
	prop_vehicle_apc = true,
	prop_vehicle_crawler = true,
	prop_vehicle_crane_lua = true,
	hoverbike = true,
	fishing_boat = true,
	blades = true
}

local KEYS = {
	handbrake = IN_JUMP,
	shift_up = IN_SPEED, -- turbo
	shift_down = IN_WALK,
	toggle_engine = IN_RELOAD,
	horn = IN_ATTACK2,
	attack = IN_ATTACK
}

local MAX_MOVE = 400 -- full gas
local KEY_THRESHOLD = 0.4
local LOOK_SPEED = 150 -- degrees per second
local AHEAD = 90 -- yaw straight ahead, view angles in a vehicle are relative to it
local FOLLOW_MIN_SPEED = 100
local FOLLOW_MAX = 45 -- degrees from straight ahead, for drifting
local FOLLOW_FAST = 800 -- speed at which it turns the fastest
local FOLLOW_PITCH = 8 -- a bit from above in third person

local seat, seat_ready, seat_analog
local next_read, last_look, looked, drove = 0, 0, 0, 0
local move, side, keys, look_x, look_y = 0, 0, 0, 0, 0

local function ReadSeat()
	local value = ReadControls()
	move, side, keys = value[5] - value[6], value[2] - value[1], 0

	if not seat_analog then
		if move > KEY_THRESHOLD then keys = keys + IN_FORWARD end
		if move < -KEY_THRESHOLD then keys = keys + IN_BACK end
		if side > KEY_THRESHOLD then keys = keys + IN_MOVERIGHT end
		if side < -KEY_THRESHOLD then keys = keys + IN_MOVELEFT end
	end

	for _, button in ipairs(BUTTONS) do
		if button.land and KEYS[button[1]] and IsPressed(button) then keys = bit.bor(keys, KEYS[button[1]]) end
	end

	look_x, look_y = 0, 0
	if pad and look:GetFloat() > 0 then look_x, look_y = WithDeadzone(GetPadAxis(3)), WithDeadzone(GetPadAxis(4)) end
end

-- Turns the camera to where the vehicle goes, but not backwards. Like in GTA it swings behind and is faster at speed.
local function FollowDirection(cmd, passed)
	local parent = seat:GetParent()
	local velocity = (IsValid(parent) and parent or seat):GetVelocity()
	velocity.z = 0
	local speed = velocity:Length()
	if speed < FOLLOW_MIN_SPEED then return end
	local direction = math.AngleDifference(seat:WorldToLocalAngles(velocity:Angle()).y, AHEAD)
	if math.abs(direction) > 90 then return end
	local angles = cmd:GetViewAngles()
	local missing = math.AngleDifference(AHEAD + math.Clamp(direction, -FOLLOW_MAX, FOLLOW_MAX), angles.y)
	local amount = math.min(passed * math.Remap(math.min(speed, FOLLOW_FAST), FOLLOW_MIN_SPEED, FOLLOW_FAST, 1, 4), 1)
	angles.y = math.NormalizeAngle(angles.y + missing * amount)
	angles.p = Lerp(amount, angles.p, seat:GetThirdPersonMode() and FOLLOW_PITCH or 0)
	cmd:SetViewAngles(angles)
end

local function DriveSeat(cmd)
	local vehicle = LocalPlayer():GetVehicle()

	if vehicle ~= seat then
		seat, seat_ready, drove = vehicle, false, 0
		if not IsValid(vehicle) then return end
		local parent = vehicle:GetParent()
		seat_analog = ANALOG_VEHICLES[vehicle:GetClass()]
		seat_ready = (seat_analog or KEY_VEHICLES[vehicle:GetClass()] or IsValid(parent) and KEY_VEHICLES[parent:GetClass()]) and Prepare()
	end

	if not seat_ready then return end
	local time = RealTime()
	local passed = math.min(time - last_look, 0.1)
	last_look = time
	if gui.IsGameUIVisible() or not system.HasFocus() or IsValid(window) then return end

	if next_read <= time then
		next_read = time + RATE
		ReadSeat()
	end

	-- the keyboard works as long as the gamepad isn't touched
	if seat_analog then
		if move ~= 0 then cmd:SetForwardMove(move * MAX_MOVE) end
		if side ~= 0 then cmd:SetSideMove(side * MAX_MOVE) end
	end

	if keys ~= 0 then cmd:SetButtons(bit.bor(cmd:GetButtons(), keys)) end

	if move ~= 0 or side ~= 0 then drove = time end
	if cmd:GetMouseX() ~= 0 or cmd:GetMouseY() ~= 0 then looked = time end

	local looking = look_x ~= 0 or look_y ~= 0

	if seat_analog and face_forward:GetBool() and not seat:GetThirdPersonMode() then
		if looking then drove = time end
		-- the mouse was used last
		if not looking and (drove <= looked or looked + FOLLOW_AFTER > time) then return end
		local angles = cmd:GetViewAngles()
		local amount = GetSideLookAmount(passed)
		angles.y = math.NormalizeAngle(angles.y + math.AngleDifference(AHEAD - look_x * SIDE_LOOK, angles.y) * amount)
		angles.p = Lerp(amount, angles.p, look_y * UP_LOOK)
		cmd:SetViewAngles(angles)
	elseif looking then
		looked = time
		local angles = cmd:GetViewAngles()
		local speed = look:GetFloat() * LOOK_SPEED * passed
		angles.y = math.NormalizeAngle(angles.y - look_x * speed)
		angles.p = math.Clamp(angles.p + look_y * speed, -89, 89)
		cmd:SetViewAngles(angles)
	elseif follow:GetBool() and drove + 3 > time and looked + FOLLOW_AFTER < time then
		FollowDirection(cmd, passed)
	end
end

hook.Add("CreateMove", TAG, DriveSeat)

local function Restart()
	seat = nil -- looks for the devices again
	if not Glide or not IsValid(Glide.currentVehicle) then return end
	ReleaseAll()
	Start(Glide.currentVehicle, Glide.currentSeatIndex)
end

-- Setup

local MIN_MOVE = 1500 -- of 65535, less is only noise

local function SaveMaps()
	local saved = {}

	for id, map in pairs(maps) do
		saved[id] = table.Copy(map)
		saved[id].device = nil
	end

	file.Write(SETUP, util.TableToJSON(saved, true))
end

-- All axes of all devices
local function ReadAll()
	RefreshAll()
	local values = {}

	for device = 0, joystick.count() - 1 do
		for axis = 0, joystick.count(device, 1) - 1 do
			values[#values + 1] = {device = device, axis = axis, value = joystick.axis(device, axis)}
		end
	end

	return values
end

local function FindMoved(before, after)
	local best, most = nil, MIN_MOVE

	for i, entry in ipairs(after) do
		local moved = before[i] and math.abs(entry.value - before[i].value) or 0
		if moved > most then best, most = i, moved end
	end

	return best
end

-- One question after the other, next is pressed while the control is held there
local function AskRange(control, done)
	local steps = {{"rest", "Let go of it. A wheel or stick should be in the middle, a pedal not pressed."}}
	if control.first then steps[#steps + 1] = {"first", "Now hold it " .. control.first .. "."} end
	steps[#steps + 1] = {"second", "Now hold it " .. control.second .. "."}
	local step, found, rest, map = 1, nil, nil, {}
	local frame = vgui.Create("DFrame", window)
	frame:SetTitle(control.name)
	frame:SetSize(420, 130)
	frame:Center()
	frame:MakePopup()
	frame:DoModal()
	local text = vgui.Create("DLabel", frame)
	text:Dock(FILL)
	text:DockMargin(8, 0, 8, 0)
	text:SetWrap(true)
	text:SetText(steps[1][2])
	local button = vgui.Create("DButton", frame)
	button:Dock(BOTTOM)
	button:SetTall(26)
	button:SetText("Next")

	button.DoClick = function()
		local values, key = ReadAll(), steps[step][1]

		if key == "rest" then
			rest = values
		else
			-- which one it is shows with the first movement
			local index = found or FindMoved(rest, values)
			local value = index and values[index] and values[index].value

			if not value or math.abs(value - rest[index].value) < MIN_MOVE then
				return text:SetText("That didn't move. " .. steps[step][2])
			end

			if map.first and (value - rest[index].value) * (map.first - rest[index].value) > 0 then
				return text:SetText("That is the same direction as before. " .. steps[step][2])
			end

			found, map[key] = index, value
		end

		step = step + 1
		if steps[step] then return text:SetText(steps[step][2]) end
		local entry = rest[found]
		map.device, map.axis, map.rest = entry.device, entry.axis, entry.value
		map.guid, map.name, map.dead = joystick.guid(entry.device), joystick.name(entry.device), 0.03
		frame:Remove()
		done(map)
	end
end

local function AddRow(control)
	local row = vgui.Create("DPanel", window)
	row:Dock(TOP)
	row:DockMargin(0, 0, 0, 4)
	row:DockPadding(6, 4, 6, 4)
	row:SetTall(32)
	local name = vgui.Create("DLabel", row)
	name:Dock(LEFT)
	name:SetWide(100)
	name:SetDark(true)
	name:SetText(control.name)
	local clear = vgui.Create("DButton", row)
	clear:Dock(RIGHT)
	clear:SetWide(60)
	clear:SetText("Clear")
	clear:SetTooltip("Back to joyconfig or the Xbox layout")
	local set = vgui.Create("DButton", row)
	set:Dock(RIGHT)
	set:DockMargin(4, 0, 4, 0)
	set:SetWide(60)
	set:SetText("Set")
	local dead = vgui.Create("DNumberWang", row)
	dead:Dock(RIGHT)
	dead:SetWide(48)
	dead:SetMinMax(0, 90)
	dead:SetTooltip("Deadzone in percent")
	local bar = vgui.Create("Panel", row)
	bar:Dock(FILL)
	bar:DockMargin(4, 0, 8, 0)

	local function Update()
		local map = maps[control.id]
		clear:SetEnabled(map ~= nil)
		dead:SetEnabled(map ~= nil)
		dead:SetValue(map and math.Round(map.dead * 100) or 0)
	end

	dead.OnValueChanged = function(_, value)
		local map = maps[control.id]
		value = math.Clamp((tonumber(value) or 0) / 100, 0, 0.9)
		if not map or map.dead == value then return end
		map.dead = value
		SaveMaps()
	end

	set.DoClick = function()
		AskRange(control, function(map)
			maps[control.id] = map
			SaveMaps()
			Update()
		end)
	end

	clear.DoClick = function()
		maps[control.id] = nil
		SaveMaps()
		Update()
	end

	-- what arrives at the vehicle
	bar.Paint = function(_, w, h)
		surface.SetDrawColor(50, 50, 55)
		surface.DrawRect(0, 0, w, h)
		local map = GetMap(control.id)

		if not map then
			local text = maps[control.id] and maps[control.id].name .. " is not plugged in" or "Not set"

			return draw.SimpleText(text, "DermaDefault", w / 2, h / 2, Color(170, 170, 175), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
		end

		local value = GetMapped(map)
		surface.SetDrawColor(90, 170, 255)

		if control.negative then
			surface.DrawRect(w / 2 + math.min(value, 0) * w / 2, 0, math.abs(value) * w / 2, h)
			surface.SetDrawColor(200, 200, 205)
			surface.DrawRect(w / 2, 0, 1, h)
		else
			surface.DrawRect(0, 0, value * w, h)
		end

		draw.SimpleText(math.Round(value * 100) .. "%", "DermaDefault", w / 2, h / 2, color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	end

	Update()
end

local MODULE_URL = "https://github.com/AmyJeanes/Joystick-Module/tree/main/lua/bin"

local INSTALL = [[1. Open the download page and download all gmcl_joystick files there.
2. In Steam: right click Garry's Mod, Manage, Browse local files. Put the files into garrysmod/lua/bin. Make the folder bin if it isn't there.
3. Plug in your gamepad or wheel and restart Garry's Mod.
4. Join again and enter glide_gamepad_setup in the console, or go to Utilities, Glide Gamepad in the spawn menu.
5. An Xbox gamepad works right away. For anything else press Set for steering, accelerate and brake.

These files are programs and have full access to your PC, so only install them if you want to. They are not made by this server.]]

local NO_MODULE = "Your game doesn't have the joystick module yet, without it Glide can't see your gamepad or wheel.\n\n" .. INSTALL

local NOT_FOUND = [[1. Plug it in, turn it on and press Scan.
2. If it still isn't found, look at Garry's Mod, Properties, Controller in Steam. With Steam Input the game should get a gamepad, not a keyboard and mouse. Press Scan again after changing it.
3. If that doesn't help, restart Garry's Mod while it is plugged in.]]

local NO_DEVICE = "The joystick module works, but no gamepad or wheel was found.\n\n" .. NOT_FOUND

local OpenSetup

local function Scan()
	joystick.restart()
	OpenSetup()
end

local function ShowHelp(text, url)
	window = vgui.Create("DFrame")
	window:SetTitle("Glide Gamepad And Wheel")
	window:SetIcon("icon16/controller.png")
	window:SetSize(540, url and 330 or 230)
	window:Center()
	window:MakePopup()

	local button = vgui.Create("DButton", window)
	button:Dock(BOTTOM)
	button:SetTall(28)
	button:SetText(url and "Open The Download Page" or "Scan")
	button.DoClick = url and function() gui.OpenURL(url) end or Scan

	-- can be selected and copied
	local entry = vgui.Create("DTextEntry", window)
	entry:Dock(FILL)
	entry:DockMargin(0, 0, 0, 4)
	entry:SetMultiline(true)
	entry:SetEditable(false)
	entry:SetVerticalScrollbarEnabled(true)
	entry:SetText(text)
end

function OpenSetup()
	if IsValid(window) then window:Remove() end
	if not joystick or not joystick.count then return ShowHelp(NO_MODULE, MODULE_URL) end
	if joystick.count() == 0 then return ShowHelp(NO_DEVICE) end
	FindDevices()
	window = vgui.Create("DFrame")
	window:SetTitle("Glide Gamepad And Wheel")
	window:SetIcon("icon16/controller.png")
	window:SetSize(560, 74 + #CONTROLS * 36)
	window:Center()
	window:MakePopup()
	window.Think = function(self)
		DFrame.Think(self)
		RefreshAll()
	end
	window.OnRemove = function() timer.Simple(0, Restart) end
	local bottom = vgui.Create("Panel", window)
	bottom:Dock(BOTTOM)
	bottom:SetTall(24)
	local scan = vgui.Create("DButton", bottom)
	scan:Dock(RIGHT)
	scan:SetWide(60)
	scan:SetText("Scan")
	scan:SetTooltip("Looks for devices again, if one was plugged in just now")
	scan.DoClick = Scan
	local help = vgui.Create("DLabel", bottom)
	help:Dock(FILL)
	help:SetText("Set asks how far you want to move it, that becomes 100%. Buttons are in joyconfig.")

	for _, control in ipairs(CONTROLS) do
		AddRow(control)
	end
end

concommand.Add("glide_gamepad_setup", OpenSetup, nil, "Choose the wheel, pedals or sticks for Glide and how far they move")

hook.Add("PopulateToolMenu", TAG, function()
	spawnmenu.AddToolMenuOption("Utilities", "User", TAG, "Glide Gamepad", "", "", function(panel)
		panel:CheckBox("Drive With A Gamepad Or Wheel", "glide_gamepad")
		panel:Button("Set Up Wheel, Pedals And Sticks", "glide_gamepad_setup")
		panel:Button("Bind Buttons", "joyconfig")
		panel:NumSlider("Deadzone", "glide_gamepad_deadzone", 0, 0.9, 2)
		panel:ControlHelp("For the Xbox layout. The setup has its own ones.")
		panel:NumSlider("Left Stick Sensitivity", "glide_gamepad_sensitivity", 0.2, 3, 2)
		panel:ControlHelp("Lower is finer near the middle. All the way is always full steering.")
		panel:NumSlider("Wheel Turn Speed", "glide_gamepad_turn_speed", 0.2, 3, 2)
		panel:ControlHelp("How fast the wheels follow the stick, for Glide cars and bikes.")
		panel:NumSlider("Camera Speed", "glide_gamepad_look", 0, 10, 1)
		panel:CheckBox("Face Forward In First Person", "glide_gamepad_face_forward")
		panel:ControlHelp("The right stick looks to the sides while you hold it. The mouse still looks around freely.")
		panel:CheckBox("Camera Follows Where You Drive", "glide_gamepad_follow")
		panel:ControlHelp("Outside of Glide, which has its own camera settings.")
		panel:CheckBox("Stick Forward Is Nose Up", "glide_gamepad_invert_pitch")
		panel:CheckBox("Vibration", "glide_gamepad_vibration")
		panel:NumSlider("Vibration Strength", "glide_gamepad_vibration_strength", 0, 2, 2)
		panel:ControlHelp("For Xbox pads, and others which Steam turns into one. Only in Glide vehicles.")
		panel:Button("Test Vibration", "glide_gamepad_vibration_test")

		panel:Help("How To Set It Up"):SetFont("DermaDefaultBold")
		panel:Help(joystick and joystick.count and "You already have the joystick module, so you can skip this part." or "This needs the joystick module, which your game doesn't have yet.")
		panel:Help(INSTALL)
		panel:Button("Open The Download Page").DoClick = function() gui.OpenURL(MODULE_URL) end
		panel:Help("If Your Gamepad Or Wheel Isn't Found"):SetFont("DermaDefaultBold")
		panel:Help("Scan is in the setup window.\n\n" .. NOT_FOUND)
	end)
end)

hook.Add("Glide_OnLocalEnterVehicle", TAG, Start)
hook.Add("Glide_OnLocalExitVehicle", TAG, Stop)

cvars.AddChangeCallback("glide_gamepad", function()
	timer.Simple(0, Restart)
end, TAG)
