--[[
    Blade Ball - Auto Parry MÍNIMO (teste de detecção)
    -------------------------------------------------
    Sem GUI, sem getgenv, sem remotes, sem hooks, sem require de módulos do jogo.
    Só lê a bola e simula um clique real via VirtualInputManager.

    Use para descobrir se o kick vem do método de parry ou do restante do hub.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local VIM = game:GetService("VirtualInputManager")

local LP = Players.LocalPlayer

local MISS_CHANCE = 8    -- % de chance de "errar" o parry de propósito (humanizer)
local MIN_GAP = 0.35     -- intervalo mínimo entre parries, em segundos
local MIN_SPEED = 8      -- ignora bola parada (spawn)
local TIME_TO_HIT = 0.55 -- parry quando a bola está a menos de 0.55s de distância

local lastParry = 0

local function click()
    pcall(function()
        VIM:SendMouseButtonEvent(0, 0, 0, true, game, 0)
        task.wait(math.random(40, 90) / 1000)
        VIM:SendMouseButtonEvent(0, 0, 0, false, game, 0)
    end)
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
                    task.delay(math.random(20, 70) / 1000, click)
                end
                break
            end
        end
    end
end)

print("[Blade Ball] Minimal auto parry carregado (click-based).")
