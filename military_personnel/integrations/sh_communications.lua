local phrases = {
    Rank={"Вам присвоено звание %s.", "Your new rank is %s."},
    Promote={"Вы повышены до %s.", "You were promoted to %s."},
    Demote={"Вы понижены до %s.", "You were demoted to %s."},
    Remove={"С вас снято звание %s.", "Your rank of %s was removed."},
    Unit={"Вы зачислены в %s.", "You have joined %s."},
    Transfer={"Вы переведены в %s.", "You have transferred to %s."},
    Exclude={"Вы исключены из %s.", "You have left %s."},
    Position={"Ваша новая должность — %s.", "Your new position is %s."},
    Relieve={"Вы освобождены от должности %s.", "You are no longer %s."},
    Approved={"Заявка одобрена.", "Your application was approved."},
    Rejected={"Заявка отклонена.", "Your application was rejected."},
    Appoint={"Вы назначены командиром %s.", "You now command %s."},
    Dismiss={"Вы освобождены от командования %s.", "You no longer command %s."},
    ChatDenied={"Канал недоступен.", "Channel unavailable."},
    ChatLimit={"Проверьте длину сообщения и интервал отправки.", "Check message length and cooldown."}
}
for i, lang in ipairs({"russian","english"}) do
    local data = {}
    for key, pair in pairs(phrases) do data["mps" .. key] = pair[i] end
    ix.lang.AddTable(lang, data)
end

local function available(prefix, key)
    local command = ix.command.list[prefix:sub(2):lower()]
    if command and not (command.chatClass and command.chatClass.uniqueID == key) then return false end
    for id, class in pairs(ix.chat.classes) do
        if id ~= key then
            local list = type(class.prefix) == "table" and class.prefix or {class.prefix}
            for _, value in ipairs(list) do
                if value:lower() == prefix:lower() then return false end
            end
        end
    end
    return true
end

local function register(mode, name, title)
    local key = "mps_" .. mode
    if ix.chat.classes[key] and not ix.chat.classes[key].mps then return end
    local prefix = "/" .. name
    if not available(prefix, key) then prefix = "/MPS" .. name end
    if not available(prefix, key) then return end
    -- Helix CanSay is synchronous. Refuse the initial broadcast, then re-enter
    -- with a one-use server-owned table after the asynchronous membership query.
    local permit
    local def = {prefix=prefix, description=title, mps=true}
    function def:CanSay(client, message, data)
        if not SERVER or not ix.military or ix.military.state ~= "ready" then return false end
        if permit and data == permit then
            permit = nil
            return true
        end
        ix.military.routeChat(client, mode, message, function(receivers, info)
            if ix.chat.classes[key] ~= def or #receivers == 0 then return end
            permit = info
            local ok = pcall(ix.chat.Send, client, key, message, false, receivers, info)
            permit = nil
            if not ok then ErrorNoHalt("[MPS] Ошибка отправки в закрытый канал.\n") end
        end)
        return false
    end
    function def:CanHear() return false end -- Only the explicit audience may receive it.
    function def:OnChatAdd(client, message, _, info)
        if not IsValid(client) or not info or not info.color then return end
        local char, viewer = client:GetCharacter(), LocalPlayer():GetCharacter()
        if not char or not viewer or char:GetID() ~= info.id then return end
        local known = viewer == char or not viewer.DoesRecognize or viewer:DoesRecognize(char)
        local hex = info.color
        local color = Color(tonumber(hex:sub(2,3),16), tonumber(hex:sub(4,5),16), tonumber(hex:sub(6,7),16))
        local label = (mode == "command" and "[КМД] " or "") .. "[" .. info.unit .. "] "
        chat.AddText(color, label .. info.rank .. (known and char:GetName() or L("someone")),
            Color(235,235,235), ": " .. message)
    end
    ix.chat.Register(key, def)
end

function PLUGIN:InitializedChatClasses()
    register("unit","Unit","Чат подразделения")
    register("command","Command","Командный чат")
end
