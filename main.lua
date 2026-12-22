--!nocheck
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local localPlayer = Players.LocalPlayer

assert(game.GameId == 10778606050, "Este script foi feito para Empoeirados.")

local previous = _G.__BarbaraCombatRuntime
if previous and previous.cleanup then
    previous.cleanup()
end

local active = true
local cleanups = {}
local runtime = {gameRef = game, version = 4}
function runtime.alive()
    return active
end
function runtime.onCleanup(callback)
    table.insert(cleanups, callback)
end
function runtime.connect(signal, callback)
    local connection = signal:Connect(callback)
    runtime.onCleanup(function()
        connection:Disconnect()
    end)
    return connection
end
function runtime.override(target, key, replacement)
    local original = target[key]
    target[key] = replacement
    runtime.onCleanup(function()
        if runtime.gameRef == game and target[key] == replacement then
            target[key] = original
        end
    end)
end
function runtime.cleanup()
    if not active then
        return
    end
    active = false
    for index = #cleanups, 1, -1 do
        local ok, err = pcall(cleanups[index])
        if not ok then
            warn("Barbara cleanup: " .. tostring(err))
        end
    end
    if _G.__BarbaraCombatRuntime == runtime then
        _G.__BarbaraCombatRuntime = nil
    end
end
_G.__BarbaraCombatRuntime = runtime

local controllers = localPlayer:WaitForChild("PlayerScripts"):WaitForChild("Controllers")
local State = require(controllers:WaitForChild("State"))
local Camera = require(controllers:WaitForChild("Camera"))
local Ballistics = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Ballistics"))
local WeaponRegistry = require(ReplicatedStorage:WaitForChild("Weapons"):WaitForChild("Registry"))
local Items = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Items"))

local settings = {
    silentAim = true,
    noSpread = true,
    noRecoil = true,
    fovRadius = 300,
    showFov = true,
    snapline = false,
    teamCheck = true,
    protectFriends = true,
    targets = {Criminal = true, Policia = true, Civil = true},
    hitParts = {Cabeca = true, Peito = false},
    wallCheck = true,
    maxDistance = 1500,
    hitChance = 100,
    prediction = true,
}

local friendStatus = {}
local function refreshFriend(player)
    if player == localPlayer then
        return
    end
    local ok, isFriend = pcall(localPlayer.IsFriendsWith, localPlayer, player.UserId)
    friendStatus[player] = if ok then isFriend else true
end

runtime.connect(Players.PlayerAdded, function(player)
    friendStatus[player] = nil
end)
runtime.connect(Players.PlayerRemoving, function(player)
    friendStatus[player] = nil
end)

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

local function playerRole(player, character)
    if character:GetAttribute("Criminal") == true then
        return "Criminal"
    end
    if player:GetAttribute("Cop") == true then
        return "Policia"
    end
    return "Civil"
end

local function targetPoint(part, origin, localOffset)
    local point = part.CFrame:PointToWorldSpace(localOffset)
    local weapon = State.Weapon
    local spec = weapon and weapon.Spec
    if settings.prediction and spec and spec.Mode ~= "Hitscan" and type(spec.Velocity) == "number" and spec.Velocity > 0 then
        local flightTime = (point - origin).Magnitude / spec.Velocity
        point += part.AssemblyLinearVelocity * flightTime
        local gravity = if type(spec.Gravity) == "number" then spec.Gravity else workspace.Gravity
        point += Vector3.new(0, 0.5 * gravity * flightTime * flightTime, 0)
    end
    return point
end

local function firstSolidHit(origin, point, filters)
    local activeFilters = table.clone(filters)
    for _ = 1, 5 do
        rayParams.FilterDescendantsInstances = activeFilters
        local hit = workspace:Raycast(origin, point - origin, rayParams)
        if not hit then
            return nil
        end
        local instance = hit.Instance
        if instance:FindFirstAncestorOfClass("Accessory") or (instance:IsA("BasePart") and instance.Transparency >= 0.95 and not instance.CanCollide) then
            table.insert(activeFilters, instance)
        else
            return hit
        end
    end
    return nil
end

local function aimPointForPart(part, character, origin, filters)
    local offsets = if part.Name == "Head" then {
        Vector3.new(0, part.Size.Y * 0.28, 0),
        Vector3.zero,
        Vector3.new(part.Size.X * 0.25, part.Size.Y * 0.18, 0),
        Vector3.new(-part.Size.X * 0.25, part.Size.Y * 0.18, 0),
    } else {Vector3.zero}
    local bodyFallback = nil
    for _, offset in offsets do
        local point = targetPoint(part, origin, offset)
        if not settings.wallCheck then
            return point
        end
        local hit = firstSolidHit(origin, point, filters)
        if hit and hit.Instance == part then
            return point
        end
        if hit and hit.Instance:IsDescendantOf(character) and not bodyFallback then
            bodyFallback = point
        end
    end
    return bodyFallback
end

local function pickTarget(origin)
    local camera = workspace.CurrentCamera
    if not camera then
        return nil
    end
    local center = camera.ViewportSize * 0.5
    local bestTarget = nil
    local bestScreenDistance = settings.fovRadius
    local bestDistance = math.huge
    local weapon = State.Weapon
    local weaponRange = if weapon and type(weapon.Range) == "number" and weapon.Range > 0 then weapon.Range else math.huge
    local range = if settings.maxDistance == 0 then weaponRange else math.min(settings.maxDistance, weaponRange)
    local ownCharacter = localPlayer.Character
    local filters = {}
    if ownCharacter then table.insert(filters, ownCharacter) end
    table.insert(filters, camera)
    local clientFx = workspace:FindFirstChild("ClientFx")
    if clientFx then table.insert(filters, clientFx) end
    local ownRole = ownCharacter and playerRole(localPlayer, ownCharacter)

    for _, player in Players:GetPlayers() do
        if player ~= localPlayer then
            if settings.protectFriends and friendStatus[player] == nil then
                refreshFriend(player)
            end
        end
        if player ~= localPlayer and (not settings.protectFriends or friendStatus[player] == false) then
            local character = player.Character
            local humanoid = character and character:FindFirstChildOfClass("Humanoid")
            local role = character and playerRole(player, character)
            if humanoid and humanoid.Health > 0 and settings.targets[role] and (not settings.teamCheck or role ~= ownRole) then
                local parts = {}
                local head = character:FindFirstChild("Head")
                local chest = character:FindFirstChild("UpperTorso") or character:FindFirstChild("Torso")
                if settings.hitParts.Cabeca and head then table.insert(parts, head) end
                if settings.hitParts.Peito and chest then table.insert(parts, chest) end
                for _, part in parts do
                    if part and part:IsA("BasePart") then
                        local projected, onScreen = camera:WorldToViewportPoint(part.Position)
                        local screenDistance = (Vector2.new(projected.X, projected.Y) - center).Magnitude
                        if onScreen and projected.Z > 0 and screenDistance <= bestScreenDistance then
                            local distance = (part.Position - origin).Magnitude
                            if distance > 0.05 and distance <= range and (screenDistance < bestScreenDistance or distance < bestDistance) then
                                local point = aimPointForPart(part, character, origin, filters)
                                if point then
                                    bestTarget = {player = player, part = part, point = point, screen = Vector2.new(projected.X, projected.Y), distance = distance}
                                    bestScreenDistance = screenDistance
                                    bestDistance = distance
                                    break
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return bestTarget
end
runtime.settings = settings
runtime.pickTarget = pickTarget
runtime.friendStatus = friendStatus

local originalSpreadDirection = Ballistics.spreadDirection
local shotRandom = Random.new()
runtime.shots = {seen = 0, aimed = 0, lastTarget = "", lastPart = ""}
runtime.override(Ballistics, "spreadDirection", function(direction, spread, seed)
    runtime.shots.seen += 1
    if settings.silentAim and settings.hitChance > 0 and shotRandom:NextInteger(1, 100) <= settings.hitChance then
        local origin = State.ShotOrigin or State.Muzzle
        if typeof(origin) == "Vector3" then
            local target = pickTarget(origin)
            if target then
                runtime.shots.aimed += 1
                runtime.shots.lastTarget = target.player.Name
                runtime.shots.lastPart = target.part.Name
                return (target.point - origin).Unit
            end
        end
    end
    if settings.noSpread then
        return direction
    end
    return originalSpreadDirection(direction, spread, seed)
end)

local originalRecoilKick = Ballistics.recoilKick
runtime.override(Ballistics, "recoilKick", function(...)
    if settings.noRecoil then
        return Vector2.zero
    end
    return originalRecoilKick(...)
end)

local originalAddRecoil = Camera.addRecoil
runtime.override(Camera, "addRecoil", function(...)
    if not settings.noRecoil then
        return originalAddRecoil(...)
    end
    return nil
end)

local originalCameraKick = Camera.kick
runtime.override(Camera, "kick", function(...)
    if not settings.noRecoil then
        return originalCameraKick(...)
    end
    return nil
end)

local fluentSource = game:HttpGet("https://github.com/dawid-scripts/Fluent/releases/latest/download/main.lua")
local fluentChunk, compileError = loadstring(fluentSource)
assert(fluentChunk, compileError)
local Fluent = fluentChunk()
local Window = Fluent:CreateWindow({
    Title = "Barbara | Empoeirados",
    SubTitle = "Silent Aim",
    TabWidth = 160,
    Size = UDim2.fromOffset(580, 460),
    Acrylic = true,
    Theme = "Dark",
    MinimizeKey = Enum.KeyCode.LeftControl,
})

local fovCircle = Drawing.new("Circle")
local snapline = Drawing.new("Line")
snapline.Color = Color3.fromRGB(80, 190, 255)
snapline.Thickness = 1.5
snapline.Transparency = 1
snapline.Visible = false
fovCircle.Radius = settings.fovRadius
fovCircle.Color = Color3.fromRGB(80, 190, 255)
fovCircle.Thickness = 2
fovCircle.Filled = false
fovCircle.Transparency = 1
fovCircle.Visible = false
runtime.onCleanup(function()
    fovCircle:Remove()
    snapline:Remove()
    Fluent:Destroy()
end)
runtime.connect(RunService.RenderStepped, function()
    local camera = workspace.CurrentCamera
    if camera then
        fovCircle.Position = camera.ViewportSize * 0.5
        fovCircle.Radius = settings.fovRadius
        fovCircle.Visible = settings.silentAim and settings.showFov
        local origin = State.ShotOrigin or State.Muzzle or camera.CFrame.Position
        local target = if settings.silentAim and settings.snapline and typeof(origin) == "Vector3" then pickTarget(origin) else nil
        snapline.Visible = target ~= nil
        if target then
            snapline.From = camera.ViewportSize * 0.5
            snapline.To = target.screen
        end
    else
        fovCircle.Visible = false
        snapline.Visible = false
    end
end)

local SilentTab = Window:AddTab({Title = "Silent Aim", Icon = "crosshair"})
local EspTab = Window:AddTab({Title = "ESP", Icon = "scan-eye"})
local WeaponsTab = Window:AddTab({Title = "Armas", Icon = "settings"})
local ConfigTab = Window:AddTab({Title = "Configurações", Icon = "save"})

local esp = {
    enabled = true,
    boxes = true,
    names = true,
    distance = true,
    health = true,
    role = false,
    weapon = true,
    skeleton = false,
    visibility = true,
    headdot = true,
    tracers = false,
    team = true,
    teamColor = true,
    loadout = false,
    bagValue = false,
    arrows = true,
    arrowRadius = 240,
    arrowSize = 12,
    maxDistance = 800,
}
runtime.esp = esp

local WHITE = Color3.fromRGB(245, 245, 245)
local BLUE = Color3.fromRGB(65, 150, 255)
local RED = Color3.fromRGB(255, 70, 70)
local skeletonPairs = {
    {"Head", "UpperTorso"},
    {"UpperTorso", "LowerTorso"},
    {"UpperTorso", "LeftUpperArm"},
    {"LeftUpperArm", "LeftLowerArm"},
    {"LeftLowerArm", "LeftHand"},
    {"UpperTorso", "RightUpperArm"},
    {"RightUpperArm", "RightLowerArm"},
    {"RightLowerArm", "RightHand"},
    {"LowerTorso", "LeftUpperLeg"},
    {"LeftUpperLeg", "LeftLowerLeg"},
    {"LeftLowerLeg", "LeftFoot"},
    {"LowerTorso", "RightUpperLeg"},
    {"RightUpperLeg", "RightLowerLeg"},
    {"RightLowerLeg", "RightFoot"},
}
local espDrawings = {}
local espRayParams = RaycastParams.new()
espRayParams.FilterType = Enum.RaycastFilterType.Exclude
espRayParams.IgnoreWater = true

local function newDrawing(state, kind)
    local drawing = Drawing.new(kind)
    drawing.Visible = false
    drawing.Transparency = 1
    table.insert(state.all, drawing)
    return drawing
end

local function newEspState()
    local state = {all = {}, bones = {}}
    state.box = newDrawing(state, "Square")
    state.box.Filled = false
    state.box.Thickness = 1.5
    state.top = newDrawing(state, "Text")
    state.name = newDrawing(state, "Text")
    state.info = newDrawing(state, "Text")
    state.weapon = newDrawing(state, "Text")
    state.extra = newDrawing(state, "Text")
    state.status = newDrawing(state, "Text")
    for _, label in {state.top, state.name, state.info, state.weapon, state.extra, state.status} do
        label.Size = 13
        label.Center = true
        label.Outline = true
    end
    state.healthBack = newDrawing(state, "Square")
    state.healthBack.Filled = true
    state.healthFill = newDrawing(state, "Square")
    state.healthFill.Filled = true
    state.dot = newDrawing(state, "Circle")
    state.dot.Radius = 3
    state.dot.Filled = true
    state.tracer = newDrawing(state, "Line")
    state.tracer.Thickness = 1
    state.arrow = newDrawing(state, "Triangle")
    state.arrow.Filled = true
    for index = 1, #skeletonPairs do
        local bone = newDrawing(state, "Line")
        bone.Thickness = 1.5
        state.bones[index] = bone
    end
    return state
end

local function hideEspState(state)
    for _, drawing in state.all do
        drawing.Visible = false
    end
end

local function removeEspState(player)
    local state = espDrawings[player]
    if not state then
        return
    end
    espDrawings[player] = nil
    for _, drawing in state.all do
        drawing:Remove()
    end
end

runtime.connect(Players.PlayerRemoving, removeEspState)
runtime.onCleanup(function()
    for player in espDrawings do
        removeEspState(player)
    end
end)

local function teamInfo(player, character)
    if character:GetAttribute("Criminal") == true then
        return "Criminal", RED
    end
    if player:GetAttribute("Cop") == true then
        return "Policia", BLUE
    end
    return "Civil", WHITE
end

local function equippedWeapon(character)
    local weaponId = character:GetAttribute("Weapon")
    if type(weaponId) ~= "string" or weaponId == "" then
        return "Desarmado"
    end
    local definition = WeaponRegistry.ById[weaponId]
    return definition and definition.DisplayName or weaponId
end

local function visibleLoadoutValue(character)
    local total = 0
    local stowedIds = {}
    for slot = 1, 2 do
        local model = character:FindFirstChild("StowedWeapon" .. slot)
        local source = model and model:GetAttribute("Source")
        local weaponId = if type(source) == "string" then source:match("^[%w_%-]+") else nil
        if weaponId then
            local sale = Items.sale("Gun:" .. weaponId)
            if type(sale) == "number" then
                total += sale
                stowedIds[weaponId] = true
            end
        end
    end
    local equipped = character:GetAttribute("Weapon")
    if type(equipped) == "string" and equipped ~= "" and not stowedIds[equipped] then
        local sale = Items.sale("Gun:" .. equipped)
        if type(sale) == "number" then
            total += sale
        end
    end
    return if total > 0 then ">= $" .. tostring(math.floor(total)) .. " (armas)" else "?"
end

local function bagValue(player, character)
    local value = player:GetAttribute("DirtyCash") or character:GetAttribute("DirtyCash")
    return if type(value) == "number" then "$" .. tostring(math.floor(value)) else "?"
end

local function setEspText(label, value, position, color)
    if value == "" then
        return
    end
    label.Text = value
    label.Position = position
    label.Color = color
    label.Visible = true
end

local function drawOffscreenArrow(state, viewport, projected, color)
    if not esp.arrows then
        return
    end
    local center = viewport * 0.5
    local direction = Vector2.new(projected.X, projected.Y) - center
    if projected.Z <= 0 then
        direction = -direction
    end
    if direction.Magnitude < 1 then
        direction = Vector2.new(0, -1)
    end
    direction = direction.Unit
    local radius = math.min(esp.arrowRadius, math.min(viewport.X, viewport.Y) * 0.5 - 24)
    local base = center + direction * radius
    local side = Vector2.new(-direction.Y, direction.X)
    local size = esp.arrowSize
    state.arrow.PointA = base + direction * size
    state.arrow.PointB = base - direction * size * 0.65 + side * size * 0.7
    state.arrow.PointC = base - direction * size * 0.65 - side * size * 0.7
    state.arrow.Color = color
    state.arrow.Visible = true
end

local function drawEspPlayer(player, camera, localRoot)
    local character = player.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    local head = character and character:FindFirstChild("Head")
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    local state = espDrawings[player]
    if state then
        hideEspState(state)
    end
    if not root or not head or not humanoid or humanoid.Health <= 0 then
        return
    end
    local distance = (root.Position - localRoot.Position).Magnitude
    if distance > esp.maxDistance then
        return
    end
    if not state then
        state = newEspState()
        espDrawings[player] = state
    end

    local viewport = camera.ViewportSize
    local rootPoint, rootOnScreen = camera:WorldToViewportPoint(root.Position)
    local headPoint, headOnScreen = camera:WorldToViewportPoint(head.Position)
    local teamName, teamColor = teamInfo(player, character)
    local baseColor = if esp.teamColor then teamColor else WHITE
    local boxColor = if teamName == "Policia" then BLUE else WHITE
    local isOnScreen = rootOnScreen and headOnScreen and rootPoint.Z > 0 and headPoint.Z > 0
    local visible = false
    if isOnScreen then
        espRayParams.FilterDescendantsInstances = {localPlayer.Character}
        local hit = workspace:Raycast(camera.CFrame.Position, head.Position - camera.CFrame.Position, espRayParams)
        visible = not hit or hit.Instance:IsDescendantOf(character)
    end
    local visibilityColor = if esp.visibility and not visible then RED else baseColor
    if not isOnScreen then
        drawOffscreenArrow(state, viewport, rootPoint, visibilityColor)
        return
    end

    local topPoint = camera:WorldToViewportPoint(head.Position + Vector3.new(0, head.Size.Y * 0.5 + 0.25, 0))
    local leftFoot = character:FindFirstChild("LeftFoot") or character:FindFirstChild("Left Leg")
    local rightFoot = character:FindFirstChild("RightFoot") or character:FindFirstChild("Right Leg")
    local bottomY = root.Position.Y - 2.8
    if leftFoot and rightFoot then
        bottomY = math.min(leftFoot.Position.Y, rightFoot.Position.Y) - 0.25
    end
    local bottomPoint = camera:WorldToViewportPoint(Vector3.new(root.Position.X, bottomY, root.Position.Z))
    local height = math.max(16, bottomPoint.Y - topPoint.Y)
    local width = height * 0.48
    local centerX = rootPoint.X
    local left = centerX - width * 0.5
    local top = topPoint.Y
    local bottom = top + height

    if esp.boxes then
        state.box.Position = Vector2.new(left, top)
        state.box.Size = Vector2.new(width, height)
        state.box.Color = boxColor
        state.box.Visible = true
    end
    local lineY = top - 17
    if esp.names then
        setEspText(state.name, player.DisplayName, Vector2.new(centerX, lineY), WHITE)
        lineY -= 15
    end
    if esp.team then
        setEspText(state.top, "[" .. teamName .. "]", Vector2.new(centerX, lineY), teamColor)
    end

    local info = {}
    if esp.distance then table.insert(info, tostring(math.floor(distance + 0.5)) .. " studs") end
    if esp.health then table.insert(info, tostring(math.ceil(humanoid.Health)) .. " HP") end
    if esp.role then table.insert(info, teamName) end
    setEspText(state.info, table.concat(info, " | "), Vector2.new(centerX, bottom + 2), WHITE)
    if esp.weapon then
        setEspText(state.weapon, equippedWeapon(character), Vector2.new(centerX, bottom + 17), WHITE)
    end
    local extra = {}
    if esp.loadout then table.insert(extra, "Loadout: " .. visibleLoadoutValue(character)) end
    if esp.bagValue then table.insert(extra, "Dinheiro sujo: " .. bagValue(player, character)) end
    setEspText(state.extra, table.concat(extra, " | "), Vector2.new(centerX, bottom + 32), WHITE)
    if esp.visibility then
        setEspText(state.status, if visible then "Visible" else "Not Visible", Vector2.new(centerX, bottom + 47), if visible then WHITE else RED)
    end

    if esp.health then
        local ratio = math.clamp(humanoid.Health / math.max(humanoid.MaxHealth, 1), 0, 1)
        state.healthBack.Position = Vector2.new(left - 7, top)
        state.healthBack.Size = Vector2.new(3, height)
        state.healthBack.Color = Color3.fromRGB(30, 30, 30)
        state.healthBack.Visible = true
        state.healthFill.Position = Vector2.new(left - 7, bottom - height * ratio)
        state.healthFill.Size = Vector2.new(3, height * ratio)
        state.healthFill.Color = Color3.fromRGB(70 + 185 * (1 - ratio), 220 * ratio, 75)
        state.healthFill.Visible = true
    end
    if esp.headdot then
        state.dot.Position = Vector2.new(headPoint.X, headPoint.Y)
        state.dot.Color = visibilityColor
        state.dot.Visible = true
    end
    if esp.tracers then
        state.tracer.From = Vector2.new(viewport.X * 0.5, viewport.Y - 4)
        state.tracer.To = Vector2.new(rootPoint.X, rootPoint.Y)
        state.tracer.Color = visibilityColor
        state.tracer.Visible = true
    end
    if esp.skeleton then
        for index, pair in skeletonPairs do
            local first = character:FindFirstChild(pair[1])
            local second = character:FindFirstChild(pair[2])
            if first and second then
                local a = camera:WorldToViewportPoint(first.Position)
                local b = camera:WorldToViewportPoint(second.Position)
                if a.Z > 0 and b.Z > 0 then
                    local bone = state.bones[index]
                    bone.From = Vector2.new(a.X, a.Y)
                    bone.To = Vector2.new(b.X, b.Y)
                    bone.Color = visibilityColor
                    bone.Visible = true
                end
            end
        end
    end
end

local espElapsed = 0
runtime.connect(RunService.RenderStepped, function(deltaTime)
    espElapsed += deltaTime
    if espElapsed < 0.05 then
        return
    end
    espElapsed = 0
    local camera = workspace.CurrentCamera
    local localCharacter = localPlayer.Character
    local localRoot = localCharacter and localCharacter:FindFirstChild("HumanoidRootPart")
    if not esp.enabled or not camera or not localRoot then
        for _, state in espDrawings do
            hideEspState(state)
        end
        return
    end
    for _, player in Players:GetPlayers() do
        if player ~= localPlayer then
            drawEspPlayer(player, camera, localRoot)
        end
    end
end)

SilentTab:AddToggle("BarbaraSilentAim", {
    Title = "Silent aim",
    Default = true,
    Callback = function(value) settings.silentAim = value end,
})
SilentTab:AddToggle("BarbaraShowFov", {
    Title = "Show silent FOV",
    Default = true,
    Callback = function(value) settings.showFov = value end,
})
SilentTab:AddToggle("BarbaraSnapline", {
    Title = "Target snapline",
    Default = false,
    Callback = function(value) settings.snapline = value end,
})
SilentTab:AddToggle("BarbaraTeamCheck", {
    Title = "Team check",
    Default = true,
    Callback = function(value) settings.teamCheck = value end,
})
SilentTab:AddToggle("BarbaraProtectFriends", {
    Title = "Protect friends",
    Default = true,
    Callback = function(value) settings.protectFriends = value end,
})
local targetDropdown = SilentTab:AddDropdown("BarbaraSilentTarget", {
    Title = "Silent target",
    Description = "Selecione um ou mais grupos.",
    Values = {"Criminal", "Policia", "Civil"},
    Multi = true,
    Default = {"Criminal", "Policia", "Civil"},
})
targetDropdown:OnChanged(function(value)
    settings.targets = value
end)
local hitPartDropdown = SilentTab:AddDropdown("BarbaraSilentHitPart", {
    Title = "Silent hit part",
    Description = "Cabeca tem prioridade quando ambas estao marcadas.",
    Values = {"Cabeca", "Peito"},
    Multi = true,
    Default = {"Cabeca"},
})
hitPartDropdown:OnChanged(function(value)
    settings.hitParts = value
end)
SilentTab:AddToggle("BarbaraWallCheck", {
    Title = "Silent wall check",
    Default = true,
    Callback = function(value) settings.wallCheck = value end,
})
SilentTab:AddSlider("BarbaraFov", {
    Title = "Silent FOV",
    Description = "Raio do circulo em pixels.",
    Default = 300,
    Min = 20,
    Max = 600,
    Rounding = 0,
    Callback = function(value) settings.fovRadius = value end,
})
SilentTab:AddSlider("BarbaraMaxDistance", {
    Title = "Silent max distance",
    Description = "Em studs; 0 usa apenas o alcance da arma.",
    Default = 1500,
    Min = 0,
    Max = 1500,
    Rounding = 0,
    Callback = function(value) settings.maxDistance = value end,
})
SilentTab:AddSlider("BarbaraHitChance", {
    Title = "Silent hit chance",
    Description = "Chance de redirecionar cada disparo, em porcentagem.",
    Default = 100,
    Min = 0,
    Max = 100,
    Rounding = 0,
    Callback = function(value) settings.hitChance = value end,
})
WeaponsTab:AddToggle("BarbaraNoSpread", {
    Title = "No spread",
    Description = "Trajetoria central sem dispersao.",
    Default = true,
    Callback = function(value) settings.noSpread = value end,
})
WeaponsTab:AddToggle("BarbaraNoRecoil", {
    Title = "No recoil",
    Description = "Remove deslocamento e impulso da camera.",
    Default = true,
    Callback = function(value) settings.noRecoil = value end,
})
WeaponsTab:AddToggle("BarbaraPrediction", {
    Title = "Predicao de projeteis",
    Description = "Compensa movimento e queda em armas de projetil.",
    Default = true,
    Callback = function(value) settings.prediction = value end,
})
WeaponsTab:AddParagraph({
    Title = "Atalho",
    Content = "Ctrl esquerdo minimiza ou restaura a janela.",
})

for _, option in {
    {"BarbaraEspEnabled", "Player ESP", "enabled"},
    {"BarbaraEspBoxes", "Show boxes", "boxes"},
    {"BarbaraEspNames", "Show names", "names"},
    {"BarbaraEspDistance", "Show distance", "distance"},
    {"BarbaraEspHealth", "Show health", "health"},
    {"BarbaraEspRole", "Show role", "role"},
    {"BarbaraEspWeapon", "Show weapon", "weapon"},
    {"BarbaraEspSkeleton", "Show skeleton", "skeleton"},
    {"BarbaraEspVisibility", "Show visibility", "visibility"},
    {"BarbaraEspHeadDot", "Show headdot", "headdot"},
    {"BarbaraEspTracers", "Show tracers", "tracers"},
    {"BarbaraEspTeam", "Show team", "team"},
    {"BarbaraEspTeamColor", "Show team color", "teamColor"},
    {"BarbaraEspLoadout", "Show loadout value", "loadout"},
    {"BarbaraEspBagValue", "Show dirty cash", "bagValue"},
    {"BarbaraEspArrows", "Show offscreen arrows", "arrows"},
} do
    local key = option[3]
    EspTab:AddToggle(option[1], {
        Title = option[2],
        Default = esp[key],
        Callback = function(value) esp[key] = value end,
    })
end
EspTab:AddSlider("BarbaraArrowRadius", {
    Title = "Arrow radius",
    Description = "Distancia das setas ao centro da tela, em pixels.",
    Default = 240,
    Min = 50,
    Max = 500,
    Rounding = 0,
    Callback = function(value) esp.arrowRadius = value end,
})
EspTab:AddSlider("BarbaraArrowSize", {
    Title = "Arrow size",
    Description = "Tamanho das setas fora da tela, em pixels.",
    Default = 12,
    Min = 4,
    Max = 36,
    Rounding = 0,
    Callback = function(value) esp.arrowSize = value end,
})
EspTab:AddSlider("BarbaraEspMaxDistance", {
    Title = "ESP max distance",
    Description = "Limite de renderizacao do ESP, em studs.",
    Default = 800,
    Min = 50,
    Max = 5000,
    Rounding = 0,
    Callback = function(value) esp.maxDistance = value end,
})
EspTab:AddParagraph({
    Title = "Valores de inventario",
    Content = "Dinheiro sujo: ? quando nao replicado. Loadout >= indica apenas o valor minimo das armas visiveis; municao e itens ocultos nao entram na soma.",
})

local saveSource = game:HttpGet("https://raw.githubusercontent.com/dawid-scripts/Fluent/master/Addons/SaveManager.lua")
local saveChunk, saveCompileError = loadstring(saveSource)
assert(saveChunk, saveCompileError)
local SaveManager = saveChunk()
SaveManager:SetLibrary(Fluent)
SaveManager:SetFolder("Barbara/Empoeirados")
SaveManager:BuildConfigSection(ConfigTab)
SaveManager:LoadAutoloadConfig()

Window:SelectTab(1)
print("Barbara Fluent carregada; silent aim e configuracoes prontos.")
