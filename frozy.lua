-- Frozy Hub | Fated Realms
-- Made by @p3py

local _FZ = {}
repeat task.wait() until game:IsLoaded() and game:GetService("Players").LocalPlayer

if _G.FROZY_FR_LOADED and getgenv and getgenv().FrozyFR_Ready then
    return
end
_G.FROZY_FR_LOADED = true
if getgenv then getgenv().FrozyFR_Loaded = true end

local Players             = game:GetService("Players")
local RunService          = game:GetService("RunService")
local VirtualUser         = game:GetService("VirtualUser")
local VirtualInputManager = game:GetService("VirtualInputManager")
local UserInputService    = game:GetService("UserInputService")
local ReplicatedStorage   = game:GetService("ReplicatedStorage")
local HttpService         = game:GetService("HttpService")
local LocalPlayer         = Players.LocalPlayer

print("[Frozy Hub] starting...")

-- =========================================================
-- WindUI load with fallbacks (same pattern as AutoBounty)
-- =========================================================
local WindUI
local uiURLs = {
    "https://github.com/Footagesus/WindUI/releases/latest/download/main.lua",
    "https://raw.githubusercontent.com/Footagesus/WindUI/main/dist/main.lua",
}
for _, url in ipairs(uiURLs) do
    local ok, result = pcall(function()
        local src = game:HttpGet(url)
        local fn, err = loadstring(src)
        if not fn then error("compile: " .. tostring(err), 0) end
        return fn()
    end)
    if ok and type(result) == "table" and type(result.CreateWindow) == "function" then
        WindUI = result
        print("[Frozy Hub] WindUI loaded from " .. url)
        break
    end
    warn("[Frozy Hub] UI failed from " .. url .. ": " .. tostring(result))
end
if not WindUI then
    if getgenv then
        getgenv().FrozyFR_Loaded = nil
        getgenv().FrozyFR_Ready = nil
    end
    _G.FROZY_FR_LOADED = nil
    warn("[Frozy Hub] WindUI failed all URLs. Enable HTTP in Delta settings.")
    return
end

-- =========================================================
-- Window + tabs
-- =========================================================
local Window = WindUI:CreateWindow({
    Title = "Frozy Hub | Fated Realms",
    Author = "@p3py · discord.gg/frozy",
    Folder = "FrozyFR",
    Size = UDim2.fromOffset(640, 520),
    Theme = "Dark",
    HideSearchBar = true,
    OpenButton = {
        Title = "Frozy Hub",
        Enabled = true,
        Draggable = true,
        Color = ColorSequence.new(Color3.fromHex("#FF4444"), Color3.fromHex("#FF8800")),
    },
})
print("[Frozy Hub] window created")

local Tabs = {
    Aura   = Window:Tab({ Title = "Kill Aura" }),
    ESP    = Window:Tab({ Title = "ESP" }),
    Farm   = Window:Tab({ Title = "Auto Farm" }),
    Safety = Window:Tab({ Title = "Safety" }),
    Info   = Window:Tab({ Title = "Info" }),
}

-- =========================================================
-- CONFIG
-- =========================================================
local Config = {
    KillAura = false, KillRange = 22, HoverHeight = 8,
    TargetPlayers = true, TargetNPCs = true,
    AttackInterval = 0.1, AbilitySpam = true, AbilityInterval = 0.8,
    PriorityAlpha = true, AdaptiveRate = true,
    EspLoot = false, EspOres = false, EspTrees = false, EspBushes = false, EspBosses = false,
    EspRange = 2000,
    FarmMode = "Ore", AutoFarm = false, FarmRange = 1500,
    SmartOre = true, AutoPickaxe = true,
    SafeTP = false, SafeHP = 25,
    AutoEat = false, EatHP = 45,
    Noclip = false, BossAlert = false, AutoLoot = false,
    PvPEscape = true, PvPEscapeRange = 80, PvPEscapeHP = 70,
}

-- =========================================================
-- KEYWORDS
-- =========================================================
local ORE_WORDS    = {"deposit","ore","mineral","meteor","copper","iron","gold","ebony","starveil","sunlit","stone","rock","crystal"}
local TREE_WORDS   = {"tree","darkwood","glowing tree","glowing","fir","log","oak","pine"}
local BUSH_WORDS   = {"bush","herb","fiber","plant"}
local LOOT_WORDS   = {"loot","drop","coin","gem","chest","bag","crate","pickup","relic","rune","scroll","grimoire","shard","essence","trophy"}
local BOSS_WORDS   = {"alpha","boss","leviathan","rooster","serpent","warlord","titan"}
local ANIMAL_WORDS = {"hog","wolf","crocodile","crab","turtle","drake","boar","deer","rabbit","bear","beast","animal"}
local FOOD_WORDS   = {"bandage","food","meat","bread","berry","stew","potion","ration","cooked","raw","apple","fish"}
local PICKAXE_TIERS = {"stone","copper","iron","gold","ebony","starveil","sunlit"}
local PICKAXE_TIER_NAMES = {"None","Stone","Copper","Iron","Gold","Ebony","Starveil","Sunlit"}

-- =========================================================
-- STATE
-- =========================================================
local unloaded = false
local auraRun, farmRun, scanId = 0, 0, 0
local noclipConn, espObjects = nil, {}
local lastSafeTP, lastAbilityAt, lastLootAt = 0, 0, 0
local lastPos, lastPosTime = Vector3.zero, os.clock()
local cachedPickaxe, cachedPickaxeAt = 0, 0

local Entities = { Enemies={}, Bosses={}, Ores={}, Trees={}, Bushes={}, Loot={}, Animals={}, PlayerChars={} }
local TrackedFolders = { Enemies=nil, Bosses=nil, Ores=nil, Trees=nil, Bushes=nil, Loot=nil }
local Detected = { SafePos = Vector3.new(0,100,0), SafePosSet = false, AttackRemote = nil, ConsumeRemote = nil, HarvestRemote = nil, LastScan = 0, LastScanMs = 0 }

-- =========================================================
-- HELPERS
-- =========================================================
local function containsAny(name, words)
    local lower = string.lower(name)
    for _, w in ipairs(words) do
        if string.find(lower, w, 1, true) then return true end
    end
    return false
end

local function refreshPlayerChars()
    local chars = {}
    for _, pl in ipairs(Players:GetPlayers()) do
        if pl.Character then chars[pl.Character] = true end
    end
    Entities.PlayerChars = chars
end

local function getModelPart(model)
    if model:IsA("BasePart") then return model end
    if model:IsA("Model") then
        return model.PrimaryPart or model:FindFirstChild("HumanoidRootPart") or model:FindFirstChildWhichIsA("BasePart")
    end
end

local function getRoot()
    local c = LocalPlayer.Character
    if not c then return nil end
    local h = c:FindFirstChildOfClass("Humanoid")
    local r = c:FindFirstChild("HumanoidRootPart")
    if h and r and h.Health > 0 then return r, h, c end
end

local function jitter(base, variance)
    return base + (math.random() * 2 - 1) * variance
end

local function vclick()
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:Button1Down(Vector2.new(0, 0))
        task.wait(0.02)
        VirtualUser:Button1Up(Vector2.new(0, 0))
    end)
end

local function swing()
    local c = LocalPlayer.Character
    if not c then return end
    local tool = c:FindFirstChildOfClass("Tool")
    if tool then pcall(function() tool:Activate() end) end
    vclick()
end

local function fireRemote(remote, ...)
    if not remote then return false end
    return pcall(function()
        if remote:IsA("RemoteFunction") then remote:InvokeServer(...)
        elseif remote:IsA("RemoteEvent") then remote:FireServer(...) end
    end)
end

local function findRemote(nameList)
    local set = {}
    for _, n in ipairs(nameList) do set[n] = true end
    for _, d in ipairs(ReplicatedStorage:GetDescendants()) do
        if (d:IsA("RemoteEvent") or d:IsA("RemoteFunction")) and set[string.lower(d.Name)] then
            return d
        end
    end
end

local function resolveRemotes()
    Detected.AttackRemote  = Detected.AttackRemote  or findRemote({"attack","combat","melee","hit","strike"})
    Detected.ConsumeRemote = Detected.ConsumeRemote or findRemote({"consume","eat","useitem","use"})
    Detected.HarvestRemote = Detected.HarvestRemote or findRemote({"harvest","mine","chop","gather","interact"})
end

-- =========================================================
-- SCAN / CLASSIFY
-- =========================================================
local terrain = workspace:FindFirstChildOfClass("Terrain")

local function classify(inst)
    if inst:IsA("Model") and not Entities.PlayerChars[inst] then
        local hum = inst:FindFirstChildOfClass("Humanoid")
        local hrp = inst:FindFirstChild("HumanoidRootPart")
        if hum and hrp then
            local isBoss = hum.MaxHealth >= 500 or inst:GetAttribute("Boss") == true or containsAny(inst.Name, BOSS_WORDS)
            return isBoss and "Bosses" or "Enemies"
        end
        if containsAny(inst.Name, ORE_WORDS) and getModelPart(inst) then return "Ores" end
        if containsAny(inst.Name, TREE_WORDS) and getModelPart(inst) then return "Trees" end
        if containsAny(inst.Name, BUSH_WORDS) and getModelPart(inst) then return "Bushes" end
        if containsAny(inst.Name, LOOT_WORDS) and getModelPart(inst) then return "Loot" end
    elseif inst:IsA("BasePart") then
        if containsAny(inst.Name, ORE_WORDS) then return "Ores" end
        if containsAny(inst.Name, TREE_WORDS) then return "Trees" end
        if containsAny(inst.Name, BUSH_WORDS) then return "Bushes" end
        if containsAny(inst.Name, LOOT_WORDS) then return "Loot" end
    end
end

local function fullScan()
    refreshPlayerChars()
    for k in pairs(Entities) do
        if k ~= "PlayerChars" then Entities[k] = {} end
    end
    for _, d in ipairs(workspace:GetDescendants()) do
        if terrain and d:IsDescendantOf(terrain) then continue end
        local k = classify(d)
        if k then
            table.insert(Entities[k], d)
            if containsAny(d.Name, ANIMAL_WORDS) then table.insert(Entities.Animals, d) end
        end
    end
end

local function scanWorkspace(force)
    if unloaded then return end
    local now = os.clock()
    if not force and now - Detected.LastScan < 3 then return end
    Detected.LastScan = now
    local t0 = os.clock()
    fullScan()

    if not Detected.SafePosSet then
        local spawn = workspace:FindFirstChildOfClass("SpawnLocation")
        if spawn then
            Detected.SafePos = spawn.Position
            Detected.SafePosSet = true
        else
            local root = getRoot()
            if root and root.Position.Y > 0 then
                Detected.SafePos = root.Position
                Detected.SafePosSet = true
            end
        end
    end
    resolveRemotes()
    Detected.LastScanMs = (os.clock() - t0) * 1000
end

-- =========================================================
-- ESP
-- =========================================================
local function clearEspKind(kind)
    for inst, obj in pairs(espObjects) do
        if kind == nil or obj.kind == kind then
            pcall(function() obj.gui:Destroy() obj.hl:Destroy() end)
            espObjects[inst] = nil
        end
    end
end

local function addEsp(inst, kind, text, color)
    local ex = espObjects[inst]
    if ex then
        if ex.label then ex.label.Text = text end
        return
    end
    local adornee = getModelPart(inst)
    if not adornee then return end

    local g = Instance.new("BillboardGui")
    g.AlwaysOnTop = true
    g.Size = UDim2.fromOffset(150, 26)
    g.StudsOffset = Vector3.new(0, 3, 0)
    g.Adornee = adornee

    local l = Instance.new("TextLabel")
    l.Size = UDim2.fromScale(1, 1)
    l.BackgroundTransparency = 1
    l.Text = text
    l.TextColor3 = color
    l.TextStrokeTransparency = 0
    l.Font = Enum.Font.GothamBold
    l.TextSize = 13
    l.Parent = g

    local h = Instance.new("Highlight")
    h.FillColor = color
    h.FillTransparency = 0.65
    h.Adornee = inst:IsA("Model") and inst or adornee

    local parent = (gethui and gethui()) or LocalPlayer:WaitForChild("PlayerGui")
    g.Parent = parent
    h.Parent = parent
    espObjects[inst] = { gui=g, hl=h, label=l, kind=kind }
end

local function espTick()
    scanWorkspace()
    local root = getRoot()
    local origin = root and root.Position or Vector3.zero

    local function process(list, kind, color, labelFn)
        local live = {}
        for _, d in ipairs(list) do
            local p = getModelPart(d)
            if p and d.Parent then
                local dist = (p.Position - origin).Magnitude
                if dist <= Config.EspRange then
                    live[d] = true
                    addEsp(d, kind, labelFn(d, dist), color)
                end
            end
        end
        for inst, obj in pairs(espObjects) do
            if obj.kind == kind and not live[inst] then
                pcall(function() obj.gui:Destroy() obj.hl:Destroy() end)
                espObjects[inst] = nil
            end
        end
    end

    if Config.EspLoot then process(Entities.Loot,"loot",Color3.fromRGB(255,215,0), function(d,dist) return string.format("%s [%dm]", d.Name, math.floor(dist)) end)
    else clearEspKind("loot") end
    if Config.EspOres then process(Entities.Ores,"ore",Color3.fromRGB(90,200,255), function(d,dist) return string.format("%s [%dm]", d.Name, math.floor(dist)) end)
    else clearEspKind("ore") end
    if Config.EspTrees then process(Entities.Trees,"tree",Color3.fromRGB(120,220,120), function(d,dist) return string.format("%s [%dm]", d.Name, math.floor(dist)) end)
    else clearEspKind("tree") end
    if Config.EspBushes then process(Entities.Bushes,"bush",Color3.fromRGB(190,240,140), function(d,dist) return string.format("%s [%dm]", d.Name, math.floor(dist)) end)
    else clearEspKind("bush") end
    if Config.EspBosses then process(Entities.Bosses,"boss",Color3.fromRGB(255,80,80), function(d,dist) return string.format("ALPHA: %s [%dm]", d.Name, math.floor(dist)) end)
    else clearEspKind("boss") end
end

-- =========================================================
-- PICKAXE
-- =========================================================
local function isPickaxe(tool)
    if not tool:IsA("Tool") then return false end
    local tt = tool.ToolTip
    if tt and string.find(string.lower(tt), "pick", 1, true) then return true end
    local nm = string.lower(tool.Name)
    return string.find(nm,"pick",1,true) ~= nil or string.find(nm,"axe",1,true) ~= nil
end

local function pickaxeTierOf(tool)
    if not isPickaxe(tool) then return 0 end
    local nm = string.lower(tool.Name)
    for i, tier in ipairs(PICKAXE_TIERS) do
        if string.find(nm, tier, 1, true) then return i end
    end
    return 0
end

local function getPickaxeLevel()
    local now = os.clock()
    if now - cachedPickaxeAt < 5 then return cachedPickaxe end
    cachedPickaxeAt = now
    local best = 0
    for _, c in ipairs({LocalPlayer:FindFirstChild("Backpack"), LocalPlayer.Character}) do
        if c then for _, t in ipairs(c:GetChildren()) do
            local tier = pickaxeTierOf(t)
            if tier > best then best = tier end
        end end
    end
    cachedPickaxe = best
    return best
end

local function equipBestPickaxe()
    local char = LocalPlayer.Character
    if not char then return false end
    local curTool = char:FindFirstChildOfClass("Tool")
    local curTier = curTool and pickaxeTierOf(curTool) or 0
    local best, bestTier = nil, 0
    for _, c in ipairs({LocalPlayer:FindFirstChild("Backpack"), char}) do
        if c then for _, t in ipairs(c:GetChildren()) do
            local tier = pickaxeTierOf(t)
            if tier > bestTier then best, bestTier = t, tier end
        end end
    end
    if best and bestTier > curTier then
        local hum = char:FindFirstChildOfClass("Humanoid")
        if hum then pcall(function() hum:EquipTool(best) end) return true end
    end
    return false
end

local function oreAllowed(node)
    if not Config.SmartOre then return true end
    local lvl = getPickaxeLevel()
    if lvl <= 0 then return true end
    local nm = string.lower(node.Name)
    for i, tier in ipairs(PICKAXE_TIERS) do
        if string.find(nm, tier, 1, true) then return i <= lvl + 1 end
    end
    return true
end

-- =========================================================
-- COMBAT
-- =========================================================
local function nearestEnemyByPriority(origin, range)
    local best, bestScore = nil, math.huge
    for _, list in ipairs({Entities.Bosses, Entities.Enemies}) do
        for _, m in ipairs(list) do
            local hum = m:FindFirstChildOfClass("Humanoid")
            local hrp = m:FindFirstChild("HumanoidRootPart")
            if hum and hrp and hum.Health > 0 then
                local dist = (hrp.Position - origin).Magnitude
                if dist <= range then
                    local score = dist
                    if Config.PriorityAlpha and containsAny(m.Name, BOSS_WORDS) then score -= 1000 end
                    if Config.AdaptiveRate and hum.Health/hum.MaxHealth <= 0.3 then score -= 100 end
                    if score < bestScore then best, bestScore = m, score end
                end
            end
        end
    end
    if Config.TargetPlayers then
        for _, pl in ipairs(Players:GetPlayers()) do
            if pl ~= LocalPlayer and pl.Character then
                local hrp = pl.Character:FindFirstChild("HumanoidRootPart")
                local hum = pl.Character:FindFirstChildOfClass("Humanoid")
                if hrp and hum and hum.Health > 0 then
                    local dist = (hrp.Position - origin).Magnitude
                    if dist <= range then
                        local score = dist + 50
                        if score < bestScore then best, bestScore = pl.Character, score end
                    end
                end
            end
        end
    end
    return best
end

local function attackTick(target, root, char, hoverOverride)
    local tHrp = target:FindFirstChild("HumanoidRootPart")
    local tHum = target:FindFirstChildOfClass("Humanoid")
    if not (tHrp and tHum) or tHum.Health <= 0 then return end

    local hover = hoverOverride or Config.HoverHeight
    local pos = tHrp.Position + Vector3.new(0, hover, 0)
    local look = Vector3.new(tHrp.Position.X, pos.Y, tHrp.Position.Z)
    root.CFrame = (look - pos).Magnitude > 0.1 and CFrame.lookAt(pos, look) or CFrame.new(pos)
    pcall(function()
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
    end)

    if Detected.AttackRemote then
        pcall(function()
            if Detected.AttackRemote:IsA("RemoteEvent") then Detected.AttackRemote:FireServer(target)
            else Detected.AttackRemote:InvokeServer(target) end
        end)
    end
    swing()
    if Config.AbilitySpam and os.clock() - lastAbilityAt > jitter(Config.AbilityInterval, 0.2) then
        lastAbilityAt = os.clock()
        for _, key in ipairs({"Q","F","R"}) do
            pcall(function()
                VirtualInputManager:SendKeyEvent(true, key, false, game)
                VirtualInputManager:SendKeyEvent(false, key, false, game)
            end)
        end
    end
end

-- =========================================================
-- FARM helpers
-- =========================================================
local function nearestFromList(list, origin, range, filterFn)
    local best, bestDist = nil, range
    for _, d in ipairs(list) do
        local p = getModelPart(d)
        if p and d.Parent and (not filterFn or filterFn(d)) then
            local dist = (p.Position - origin).Magnitude
            if dist < bestDist then best, bestDist = d, dist end
        end
    end
    return best
end

local function interact(inst)
    local prompt = inst:FindFirstChildWhichIsA("ProximityPrompt", true)
    if prompt and fireproximityprompt then pcall(fireproximityprompt, prompt) return true end
    local cd = inst:FindFirstChildWhichIsA("ClickDetector", true)
    if cd and fireclickdetector then pcall(fireclickdetector, cd) return true end
    if Detected.HarvestRemote then return fireRemote(Detected.HarvestRemote, inst) end
    return false
end

-- =========================================================
-- SAFETY
-- =========================================================
local function useConsumable()
    local char = LocalPlayer.Character
    if not char then return false end
    local hum = char:FindFirstChildOfClass("Humanoid")
    for _, c in ipairs({char, LocalPlayer:FindFirstChild("Backpack")}) do
        if c then for _, t in ipairs(c:GetChildren()) do
            if t:IsA("Tool") and containsAny(t.Name, FOOD_WORDS) then
                if c ~= char and hum then pcall(function() hum:EquipTool(t) end) end
                pcall(function() t:Activate() end)
                return true
            end
        end end
    end
    return false
end

local function safeTeleport()
    local root = getRoot()
    if not root or not Detected.SafePosSet then return false end
    local now = os.clock()
    if now - lastSafeTP < 3 then return false end
    lastSafeTP = now
    root.CFrame = CFrame.new(Detected.SafePos)
    pcall(function()
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
    end)
    return true
end

local function pvpDanger()
    if not Config.PvPEscape then return false end
    local root, hum = getRoot()
    if not root or not hum then return false end
    local pct = hum.Health / hum.MaxHealth
    if pct > (Config.PvPEscapeHP / 100) and Config.TargetPlayers then return false end
    for _, pl in ipairs(Players:GetPlayers()) do
        if pl ~= LocalPlayer and pl.Character then
            local hrp = pl.Character:FindFirstChild("HumanoidRootPart")
            local ph = pl.Character:FindFirstChildOfClass("Humanoid")
            if hrp and ph and ph.Health > 0 and (hrp.Position - root.Position).Magnitude <= Config.PvPEscapeRange then
                return true
            end
        end
    end
    return false
end

-- =========================================================
-- LOOPS
-- =========================================================
local function killAuraLoop(myRun)
    while myRun == auraRun and Config.KillAura and not unloaded do
        if os.clock() - lastSafeTP < 2 then task.wait(0.1) continue end
        if pvpDanger() then safeTeleport() task.wait(0.5) continue end
        scanWorkspace()
        local root, hum, char = getRoot()
        if not root then task.wait(0.5) continue end
        local target = nearestEnemyByPriority(root.Position, Config.KillRange)
        if target then
            local tHum = target:FindFirstChildOfClass("Humanoid")
            if tHum and tHum.Health > 0 then
                attackTick(target, root, char)
                task.wait(jitter(Config.AttackInterval, 0.02))
            else task.wait(0.15) end
        else task.wait(0.15) end
    end
end

local function farmLoop(myRun)
    while myRun == farmRun and Config.AutoFarm and not unloaded do
        if os.clock() - lastSafeTP < 2 then task.wait(0.1) continue end
        scanWorkspace()
        local root = getRoot()
        if not root then task.wait(0.5) continue end

        if Config.FarmMode == "Boss" then
            local boss = nearestFromList(Entities.Bosses, root.Position, Config.FarmRange)
            if boss then
                local bHrp = boss:FindFirstChild("HumanoidRootPart")
                local bHum = boss:FindFirstChildOfClass("Humanoid")
                if bHrp and bHum and bHum.Health > 0 then
                    attackTick(boss, root, LocalPlayer.Character, math.min(Config.HoverHeight, 4))
                    task.wait(Config.AttackInterval)
                end
            else task.wait(1) end
            continue
        end

        local list, filterFn
        if Config.FarmMode == "Ore" then list, filterFn = Entities.Ores, oreAllowed
        elseif Config.FarmMode == "Tree" then list = Entities.Trees
        elseif Config.FarmMode == "Bush" then list = Entities.Bushes
        elseif Config.FarmMode == "Loot" then list = Entities.Loot
        elseif Config.FarmMode == "Animal" then list = Entities.Animals end

        local target = list and nearestFromList(list, root.Position, Config.FarmRange, filterFn)
        if target then
            if Config.FarmMode == "Ore" and Config.AutoPickaxe then equipBestPickaxe() end
            local p = getModelPart(target)
            if p then
                root.CFrame = CFrame.new(p.Position + Vector3.new(0, 4, 0))
                task.wait(0.25)
                if not interact(target) then swing() end
                task.wait(0.4)
            end
        else task.wait(1) end
    end
end

local function safetyLoop()
    while not unloaded do
        local root, hum = getRoot()
        if hum and hum.MaxHealth > 0 then
            local pct = (hum.Health / hum.MaxHealth) * 100
            if Config.SafeTP and pct <= Config.SafeHP then safeTeleport() end
            if Config.AutoEat and pct <= Config.EatHP then useConsumable() end
        end
        task.wait(0.25)
    end
end

local function espLoop()
    while not unloaded do
        pcall(espTick)
        task.wait(1)
    end
end

local function autoLootLoop()
    while not unloaded do
        if Config.AutoLoot then
            local root = getRoot()
            if root and os.clock() - lastLootAt > 0.2 then
                lastLootAt = os.clock()
                local loot = nearestFromList(Entities.Loot, root.Position, 50)
                if loot then
                    local p = getModelPart(loot)
                    if p then root.CFrame = CFrame.new(p.Position + Vector3.new(0, 3, 0)) end
                end
            end
        end
        task.wait(0.3)
    end
end

-- =========================================================
-- UI WIDGETS
-- =========================================================
Tabs.Aura:Section({ Title = "Kill Aura" })
Tabs.Aura:Toggle({
    Title = "Enable Kill Aura", Value = false,
    Callback = function(v)
        Config.KillAura = v
        auraRun += 1
        if v then local myRun = auraRun task.spawn(function() killAuraLoop(myRun) end) end
    end,
})
Tabs.Aura:Slider({ Title = "Kill Range (studs)", Min = 5, Max = 60, Value = 22, Callback = function(v) Config.KillRange = v end })
Tabs.Aura:Slider({ Title = "Hover Height", Min = 2, Max = 30, Value = 8, Callback = function(v) Config.HoverHeight = v end })
Tabs.Aura:Toggle({ Title = "Target NPCs", Value = true, Callback = function(v) Config.TargetNPCs = v end })
Tabs.Aura:Toggle({ Title = "Target Players", Value = true, Callback = function(v) Config.TargetPlayers = v end })
Tabs.Aura:Slider({ Title = "Attack Interval", Min = 0.05, Max = 0.5, Value = 0.1, Callback = function(v) Config.AttackInterval = v end })
Tabs.Aura:Toggle({ Title = "Ability Spam (Q F R)", Value = true, Callback = function(v) Config.AbilitySpam = v end })
Tabs.Aura:Slider({ Title = "Ability Interval", Min = 0.3, Max = 3, Value = 0.8, Callback = function(v) Config.AbilityInterval = v end })
Tabs.Aura:Toggle({ Title = "Priority Targeting", Value = true, Callback = function(v) Config.PriorityAlpha = v end })
Tabs.Aura:Toggle({ Title = "Adaptive Attack Rate", Value = true, Callback = function(v) Config.AdaptiveRate = v end })

Tabs.ESP:Section({ Title = "ESP" })
Tabs.ESP:Toggle({ Title = "Loot ESP", Value = false, Callback = function(v) Config.EspLoot = v if not v then clearEspKind("loot") end end })
Tabs.ESP:Toggle({ Title = "Ore ESP", Value = false, Callback = function(v) Config.EspOres = v if not v then clearEspKind("ore") end end })
Tabs.ESP:Toggle({ Title = "Tree ESP", Value = false, Callback = function(v) Config.EspTrees = v if not v then clearEspKind("tree") end end })
Tabs.ESP:Toggle({ Title = "Bush ESP", Value = false, Callback = function(v) Config.EspBushes = v if not v then clearEspKind("bush") end end })
Tabs.ESP:Toggle({ Title = "Boss ESP", Value = false, Callback = function(v) Config.EspBosses = v if not v then clearEspKind("boss") end end })
Tabs.ESP:Slider({ Title = "ESP Range", Min = 100, Max = 5000, Value = 2000, Callback = function(v) Config.EspRange = v end })

Tabs.Farm:Section({ Title = "Auto Farm" })
Tabs.Farm:Dropdown({ Title = "Farm Mode", Values = {"Ore","Tree","Bush","Loot","Animal","Boss"}, Value = "Ore", Callback = function(v) Config.FarmMode = v end })
Tabs.Farm:Toggle({
    Title = "Enable Auto Farm", Value = false,
    Callback = function(v)
        Config.AutoFarm = v
        farmRun += 1
        if v then local myRun = farmRun task.spawn(function() farmLoop(myRun) end) end
    end,
})
Tabs.Farm:Slider({ Title = "Farm Range", Min = 100, Max = 5000, Value = 1500, Callback = function(v) Config.FarmRange = v end })
Tabs.Farm:Toggle({ Title = "Smart Ore (pickaxe filter)", Value = true, Callback = function(v) Config.SmartOre = v end })
Tabs.Farm:Toggle({ Title = "Auto Equip Best Pickaxe", Value = true, Callback = function(v) Config.AutoPickaxe = v end })
Tabs.Farm:Button({
    Title = "Scan Workspace Now",
    Callback = function()
        Detected.LastScan = 0
        scanWorkspace(true)
        WindUI:Notify({ Title = "Scan", Content = string.format("%d enemies · %d alphas · %d ores · %d trees · %d loot",
            #Entities.Enemies, #Entities.Bosses, #Entities.Ores, #Entities.Trees, #Entities.Loot), Duration = 5 })
    end,
})

Tabs.Safety:Section({ Title = "Safety" })
Tabs.Safety:Toggle({ Title = "Auto Teleport on Low HP", Value = false, Callback = function(v) Config.SafeTP = v end })
Tabs.Safety:Slider({ Title = "Teleport Below HP %", Min = 5, Max = 80, Value = 25, Callback = function(v) Config.SafeHP = v end })
Tabs.Safety:Toggle({ Title = "Auto Eat / Bandage", Value = false, Callback = function(v) Config.AutoEat = v end })
Tabs.Safety:Slider({ Title = "Eat Below HP %", Min = 10, Max = 90, Value = 45, Callback = function(v) Config.EatHP = v end })
Tabs.Safety:Toggle({ Title = "PvP Escape", Value = true, Callback = function(v) Config.PvPEscape = v end })
Tabs.Safety:Slider({ Title = "PvP Danger Range", Min = 30, Max = 300, Value = 80, Callback = function(v) Config.PvPEscapeRange = v end })
Tabs.Safety:Slider({ Title = "PvP Escape Below HP %", Min = 20, Max = 100, Value = 70, Callback = function(v) Config.PvPEscapeHP = v end })
Tabs.Safety:Toggle({ Title = "Noclip", Value = false, Callback = function(v)
    Config.Noclip = v
    if noclipConn then pcall(function() noclipConn:Disconnect() end) noclipConn = nil end
    if v then
        noclipConn = RunService.Stepped:Connect(function()
            local c = LocalPlayer.Character
            if not c then return end
            for _, p in ipairs(c:GetDescendants()) do
                if p:IsA("BasePart") then p.CanCollide = false end
            end
        end)
    end
end })
Tabs.Safety:Toggle({ Title = "Auto-Loot Nearby", Value = false, Callback = function(v) Config.AutoLoot = v end })
Tabs.Safety:Button({
    Title = "Set Current Pos as Safe Point",
    Callback = function()
        local root = getRoot()
        if root then
            Detected.SafePos = root.Position
            Detected.SafePosSet = true
            WindUI:Notify({ Title = "Safe Point", Content = string.format("%.0f, %.0f, %.0f", root.Position.X, root.Position.Y, root.Position.Z), Duration = 3 })
        end
    end,
})
Tabs.Safety:Button({ Title = "Teleport to Safe Point", Callback = function() safeTeleport() end })

Tabs.Info:Section({ Title = "Frozy Hub — Made by @p3py" })
Tabs.Info:Button({
    Title = "Print Detected Summary",
    Callback = function()
        print("=== Frozy Hub Scan ===")
        print("Enemies:", #Entities.Enemies, "Alphas:", #Entities.Bosses)
        print("Ores:", #Entities.Ores, "Trees:", #Entities.Trees, "Bushes:", #Entities.Bushes, "Loot:", #Entities.Loot)
        print("AttackRemote:", tostring(Detected.AttackRemote))
        print("SafePos:", tostring(Detected.SafePos), "Set:", Detected.SafePosSet)
        print("Pickaxe tier:", getPickaxeLevel())
    end,
})

-- =========================================================
-- HOTKEYS
-- =========================================================
UserInputService.InputBegan:Connect(function(input, processed)
    if processed then return end
    if input.KeyCode == Enum.KeyCode.F1 then
        Config.KillAura = not Config.KillAura
        auraRun += 1
        if Config.KillAura then local myRun = auraRun task.spawn(function() killAuraLoop(myRun) end) end
    elseif input.KeyCode == Enum.KeyCode.F2 then
        Config.AutoFarm = not Config.AutoFarm
        farmRun += 1
        if Config.AutoFarm then local myRun = farmRun task.spawn(function() farmLoop(myRun) end) end
    elseif input.KeyCode == Enum.KeyCode.F3 then
        Config.KillAura, Config.AutoFarm = false, false
        auraRun += 1 farmRun += 1
        safeTeleport()
    end
end)

-- =========================================================
-- STARTUP
-- =========================================================
scanWorkspace(true)
print("[Frozy Hub] scan done:", #Entities.Enemies, "enemies,", #Entities.Bosses, "alphas,", #Entities.Ores, "ores")

task.spawn(espLoop)
task.spawn(safetyLoop)
task.spawn(autoLootLoop)

if getgenv then getgenv().FrozyFR_Ready = true end
print("[Frozy Hub] fully loaded")
