--!strict
--!optimize 2

-- R-Engine loopback harness for place.project.json. Run this on both sides.
local function check()
    local vide = require(game:GetService("ReplicatedStorage").vide)
    local value = vide.source(0)
    local destroy, label, spring = vide.root(function()
        local label = vide.create("TextLabel")({
            Text = function() return tostring(value()) end
        })
        local spring = vide.spring(value, 0.5, 1)
        return label, spring
    end)
    assert(label.Text == "0" and spring() == 0)
    value(42)
    assert(label.Text == "42")
    vide.step(1 / 60)
    assert(spring() > 0 and spring() < 42)
    -- A spring must advance without subscribers and notify a later subscriber.
    local observed = 0
    local stop = vide.root(function()
        vide.effect(function()
            observed = spring()
        end)
    end)
    assert(observed == spring())
    for _ = 1, 120 do vide.step(1 / 60) end
    assert(spring() == 42 and observed == 42)
    stop()
    destroy()
    value(5)
    assert(label.Text == "42")
    label:Destroy()
    print("Vide probe passed")
end

return { Server = check, Client = check }
