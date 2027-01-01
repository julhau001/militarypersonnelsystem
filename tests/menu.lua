-- LuaJIT smoke tests. Real MPS net callbacks, simulated Helix/Derma boundaries.
Schema.folder="menu_test"
local admin,member=table.Copy(actor),table.Copy(actor)
local function character(client,id)
    local ch=table.Copy(char)
    ch.id,ch.faction=id,3
    function ch:GetName() return "Пользователь " .. id end
    function client:GetCharacter() return ch end
    function client:SteamID64() return "76561198000000" .. id end
end
character(admin,910)
character(member,911)
player.GetAll=function() return {admin,member} end
local grants=true
CAMI.PlayerHasAccess=function(p,key,cb) cb(p==admin and grants) end
ready=true
ix.command.list.mps={description="Another plugin"}
local m=boot()
assert(m.state=="ready")
assert(ix.command.list.mps.description=="Another plugin" and ix.command.list.militarymenu)
local function read(p,action,opts,err)
    return run(function(cb) m.regiments.Query(p,action,opts or {},cb) end,err)
end
local restricted=read(member,"overview").access
assert(not restricted.audit and not restricted.settings and not restricted.administration and not restricted.roster)
local allowed=read(admin,"overview").access
assert(allowed.administration and allowed.settings and allowed.roster and allowed.audit)
local first=read(member,"tree")
assert(#first.entries==1 and first.entries[1].id=="hq" and first.entries[1].branch and not first.entries[1].actions)
local branch=read(member,"tree",{expanded={"hq","alpha"}})
assert(#branch.entries==4 and branch.entries[3].id=="a1" and branch.entries[3].depth==2)
assert(#read(member,"tree",{search="platoon"}).entries==1)
read(admin,"tree",{expanded={{}}},"INVALID")
read(member,"tree",{expanded="hq"},"INVALID")
run(function(cb) m.menuSettings(member,cb) end,"DENIED")
run(function(cb) m.menuAudit(member,{},cb) end,"DENIED")
run(function(cb) m.menuAudit(admin,{kind={}},cb) end,"INVALID")
run(function(cb) m.menuAudit(admin,{from=222,to=100},cb) end,"INVALID")
run(function(cb) m.menuAudit(admin,{characterID="911"},cb) end,"INVALID")
local result=run(function(cb) m.menuAudit(admin,{characterID=911,search="911",kind="profile.created",from=1,to=os.time()+1},cb) end)
assert(#result.entries==1 and tonumber(result.entries[1].target_id)==911)
assert(#run(function(cb) m.menuAudit(admin,{search="%' OR 1=1"},cb) end).entries==0)
run(function(cb) m.regiments.Transfer(admin,911,{requestID="test-join-911",expectedRevision=1,reason="Зачисление",
    destination="alpha",catalogRevision=1,rankRevision=1},cb) end)
print("PASS menu capability isolation, command collision, tree expansion, hidden fields and filtered audit")

-- Support the methods used by the panels without emulating a game renderer.
local width,height,time=1280,720,100
local viewer=admin
function ScrW() return width end
function ScrH() return height end
function SysTime() return time end
function LocalPlayer() return viewer end
function math.Clamp(n,low,high) return math.max(low,math.min(high,n)) end
function string.Trim(s) return (s:gsub("^%s+",""):gsub("%s+$","")) end
LEFT,RIGHT,TOP,BOTTOM,FILL=1,2,3,4,5
local noop=function() end
surface={CreateFont=noop,SetDrawColor=noop,DrawRect=noop,SetMaterial=noop,DrawTexturedRect=noop}
draw={SimpleText=noop}
notification={AddLegacy=noop}
cookie.Set=noop
util.IsValidModel=function() return true end
Vector=function(...) return {...} end
local panel={}
local function create(class)
    return setmetatable({class=class,children={},valid=true,w=100,h=32,margin={0,0,0,0}},{__index=panel})
end
local lastFrame
vgui={Create=function(kind)
    local f=create(kind)
    if kind=="DFrame" then lastFrame=f end
    return f
end}
local prompt,confirm
function Derma_StringRequest(_,_,_,callback) prompt=callback return create("DFrame") end
function Derma_Query(_,_,_,callback) confirm=callback return create("DFrame") end
function panel:Add(kind)
    local item=create(kind)
    table.insert(self.children,item)
    return item
end
function panel:Clear() for _,v in ipairs(self.children) do v:Remove() end self.children={} end
function panel:Remove() self.valid=false self:Clear() if self.OnRemove then self:OnRemove() end end
panel.Close=panel.Remove
function panel:SetSize(w,h) self.w,self.h=w,h end
function panel:GetWide() return self.w end
function panel:GetTall() return self.h end
function panel:SetWide(w) self.w=w end
function panel:SetTall(h) self.h=h end
function panel:SetText(s) assert(type(s)=="string") self.text=s end
function panel:GetValue() return self.text or "" end
function panel:SetChecked(v) self.checked=v end
function panel:GetChecked() return self.checked end
function panel:Dock(d) self.direction=d end
function panel:DockMargin(...) self.margin={...} end
function panel:DockPadding(...) self.padding={...} end
function panel:SetZPos(z) self.z=z end
function panel:SetTooltip(v) self.tip=v end
for _,method in ipairs({"SetPos","SetFont","SetTextColor","SetWrap","SetAutoStretchVertical",
    "SetMaterial","SetPlaceholderText","SetKeepAspect","SetPaintBackground","SetBackgroundColor",
    "SetContentAlignment","SetVisible","SetMouseInputEnabled","SetTitle","ShowCloseButton","SetDraggable",
    "SetModel","SetCamPos","SetLookAt","SetFOV","SetEditable","SetValue","SetSortItems","AddChoice",
    "Center","MakePopup","IsHovered"}) do panel[method]=noop end
local function find(p,text)
    if not p.valid then return end
    if p.text==text or p.tip==text then return p end
    for _,child in ipairs(p.children) do
        local found=find(child,text)
        if found then return found end
    end
end
local function check(p,w,h)
    if not p.valid then return end
    if p.Paint then p:Paint(w,h) end
    if p.PerformLayout then p:PerformLayout(w,h) end
    local pads=p.padding or {0,0,0,0}
    local available=w-pads[1]-pads[3]
    local rowH=h-pads[2]-pads[4]
    local children={}
    for i,child in ipairs(p.children) do
        if child.valid then children[#children+1]=child child.index=i end
    end
    table.sort(children,function(a,b)
        if (a.z or 0)==(b.z or 0) then return a.index<b.index end
        return (a.z or 0)<(b.z or 0)
    end)
    for _,child in ipairs(children) do
        local direction=child.direction
        local l,top,r,bottom=unpack(child.margin)
        local cw,ch=child.w,child.h
        if direction==LEFT or direction==RIGHT then
            available=available-cw-l-r
            assert(available>=0,"overflow "..p.class.." in "..width.." by "..(-available).."px, "..tostring(child.text))
            ch=rowH-top-bottom
        elseif direction==TOP or direction==BOTTOM then
            cw=available-l-r
            if p.class~="DScrollPanel" then rowH=rowH-ch-top-bottom end
        elseif direction==FILL then
            cw,ch=available-l-r,rowH-top-bottom
        end
        check(child,cw,ch)
    end
end
local hooks=PLUGIN
local handlers={["ixMPS.Ranks"]=net["ixMPS.Ranks"],["ixMPS.Regiments"]=net["ixMPS.Regiments"]}
local mailbox,packet,blocked,late={},nil,false,nil
net.Start=function(channel) packet={channel=channel} end
net.WriteUInt=function(n) packet[#packet+1]=n end
net.WriteString=function(s) packet[#packet+1]=s end
net.ReadUInt=function() return table.remove(mailbox,1) end
net.ReadString=net.ReadUInt
net.SendToServer=function()
    local sent=packet
    time=time+1
    timer.Simple(0,function()
        mailbox=sent
        handlers[sent.channel](#sent[2]*8+40,viewer)
    end)
end
net.Send=function(client)
    assert(client==viewer)
    local reply=packet
    local function finish() mailbox=reply net[reply.channel]() end
    if blocked then late=finish else timer.Simple(0,finish) end
end
CLIENT,SERVER=true,false
PLUGIN={}
include("sh_plugin.lua")
local ui=ix.militaryUI
local tabs={}
PLUGIN:CreateMenuButtons(tabs)
assert(tabs.MPS)
local function visit(key)
    ui.Go(key)
    flush()
    local state=ui.Session()
    assert(state.key==key, key .. " got " .. tostring(state.key) .. " " .. tostring(state.status.text))
    assert(not state.pending and #state.body.children>0)
    check(state.root,state.root.w,state.root.h)
end
for _,size in ipairs({{1280,720},{1920,1080},{2560,1440}}) do
    width,height=unpack(size)
    for _,embedded in ipairs({false,true}) do
        local host=create("Panel")
        host:SetSize(math.floor(width*.66),math.floor(height-width*.06))
        if embedded then
            tabs.MPS:OnSelected(host)
            ui.Session().root:SetSize(host.w,host.h)
        else ui.Open() end
        flush()
        assert(ui.Session().key=="overview")
        for _,key in ipairs({"overview","profile","roster","tree","ranks","positions","applications","history","administration","settings"}) do
            visit(key)
            if key=="tree" then
                find(ui.Session().body,"+"):DoClick()
                flush()
                assert(find(ui.Session().body,"−"))
            elseif key=="history" then
                find(ui.Session().body,"Кадровый журнал"):DoClick()
                flush()
                assert(find(ui.Session().body,"Найти"))
                check(ui.Session().root,ui.Session().root.w,ui.Session().root.h)
            end
        end
        if embedded then tabs.MPS:OnDeselected(host) else ui.Close() end
        assert(not ui.Session())
    end
end
print("PASS 10 Derma sections, standalone and Helix tab, simulated widths at 720p, 1080p and 1440p")

local function command(key, target)
    local def=ix.command.list[key]
    assert(def and def:OnCheckAccess(viewer))
    CLIENT,SERVER=false,true
    def:OnRun(viewer,target)
    CLIENT,SERVER=true,false
    flush()
end
command("militarymenu")
assert(ui.Session().key=="overview")
command("militarytransfer",911)
assert(ui.Session().key=="roster" and find(lastFrame,"ID нового подразделения"))
command("militarysetposition",911)
assert(find(lastFrame,"ID должности, пусто — снять"))
command("militarysetcommander",911)
assert(prompt)
prompt("Назначение по приказу")
assert(confirm)
local function commander()
    return #executeSQL("SELECT * FROM ix_mps_commanders WHERE schema_id='menu_test' AND character_id=911")
end
assert(commander()==0)
confirm()
flush()
assert(commander()==1)
for _,key in ipairs({"militarypromote","militarydemote","militarysetrank"}) do
    command(key,911)
    assert(ui.Session().key=="ranks")
    find(ui.Session().body,"Выбрать"):DoClick()
    flush()
    assert(find(lastFrame,"Причина кадрового изменения"))
end
visit("settings")
local function depth()
    return run(function(cb) m.settings.Get(admin,"unitDepth",cb) end).value
end
find(ui.Session().body,"Изменить"):DoClick()
prompt("14")
prompt("Проверка настройки")
assert(depth()==12)
confirm()
flush()
assert(depth()==14)
ui.Session().root:Remove()
assert(not ui.Session())
print("PASS command shortcuts, target forms, explicit confirmations, appointment and settings save")

viewer=member
ui.Open()
flush()
assert(not find(ui.Session().root,"Управление") and find(ui.Session().root,"Личный состав"))
run(function(cb) m.regiments.Execute(admin,"personnel",{target=911,mode="dismiss",expectedRevision=3,
    requestID="menu-dismissal",catalogRevision=1,reason="Окончание полномочий"},cb) end)
visit("overview")
assert(not find(ui.Session().root,"Управление") and not find(ui.Session().root,"Личный состав"))
visit("settings")
assert(not find(ui.Session().body,"НАСТРОЙКИ СЕРВЕРА"))
ui.Go("audit")
flush()
assert(ui.Session().status.text==ui.errors.DENIED)
local function forged(action,data,write)
    local errorCode
    ui.Query(action,data,function() errorCode="success" end,write)
    flush()
    assert(not errorCode and ui.Session().status.text==ui.errors.DENIED)
end
forged("configure",{key="pageSize",value=10,requestID="forged-config",expectedRevision=0,reason="Подмена"},true)
forged("settings",{})
ui.Close()
viewer=admin
ui.Open()
flush()
blocked=true
ui.Go("settings")
flush()
assert(ui.Session().pending and late)
time=time+30
ui.Session().status:Think()
assert(not ui.Session().pending)
blocked=false
visit("profile")
late()
assert(ui.Session().key=="profile")
PLUGIN:CharacterLoaded()
assert(not ui.Session())
print("PASS menu denial, forged config write, timeout, late response and character change")
PLUGIN=hooks
SERVER,CLIENT=true,false
