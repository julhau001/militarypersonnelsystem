Schema.folder = "mrs_test"
ix.faction.indices[3] = {uniqueID = "usarmy"}
char.faction, char.id = 3, 301
local soldier = table.Copy(actor)
local target = table.Copy(char)
target.id = 302
target.GetName = function() return "James Miller" end
soldier.GetCharacter = function() return target end
player.GetAll = function() return {actor, soldier} end
local denied = {}
CAMI.PlayerHasAccess = function(_, permission, cb, who)
    if permission == "MPS - Assign Ranks" and who then assert(who == actor or who == soldier) end
    cb(not denied[permission])
end
local m = boot()
assert(m.state == "ready", m.failure)
local function profile(done) m.personnel.Get(soldier, target.id, done) end
local function list(done) m.ranks.List(actor, 1, done) end
local function inspect(done) m.ranks.Inspect(actor, target.id, done) end
local function access(done) m.permissions.HasGameplayAccess(soldier, "item", "radio", done) end
local function seq()
    serial = (serial or 0) + 1
    return "mrs-request-" .. serial
end
local function manage(action, input, failure)
    local p = {requestID = seq(), expectedRevision = run(list).revision, reason = "Редакция ' 🛡"}
    return run(function(done) m.ranks.Manage(actor, action, input, p, done) end, failure)
end
local function set(id, action, key, override, failure, options)
    local current = run(function(cb) m.ranks.Inspect(actor, id, cb) end)
    local p = options or {requestID = seq(), expectedRevision = current.revision,
        catalogRevision = current.catalogRevision, reason = "Приказ", action = action, rankID = key, override = override}
    return run(function(done) m.ranks.Assign(actor, id, p, done) end, failure), p
end
assert(run(profile).rankID == "pvt" and soldier.mpsRank.abbr == "PVT")
assert(run(access) and run(list).default == "pvt")
assert(run(function(done) m.ranks.Compare(actor, "sgt", "pvt", done) end) == 1)
local rank = {id = "spc", ru = "Специалист", en = "Specialist", abbr = "SPC", category = "Custom",
    classes = "medic", level = 20, permissions = "room.medical", icon = "mps/spc.png"}
denied["MPS - Manage Ranks"] = true
manage("create", rank, "DENIED")
assert(not run(list).entries[1].permissions)
denied["MPS - Manage Ranks"] = nil
rank.icon = "../secret.png"
manage("create", rank, "INVALID_RANK")
rank.icon = "mps/spc.png"
manage("create", rank)
manage("create", rank, "ID_TAKEN")
manage("default", "spc", "INVALID_DEFAULT")
manage("archive", "pvt", "INVALID_DEFAULT")
manage("delete", "pvt", "IN_USE")
rank.level = 21
manage("edit", rank)
local sgt = table.Copy(m.rankCatalog("usarmy").byID.sgt)
sgt.ru = "Сержант связи"
manage("edit", sgt)
m = boot()
assert(m.rankCatalog("usarmy").byID.spc.level == 21)
assert(m.rankCatalog("usarmy").byID.sgt.ru == sgt.ru)
manage("import", string.rep("a",64), "STALE")
manage("import", run(list).preview.token)
assert(m.rankCatalog("usarmy").byID.sgt.ru == "Сержант")
assert(m.rankCatalog("usarmy").byID.spc)
print("PASS MRS seed, default, catalog CRUD, archive guards, explicit import and reload")

set(302, "promote", "sgt", false, "DENIED")
denied["MPS - Self Promote"] = true
set(301, "assign", "cpt", true, "DENIED")
denied["MPS - Self Promote"] = nil
denied["MPS - Override Hierarchy"] = true
set(301, "promote", "cpt", true, "DENIED")
denied["MPS - Override Hierarchy"] = nil
set(301, "promote", "cpt", true)
set(302, "promote", "cpt", false, "DENIED")
set(302, "restore", "ssg", false, "NO_HISTORY")
set(302, "demote", "sgt", false, "INVALID_TRANSITION")
target.GetClass = function() return 8 end
set(302, "assign", "spc", false, "CLASS_REQUIRED")
target.GetClass = function() return 7 end
local result, plan = set(302, "promote", "sgt")
assert(not result.replay and soldier.mpsRank.abbr == "SGT")
assert(set(302, nil, nil, nil, nil, plan).replay)
plan.requestID = seq()
set(302, nil, nil, nil, "STALE", plan)
plan.reason = "  "
set(302, nil, nil, nil, "INVALID", plan)
set(302, "demote", "spc")
run(access, "DENIED")
assert(run(function(done) m.permissions.HasGameplayAccess(soldier, "room", "medical", done) end))
manage("delete", "spc", "IN_USE")
manage("archive", "spc")
assert(not soldier.mpsRank)
run(function(done) m.permissions.HasGameplayAccess(soldier, "room", "medical", done) end, "DENIED")
set(302, "remove")
denied["MPS - Restore Ranks"] = true
set(302, "restore", "sgt", false, "DENIED")
denied["MPS - Restore Ranks"] = nil
set(302, "restore", "spc", false, "INVALID_TRANSITION")
set(302, "restore", "sgt")
assert(run(profile).rank.ru == "Сержант")
manage("delete", "spc")
manage("create", rank, "ID_TAKEN")
target.faction = 2
run(inspect, "DENIED")
target.faction = 3
print("PASS MRS self promotion, hierarchy, class, gameplay grants, promotion, demotion, removal and restoration")

local trigger = adapter == "sqlite" and
    "CREATE TRIGGER reject_rank BEFORE INSERT ON ix_mps_events BEGIN SELECT RAISE(ABORT,'test'); END" or
    "CREATE TRIGGER reject_rank BEFORE INSERT ON ix_mps_events FOR EACH ROW SIGNAL SQLSTATE '45000'"
assert(executeSQL(trigger) ~= false)
local count = countRows("rank_history")
expectedFailure = true
set(302, "promote", "ssg", false, "DB_ERROR")
expectedFailure = false
assert(executeSQL("DROP TRIGGER reject_rank") ~= false)
assert(run(profile).rankID == "sgt" and countRows("rank_history") == count)
assert(soldier.mpsRank.abbr == "SGT")
set(302, "promote", "ssg")
assert(countRows("rank_history") == count + 1)
m = boot()
assert(run(profile).rankID == "ssg")
assert(soldier.mpsRank.abbr == "SSG" and target:GetName() == "James Miller")
LocalPlayer = function() return actor end
assert(ix.militaryDisplay.FormatName(soldier, "James Miller") == "SSG James Miller")
assert(ix.militaryDisplay.FormatName(soldier, "SSG James Miller") == "SSG James Miller")
assert(ix.militaryDisplay.FormatName(soldier, "Unknown") == "Unknown")
char.DoesRecognize = function() return false end
assert(ix.militaryDisplay.FormatName(soldier, "James Miller") == "James Miller")
char.DoesRecognize = nil
print("PASS MRS transaction rollback, persistence and recognition-aware prefix")
local original = m.rankCatalog("usarmy").byID.ssg
manage("archive", "ssg")
assert(not soldier.mpsRank)
manage("edit", original)
assert(soldier.mpsRank.abbr == "SSG")
local active = m.rankCatalog("usarmy").byID.ssg
assert(active.active)
local badges = 0
Material = function(path)
    badges = badges + 1
    return {path = path, IsError = function() return path == "mps/missing.png" end}
end
assert(ix.militaryDisplay.Insignia("mps/missing.png").path == "icon16/shield.png")
assert(ix.militaryDisplay.Insignia("mps/missing.png").path == "icon16/shield.png" and badges == 2)

local raw, owner, response
function SysTime() return 1 end
net.ReadUInt = function() return owner end
net.ReadString = function() return raw end
net.Start = function() end
net.WriteUInt = function(id) assert(id == char.id) end
net.WriteString = function(data) response = util.JSONToTable(data) end
net.Send = function(client) assert(client == actor) end
local function message(id, data, size)
    owner, raw, response = id, util.TableToJSON(data), nil
    net["ixMPS.Ranks"](size or #raw * 8 + 40, actor)
    flush()
    return response
end
assert(not message(302, {action = "list", page = 1}))
assert(not message(301, {action = "list", page = 1}, 50000))
assert(not message(301, {action = "malformed"}))
assert(message(301, {action = "list", page = 1}).result.manage)
assert(message(301, {action = "assign", target = {}}).error == "INVALID")
denied["MPS - Manage Ranks"] = true
assert(message(301, {action = "manage", operation = "delete", input = "sgt",
    plan = {requestID = seq(), expectedRevision = 1, reason = "Подмена"}}).error == "DENIED")
local public = message(301, {action = "list", page = 1}).result
assert(not public.manage and not public.entries[1].permissions)
assert(not message(301, {action = "list", page = 1}))
print("PASS MRS reactivation, local fallback material, network identity, validation, denial and throttling")

-- Exercise the client hooks without a renderer.
local label = {valid = true, value = "James Miller"}
function label:GetText() return self.value end
function label:SetText(value) self.value = value end
function label:SizeToContents() end
PLUGIN:PopulateCharacterInfo(soldier, target, {GetRow = function(_, k)
    assert(k == "name")
    return label
end})
assert(label.value == "SSG James Miller")
soldier.ixScoreboardSlot = {valid = true, name = label, Update = function(self)
    self.name:SetText(target:GetName())
end}
PLUGIN:ShouldShowPlayerOnScoreboard(soldier)
flush()
soldier.ixScoreboardSlot:Update()
assert(label.value == "SSG James Miller")
char.DoesRecognize = function() return false end
soldier.ixScoreboardSlot:Update()
assert(label.value == "James Miller")
char.DoesRecognize = nil
print("PASS MRS tooltip and scoreboard callbacks against simulated panels")
