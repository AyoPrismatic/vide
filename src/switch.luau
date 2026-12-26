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
type Component<T> = (Source<boolean>) -> (T, ...number)

local function switch_map<K, Obj>(
    input: Source<K>,
    map: Map<K, Component<Obj>>
): Source<nil | Obj | Array<Obj>>
    local scopes = {} :: Map<K, {
        destroy: () -> (),
        object: Obj,
        delay: number,
        present: source.Source<boolean>,
        timeout: { cancel: boolean }?
    }>

    local output = source(nil :: nil | Obj | Array<Obj>)
    local function update_output()
        local objects = {}

        for _, scope in scopes do
            table.insert(objects, scope.object)
        end

        output(
            if objects[2] then objects
            elseif objects[1] then objects[1]
            else nil
        )
    end

    effect(function()
        local key: K? = input()

        local first_err: string? -- thrown after all scopes are handled
        local function try(fn: (...any) -> ...unknown, ...: any)
            local ok, err = pcall(fn, ...)
            if not ok then first_err = first_err or err :: any end
        end

        -- destroy (or queue destroy) all scopes not associated with the input key
        for k, scope in scopes do
            if rawequal(k, key) then continue end

            try(scope.present, false)

            if scope.delay == 0 then
                scopes[k] = nil
                try(scope.destroy)
            else
                if scope.timeout == nil then
                    scope.timeout = timeout(scope.delay, function()
                        scopes[k] = nil -- before cleanups, they can bring the key back
                        local ok, err = pcall(scope.destroy)
                        update_output()
                        if not ok then error(err, 0) end
                    end)
                end
            end
        end

        -- create new scope or abort destruction of existing scope if key exists
        if key ~= nil then
            local scope = scopes[key]

            if scope then
                try(scope.present, true)

                if scope.timeout then
                    scope.timeout.cancel = true
                    scope.timeout = nil
                end
            else
                local component = map[key]

                if component ~= nil then
                    if type(component) ~= "function" then
                        error("map must map a value to a function", 0)
                    end

                    local present = source(false)

                    local delay = nil :: number?
                    local ok, destroy, object = pcall(branch, function()
                        local object, t = component(present)
                        delay = t
                        return object
                    end)

                    if ok then
                        try(present, true)

                        scopes[key] = {
                            destroy = destroy,
                            object = object,
                            delay = delay or 0,
                            present = present,
                            timeout = nil
                        }
                    else -- destroy is the error
                        first_err = first_err or destroy :: any
                    end
                end
            end
        end

        update_output()

        if first_err then error(first_err, 0) end
    end)

    cleanup(function()
        for _, scope in scopes do
            if scope.timeout then scope.timeout.cancel = true end
        end
    end)

    return output
end

local function switch<K, Obj>(input: Source<K>): (map: Map<K, Component<Obj>>) -> Source<nil | Obj | Array<Obj>>
    return function(map)
        return switch_map(input, map)
    end
end

return switch
