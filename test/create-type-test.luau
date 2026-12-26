--!strict
--!optimize 2

local vide = require "../src/"

local count = vide.source(0)

-- Positive checks for the public type aliases and classes restored from upstream.
local scaleProps: vide.Properties<UIScale> = { Scale = function() return count() + 1 end }
local scale: index<vide.Instances, "UIScale"> = vide.create("UIScale")(scaleProps)
local style: StyleSheet = vide.create("StyleSheet")({ Name = "Theme" })
local query: StyleQuery = vide.create("StyleQuery")({ Parent = style })
assert(scale and query)

-- The four invalid properties below must still be rejected.

vide.create("TextButton") {
    BackgroundTransparency = 1,
    AnchorPoint = "bad value", -- should error
    InvalidProperty = true, -- should error

    Text = function()
        return "count: " .. count()
    end,

    Size = function() -- should error
        return "bad value"
    end,

    MouseEnter = function(x, y)

    end,

    Activated = "bad value", -- should error

    vide.create "TextLabel" {},
    
    function() end,
}
