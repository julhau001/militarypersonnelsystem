Schema.folder = "personnel_test"
local clients = {}
local function make(id, faction)
    local p, ch = table.Copy(actor), table.Copy(char)
    p.messages, p.active = {}, ch
    ch.id, ch.faction = id, faction or 3
    function ch:GetName() return "Soldier " .. self.id end
    function p:GetCharacter() return self.active end
    function p:SteamID64() return "76561198000000" .. id end
    clients[#clients+1] = p
    return p
end
local admin, alpha, member, child, bravo, other = make(501),make(502),make(503),make(504),make(505),make(506,2)
player.GetAll = function() return clients end
local verified, offline, delay, pending = false,true
local oldHook = hook.Run
hook.Run = function(key, client, owner, id, action)
    if key=="MilitaryOfflineTargetAllowed" then
        assert(id==503 and owner==member:SteamID64())
        return verified
    end
    return oldHook(key)
end
CAMI.PlayerHasAccess = function(client,key,cb,target)
    assert(not target or IsValid(target))
    if delay then delay=false pending=cb return end
    cb(client==admin and (offline or key~="MPS - Manage Offline Characters"))
end
ready = true
local m = boot()
assert(m.state=="ready")
local n = 0
local function read(client, action, opts, err)
    return run(function(cb) m.regiments.Query(client,action,opts or {},cb) end,err)
end
local function card(client, id, err)
    local data = read(client,"profile",{target=id},err)
    return data and data.card
end
local function write(client, action, data, err)
    n=n+1
    data.requestID, data.reason = "personnel-" .. n,"Закрытая причина"
    data.catalogRevision, data.rankRevision = 1,1
    return run(function(cb) m.regiments.Execute(client,action,data,cb) end,err)
end
local function join(id, unit)
    write(admin,"transfer",{target=id,destination=unit,expectedRevision=1})
end
join(502,"alpha")
join(503,"alpha")
join(504,"a1")
join(505,"bravo")
for _, id in ipairs({502,504,505}) do
    write(admin,"personnel",{target=id,mode="appoint",expectedRevision=2})
end
assert(member.messages[1].key=="mpsUnit" and alpha.messages[2].key=="mpsAppoint")
assert(card(member,503).history[1].reason==nil)
assert(card(admin,503).history[1].reason=="Закрытая причина")
assert(not card(alpha,503).history)
card(member,502,"DENIED")
card(other,503,"DENIED")
member.active.DoesRecognize=function(_,id) return id==502 end
local known = card(member,502)
assert(known.name and known.rank and known.model and not known.class and not known.revision and not known.history)
assert(not util.TableToJSON(known):find("Закрытая"))
local opts = {unit="alpha",descendants=true}
assert(#read(alpha,"roster",opts).entries==3)
read(bravo,"roster",opts,"DENIED")
read(alpha,"roster",{unit="alpha",limit=51},"INVALID")
read(alpha,"roster",{unit="alpha",sort="name",cursor={id=503,value={}}},"INVALID")
print("PASS personnel recognition, role-specific history, redaction and unit scope")

local original = member.active
local function switch(ch)
    PLUGIN:OnCharacterDisconnect(member)
    member.active = ch
    PLUGIN:PlayerLoadedCharacter(member)
    flush()
end
assert(executeSQL([[INSERT INTO ix_characters VALUES
    (503,'personnel_test','76561198000000503','Offline O''Neil','models/player/kleiner.mdl','usarmy')]]) ~= false)
local alt = table.Copy(original)
alt.id=507
switch(alt)
member.messages = {}
local function edit(mode,pos,rev,err)
    write(admin,"personnel",{target=503,mode=mode,position=pos,expectedRevision=rev},err)
end
edit("position","rifleman",2,"DENIED")
verified,offline=true,false
edit("position","rifleman",2,"DENIED")
offline=true
delay=true
run(function(cb)
    m.regiments.Execute(admin,"personnel",{target=503,mode="position",position="rifleman",expectedRevision=2,
        catalogRevision=1,requestID="switch-during-check",reason="Проверка сессии"},cb)
    flush()
    switch(original)
    switch(alt)
    pending(true)
end,"STALE")
assert(card(admin,503).revision==2)
edit("position","medic",2,"CLASS_REQUIRED")
edit("position","rifleman",2)
local record=card(admin,503)
assert(not record.online and record.name=="Offline O'Neil" and record.class=="medic" and record.observed)
assert(record.position_id=="rifleman" and not util.TableToJSON(record):find(member:SteamID64()))
local result=read(alpha,"roster",{unit="alpha",online=false,rank="pvt",position="rifleman",class="medic",search="o'neil"})
assert(#result.entries==1 and result.entries[1].character_id==503 and not result.entries[1].online)
assert(#read(alpha,"roster",{unit="alpha",online=true,search="503"}).entries==0)
assert(#read(alpha,"roster",{unit="alpha",search="%' OR 1=1"}).entries==0)
local inspect = run(function(cb) m.ranks.Inspect(admin,503,cb) end)
local plan = {action="promote",rankID="sgt",override=true,expectedRevision=inspect.revision,
    catalogRevision=inspect.catalogRevision,requestID="offline-rank",reason="Приказ"}
run(function(cb) m.ranks.Assign(admin,503,plan,cb) end)
assert(run(function(cb) m.ranks.Assign(admin,503,plan,cb) end).replay)
edit("position","",4)
write(admin,"transfer",{target=503,destination="bravo",expectedRevision=5})
edit("dismiss",nil,6,"COMMAND_CONFLICT")
write(admin,"personnel",{target=505,mode="dismiss",expectedRevision=3})
edit("appoint",nil,6)
assert(#member.messages==0 and countRows("notices")==5)
m=boot()
assert(#member.messages==0 and countRows("notices")==5)
switch(original)
local keys={}
for _, notice in ipairs(member.messages) do keys[notice.key]=true end
assert(keys.mpsPosition and keys.mpsRelieve and keys.mpsTransfer and keys.mpsPromote and keys.mpsAppoint)
assert(#member.messages==5 and countRows("notices")==0)
assert(member.messages[1].value=="Стрелок" and member.messages[2].value=="Сержант")
local current=card(member,503)
assert(current.online and current.rank_id=="sgt" and current.unit_id=="bravo" and current.revision==7)
assert(#current.history==6 and member.mpsRank.abbr=="SGT")
switch(alt)
assert(executeSQL("UPDATE ix_characters SET `schema`='foreign' WHERE id=503")~=false)
card(admin,503,"DENIED")
assert(#read(admin,"roster",{unit="bravo",search="503"}).entries==0)
assert(executeSQL("UPDATE ix_characters SET `schema`='personnel_test' WHERE id=503")~=false)
switch(original)
assert(#member.messages==5)
print("PASS offline immunity, class, rank, transfer, position and command, restart and character-bound notices")

local before=#member.messages
local trigger = adapter=="sqlite" and
    "CREATE TRIGGER reject_notice BEFORE INSERT ON ix_mps_notices BEGIN SELECT RAISE(ABORT,'test'); END" or
    "CREATE TRIGGER reject_notice BEFORE INSERT ON ix_mps_notices FOR EACH ROW SIGNAL SQLSTATE '45000'"
assert(executeSQL(trigger)~=false)
expectedFailure=true
edit("dismiss",nil,7,"DB_ERROR")
expectedFailure=false
assert(executeSQL("DROP TRIGGER reject_notice")~=false)
assert(card(member,503).revision==7 and #member.messages==before)
local function slowRead(cb) m.personnel.Card(admin,503,1,cb) end
delay=true
run(function(cb)
    slowRead(cb)
    flush()
    m.invalidate(admin)
    pending(true)
end,"SESSION_CHANGED")
print("PASS atomic notification failure and session change during access check")

for i=600,704 do
    assert(executeSQL("INSERT INTO ix_characters VALUES (" .. i ..
        ",'personnel_test','76561198000000000','Identical','model','usarmy')")~=false)
    assert(executeSQL("INSERT INTO ix_mps_personnel (schema_id,character_id,faction_id,rank_id,unit_id,revision)" ..
        " VALUES ('personnel_test'," .. i .. ",'usarmy','" .. (i%2==0 and "sgt" or "pvt") .. "','alpha',1)")~=false)
end
for _,sort in ipairs({"name","level"}) do
    local seen, cursor, total, pvt = {},nil,0,false
    repeat
        local data=run(function(cb) m.personnel.List(alpha,"alpha",{sort=sort,limit=25,cursor=cursor},cb) end)
        assert(#data.entries<=25)
        for _, entry in ipairs(data.entries) do
            assert(not seen[entry.character_id])
            if sort=="level" then
                if entry.rank_id=="pvt" then pvt=true else assert(not pvt) end
            end
            seen[entry.character_id]=true
            total=total+1
        end
        cursor=data.cursor
    until not cursor
    assert(total==106)
end
print("PASS roster cursor pagination, 106 records, duplicate names and seniority")

m.config.regiments.cooldown = 0
local applicant = make(800)
PLUGIN:PlayerLoadedCharacter(applicant)
flush()
local rejected = write(applicant,"apply",{destination="alpha",expectedRevision=1})
write(admin,"resolve",{application=rejected.eventID,mode="reject",expectedRevision=1})
assert(applicant.messages[1].key=="mpsRejected")
local approved = write(applicant,"apply",{destination="alpha",expectedRevision=1})
write(admin,"resolve",{application=approved.eventID,mode="approve",expectedRevision=1})
assert(applicant.messages[2].key=="mpsApproved" and applicant.messages[3].key=="mpsUnit")
print("PASS localized application decisions and multiple changes in one event")

local now, sent = 0,nil
SysTime=function() return now end
ix.chat={classes={existing={prefix={"/Unit","/U"}}}}
function ix.chat.Register(key,def) ix.chat.classes[key]=def end
function ix.chat.Send(sender,key,text,_,recipients,info)
    local def=ix.chat.classes[key]
    if def:CanSay(sender,text,info or {})==false then return end
    assert(recipients and info and info.unit and info.rank and not info.name)
    sent={}
    for _,receiver in ipairs(recipients) do sent[receiver.active.id]=true end
end
PLUGIN:InitializedChatClasses()
assert(ix.chat.classes.mps_unit.prefix=="/MPSUnit")
assert(ix.chat.classes.mps_command.prefix=="/Command")
assert(ix.chat.classes.mps_unit:CanHear(alpha,bravo)==false)
local function say(client,mode,text,advance)
    now=now+(advance or 3)
    sent=nil
    ix.chat.Send(client,"mps_"..mode,text or "Доклад",false,{other},{unit="forged"})
    flush()
    return sent
end
local direct=say(alpha,"unit")
assert(direct[502] and direct[800] and not direct[503] and not direct[504] and not direct[506])
assert(not say(alpha,"unit","Повтор",0))
assert(not say(alpha,"unit",string.rep("x",201)))
m.config.chat.unit.descendants=true
local tree=say(alpha,"unit")
assert(tree[502] and tree[504] and not tree[503] and not tree[505] and not tree[506])
assert(not say(bravo,"command"))
assert(not say(alpha,"command")[504])
m.config.chat.command.descendants=true
local command=say(alpha,"command")
assert(command[502] and command[504] and not command[800] and not command[503] and not command[505])
assert(not say(child,"command")[502])
ready=false
assert(not say(alpha,"command"))
ready=true
-- Keep the dispatcher busy, change the speaker session, then release it.
delay=true
sent=nil
now=now+3
run(function(cb)
    m.settings.Get(admin,"unitDepth",cb)
    flush()
    ix.chat.Send(alpha,"mps_unit","Тест")
    m.invalidate(alpha)
    pending(true)
end)
assert(not sent)
m.config.chat.unit.enabled=false
assert(not say(alpha,"unit"))
print("PASS Helix chat prefix collision, closed audience, command grants, descendants, spam and length")
