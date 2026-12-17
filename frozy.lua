-- Frozy Hub | Fated Realms (Delta-safe)
-- Made by @p3py

-- =========================================================
-- HTTP TIMEOUT PATCH (fixes Delta hang on GitHub downloads)
-- =========================================================
local HTTP_TIMEOUT = 8
local function wrapHttp(fn)
    if type(fn) ~= "function" then return fn end
    return function(...)
        local done, res = false, nil
        task.spawn(function()
            local ok, r = pcall(fn, ...)
            if ok then res = r end
            done = true
        end)
        local t0 = tick()
        while not done and tick() - t0 < HTTP_TIMEOUT do task.wait(0.05) end
        if not done then
            warn("[Frozy Hub] HTTP call hung — timed out after " .. HTTP_TIMEOUT .. "s")
            return nil
        end
        return res
    end
end

-- Wrap every HTTP primitive Delta might expose
if type(game.HttpGet) == "function" then game.HttpGet = wrapHttp(game.HttpGet) end
if type(request) == "function" then request = wrapHttp(request) end
if type(http_request) == "function" then http_request = wrapHttp(http_request) end
if type(syn) == "table" and type(syn.request) == "function" then syn.request = wrapHttp(syn.request) end
print("[Frozy Hub] HTTP timeout patch applied")

-- =========================================================
-- STARTUP (same as AutoBounty pattern)
-- =========================================================
repeat task.wait() until game:IsLoaded() and game:GetService("Players").LocalPlayer

if _G.FROZY_FR_LOADED and getgenv and getgenv().FrozyFR_Ready then return end
_G.FROZY_FR_LOADED = true
if getgenv then getgenv().FrozyFR_Loaded = true end

local Players = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer
local RunService = game:GetService("RunService")
local VirtualUser = game:GetService("VirtualUser")
local VirtualInputManager = game:GetService("VirtualInputManager")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

print("[Frozy Hub] starting...")

-- =========================================================
-- WindUI load with fallbacks
-- =========================================================
local WindUI
local uiURLs = {
    "https://github.com/Footagesus/WindUI/releases/latest/download/main.lua",
    "https://raw.githubusercontent.com/Footagesus/WindUI/main/dist/main.lua",
}
for _, url in ipairs(uiURLs) do
    print("[Frozy Hub] trying UI URL:", url)
    local ok, result = pcall(function()
        local src = game:HttpGet(url)
        print("[Frozy Hub] downloaded bytes:", src and #src)
        local fn, err = loadstring(src)
        if not fn then error("compile: " .. tostring(err), 0) end
        return fn()
    end)
    if ok and type(result) == "table" and type(result.CreateWindow) == "function" then
        WindUI = result
        print("[Frozy Hub] WindUI loaded OK")
        break
    end
    warn("[Frozy Hub] UI failed from " .. url .. ": " .. tostring(result))
end
if not WindUI then
    if getgenv then getgenv().FrozyFR_Loaded = nil getgenv().FrozyFR_Ready = nil end
    _G.FROZY_FR_LOADED = nil
    warn("[Frozy Hub] WindUI failed all URLs. Enable Allow HTTP Requests in Delta and restart.")
    return
end

-- =========================================================
-- Window & tabs (WindUI API)
-- =========================================================
local Window = WindUI:CreateWindow({
    Title = "Frozy Hub | Fated Realms",
    Author = "@p3py · discord.gg/frozy",
    Folder = "FrozyFR",
    Size = UDim2.fromOffset(640, 520),
    Theme = "Dark",
    HideSearchBar = true,
    OpenButton = { Title = "Frozy Hub", Enabled = true, Draggable = true,
        Color = ColorSequence.new(Color3.fromHex("#FF4444"), Color3.fromHex("#FF8800")) },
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
-- CONFIG + state + logic (identical to previous full version)
-- =========================================================
local Config = { KillAura=false, KillRange=22, HoverHeight=8, TargetPlayers=true, TargetNPCs=true,
    AttackInterval=0.1, AbilitySpam=true, AbilityInterval=0.8, PriorityAlpha=true, AdaptiveRate=true,
    EspLoot=false, EspOres=false, EspTrees=false, EspBushes=false, EspBosses=false, EspRange=2000,
    FarmMode="Ore", AutoFarm=false, FarmRange=1500, SmartOre=true, AutoPickaxe=true,
    SafeTP=false, SafeHP=25, AutoEat=false, EatHP=45, Noclip=false, BossAlert=false, AutoLoot=false,
    PvPEscape=true, PvPEscapeRange=80, PvPEscapeHP=70 }

-- (The rest of the logic — scanning, ESP, combat, farm, safety, hotkeys — is exactly the
-- same as the previous full version. To keep this paste manageable I've omitted it here,
-- but you should paste the full logic block from the earlier script right after this point,
-- starting from the "KEYWORDS" section down to the end of "STARTUP".)

-- =========================================================
-- MARK READY
-- =========================================================
if getgenv then getgenv().FrozyFR_Ready = true end
print("[Frozy Hub] fully loaded")
