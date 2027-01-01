local m = ix.military
local queue, active = {}, nil
local watchdog, sequence = nil, 0

local function reply(job, result, code)
    if not pcall(job.done, result, code) then
        ErrorNoHalt("[MPS] Ошибка обработчика результата.\n")
    end
end

function m.stop(code)
    m.state, m.failure = "blocked", code
    if watchdog then timer.Remove(watchdog) end
    local running, pending = active, queue
    active, queue = nil, {}
    if running then
        local failure = running.writing and "COMMIT_UNKNOWN" or code
        if running.writing then m.failure = failure end
        reply(running, nil, failure)
    end
    for _, job in ipairs(pending) do reply(job, nil, code) end
end

-- Await a single callback. No coroutine yields inside a DB transaction.
function m.await(start, timeout, failure)
    return coroutine.yield(start, timeout, failure)
end

local function pump()
    if active or #queue == 0 then return end
    local job = table.remove(queue, 1)
    active = job

    local function step(value, code)
        if active ~= job then return end
        local ok, result, second, failure = coroutine.resume(job.thread, value, code)
        if active ~= job then return end
        if not ok then
            ErrorNoHalt("[MPS] Ошибка серверной операции. Запись приостановлена.\n")
            return m.stop("INTERNAL")
        end
        if coroutine.status(job.thread) == "dead" then
            active = nil
            reply(job, result, second)
            if #queue > 0 then timer.Simple(0, pump) end
            return
        end

        local start, timeout = result, second
        local fired = false
        job.writing = failure == "COMMIT_UNKNOWN"
        local function resumeOnce(data, reason)
            if fired or active ~= job then return end
            fired = true
            timer.Remove(watchdog)
            job.writing = false
            step(data, reason)
        end
        local function abort()
            if fired or active ~= job then return end
            if failure == "DENIED" then return resumeOnce(nil, failure) end
            m.stop(failure)
        end

        -- GMod may defer timer removal until the next frame.
        sequence = sequence + 1
        watchdog = "ixMPS.CoreTimeout." .. tostring(m) .. "." .. sequence
        timer.Create(watchdog, timeout, 1, abort)
        if not pcall(start, resumeOnce) then abort() end
    end
    step()
end

function m.dispatch(work, done, startup)
    if type(done) ~= "function" then return end
    if not startup and m.state ~= "ready" then return done(nil, "NOT_READY") end
    if #queue >= m.config.queueLimit then return done(nil, "BUSY") end
    queue[#queue + 1] = {thread = coroutine.create(work), done = done}
    pump()
end
