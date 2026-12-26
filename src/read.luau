--!strict
--!optimize 2

local function read<T>(value: T | () -> T): T
    return if type(value) == "function" then (value :: () -> T)() else value :: T
end

return read
