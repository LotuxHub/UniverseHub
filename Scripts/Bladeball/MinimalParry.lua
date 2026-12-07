--[[
    Blade Ball - Auto Parry MÍNIMO (teste)
    ---------------------------------------
    Sem GUI, sem getgenv, sem hooks, sem require de módulos do jogo.

    Modo padrão: Remotes.ParryButtonPress:Fire()  (igual ao jogo, sem argumentos)
    Alternativa: clique simulado via VirtualInputManager

    Use para descobrir se o kick vem do método de parry ou do restante do hub.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local VIM = game:GetService("VirtualInputManager")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LP = Players.LocalPlayer

local USE_REMOTE = true  -- true = ParryButtonPress:Fire() | false = clique simulado

local MISS_CHANCE = 8    -- % de chance de "errar" o parry de propósito (humanizer)
local MIN_GAP = 0.5      -- intervalo mínimo entre parries, em segundos
local MIN_SPEED = 8      -- ignora bola parada (spawn)
local TIME_TO_HIT = 0.55 -- parry quando a bola está a menos de 0.55s de distância

local remotes = ReplicatedStorage:WaitForChild("Remotes", 10)
local parryRemote = remotes and remotes:WaitForChild("ParryButtonPress", 10)

local lastParry = 0

local function click()
    pcall(function()
        VIM:SendMouseButtonEvent(0, 0, 0, true, game, 0)
        task.wait(math.random(40, 90) / 1000)
        VIM:SendMouseButtonEvent(0, 0, 0, false, game, 0)
    end)
end

local function triggerParry()
    if USE_REMOTE and parryRemote and parryRemote:IsA("RemoteEvent") then
        pcall(function() parryRemote:Fire() end)
    else
        click()
    end
end

RunService.PreSimulation:Connect(function()
    local char = LP.Character
    local hrp = char and char.PrimaryPart
    if not hrp then return end

    local balls = workspace:FindFirstChild("Balls")
    if not balls then return end

    local now = tick()
    if now - lastParry < MIN_GAP then return end

    for _, ball in ipairs(balls:GetChildren()) do
        if ball:GetAttribute("realBall") and ball:GetAttribute("target") == LP.Name then
            local z = ball:FindFirstChild("zoomies")
            if not z then continue end

            local sp = z.VectorVelocity.Magnitude
            if sp < MIN_SPEED then continue end

            local dist = (hrp.Position - ball.Position).Magnitude
            if dist / sp <= TIME_TO_HIT then
                lastParry = now
                if math.random(1, 100) > MISS_CHANCE then
                    task.delay(math.random(20, 70) / 1000, triggerParry)
                end
                break
            end
        end
    end
end)

print("[Blade Ball] Minimal auto parry carregado (" .. (USE_REMOTE and "ParryButtonPress" or "clique") .. ").")
