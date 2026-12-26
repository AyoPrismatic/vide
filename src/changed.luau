--!strict
--!optimize 2

local action = require "./action"()
local cleanup = require "./cleanup"

local function changed<T>(property: string, callback: (T) -> ...unknown)
    return action(function(instance)
        local con: RBXScriptConnection

        cleanup(function() -- errors outside of a scope, so do it before connecting
            con:Disconnect()
        end)

        con = instance:GetPropertyChangedSignal(property):Connect(function()
            callback((instance :: any)[property])
        end)

        callback((instance :: any)[property])
    end)
end

return changed
