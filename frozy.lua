-- Frozy Hub v2 | Fated Realms
-- Made by @p3py

local function dbg(...) print("[Frozy Hub]", ...) end
dbg("start")

-- auto re-execute after server hop (pcall'd — Delta can throw on this)
if type(queue_on_teleport) == "function" then
    pcall(queue_on_teleport, [[loadstring(game:HttpGet("https://raw.githubusercontent.com/zerotwo-real/FatedRealms/main/frozy.lua"))()]])
    dbg("queue_on_teleport set")
end

-- HTTP timeout wrapper so Delta can't hang forever
local function applyHttpTimeout(seconds)
    seconds = seconds or 6
    local raw = (type(request) == "function" and request)
        or (type(http_request) == "function" and http_request)
        or (type(syn) == "table" and type(syn.request) == "function" and syn.request)
    if not raw then return end
    local function wrapped(opts)
        local done, res = false, nil
        task.spawn(function()
            local ok, r = pcall(raw, opts)
            if ok and type(r) == "table" then res = r end
            done = true
        end)
        local t0 = tick()
        while not done and tick() - t0 < seconds do task.wait(0.05) end
        return res or { StatusCode = 0, Body = "" }
    end
    pcall(function() request = wrapped end)
    pcall(function() http_request = wrapped end)
    pcall(function() if syn and syn.request then syn.request = wrapped end end)
end
applyHttpTimeout(6)

-- unload previous run
local env = (type(getgenv) == "function" and getgenv()) or _G
if env.__FROZYHUB_UNLOAD then pcall(env.__FROZYHUB_UNLOAD) end

pcall(function()
    game:GetService("StarterGui"):SetCoreGuiEnabled(Enum.CoreGuiType.All, true)
end)

-- actually EXECUTE the Rayfield chunk (previous bug was pcall(loadstring, src) without calling it)
local function loadRayfield()
    local urls = {
        "https://sirius.menu/rayfield",
        "https://raw.githubusercontent.com/shlexware/Rayfield/main/source",
        "https://raw.githubusercontent.com/shlexware/Rayfield/main/sirius",
    }
    for _, url in ipairs(urls) do
        dbg("fetching Rayfield:", url)
        local ok, src = pcall(function() return game:HttpGet(url) end)
        if ok and type(src) == "string" and #src > 200 then
            local chunk, cerr = loadstring(src)
            if chunk then
                local ok2, lib = pcall(chunk)
                if ok2 and type(lib) == "table" and lib.CreateWindow then
                    dbg("Rayfield loaded + executed from", url)
                    return lib
                else
                    warn("[Frozy Hub] Rayfield chunk ran but returned:", type(lib), tostring(lib))
                end
            else
                warn("[Frozy Hub] loadstring failed:", tostring(cerr))
            end
        else
            warn("[Frozy Hub] HttpGet failed for", url, tostring(src))
        end
    end
    return nil
end

local Rayfield = loadRayfield()
if not Rayfield then
    warn("[Frozy Hub] Rayfield failed on all mirrors. Enable HTTP in Delta settings.")
    pcall(function()
        game:GetService("StarterGui"):SetCore("SendNotification", {
            Title = "Frozy Hub",
            Text = "UI failed to load. Enable Allow HTTP Requests in Delta.",
            Duration = 8,
        })
    end)
    return
end

local Players             = game:GetService("Players")
local RunService          = game:GetService("RunService")
local VirtualUser         = game:GetService("VirtualUser")
local VirtualInputManager = game:GetService("VirtualInputManager")
local UserInputService    = game:GetService("UserInputService")
local ReplicatedStorage   = game:GetService("ReplicatedStorage")
local HttpService         = game:GetService("HttpService")
local LocalPlayer         = Players.LocalPlayer

if not LocalPlayer then
    warn("[Frozy Hub] LocalPlayer not ready.")
    return
end

local VU_OK = pcall(function()
    local v = VirtualUser
    return v.CaptureController and v.Button1Down and v.Button1Up
end)
dbg("VU_OK:", VU_OK)

-- =========================================================
-- OVERRIDES
-- =========================================================
local Overrides = {
    SafePos       = nil,
    AttackRemote  = nil,
    ConsumeRemote = nil,
    HarvestRemote = nil,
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

    AntiDetect = true, ConfigSave = true,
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

local PICKAXE_TIERS      = {"stone","copper","iron","gold","ebony","starveil","sunlit"}
local PICKAXE_TIER_NAMES = {"None","Stone","Copper","Iron","Gold","Ebony","Starveil","Sunlit"}

local FOLDER_HINTS = {
    Enemies = {"enemies","npcs","mobs","monsters"},
    Bosses  = {"bosses","alphas","elites"},
    Ores    = {"ores","mines","deposits","minerals"},
    Trees   = {"trees","forest","woods"},
    Bushes  = {"bushes","plants","foliage"},
    Loot    = {"loot","drops","pickups"},
}

-- =========================================================
-- STATE
-- =========================================================
local unloaded = false
local auraRun, farmRun, scanId = 0, 0, 0
local noclipConn, espObjects = nil, {}
local lastSafeTP, lastAbilityAt, lastLootAt = 0, 0, 0
local lastPos, lastPosTime = Vector3.zero, os.clock()
local cachedPickaxe, cachedPickaxeAt = 0, 0
local remoteSearchAttempts, scanStartedAt = 0, 0

local Stats = { sessionStart = os.clock(), attacks = 0, teleports = 0 }

local Entities = {
    Enemies = {}, Bosses = {}, Ores = {}, Trees = {}, Bushes = {}, Loot = {}, Animals = {},
    PlayerChars = {},
}
local TrackedFolders = { Enemies = nil, Bosses = nil, Ores = nil, Trees = nil, Bushes = nil, Loot = nil }
local Detected = {
    SafePos = Vector3.new(0, 100, 0), SafePosSet = false,
    AttackRemote = nil, ConsumeRemote = nil, HarvestRemote = nil,
    LastScan = 0, LastScanMs = 0,
}

-- =========================================================
-- CLEANUP
-- =========================================================
local function clearEspKind(kind)
    for inst, obj in pairs(espObjects) do
        if kind == nil or obj.kind == kind then
            pcall(function() obj.gui:Destroy() obj.hl:Destroy() end)
            espObjects[inst] = nil
        end
    end
end

local function setNoclip(on)
    if noclipConn then pcall(function() noclipConn:Disconnect() end) noclipConn = nil end
    if not on then return end
    noclipConn = RunService.Stepped:Connect(function()
        local c = LocalPlayer.Character
        if not c then return end
        for _, part in ipairs(c:GetDescendants()) do
            if part:IsA("BasePart") then part.CanCollide = false end
        end
    end)
end

local function unload()
    unloaded = true
    auraRun += 1
    farmRun += 1
    scanId += 1
    if noclipConn then pcall(function() noclipConn:Disconnect() end) noclipConn = nil end
    clearEspKind(nil)
    if Rayfield and Rayfield.Destroy then pcall(function() Rayfield:Destroy() end) end
    dbg("unloaded")
end
env.__FROZYHUB_UNLOAD = unload

-- =========================================================
-- CONFIG SAVE/LOAD
-- =========================================================
local CONFIG_FILE = "frozy_fated_config.json"
local function saveConfig()
    if not Config.ConfigSave or type(writefile) ~= "function" then return end
    local data = {}
    for k, v in pairs(Config) do
        if type(v) ~= "userdata" and type(v) ~= "function" then data[k] = v end
    end
    pcall(function() writefile(CONFIG_FILE, HttpService:JSONEncode(data)) end)
end

local function loadConfig()
    if not Config.ConfigSave or type(isfile) ~= "function" or type(readfile) ~= "function" then return end
    if not isfile(CONFIG_FILE) then return end
    pcall(function()
        local d = HttpService:JSONDecode(readfile(CONFIG_FILE))
        if type(d) == "table" then
            for k, v in pairs(d) do
                if Config[k] ~= nil and type(Config[k]) == type(v) then Config[k] = v end
            end
        end
    end)
end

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
        return model.PrimaryPart
            or model:FindFirstChild("HumanoidRootPart")
            or model:FindFirstChildWhichIsA("BasePart")
    end
    return nil
end

local function getRoot()
    local c = LocalPlayer.Character
    if not c then return nil end
    local h = c:FindFirstChildOfClass("Humanoid")
    local r = c:FindFirstChild("HumanoidRootPart")
    if h and r and h.Health > 0 then return r, h, c end
    return nil
end

local function jitter(base, variance)
    if not Config.AntiDetect then return base end
    return base + (math.random() * 2 - 1) * variance
end

local function vclick()
    if not VU_OK then return end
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
    return nil
end

local function resolveRemotes(force)
    if force then remoteSearchAttempts = 0 end
    if remoteSearchAttempts >= 5 and not force then return end
    remoteSearchAttempts += 1

    if force or not Detected.AttackRemote then
        Detected.AttackRemote = Overrides.AttackRemote or findRemote({"attack","combat","melee","hit","strike"})
    end
    if force or not Detected.ConsumeRemote then
        Detected.ConsumeRemote = Overrides.ConsumeRemote or findRemote({"consume","eat","useitem","use"})
    end
    if force or not Detected.HarvestRemote then
        Detected.HarvestRemote = Overrides.HarvestRemote or findRemote({"harvest","mine","chop","gather","interact"})
    end
end

-- =========================================================
-- CLASSIFICATION & SCANNING
-- =========================================================
local function classify(inst)
    if inst:IsA("Model") and not Entities.PlayerChars[inst] then
        local hum = inst:FindFirstChildOfClass("Humanoid")
        local hrp = inst:FindFirstChild("HumanoidRootPart")
        if hum and hrp then
            local isBoss = hum.MaxHealth >= 500
                or inst:GetAttribute("Boss") == true
                or containsAny(inst.Name, BOSS_WORDS)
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
    return nil
end

local terrain = workspace:FindFirstChildOfClass("Terrain")

local function resetEntities()
    Entities.Enemies, Entities.Bosses = {}, {}
    Entities.Ores, Entities.Trees, Entities.Bushes, Entities.Loot, Entities.Animals = {}, {}, {}, {}, {}
end

local function scanFolder(folder, kind)
    if not folder or not folder.Parent then return end
    local list = {}
    for _, d in ipairs(folder:GetDescendants()) do
        local k = classify(d)
        if k == kind then table.insert(list, d) end
    end
    Entities[kind] = list
end

local function fullScan()
    refreshPlayerChars()
    resetEntities()
    local temp = { Enemies={}, Bosses={}, Ores={}, Trees={}, Bushes={}, Loot={}, Animals={} }
    for _, d in ipairs(workspace:GetDescendants()) do
        if terrain and d:IsDescendantOf(terrain) then continue end
        local k = classify(d)
        if k then
            table.insert(temp[k], d)
            if containsAny(d.Name, ANIMAL_WORDS) then table.insert(temp.Animals, d) end
        end
    end
    for k, list in pairs(temp) do Entities[k] = list end

    for kind, list in pairs(temp) do
        if #list >= 3 then
            local parents = {}
            for _, inst in ipairs(list) do
                local pa = inst.Parent
                if pa then parents[pa] = (parents[pa] or 0) + 1 end
            end
            local bestP, bestC = nil, 0
            for pa, c in pairs(parents) do
                if c > bestC then bestP, bestC = pa, c end
            end
            if bestP and bestC >= 3 then TrackedFolders[kind] = bestP end
        end
    end
end

local function fastScan()
    refreshPlayerChars()
    local any = false
    for kind, folder in pairs(TrackedFolders) do
        if folder and folder.Parent then
            scanFolder(folder, kind)
            any = true
        end
    end
    if not any then fullScan() end
end

local function scanWorkspace(force)
    if unloaded then return end
    local now = os.clock()
    if not force and now - Detected.LastScan < 3 then return end
    if not force and now - scanStartedAt < 1 then return end
    Detected.LastScan = now
    scanStartedAt = now
    scanId += 1
    local myId = scanId

    local t0 = os.clock()
    if force or not next(TrackedFolders) then fullScan() else fastScan() end

    if Overrides.SafePos then
        Detected.SafePos = Overrides.SafePos
        Detected.SafePosSet = true
    elseif not Detected.SafePosSet then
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

    resolveRemotes(false)
    Detected.LastScanMs = (os.clock() - t0) * 1000
    if scanId ~= myId then return end
end

-- =========================================================
-- ESP
-- =========================================================
local function addEsp(inst, kind, text, color)
    local existing = espObjects[inst]
    if existing then
        if existing.label then existing.label.Text = text end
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
    espObjects[inst] = { gui = g, hl = h, label = l, kind = kind }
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

    if Config.EspLoot then
        process(Entities.Loot, "loot", Color3.fromRGB(255, 215, 0),
            function(d, dist) return string.format("%s [%dm]", d.Name, math.floor(dist)) end)
    else clearEspKind("loot") end

    if Config.EspOres then
        process(Entities.Ores, "ore", Color3.fromRGB(90, 200, 255),
            function(d, dist) return string.format("%s [%dm]", d.Name, math.floor(dist)) end)
    else clearEspKind("ore") end

    if Config.EspTrees then
        process(Entities.Trees, "tree", Color3.fromRGB(120, 220, 120),
            function(d, dist) return string.format("%s [%dm]", d.Name, math.floor(dist)) end)
    else clearEspKind("tree") end

    if Config.EspBushes then
        process(Entities.Bushes, "bush", Color3.fromRGB(190, 240, 140),
            function(d, dist) return string.format("%s [%dm]", d.Name, math.floor(dist)) end)
    else clearEspKind("bush") end

    if Config.EspBosses then
        process(Entities.Bosses, "boss", Color3.fromRGB(255, 80, 80),
            function(d, dist) return string.format("ALPHA: %s [%dm]", d.Name, math.floor(dist)) end)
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
    return (string.find(nm, "pick", 1, true) ~= nil) or (string.find(nm, "axe", 1, true) ~= nil)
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
    for _, container in ipairs({ LocalPlayer:FindFirstChild("Backpack"), LocalPlayer.Character }) do
        if container then
            for _, t in ipairs(container:GetChildren()) do
                local tier = pickaxeTierOf(t)
                if tier > best then best = tier end
            end
        end
    end
    cachedPickaxe = best
    return best
end

local function equipBestPickaxe()
    local char = LocalPlayer.Character
    if not char then return false end
    local currentTool = char:FindFirstChildOfClass("Tool")
    local currentTier = currentTool and pickaxeTierOf(currentTool) or 0
    local best, bestTier = nil, 0
    for _, container in ipairs({ LocalPlayer:FindFirstChild("Backpack"), char }) do
        if container then
            for _, t in ipairs(container:GetChildren()) do
                local tier = pickaxeTierOf(t)
                if tier > bestTier then best, bestTier = t, tier end
            end
        end
    end
    if best and bestTier > currentTier then
        local hum = char:FindFirstChildOfClass("Humanoid")
        if hum then
            pcall(function() hum:EquipTool(best) end)
            return true
        end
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
    for _, list in ipairs({ Entities.Bosses, Entities.Enemies }) do
        for _, m in ipairs(list) do
            local hum = m:FindFirstChildOfClass("Humanoid")
            local hrp = m:FindFirstChild("HumanoidRootPart")
            if hum and hrp and hum.Health > 0 then
                local dist = (hrp.Position - origin).Magnitude
                if dist <= range then
                    local score = dist
                    if Config.PriorityAlpha and containsAny(m.Name, BOSS_WORDS) then score -= 1000 end
                    if Config.AdaptiveRate then
                        local hpPct = hum.Health / hum.MaxHealth
                        if hpPct <= 0.3 then score -= 100 end
                    end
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
    if (look - pos).Magnitude > 0.1 then
        root.CFrame = CFrame.lookAt(pos, look)
    else
        root.CFrame = CFrame.new(pos)
    end
    pcall(function()
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
    end)

    if Detected.AttackRemote then
        pcall(function()
            if Detected.AttackRemote:IsA("RemoteEvent") then
                Detected.AttackRemote:FireServer(target)
            else
                Detected.AttackRemote:InvokeServer(target)
            end
        end)
    end

    swing()
    Stats.attacks += 1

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
-- FARM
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
    for _, container in ipairs({ char, LocalPlayer:FindFirstChild("Backpack") }) do
        if container then
            for _, t in ipairs(container:GetChildren()) do
                if t:IsA("Tool") and containsAny(t.Name, FOOD_WORDS) then
                    if container ~= char and hum then pcall(function() hum:EquipTool(t) end) end
                    pcall(function() t:Activate() end)
                    return true
                end
            end
        end
    end
    if Detected.ConsumeRemote then
        for i = 1, 6 do
            pcall(function()
                if Detected.ConsumeRemote:IsA("RemoteEvent") then Detected.ConsumeRemote:FireServer(i)
                else Detected.ConsumeRemote:InvokeServer(i) end
            end)
        end
        return true
    end
    return false
end

local function safeTeleport()
    local root = getRoot()
    if not root or not Detected.SafePosSet then return false end
    local now = os.clock()
    if now - lastSafeTP < 3 then return false end
    lastSafeTP = now
    Stats.teleports += 1
    root.CFrame = CFrame.new(Detected.SafePos)
    pcall(function()
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
    end)
    return true
end

local function unstuckIfNeeded(root)
    local now = os.clock()
    local moved = (root.Position - lastPos).Magnitude
    if moved > 5 then
        lastPos = root.Position
        lastPosTime = now
        return false
    end
    if now - lastPosTime > 3 then
        root.CFrame = root.CFrame + Vector3.new(0, 20, 0)
        lastPosTime = now
        return true
    end
    return false
end

local function pvpDanger()
    if not Config.PvPEscape then return false end
    local root, hum = getRoot()
    if not root or not hum then return false end
    local hpPct = hum.Health / hum.MaxHealth
    if hpPct > (Config.PvPEscapeHP / 100) and Config.TargetPlayers then return false end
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
                local baseInterval = Config.AttackInterval
                if Config.AdaptiveRate and tHum.Health / tHum.MaxHealth <= 0.3 then
                    baseInterval = baseInterval * 0.7
                end
                task.wait(jitter(baseInterval, 0.02))
            else task.wait(0.15) end
        else task.wait(0.15) end
    end
end

local function farmLoop(myRun)
    while myRun == farmRun and Config.AutoFarm and not unloaded do
        if os.clock() - lastSafeTP < 2 then task.wait(0.1) continue end
        if pvpDanger() then safeTeleport() task.wait(0.5) continue end

        scanWorkspace()
        local root = getRoot()
        if not root then task.wait(0.5) continue end
        if unstuckIfNeeded(root) then task.wait(0.5) continue end

        if Config.FarmMode == "Boss" then
            local boss = nearestFromList(Entities.Bosses, root.Position, Config.FarmRange)
            if boss then
                local bHrp = boss:FindFirstChild("HumanoidRootPart")
                local bHum = boss:FindFirstChildOfClass("Humanoid")
                if bHrp and bHum and bHum.Health > 0 then
                    attackTick(boss, root, LocalPlayer.Character, math.min(Config.HoverHeight, 4))
                    task.wait(jitter(Config.AttackInterval, 0.02))
                end
            else task.wait(1) end
            continue
        end

        local list, filterFn
        if Config.FarmMode == "Ore" then list, filterFn = Entities.Ores, oreAllowed
        elseif Config.FarmMode == "Tree" then list = Entities.Trees
        elseif Config.FarmMode == "Bush" then list = Entities.Bushes
        elseif Config.FarmMode == "Loot" then list = Entities.Loot
        elseif Config.FarmMode == "Animal" then list = Entities.Animals
        end

        local target = list and nearestFromList(list, root.Position, Config.FarmRange, filterFn)
        if target then
            if Config.FarmMode == "Ore" and Config.AutoPickaxe then
                equipBestPickaxe()
            elseif Config.FarmMode == "Tree" then
                local char = LocalPlayer.Character
                if char and not char:FindFirstChildOfClass("Tool") then
                    local bp = LocalPlayer:FindFirstChild("Backpack")
                    if bp then
                        for _, t in ipairs(bp:GetChildren()) do
                            if t:IsA("Tool") and string.find(string.lower(t.Name), "axe", 1, true) then
                                local hum = char:FindFirstChildOfClass("Humanoid")
                                if hum then pcall(function() hum:EquipTool(t) end) end
                                break
                            end
                        end
                    end
                end
            end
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

local lastBossAlert = {}
local function bossAlertLoop()
    while not unloaded do
        if Config.BossAlert then
            scanWorkspace()
            for _, b in ipairs(Entities.Bosses) do
                if not lastBossAlert[b] or os.clock() - lastBossAlert[b] > 60 then
                    lastBossAlert[b] = os.clock()
                    pcall(function() Rayfield:Notify({ Title = "Alpha Detected", Content = b.Name, Duration = 5 }) end)
                end
            end
        end
        task.wait(3)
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
-- UI
-- =========================================================
dbg("creating window")
local Window = Rayfield:CreateWindow({
    Name = "Frozy Hub",
    LoadingTitle = "Frozy Hub",
    LoadingSubtitle = "Fated Realms | Made by @p3py",
    ConfigurationSaving = { Enabled = false },
    KeySystem = false,
})
dbg("window created")

local tAura = Window:CreateTab("Kill Aura", nil)
local tEsp  = Window:CreateTab("ESP", nil)
local tFarm = Window:CreateTab("Auto Farm", nil)
local tSafe = Window:CreateTab("Safety", nil)
local tInfo = Window:CreateTab("Info", nil)

-- Aura
tAura:CreateSection("Kill Aura")
tAura:CreateToggle({
    Name = "Enable Kill Aura", CurrentValue = false, Flag = "KillAura",
    Callback = function(v)
        Config.KillAura = v
        auraRun += 1
        if v then
            local myRun = auraRun
            task.spawn(function() killAuraLoop(myRun) end)
        end
    end,
})
tAura:CreateSlider({ Name = "Kill Range (studs)", Range = {5, 60}, Increment = 1, Suffix = " studs", CurrentValue = 22, Flag = "KillRange", Callback = function(v) Config.KillRange = v end })
tAura:CreateSlider({ Name = "Hover Height", Range = {2, 30}, Increment = 1, Suffix = " studs", CurrentValue = 8, Flag = "HoverHeight", Callback = function(v) Config.HoverHeight = v end })
tAura:CreateToggle({ Name = "Target NPCs (mobs + Alphas)", CurrentValue = true, Flag = "TargetNPCs", Callback = function(v) Config.TargetNPCs = v end })
tAura:CreateToggle({ Name = "Target Players", CurrentValue = true, Flag = "TargetPlayers", Callback = function(v) Config.TargetPlayers = v end })
tAura:CreateSlider({ Name = "Attack Interval (sec)", Range = {0.05, 0.5}, Increment = 0.01, CurrentValue = 0.1, Flag = "AtkInt", Callback = function(v) Config.AttackInterval = v end })
tAura:CreateToggle({ Name = "Ability Spam (Q F R)", CurrentValue = true, Flag = "AbilitySpam", Callback = function(v) Config.AbilitySpam = v end })
tAura:CreateSlider({ Name = "Ability Interval (sec)", Range = {0.3, 3}, Increment = 0.1, CurrentValue = 0.8, Flag = "AbilityInterval", Callback = function(v) Config.AbilityInterval = v end })
tAura:CreateToggle({ Name = "Priority Targeting (Alphas > low HP)", CurrentValue = true, Flag = "PriorityAlpha", Callback = function(v) Config.PriorityAlpha = v end })
tAura:CreateToggle({ Name = "Adaptive Attack Rate", CurrentValue = true, Flag = "AdaptiveRate", Callback = function(v) Config.AdaptiveRate = v end })

-- ESP
tEsp:CreateSection("ESP")
tEsp:CreateToggle({ Name = "Loot ESP", CurrentValue = false, Flag = "EspLoot", Callback = function(v) Config.EspLoot = v if not v then clearEspKind("loot") end end })
tEsp:CreateToggle({ Name = "Ore / Deposit ESP", CurrentValue = false, Flag = "EspOres", Callback = function(v) Config.EspOres = v if not v then clearEspKind("ore") end end })
tEsp:CreateToggle({ Name = "Tree ESP", CurrentValue = false, Flag = "EspTrees", Callback = function(v) Config.EspTrees = v if not v then clearEspKind("tree") end end })
tEsp:CreateToggle({ Name = "Bush ESP (Fiber / Herbs)", CurrentValue = false, Flag = "EspBushes", Callback = function(v) Config.EspBushes = v if not v then clearEspKind("bush") end end })
tEsp:CreateToggle({ Name = "Alpha / Boss ESP", CurrentValue = false, Flag = "EspBosses", Callback = function(v) Config.EspBosses = v if not v then clearEspKind("boss") end end })
tEsp:CreateSlider({ Name = "ESP Range (studs)", Range = {100, 5000}, Increment = 50, CurrentValue = 2000, Flag = "EspRange", Callback = function(v) Config.EspRange = v end })

-- Farm
tFarm:CreateSection("Auto Farm")
tFarm:CreateDropdown({ Name = "Farm Mode", Options = {"Ore","Tree","Bush","Loot","Animal","Boss"}, CurrentOption = {"Ore"}, Flag = "FarmMode", Callback = function(v) Config.FarmMode = type(v) == "table" and v[1] or v end })
tFarm:CreateToggle({
    Name = "Enable Auto Farm", CurrentValue = false, Flag = "AutoFarm",
    Callback = function(v)
        Config.AutoFarm = v
        farmRun += 1
        if v then
            local myRun = farmRun
            task.spawn(function() farmLoop(myRun) end)
        end
    end,
})
tFarm:CreateSlider({ Name = "Farm Range (studs)", Range = {100, 5000}, Increment = 50, CurrentValue = 1500, Flag = "FarmRange", Callback = function(v) Config.FarmRange = v end })
tFarm:CreateToggle({ Name = "Smart Ore (pickaxe filter)", CurrentValue = true, Flag = "SmartOre", Callback = function(v) Config.SmartOre = v end })
tFarm:CreateToggle({ Name = "Auto Equip Best Pickaxe", CurrentValue = true, Flag = "AutoPickaxe", Callback = function(v) Config.AutoPickaxe = v end })
tFarm:CreateButton({
    Name = "Scan Workspace Now",
    Callback = function()
        Detected.LastScan = 0
        TrackedFolders = { Enemies=nil, Bosses=nil, Ores=nil, Trees=nil, Bushes=nil, Loot=nil }
        scanWorkspace(true)
        Rayfield:Notify({
            Title = "Scan Complete",
            Content = string.format("%d ms | %d enemies · %d alphas · %d ores · %d trees · %d bushes · %d loot",
                math.floor(Detected.LastScanMs), #Entities.Enemies, #Entities.Bosses, #Entities.Ores, #Entities.Trees, #Entities.Bushes, #Entities.Loot),
            Duration = 6,
        })
    end,
})

-- Safety
tSafe:CreateSection("Safety")
tSafe:CreateToggle({ Name = "Auto Teleport on Low HP", CurrentValue = false, Flag = "SafeTP", Callback = function(v) Config.SafeTP = v end })
tSafe:CreateSlider({ Name = "Teleport Below HP %", Range = {5, 80}, Increment = 1, Suffix = "%", CurrentValue = 25, Flag = "SafeHP", Callback = function(v) Config.SafeHP = v end })
tSafe:CreateToggle({ Name = "Auto Eat / Bandage", CurrentValue = false, Flag = "AutoEat", Callback = function(v) Config.AutoEat = v end })
tSafe:CreateSlider({ Name = "Eat Below HP %", Range = {10, 90}, Increment = 1, Suffix = "%", CurrentValue = 45, Flag = "EatHP", Callback = function(v) Config.EatHP = v end })
tSafe:CreateToggle({ Name = "PvP Escape (permadeath protection)", CurrentValue = true, Flag = "PvPEscape", Callback = function(v) Config.PvPEscape = v end })
tSafe:CreateSlider({ Name = "PvP Danger Range (studs)", Range = {30, 300}, Increment = 5, CurrentValue = 80, Flag = "PvPEscapeRange", Callback = function(v) Config.PvPEscapeRange = v end })
tSafe:CreateSlider({ Name = "PvP Escape Below HP %", Range = {20, 100}, Increment = 5, Suffix = "%", CurrentValue = 70, Flag = "PvPEscapeHP", Callback = function(v) Config.PvPEscapeHP = v end })
tSafe:CreateToggle({ Name = "Noclip", CurrentValue = false, Flag = "Noclip", Callback = function(v) Config.Noclip = v setNoclip(v) end })
tSafe:CreateToggle({ Name = "Auto-Loot Nearby (50 studs)", CurrentValue = false, Flag = "AutoLoot", Callback = function(v) Config.AutoLoot = v end })
tSafe:CreateButton({
    Name = "Set Current Pos as Safe Point",
    Callback = function()
        local root = getRoot()
        if root then
            Detected.SafePos = root.Position
            Detected.SafePosSet = true
            Rayfield:Notify({ Title = "Safe Point Set", Content = string.format("%.0f, %.0f, %.0f", root.Position.X, root.Position.Y, root.Position.Z), Duration = 3 })
        end
    end,
})
tSafe:CreateButton({
    Name = "Teleport to Safe Point Now",
    Callback = function()
        if not Detected.SafePosSet then Rayfield:Notify({ Title = "No Safe Point", Content = "Set one first", Duration = 3 }) return end
        safeTeleport()
    end,
})

-- Info
tInfo:CreateSection("Frozy Hub — Made by @p3py")
tInfo:CreateToggle({ Name = "Alpha / Boss Alert", CurrentValue = false, Flag = "BossAlert", Callback = function(v) Config.BossAlert = v end })
tInfo:CreateToggle({ Name = "Anti-Detection (jitter timings)", CurrentValue = true, Flag = "AntiDetect", Callback = function(v) Config.AntiDetect = v end })
tInfo:CreateToggle({ Name = "Save Config on Change", CurrentValue = true, Flag = "ConfigSave", Callback = function(v) Config.ConfigSave = v saveConfig() end })
tInfo:CreateButton({
    Name = "Check Pickaxe Tier",
    Callback = function()
        cachedPickaxeAt = 0
        local lvl = getPickaxeLevel()
        Rayfield:Notify({ Title = "Pickaxe", Content = string.format("Best pickaxe: %s (tier %d)", PICKAXE_TIER_NAMES[lvl + 1] or "Unknown", lvl), Duration = 5 })
    end,
})
tInfo:CreateButton({
    Name = "Show Session Stats",
    Callback = function()
        local secs = math.floor(os.clock() - Stats.sessionStart)
        local mins = math.floor(secs / 60)
        local hrs = math.floor(mins / 60)
        Rayfield:Notify({ Title = "Session Stats", Content = string.format("%dh %dm | %d attacks | %d teleports", hrs, mins % 60, Stats.attacks, Stats.teleports), Duration = 6 })
    end,
})
tInfo:CreateButton({
    Name = "Print Detected Summary",
    Callback = function()
        print("=== Frozy Hub Scan ===")
        print("Last scan:", math.floor(Detected.LastScanMs) .. "ms")
        print("Enemies:", #Entities.Enemies, "Alphas:", #Entities.Bosses)
        print("Ores:", #Entities.Ores, "Trees:", #Entities.Trees, "Bushes:", #Entities.Bushes, "Loot:", #Entities.Loot)
        print("AttackRemote:", tostring(Detected.AttackRemote))
        print("ConsumeRemote:", tostring(Detected.ConsumeRemote))
        print("HarvestRemote:", tostring(Detected.HarvestRemote))
        print("SafePos:", tostring(Detected.SafePos), "Set:", Detected.SafePosSet)
        print("Pickaxe tier:", getPickaxeLevel())
        print("VU_OK:", VU_OK)
        for kind, folder in pairs(TrackedFolders) do
            if folder then print("Tracked folder", kind, "->", folder:GetFullName()) end
        end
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
        if Config.KillAura then
            local myRun = auraRun
            task.spawn(function() killAuraLoop(myRun) end)
        end
        pcall(function() Rayfield:Notify({ Title = "Kill Aura", Content = Config.KillAura and "ON" or "OFF", Duration = 2 }) end)
    elseif input.KeyCode == Enum.KeyCode.F2 then
        Config.AutoFarm = not Config.AutoFarm
        farmRun += 1
        if Config.AutoFarm then
            local myRun = farmRun
            task.spawn(function() farmLoop(myRun) end)
        end
        pcall(function() Rayfield:Notify({ Title = "Auto Farm", Content = Config.AutoFarm and "ON" or "OFF", Duration = 2 }) end)
    elseif input.KeyCode == Enum.KeyCode.F3 then
        Config.KillAura = false
        Config.AutoFarm = false
        auraRun += 1
        farmRun += 1
        safeTeleport()
        pcall(function() Rayfield:Notify({ Title = "PANIC", Content = "All modes off + safe tp", Duration = 3 }) end)
    end
end)

-- =========================================================
-- STARTUP
-- =========================================================
dbg("startup scan")
loadConfig()
resolveRemotes(true)
fullScan()
dbg("scan done:", #Entities.Enemies, "enemies,", #Entities.Bosses, "alphas,", #Entities.Ores, "ores")

task.spawn(espLoop)
task.spawn(safetyLoop)
task.spawn(bossAlertLoop)
task.spawn(autoLootLoop)

LocalPlayer.Idled:Connect(function()
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new(0, 0))
    end)
end)

LocalPlayer.OnTeleport:Connect(function()
    auraRun += 1
    farmRun += 1
    clearEspKind(nil)
    setNoclip(false)
    saveConfig()
end)

task.spawn(function()
    while not unloaded do
        task.wait(30)
        saveConfig()
    end
end)

Rayfield:Notify({
    Title = "Frozy Hub v2 | Made by @p3py",
    Content = string.format("%d ms scan | %d enemies · %d alphas · %d ores · %d trees",
        math.floor(Detected.LastScanMs), #Entities.Enemies, #Entities.Bosses, #Entities.Ores, #Entities.Trees),
    Duration = 6,
})
dbg("fully loaded")
