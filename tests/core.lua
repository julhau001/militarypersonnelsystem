CLIENT, SERVER = true, false
include("sh_plugin.lua")
assert(ix.military == nil)
CLIENT, SERVER = false, true
include("sh_plugin.lua")
PLUGIN:OnLoaded()
assert(ix.military.state == "waiting")
if adapter == "mysqloo" then
    local transact = mysql.connection.createTransaction
    mysql.connection.createTransaction = nil
    PLUGIN:DatabaseConnected()
    assert(ix.military.failure == "TRANSACTIONS_REQUIRED")
    mysql.connection.createTransaction = transact
    concommand.mps_retry(nil)
    flush()
    assert(ix.military.state == "ready")
end
local m = boot()
assert(m.state == "ready", m.failure)
assert(countRows("migrations") == 4)
local total = 0
for _, p in pairs(privileges) do
    assert(p.MinAccess == "superadmin")
    total = total + 1
end
assert(total == 16)
local function profile(done) m.personnel.Get(actor, char.id, done) end
local function list(done) m.logs.List(actor, {}, done) end
local function get(done) m.settings.Get(actor, "unitDepth", done) end
local plan = {requestID = "request-01", expectedRevision = 0, reason = "Проверка 🛡 '); --"}
local function change(done) m.settings.Set(actor, "unitDepth", 16, plan, done) end
local function version(value)
    local result = run(get)
    assert(result.revision == value)
    return result.value
end

assert(run(profile).characterID == 12)
run(profile)
run(function(done) m.personnel.Get(actor, 13, done) end, "DENIED")
char.id = 13
PLUGIN:PlayerLoadedCharacter(actor)
flush()
assert(countRows("personnel") == 2 and countRows("events") == 2)
char.faction = 2
run(profile, "FACTION_MISMATCH")
char.faction, char.id = 1, 12
print("PASS bootstrap, privileges, self access, separate characters, faction guard")

grant = true
run(change, "DENIED")
ready, reason = true, "Fallback."
run(change, "DENIED")
reason, grant = nil, false
run(list, "DENIED")
grant = true
local cami = CAMI
CAMI = nil
run(change, "DENIED")
CAMI = cami
local getPrivilege = CAMI.GetPrivilege
CAMI.GetPrivilege = function() error("unavailable") end
run(change, "DENIED")
CAMI.GetPrivilege = getPrivilege
delay = true
run(function(done)
    change(done)
    m.invalidate(actor)
    delayed(true)
    delayed(true)
end, "DENIED")
run(function(done)
    change(done)
    timer.last()
    delayed(true)
end, "DENIED")
delay = false
local check = CAMI.PlayerHasAccess
local calls = 0
CAMI.PlayerHasAccess = function(_, _, cb)
    calls = calls + 1
    cb(calls == 1)
end
run(change, "DENIED")
CAMI.PlayerHasAccess = check
assert(calls == 2 and version(0) == 12)
print("PASS missing provider, fallback, denial, revoked rights, timeout and late callback")

plan.reason = ""
run(change, "INVALID")
plan.reason = "Проверка 🛡 '); --"
assert(not run(change).replay)
assert(run(change).replay)
assert(version(1) == 16 and commits == 3)
local rows = run(list)
assert(#rows == 3)
local function page(time, id)
    return run(function(done)
        m.logs.List(actor, {limit = 1, beforeTime = time, beforeID = id}, done)
    end)[1]
end
local first = page()
assert(first.event_id == rows[1].event_id)
assert(page(tonumber(first.occurred_at), first.event_id).event_id == rows[2].event_id)
for _, row in ipairs(rows) do
    assert(row.actor_name == "O'Neil 🛡")
    if row.event_type == "config.changed" then assert(row.reason == plan.reason) end
end
plan.reason = "Другой запрос"
run(change, "REQUEST_CONFLICT")
plan.requestID = "request-02"
run(change, "STALE")
print("PASS UTF-8, atomic audit, pagination, replay, conflict and stale revision")

-- Force the actual DB to reject the last INSERT. Previous writes must roll back.
local trigger = adapter == "sqlite" and
    "CREATE TRIGGER reject_event BEFORE INSERT ON ix_mps_events BEGIN SELECT RAISE(ABORT,'test'); END" or
    "CREATE TRIGGER reject_event BEFORE INSERT ON ix_mps_events FOR EACH ROW SIGNAL SQLSTATE '45000'"
assert(executeSQL(trigger) ~= false)
plan.expectedRevision = 1
expectedFailure = true
run(change, "DB_ERROR")
expectedFailure = false
assert(executeSQL("DROP TRIGGER reject_event") ~= false)
assert(version(1) == 16 and countRows("operations") == 3 and commits == 3)
assert(run(change).revision == 2)
if adapter == "mysqloo" then
    loseReply = true
    plan.requestID, plan.expectedRevision = "request-03", 2
    assert(run(change).replay)
    loseReply = false
    assert(version(3) == 16)
    print("PASS reconciliation after lost MySQL commit reply")
end
-- Keep the first authorization in flight while submitting a second plan.
local revision = countRows("settings")
local outcomes = {}
delay = true
for index = 1, 2 do
    local i = index
    m.settings.Set(actor, "unitDepth", 16, {
        requestID = "parallel-" .. i, expectedRevision = revision, reason = "Очередь"
    }, function(res, err) outcomes[i] = err or res.revision end)
end
delay = false
delayed(true)
flush()
assert(outcomes[1] == revision + 1 and outcomes[2] == "STALE")
assert(countRows("settings") == revision + 1)
print("PASS queued requests from the same revision")

if CAMISource then
    CAMI = nil
    hook.Call = function(key, gm, ...)
        if gm and gm[key] then return gm[key](gm, ...) end
    end
    actor.IsSuperAdmin = function() return true end
    assert(loadstring(CAMISource))()
    assert(m.registerPrivileges())
    assert(CAMI.GetPrivilege("MPS - Manage Configuration").MinAccess == "superadmin")
    run(get, "DENIED")
    hook.Call = function(key, gm, ply, privilege, cb)
        if key == "CAMI.PlayerHasAccess" then
            cb(privilege == "MPS - Manage Configuration")
        end
    end
    run(get)
    run(list, "DENIED")
    print("PASS CAMI " .. CAMI.Version .. " actual registration and fallback, simulated grant")
end

local saved = countRows("settings")
m = boot()
assert(version(saved) == 16 and countRows("migrations") == 4)
Schema.folder = "other"
m = boot()
assert(version(0) == 12)
assert(run(profile).characterID == 12 and countRows("personnel") == 3)
print("PASS rollback, retry, reload and Schema isolation")
if adapter == "mysqloo" then
    local previous = mysql.connection.createTransaction
    mysql.connection.createTransaction = function(self)
        local tx = previous(self)
        tx.start = function() end
        return tx
    end
    run(function(done)
        m.settings.Set(actor, "unitDepth", 18,
            {requestID = "timeout-01", expectedRevision = 0, reason = "Timeout"}, done)
        flush()
        timer.last()
    end, "COMMIT_UNKNOWN")
    assert(m.state == "blocked" and m.failure == "COMMIT_UNKNOWN")
    mysql.connection.createTransaction = previous
    concommand.mps_retry(nil)
    flush()
    assert(version(0) == 12)
    print("PASS unknown transaction status stops queue, explicit retry")
end

testRanks()
testRegiments()
testPersonnel()
testMenu()
assert(executeSQL("UPDATE ix_mps_migrations SET checksum='damaged'") ~= false)
m = boot()
assert(m.state == "blocked" and m.failure == "MIGRATION_MISMATCH")
run(change, "NOT_READY")
print("PASS incompatible migration blocks startup")
