--!strict
--!optimize 2

local graph = require "./graph"
type Node<T> = graph.Node<T>
local create_node = graph.create_node
local assert_stable_scope = graph.assert_stable_scope
local get_scope = graph.get_scope
local evaluate_node = graph.evaluate_node
local push_cleanup = graph.push_cleanup

local function update_property_effect(p: {
    instance: Instance,
    property: string,
    source: () -> unknown  
})
    (p.instance :: any)[p.property] = p.source()
    return p
end

local function update_parent_effect(p: {
    instance: Instance,
    source: () -> Instance
})
    p.instance.Parent = p.source()
    return p
end

-- which children effect parented an instance last, an instance can move to another effect's
-- list while both belong to the same parent
local claims = setmetatable({} :: { [Instance]: unknown }, { __mode = "kv" })

export type Child = Instance | { Child } | () -> Child

type ChildrenState = {
    instance: Instance,
    cur_children_set: { [Instance]: true },
    new_children_set: { [Instance]: true },
    updating: boolean, -- still true if the last update errored
    source: () -> Child
}

local function release_children(p: ChildrenState)
    for _, set in { p.cur_children_set, p.new_children_set } do -- an errored update leaves some in the new set
        for child in set do
            if child.Parent == p.instance and claims[child] == p then child.Parent = nil end
        end
    end
end

-- todo: investigate if "count" method used in indexes() and values() can improve performance here
local function update_children_effect(p: ChildrenState)
    local cur_children_set: { [Instance]: true } = p.cur_children_set -- cache of all children parented before update
    local new_children_set: { [Instance]: true } = p.new_children_set -- cache of all children parented after update

    if p.updating then -- the last update errored, its children are still parented
        for child in new_children_set do cur_children_set[child] = true end
        table.clear(new_children_set)
    end
    p.updating = true

    local new_children = p.source() -- all (and only) children that should be parented after this update
    
    local function process_child(value: Child)
        if type(value) == "userdata" then
            local child = value :: Instance
            if new_children_set[child] then return end -- stops redundant reparenting

            if not cur_children_set[child] then
                child.Parent = p.instance -- if child wasn't already parented then parent it
                claims[child] = p
            else
                cur_children_set[child] = nil -- remove child from cache if it was already in cache
            end

            new_children_set[child] = true -- record child set from this update
        elseif type(value) == "table" then
            for _, child in value do
                process_child(child)
            end
        elseif type(value) == "function" then
            local state: ChildrenState = {
                instance = p.instance,
                cur_children_set = {},
                new_children_set = {},
                updating = false,
                source = value :: () -> Child
            }
            local node = create_node(assert(get_scope()), update_children_effect, state)

            push_cleanup(assert(get_scope()), function() release_children(state) end)

            evaluate_node(node)
        end
    end

    process_child(new_children)

    for child in cur_children_set do
        -- unparent all children that weren't in the new children set
        if child.Parent == p.instance and claims[child] == p then child.Parent = nil end
    end

    table.clear(cur_children_set) -- clear cache, preserve capacity
    p.cur_children_set, p.new_children_set = new_children_set, cur_children_set
    p.updating = false

    return p
end

return {
    property = function(instance, property, source)
        local node = create_node(assert_stable_scope(), update_property_effect, {
            instance = instance,
            property = property,
            source = source
        })

        evaluate_node(node)

        return node
    end,

    parent = function(instance, parent)
        local node = create_node(assert_stable_scope(), update_parent_effect, {
            instance = instance,
            source = parent
        })

        evaluate_node(node)
        
        return node
    end,

    children = function(instance, children)
        local state: ChildrenState = {
            instance = instance,
            cur_children_set = {},
            new_children_set = {},
            updating = false,
            source = children
        }
        local node = create_node(assert_stable_scope(), update_children_effect, state)

        push_cleanup(assert_stable_scope(), function() release_children(state) end)

        evaluate_node(node)

        return node
    end
}
