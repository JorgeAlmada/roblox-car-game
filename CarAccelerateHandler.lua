-- This is a car acceleration script, gets added on every car that gets spawned to handle acceleration

-- Initialization of the needed services, remotes and parts
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

-- Remote event for client-server communication regarding user input (accelerate/brake)
local accelRemote = ReplicatedStorage:WaitForChild("CarAccelerate")

local car = script.Parent
local seat = car:FindFirstChildWhichIsA("VehicleSeat")
local body = car:FindFirstChild("Body") or car.PrimaryPart -- Main part of the car used for physics manipulation

-- Logic just for checking and not breaking the script
if not body then
	warn("CarMovementHandler: Body not found in " .. car.Name)
	return
end

body.Anchored = false
body.RootPriority = 127 -- Ensures this part is the primary root for physics

if not body.CustomPhysicalProperties then
	-- Custom physics properties applied for better 'car' feel (density, friction, elasticity)
	body.CustomPhysicalProperties = PhysicalProperties.new(
		0.7,
		0.1,
		0.3,
		1,
		1
	)
end

-- Setup to find all wheel motors (Motor6D objects) for visual wheel rotation
local wheelsFolder = car:FindFirstChild("Wheels")
local wheelMotors = {}

if wheelsFolder then
	for _, wheel in ipairs(wheelsFolder:GetChildren()) do
		if wheel:IsA("BasePart") then
			for _, child in ipairs(body:GetChildren()) do
				if child:IsA("Motor6D") and child.Part1 == wheel then
					table.insert(wheelMotors, child)
					print("Found motor for wheel:", wheel.Name)
					break
				end
			end
		end
	end
	print("Total wheel motors found:", #wheelMotors)
end

-- BodyVelocity is used to control the car's movement speed and direction
local bodyVelocity = Instance.new("BodyVelocity")
bodyVelocity.Name = "KartVelocity"
bodyVelocity.MaxForce = Vector3.new(50000, 0, 50000) -- High max force on X and Z for horizontal movement
bodyVelocity.P = 10000
bodyVelocity.Velocity = Vector3.new(0, 0, 0)
bodyVelocity.Parent = body

local wasOnSlope = false

-- NEW (Variables for slope and gravity handling)
local gravityDisabled = false -- Flag to check if custom gravity is active
local slopeExitTimer = 0

-- BodyGyro is used to keep the car upright and prevent rolling/unwanted rotation
local bodyGyro = Instance.new("BodyGyro")
bodyGyro.Name = "StabilizeGyro"
bodyGyro.MaxTorque = Vector3.new(40000, 0, 40000) -- Stabilizing torque on X and Z
bodyGyro.P = 30000
bodyGyro.D = 2000
bodyGyro.Parent = body

local lastVelocity = Vector3.new(0, 0, 0)

-- TUNING CONSTANTS - Adjust these to change car performance
local MAX_SPEED = 50
local ACCELERATION = 30
local REVERSE_SPEED = -25
local BRAKE_POWER = 60

local currentSpeed = 0
local targetSpeed = 0
local isAccelerating = false
local isReversing = false
local isBraking = false

-- Handle client input received via the remote event
accelRemote.OnServerEvent:Connect(function(player, action)
	-- Safety check: ensure the vehicle seat is occupied
	if not seat or not seat.Occupant then
		targetSpeed = 0
		return
	end

	-- Security check: make sure the player sending the event is the one occupying the seat
	local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	if seat.Occupant ~= humanoid then
		targetSpeed = 0
		return
	end

	-- Set movement flags and target speed based on the action
	if action == "forward" then
		isAccelerating = true
		isReversing = false
		isBraking = false
		targetSpeed = MAX_SPEED
	elseif action == "reverse" then
		isAccelerating = false
		isReversing = true
		isBraking = false
		targetSpeed = REVERSE_SPEED
	elseif action == "brake" then
		isAccelerating = false
		isReversing = false
		isBraking = true
		targetSpeed = 0
	elseif action == "stop" then
		isAccelerating = false
		isReversing = false
		isBraking = false
		targetSpeed = 0
	end
end)

-- Main physics loop, runs every frame
local connection
connection = RunService.Heartbeat:Connect(function(dt)
	-- Cleanup check: disconnect if the car or body is destroyed
	if not body or not body.Parent then
		connection:Disconnect()
		return
	end

	-- Stop movement if the seat becomes empty
	if not seat or not seat.Occupant then
		currentSpeed = 0
		targetSpeed = 0
		bodyVelocity.Velocity = Vector3.new(0, 0, 0)
		return
	end

	-- Determine how fast to accelerate/decelerate
	local acceleration = isBraking and BRAKE_POWER or ACCELERATION
	local speedDiff = targetSpeed - currentSpeed

	-- Apply speed change smoothly (basic interpolation)
	if math.abs(speedDiff) < 0.5 then
		currentSpeed = targetSpeed
	else
		if currentSpeed < targetSpeed then
			currentSpeed = currentSpeed + acceleration * dt
		elseif currentSpeed > targetSpeed then
			currentSpeed = currentSpeed - acceleration * dt
		end
	end

	-- Determine the car's forward direction
	local forward = body.CFrame.RightVector

	-- Setup for slope detection raycasting
	local raycastParams = RaycastParams.new()
	raycastParams.FilterDescendantsInstances = {car}
	raycastParams.FilterType = Enum.RaycastFilterType.Exclude

	local onSlope = false

	-- Raycasting logic to detect slopes ahead of the car
	local speedFactor = math.abs(currentSpeed) / 10
	local baseDistance = 3
	local maxLookahead = baseDistance + (speedFactor * 2) -- Further lookahead at higher speeds

	local checkDistances = {2.5, maxLookahead * 0.5, maxLookahead}
	for _, distance in ipairs(checkDistances) do
		local forwardOffset = body.CFrame.RightVector * distance
		local rayOrigin = body.Position + forwardOffset + Vector3.new(0, 3, 0)
		local rayDirection = Vector3.new(0, -20, 0)

		local ray = workspace:Raycast(rayOrigin, rayDirection, raycastParams)
		if ray then
			local groundNormal = ray.Normal
			local worldUp = Vector3.new(0, 1, 0)
			local normalDot = groundNormal:Dot(worldUp)
			-- If the dot product is less than 0.98, the ground normal is tilted significantly (it's a slope)
			if normalDot < 0.98 then
				onSlope = true
				break
			end
		end
	end

	-- Additional raycast directly below the car to catch slopes/ramps right underneath
	if not onSlope then
		local belowRay = workspace:Raycast(body.Position, Vector3.new(0, -5, 0), raycastParams)
		if belowRay then
			local normalDot = belowRay.Normal:Dot(Vector3.new(0, 1, 0))
			if normalDot < 0.98 then
				onSlope = true
			end
		end
	end

	-- We entered a slope
	if onSlope and not wasOnSlope then
		print("ENTERED SLOPE - gravity OFF")
		workspace.Gravity = 65 -- Reduce gravity on slopes for better traction/feel
		gravityDisabled = true
		slopeExitTimer = 0
	end

	-- We left a slope
	if not onSlope and wasOnSlope then
		print("LEFT SLOPE - starting timer")
		slopeExitTimer = 0
	end

	-- Handle gravity restore after leaving a slope
	if not onSlope and gravityDisabled then
		slopeExitTimer = slopeExitTimer + dt
		-- Wait a short time before restoring full gravity
		if slopeExitTimer >= 0.5 then
			print("Gravity restored")
			workspace.Gravity = 196.2
			gravityDisabled = false
			slopeExitTimer = 0
		end
	end

	-- Apply the calculated speed to the BodyVelocity
	local velocity = forward * currentSpeed
	velocity = Vector3.new(velocity.X, 0, velocity.Z)
	bodyVelocity.Velocity = velocity

	-- Adjust BodyGyro behavior based on slope presence
	if onSlope then
		bodyGyro.MaxTorque = Vector3.new(0, 0, 0)
	else
		bodyGyro.MaxTorque = Vector3.new(40000, 0, 40000)
		local currentRotation = body.CFrame
		local _, yRot, _ = currentRotation:ToEulerAnglesYXZ()
		bodyGyro.CFrame = CFrame.new(currentRotation.Position) * CFrame.Angles(0, yRot, 0)
	end

	wasOnSlope = onSlope -- Store for next frame

	-- Visual wheel rotation based on speed
	if #wheelMotors > 0 and math.abs(currentSpeed) > 0.1 then
		local wheelRadius = 1 -- Assumed wheel radius
		local rotationSpeed = (currentSpeed / wheelRadius) * dt

		for _, motor in ipairs(wheelMotors) do
			-- Rotate the Motor6D Part1 (the wheel)
			motor.C1 = motor.C1 * CFrame.Angles(rotationSpeed, 0, 0)
		end
	end
end)

-- Handle sudden seat evacuation
if seat then
	seat:GetPropertyChangedSignal("Occupant"):Connect(function()
		if not seat.Occupant then
			currentSpeed = 0
			targetSpeed = 0
		end
	end)
end

-- Proper cleanup when the car is destroyed
car.Destroying:Connect(function()
	if connection then
		connection:Disconnect()
	end
end)