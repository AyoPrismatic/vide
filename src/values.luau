--!strict
--!optimize 2

local flags = require "./flags"
local branch = require "./branch"
local source = require "./source"
local effect = require "./effect"
local cleanup = require "./cleanup"
local timeout = require "./timeout" ()

type Array<T> = { T }
type Map<K, V> = { [K]: V }
type Source<T> = () -> T

local function values<K, V, Obj>(
    input: Source<Map<K, V>>,
    component: (V, Source<K>, Source<boolean>) -> (Obj, ...number)
): Source<Array<Obj>>
    local update_count = 0
    local scope_count = 0 -- number of entries in scopes
    local scopes = {} :: Map<V, {
        destroy: () -> (),
        object: Obj,
        index: K?,
        index_source: source.Source<K & {}>,
        count: number,
        delay: number,
        present: source.Source<boolean>,
        timeout: { cancel: boolean }?,
    }>

    local output = source({} :: Array<Obj>)
    local function update_output()
        local objects = table.create(scope_count)

        for _, scope in scopes do
            table.insert(objects, scope.object)
        end

        output(objects)
    end

    -- set to true if a scope is created or destroyed, outlives an update that errors
    local children_need_update = false

    effect(function()
        local data = input()

        local count = update_count
        update_count += 1

        local first_err: string? -- thrown after all scopes are handled
        local function set(source, value)
            local ok, err = pcall(source, value)
            if not ok then first_err = first_err or err :: any end
        end

        if flags.strict then -- check for duplicate values
            local map = {}
            for _, v in data do
                if map[v] then
                    error("table source passed to `values()` contains duplicate values", 0)
                end
                map[v] = true
            end
        end

        local visited = 0

        -- create or update scopes
        for i, v in data do
            local scope = scopes[v]
            if scope == nil or scope.count ~= count then visited += 1 end -- count duplicates once

            if scope == nil then -- create new scope and create component
                local index_source = source(i)
                local present = source(false)

                local delay = nil :: number?
                local ok, destroy, object = pcall(branch, function()
                    local object, t = component(v, index_source, present)
                    delay = t
                    return object
                end)

                if not ok then -- destroy is the error
                    first_err = first_err or destroy :: any
                    visited -= 1
                    continue
                end

                set(present, true)

                children_need_update = true

                scope_count += 1
                scopes[v] = {
                    destroy = destroy,
                    object = object,
                    index = i,
                    index_source = index_source,
                    count = count,
                    delay = delay or 0,
                    present = present,
                    timeout = nil,
                }
            else -- update scope
                scope.count = count

                if scope.index ~= i then
                    if scope.timeout then -- value is in input table again; cancel destruction
                        scope.timeout.cancel = true
                        scope.timeout = nil
                        set(scope.present, true)
                    end

                    scope.index = i
                    set(scope.index_source, i)
                end
            end
        end

        -- destroy scopes
        if visited < scope_count then for v, scope in scopes do
            if scope.count < count then -- if count is not latest then value is no longer in the input table
                set(scope.present, false)

                if scope.delay == 0 then
                    scopes[v] = nil
                    scope_count -= 1
                    children_need_update = true
                    local ok, err = pcall(scope.destroy)
                    if not ok then first_err = first_err or err :: any end
                else
                    scope.index = nil -- set to nil for the `scope.index ~= i` check
                    if scope.timeout == nil then
                        scope.timeout = timeout(scope.delay, function() -- todo: possible redundant updates
                            scopes[v] = nil -- before cleanups, they can bring the value back
                            scope_count -= 1
                            local ok, err = pcall(scope.destroy)
                            update_output()
                            if not ok then error(err, 0) end
                        end)
                    end
                end
            end
        end end

        if children_need_update then
            children_need_update = false
            update_output()
        end

        if first_err then error(first_err, 0) end
    end)

    cleanup(function()
        for _, scope in scopes do
            if scope.timeout then scope.timeout.cancel = true end
        end
    end)

    return output
end

return values
