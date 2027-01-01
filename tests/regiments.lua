Schema.folder = "regiment_test"
local clients, admin, a, b, recruit, deputy, foreign = {}
local function make(id, faction)
    local p, ch = table.Copy(actor), table.Copy(char)
    p.mpsRank, p.ixScoreboardSlot = nil, nil
    ch.id, ch.faction = id, faction or 3
    function ch:GetName() return "Test " .. id end
    function p:GetCharacter() return ch end
    function p:SteamID64() return "steam" .. id end
    clients[#clients+1] = p
    return p
end
admin,a,b,recruit,deputy,foreign = make(400),make(401),make(402),make(403),make(404),make(405,2)
player.GetAll = function() return clients end
CAMI.PlayerHasAccess = function(client, _, cb) cb(client == admin) end
ready = true
local m = boot()
assert(m.state == "ready", m.failure)
local n = 0
local function read(client, action, opts, err)
    return run(function(cb) m.regiments.Query(client, action, opts or {}, cb) end, err)
end
local function own(p) return read(p, "units").own end
local function unitRev() return read(admin, "units").catalogRevision end
local function write(client, action, data, err)
    data = table.Copy(data)
    n = n+1
    data.requestID = data.requestID or ("regiment-" .. n)
    data.reason = data.reason or "Тестовое решение"
    data.expectedRevision = data.expectedRevision or 0
    return run(function(cb) m.regiments.Execute(client, action, data, cb) end, err)
end
local function catalog(action, data, err)
    data.expectedRevision = unitRev()
    return write(admin, action, data, err)
end
local function move(client, who, destination, opts, err)
    local data = opts or {}
    data.target, data.destination = who:GetCharacter().id, destination
    data.catalogRevision, data.rankRevision = unitRev(), read(who, "units").rankRevision
    data.expectedRevision = own(who).revision
    return write(client, "transfer", data, err)
end
local function personnel(client, who, mode, opts, err)
    local data = opts or {}
    data.mode, data.target = mode, who:GetCharacter().id
    data.catalogRevision, data.expectedRevision = unitRev(), own(who).revision
    return write(client,"personnel", data, err)
end
local function apply(who, unit, err)
    return write(who, "apply", {destination=unit, catalogRevision=unitRev(), expectedRevision=own(who).revision}, err)
end
local function decide(who, id, rev, mode, err)
    return write(who,"resolve",{application=id, expectedRevision=rev, mode=mode},err)
end
assert(#read(a,"units").entries == 4 and #read(foreign, "units").entries == 0)
assert(#read(a,"units",{unit="hq"}).entries == 2)
assert(#read(a,"positions",{unit="alpha"}).entries == 3)
local hq = table.Copy(m.rs.graphs.usarmy.units.hq)
hq.mode, hq.parent = "edit","a1"
catalog("unit",hq,"CYCLE")
hq.parent = "hq"
catalog("unit",hq,"CYCLE")
local extra = {mode="create",id="new",parent="a1",kind="Squad",name="Squad",abbr="SQ"}
catalog("unit",extra)
catalog("unit",{mode="delete",id="alpha"},"INVALID_PARENT")
catalog("unit",{mode="archive",id="new"})
catalog("unit",{mode="delete",id="new"})
catalog("unit",extra,"ID_RETIRED")
print("PASS RS hierarchy, cycles, direct descendants, archived IDs and faction boundaries")

move(admin,a,"alpha")
move(admin,b,"bravo")
move(admin,deputy,"alpha")
personnel(admin,a,"appoint")
personnel(admin,b,"appoint")
personnel(admin,deputy,"appoint",{},"COMMAND_CONFLICT")
read(a,"members",{unit="bravo"},"DENIED")
read(a,"members",{unit="hq"},"DENIED")
read(deputy,"members",{unit="alpha"},"DENIED")
personnel(a,deputy,"delegate",{action="roster"})
assert(#read(deputy,"members",{unit="alpha"}).entries == 2)
personnel(a,deputy,"revoke",{action="roster"})
read(deputy,"members",{unit="alpha"},"DENIED")
personnel(a,deputy,"position",{position="xo"},"INVALID_POSITION")
personnel(a,deputy,"position",{position="medic"})
assert(own(deputy).position=="medic")
catalog("position",{id="medic",mode="archive"},"IN_USE")
print("PASS RS appointments, scoped command, delegation, class and position constraints")

local app = apply(recruit,"a1")
apply(recruit,"a1","DUPLICATE")
apply(recruit,"alpha","RATE_LIMIT")
assert(#read(a,"applications",{unit="a1"}).entries==1)
decide(b,app.eventID,1,"approve","DENIED")
decide(a,app.eventID,1,"approve")
assert(own(recruit).unit=="a1" and #read(a,"members",{unit="alpha",descendants=true}).entries==3)
decide(a,app.eventID,1,"reject","CLOSED")
m.config.regiments.cooldown = 0
local request = apply(recruit,"bravo")
assert(decide(b,request.eventID,1,"approve").pending)
assert(own(recruit).unit=="a1")
m = boot()
assert(m.state == "ready")
m.config.regiments.cooldown = 0
personnel(admin,b,"dismiss")
decide(a,request.eventID,2,"approve","APPROVAL_REQUIRED")
assert(own(recruit).unit=="a1")
personnel(admin,b,"appoint")
decide(a,request.eventID,2,"approve")
assert(own(recruit).unit=="bravo")
local rejection = apply(recruit,"alpha")
decide(a,rejection.eventID,1,"reject")
local withdrawal = apply(recruit,"a1")
decide(recruit,withdrawal.eventID,1,"withdraw")
local expired = apply(recruit,"a1")
assert(executeSQL("UPDATE ix_mps_applications SET expires_at=1 WHERE application_id='"..expired.eventID.."'") ~= false)
decide(a,expired.eventID,1,"approve","CLOSED")
local states = {}
for _, row in ipairs(read(recruit,"applications").entries) do states[row.status_code]=true end
assert(states.Rejected and states.Withdrawn and states.Approved and states.Expired)
print("PASS RS pending, cooldown, approve/reject/withdraw/expire and two-party review after restart")

local proposed = move(a,deputy,"bravo")
assert(proposed.pending and own(deputy).unit=="alpha")
decide(b,proposed.eventID,1,"approve")
assert(own(deputy).unit=="bravo" and not own(deputy).position)
personnel(b,deputy,"position",{position="rifleman"})
local trigger = adapter=="sqlite" and
    "CREATE TRIGGER reject_move BEFORE INSERT ON ix_mps_events BEGIN SELECT RAISE(ABORT,'test'); END" or
    "CREATE TRIGGER reject_move BEFORE INSERT ON ix_mps_events FOR EACH ROW SIGNAL SQLSTATE '45000'"
assert(executeSQL(trigger) ~= false)
local count = countRows("rank_history")
expectedFailure = true
move(admin,deputy,"alpha",{rankMode="set",rank="sgt",override=true},"DB_ERROR")
expectedFailure = false
assert(own(deputy).unit=="bravo" and own(deputy).position=="rifleman" and own(deputy).rank=="pvt")
assert(countRows("rank_history")==count)
assert(executeSQL("DROP TRIGGER reject_move")~=false)
move(admin,deputy,"alpha",{rankMode="set",rank="sgt",override=true})
assert(own(deputy).unit=="alpha" and own(deputy).position=="rifleman" and own(deputy).rank=="sgt")
assert(countRows("rank_history")==count+1)
personnel(admin,deputy,"position",{position="xo"})
assert(#read(deputy,"members",{unit="alpha"}).entries==2)
personnel(admin,deputy,"position",{position=""})
move(admin,deputy,"bravo",{rankMode="remove",override=true})
assert(not own(deputy).rank)
personnel(b,deputy,"exclude")
assert(not own(deputy).unit)
print("PASS RS transfer plan, rollback, rank and position changes, deputy and exclusion")

-- Both requests are issued before asynchronous driver callbacks are flushed.
local open = apply(deputy,"alpha")
local responses = {}
for i, player in ipairs({a,admin}) do
    local index = i
    m.regiments.Execute(player,"resolve",{application=open.eventID, mode="approve", expectedRevision=1,
        requestID="concurrent-"..i, reason="Разбор"},function(result,code) responses[index]=code or "committed" end)
end
flush()
assert(responses[1]=="committed" and responses[2]=="CLOSED")
assert(own(deputy).unit=="alpha")
local function rank(actor, member, goal, override, failure)
    local info = read(member,"units")
    n=n+1
    run(function(cb) m.ranks.Assign(actor,member:GetCharacter().id,{
        requestID="command-rank-"..n,expectedRevision=info.own.revision, catalogRevision=info.rankRevision,
        action="assign",rankID=goal,override=override,reason="Проверка"},cb) end,failure)
end
rank(admin,a,"cpt",true)
move(admin,deputy,"a1")
rank(a,deputy,"sgt")
rank(a,recruit,"sgt",false,"DENIED")
rank(a,deputy,"cpt",false,"DENIED")
ready=false
read(a,"members",{unit="alpha"},"DENIED")
ready=true
m.config.regiments.distinctSigners=true
local dual = move(admin,deputy,"bravo")
assert(dual.pending)
decide(admin,dual.eventID,1,"approve","APPROVAL_REQUIRED")
decide(b,dual.eventID,1,"approve")
assert(own(deputy).unit=="bravo")
m.config.regiments.distinctSigners=false
move(admin,b,"alpha")
assert(not read(admin,"inspect",{target=402}).commander)
read(b,"members",{unit="bravo"},"DENIED")
print("PASS RS concurrent decisions, rank authority in subtree, independent signatures and command removal")

local attempt = apply(b,"bravo")
local bravo = table.Copy(m.rs.graphs.usarmy.units.bravo)
bravo.mode, bravo.minLevel = "edit",60
catalog("unit",bravo)
decide(admin,attempt.eventID,1,"approve","REQUIREMENTS")
assert(own(b).unit=="alpha")
decide(b,attempt.eventID,1,"withdraw")
local setting = {requestID="depth-test",expectedRevision=0,reason="Лимит"}
run(function(cb) m.settings.Set(admin,"unitDepth",2,setting,cb) end,"DEPTH")
setting.requestID="depth-test-valid"
run(function(cb) m.settings.Set(admin,"unitDepth",3,setting,cb) end)
extra.id="deep"
catalog("unit",extra,"DEPTH")
local other = {mode="create",id="advisor",unit="alpha",name="Советник",en="Advisor",abbr="ADV"}
catalog("position",other)
other.mode="archive"
catalog("position",other)
other.mode="delete"
catalog("position",other)
local body, response, owner
net.ReadUInt=function() return owner end
net.ReadString=function() return body end
net.WriteUInt=function(id) assert(id==402) end
net.WriteString=function(raw) response=util.JSONToTable(raw) end
net.Send=function(client) assert(client==b) end
local function packet(id, data)
    body, owner, response=util.TableToJSON(data),id,nil
    net["ixMPS.Regiments"](#body*8+40,b)
    flush()
    return response
end
assert(not packet(401,{action="units",data={}}))
assert(packet(402,{action="units",data={}}).result.own.unit=="alpha")
assert(packet(402,{action="personnel",write=true,data={mode="appoint",target=402,reason="Нет",
    requestID="net-personnel",expectedRevision=own(b).revision,catalogRevision=unitRev()}}).error=="DENIED")
assert(packet(402,{action="unit",write=true,data={id={},requestID="malformed",expectedRevision=0,reason="Нет"}}).error=="INVALID")
print("PASS RS requirement refresh, depth policy, positions and network identity")

assert(run(function(cb) m.regiments.Get(b,402,cb) end).entry.id=="alpha")
run(function(cb) m.positions.Get(b,401,cb) end,"DENIED")
local plan = {mode="position",position="rifleman",target=402,catalogRevision=unitRev(),
    expectedRevision=own(b).revision,requestID="retry-position",reason="Ротация"}
local first = write(admin,"personnel",plan)
local again = write(admin,"personnel",plan)
assert(again.replay and again.revision==first.revision)
plan.position=""
write(admin,"personnel",plan,"REQUEST_CONFLICT")
assert(run(function(cb) m.positions.Get(b,402,cb) end).entry.id=="rifleman")
m.config.regiments.factions.usarmy = {allowRankRemoval=false}
move(admin,b,"a1",{rankMode="remove",override=true},"INVALID_RANK")
assert(own(b).unit=="alpha" and own(b).rank=="pvt")
print("PASS RS own assignments, idempotency, conflicting retry and faction removal policy")
