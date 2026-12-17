-- Frozy Hub | Fated Realms
-- Made by @p3py
local function log(...) print("[Frozy Hub]", ...) end
log("starting")

repeat task.wait() until game:IsLoaded() and game:GetService("Players").LocalPlayer

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local VIM = game:GetService("VirtualInputManager")
local LP = Players.LocalPlayer
local env = (getgenv and getgenv()) or _G

-- re-running replaces the previous instance instead of silently returning
if env.FrozyUnload then pcall(env.FrozyUnload) end

local function httpGet(url)
    local done, body = false, nil
    task.spawn(function()
        local ok, r = pcall(function() return game:HttpGet(url) end)
        if ok then body = r else warn("[Frozy Hub] HTTP:", r) end
        done = true
    end)
    local t0 = os.clock()
    while not done and os.clock() - t0 < 10 do task.wait(0.05) end
    return body
end

local WindUI
for _, url in ipairs({
    "https://github.com/Footagesus/WindUI/releases/latest/download/main.lua",
    "https://raw.githubusercontent.com/Footagesus/WindUI/main/dist/main.lua",
}) do
    local src = httpGet(url)
    log("downloaded", src and #src or 0, "bytes")
    if src then
        local fn, err = loadstring(src)
        if fn then
            local ok, lib = pcall(fn)
            if ok and type(lib) == "table" then WindUI = lib break end
            warn("[Frozy Hub] UI run failed:", lib)
        else
            warn("[Frozy Hub] UI compile failed:", err)
        end
    end
end
if not WindUI then warn("[Frozy Hub] no UI library, stopping") return end
log("WindUI loaded")

local Config = {
    Aura = false, Range = 25, Hover = 4, AttackDelay = 0.3, Abilities = true, AbilityDelay = 0.8,
    PlayerBuffer = 15, Teleport = false, BigHitbox = false, Reach = 30,
    Farm = false, FarmMode = "Ore", FarmRange = 500,
    Safety = true, SafeHP = 25, Escape = true, EscapeRange = 80, EscapeHP = 60,
    Eat = true, EatHP = 45, Noclip = false, Loot = false, Alert = true,
    EspRange = 1000, Esp = { Boss = false, Ore = false, Tree = false, Bush = false, Loot = false },
}

local unloaded, connections, billboards, alerted = false, {}, {}, {}
local Found = { Enemy = {}, Boss = {}, Ore = {}, Tree = {}, Bush = {}, Loot = {}, Animal = {} }
local safePos, pausedUntil, lastTeleport = nil, 0, 0

local function char() return LP.Character end
local function root() local c = char() return c and c:FindFirstChild("HumanoidRootPart") end
local function hum() local c = char() return c and c:FindFirstChildOfClass("Humanoid") end
local function hpPct()
    local h = hum()
    return (h and h.MaxHealth > 0) and h.Health / h.MaxHealth * 100 or 100
end
-- dead, removed, or hidden until respawn
local function gone(i)
    if not i or not i:IsDescendantOf(workspace) then return true end
    local left = i:GetAttribute("HitsLeft") or (i:GetAttribute("NodeType") and i:GetAttribute("Health"))
    if left and left <= 0 then return true end
    local h = i:FindFirstChildOfClass("Humanoid")
    if h then return h.Health <= 0 end
    if i:IsA("BasePart") and i.Transparency < 1 then return false end
    local hasPart = i:IsA("BasePart")
    for _, d in ipairs(i:GetDescendants()) do
        if d:IsA("BasePart") then
            if d.Transparency < 1 then return false end
            hasPart = true
        end
    end
    return hasPart
end

local function partOf(i)
    if gone(i) then return nil end
    if i:IsA("BasePart") then return i end
    if i:IsA("Model") then
        return i:FindFirstChild("HumanoidRootPart") or i.PrimaryPart or i:FindFirstChildWhichIsA("BasePart", true)
    end
end
local function dist(i)
    local r, p = root(), partOf(i)
    return (r and p) and (r.Position - p.Position).Magnitude or math.huge
end

-- whole-word matching, so "store" is not an ore and "dialog" is not a log
local function words(name)
    local set = {}
    for w in name:gsub("(%l)(%u)", "%1 %2"):lower():gmatch("%a+") do set[w] = true end
    return set
end
local function has(set, list)
    for w in list:gmatch("%a+") do
        if set[w] or set[w .. "s"] then return true end
    end
    return false
end

local function classify(i)
    if not (i:IsA("Model") or i:IsA("BasePart")) then return end
    for _, p in ipairs(Players:GetPlayers()) do
        if p.Character and (i == p.Character or i:IsDescendantOf(p.Character)) then return end
    end
    -- the game's own tags, seen in Workspace.HarvestNodes and Workspace.MapHittables
    local node, hittable = i:GetAttribute("NodeType"), i:GetAttribute("HittableType")
    if node then
        if tostring(node):find("Deposit") then table.insert(Found.Ore, i) end
        return
    end
    if hittable then
        local list = Found[tostring(hittable)]
        if list then table.insert(list, i) end
        return
    end
    if i:FindFirstAncestor("HarvestNodes") or i:FindFirstAncestor("MapHittables") then return end
    local h = i:IsA("Model") and i:FindFirstChildOfClass("Humanoid")
    local w = words(i.Name)
    if h then
        if has(w, "hog wolf crocodile crab turtle drake boar deer rabbit bear beast") then table.insert(Found.Animal, i) end
        local boss = h.MaxHealth >= 500 or i:GetAttribute("Boss") == true
            or has(w, "alpha boss leviathan rooster serpent warlord titan")
        table.insert(boss and Found.Boss or Found.Enemy, i)
        return
    end
    -- skip body parts and children of something already classified
    local m = i:FindFirstAncestorOfClass("Model")
    if m and (m:FindFirstChildOfClass("Humanoid") or words(m.Name)[next(w) or ""]) then return end
    if has(w, "deposit ore mineral meteor copper iron gold ebony starveil sunlit stone rock crystal") then
        table.insert(Found.Ore, i)
    elseif has(w, "tree darkwood fir log oak pine") then
        table.insert(Found.Tree, i)
    elseif has(w, "bush herb fiber plant") then
        table.insert(Found.Bush, i)
    elseif has(w, "loot drop coin gem chest bag crate pickup relic rune scroll grimoire shard essence trophy") then
        table.insert(Found.Loot, i)
    end
end

local scanning = false
local function scan()
    if scanning then return end
    scanning = true
    local old, new = Found, {}
    for k in pairs(old) do new[k] = {} end
    for n, i in ipairs(workspace:GetDescendants()) do
        Found = new
        pcall(classify, i)
        Found = old
        if n % 3000 == 0 then task.wait() end
    end
    Found = new
    if not safePos then
        local s = workspace:FindFirstChildWhichIsA("SpawnLocation", true)
        local r = root()
        safePos = s and s.Position + Vector3.new(0, 5, 0) or (r and r.Position)
    end
    scanning = false
end

local function alive(m)
    local h = m.Parent and m:FindFirstChildOfClass("Humanoid")
    return h and h.Health > 0
end
local function playerNear(pos, range)
    for _, p in ipairs(Players:GetPlayers()) do
        local r = p ~= LP and p.Character and p.Character:FindFirstChild("HumanoidRootPart")
        if r and (r.Position - pos).Magnitude <= range then return true end
    end
    return false
end
local function nearest(list, range, filter)
    local best, bestD = nil, range
    for _, i in ipairs(list) do
        local d = dist(i)
        if d <= bestD and (not filter or filter(i)) then best, bestD = i, d end
    end
    return best
end

local TIERS = { stone = 1, copper = 2, iron = 3, gold = 4, ebony = 5, starveil = 6 }
local ORE_REQ = { stone = 1, copper = 1, iron = 2, gold = 3, ebony = 4, starveil = 5, meteor = 5, sunlit = 6 }
local function bestPickaxe()
    local best, tier = nil, 0
    for _, box in ipairs({ LP:FindFirstChild("Backpack"), char() }) do
        for _, t in ipairs(box:GetChildren()) do
            local n = t.Name:lower()
            if t:IsA("Tool") and n:find("pick") then
                for k, v in pairs(TIERS) do
                    if n:find(k) and v > tier then best, tier = t, v end
                end
            end
        end
    end
    return best, tier
end
local function oreAllowed(i)
    local _, tier = bestPickaxe()
    local req = 1
    for w in pairs(words(i.Name)) do req = math.max(req, ORE_REQ[w] or 1) end
    return tier == 0 or req <= tier
end

local function press(key)
    pcall(function()
        VIM:SendKeyEvent(true, key, false, game)
        task.wait(0.05)
        VIM:SendKeyEvent(false, key, false, game)
    end)
end

local lastAbility, eating = 0, false
local function attack(target, hover)
    local r, p, h = root(), partOf(target), hum()
    if not (r and p and h) or playerNear(p.Position, Config.PlayerBuffer) then return end
    local pos = p.Position + Vector3.new(0, hover, 2)
    if not Config.Teleport then pos = r.Position end
    r.CFrame = CFrame.lookAt(pos, Vector3.new(p.Position.X, pos.Y, p.Position.Z))
    r.AssemblyLinearVelocity = Vector3.zero
    local tool = char():FindFirstChildOfClass("Tool")
    if not tool or tool.Name:lower():find("pick") then
        for _, t in ipairs(LP.Backpack:GetChildren()) do
            local n = t.Name:lower()
            if t:IsA("Tool") and (n:find("sword") or n:find("spear") or n:find("dagger") or n:find("axe")) and not n:find("pick") then
                h:EquipTool(t)
                tool = t
                break
            end
        end
    end
    if tool then tool:Activate() end
    if Config.Abilities and os.clock() - lastAbility >= Config.AbilityDelay then
        lastAbility = os.clock()
        for _, k in ipairs({ Enum.KeyCode.Q, Enum.KeyCode.F, Enum.KeyCode.R }) do press(k) end
    end
end

local function teleportSafe(force)
    local r = root()
    if r and safePos and (force or os.clock() - lastTeleport > 3) then
        lastTeleport, pausedUntil = os.clock(), os.clock() + 2
        r.CFrame = CFrame.new(safePos)
    end
end

local function eat()
    local h = hum()
    if not h then return end
    for _, t in ipairs(LP.Backpack:GetChildren()) do
        local w = words(t.Name)
        if t:IsA("Tool") and has(w, "bandage food meat bread berry berries stew potion ration cooked raw apple fish") then
            h:EquipTool(t)
            task.wait(0.2)
            t:Activate()
            task.wait(1)
            h:UnequipTools()
            return
        end
    end
end

local function equipNamed(word)
    local h = hum()
    if not h then return end
    for _, box in ipairs({ char(), LP.Backpack }) do
        for _, t in ipairs(box:GetChildren()) do
            local w = words(t.Name)
            local n = t.Name:lower()
            if t:IsA("Tool") and n:find(word) and not (word == "axe" and n:find("pickaxe")) then
                if t.Parent ~= char() then h:EquipTool(t) end
                return t
            end
        end
    end
end

local function harvest(target)
    local r, p = root(), partOf(target)
    if not (r and p) then return end
    r.CFrame = CFrame.lookAt(p.Position + Vector3.new(0, 3, 4), p.Position)
    task.wait(0.2)
    if firetouchinterest and root() and p.Parent then
        firetouchinterest(root(), p, 0)
        firetouchinterest(root(), p, 1)
    end
    local prompt = target:FindFirstChildWhichIsA("ProximityPrompt", true)
    local click = target:FindFirstChildWhichIsA("ClickDetector", true)
    if prompt and fireproximityprompt then
        prompt.HoldDuration = 0
        fireproximityprompt(prompt)
    elseif click and fireclickdetector then
        fireclickdetector(click)
    else
        local tool = char():FindFirstChildOfClass("Tool")
        if tool then tool:Activate() end
    end
end

local function loop(delayFn, body)
    task.spawn(function()
        while not unloaded do
            local ok, err = pcall(body)
            if not ok then warn("[Frozy Hub] loop:", err) end
            task.wait(delayFn())
        end
    end)
end

local COLORS = {
    Boss = Color3.fromRGB(255, 80, 80), Ore = Color3.fromRGB(255, 200, 60),
    Tree = Color3.fromRGB(90, 220, 120), Bush = Color3.fromRGB(180, 240, 100),
    Loot = Color3.fromRGB(90, 200, 255),
}

local function clearEsp()
    for i, b in pairs(billboards) do b:Destroy() billboards[i] = nil end
end

-- custom theme; if this WindUI version rejects it, the built-in Dark is used
local hex = Color3.fromHex
local themed = pcall(function()
    WindUI:AddTheme({
        Name = "Frost",
        Accent = hex("#38bdf8"), Background = hex("#0b1020"), Dialog = hex("#111827"),
        Outline = hex("#7dd3fc"), Text = hex("#f1f5f9"), Placeholder = hex("#64748b"),
        Button = hex("#1e293b"), Icon = hex("#7dd3fc"),
    })
end)

local Window = WindUI:CreateWindow({ Title = "Frozy Hub", Author = "@p3py", Folder = "FrozyHub",
    Size = UDim2.fromOffset(580, 420), Theme = themed and "Frost" or "Dark", Acrylic = false, HideSearchBar = false, Icon = "snowflake",
    SideBarWidth = 160, Transparent = true,
    OpenButton = { Title = "Frozy Hub", Enabled = true, Draggable = true,
        Color = ColorSequence.new(Color3.fromRGB(80, 200, 255), Color3.fromRGB(140, 110, 255)) } })
pcall(function() Window:Tag({ Title = "v2", Color = hex("#38bdf8") }) end)
log("window created")

local function tab(name, icon) return Window:Tab({ Title = name, Icon = icon }) end
local function section(t, name) t:Section({ Title = name }) end
local function toggle(t, title, tbl, key)
    return t:Toggle({ Title = title, Value = tbl[key], Callback = function(v) tbl[key] = v end })
end
local function slider(t, title, key, min, max, step)
    t:Slider({ Title = title, Step = step or 1, Value = { Min = min, Max = max, Default = Config[key] },
        Callback = function(v) Config[key] = tonumber(v) or Config[key] end })
end

local combat = tab("Combat", "swords")
section(combat, "Targeting")
local auraToggle = toggle(combat, "Kill Aura (NPCs)", Config, "Aura")
toggle(combat, "Teleport to target", Config, "Teleport")
slider(combat, "Aura range", "Range", 5, 150)
toggle(combat, "Big NPC hitbox", Config, "BigHitbox")
slider(combat, "Hitbox reach", "Reach", 5, 100)
slider(combat, "Hover height", "Hover", 0, 10)
slider(combat, "Attack delay", "AttackDelay", 0.05, 1, 0.05)
section(combat, "Attack")
toggle(combat, "Abilities Q/F/R", Config, "Abilities")
slider(combat, "Ability delay", "AbilityDelay", 0.3, 3, 0.1)

local esp = tab("ESP", "eye")
section(esp, "Show")
for _, kind in ipairs({ "Boss", "Ore", "Tree", "Bush", "Loot" }) do toggle(esp, kind, Config.Esp, kind) end
slider(esp, "Range", "EspRange", 100, 5000, 100)

local farm = tab("Farm", "pickaxe")
section(farm, "Gathering")
local farmToggle = toggle(farm, "Auto Farm", Config, "Farm")
farm:Dropdown({ Title = "Mode", Values = { "Ore", "Tree", "Bush", "Loot", "Animal", "Boss" }, Value = "Ore",
    Callback = function(v) Config.FarmMode = v end })
slider(farm, "Farm range", "FarmRange", 50, 2000, 50)
toggle(farm, "Auto-loot within 50", Config, "Loot")

local safety = tab("Safety", "shield")
section(safety, "Escape")
toggle(safety, "Low HP teleport", Config, "Safety")
slider(safety, "Safe HP %", "SafeHP", 5, 90)
toggle(safety, "PvP Escape", Config, "Escape")
slider(safety, "Escape range", "EscapeRange", 20, 300, 10)
slider(safety, "Escape HP %", "EscapeHP", 10, 100, 5)
section(safety, "Recovery and movement")
toggle(safety, "Auto eat", Config, "Eat")
slider(safety, "Eat HP %", "EatHP", 10, 90, 5)
toggle(safety, "Noclip", Config, "Noclip")
safety:Button({ Title = "Set safe point here", Callback = function() local r = root() if r then safePos = r.Position end end })
safety:Button({ Title = "Teleport to safe point", Callback = function() teleportSafe(true) end })

local info = tab("Info", "info")
section(info, "Hotkeys: F1 aura, F2 farm, F3 panic")
toggle(info, "Boss alert", Config, "Alert")
info:Button({ Title = "Scan now", Callback = scan })
info:Button({ Title = "Print summary", Callback = function()
    for k, l in pairs(Found) do log(k, #l) end
    log("safePos", safePos, "pick tier", select(2, bestPickaxe()))
end })

table.insert(connections, UIS.InputBegan:Connect(function(input, typing)
    if typing then return end
    if input.KeyCode == Enum.KeyCode.F1 then auraToggle:Set(not Config.Aura)
    elseif input.KeyCode == Enum.KeyCode.F2 then farmToggle:Set(not Config.Farm)
    elseif input.KeyCode == Enum.KeyCode.F3 then
        auraToggle:Set(false) farmToggle:Set(false) Config.Loot = false
        teleportSafe(true)
    end
end))

-- only non-player Humanoid models are ever in Found.Boss / Found.Enemy
local resized = {}
local function restoreHitboxes()
    for part, old in pairs(resized) do
        part.Size, part.Transparency, part.CanCollide = old[1], old[2], old[3]
    end
    table.clear(resized)
end
loop(function() return 0.5 end, function()
    if not Config.BigHitbox then restoreHitboxes() return end
    for part, old in pairs(resized) do
        local m = part.Parent
        if not (m and alive(m)) then
            part.Size, part.Transparency, part.CanCollide = old[1], old[2], old[3]
            resized[part] = nil
        end
    end
    for _, list in ipairs({ Found.Boss, Found.Enemy }) do
        for _, m in ipairs(list) do
            local part = m:FindFirstChild("HumanoidRootPart")
            if part and alive(m) and not Players:GetPlayerFromCharacter(m) then
                resized[part] = resized[part] or { part.Size, part.Transparency, part.CanCollide }
                part.Size = Vector3.one * Config.Reach * 2
                part.Transparency, part.CanCollide = 0.9, false
            end
        end
    end
end)

local collided = {}
table.insert(connections, RunService.Stepped:Connect(function()
    if Config.Noclip and char() then
        for _, p in ipairs(char():GetDescendants()) do
            if p:IsA("BasePart") and p.CanCollide then collided[p] = true p.CanCollide = false end
        end
    elseif next(collided) then
        for p in pairs(collided) do p.CanCollide = true end
        table.clear(collided)
    end
end))

-- snow inside the window, behind the controls
local main = Window.UIElements and Window.UIElements.Main
local snow = Instance.new("Frame")
snow.Name, snow.Size, snow.BackgroundTransparency = "FrozySnow", UDim2.fromScale(1, 1), 1
snow.ClipsDescendants, snow.ZIndex = true, 0
if main then snow.Parent = main else warn("[Frozy Hub] window frame not found, snow off") end
local flakes = {}
for i = 1, 18 do
    local f = Instance.new("Frame")
    local size = math.random(2, 4)
    f.Size, f.BorderSizePixel = UDim2.fromOffset(size, size), 0
    f.BackgroundColor3, f.BackgroundTransparency = Color3.new(1, 1, 1), math.random(50, 80) / 100
    Instance.new("UICorner", f).CornerRadius = UDim.new(1, 0)
    f.ZIndex = 0
    f.Parent = snow
    flakes[i] = { f = f, x = math.random(), y = math.random(), speed = size * 0.018, phase = math.random() * 6 }
end
table.insert(connections, RunService.RenderStepped:Connect(function(dt)
    if not snow.Visible then return end
    for _, k in ipairs(flakes) do
        k.y += k.speed * dt
        if k.y > 1 then k.y, k.x = -0.02, math.random() end
        k.f.Position = UDim2.fromScale(k.x + math.sin(os.clock() + k.phase) * 0.01, k.y)
    end
end))
section(info, "Visuals")
info:Toggle({ Title = "Snow effect", Value = true, Callback = function(v) snow.Visible = v end })

env.FrozyUnload = function()
    unloaded = true
    restoreHitboxes()
    for _, c in ipairs(connections) do c:Disconnect() end
    for p in pairs(collided) do p.CanCollide = true end
    clearEsp()
    snow:Destroy()
    pcall(function() Window:Destroy() end)
end

scan()
log("scan done:", #Found.Enemy, "enemies,", #Found.Boss, "bosses,", #Found.Ore, "ores")

loop(function() return 5 end, scan)

-- one movement loop, so aura and farm never fight over your position
local lastMoved, lastTarget = 0, nil
local skipped = setmetatable({}, { __mode = "k" })
local function fresh(i) return (skipped[i] or 0) < os.clock() end
local function fightable(m)
    local p = partOf(m)
    return alive(m) and p and not playerNear(p.Position, Config.PlayerBuffer)
end
loop(function() return Config.AttackDelay end, function()
    if os.clock() < pausedUntil or not root() then return end
    if Config.Aura then
        local t = nearest(Found.Boss, Config.Range, fightable) or nearest(Found.Enemy, Config.Range, fightable)
        if t then attack(t, Config.Hover) return end
    end
    if Config.Loot then
        local drop = nearest(Found.Loot, 50, fresh)
        if drop then
            harvest(drop)
            skipped[drop] = os.clock() + 10
            return
        end
    end
    if not Config.Farm then return end
    local mode = Config.FarmMode
    if mode == "Boss" or mode == "Animal" then
        local t = nearest(Found[mode], Config.FarmRange, fightable)
        if t then attack(t, math.min(Config.Hover, 4)) end
        return
    end
    local t = nearest(Found[mode], Config.FarmRange, function(i) return fresh(i) and (mode ~= "Ore" or oreAllowed(i)) end)
    if not t then return end
    if mode == "Tree" then equipNamed("axe") end
    if mode == "Ore" then
        if select(2, bestPickaxe()) == 0 then equipNamed("pick") end
        local pick = bestPickaxe()
        if pick and pick.Parent ~= char() then hum():EquipTool(pick) end
    end
    if t ~= lastTarget then lastTarget, lastMoved = t, os.clock() end
    harvest(t)
    local held = char():FindFirstChildOfClass("Tool")
    if held and (mode == "Tree" or mode == "Ore") then held:Activate() end
    -- stuck on the same node too long: hop up and let the next scan re-pick
    if os.clock() - lastMoved > 15 then
        skipped[t] = os.clock() + 60
        root().CFrame += Vector3.new(0, 20, 0)
    end
end)

loop(function() return 0.2 end, function()
    if not root() then return end
    local hp = hpPct()
    if Config.Safety and hp <= Config.SafeHP then teleportSafe() end
    if Config.Escape and hp <= Config.EscapeHP and playerNear(root().Position, Config.EscapeRange) then teleportSafe() end
    if Config.Eat and hp <= Config.EatHP and not eating then
        eating = true
        task.spawn(function() pcall(eat) eating = false end)
    end
end)

loop(function() return 0.5 end, function()
    local seen = {}
    for kind, on in pairs(Config.Esp) do
        if on then
            for _, i in ipairs(Found[kind]) do
                local p, d = partOf(i), dist(i)
                if p and d <= Config.EspRange then
                    local b = billboards[i]
                    if not b or not b.Parent then
                        b = Instance.new("BillboardGui")
                        b.Size, b.AlwaysOnTop, b.Adornee = UDim2.fromOffset(160, 30), true, p
                        local l = Instance.new("TextLabel")
                        l.Name, l.Size, l.BackgroundTransparency = "label", UDim2.fromScale(1, 1), 1
                        l.TextColor3, l.TextStrokeTransparency, l.TextSize = Color3.new(1, 1, 1), 0, 13
                        l.Parent = b
                        b.Parent = LP:WaitForChild("PlayerGui")
                        b.ResetOnSpawn = false
                        billboards[i] = b
                    end
                    b.label.TextColor3 = COLORS[kind]
                    b.label.Text = string.format("%s [%s %d]", i.Name, kind, d)
                    seen[i] = true
                end
            end
        end
    end
    for i, b in pairs(billboards) do
        if not seen[i] then b:Destroy() billboards[i] = nil end
    end
end)

loop(function() return 3 end, function()
    if not Config.Alert then return end
    for _, b in ipairs(Found.Boss) do
        if alive(b) and os.clock() - (alerted[b.Name] or -60) >= 60 then
            alerted[b.Name] = os.clock()
            WindUI:Notify({ Title = "Boss", Content = b.Name, Duration = 5 })
        end
    end
end)

-- game screens can hide or disable other GUIs: move the menu out of reach and keep it enabled
local gui = main and main:FindFirstAncestorWhichIsA("ScreenGui")
if gui then
    if gethui then pcall(function() gui.Parent = gethui() end) end
    loop(function() return 0.2 end, function()
        if gui.Parent and not gui.Enabled then
            log("menu was disabled, restoring")
            gui.Enabled = true
        end
    end)
else
    warn("[Frozy Hub] menu ScreenGui not found, guard off")
end

log("fully loaded")
