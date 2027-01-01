local theme = ix.militaryTheme
local ui = {pages={},errors={
    DENIED="Недостаточно полномочий.", INVALID="Проверьте значения полей.",
    STALE="Данные изменились. Обновите раздел.", BUSY="Запрос уже выполняется.",
    NOT_READY="Система ещё не готова.", DB_ERROR="Ошибка базы данных.",
    RESPONSE_TOO_LARGE="Ответ слишком большой. Сузьте выборку.",
    COMMIT_UNKNOWN="Статус записи неизвестен. Сверьте историю перед повтором.",
    DEPTH="Есть подразделения глубже этого уровня.", NO_PROFILE="Профиль ещё не создан."
}}
if ix.militaryUI and ix.militaryUI.Close then ix.militaryUI.Close() end
ix.militaryUI=ui
local sections={
    {"overview","Обзор","house"}, {"profile","Личное дело","user"},
    {"roster","Личный состав","group","roster"}, {"tree","Подразделения","chart_organisation"},
    {"ranks","Звания","award_star_gold_1"}, {"positions","Должности","briefcase"},
    {"applications","Заявки","inbox"}, {"history","История","clock"},
    {"administration","Управление","shield","administration"}, {"settings","Настройки","cog"}
}
local labels={}
for _,spec in ipairs(sections) do labels[spec[1]]=spec[2] end

local state
local serial=0
local function live(s)
    local player=LocalPlayer()
    return s and s==state and IsValid(s.root) and IsValid(player) and player:GetCharacter()==s.character
        and s.character:GetID()==s.id
end
function ui.Live() return live(state) end
function ui.Session() return state end
function ui.Scale(n) return math.floor(n*(state and state.scale or 1)+.5) end
local px=ui.Scale

local function rect(color,x,y,w,h)
    surface.SetDrawColor(color)
    surface.DrawRect(x,y,w,h)
end
function ui.Panel(parent,dock,color,height)
    local panel=parent:Add("DPanel")
    panel:Dock(dock)
    if height then panel:SetTall(px(height)) end
    panel.Paint=function(_,w,h) rect(color,0,0,w,h) end
    return panel
end

function ui.Label(parent,text,style,color,height)
    local item=parent:Add("DLabel")
    item:Dock(TOP)
    item:DockMargin(px(12),px(4),px(12),px(4))
    item:SetFont(style or "MPS.Body")
    item:SetTextColor(color or theme.text)
    item:SetText(text)
    item:SetTall(px(height or 24))
    item:SetWrap(true)
    item:SetAutoStretchVertical(true)
    return item
end

function ui.Button(parent,caption,click,width,danger)
    local b=parent:Add("DButton")
    b:Dock(width and LEFT or TOP)
    b:DockMargin(px(5),px(4),px(5),px(4))
    b:SetSize(px(width or 140),px(32))
    b:SetText(caption)
    b:SetTextColor(theme.text)
    b:SetFont("MPS.Small")
    b.Paint=function(self,w,h)
        rect(self:IsHovered() and theme.hover or (danger and theme.warning or theme.accent),0,0,w,h)
    end
    local owner=state
    b.DoClick=function() if live(owner) then click() end end
    return b
end

function ui.Status(message,failed)
    if not live(state) then return end
    state.status:SetText(message or "")
    state.status:SetTextColor(failed and theme.amber or theme.muted)
    state.status:SetTooltip(message or "")
end

function ui.Track(window)
    if IsValid(window) and state then state.dialogs[window]=true end
    return window
end
function ui.Prompt(title,text,value,callback)
    local s=state
    ui.Track(Derma_StringRequest(title,text,value,function(input)
        if live(s) then callback(input) end
    end))
end
function ui.Confirm(description,title,yes,callback,no)
    local s=state
    ui.Track(Derma_Query(description,title,yes,function()
        if live(s) then callback() end
    end,no))
end

function ui.Close()
    local s=state
    if not s then return end
    state=nil
    for dialog in pairs(s.dialogs) do if IsValid(dialog) then dialog:Remove() end end
    if ui.ClearRegiments then ui.ClearRegiments() end
    if ix.militaryDisplay and ix.militaryDisplay.CloseRanks then ix.militaryDisplay.CloseRanks() end
    if IsValid(s.root) then s.root:Remove() end
end

-- One in-flight request per workspace. A late reply cannot replace a different
-- page or reopen a window after a character switch, close or timeout.
function ui.Send(channel,payload,done,errors)
    local s=state
    if not live(s) or s.pending then return false end
    serial=serial%2147483647+1
    payload.seq=serial
    local raw=util.TableToJSON(payload)
    if not raw or #raw>4091 then ui.Status("Слишком длинный запрос.",true) return false end
    s.pending={seq=serial,channel=channel,done=done,errors=errors or {},untilTime=SysTime()+25}
    ui.Status("Загрузка данных…")
    net.Start(channel)
    net.WriteUInt(s.id,32)
    net.WriteString(raw)
    net.SendToServer()
    return true
end
local function receive(channel)
    net.Receive(channel,function()
        local s=state
        if not live(s) or net.ReadUInt(32)~=s.id then return end
        local pending=s.pending
        if not pending or pending.channel~=channel then return end
        local packet=util.JSONToTable(net.ReadString(),false,true)
        if not packet or packet.seq~=pending.seq then return end
        s.pending=nil
        if packet.error then
            local message=pending.errors[packet.error] or ui.errors[packet.error] or ("Ошибка — " .. packet.error)
            ui.Status(message,true)
            if packet.error=="DENIED" and IsValid(s.body) then
                s.body:Clear()
                ui.Label(s.body,message,"MPS.Title",theme.amber,36)
            end
            return
        end
        ui.Status("Данные обновлены   ·   " .. os.date("%H:%M:%S"))
        pending.done(packet)
    end)
end
receive("ixMPS.Ranks")
receive("ixMPS.Regiments")

function ui.Query(action,data,done,write)
    return ui.Send("ixMPS.Regiments",{action=action,data=data or {},write=write},function(packet)
        done(packet.result)
    end)
end

function ui.Render(key,title)
    local s=state
    s.key=key
    s.title:SetText(title or labels[key])
    if IsValid(s.body) then s.body:Remove() end
    s.body=s.content:Add("DScrollPanel")
    s.body:Dock(FILL)
    s.body:DockMargin(px(10),px(8),px(10),px(8))
    return s.body
end

function ui.Go(key,opts)
    if not live(state) or state.pending then return end
    local load=ui.pages[key]
    if load then load(opts or {}) end
end

local function navigation(s)
    local side=ui.Panel(s.root,LEFT,theme.side)
    s.side=side
    side:SetZPos(5)
    side:SetWide(px(s.compact and 56 or 201))
    local mark=ui.Panel(side,TOP,theme.panel,62)
    mark.Paint=function(_,w,h)
        rect(theme.panel,0,0,w,h)
        rect(theme.olive,0,0,px(4),h)
        draw.SimpleText("MPS","MPS.Title",w/2,h/2,theme.text,TEXT_ALIGN_CENTER,TEXT_ALIGN_CENTER)
    end
    local nav=side:Add("DScrollPanel")
    nav:Dock(FILL)
    nav:DockMargin(0,px(8),0,0)
    for _,spec in ipairs(sections) do
        local key,title,icon,flag=unpack(spec)
        if not flag or s.data.access[flag] then
            local b=nav:Add("DButton")
            b:Dock(TOP)
            b:SetTall(px(42))
            b:SetText("")
            b:SetTooltip(title)
            local image=Material("icon16/" .. icon .. ".png","smooth")
            b.Paint=function(self,w,h)
                if key==s.key or self:IsHovered() then
                    rect(key==s.key and theme.accent or theme.panel,0,0,w,h)
                end
                if key==s.key then rect(theme.olive,0,0,px(4),h) end
                surface.SetDrawColor(255,255,255)
                surface.SetMaterial(image)
                surface.DrawTexturedRect(px(19),px(13),px(16),px(16))
                if not s.compact then
                    draw.SimpleText(title,"MPS.Body",px(48),h/2,theme.text,TEXT_ALIGN_LEFT,TEXT_ALIGN_CENTER)
                end
            end
            b.DoClick=function() ui.Go(key) end
        end
    end
end

function ui.Permissions(data)
    local s=state
    if not live(s) then return end
    local rebuild=not IsValid(s.side)
    if not rebuild then
        for key,value in pairs(data.access) do
            if value~=s.data.access[key] then rebuild=true break end
        end
    end
    s.data=data
    if rebuild then
        if IsValid(s.side) then s.side:Remove() end
        navigation(s)
    end
    s.header:SetText(data.faction .. "    /    #" .. data.characterID .. "   " .. data.own.name)
end

local function bootstrap(s,key,id)
    ui.Query("overview",{},function(data)
        ui.Permissions(data)
        if key=="overview" then return ui.Go("overview",{initial=true}) end
        local role=({assign="rank",demote="rank",promote="rank",transfer="transfer",position="position",
            appoint="appoint",roster="roster",administration="administration"})[key]
        if role and not data.access[role] then
            ui.Go("overview",{initial=true})
            return ui.Status(ui.errors.DENIED,true)
        end
        if id and id>0 then
            if role=="rank" then return ui.Go("ranks",{target=id,mode=key}) end
            return ui.Go("inspect",{target=id,mode=key})
        end
        ui.Go(key)
    end)
end

function ui.Open(key,id,host)
    ui.Close()
    local character=LocalPlayer():GetCharacter()
    if not character then return end
    local embedded=IsValid(host)
    local w=embedded and host:GetWide() or math.floor(ScrW()*.94)
    local h=embedded and host:GetTall() or math.floor(ScrH()*.90)
    local root=embedded and host:Add("DPanel") or vgui.Create("DFrame")
    local s={root=root,id=character:GetID(),character=character,dialogs={},host=host,embedded=embedded,
        scale=math.Clamp(math.min(w/1210,h/710)*theme.scale,.92,1.42)}
    state=s
    s.compact=w<px(1060)
    s.width=w-px(s.compact and 56 or 201)-px(20)-18
    for style,settings in pairs({Small={14,500},Body={16,500},Title={22,700},Value={19,600}}) do
        surface.CreateFont("MPS." .. style,{font=theme.font,size=px(settings[1]),weight=settings[2],extended=true})
    end
    if embedded then root:Dock(FILL) else
        root:SetSize(w,h)
        root:SetTitle("")
        root:ShowCloseButton(false)
        root:SetDraggable(false)
        root:Center()
        root:MakePopup()
    end
    local oldRemove=root.OnRemove
    root.OnRemove=function(self)
        if state==s then s.root=nil ui.Close() end
        if oldRemove then oldRemove(self) end
    end
    root:DockPadding(0,0,0,0)
    root.Paint=function(_,width,height) rect(theme.bg,0,0,width,height) end
    local header=ui.Panel(root,TOP,theme.side,50)
    local function tool(name,fn)
        local b=ui.Button(header,name,fn,105)
        b:Dock(RIGHT)
    end
    if not embedded then tool("Закрыть",ui.Close) end
    tool("Обновить",function() ui.Open(s.key or "overview",nil,s.host) end)
    s.title=header:Add("DLabel")
    s.title:Dock(LEFT)
    s.title:DockMargin(px(16),0,px(8),0)
    s.title:SetWide(px(295))
    s.title:SetFont("MPS.Title")
    s.title:SetText("Кадровая служба")
    s.title:SetTextColor(theme.text)
    s.header=header:Add("DLabel")
    s.header:Dock(FILL)
    s.header:SetFont("MPS.Small")
    s.header:SetTextColor(theme.muted)
    s.header:SetText("")
    local footer=ui.Panel(root,BOTTOM,theme.side,33)
    s.status=footer:Add("DLabel")
    s.status:Dock(FILL)
    s.status:DockMargin(px(14),0,px(8),0)
    s.status:SetFont("MPS.Small")
    s.content=ui.Panel(root,FILL,theme.bg)
    s.content:SetZPos(100)
    s.status.Think=function()
        if not live(s) then
            if state==s then ui.Close() end
        elseif s.pending and SysTime()>s.pending.untilTime then
            s.pending=nil
            ui.Status("Нет ответа сервера. Обновите данные перед повтором операции.",true)
        end
    end
    bootstrap(s,key or "overview",id)
end

net.Receive("ixMPS.Open",function()
    local char=LocalPlayer():GetCharacter()
    if not char or net.ReadUInt(32)~=char:GetID() then return end
    local key,id=net.ReadString(),net.ReadUInt(32)
    ui.Open(key,id)
end)

function PLUGIN:CreateMenuButtons(tabs)
    if tabs["MPS"] then return end
    tabs["MPS"]={
        buttonColor=theme.olive,
        Create=function() end,
        OnSelected=function(_,panel) ui.Open("overview",nil,panel) end,
        OnDeselected=function(_,panel) if state and state.host==panel then ui.Close() end end
    }
end
function PLUGIN:CharacterLoaded() ui.Close() end
function PLUGIN:OnUnload() ui.Close() end
