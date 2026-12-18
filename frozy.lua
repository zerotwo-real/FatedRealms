-- Frozy Hub | Fated Realms
-- Made by @p3py
-- UI: OasisUI v1.9.1
local function log(...) print("[Frozy Hub]", ...) end
log("starting")

repeat task.wait() until game:IsLoaded() and game:GetService("Players").LocalPlayer

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local VIM = game:GetService("VirtualInputManager")
local LP = Players.LocalPlayer
local env = (getgenv and getgenv()) or _G
local isMobile = UIS.TouchEnabled and not UIS.KeyboardEnabled
log("mobile:", isMobile)

if env.FrozyUnload then pcall(env.FrozyUnload) end

local OasisUI
for _, url in ipairs({
    "https://raw.githubusercontent.com/Mold53/OasisUI/v1.9.1/dist/OasisUI.lua",
    "https://cdn.jsdelivr.net/gh/Mold53/OasisUI@v1.9.1/dist/OasisUI.lua",
}) do
    local ok, src = pcall(function() return game:HttpGet(url) end)
    if ok and type(src) == "string" and #src > 0 then
        local fn, err = loadstring(src)
        if fn then
            local ok2, lib = pcall(fn)
            if ok2 and type(lib) == "table" then OasisUI = lib break end
            warn("[Frozy Hub] OasisUI run failed:", lib)
        else
            warn("[Frozy Hub] OasisUI compile failed:", err)
        end
    end
end
if not OasisUI then warn("[Frozy Hub] no OasisUI, stopping") return end
log("OasisUI loaded", tostring(OasisUI.Version))

local Config = {
    Aura = false, Range = 25, Hover = 4, AttackDelay = 0.3, Abilities = true, AbilityDelay = 0.8,
    PlayerBuffer = 30, Teleport = false, BigHitbox = false, Reach = 30,
    Farm = false, FarmMode = "Ore", FarmRange = 2000,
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

-- mob bodies in this game have no Humanoid: they are Models named like Pig-MobModel-Model or BanditBody
local ANIMAL_NAMES = { Pig = true, Hog = true, Wolf = true, Chicken = true, Rat = true }
local function isMobModel(m)
    return m:IsA("Model") and (m.Name == "BanditBody" or m.Name:find("-MobModel-Model", 1, true) ~= nil)
        and m:FindFirstChild("HumanoidRootPart") ~= nil
end

local function gone(i)
    if not i or not i:IsDescendantOf(workspace) then return true end
    for _, attr in ipairs({ "Destroyed", "Harvested", "Collected", "Depleted", "Dead", "Empty" }) do
        if i:GetAttribute(attr) == true then return true end
    end
    local left = i:GetAttribute("HitsLeft") or (i:GetAttribute("NodeType") and i:GetAttribute("Health"))
    if left and left <= 0 then return true end
    local h = i:FindFirstChildOfClass("Humanoid")
    if h then return h.Health <= 0 end
    if i:IsA("Model") and isMobModel(i) then return false end
    local hasPart, visible = false, 0
    if i:IsA("BasePart") then
        hasPart = true
        if i.Transparency < 1 then visible = visible + 1 end
    end
    for _, d in ipairs(i:GetDescendants()) do
        if d:IsA("BasePart") then
            hasPart = true
            if d.Transparency < 1 then visible = visible + 1 end
        end
    end
    if hasPart and visible == 0 then return true end
    return false
end

-- NPCs: HRP so aim/hit is at character centre
-- non-NPC models (trees, ore, bushes): lowest visible part = trunk/base, not canopy
local function partOf(i)
    if gone(i) then return nil end
    if i:IsA("BasePart") then return i end
    if i:IsA("Model") then
        if isMobModel(i) then return i:FindFirstChild("HumanoidRootPart") end
        if i:FindFirstChildOfClass("Humanoid") then
            return i:FindFirstChild("HumanoidRootPart") or i.PrimaryPart or i:FindFirstChildWhichIsA("BasePart", true)
        end
        local best, bestY = nil, math.huge
        for _, d in ipairs(i:GetDescendants()) do
            if d:IsA("BasePart") and d.Transparency < 1 and d.Position.Y < bestY then
                best, bestY = d, d.Position.Y
            end
        end
        return best or i.PrimaryPart or i:FindFirstChildWhichIsA("BasePart", true)
    end
end
local function dist(i)
    local r, p = root(), partOf(i)
    return (r and p) and (r.Position - p.Position).Magnitude or math.huge
end

local function isPlayer(i)
    if not i then return false end
    local ok, p = pcall(function() return Players:GetPlayerFromCharacter(i) end)
    if ok and p then return true end
    local model = i:IsA("Model") and i or i:FindFirstAncestorOfClass("Model")
    if model then
        local ok2, p2 = pcall(function() return Players:GetPlayerFromCharacter(model) end)
        if ok2 and p2 then return true end
        local byName = Players:FindFirstChild(model.Name)
        if byName and byName:IsA("Player") then return true end
        if model:GetAttribute("Player") then return true end
    end
    if i:GetAttribute("Player") then return true end
    for _, pl in ipairs(Players:GetPlayers()) do
        local c = pl.Character
        if c and (i == c or i:IsDescendantOf(c)) then return true end
    end
    return false
end

local function words(name)
    local set = {}
    for w in name:gsub("(%l)(%u)", "%1 %2"):lower():gmatch("%a+") do set[w] = true end
    return set
end
local function has(set, list)
    for w in list:gmatch("%a+") do
        if set[w] or set[w .. "s"] or set[w .. "es"] then return true end
    end
    return false
end

local ORE_KW = "deposit ore mineral meteor copper iron gold ebony starveil sunlit stone rock crystal"
local TREE_KW = "tree darkwood fir log oak pine"
local BUSH_KW = "bush herb fiber plant"
local LOOT_KW = "loot drop coin gem chest bag crate pickup relic rune scroll grimoire shard essence trophy"
local ANIMAL_KW = "hog wolf crocodile crab turtle drake boar deer rabbit bear beast"
local BOSS_KW = "alpha boss leviathan rooster serpent warlord titan"

local function classify(i, into)
    into = into or Found
    if not (i:IsA("Model") or i:IsA("BasePart")) then return end
    if isPlayer(i) then return end

    -- mobs: classify the body model once, ignore its parts
    local owner = i:IsA("Model") and i or i:FindFirstAncestorOfClass("Model")
    if owner and isMobModel(owner) then
        if owner == i then
            table.insert(into.Enemy, i)
            if ANIMAL_NAMES[i.Name:match("^(%a+)-")] then table.insert(into.Animal, i) end
        end
        return
    end

    local node, hittable = i:GetAttribute("NodeType"), i:GetAttribute("HittableType")
    if node then
        local ns = tostring(node):lower()
        if ns:find("deposit") or ns:find("ore") or ns:find("mineral") or ns:find("meteor") then
            table.insert(into.Ore, i) return
        elseif ns:find("tree") or ns:find("wood") then
            table.insert(into.Tree, i) return
        elseif ns:find("bush") or ns:find("herb") or ns:find("plant") then
            table.insert(into.Bush, i) return
        end
    end
    if hittable then
        local list = into[tostring(hittable)]
        if list then table.insert(list, i) return end
    end

    local h = i:IsA("Model") and i:FindFirstChildOfClass("Humanoid")
    local w = words(i.Name)
    if h then
        if has(w, ANIMAL_KW) then table.insert(into.Animal, i) end
        local boss = h.MaxHealth >= 500 or i:GetAttribute("Boss") == true or has(w, BOSS_KW)
        table.insert(boss and into.Boss or into.Enemy, i)
        return
    end

    if i:FindFirstAncestor("HarvestNodes") or i:FindFirstAncestor("MapHittables") then
        if has(w, ORE_KW) then table.insert(into.Ore, i)
        elseif has(w, TREE_KW) then table.insert(into.Tree, i)
        elseif has(w, BUSH_KW) then table.insert(into.Bush, i) end
        return
    end

    local m = i:FindFirstAncestorOfClass("Model")
    if m and m:FindFirstChildOfClass("Humanoid") then return end

    if has(w, ORE_KW) then table.insert(into.Ore, i)
    elseif has(w, TREE_KW) then table.insert(into.Tree, i)
    elseif has(w, BUSH_KW) then table.insert(into.Bush, i)
    elseif has(w, LOOT_KW) then table.insert(into.Loot, i) end
end

local scanning = false
local lastScan = 0
local function scan()
    if scanning then return end
    scanning = true
    local new = {}
    for k in pairs(Found) do new[k] = {} end
    for n, i in ipairs(workspace:GetDescendants()) do
        pcall(classify, i, new)
        if n % 3000 == 0 then task.wait() end
    end
    Found = new
    lastScan = os.clock()
    if not safePos then
        local s = workspace:FindFirstChildWhichIsA("SpawnLocation", true)
        local r = root()
        safePos = s and s.Position + Vector3.new(0, 5, 0) or (r and r.Position)
    end
    scanning = false
end

local function alive(m)
    if not m.Parent then return false end
    local h = m:FindFirstChildOfClass("Humanoid")
    return h == nil or h.Health > 0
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
        if not isPlayer(i) then
            local d = dist(i)
            if d <= bestD and (not filter or filter(i)) then best, bestD = i, d end
        end
    end
    return best
end

local TIERS = { stone = 1, copper = 2, iron = 3, gold = 4, ebony = 5, starveil = 6 }
local ORE_REQ = { stone = 1, copper = 1, iron = 2, gold = 3, ebony = 4, starveil = 5, meteor = 5, sunlit = 6 }

local function bestPickaxe()
    local best, tier = nil, 0
    for _, box in ipairs({ LP:FindFirstChild("Backpack"), char() }) do
        if box then
            for _, t in ipairs(box:GetChildren()) do
                local n = t.Name:lower()
                if t:IsA("Tool") and (n:find("pick") or n:find("mine") or n:find("drill")) then
                    for k, v in pairs(TIERS) do
                        if n:find(k) and v > tier then best, tier = t, v end
                    end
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
    if isMobile then return end
    pcall(function()
        VIM:SendKeyEvent(true, key, false, game)
        task.wait(0.05)
        VIM:SendKeyEvent(false, key, false, game)
    end)
end

local lastAbility = 0

local GuiService = game:GetService("GuiService")
local attackBtn
local warnedAttack = false
local function validAttackButton(g)
    if not g or not g.Parent or g.AbsoluteSize.X < 20 then return false end
    local vp = workspace.CurrentCamera.ViewportSize
    local c = g.AbsolutePosition + g.AbsoluteSize / 2
    return c.X > vp.X * 0.5 and c.Y > vp.Y * 0.4 and c.X < vp.X and c.Y < vp.Y
end
local function findAttackButton()
    if validAttackButton(attackBtn) then return attackBtn end
    attackBtn = nil
    local pg = LP:FindFirstChild("PlayerGui")
    if not pg then return nil end
    for _, d in ipairs(pg:GetDescendants()) do
        if (d:IsA("TextLabel") or d:IsA("TextButton")) and d.Text == "Attack" then
            local g = d:FindFirstAncestorWhichIsA("GuiButton") or d
            if validAttackButton(g) then attackBtn = g return g end
        end
    end
end
local function tapAttack()
    local b = findAttackButton()
    if not b then
        if not warnedAttack then warnedAttack = true log("Attack button not found on screen, not tapping") end
        return false
    end
    local c = b.AbsolutePosition + b.AbsoluteSize / 2 + GuiService:GetGuiInset()
    if not warnedAttack then warnedAttack = true log("tapping Attack at", math.floor(c.X), math.floor(c.Y), b:GetFullName()) end
    return pcall(function()
        VIM:SendTouchEvent(7, 0, c.X, c.Y)
        task.wait(0.03)
        VIM:SendTouchEvent(7, 2, c.X, c.Y)
    end)
end

-- Real swing, as recorded from the game: MeleeStrikeRemote "Start" then "Hit" with the mob's MobReplication folder.
-- Bodies carry no link to their folder, so candidates are matched by mob type and by who the mob is chasing (Data attribute tp).
local RS = game:GetService("ReplicatedStorage")
local swingStep = 0
local function mobCandidates(body)
    local ty = body.Name:match("^(%a+)%-MobModel") or (body.Name == "BanditBody" and "Bandit")
    local folder = RS:FindFirstChild("MobReplication")
    if not (ty and folder) then return {} end
    local mine, free = {}, {}
    for _, f in ipairs(folder:GetChildren()) do
        local d = f:FindFirstChild("Data")
        if d and d:GetAttribute("ty") == ty and (d:GetAttribute("h") or 0) > 0 then
            local tp = d:GetAttribute("tp")
            if tp == LP.Name then table.insert(mine, f)
            elseif tp == nil or tp == "" then table.insert(free, f) end
        end
    end
    -- mobs already chasing you first, then idle ones, capped so we never spray hits
    local out = {}
    for _, f in ipairs(mine) do if #out < 3 then table.insert(out, f) end end
    for _, f in ipairs(free) do if #out < 3 then table.insert(out, f) end end
    return out
end

local function meleeHit(body, tool)
    local remotes = RS:FindFirstChild("Remotes")
    local remote = remotes and remotes:FindFirstChild("MeleeStrikeRemote")
    if not (remote and isMobModel(body)) then return false end
    local list = mobCandidates(body)
    if #list == 0 then return false end
    swingStep = swingStep % 4 + 1
    local weapon = tool and (tool:GetAttribute("WeaponType") or tool.Name) or "Punch"
    pcall(function() remote:FireServer("Start", weapon, { Steps = 4, Step = swingStep, Release = 0.16 }) end)
    task.wait(0.16)
    for _, f in ipairs(list) do
        pcall(function() remote:FireServer("Hit", { f }) end)
    end
    return true
end

local function attack(target, hover)
    if isPlayer(target) then return end
    local model = target:IsA("Model") and target or target:FindFirstAncestorOfClass("Model")
    if model and isPlayer(model) then return end
    local r, p, h = root(), partOf(target), hum()
    if not (r and p and h) or playerNear(p.Position, Config.PlayerBuffer) then return end
    local pos = p.Position + Vector3.new(0, hover, 2)
    if not Config.Teleport then pos = r.Position end
    r.CFrame = CFrame.lookAt(pos, Vector3.new(p.Position.X, pos.Y, p.Position.Z))
    r.AssemblyLinearVelocity = Vector3.zero

    local c = char()
    local tool = c:FindFirstChildOfClass("Tool")
    local justEquipped = false
    if not tool or tool.Name:lower():find("pick") then
        for _, t in ipairs(LP.Backpack:GetChildren()) do
            local n = t.Name:lower()
            if t:IsA("Tool") and (n:find("sword") or n:find("spear") or n:find("dagger") or n:find("axe")) and not n:find("pick") then
                h:EquipTool(t)
                tool, justEquipped = t, true
                break
            end
        end
    end
    if not tool then return end

    if justEquipped then
        local t0 = os.clock()
        while tool.Parent ~= c and os.clock() - t0 < 0.5 do task.wait() end
    end
    tool.Enabled = true

    if not isMobile then
        local cam = workspace.CurrentCamera
        local sp, onScreen = cam:WorldToViewportPoint(p.Position)
        if onScreen then
            VIM:SendMouseButtonEvent(sp.X, sp.Y, 0, true, game, 1)
            task.wait(0.02)
            VIM:SendMouseButtonEvent(sp.X, sp.Y, 0, false, game, 1)
        end
    end
    pcall(function() tool:Activate() end)
    meleeHit(target, tool)

    if Config.Abilities and os.clock() - lastAbility >= Config.AbilityDelay then
        lastAbility = os.clock()
        for _, k in ipairs({ Enum.KeyCode.Q, Enum.KeyCode.F, Enum.KeyCode.R }) do press(k) end
    end
end

local function harvest(target)
    if isPlayer(target) then return end
    local model = target:IsA("Model") and target or target:FindFirstAncestorOfClass("Model")
    if model and isPlayer(model) then return end
    local r, p = root(), partOf(target)
    if not (r and p) then return end
    if playerNear(p.Position, 5) then return end

    local cam = workspace.CurrentCamera
    local sp, onScreen = nil, false
    if not isMobile then
        sp, onScreen = cam:WorldToViewportPoint(p.Position)
        if onScreen then VIM:SendMouseMoveEvent(sp.X, sp.Y, game) end
    end

    r.CFrame = CFrame.lookAt(p.Position + Vector3.new(0, 3, 4), p.Position)
    r.AssemblyLinearVelocity = Vector3.zero
    task.wait(0.15)

    if firetouchinterest and root() and p.Parent then
        pcall(function() firetouchinterest(root(), p, 0) end)
        task.wait(0.02)
        pcall(function() firetouchinterest(root(), p, 1) end)
    end

    local prompt = target:FindFirstChildWhichIsA("ProximityPrompt", true)
    local click = target:FindFirstChildWhichIsA("ClickDetector", true)
    if prompt and fireproximityprompt then
        pcall(function() prompt.HoldDuration = 0 fireproximityprompt(prompt) end)
    end
    if click and fireclickdetector then
        pcall(function() fireclickdetector(click) end)
    end

    local tool = char():FindFirstChildOfClass("Tool")
    if tool and tool.Enabled then pcall(function() tool:Activate() end) end

    if not isMobile and onScreen then
        VIM:SendMouseButtonEvent(sp.X, sp.Y, 0, true, game, 1)
        task.wait(0.02)
        VIM:SendMouseButtonEvent(sp.X, sp.Y, 0, false, game, 1)
    end
end

local function teleportSafe(force)
    local r = root()
    if r and safePos and (force or os.clock() - lastTeleport > 3) then
        lastTeleport, pausedUntil = os.clock(), os.clock() + 2
        r.CFrame = CFrame.new(safePos)
    end
end

local FOOD_KW = "bandage food meat bread berry berries stew potion ration cooked raw apple fish"

local function eat()
    local h = hum()
    if not h then return end
    for _, t in ipairs(LP.Backpack:GetChildren()) do
        local w = words(t.Name)
        if t:IsA("Tool") and has(w, FOOD_KW) then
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
    local c = char()
    for _, box in ipairs({ c, LP.Backpack }) do
        if box then
            for _, t in ipairs(box:GetChildren()) do
                local n = t.Name:lower()
                if t:IsA("Tool") and n:find(word) and not (word == "axe" and n:find("pickaxe")) then
                    if t.Parent ~= c then
                        h:EquipTool(t)
                        local t0 = os.clock()
                        while t.Parent ~= c and os.clock() - t0 < 0.5 do task.wait() end
                    end
                    return t
                end
            end
        end
    end
end

-- fallback when no tool name matches: equip the first non-food tool
local function equipAnyTool()
    local h = hum()
    if not h or char():FindFirstChildOfClass("Tool") then return end
    for _, t in ipairs(LP.Backpack:GetChildren()) do
        if t:IsA("Tool") and not has(words(t.Name), FOOD_KW) then
            h:EquipTool(t)
            local t0 = os.clock()
            while t.Parent ~= char() and os.clock() - t0 < 0.5 do task.wait() end
            return t
        end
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

local function pickValue(v)
    if type(v) == "table" then return v.Value or v.value or v[1] end
    return v
end

-- ============================================================
-- DUMP BUILDERS
-- ============================================================
local function buildDump()
    local L = {}
    local function add(s) L[#L + 1] = s end

    add("=== COUNTS ===")
    for k, list in pairs(Found) do add(k .. ": " .. #list) end

    add("")
    add("=== SAMPLE OBJECTS (up to 40) ===")
    local taken = 0
    for _, d in ipairs(workspace:GetDescendants()) do
        if taken >= 40 then break end
        if (d:IsA("Model") or d:IsA("BasePart")) and not isPlayer(d) then
            local attrs = {}
            local ok, a = pcall(function() return d:GetAttributes() end)
            if ok and a then
                for ak, av in pairs(a) do attrs[#attrs + 1] = ak .. "=" .. tostring(av) end
            end
            if #attrs > 0 or d:IsA("Model") then
                taken = taken + 1
                add(string.format("[%s] %s  attrs: {%s}", d.ClassName, d.Name, table.concat(attrs, ",")))
            end
        end
    end
    if taken == 0 then add("(none — no Models/BaseParts with attributes found)") end

    add("")
    add("=== EQUIPPED TOOL HANDLERS ===")
    local c = char()
    if not c then add("(no character)") else
        local anyTool = false
        for _, t in ipairs(c:GetChildren()) do
            if t:IsA("Tool") then
                anyTool = true
                add("Tool: " .. t.Name)
                for _, sigName in ipairs({ "Activated", "Deactivated", "Equipped", "Unequipped" }) do
                    local sig = t[sigName]
                    if sig then
                        local ok, conns = pcall(function() return getconnections(sig) end)
                        if ok and conns then
                            add("  " .. sigName .. ": " .. #conns .. " connection(s)")
                            for i, conn in ipairs(conns) do
                                if i > 3 then add("    ... (" .. (#conns - 3) .. " more)") break end
                                add("    #" .. i .. " " .. tostring(conn.Function):sub(1, 120))
                            end
                        else
                            add("  " .. sigName .. ": getconnections unavailable")
                        end
                    end
                end
            end
        end
        if not anyTool then add("(no tool equipped — equip a pickaxe/axe first)") end
    end

    add("")
    add("=== BACKPACK ===")
    for _, t in ipairs(LP.Backpack:GetChildren()) do add("Backpack: " .. t.Name) end

    add("")
    add("=== END — screenshot this or tap Copy ===")
    return table.concat(L, "\n")
end

local function showDumpPanel()
    local pg = LP:FindFirstChild("PlayerGui") or game:GetService("CoreGui")
    local old = pg:FindFirstChild("FrozyDump")
    if old then old:Destroy() end

    local screen = Instance.new("ScreenGui")
    screen.Name = "FrozyDump"
    screen.ResetOnSpawn = false
    screen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    screen.Parent = pg

    local frame = Instance.new("Frame")
    frame.Size = UDim2.new(0.92, 0, 0.75, 0)
    frame.Position = UDim2.new(0.04, 0, 0.12, 0)
    frame.BackgroundColor3 = Color3.fromRGB(15, 20, 35)
    frame.BorderSizePixel = 0
    frame.Active = true
    frame.Draggable = true
    frame.ZIndex = 100
    frame.Parent = screen
    Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 10)

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, -140, 0, 32)
    title.Position = UDim2.new(0, 10, 0, 6)
    title.BackgroundTransparency = 1
    title.Text = "Frozy Dump — tap to select"
    title.TextColor3 = Color3.fromRGB(125, 211, 252)
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Font = Enum.Font.GothamBold
    title.TextSize = 15
    title.ZIndex = 101
    title.Parent = frame

    local close = Instance.new("TextButton")
    close.Size = UDim2.new(0, 44, 0, 32)
    close.Position = UDim2.new(1, -50, 0, 6)
    close.BackgroundColor3 = Color3.fromRGB(220, 60, 60)
    close.BorderSizePixel = 0
    close.Text = "X"
    close.TextColor3 = Color3.new(1, 1, 1)
    close.Font = Enum.Font.GothamBold
    close.TextSize = 16
    close.ZIndex = 101
    close.Parent = frame
    Instance.new("UICorner", close).CornerRadius = UDim.new(0, 6)

    local copyBtn = Instance.new("TextButton")
    copyBtn.Size = UDim2.new(0, 80, 0, 32)
    copyBtn.Position = UDim2.new(1, -136, 0, 6)
    copyBtn.BackgroundColor3 = Color3.fromRGB(56, 189, 248)
    copyBtn.BorderSizePixel = 0
    copyBtn.Text = "Copy"
    copyBtn.TextColor3 = Color3.fromRGB(11, 16, 32)
    copyBtn.Font = Enum.Font.GothamBold
    copyBtn.TextSize = 15
    copyBtn.ZIndex = 101
    copyBtn.Parent = frame
    Instance.new("UICorner", copyBtn).CornerRadius = UDim.new(0, 6)

    local tb = Instance.new("TextBox")
    tb.Size = UDim2.new(1, -20, 1, -50)
    tb.Position = UDim2.new(0, 10, 0, 44)
    tb.BackgroundColor3 = Color3.fromRGB(8, 12, 24)
    tb.BorderSizePixel = 0
    tb.TextColor3 = Color3.fromRGB(230, 240, 255)
    tb.Font = Enum.Font.Code
    tb.TextSize = 12
    tb.TextXAlignment = Enum.TextXAlignment.Left
    tb.TextYAlignment = Enum.TextYAlignment.Top
    tb.TextWrapped = true
    tb.MultiLine = true
    tb.TextEditable = true
    tb.ClearTextOnFocus = false
    tb.Text = buildDump()
    tb.ZIndex = 101
    tb.Parent = frame
    Instance.new("UICorner", tb).CornerRadius = UDim.new(0, 6)

    close.MouseButton1Click:Connect(function() screen:Destroy() end)

    copyBtn.MouseButton1Click:Connect(function()
        local text = tb.Text
        local copied = false
        for _, fn in ipairs({ setclipboard, toclipboard, writeclipboard }) do
            if type(fn) == "function" then
                local ok = pcall(fn, text)
                if ok then copied = true break end
            end
        end
        copyBtn.Text = copied and "Copied!" or "N/A"
        task.wait(1.2)
        copyBtn.Text = "Copy"
    end)
end

-- ============================================================
-- OASIS UI
-- ============================================================
local Window = OasisUI:CreateWindow({
    Title = "Frozy Hub",
    Subtitle = "Fated Realms | @p3py",
    Icon = "snowflake",
    Folder = "FrozyHub",
    GuiName = "FrozyHubOasis",
    Theme = "Midnight",
    ThemeOverrides = { Accent = Color3.fromRGB(56, 189, 248) },
    Tags = { { Text = "v2", Color = Color3.fromRGB(56, 189, 248) } },
    ToggleKey = Enum.KeyCode.RightShift,
    User = false,
    Settings = true,
    Search = true,
    AutoLoad = false,
    AutoSave = false,
    CloseAction = "Hide",
    Size = isMobile and UDim2.fromScale(0.9, 0.8) or UDim2.fromOffset(620, 500),
})
log("window created")

-- ============================================================
-- SNOW (desktop only)
-- ============================================================
local function findOasisGui()
    local candidates = {}
    if gethui then
        local ok, g = pcall(gethui)
        if ok and g then candidates[#candidates + 1] = g end
    end
    local ok, pg = pcall(function() return LP:FindFirstChild("PlayerGui") end)
    if ok and pg then candidates[#candidates + 1] = pg end
    local ok2, cg = pcall(function() return game:GetService("CoreGui") end)
    if ok2 and cg then candidates[#candidates + 1] = cg end
    for _, parent in ipairs(candidates) do
        local found = parent:FindFirstChild("FrozyHubOasis")
        if found then return found end
    end
end

local gui
for _ = 1, 30 do
    gui = findOasisGui()
    if gui then break end
    task.wait(0.1)
end

local snow
if gui and not isMobile then
    snow = Instance.new("Frame")
    snow.Name, snow.Size, snow.BackgroundTransparency = "FrozySnow", UDim2.fromScale(1, 1), 1
    snow.ClipsDescendants, snow.ZIndex = true, 0
    snow.Parent = gui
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
end

-- ============================================================
-- COMBAT
-- ============================================================
local combat = Window:Tab({ Title = "Combat", Icon = "swords", Columns = 1 })

local auraModule = combat:Module({
    Title = "Kill Aura (NPCs only)",
    Description = "Attacks nearby NPCs. Never targets players.",
    Icon = "target",
    Flag = "Aura",
    Default = Config.Aura,
    Keybind = { Key = "F1", Mode = "Toggle" },
    Notify = true,
    Callback = function(v) Config.Aura = v == true end,
})
auraModule:Toggle({ Title = "Teleport to target", Default = Config.Teleport, Flag = "Teleport",
    Callback = function(v) Config.Teleport = v == true end })
auraModule:Slider({ Title = "Aura range", Min = 5, Max = 150, Default = Config.Range, Step = 1, Suffix = " studs", Flag = "Range",
    Callback = function(v) Config.Range = tonumber(v) or Config.Range end })
auraModule:Slider({ Title = "Player buffer", Min = 0, Max = 100, Default = Config.PlayerBuffer, Step = 1, Suffix = " studs", Flag = "PlayerBuffer",
    Callback = function(v) Config.PlayerBuffer = tonumber(v) or Config.PlayerBuffer end })
auraModule:Slider({ Title = "Hover height", Min = 0, Max = 10, Default = Config.Hover, Step = 0.5, Flag = "Hover",
    Callback = function(v) Config.Hover = tonumber(v) or Config.Hover end })
auraModule:Slider({ Title = "Attack delay", Min = 0.05, Max = 1, Default = Config.AttackDelay, Step = 0.05, Suffix = "s", Flag = "AttackDelay",
    Callback = function(v) Config.AttackDelay = tonumber(v) or Config.AttackDelay end })

local abilityModule = combat:Module({
    Title = "Abilities Q/F/R",
    Description = "Fires Q, F and R with the attack loop.",
    Icon = "zap",
    Flag = "Abilities",
    Default = Config.Abilities,
    Callback = function(v) Config.Abilities = v == true end,
})
abilityModule:Slider({ Title = "Ability delay", Min = 0.3, Max = 3, Default = Config.AbilityDelay, Step = 0.1, Suffix = "s", Flag = "AbilityDelay",
    Callback = function(v) Config.AbilityDelay = tonumber(v) or Config.AbilityDelay end })

-- ============================================================
-- ESP
-- ============================================================
local esp = Window:Tab({ Title = "ESP", Icon = "eye", Columns = 1 })
local espShow = esp:Section({ Title = "Show", Icon = "eye" })
for _, kind in ipairs({ "Boss", "Ore", "Tree", "Bush", "Loot" }) do
    local k = kind
    espShow:Toggle({
        Title = k,
        Default = Config.Esp[k],
        Flag = "Esp" .. k,
        Callback = function(v) Config.Esp[k] = v == true end,
    })
end
espShow:Slider({ Title = "Range", Min = 100, Max = 5000, Default = Config.EspRange, Step = 100, Suffix = " studs", Flag = "EspRange",
    Callback = function(v) Config.EspRange = tonumber(v) or Config.EspRange end })

-- ============================================================
-- FARM
-- ============================================================
local farm = Window:Tab({ Title = "Farm", Icon = "pickaxe", Columns = 1 })

local farmModule = farm:Module({
    Title = "Auto Farm",
    Description = "Finds the nearest node, harvests it, then moves to the next.",
    Icon = "pickaxe",
    Flag = "Farm",
    Default = Config.Farm,
    Keybind = { Key = "F2", Mode = "Toggle" },
    Notify = true,
    Callback = function(v) Config.Farm = v == true end,
})
farmModule:Dropdown({
    Title = "Mode",
    Values = { "Ore", "Tree", "Bush", "Loot", "Animal", "Boss" },
    Default = Config.FarmMode,
    AllowNone = false,
    Search = false,
    Placeholder = "Select farm mode",
    Flag = "FarmMode",
    Callback = function(v) Config.FarmMode = tostring(pickValue(v)) end,
})
farmModule:Slider({ Title = "Farm range", Min = 50, Max = 10000, Default = Config.FarmRange, Step = 50, Suffix = " studs", Flag = "FarmRange",
    Callback = function(v) Config.FarmRange = tonumber(v) or Config.FarmRange end })
local lootToggle = farmModule:Toggle({ Title = "Auto-loot within 50", Default = Config.Loot, Flag = "Loot",
    Callback = function(v) Config.Loot = v == true end })

-- ============================================================
-- SAFETY
-- ============================================================
local safety = Window:Tab({ Title = "Safety", Icon = "shield", Columns = 1 })

local lowHpModule = safety:Module({
    Title = "Low HP teleport",
    Description = "Teleports to the safe point when HP drops below the threshold.",
    Icon = "heart",
    Flag = "Safety",
    Default = Config.Safety,
    Callback = function(v) Config.Safety = v == true end,
})
lowHpModule:Slider({ Title = "Safe HP %", Min = 5, Max = 90, Default = Config.SafeHP, Step = 1, Suffix = "%", Flag = "SafeHP",
    Callback = function(v) Config.SafeHP = tonumber(v) or Config.SafeHP end })

local pvpModule = safety:Module({
    Title = "PvP Escape",
    Description = "Teleports away when another player is within range and HP is low.",
    Icon = "users",
    Flag = "Escape",
    Default = Config.Escape,
    Callback = function(v) Config.Escape = v == true end,
})
pvpModule:Slider({ Title = "Escape range", Min = 20, Max = 300, Default = Config.EscapeRange, Step = 10, Suffix = " studs", Flag = "EscapeRange",
    Callback = function(v) Config.EscapeRange = tonumber(v) or Config.EscapeRange end })
pvpModule:Slider({ Title = "Escape HP %", Min = 10, Max = 100, Default = Config.EscapeHP, Step = 5, Suffix = "%", Flag = "EscapeHP",
    Callback = function(v) Config.EscapeHP = tonumber(v) or Config.EscapeHP end })

local eatModule = safety:Module({
    Title = "Auto eat",
    Description = "Equips and uses food when HP is low.",
    Icon = "utensils",
    Flag = "Eat",
    Default = Config.Eat,
    Callback = function(v) Config.Eat = v == true end,
})
eatModule:Slider({ Title = "Eat HP %", Min = 10, Max = 90, Default = Config.EatHP, Step = 5, Suffix = "%", Flag = "EatHP",
    Callback = function(v) Config.EatHP = tonumber(v) or Config.EatHP end })

safety:Module({
    Title = "Noclip",
    Description = "Disables collision on your character parts.",
    Icon = "ghost",
    Flag = "Noclip",
    Default = Config.Noclip,
    Callback = function(v) Config.Noclip = v == true end,
})

local safeSec = safety:Section({ Title = "Safe point", Icon = "map-pin" })
safeSec:Button({ Title = "Set safe point here", Icon = "map-pin",
    Callback = function() local r = root() if r then safePos = r.Position end end })
safeSec:Button({ Title = "Teleport to safe point", Icon = "locate-fixed",
    Callback = function() teleportSafe(true) end })

-- ============================================================
-- INFO
-- ============================================================
local info = Window:Tab({ Title = "Info", Icon = "info", Columns = 1 })
local infoSec = info:Section({ Title = "Tools", Icon = "wrench" })
infoSec:Toggle({ Title = "Boss alert", Default = Config.Alert, Flag = "Alert",
    Callback = function(v) Config.Alert = v == true end })

local panicFn
infoSec:Button({ Title = "Dump world (show panel)", Icon = "search", Callback = function()
    showDumpPanel()
end })
infoSec:Button({ Title = "Scan now", Icon = "refresh-cw", Callback = function() task.spawn(scan) end })
infoSec:Button({ Title = "Print summary", Icon = "list", Callback = function()
    local parts = {}
    for k, l in pairs(Found) do parts[#parts + 1] = k .. ": " .. #l end
    log(table.concat(parts, " | "), "| safePos", safePos, "| pick tier", select(2, bestPickaxe()))
end })
infoSec:Button({ Title = "Panic (turn off + teleport safe)", Icon = "alert-triangle", Callback = function()
    if panicFn then panicFn() end
end })

local visuals = info:Section({ Title = "Visuals", Icon = "snowflake" })
if snow then
    visuals:Toggle({
        Title = "Snow effect",
        Default = true,
        Callback = function(v) snow.Visible = v end,
    })
end

-- ============================================================
-- PANIC + HOTKEY
-- ============================================================
panicFn = function()
    pcall(function() auraModule:Set(false) end)
    pcall(function() farmModule:Set(false) end)
    pcall(function() lootToggle:Set(false) end)
    Config.Aura, Config.Farm, Config.Loot = false, false, false
    teleportSafe(true)
end

table.insert(connections, UIS.InputBegan:Connect(function(input, typing)
    if typing then return end
    if input.KeyCode == Enum.KeyCode.F3 then panicFn() end
end))

local function restoreHitboxes() end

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

env.FrozyUnload = function()
    unloaded = true
    restoreHitboxes()
    for _, c in ipairs(connections) do c:Disconnect() end
    for p in pairs(collided) do p.CanCollide = true end
    clearEsp()
    if snow then snow:Destroy() end
    pcall(function() OasisUI:Unload() end)
end

scan()
log("scan done:", #Found.Enemy, "enemies,", #Found.Boss, "bosses,", #Found.Ore, "ores,", #Found.Tree, "trees")

loop(function() return 3 end, scan)

local skipped = setmetatable({}, { __mode = "k" })
local function fresh(i) return (skipped[i] or 0) < os.clock() end

local function fightable(m)
    local p = partOf(m)
    return alive(m) and p and not playerNear(p.Position, Config.PlayerBuffer) and not isPlayer(m)
end

local lastTarget, lastTargetTime = nil, 0

local function purge(mode)
    local list = Found[mode]
    if not list then return end
    for idx = #list, 1, -1 do
        local n = list[idx]
        if gone(n) or isPlayer(n) then table.remove(list, idx) end
    end
end

local function pickAndRun(mode, filter)
    local t = nearest(Found[mode], Config.FarmRange, filter)
    if not t then t = nearest(Found[mode], 10000, filter) end
    return t
end

loop(function() return Config.AttackDelay end, function()
    if os.clock() < pausedUntil or not root() then return end

    if Config.Aura then
        local t = nearest(Found.Boss, Config.Range, fightable) or nearest(Found.Enemy, Config.Range, fightable)
        if t then attack(t, Config.Hover) return end
    end

    if Config.Loot then
        purge("Loot")
        local drop = pickAndRun("Loot", fresh)
        if drop then harvest(drop) skipped[drop] = os.clock() + 10 return end
    end

    if not Config.Farm then return end
    local mode = Config.FarmMode

    if mode == "Boss" or mode == "Animal" then
        purge(mode)
        local t = pickAndRun(mode, fightable)
        if t then attack(t, math.min(Config.Hover, 4)) end
        return
    end

    purge(mode)
    local filter = function(i) return fresh(i) and (mode ~= "Ore" or oreAllowed(i)) end
    local t = pickAndRun(mode, filter)
    if not t then
        if os.clock() - lastScan > 2 then task.spawn(scan) end
        return
    end

    if t == lastTarget then
        if os.clock() - lastTargetTime > 10 then
            skipped[t] = os.clock() + 30
            lastTarget, lastTargetTime = nil, 0
            local r = root()
            if r then r.CFrame += Vector3.new(0, 15, 0) end
            return
        end
    else
        lastTarget, lastTargetTime = t, os.clock()
    end

    if mode == "Tree" then
        if not equipNamed("axe") then equipAnyTool() end
    elseif mode == "Ore" then
        local pick = bestPickaxe()
        if pick and pick.Parent ~= char() then
            hum():EquipTool(pick)
            local t0 = os.clock()
            while pick.Parent ~= char() and os.clock() - t0 < 0.5 do task.wait() end
        elseif not pick then
            if not equipNamed("pick") then equipAnyTool() end
        end
    end

    harvest(t)

    if gone(t) then
        for idx = #Found[mode], 1, -1 do
            if Found[mode][idx] == t then table.remove(Found[mode], idx) break end
        end
    end
end)

local eating = false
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
                if not isPlayer(i) then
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
    end
    for i, b in pairs(billboards) do
        if not seen[i] then b:Destroy() billboards[i] = nil end
    end
end)

loop(function() return 3 end, function()
    if not Config.Alert then return end
    for _, b in ipairs(Found.Boss) do
        if alive(b) and not isPlayer(b) and os.clock() - (alerted[b.Name] or -60) >= 60 then
            alerted[b.Name] = os.clock()
            Window:Notify({ Title = "Boss", Content = b.Name, Type = "Warning", Duration = 5 })
        end
    end
end)

log("fully loaded")
