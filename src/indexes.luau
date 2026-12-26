--!strict
--!optimize 2

local branch = require "./branch"
local source = require "./source"
local effect = require "./effect"
local cleanup = require "./cleanup"
local timeout = require "./timeout" ()

type Array<T> = { T }
type Map<K, V> = { [K]: V }
type Source<T> = () -> T

local function indexes<K, V, Obj>(
    input: Source<Map<K, V>>,
    component: (Source<V>, K, Source<boolean>) -> (Obj, ...number)
): Source<Array<Obj>>
    local update_count = 0
    local scope_count = 0 -- number of entries in scopes
    local scopes = {} :: Map<K, {
        destroy: () -> (),
        object: Obj,
        value: V?,
        value_source: source.Source<V & {}>,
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

        local visited = 0

        -- create or update scopes
        for i, v in data do
            local scope = scopes[i]
            if scope == nil or scope.count ~= count then visited += 1 end -- count repeated keys once

            if scope == nil then -- create new scope and create component
                local value_source = source(v)
                local present = source(false)

                local delay = nil :: number?
                local ok, destroy, object = pcall(branch, function()
                    local object, t = component(value_source, i, present)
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
                scopes[i] = {
                    destroy = destroy,
                    object = object,
                    value = v,
                    value_source = value_source,
                    count = count,
                    delay = delay or 0,
                    present = present,
                    timeout = nil,
                }
            else -- update scope
                scope.count = count

                if scope.value ~= v then
                    if scope.timeout then -- index is in input table again; cancel destruction
                        scope.timeout.cancel = true
                        scope.timeout = nil
                        set(scope.present, true)
                    end

                    scope.value = v
                    set(scope.value_source, v)
                end
            end
        end

        -- destroy scopes
        if visited < scope_count then for i, scope in scopes do
            if scope.count < count then -- if count is not latest then index is no longer in the input table
                set(scope.present, false)

                if scope.delay == 0 then
                    scopes[i] = nil
                    scope_count -= 1
                    children_need_update = true
                    local ok, err = pcall(scope.destroy)
                    if not ok then first_err = first_err or err :: any end
                else
                    scope.value = nil -- set to nil for the `scope.value ~= v` check
                    if scope.timeout == nil then
                        scope.timeout = timeout(scope.delay, function() -- todo: possible redundant updates
                            scopes[i] = nil -- before cleanups, they can bring the index back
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

return indexes
