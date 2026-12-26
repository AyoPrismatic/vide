--!strict
--!optimize 2

local queue = {} :: {
    { t: number, fn: () -> (), cancel: boolean }
}

local function timeout(t: number, fn: () -> ())
    local handle = { t = t, fn = fn, cancel = false }
    table.insert(queue, handle)
    return handle
end

local function update_timeouts(dt: number)
    -- callbacks can change the queue (even step it again), so take out what is due first
    local due: typeof(queue)?

    for i = #queue, 1, -1 do
        local handle = queue[i]
        handle.t -= dt

        if handle.cancel or handle.t <= 0 then
            if handle.cancel then handle.fn = nil :: any end
            queue[i] = queue[#queue]
            queue[#queue] = nil

            if not handle.cancel then
                due = due or {}
                table.insert(due :: typeof(queue), handle)
            end
        end
    end

    if not due then return end

    local first_err: string?

    for _, handle in due :: typeof(queue) do
        if not handle.cancel then
            local ok, err = pcall(handle.fn)
            if not ok then first_err = first_err or err :: any end
        end
    end

    if first_err then error(first_err, 0) end
end

return function() return timeout, update_timeouts end
