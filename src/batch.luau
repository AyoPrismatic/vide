local flags = require "./flags"
local graph = require "./graph"

local function batch(setter: () -> ())
    local already_batching = flags.batch
    local from

    if not already_batching then
        flags.batch = true
        from = graph.get_update_queue_length()
    end

    local ok, err: string? = xpcall(setter, debug.traceback)
    local flush_ok, flush_err = true, nil

    if not already_batching then
        flags.batch = false
        flush_ok, flush_err = pcall(graph.flush_update_queue, from)
    end

    if not ok then error(`error occured while batching updates: {err}`, 0) end
    if not flush_ok then error(flush_err, 0) end
end

return batch
