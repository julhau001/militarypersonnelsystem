local m = ix.military
local generations = setmetatable({}, {__mode = "k"})

-- Only selected characters enter this index. A selection also invalidates
-- any in-flight offline lookup, even if the player switches back immediately.
local active, selected = {}, setmetatable({}, {__mode="k"})
local offlineChecks = setmetatable({}, {__mode="v"})

function m.watchOffline(id)
    local generation = offlineChecks[id] or {}
    offlineChecks[id] = generation
    return function() return offlineChecks[id] == generation end
end

function m.untrack(id)
    active[id], offlineChecks[id] = nil, nil
end

function m.track(ctx)
    local last = selected[ctx.player]
    if last and active[last] == ctx.player then m.untrack(last) end
    offlineChecks[ctx.id] = nil
    active[ctx.id], selected[ctx.player] = ctx.player, ctx.id
end

function m.indexedPlayer(id)
    local client = active[id]
    if IsValid(client) and client:GetCharacter() and client:GetCharacter():GetID() == id then return client end
end

function m.invalidate(player)
    local id = selected[player]
    if id and active[id] == player then m.untrack(id) end
    selected[player] = nil
    generations[player] = (generations[player] or 0) + 1
end

local function session(player)
    if not IsValid(player) or not player:IsPlayer() then return end
    local character = player:GetCharacter()
    if not character then return end
    local id = character:GetID()
    local faction = ix.faction.indices[character:GetFaction()]
    if not faction or type(faction.uniqueID) ~= "string" or #faction.uniqueID > 128
        or not faction.uniqueID:match("^[%w_%-]+$") then return end
    if type(id) ~= "number" or id < 1 or id > 4294967295 or id % 1 ~= 0 then return end
    return {
        player = player, character = character, id = id,
        faction = faction.uniqueID, generation = generations[player]
    }
end

m.session = session

function m.current(ctx)
    local live = session(ctx.player)
    return live and rawequal(live.character, ctx.character) and live.id == ctx.id
        and live.faction == ctx.faction and live.generation == ctx.generation
end

-- These are entry checks. The MRS handler also checks the target and hierarchy.
local function allowed(ctx, action, id)
    if not m.current(ctx) then return false end
    if action == "profile.self" then return id == ctx.id end
    if action == "ranks.list" or action == "regiments" then return id == nil end
    if action == "rank.assign" and type(id) == "number" then
        ctx.guards = ctx.guards or {}
        local target = ctx.rankSubject or m.rs.target(ctx, id)
        if not target then return false end
        ctx.rankSubject = target
        if not m.rs.can(ctx, "rank", target.row.unit_id, target.player) then return false end
        for _, check in ipairs(ctx.guards) do if not check() then return false end end
        return m.current(ctx)
    end
    if id ~= nil or (action ~= "config.manage" and action ~= "logs.view" and action ~= "ranks.manage") then
        return false
    end
    return m.adminAccess(ctx.player, action) and m.current(ctx)
end

function m.authorized(player, action, id, work, done)
    local ctx = session(player)
    if not ctx then return done(nil, "NO_CHARACTER") end
    m.dispatch(function()
        local function recheck() return allowed(ctx, action, id) end
        if not recheck() then return nil, "DENIED" end
        local result, code = work(ctx, recheck)
        if not m.current(ctx) then return nil, "SESSION_CHANGED" end
        return result, code
    end, done)
end

m.permissions = {}
function m.permissions.Can(player, action, id, done)
    m.authorized(player, action, id, function() return true end, done)
end
