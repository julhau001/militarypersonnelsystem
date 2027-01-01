local m=ix.military
local function rank(client,p,done)
    if p.action=="list" then return m.ranks.List(client,p.page,done) end
    if p.action=="inspect" then return m.ranks.Inspect(client,p.target,done) end
    if p.action=="assign" then return m.ranks.Assign(client,p.target,p.plan,done) end
    if p.action=="manage" then return m.ranks.Manage(client,p.operation,p.input,p.plan,done) end
end

local function regiment(client,p,done)
    if type(p.data)~="table" then return done(nil,"INVALID") end
    if p.write==true then
        if p.action=="configure" then
            return m.settings.Set(client,p.data.key,p.data.value,p.data,done)
        end
        return m.regiments.Execute(client,p.action,p.data,done)
    end
    if p.action=="settings" then return m.menuSettings(client,done) end
    if p.action=="audit" then return m.menuAudit(client,p.data,done) end
    return m.regiments.Query(client,p.action,p.data,done)
end

local function register(channel,burst,dispatch)
    util.AddNetworkString(channel)
    local states=setmetatable({},{__mode="k"})
    net.Receive(channel,function(bits,client)
        if bits<48 or bits>32768 then return end
        local ctx=m.session(client)
        if not ctx or net.ReadUInt(32)~=ctx.id then return end
        local now=SysTime()
        local state=states[client] or {tokens=burst,time=now}
        states[client]=state
        state.tokens,state.time=math.min(burst,state.tokens+3*(now-state.time)),now
        if state.tokens<1 then return end
        state.tokens=state.tokens-1
        local raw=net.ReadString()
        if #raw*8+40~=bits then return end
        local p=util.JSONToTable(raw,false,true)
        if type(p)~="table" or type(p.action)~="string" or #p.action>24
            or (p.seq~=nil and not m.rs.number(p.seq,1,2147483647)) then return end
        if dispatch==rank and not ({list=true,inspect=true,assign=true,manage=true})[p.action] then return end
        local function reply(result,err)
            if ix.military~=m or not m.current(ctx) then return end
            local message=util.TableToJSON({seq=p.seq,action=p.action,result=result,error=err,write=p.write==true})
            if not message or #message>60000 then message=util.TableToJSON({seq=p.seq,error="RESPONSE_TOO_LARGE"}) end
            net.Start(channel)
            net.WriteUInt(ctx.id,32)
            net.WriteString(message)
            net.Send(client)
        end
        if state.pending then return reply(nil,"BUSY") end
        state.pending=true
        dispatch(client,p,function(result,err)
            state.pending=false
            reply(result,err)
        end)
    end)
end
register("ixMPS.Ranks",5,rank)
register("ixMPS.Regiments",6,regiment)
