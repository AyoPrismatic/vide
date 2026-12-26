--!strict
--!optimize 2

-- A/B bench, medians: BASE=<directory with another copy of src> vs src.
--   git archive 452060a src | tar -x -C <dir>     (upstream 0.4.1)
--   BASE=<dir>/src lune run test/benches/review_bench [case filter]
-- Instances are the mock from test/mock.luau, so create() cases show Vide's own cost plus
-- a mock that is much cheaper than the engine.

local process = require("@lune/process")
local H = require("../harness")
local mock = require("../mock")
table.clear(H.globals) -- no `game`: Vide then picks test/mock.luau

local function load(dir)
	local folder = H.instance("Folder", "vide")
	H.tree(dir, "src", folder)
	local test = H.instance("Folder", "test", folder)
	H.tree("test/mock.luau", "mock", test)
	local vide = H.require(folder.src.lib)
	vide.strict = false
	return vide
end
local base, now = load(process.env.BASE or "src"), load("src")

local N = 2000
type Vide = typeof(require("../../src/lib"))
local function rooted(setup: (Vide) -> any)
	return function(vide: Vide)
		local state: any
		vide.root(function()
			state = setup(vide)
		end)
		return state
	end
end
local function none() end

H.bench(base, now, {
	{
		"create sources x20000",
		none,
		function(vide)
			for i = 1, 20000 do
				vide.source(i)
			end
		end,
	},
	{
		"read source x100000",
		function(vide)
			return vide.source(1)
		end,
		function(_, source)
			for _ = 1, 100000 do
				source()
			end
		end,
	},
	{
		"create+destroy effects x2000",
		none,
		function(vide)
			local source = vide.source(1)
			vide.root(function()
				for _ = 1, N do
					vide.effect(source)
				end
			end)()
		end,
	},
	{
		"update 1 source -> 1 effect x20000",
		rooted(function(vide)
			local source = vide.source(0)
			vide.effect(function()
				source()
			end)
			return source
		end),
		function(_, source)
			for i = 1, 20000 do
				source(i)
			end
		end,
	},
	{
		"update 1 source -> 1000 effects x20",
		rooted(function(vide)
			local source = vide.source(0)
			for _ = 1, 1000 do
				vide.effect(function()
					source()
				end)
			end
			return source
		end),
		function(_, source)
			for i = 1, 20 do
				source(i)
			end
		end,
	},
	{
		"update derive chain of 100 x200",
		rooted(function(vide)
			local source = vide.source(0)
			local last = source
			for _ = 1, 100 do
				local previous = last
				last = vide.derive(function()
					return previous() + 1
				end)
			end
			return source
		end),
		function(_, source)
			for i = 1, 200 do
				source(i)
			end
		end,
	},
	{
		"effect reading 20 sources, update x2000",
		rooted(function(vide)
			local list: { () -> number } = {}
			for i = 1, 20 do
				list[i] = vide.source(0)
			end
			vide.effect(function()
				for _, source in list do
					source()
				end
			end)
			return list
		end),
		function(_, list)
			for i = 1, N do
				list[i % 20 + 1](i)
			end
		end,
	},
	{
		"destroy 2000 effects on one source",
		function(vide)
			local source = vide.source(1)
			return vide.root(function()
				for _ = 1, N do
					vide.effect(source)
				end
			end)
		end,
		function(_, destroy)
			destroy()
		end,
	},
	{
		"create frames with 5 properties x2000",
		none,
		function(vide)
			vide.root(function()
				for i = 1, N do
					vide.create("Frame")({ Name = "a", Size = i, Position = i, Color = i, Title = "x" })
				end
			end)()
		end,
	},
	{
		"create nested frames, bound property x500",
		none,
		function(vide: Vide)
			local source = vide.source("x")
			local create = vide.create :: mock.Create
			vide.root(function()
				for _ = 1, 500 do
					create("Frame")({
						Title = source,
						create("Frame")({ Title = source }),
						{ vide.create("Frame")({ Name = "b" }) },
					})
				end
			end)()
		end,
	},
	{
		"create frames after 300 action priorities x500",
		function(vide)
			vide.root(function()
				for i = 1, 300 do
					vide.create("Frame")({ vide.action(function() end, i) })
				end
			end)
		end,
		function(vide)
			vide.root(function()
				for _ = 1, 500 do
					vide.create("Frame")({ Name = "a" })
				end
			end)()
		end,
	},
	{
		"write sources nobody reads x20000",
		function(vide)
			return vide.source(0)
		end,
		function(_, source)
			for i = 1, 20000 do
				source(i)
			end
		end,
	},
	{
		"indexes: 200 keys, change 1 value x200",
		rooted(function(vide)
			local data = {}
			for i = 1, 200 do
				data[i] = i
			end
			local source = vide.source(data)
			vide.indexes(source, function(value)
				return value
			end)
			return { source = source, data = data }
		end),
		function(_, state: { data: {number}, source: ({number}) -> {number} })
			for i = 1, 200 do
				state.data[i] += 1000
				state.source(state.data)
			end
		end,
	},
	{
		"values: shift 200 values x50",
		rooted(function(vide)
			local data = {}
			for i = 1, 200 do
				data[i] = `v{i}`
			end
			local source = vide.source(data)
			vide.values(source, function(value)
				return value
			end)
			return { source = source, data = data }
		end),
		function(_, state)
			for _ = 1, 50 do
				table.insert(state.data, 1, (table.remove(state.data)))
				state.source(state.data)
			end
		end,
	},
	{
		"springs: 200 active, 120 steps",
		function(vide)
			return vide.root(function()
				for i = 1, 200 do
					local target = vide.source(0)
					local spring = vide.spring(target, 5, 1)
					vide.effect(function()
						spring()
					end)
					target(100 + i)
				end
			end)
		end,
		function(vide, destroy)
			for _ = 1, 120 do
				vide.step(1 / 120)
			end
			destroy() -- or the next run steps these springs too
		end,
	},
	{
		"springs: 200 active, nothing reads them, 60 steps at 60 fps",
		function(vide)
			return vide.root(function()
				for i = 1, 200 do
					local target = vide.source(0)
					vide.spring(target, 5, 1)
					target(100 + i)
				end
			end)
		end,
		function(vide, destroy)
			for _ = 1, 60 do
				vide.step(1 / 60)
			end
			destroy()
		end,
	},
	-- Keep last so the oversized buffers do not affect other benchmarks.
	{
		"apply cache: small x2000 after large",
		rooted(function(vide)
			local apply = vide.apply(vide.create("Frame")({}))
			local properties = {}
			for i = 1, 1024 do
				properties[2 * i - 1] = {}
				properties[2 * i] = vide.action(none, i)
			end
			apply(properties)
			return apply
		end),
		function(_, apply)
			for _ = 1, N do
				apply({ Name = "a" })
			end
		end,
	},
}, 11)
