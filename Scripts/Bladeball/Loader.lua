local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local Stats = game:GetService("Stats")
local Lighting = game:GetService("Lighting")
local CoreGui = game:GetService("CoreGui")
local Debris = game:GetService("Debris")
local VirtualUser = game:GetService("VirtualUser")
local Workspace = workspace
local LocalPlayer = Players.LocalPlayer
local Alive = Workspace:FindFirstChild("Alive") or Workspace:WaitForChild("Alive")
local Runtime = Workspace:FindFirstChild("Runtime") or Workspace:WaitForChild("Runtime")
local Camera = Workspace.CurrentCamera

local Connections = getgenv().UniverseConnections or {}
getgenv().UniverseConnections = Connections

local LIB_URL = "https://raw.githubusercontent.com/LotuxHub/UniverseHub/refs/heads/main/Library/Library.lua"
if not redzlib then
    local ok, lib = pcall(function() return loadstring(game:HttpGet(LIB_URL))() end)
    if ok and lib then redzlib = lib end
end
assert(redzlib, "[Universe Bladeball] Failed to load redzlib")

local function notify(title, desc, dur, kind)
    pcall(function()
        redzlib:Notify({Title = title, Description = desc, Duration = dur or 2, Type = kind or "Info"})
    end)
end

-- ============================================
-- ANTI-DETECT / STEALTH
-- ============================================
local AntiDetect = {
    Enabled = true,
    RemoteRateLimit = 12, -- remotos por segundo
    MinDelay = 0.06,
    MaxDelay = 0.18,
    LastRemoteFire = 0,
    RemoteCount = 0,
    WindowStart = tick(),
}

local function safeDelay()
    task.wait(math.random(AntiDetect.MinDelay * 1000, AntiDetect.MaxDelay * 1000) / 1000)
end

local function canFireRemote()
    if not AntiDetect.Enabled then return true end
    local now = tick()
    if now - AntiDetect.WindowStart >= 1 then
        AntiDetect.WindowStart = now
        AntiDetect.RemoteCount = 0
    end
    if AntiDetect.RemoteCount >= AntiDetect.RemoteRateLimit then
        return false
    end
    if now - AntiDetect.LastRemoteFire < 0.05 then
        return false
    end
    return true
end

local function fireRemoteSafe(remote, ...)
    if not remote then return false end
    if not canFireRemote() then return false end
    local args = table.pack(...)
    local ok = pcall(function()
        remote:FireServer(table.unpack(args, 1, args.n))
    end)
    if ok then
        AntiDetect.RemoteCount += 1
        AntiDetect.LastRemoteFire = tick()
    end
    return ok
end

local function invokeRemoteSafe(remote, ...)
    if not remote then return nil end
    if not canFireRemote() then return nil end
    local args = table.pack(...)
    local ok, res = pcall(function()
        return remote:InvokeServer(table.unpack(args, 1, args.n))
    end)
    if ok then
        AntiDetect.RemoteCount += 1
        AntiDetect.LastRemoteFire = tick()
    end
    return ok, res
end

local IS_MOBILE = UIS.TouchEnabled and not UIS.MouseEnabled
getgenv().UniverseMobile = IS_MOBILE

-- ============================================
-- PARRY SYSTEM (sem hooks perigosos: sem hookmetamethod, getrawmetatable, getgc, debug.getupvalues)
-- ============================================
local _PARRY_PATCH = {
    tokenFn = nil, tokenReady = false,
    keyTable = nil, transformFn = nil, parryHash = nil,
    parryRemote = nil, capturedArgs = nil,
    parryFn = nil,
    ready = false, method = nil,
    _lastFire = 0,
}

local function _rand_delay()
    return math.random(42, 138) / 1000
end

local function _jitter_float(base, range)
    return base + (math.random() * range * 2 - range)
end

-- Captura o módulo PRY e usa a função de parry do próprio jogo (sem hooks de metatable)
task.spawn(function()
    pcall(function()
        local Controllers = ReplicatedStorage:FindFirstChild("Controllers", true)
        if not Controllers then return end
        local SC
        for _, c in ipairs(Controllers:GetChildren()) do
            if c.Name:sub(1, 16) == "SwordsController" then SC = c; break end
        end
        if not SC then return end
        local PRY = SC:FindFirstChild("PRY", true)
        if not PRY or not PRY:IsA("ModuleScript") then return end
        local ok, PF = pcall(require, PRY)
        if ok and type(PF) == "function" then
            _PARRY_PATCH.parryFn = PF
            _PARRY_PATCH.method = "module"
            _PARRY_PATCH.ready = true
        elseif ok and type(PF) == "table" then
            for k, v in pairs(PF) do
                if type(v) == "function" then
                    local kn = tostring(k):lower()
                    if kn:find("parry") or kn:find("swing") or kn:find("activate") or kn:find("fire") then
                        _PARRY_PATCH.parryFn = function(...) return v(PF, ...) end
                        _PARRY_PATCH.method = "module_method"
                        _PARRY_PATCH.ready = true
                        break
                    end
                end
            end
        end
    end)
end)

-- Buscar remoto de parry por nome seguro
local function findParryRemote()
    for _, r in ipairs(ReplicatedStorage:GetDescendants()) do
        if (r:IsA("RemoteEvent") or r:IsA("RemoteFunction")) then
            local name = r.Name:lower()
            local full = r:GetFullName():lower()
            if name:find("parry") or name:find("sword") or full:find("parry") or full:find("sword") then
                return r
            end
        end
    end
    return nil
end

task.spawn(function()
    task.wait(1)
    if not _PARRY_PATCH.parryRemote then
        _PARRY_PATCH.parryRemote = findParryRemote()
    end
    if _PARRY_PATCH.parryFn or (_PARRY_PATCH.parryRemote and _PARRY_PATCH.capturedArgs) then
        _PARRY_PATCH.ready = true
    end
end)

local function _tokenize_simple(uid)
    -- Tokenização simples SEM getgc/debug.getupvalues
    if not uid then return nil end
    local time = tostring(math.floor(workspace:GetServerTimeNow() * 100))
    local key = tostring(uid):reverse()
    local chars = {}
    for i = 1, #time do
        local kc = string.byte(key, (i - 1) % #key + 1)
        chars[i] = string.char(bit32.bxor((string.byte(time, i) + i) % 256, kc))
    end
    return table.concat(chars)
end

function _PARRY_PATCH.fire(curveCF, sp, ml)
    -- Preferência: usar a função de parry do próprio jogo (MAIS SEGURO)
    if _PARRY_PATCH.parryFn then
        return (pcall(_PARRY_PATCH.parryFn))
    end
    if not _PARRY_PATCH.ready or not _PARRY_PATCH.parryRemote then return false end
    local now = tick()
    local minGap = math.random(35, 75) / 1000
    if (now - _PARRY_PATCH._lastFire) < minGap then return false end
    _PARRY_PATCH._lastFire = now

    local args = _PARRY_PATCH.capturedArgs
    if not args then return false end

    local uid = args[2]
    local accuracy_jitter = _jitter_float(args[4] or 0, 0.08)

    local token = _tokenize_simple(uid)
    if token then
        local ok = fireRemoteSafe(_PARRY_PATCH.parryRemote,
            args[1], uid, token, accuracy_jitter, curveCF, sp, ml, false)
        if ok then return true end
    end

    -- Fallback: dispara com argumentos originais (rate limited)
    local ok = fireRemoteSafe(_PARRY_PATCH.parryRemote, table.unpack(args, 1, #args))
    return ok
end

-- ============================================
-- BALL & PLAYER SYSTEM
-- ============================================
local System = {
    __properties = {
        __autoparry_enabled=false, __triggerbot_enabled=false,
        __manual_spam_enabled=false, __auto_spam_enabled=false,
        __curve_mode=1, __accuracy=50, __divisor_multiplier=1.1,
        __parried=false, __training_parried=false, __spam_threshold=1,
        __parries=0, __tornado_time=tick(), __connections={},
        __spam_accumulator=0, __spam_rate=1000,
        __infinity_active=false, __deathslash_active=false,
        __timehole_active=false, __slashesoffury_active=false,
        __slashesoffury_count=0,
        __humanizer_enabled=false, __humanizer_min_accuracy=1,
        __humanizer_max_accuracy=50, __humanizer_last_update=0,
        __humanizer_next_change=0.8,
        __is_mobile = IS_MOBILE,
        __last_parry_time = 0,
    },
    __config = {
        __curve_names = {'Camera','Random','Accelerated','Backwards','Slow','High','Normal','Speed','Down','Left','Right'},
        __detections = { __infinity=false, __deathslash=false, __timehole=false, __slashesoffury=false, __phantom=false, __dribble=false },
    },
    __triggerbot = { __enabled=false, __is_parrying=false, __parries=0, __max_parries=10000, __parry_delay=0.5 },
}

System.ball = {}
System.player = {}
System.curve = {}
System.parry = {}
System.manual_spam = {}
System.auto_spam = {}
System.autoparry = {}
System.triggerbot = System.__triggerbot

local maxParryCount = 36
local parryDelay = 0.05
local Closest_Entity = nil

function System.ball.get()
    local b = Workspace:FindFirstChild("Balls"); if not b then return nil end
    for _, ball in pairs(b:GetChildren()) do
        if ball:GetAttribute("realBall") then ball.CanCollide = false; return ball end
    end
end

function System.ball.get_all()
    local t = {}; local b = Workspace:FindFirstChild("Balls"); if not b then return t end
    for _, ball in pairs(b:GetChildren()) do
        if ball:GetAttribute("realBall") then ball.CanCollide = false; table.insert(t, ball) end
    end
    return t
end

function System.player.get_closest()
    local md, closest = math.huge, nil
    if not Alive then return nil end
    for _, e in pairs(Alive:GetChildren()) do
        if e ~= LocalPlayer.Character and e.PrimaryPart then
            local d = LocalPlayer:DistanceFromCharacter(e.PrimaryPart.Position)
            if d < md then md, closest = d, e end
        end
    end
    Closest_Entity = closest; return closest
end

function System.player.get_closest_to_cursor()
    if not LocalPlayer.Character or not LocalPlayer.Character:FindFirstChild("HumanoidRootPart") then return nil end
    local closest, min_dot = nil, -math.huge
    local cam = workspace.CurrentCamera
    local ok, m = pcall(function() return UIS:GetMouseLocation() end); if not ok then return nil end
    local ray = cam:ScreenPointToRay(m.X, m.Y)
    local pointer = CFrame.lookAt(ray.Origin, ray.Origin + ray.Direction)
    for _, p in pairs(Alive:GetChildren()) do
        if p == LocalPlayer.Character or not p:FindFirstChild("HumanoidRootPart") then continue end
        local dir = (p.HumanoidRootPart.Position - cam.CFrame.Position).Unit
        local dot = pointer.LookVector:Dot(dir)
        if dot > min_dot then min_dot, closest = dot, p end
    end
    return closest
end

function System.curve.get_cframe()
    local cam = workspace.CurrentCamera
    local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    if not root then return cam.CFrame end
    local t = System.player.get_closest_to_cursor()
    local tp = t and t:FindFirstChild("HumanoidRootPart") and t.HumanoidRootPart.Position
        or (root.Position + cam.CFrame.LookVector * 100)
    local mode = System.__config.__curve_names[System.__properties.__curve_mode]
    if mode == "Normal" then return CFrame.new(root.Position, root.Position + root.CFrame.LookVector) end
    if mode == "Speed"  then return CFrame.new(cam.CFrame.Position, cam.CFrame.Position + cam.CFrame.UpVector * 5) end
    if mode == "Down"   then return CFrame.new(cam.CFrame.Position, cam.CFrame.Position + cam.CFrame.UpVector * -9e9) end
    if mode == "Left"   then return CFrame.new(cam.CFrame.Position, cam.CFrame.Position - cam.CFrame.RightVector * 9e9) end
    if mode == "Right"  then return CFrame.new(cam.CFrame.Position, cam.CFrame.Position + cam.CFrame.RightVector * 9e9) end
    local fns = {
        function() return cam.CFrame end,
        function()
            local dir = (tp - root.Position).Unit
            local off, i = nil, 0
            repeat
                off = Vector3.new(math.random(-4000,4000), math.random(-4000,4000), math.random(-4000,4000))
                i += 1
            until dir:Dot((tp + off - root.Position).Unit) < 0.95 or i > 10
            return CFrame.new(root.Position, tp + off)
        end,
        function() return CFrame.new(root.Position, tp + Vector3.new(0, 5, 0)) end,
        function() return CFrame.new(cam.CFrame.Position, root.Position + (root.Position - tp).Unit * 10000 + Vector3.new(0, 1000, 0)) end,
        function() return CFrame.new(root.Position, tp + Vector3.new(0, -9e18, 0)) end,
        function() return CFrame.new(root.Position, tp + Vector3.new(0,  9e18, 0)) end,
        function() return CFrame.new(root.Position, root.Position - cam.CFrame.RightVector * 10000) end,
        function() return CFrame.new(root.Position, root.Position + cam.CFrame.RightVector * 10000) end,
    }
    return fns[System.__properties.__curve_mode]() or cam.CFrame
end

function System.parry.execute()
    if System.__properties.__parries > 10000 or not LocalPlayer.Character then return end
    if not _PARRY_PATCH.ready then return end
    local now = tick()
    local minInterval = math.random(30, 80) / 1000
    if (now - System.__properties.__last_parry_time) < minInterval then return end
    System.__properties.__last_parry_time = now
    local cam = workspace.CurrentCamera
    local ok, mouse = pcall(function() return UIS:GetMouseLocation() end); if not ok then return end
    local sp = {}
    if Alive then
        for _, e in pairs(Alive:GetChildren()) do
            if e.PrimaryPart then
                local ok2, p = pcall(function() return cam:WorldToScreenPoint(e.PrimaryPart.Position) end)
                if ok2 then sp[e.Name] = p end
            end
        end
    end
    local cf = System.curve.get_cframe()
    local ml = IS_MOBILE and {cam.ViewportSize.X/2, cam.ViewportSize.Y/2} or {mouse.X, mouse.Y}
    task.spawn(function()
        safeDelay()
        _PARRY_PATCH.fire(cf, sp, ml)
    end)
    System.__properties.__parries += 1
    task.delay(0.5, function()
        if System.__properties.__parries > 0 then System.__properties.__parries -= 1 end
    end)
end

function System.parry.keypress()
    -- Sem hook perigoso: apenas incrementa contador
    System.__properties.__parries += 1
    task.delay(0.5, function()
        if System.__properties.__parries > 0 then System.__properties.__parries -= 1 end
    end)
end

function System.parry.execute_action() System.parry.execute() end

local function update_divisor()
    System.__properties.__divisor_multiplier = 0.7 + (System.__properties.__accuracy - 1) * 0.0035353535353535
end

local function update_randomized_accuracy()
    if not System.__properties.__humanizer_enabled then return end
    local p = System.__properties
    local now = os.clock()
    if now < p.__humanizer_last_update + p.__humanizer_next_change then return end
    p.__humanizer_last_update = now
    local ps = Stats.Network.ServerStatsItem["Data Ping"]:GetValueString()
    local ping = tonumber(ps:match("%d+")) or 0
    local mn = math.clamp(p.__humanizer_min_accuracy, 1, 50)
    local mx = math.clamp(p.__humanizer_max_accuracy, 1, 50)
    if mn > mx then mn, mx = mx, mn end
    local cur = math.clamp(p.__accuracy, mn, mx)
    local roll = math.random(1, 100); local nv
    if ping >= 90 then nv = math.clamp(cur + math.random(-1, 1), mn, mx)
    elseif roll <= 45 then nv = math.clamp(cur + math.random(-2, 2), mn, mx)
    elseif roll <= 80 then
        local drift = math.random(2, math.max(3, math.floor((mx - mn) * 0.2)))
        nv = math.clamp(cur + (math.random() < 0.5 and -drift or drift), mn, mx)
    else nv = math.random(mn, mx) end
    p.__accuracy = nv
    p.__humanizer_next_change = math.random(70, 140) / 100 / (ping >= 90 and 0.75 or (ping <= 50 and 1.25 or 1))
    update_divisor()
end

task.spawn(function()
    while task.wait(0.1) do
        if System.__properties.__humanizer_enabled then pcall(update_randomized_accuracy) end
    end
end)

System.detection = { __ball_properties = { __aerodynamic_time=tick(), __last_warping=tick(), __lerp_radians=0, __curving=tick() } }

function System.detection.is_curved()
    local bp = System.detection.__ball_properties
    local ball = System.ball.get(); if not ball then return false end
    if not LocalPlayer.Character or not LocalPlayer.Character.PrimaryPart then return false end
    local z = ball:FindFirstChild("zoomies"); if not z then return false end
    local v = z.VectorVelocity or Vector3.new(); local sp = v.Magnitude; if sp == 0 then return false end
    local bd = v.Unit
    local dv = LocalPlayer.Character.PrimaryPart.Position - ball.Position
    if dv.Magnitude == 0 then return false end
    local dir = dv.Unit; local dot = dir:Dot(bd)
    local sp_thr = math.min(sp / 100, 40)
    local dd = bd - v; local ds = dd.Magnitude > 0 and dir:Dot(dd.Unit) or 0
    local dot_diff = dot - ds; local dist = dv.Magnitude
    local ping = Stats.Network.ServerStatsItem["Data Ping"]:GetValue()
    local dot_thr = 0.5 - (ping / 1000)
    local reach = dist / sp - (ping / 1000)
    local bdt = 15 - math.min(dist / 1000, 15) + sp_thr
    local cr = math.clamp(dot, -1, 1); local rad = math.asin(cr)
    bp.__lerp_radians = bp.__lerp_radians + (rad - bp.__lerp_radians) * 0.8
    if sp > 0 and reach > ping / 10 then bdt = math.max(bdt - 15, 15) end
    if dist < bdt then return false end
    if dot_diff < dot_thr then return true end
    if bp.__lerp_radians < 0.018 then bp.__last_warping = tick() end
    if (tick() - bp.__last_warping) < (reach / 1.5) then return true end
    if (tick() - bp.__curving) < (reach / 1.5) then return true end
    return dot < dot_thr
end

pcall(function()
    ReplicatedStorage.Remotes.DeathBall.OnClientEvent:Connect(function(_, d)
        System.__properties.__deathslash_active = d or false
    end)
    ReplicatedStorage.Remotes.InfinityBall.OnClientEvent:Connect(function(_, b)
        System.__properties.__infinity_active = b or false
    end)
end)
pcall(function()
    local net = ReplicatedStorage.Packages._Index["sleitnick_net@0.1.0"].net
    net["RE/TimeHoleActivate"].OnClientEvent:Connect(function(...)
        local p = ({...})[1]
        if p == LocalPlayer or p == LocalPlayer.Name or (p and p.Name == LocalPlayer.Name) then
            System.__properties.__timehole_active = true
        end
    end)
    net["RE/TimeHoleDeactivate"].OnClientEvent:Connect(function()
        System.__properties.__timehole_active = false
    end)
    net["RE/SlashesOfFuryActivate"].OnClientEvent:Connect(function(...)
        local p = ({...})[1]
        if p == LocalPlayer or p == LocalPlayer.Name or (p and p.Name == LocalPlayer.Name) then
            System.__properties.__slashesoffury_active = true
            System.__properties.__slashesoffury_count = 0
        end
    end)
    net["RE/SlashesOfFuryEnd"].OnClientEvent:Connect(function()
        System.__properties.__slashesoffury_active = false
        System.__properties.__slashesoffury_count = 0
    end)
    net["RE/SlashesOfFuryParry"].OnClientEvent:Connect(function()
        System.__properties.__slashesoffury_count += 1
    end)
end)

function System.triggerbot.trigger(ball)
    if System.__triggerbot.__is_parrying then return end
    if System.__triggerbot.__parries > System.__triggerbot.__max_parries then return end
    if LocalPlayer.Character and LocalPlayer.Character.PrimaryPart
        and LocalPlayer.Character.PrimaryPart:FindFirstChild("SingularityCape") then return end
    System.__triggerbot.__is_parrying = true
    System.__triggerbot.__parries += 1
    task.spawn(function()
        safeDelay()
        System.parry.execute()
    end)
    task.delay(System.__triggerbot.__parry_delay, function()
        if System.__triggerbot.__parries > 0 then System.__triggerbot.__parries -= 1 end
    end)
    task.spawn(function()
        local t = tick()
        repeat RunService.Heartbeat:Wait()
        until (tick() - t >= 1 or not System.__triggerbot.__is_parrying)
        System.__triggerbot.__is_parrying = false
    end)
end

function System.triggerbot.loop()
    if not System.__triggerbot.__enabled then return end
    if LocalPlayer.Character and LocalPlayer.Character.PrimaryPart
        and LocalPlayer.Character.PrimaryPart:FindFirstChild("SingularityCape") then return end
    local balls = Workspace:FindFirstChild("Balls"); if not balls then return end
    for _, ball in pairs(balls:GetChildren()) do
        if ball:IsA("BasePart") and ball:GetAttribute("target") == LocalPlayer.Name then
            System.triggerbot.trigger(ball); break
        end
    end
end

function System.triggerbot.enable(enabled)
    System.__triggerbot.__enabled = enabled
    if enabled then
        if not System.__properties.__connections.__triggerbot then
            System.__properties.__connections.__triggerbot = RunService.Heartbeat:Connect(System.triggerbot.loop)
        end
    else
        if System.__properties.__connections.__triggerbot then
            System.__properties.__connections.__triggerbot:Disconnect()
            System.__properties.__connections.__triggerbot = nil
        end
        System.__triggerbot.__is_parrying = false
        System.__triggerbot.__parries = 0
    end
end

function System.autoparry.start()
    if System.__properties.__connections.__autoparry then
        System.__properties.__connections.__autoparry:Disconnect()
    end
    System.__properties.__connections.__autoparry = RunService.PreSimulation:Connect(function()
        if not System.__properties.__autoparry_enabled then return end
        if not LocalPlayer.Character or not LocalPlayer.Character.PrimaryPart then return end
        local balls = System.ball.get_all()
        local one_ball = System.ball.get()
        for _, ball in pairs(balls) do
            if System.__triggerbot.__enabled then return end
            local z = ball:FindFirstChild("zoomies"); if not z then continue end
            if System.__properties.__parried then continue end
            local bt = ball:GetAttribute("target")
            local v = z.VectorVelocity
            local dist = (LocalPlayer.Character.PrimaryPart.Position - ball.Position).Magnitude
            local ping = Stats.Network.ServerStatsItem["Data Ping"]:GetValue() / 10
            local pt = math.clamp(ping / 10, 5, 17)
            local sp = v.Magnitude
            local cp = math.min(math.max(sp - 9.5, 0), 650)
            local sd = (2.4 + cp * 0.002) * System.__properties.__divisor_multiplier
            local pa = pt + math.max(sp / sd, 9.5)
            local curved = System.detection.is_curved()
            if ball:FindFirstChild("AeroDynamicSlashVFX") then
                ball.AeroDynamicSlashVFX:Destroy()
                System.__properties.__tornado_time = tick()
            end
            if Runtime:FindFirstChild("Tornado") then
                if (tick() - System.__properties.__tornado_time)
                    < (Runtime.Tornado:GetAttribute("TornadoTime") or 1) + 0.314159 then continue end
            end
            if one_ball and one_ball:GetAttribute("target") == LocalPlayer.Name and curved then continue end
            if ball:FindFirstChild("ComboCounter") then continue end
            if LocalPlayer.Character.PrimaryPart:FindFirstChild("SingularityCape") then continue end
            if System.__config.__detections.__infinity and System.__properties.__infinity_active then continue end
            if System.__config.__detections.__deathslash and System.__properties.__deathslash_active then continue end
            if System.__config.__detections.__timehole and System.__properties.__timehole_active then continue end
            if System.__config.__detections.__slashesoffury and System.__properties.__slashesoffury_active then continue end
            if bt == LocalPlayer.Name and dist <= pa then
                if getgenv().AutoParryMode == "Keypress" then
                    System.parry.keypress()
                else
                    System.parry.execute_action()
                end
                System.__properties.__parried = true
            end
            local t = tick()
            repeat RunService.Stepped:Wait()
            until (tick() - t) >= 1 or not System.__properties.__parried
            System.__properties.__parried = false
        end
    end)
end

function System.autoparry.stop()
    if System.__properties.__connections.__autoparry then
        System.__properties.__connections.__autoparry:Disconnect()
        System.__properties.__connections.__autoparry = nil
    end
end

local function get_manual_spam_interval()
    return 1 / math.clamp(getgenv().ManualSpamCPS or 20, 1, 2000)
end

function System.manual_spam.start()
    if System.__properties.__connections.__manual_spam then
        System.__properties.__connections.__manual_spam:Disconnect()
    end
    System.__properties.__manual_spam_enabled = true
    local acc = 0
    System.__properties.__connections.__manual_spam = RunService.Heartbeat:Connect(function(dt)
        if not System.__properties.__manual_spam_enabled then return end
        if not LocalPlayer.Character or LocalPlayer.Character.Parent ~= Alive then return end
        acc += dt
        local iv = getgenv().ManualSpamCPSEnabled
            and get_manual_spam_interval()
            or (1 / math.max(1, System.__properties.__spam_rate or 100))
        if acc < iv then return end
        acc = 0
        task.spawn(function()
            safeDelay()
            System.parry.execute()
        end)
    end)
end

function System.manual_spam.stop()
    System.__properties.__manual_spam_enabled = false
    if System.__properties.__connections.__manual_spam then
        System.__properties.__connections.__manual_spam:Disconnect()
        System.__properties.__connections.__manual_spam = nil
    end
end

function System.auto_spam.start()
    if System.__properties.__connections.__auto_spam then
        System.__properties.__connections.__auto_spam:Disconnect()
    end
    System.__properties.__auto_spam_enabled = true
    System.__properties.__connections.__auto_spam = RunService.PreSimulation:Connect(function()
        local ball = System.ball.get(); if not ball then return end
        local z = ball:FindFirstChild("zoomies"); if not z then return end
        if z.VectorVelocity.Magnitude == 0 then return end
        local e = System.player.get_closest()
        if not e or not e.PrimaryPart then return end
        if not LocalPlayer.Character or not LocalPlayer.Character.PrimaryPart then return end
        local ping = Stats.Network.ServerStatsItem["Data Ping"]:GetValue() / 10
        local pt = math.clamp(ping / 10, 5, 17)
        local sp = z.VectorVelocity.Magnitude
        local cp = math.min(math.max(sp - 9.5, 0), 650)
        local sd = (2.4 + cp * 0.002) * System.__properties.__divisor_multiplier
        local pa = pt + math.max(sp / sd, 9.5)
        local dist = LocalPlayer:DistanceFromCharacter(ball.Position)
        local td = LocalPlayer:DistanceFromCharacter(e.PrimaryPart.Position)
        if td > pa or dist > pa then return end
        if LocalPlayer.Character:GetAttribute("Pulsed") then return end
        if ball:GetAttribute("target") == LocalPlayer.Name and dist <= pa and td <= pa then
            if getgenv().AutoSpamMode == "Keypress" then
                -- sem PF perigoso
            else
                task.spawn(function()
                    safeDelay()
                    System.parry.execute()
                    if getgenv().AutoSpamAnimationFix then
                        -- sem PF perigoso
                    end
                end)
            end
        end
    end)
end

function System.auto_spam.stop()
    System.__properties.__auto_spam_enabled = false
    if System.__properties.__connections.__auto_spam then
        System.__properties.__connections.__auto_spam:Disconnect()
        System.__properties.__connections.__auto_spam = nil
    end
end

-- ============================================
-- SWORD SKIN (sem getupvalues/getconnections perigosos)
-- ============================================
local SwordSkin = { enabled=false, module=nil, info=nil, conn_char=nil, conn_loop=nil }
getgenv().swordModel      = getgenv().swordModel      or ""
getgenv().swordAnimations = getgenv().swordAnimations or ""
getgenv().swordFX         = getgenv().swordFX         or ""
getgenv().slashName       = getgenv().slashName       or "SlashEffect"

local function sword_get_module()
    if SwordSkin.module then return SwordSkin.module end
    local ok, mod = pcall(function()
        local sh = ReplicatedStorage:FindFirstChild("Shared", true)
        local ri = sh and sh:FindFirstChild("ReplicatedInstances", true)
        local sw = ri and ri:FindFirstChild("Swords", true)
        return sw and require(sw)
    end)
    if ok and mod then SwordSkin.module = mod end
    return SwordSkin.module
end

-- Removido: sword_get_info que usava getconnections/getupvalues (detectável)

local function sword_set()
    if not SwordSkin.enabled or not LocalPlayer.Character then return end
    local mod = sword_get_module(); if not mod then return end
    pcall(function() mod:EquipSwordTo(LocalPlayer.Character, getgenv().swordModel) end)
end

local function sword_update()
    if not SwordSkin.enabled then return end
    local mod = sword_get_module()
    if mod then
        local ok, sw = pcall(function() return mod:GetSword(getgenv().swordFX) end)
        getgenv().slashName = ok and sw and sw.SlashName or "SlashEffect"
    end
    sword_set()
end

local function sword_start()
    if SwordSkin.enabled then return end
    SwordSkin.enabled = true
    if not SwordSkin.conn_loop then
        task.spawn(function()
            while SwordSkin.enabled do
                task.wait(1)
                if SwordSkin.enabled and getgenv().swordModel ~= "" then
                    local c = LocalPlayer.Character
                    if c and LocalPlayer:GetAttribute("CurrentlyEquippedSword") ~= getgenv().swordModel then
                        sword_set()
                    end
                end
            end
        end)
    end
    if LocalPlayer.Character then sword_set() end
end

local function sword_stop()
    SwordSkin.enabled = false
end
getgenv().updateSword = sword_update

-- ============================================
-- GEN VARS
-- ============================================
getgenv().AutoParryMode            = getgenv().AutoParryMode            or "Remote"
getgenv().AutoParryNotify          = getgenv().AutoParryNotify          or false
getgenv().CooldownProtection       = getgenv().CooldownProtection       or false
getgenv().AutoAbility              = getgenv().AutoAbility              or false
getgenv().TriggerbotNotify         = getgenv().TriggerbotNotify         or false
getgenv().HotkeyParryType          = getgenv().HotkeyParryType          or false
getgenv().HotkeyParryTypeNotify    = getgenv().HotkeyParryTypeNotify    or false
getgenv().InfinityNotify           = getgenv().InfinityNotify           or false
getgenv().DribbleNotify            = getgenv().DribbleNotify            or false
getgenv().ManualSpamNotify         = getgenv().ManualSpamNotify         or false
getgenv().ManualSpamCPSEnabled     = getgenv().ManualSpamCPSEnabled     or false
getgenv().ManualSpamCPS            = getgenv().ManualSpamCPS            or 20
getgenv().AutoSpamNotify           = getgenv().AutoSpamNotify           or false
getgenv().AutoSpamMode             = getgenv().AutoSpamMode             or "Remote"
getgenv().AutoSpamAnimationFix     = getgenv().AutoSpamAnimationFix     or false
getgenv().CameraEnabled            = getgenv().CameraEnabled            or false
getgenv().CameraFOV                = getgenv().CameraFOV                or 70
getgenv().FlySpeed                 = getgenv().FlySpeed                 or 50
getgenv().StrafeSpeed              = getgenv().StrafeSpeed              or 36
getgenv().guilibraryVisible        = getgenv().guilibraryVisible        or false
getgenv().BallStats                = getgenv().BallStats                or false
getgenv().Visualiser               = getgenv().Visualiser               or false
getgenv().VisualiserRainbow        = getgenv().VisualiserRainbow        or false
getgenv().VisualiserHue            = getgenv().VisualiserHue            or 0
getgenv().BallTrailEnabled         = getgenv().BallTrailEnabled         or false
getgenv().BallTrailRainbowEnabled  = getgenv().BallTrailRainbowEnabled  or false
getgenv().BallTrailParticleEnabled = getgenv().BallTrailParticleEnabled or false
getgenv().BallTrailGlowEnabled     = getgenv().BallTrailGlowEnabled     or false
getgenv().BallTrailColor           = getgenv().BallTrailColor           or Color3.new(1,1,1)
getgenv().BallTrailHue             = getgenv().BallTrailHue             or 0
getgenv().sound_controller         = getgenv().sound_controller         or false
getgenv().LoopSong                 = getgenv().LoopSong                 or false
getgenv().SoundControllerVolume    = getgenv().SoundControllerVolume    or 3
getgenv().SelectedSound            = getgenv().SelectedSound            or "Eeyuh"
getgenv().AnnouncerText            = getgenv().AnnouncerText            or "discord.gg/HkB97N772p"
getgenv().CustomAnnouncer          = getgenv().CustomAnnouncer          or false
getgenv().No_Render                = getgenv().No_Render                or false
getgenv().HeadlessKorbloxEnabled   = getgenv().HeadlessKorbloxEnabled   or false
getgenv().AbilityESP               = getgenv().AbilityESP               or false
getgenv().AutoPlayDirection            = getgenv().AutoPlayDirection            or 1
getgenv().AutoPlayOffsetFactor         = getgenv().AutoPlayOffsetFactor         or 0.4
getgenv().AutoPlayMovementDuration     = getgenv().AutoPlayMovementDuration     or 0.75
getgenv().AutoPlayGenerationThreshold  = getgenv().AutoPlayGenerationThreshold  or 0.25
getgenv().AutoPlayDoubleJumpPercentage = getgenv().AutoPlayDoubleJumpPercentage or 10
getgenv().AutoPlayDistance             = getgenv().AutoPlayDistance             or 30
getgenv().AutoPlayMultiplierThreshold  = getgenv().AutoPlayMultiplierThreshold  or 70
getgenv().AutoPlayTransversing         = getgenv().AutoPlayTransversing         or 25
getgenv().AutoPlayJumpPercentage       = getgenv().AutoPlayJumpPercentage       or 50

update_divisor()

-- forward declaration: AimbotState é definido mais abaixo, mas o FOV Circle já o referencia
local AimbotState

-- ============================================
-- FOV CIRCLE
-- ============================================
local FOVCircle = {gui = nil, frame = nil, enabled = false, conn = nil}

local function startFOVCircle()
    if not FOVCircle.gui then
        local g = Instance.new("ScreenGui")
        g.Name = "UniverseFOV"; g.ResetOnSpawn = false; g.IgnoreGuiInset = true; g.DisplayOrder = 5; g.Parent = CoreGui
        local frame = Instance.new("Frame")
        frame.AnchorPoint = Vector2.new(0.5,0.5); frame.Position = UDim2.new(0.5,0,0.5,0)
        frame.BackgroundTransparency = 1; frame.Parent = g
        local circle = Instance.new("ImageLabel")
        circle.Size = UDim2.fromScale(1,1); circle.BackgroundTransparency = 1
        circle.Image = "rbxassetid://3570695787"; circle.ImageColor3 = Color3.fromRGB(255,60,60)
        circle.ImageTransparency = 0.4; circle.ScaleType = Enum.ScaleType.Fit; circle.Parent = frame
        FOVCircle.gui = g; FOVCircle.frame = frame
    end
    FOVCircle.gui.Enabled = true
    if FOVCircle.conn then FOVCircle.conn:Disconnect() end
    FOVCircle.conn = RunService.RenderStepped:Connect(function()
        if not FOVCircle.enabled then return end
        FOVCircle.frame.Size = UDim2.fromOffset(AimbotState.fov * 2, AimbotState.fov * 2)
    end)
end

local function stopFOVCircle()
    if FOVCircle.gui then FOVCircle.gui.Enabled = false end
    if FOVCircle.conn then FOVCircle.conn:Disconnect(); FOVCircle.conn = nil end
end

-- ============================================
-- AIMBOT (Nearest + Silent SEM hookmetamethod)
-- ============================================
AimbotState = {
    enabled = false,
    mode = "Nearest",
    targetPart = "Head",
    maxDistance = 500,
    smoothness = 0.6,
    visibleCheck = false,
    teamCheck = true,
    target = nil,
    bindName = "UniverseAimbotNearest",
    flickDuration = 0.04,
    flickHits = 0,
    flickActive = false,
    savedCF = nil,
    fov = 150,
}

local function isEnemy(player)
    if not AimbotState.teamCheck then return true end
    if player.Team and LocalPlayer.Team then return player.Team ~= LocalPlayer.Team end
    return true
end

local function getValidTargets()
    local targets = {}
    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer and player.Character and isEnemy(player) then
            local hum = player.Character:FindFirstChildOfClass("Humanoid")
            local hrp = player.Character:FindFirstChild("HumanoidRootPart")
            if hum and hum.Health > 0 and hrp then
                table.insert(targets, {player = player, character = player.Character, humanoid = hum, hrp = hrp})
            end
        end
    end
    return targets
end

local function getNearestTarget()
    local targets = getValidTargets()
    local myHrp = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    if not myHrp then return nil end
    local best, bestDist = nil, math.huge
    for _, t in ipairs(targets) do
        local part = t.character:FindFirstChild(AimbotState.targetPart)
        if part then
            local d = (t.hrp.Position - myHrp.Position).Magnitude
            if d <= AimbotState.maxDistance and d < bestDist then
                if AimbotState.visibleCheck then
                    local origin = Camera.CFrame.Position
                    local dir = part.Position - origin
                    local rp = RaycastParams.new()
                    rp.FilterDescendantsInstances = {LocalPlayer.Character, Camera}
                    rp.FilterType = Enum.RaycastFilterType.Exclude
                    local result = Workspace:Raycast(origin, dir, rp)
                    if not result or result.Instance:IsDescendantOf(t.character) then
                        bestDist = d; best = t
                    end
                else
                    bestDist = d; best = t
                end
            end
        end
    end
    return best
end

local function aimLoopNearest()
    if not AimbotState.enabled or AimbotState.mode ~= "Nearest" then return end
    if AimbotState.flickActive then return end
    local target = getNearestTarget()
    AimbotState.target = target
    if not target then return end
    local targetPart = target.character:FindFirstChild(AimbotState.targetPart)
    if not targetPart then return end
    if (targetPart.Position - Camera.CFrame.Position).Magnitude < 0.5 then return end
    local camPos = Camera.CFrame.Position
    local targetCF = CFrame.new(camPos, targetPart.Position)
    local alpha = math.clamp(AimbotState.smoothness, 0.05, 1)
    Camera.CFrame = Camera.CFrame:Lerp(targetCF, alpha)
end

local function startNearestAimbot()
    pcall(function() RunService:UnbindFromRenderStep(AimbotState.bindName) end)
    RunService:BindToRenderStep(
        AimbotState.bindName,
        Enum.RenderPriority.Camera.Value + 1,
        aimLoopNearest
    )
end

local function stopNearestAimbot()
    pcall(function() RunService:UnbindFromRenderStep(AimbotState.bindName) end)
end

local function doFlick()
    local target = AimbotState.target
    if not target or not target.character or not LocalPlayer.Character then return end
    local targetPart = target.character:FindFirstChild(AimbotState.targetPart)
    if not targetPart then return end
    AimbotState.flickActive = true
    AimbotState.savedCF = Camera.CFrame
    local camPos = Camera.CFrame.Position
    Camera.CFrame = CFrame.new(camPos, targetPart.Position)
    AimbotState.flickHits += 1
    task.delay(AimbotState.flickDuration, function()
        if AimbotState.savedCF then
            Camera.CFrame = AimbotState.savedCF
            AimbotState.savedCF = nil
        end
        AimbotState.flickActive = false
    end)
end

local flickConn = nil

local function silentTargetLoop()
    if not AimbotState.enabled or AimbotState.mode ~= "Silent" then return end
    AimbotState.target = getNearestTarget()
    -- Silent agora é apenas aim assist SEM hook perigoso de metatable
end

local function startSilentAimbot()
    -- Silent agora é apenas aim assist sem hookmetamethod
    if flickConn then flickConn:Disconnect() end
    flickConn = RunService.RenderStepped:Connect(silentTargetLoop)
    return true
end

local function stopAimbot()
    stopNearestAimbot()
    if flickConn then flickConn:Disconnect(); flickConn = nil end
    AimbotState.target = nil
end

-- ============================================
-- MOVEMENT & UTILS
-- ============================================
local MoveState = {speed = 16, jump = 50, speedOn = false, jumpOn = false, conn = nil}

local function startMoveLoop()
    if MoveState.conn then return end
    MoveState.conn = RunService.Heartbeat:Connect(function()
        local char = LocalPlayer.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        if not hum then return end
        if MoveState.speedOn then hum.WalkSpeed = MoveState.speed end
        if MoveState.jumpOn then hum.JumpPower = MoveState.jump end
    end)
end

local NoclipState = {enabled = false, conn = nil}

local function startNoclip()
    if NoclipState.conn then return end
    NoclipState.conn = RunService.Stepped:Connect(function()
        if not NoclipState.enabled then return end
        local char = LocalPlayer.Character
        if not char then return end
        for _, p in ipairs(char:GetDescendants()) do
            if p:IsA("BasePart") then p.CanCollide = false end
        end
    end)
end

local function stopNoclip()
    if NoclipState.conn then NoclipState.conn:Disconnect(); NoclipState.conn = nil end
end

local FlyState = {enabled = false, speed = 60, gyro = nil, vel = nil, conn = nil}

local function startFly()
    local char = LocalPlayer.Character or LocalPlayer.CharacterAdded:Wait()
    local hrp = char:WaitForChild("HumanoidRootPart")
    local hum = char:WaitForChild("Humanoid")
    local gyro = Instance.new("BodyGyro")
    gyro.P = 90000; gyro.MaxTorque = Vector3.new(9e9,9e9,9e9); gyro.Parent = hrp
    local vel = Instance.new("BodyVelocity")
    vel.Velocity = Vector3.zero; vel.MaxForce = Vector3.new(9e9,9e9,9e9); vel.Parent = hrp
    hum.PlatformStand = true
    FlyState.gyro = gyro; FlyState.vel = vel
    FlyState.conn = RunService.RenderStepped:Connect(function()
        if not FlyState.enabled then return end
        if not gyro.Parent or not vel.Parent then return end
        local cam = Camera.CFrame
        local dir = Vector3.zero
        if UIS:IsKeyDown(Enum.KeyCode.W) then dir += cam.LookVector end
        if UIS:IsKeyDown(Enum.KeyCode.S) then dir -= cam.LookVector end
        if UIS:IsKeyDown(Enum.KeyCode.A) then dir -= cam.RightVector end
        if UIS:IsKeyDown(Enum.KeyCode.D) then dir += cam.RightVector end
        if UIS:IsKeyDown(Enum.KeyCode.E) then dir += Vector3.yAxis end
        if UIS:IsKeyDown(Enum.KeyCode.Q) then dir -= Vector3.yAxis end
        if dir.Magnitude > 0 then dir = dir.Unit end
        vel.Velocity = dir * FlyState.speed
        gyro.CFrame = cam
    end)
end

local function stopFly()
    if FlyState.conn then FlyState.conn:Disconnect(); FlyState.conn = nil end
    if FlyState.gyro then FlyState.gyro:Destroy(); FlyState.gyro = nil end
    if FlyState.vel then FlyState.vel:Destroy(); FlyState.vel = nil end
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if hum then hum.PlatformStand = false end
end

local FullbrightState = {enabled = false, old = {}}

local function startFullbright()
    FullbrightState.old = {FogEnd = Lighting.FogEnd, FogStart = Lighting.FogStart, Ambient = Lighting.Ambient, Brightness = Lighting.Brightness}
    Lighting.FogEnd = 1e9; Lighting.FogStart = 1e9; Lighting.Ambient = Color3.new(1,1,1); Lighting.Brightness = 2.5
end

local function stopFullbright()
    for k, v in pairs(FullbrightState.old) do pcall(function() Lighting[k] = v end) end
end

local IJState = {enabled = false, conn = nil}

local function startIJ()
    if IJState.conn then return end
    IJState.conn = UIS.JumpRequest:Connect(function()
        if not IJState.enabled then return end
        local hum = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
        if hum then hum:ChangeState(Enum.HumanoidStateType.Jumping) end
    end)
end

local function stopIJ()
    if IJState.conn then IJState.conn:Disconnect(); IJState.conn = nil end
end

local function serverHop()
    local ts = game:GetService("TeleportService")
    local http = game:GetService("HttpService")
    pcall(function()
        local url = "https://games.roblox.com/v1/games/" .. game.PlaceId .. "/servers/Public?sortOrder=Asc&limit=100"
        local res = http:JSONDecode(game:HttpGet(url))
        for _, s in ipairs(res.data) do
            if s.playing < s.maxPlayers and s.id ~= game.JobId then
                ts:TeleportToPlaceInstance(game.PlaceId, s.id, LocalPlayer)
                return
            end
        end
    end)
end

-- ============================================
-- GUI (redzlib)
-- ============================================
local IMG = "rbxassetid://111672166073808"
local windows = redzlib:MakeWindow({Title = "Universe Hub", SubTitle = "Blade Ball v2 (Stealth)", SaveFolder = "Universe Hub\\" .. LocalPlayer.Name})

local HomeTab = windows:MakeTab({Title = "Home", Icon = "home"})
HomeTab:AddSection("Welcome To Universe Hub | Blade Ball")
HomeTab:AddSection("Discord Server")
HomeTab:AddDiscordInvite({Title = "Universe Hub", Desc = "Join our Discord community!", Logo = IMG, Invite = "https://discord.gg/HkB97N772p"})
HomeTab:AddSection("Anti-Detect")
HomeTab:AddToggle({Title = "Modo Stealth (Anti-Detect)", Default = true, Flag = "bb_stealth",
    Callback = function(state)
        AntiDetect.Enabled = state
        notify("Stealth", state and "ON" or "OFF", 2, state and "Success" or "Info")
    end})
HomeTab:AddSlider({Title = "Limite de Remotos/s", Min = 5, Max = 60, Default = 12, Flag = "bb_rate_limit",
    Callback = function(v) AntiDetect.RemoteRateLimit = v end})
HomeTab:AddParagraph({
    Title = "Aviso de Segurança",
    Text = "Hooks perigosos (hookmetamethod, getrawmetatable, getgc, debug.getupvalues) foram REMOVIDOS.\nO script agora usa rate limiting e delays aleatórios para reduzir detecção.\nUse por sua conta e risco — prefira contas secundárias."
})

local MainTab = windows:MakeTab({Title = "Main", Icon = "sword"})
MainTab:AddSection("Auto Parry")
MainTab:AddToggle({Title = "Auto Parry", Description = "Parry automático da bola", Default = false, Flag = "AutoParryModule",
    Callback = function(state)
        System.__properties.__autoparry_enabled = state
        if state then
            System.autoparry.start()
            if getgenv().AutoParryNotify then notify("Auto Parry", "Enabled", 2, "Success") end
        else
            System.autoparry.stop()
            if getgenv().AutoParryNotify then notify("Auto Parry", "Disabled", 2, "Error") end
        end
    end})
MainTab:AddDropdown({Title = "Parry Mode", Options = {"Remote", "Keypress"}, Default = "Remote", Flag = "ParryMode",
    Callback = function(v) getgenv().AutoParryMode = (typeof(v) == "table" and v[1]) or v end})
MainTab:AddDropdown({Title = "Mode Curve", Options = System.__config.__curve_names, Default = "Camera", Flag = "ModeCurve",
    Callback = function(v)
        local val = (typeof(v) == "table" and v[1]) or v
        for i, n in ipairs(System.__config.__curve_names) do
            if n == val then System.__properties.__curve_mode = i; break end
        end
    end})
MainTab:AddToggle({Title = "Random Curve", Default = false, Flag = "RandomCurve",
    Callback = function(state)
        if state then
            if System.__properties.__connections.__rc then System.__properties.__connections.__rc:Disconnect() end
            System.__properties.__connections.__rc = RunService.PreSimulation:Connect(function()
                System.__properties.__curve_mode = math.random(1, #System.__config.__curve_names)
            end)
            notify("Random Curve", "ON", 2, "Success")
        else
            if System.__properties.__connections.__rc then
                System.__properties.__connections.__rc:Disconnect()
                System.__properties.__connections.__rc = nil
            end
            notify("Random Curve", "OFF", 2, "Info")
        end
    end})
MainTab:AddSlider({Title = "Parry Accuracy", Min = 1, Max = 50, Default = 50, Flag = "ParryAccuracy",
    Callback = function(v)
        if not System.__properties.__humanizer_enabled then
            System.__properties.__accuracy = v; update_divisor()
        end
    end})
MainTab:AddToggle({Title = "Cooldown Protection", Default = false, Flag = "CooldownProtection",
    Callback = function(s) getgenv().CooldownProtection = s end})
MainTab:AddToggle({Title = "Auto Ability", Default = false, Flag = "AutoAbility",
    Callback = function(s) getgenv().AutoAbility = s end})
MainTab:AddToggle({Title = "Notify", Default = false, Flag = "AutoParryNotify",
    Callback = function(s) getgenv().AutoParryNotify = s end})

MainTab:AddSection("Humanizer")
MainTab:AddToggle({Title = "Enable Humanizer", Default = false, Flag = "HumanizerModule",
    Callback = function(s)
        System.__properties.__humanizer_enabled = s
        if s then pcall(update_randomized_accuracy) end
    end})
MainTab:AddSlider({Title = "Humanizer Min", Min = 1, Max = 50, Default = 1, Flag = "HumanizerMin",
    Callback = function(v) System.__properties.__humanizer_min_accuracy = v end})
MainTab:AddSlider({Title = "Humanizer Max", Min = 1, Max = 50, Default = 50, Flag = "HumanizerMax",
    Callback = function(v) System.__properties.__humanizer_max_accuracy = v end})

MainTab:AddSection("PC Curve Hotkey")
local hotkey_conn
MainTab:AddToggle({Title = "Enable Hotkeys", Description = "Press 1-9 to switch curve mode", Default = false, Flag = "HotkeysModule",
    Callback = function(state)
        getgenv().HotkeyParryType = state
        if state then
            if hotkey_conn then hotkey_conn:Disconnect() end
            hotkey_conn = UIS.InputBegan:Connect(function(input, gpe)
                if gpe or not getgenv().HotkeyParryType then return end
                local map = {
                    [Enum.KeyCode.One]=1,[Enum.KeyCode.Two]=2,[Enum.KeyCode.Three]=3,
                    [Enum.KeyCode.Four]=4,[Enum.KeyCode.Five]=5,[Enum.KeyCode.Six]=6,
                    [Enum.KeyCode.Seven]=7,[Enum.KeyCode.Eight]=8,[Enum.KeyCode.Nine]=9,
                }
                local idx = map[input.KeyCode]; if not idx then return end
                if idx <= #System.__config.__curve_names then
                    System.__properties.__curve_mode = idx
                    if getgenv().HotkeyParryTypeNotify then
                        notify("Curve", System.__config.__curve_names[idx], 1.5, "Info")
                    end
                end
            end)
        else
            if hotkey_conn then hotkey_conn:Disconnect(); hotkey_conn = nil end
        end
    end})
MainTab:AddToggle({Title = "Hotkey Notify", Default = false, Flag = "HotkeyParryTypeNotify",
    Callback = function(s) getgenv().HotkeyParryTypeNotify = s end})

MainTab:AddSection("Triggerbot")
MainTab:AddToggle({Title = "Triggerbot", Default = false, Flag = "TriggerbotModule",
    Callback = function(state)
        System.__properties.__triggerbot_enabled = state
        System.triggerbot.enable(state)
        if getgenv().TriggerbotNotify then
            notify("Triggerbot", state and "Enabled" or "Disabled", 2, state and "Success" or "Error")
        end
    end})
MainTab:AddToggle({Title = "Triggerbot Notify", Default = false, Flag = "TriggerbotNotify",
    Callback = function(s) getgenv().TriggerbotNotify = s end})

local BlatantTab = windows:MakeTab({Title = "Blatant", Icon = "zap"})
BlatantTab:AddSection("Fly")
local FlyStateBlatant = {}
local function stop_fly_blatant()
    if FlyStateBlatant.conn then FlyStateBlatant.conn:Disconnect(); FlyStateBlatant.conn = nil end
    local c = LocalPlayer.Character
    if c then
        local h = c:FindFirstChild("Humanoid"); local hrp = c:FindFirstChild("HumanoidRootPart")
        if h then h.PlatformStand = false end
        if hrp then
            for _, v in ipairs(hrp:GetChildren()) do
                if v:IsA("BodyGyro") or v:IsA("BodyVelocity") then v:Destroy() end
            end
        end
    end
end
local function start_fly_blatant()
    local c = LocalPlayer.Character or LocalPlayer.CharacterAdded:Wait()
    local hrp = c:WaitForChild("HumanoidRootPart"); local h = c:WaitForChild("Humanoid")
    local gyro = Instance.new("BodyGyro"); gyro.P = 90000; gyro.MaxTorque = Vector3.new(9e9,9e9,9e9); gyro.Parent = hrp
    local vel = Instance.new("BodyVelocity"); vel.Velocity = Vector3.zero; vel.MaxForce = Vector3.new(9e9,9e9,9e9); vel.Parent = hrp
    h.PlatformStand = true
    FlyStateBlatant.conn = RunService.RenderStepped:Connect(function()
        if not getgenv().FlyEnabled then return end
        local cam = workspace.CurrentCamera.CFrame; local dir = Vector3.zero
        if UIS:IsKeyDown(Enum.KeyCode.W) then dir += cam.LookVector end
        if UIS:IsKeyDown(Enum.KeyCode.S) then dir -= cam.LookVector end
        if UIS:IsKeyDown(Enum.KeyCode.A) then dir -= cam.RightVector end
        if UIS:IsKeyDown(Enum.KeyCode.D) then dir += cam.RightVector end
        if UIS:IsKeyDown(Enum.KeyCode.E) then dir += Vector3.yAxis end
        if UIS:IsKeyDown(Enum.KeyCode.Q) then dir -= Vector3.yAxis end
        if dir.Magnitude > 0 then dir = dir.Unit end
        vel.Velocity = dir * (getgenv().FlySpeed or 50)
        gyro.CFrame = cam
    end)
end
BlatantTab:AddToggle({Title = "Fly", Default = false, Flag = "Fly",
    Callback = function(s) getgenv().FlyEnabled = s; if s then start_fly_blatant() else stop_fly_blatant() end end})
BlatantTab:AddSlider({Title = "Fly Speed", Min = 10, Max = 200, Default = 50, Flag = "Fly_Speed",
    Callback = function(v) getgenv().FlySpeed = v end})

BlatantTab:AddSection("Character Speed")
BlatantTab:AddToggle({Title = "Character Speed", Default = false, Flag = "Strafe",
    Callback = function(state)
        if state then
            if getgenv().StrafeConnection then getgenv().StrafeConnection:Disconnect() end
            getgenv().StrafeConnection = RunService.PreSimulation:Connect(function()
                local c = LocalPlayer.Character; local h = c and c:FindFirstChildOfClass("Humanoid")
                if h then h.WalkSpeed = getgenv().StrafeSpeed or 36 end
            end)
        else
            local c = LocalPlayer.Character; local h = c and c:FindFirstChildOfClass("Humanoid")
            if h then h.WalkSpeed = 36 end
            if getgenv().StrafeConnection then getgenv().StrafeConnection:Disconnect(); getgenv().StrafeConnection = nil end
        end
    end})
BlatantTab:AddSlider({Title = "Speed Value", Min = 36, Max = 200, Default = 36, Flag = "Strafe_Speed",
    Callback = function(v) getgenv().StrafeSpeed = v end})

local SpamTab = windows:MakeTab({Title = "Spam", Icon = "repeat"})
SpamTab:AddSection("Manual Spam")
SpamTab:AddToggle({Title = "Manual Spam", Default = false, Flag = "Manual_Spam_Parry",
    Callback = function(state)
        if getgenv().ManualSpamNotify then
            notify("Manual Spam", state and "Enabled" or "Disabled", 2, state and "Success" or "Error")
        end
        if state then System.manual_spam.start() else System.manual_spam.stop() end
    end})
SpamTab:AddToggle({Title = "Enable CPS", Default = false, Flag = "Manual_Spam_CPS_Enabled",
    Callback = function(s) getgenv().ManualSpamCPSEnabled = s end})
SpamTab:AddSlider({Title = "CPS", Min = 1, Max = 2000, Default = 20, Flag = "Manual_Spam_CPS",
    Callback = function(v) getgenv().ManualSpamCPS = v end})
SpamTab:AddToggle({Title = "Notify", Default = false, Flag = "Manual_Spam_Parry_Notify",
    Callback = function(s) getgenv().ManualSpamNotify = s end})

SpamTab:AddSection("Auto Spam")
SpamTab:AddToggle({Title = "Auto Spam", Default = false, Flag = "AutoSpamModule",
    Callback = function(state)
        if state then
            System.auto_spam.start()
            if getgenv().AutoSpamNotify then notify("Auto Spam", "Enabled", 2, "Success") end
        else
            System.auto_spam.stop()
            if getgenv().AutoSpamNotify then notify("Auto Spam", "Disabled", 2, "Error") end
        end
    end})
SpamTab:AddToggle({Title = "Notify", Default = false, Flag = "AutoSpamNotify",
    Callback = function(s) getgenv().AutoSpamNotify = s end})
SpamTab:AddDropdown({Title = "Mode", Options = {"Remote", "Keypress"}, Default = "Remote", Flag = "AutoSpamMode",
    Callback = function(v) getgenv().AutoSpamMode = (typeof(v) == "table" and v[1]) or v end})
SpamTab:AddToggle({Title = "Animation Fix", Default = false, Flag = "AutoSpamAnimationFix",
    Callback = function(s) getgenv().AutoSpamAnimationFix = s end})
SpamTab:AddSlider({Title = "Parry Threshold", Min = 1, Max = 3, Default = 1, Flag = "ParryThreshold",
    Callback = function(v) System.__properties.__spam_threshold = v end})

local DetectionTab = windows:MakeTab({Title = "Detection", Icon = "shield"})
DetectionTab:AddSection("Ball Detections")
DetectionTab:AddToggle({Title = "Infinity Detection", Default = false, Flag = "InfinityModule",
    Callback = function(s)
        System.__config.__detections.__infinity = s
        if getgenv().InfinityNotify then notify("Infinity", s and "ON" or "OFF", 2, s and "Success" or "Error") end
    end})
DetectionTab:AddToggle({Title = "Infinity Notify", Default = false, Flag = "InfinityNotify",
    Callback = function(s) getgenv().InfinityNotify = s end})
DetectionTab:AddToggle({Title = "Death Slash Detection", Default = false, Flag = "DeathSlashModule",
    Callback = function(s) System.__config.__detections.__deathslash = s end})
DetectionTab:AddToggle({Title = "Time Hole Detection", Default = false, Flag = "TimeHoleModule",
    Callback = function(s) System.__config.__detections.__timehole = s end})
DetectionTab:AddToggle({Title = "Slashes Of Fury Detection", Default = false, Flag = "SlashesModule",
    Callback = function(s) System.__config.__detections.__slashesoffury = s end})
DetectionTab:AddSlider({Title = "Parry Delay (Fury)", Min = 0.05, Max = 0.25, Default = 0.05, Flag = "ParryDelay",
    Callback = function(v) parryDelay = v end})
DetectionTab:AddSlider({Title = "Max Parry (Fury)", Min = 1, Max = 36, Default = 36, Flag = "MaxParryCount",
    Callback = function(v) maxParryCount = v end})
DetectionTab:AddToggle({Title = "Dribble Detection", Default = false, Flag = "DribbleDetectionModule",
    Callback = function(s)
        getgenv().DribbleDetection = s; System.__config.__detections.__dribble = s
        if getgenv().DribbleNotify then notify("Dribble", s and "ON" or "OFF", 2, s and "Success" or "Error") end
    end})
DetectionTab:AddToggle({Title = "Dribble Notify", Default = false, Flag = "DribbleNotify",
    Callback = function(s) getgenv().DribbleNotify = s end})
DetectionTab:AddToggle({Title = "Anti-Phantom", Default = false, Flag = "PhantomModule",
    Callback = function(s) System.__config.__detections.__phantom = s end})

DetectionTab:AddSection("Staff Detection")
local GROUP_ID = 12836673; local MIN_RANK = 10
local modActionMode = "Notification"; local modMonitorConnection = nil; local detectedMods = {}
local function getPlayerRank(p)
    local ok, r = pcall(function() return p:GetRankInGroup(GROUP_ID) end); return ok and r or 0
end
local function showModNotification(player)
    local n = Instance.new("ScreenGui"); n.Name = "UniverseModNotif"; n.ResetOnSpawn = false; n.Parent = CoreGui
    local f = Instance.new("Frame"); f.Size = UDim2.new(0,350,0,60); f.Position = UDim2.new(0.5,-175,0.2,0)
    f.BackgroundColor3 = Color3.fromRGB(200,50,50); f.BackgroundTransparency = 0.15; f.BorderSizePixel = 0; f.Parent = n
    local t = Instance.new("TextLabel"); t.Size = UDim2.new(1,0,1,0); t.BackgroundTransparency = 1
    t.Text = "! Staff Joined: " .. player.Name; t.TextColor3 = Color3.new(1,1,1)
    t.TextSize = 18; t.Font = Enum.Font.GothamBold; t.Parent = f
    task.delay(5, function() if n.Parent then n:Destroy() end end)
end
local function checkModPlayers()
    for _, p in pairs(Players:GetPlayers()) do
        if p ~= LocalPlayer and not detectedMods[p.UserId] then
            if getPlayerRank(p) >= MIN_RANK then
                detectedMods[p.UserId] = true
                if modActionMode == "Notification" then showModNotification(p) end
            end
        end
    end
end

notify("Universe Hub", "Blade Ball (Stealth) loaded", 3, "Success")
print("[Universe Hub] Blade ball stealth loader loaded.")

return redzlib