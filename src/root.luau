--!strict
--!optimize 2

local flags = require "./flags"
local graph = require "./graph"
type Node<T> = graph.Node<T>
local create_node = graph.create_node
local push_scope = graph.push_scope
local pop_scope = graph.pop_scope
local destroy = graph.destroy

local refs = {}

local function root<T...>(fn: (destroy: () -> ()) -> T...): (() -> (), T...)
    local node = create_node(false, false, false)

    refs[node] = true -- prevent gc of root node

    local destroy = function()
        if not refs[node] then error "root already destroyed" end
        if flags.strict and table.find(graph.scopes, node) then -- keep refs[node], so it can be destroyed later
            error("attempt to destroy an active scope", 0)
        end
        refs[node] = nil
        destroy(node)
    end

    push_scope(node)

    local result = table.pack(xpcall(fn :: (() -> ()) -> ...unknown, debug.traceback, destroy))

    pop_scope()

    if not result[1] then
        if refs[node] then pcall(destroy) end -- a cleanup error must not hide this one
        error(`error while running root():\n\n{result[2]}`, 0)
    end

    return destroy, unpack(result :: any, 2, result.n)
end

return root :: <T...>(fn: (destroy: () -> ()) -> T...) -> (() -> (), T...)
