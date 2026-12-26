--!strict
--!optimize 2

local graph = require "./graph"
type Node<T> = graph.Node<T>
local get_scope = graph.get_scope
local untracked_effects = graph.untracked_effects

local function untrack<T>(source: () -> T): T
    local scope = get_scope()
    
    if scope then
        -- sources are only tracked if the node in scope has an effect
        local effect = scope.effect
        if not effect then return source() end -- already untracked

        local outer_effect = untracked_effects[scope] -- set if a write inside untrack() got here again
        scope.effect = false
        untracked_effects[scope] = effect

        local ok, result = xpcall(source, debug.traceback)

        scope.effect = effect
        untracked_effects[scope] = outer_effect

        if not ok then error(result, 0) end

        return result :: T
    else
        return source()
    end
end

return untrack :: ( <T>(fn: () -> T) -> T ) & ( (fn: () -> ()) -> () )
