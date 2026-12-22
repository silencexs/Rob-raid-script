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
local runtime = {gameRef = game}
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

local settings = {
    silentAim = true,
    noSpread = true,
    noRecoil = true,
    fovRadius = 150,
    showFov = true,
    maxDistance = 500,
    prediction = true,
}

local friendStatus = {}
local function refreshFriend(player)
    if player == localPlayer then
        return
    end
    friendStatus[player] = nil
    task.spawn(function()
        local ok, isFriend = pcall(localPlayer.IsFriendsWith, localPlayer, player.UserId)
        if runtime.alive() and player.Parent == Players then
            friendStatus[player] = ok and isFriend or nil
        end
    end)
end

for _, player in Players:GetPlayers() do
    refreshFriend(player)
end
runtime.connect(Players.PlayerAdded, refreshFriend)
runtime.connect(Players.PlayerRemoving, function(player)
    friendStatus[player] = nil
end)

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

local function targetPoint(part, origin)
    local point = part.Position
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

local function pickTarget(origin)
    local camera = workspace.CurrentCamera
    if not camera then
        return nil
    end
    local center = camera.ViewportSize * 0.5
    local bestPoint = nil
    local bestScreenDistance = settings.fovRadius
    local bestDistance = math.huge
    local weapon = State.Weapon
    local weaponRange = if weapon and type(weapon.Range) == "number" and weapon.Range > 0 then weapon.Range else math.huge
    local range = math.min(settings.maxDistance, weaponRange)
    rayParams.FilterDescendantsInstances = {localPlayer.Character}

    for _, player in Players:GetPlayers() do
        if player ~= localPlayer and friendStatus[player] == false then
            local character = player.Character
            local humanoid = character and character:FindFirstChildOfClass("Humanoid")
            local part = character and (character:FindFirstChild("Head") or character:FindFirstChild("HumanoidRootPart"))
            if humanoid and humanoid.Health > 0 and part and part:IsA("BasePart") then
                local projected, onScreen = camera:WorldToViewportPoint(part.Position)
                local screenDistance = (Vector2.new(projected.X, projected.Y) - center).Magnitude
                if onScreen and projected.Z > 0 and screenDistance <= bestScreenDistance then
                    local point = targetPoint(part, origin)
                    local delta = point - origin
                    local distance = delta.Magnitude
                    if distance > 0.05 and distance <= range then
                        local hit = workspace:Raycast(origin, part.Position - origin, rayParams)
                        if hit and hit.Instance:IsDescendantOf(character) and (screenDistance < bestScreenDistance or distance < bestDistance) then
                            bestPoint = point
                            bestScreenDistance = screenDistance
                            bestDistance = distance
                        end
                    end
                end
            end
        end
    end
    return bestPoint
end

local originalSpreadDirection = Ballistics.spreadDirection
runtime.override(Ballistics, "spreadDirection", function(direction, spread, seed)
    if settings.silentAim and State.Weapon then
        local origin = State.ShotOrigin or State.Muzzle
        if typeof(origin) == "Vector3" then
            local point = pickTarget(origin)
            if point then
                return (point - origin).Unit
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
    SubTitle = "Combat",
    TabWidth = 160,
    Size = UDim2.fromOffset(580, 460),
    Acrylic = true,
    Theme = "Dark",
    MinimizeKey = Enum.KeyCode.LeftControl,
})

local fovCircle = Drawing.new("Circle")
fovCircle.Radius = settings.fovRadius
fovCircle.Color = Color3.fromRGB(80, 190, 255)
fovCircle.Thickness = 2
fovCircle.Filled = false
fovCircle.Transparency = 1
fovCircle.Visible = false
runtime.onCleanup(function()
    fovCircle:Remove()
    Fluent:Destroy()
end)
runtime.connect(RunService.RenderStepped, function()
    local camera = workspace.CurrentCamera
    if camera then
        fovCircle.Position = camera.ViewportSize * 0.5
        fovCircle.Radius = settings.fovRadius
        fovCircle.Visible = settings.silentAim and settings.showFov
    else
        fovCircle.Visible = false
    end
end)

local Combat = Window:AddTab({Title = "Combate", Icon = "crosshair"})
local Settings = Window:AddTab({Title = "Ajustes", Icon = "settings"})

Combat:AddToggle("BarbaraSilentAim", {
    Title = "Silent aim",
    Description = "Alvo visivel; amigos excluidos.",
    Default = true,
    Callback = function(value) settings.silentAim = value end,
})
Combat:AddToggle("BarbaraNoSpread", {
    Title = "No spread",
    Description = "Trajetoria central sem dispersao.",
    Default = true,
    Callback = function(value) settings.noSpread = value end,
})
Combat:AddToggle("BarbaraNoRecoil", {
    Title = "No recoil",
    Description = "Remove deslocamento e impulso da camera.",
    Default = true,
    Callback = function(value) settings.noRecoil = value end,
})
Settings:AddSlider("BarbaraFov", {
    Title = "FOV do silent aim",
    Description = "Raio do circulo em pixels; somente alvos dentro dele.",
    Default = 150,
    Min = 20,
    Max = 600,
    Rounding = 0,
    Callback = function(value) settings.fovRadius = value end,
})
Settings:AddToggle("BarbaraShowFov", {
    Title = "Mostrar circulo do FOV",
    Description = "Exibe o limite usado pelo silent aim.",
    Default = true,
    Callback = function(value) settings.showFov = value end,
})
Settings:AddSlider("BarbaraMaxDistance", {
    Title = "Distancia maxima",
    Description = "Alvos alem deste limite, em studs, sao ignorados.",
    Default = 500,
    Min = 10,
    Max = 2000,
    Rounding = 0,
    Callback = function(value) settings.maxDistance = value end,
})
Settings:AddToggle("BarbaraPrediction", {
    Title = "Predicao de projeteis",
    Description = "Compensa movimento e queda em armas de projetil.",
    Default = true,
    Callback = function(value) settings.prediction = value end,
})
Settings:AddParagraph({
    Title = "Atalho",
    Content = "Ctrl esquerdo minimiza ou restaura a janela.",
})

Window:SelectTab(1)
print("Barbara Fluent carregada; amigos ficam fora da selecao de alvo.")
