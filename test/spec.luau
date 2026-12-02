--!nocheck
-- Extra Vide spec. Run from the repo root: `lune run test/spec` (optional arg: id filter).
-- First runs the upstream suite (test/tests.luau) with the real luau binary (LUAU=<path> or
-- `luau` on PATH) and records every case, then covers invariants the upstream suite leaves
-- out: graph fuzz against a plain recomputation, error isolation, dynamic scopes and leaks.
-- Results by id go to test/tests.json.

local H = require("./harness")
local test, known, eq, deepEq, throws = H.test, H.known, H.eq, H.deepEq, H.throws
local vide = require("../src/lib")
local graph = require("../src/graph")
local mock = require("./mock")
local root, source, derive, effect = vide.root, vide.source, vide.derive, vide.effect
local create, cleanup, batch = vide.create, vide.cleanup, vide.batch

if not H.filtered then
	H.testkit("test/tests.luau")
end

vide.strict = false

local function sorted(list)
	local out = table.clone(list)
	table.sort(out)
	return out
end
local function quiet()
	eq(graph.scopes.n, 0, "scope stack")
	eq(graph.q.n, 0, "update queue")
end

-- Graph -----------------------------------------------------------------------

-- Random layered graphs of sources, derived sources and effects. After every write each
-- derived value must equal a plain recomputation, and each effect must have seen it.
for seed = 1, 20 do
	test(`graph/fuzz-{seed}`, function()
		local x = seed * 7919
		local function rand(n)
			x = (x * 1103515245 + 12345) % 2147483648
			return (x // 65536) % n + 1
		end
		for _, strict in { false, true } do
			vide.strict = strict
			local destroy = root(function()
				local nodes, compute, seen = {}, {}, {}
				for i = 1, 5 do
					local value = rand(100)
					local set = source(value)
					nodes[i] = set
					compute[i] = function()
						return value
					end
					nodes[-i] = function(new)
						value = new
						set(new)
					end
				end
				for i = 6, 25 do
					local a, b, c = rand(i - 1), rand(i - 1), rand(i - 1)
					local kind = rand(3)
					local function run(get)
						return if kind == 1
							then get(a) + get(b)
							elseif kind == 2 then (if get(a) % 2 == 0 then get(b) else get(c)) -- dynamic dependency
							else get(a) % 3
					end
					nodes[i] = derive(function()
						return run(function(j)
							return nodes[j]()
						end)
					end)
					compute[i] = function()
						return run(function(j)
							return compute[j]()
						end)
					end
					effect(function()
						seen[i] = nodes[i]()
					end)
				end
				for _ = 1, 60 do
					if rand(3) == 1 then
						batch(function()
							for _ = 1, 3 do
								nodes[-rand(5)](rand(100))
							end
						end)
					else
						nodes[-rand(5)](rand(100))
					end
					for i = 6, 25 do
						eq(nodes[i](), compute[i](), `node {i}`)
						eq(seen[i], compute[i](), `effect {i}`)
					end
				end
				return nodes
			end)
			destroy()
			quiet()
		end
		vide.strict = false
	end)
end

test("graph/destroy-leaves-no-subscriptions", function()
	local src = source(1)
	local runs = 0
	local destroy = root(function()
		for _ = 1, 10 do
			effect(function()
				src()
				runs += 1
				vide.untrack(function() -- reactive scopes can only nest inside a stable one
					effect(function()
						src()
						runs += 1
					end)
				end)
			end)
		end
	end)
	eq(runs, 20)
	src(2)
	eq(runs >= 40, true) -- an inner effect may run once more before its outer one replaces it
	destroy()
	runs = 0
	src(3)
	eq(runs, 0)
	throws(destroy, "root already destroyed")
	quiet()
end)

test("graph/effect-reruns-once-per-batch", function()
	root(function(destroy)
		local a, b, runs = source(1), source(2), 0
		effect(function()
			local _ = a() + b()
			runs += 1
		end)
		batch(function()
			a(5)
			b(6)
			a(7)
		end)
		eq(runs, 2)
		destroy()
	end)
end)

test("graph/same-primitive-does-not-update", function()
	root(function()
		local a, runs = source(1), 0
		effect(function()
			a()
			runs += 1
		end)
		a(1)
		eq(runs, 1)
		local t = {}
		a(t)
		a(t) -- a mutable table counts as changed
		eq(runs, 3)
		local frozen = table.freeze({})
		a(frozen)
		a(frozen)
		eq(runs, 4)
	end)
end)

test("graph/writes-inside-effects", function()
	root(function()
		local a, b = source(1), source(0)
		effect(function()
			b(a() * 2)
		end)
		local seen
		effect(function()
			seen = b()
		end)
		for i = 1, 10 do
			a(i)
			eq(seen, i * 2)
		end
	end)
	quiet()
end)

-- Errors ------------------------------------------------------------------------

test("error/root-and-effect-errors-keep-the-stack-clean", function()
	throws(function()
		root(function()
			error("boom")
		end)
	end, "boom")
	throws(function()
		root(function()
			effect(function()
				error("bang")
			end)
		end)
	end, "bang")
	quiet()
end)

known("bug/one-failing-effect-does-not-stop-the-others", "upstream bug: the queue is dropped, and the dropped effects never run again", function()
	local a, runs, fail = source(1), {}, true
	root(function()
		for i = 1, 4 do
			runs[i] = 0
			effect(function()
				local value = a()
				if i == 1 and value == 2 and fail then
					error("boom")
				end
				runs[i] += 1
			end)
		end
	end)
	throws(function()
		a(2)
	end, "boom")
	quiet()
	fail = false
	a(3)
	eq(runs[2], 3)
	eq(runs[3], 3)
	eq(runs[4], 3)
end)

known("bug/cleanup-error-still-destroys-everything", "upstream bug: the error leaves later cleanups and nodes alive", function()
	local a, log, runs = source(1), {}, 0
	local destroy = root(function()
		cleanup(function()
			table.insert(log, 1)
		end)
		cleanup(function()
			error("boom")
		end)
		cleanup(function()
			table.insert(log, 3)
		end)
		effect(function()
			a()
			runs += 1
		end)
	end)
	throws(destroy, "boom")
	deepEq(log, { 1, 3 })
	a(2)
	eq(runs, 1)
	quiet()
end)

test("error/batch-restores-state", function()
	root(function()
		local a, seen = source(1), nil
		effect(function()
			seen = a()
		end)
		throws(function()
			batch(function()
				a(2)
				error("boom")
			end)
		end, "boom")
		eq(seen, 2)
		a(3)
		eq(seen, 3)
	end)
	quiet()
end)

-- Dynamic scopes ------------------------------------------------------------------

for _, name in { "indexes", "values" } do
	for seed = 1, 5 do
		test(`{name}/fuzz-{seed}`, function()
			local x = seed * 104729
			local function rand(n)
				x = (x * 1103515245 + 12345) % 2147483648
				return (x // 65536) % n + 1
			end
			local alive = 0
			local input = source({})
			local output
			local destroy = root(function()
				output = vide[name](input, function(a, b)
					alive += 1
					cleanup(function()
						alive -= 1
					end)
					return function()
						return if name == "indexes" then `{b}={a()}` else `{b()}={a}`
					end
				end)
			end)
			for _ = 1, 80 do
				local data, want, n = {}, {}, 0
				for k = 1, 8 do
					if rand(2) == 1 then
						data[k] = if name == "indexes" then rand(5) else k * 100 + rand(2)
						table.insert(want, `{k}={data[k]}`)
						n += 1
					end
				end
				input(data)
				local got = {}
				for _, object in output() do
					table.insert(got, object())
				end
				deepEq(sorted(got), sorted(want))
				eq(alive, n)
			end
			destroy()
			eq(alive, 0)
			quiet()
		end)
	end
end

test("switch/destroys-the-old-branch-first", function()
	local log = {}
	local key = source("a")
	root(function()
		local function branch(name)
			return function()
				table.insert(log, "+" .. name)
				cleanup(function()
					table.insert(log, "-" .. name)
				end)
				return name
			end
		end
		local output = vide.switch(key)({ a = branch("a"), b = branch("b") })
		eq(output(), "a")
		key("b")
		eq(output(), "b")
		key("none")
		eq(output(), nil)
		key("a")
	end)
	deepEq(log, { "+a", "-a", "+b", "-b", "+a" })
end)

known("bug/delayed-cleanup-error-updates-the-output", "upstream bug: the destroyed component stays in the output", function()
	for _, name in { "indexes", "values", "show" } do
		local input = source(if name == "show" then true else { 1 })
		local output
		root(function()
			output = vide[name](input, function()
				cleanup(function()
					error("boom")
				end)
				return "component", 1
			end)
		end)
		input(if name == "show" then false else {})
		throws(function()
			vide.step(2)
		end, "boom")
		local out = output()
		eq(if type(out) == "table" then #out else out, if name == "show" then nil else 0, name)
	end
end)

test("delay/pending-timeouts-after-destroy", function()
	local cleaned = 0
	local input = source(true)
	local destroy = root(function()
		vide.show(input, function()
			cleanup(function()
				cleaned += 1
			end)
			return "x", 5
		end)
	end)
	input(false)
	destroy()
	eq(cleaned, 1)
	vide.step(10)
	eq(cleaned, 1)
end)

-- create() ------------------------------------------------------------------------

known("bug/actions-run-in-priority-order", "upstream bug: sparse priorities run in hash order", function()
	root(function()
		for _ = 1, 20 do
			local log = {}
			local function action(priority)
				return vide.action(function()
					table.insert(log, priority)
				end, priority)
			end
			create("Frame")({ action(1000), action(5), action(1), action(50), action(-3), action(0.5), action(7) })
			deepEq(log, { -3, 0.5, 1, 5, 7, 50, 1000 })
		end
	end)
end)

known("bug/children-moved-elsewhere-keep-their-parent", "upstream bug: the old parent's effect unparents them", function()
	root(function()
		local child = create("Frame")({})
		local list = source({ child })
		create("Frame")({ list })
		local other = create("Folder")({})
		child.Parent = other
		list({})
		eq(child.Parent, other)
	end)
end)

test("create/nested-create-inside-properties", function()
	root(function()
		local frame = create("Frame")({
			Name = "outer",
			create("Frame")({
				Name = "inner",
				{ create("Frame")({ Name = "deep" }), Size = 5 },
			}),
			{ Title = "x", { Other = "y" } },
		})
		local inner = frame:FindFirstChild("inner")
		eq(inner.Size, 5)
		local deep = inner:FindFirstChild("deep")
		eq(deep ~= nil and deep.Name, "deep")
		eq(frame.Title, "x")
		eq(frame.Other, "y")
	end)
end)

test("create/error-in-properties-does-not-leak-into-the-next", function()
	root(function()
		local ran = false
		pcall(function()
			create("Frame")({
				vide.action(function()
					ran = true
				end),
				Name = 5, -- errors in the mock
			})
		end)
		local frame = create("Frame")({ Name = "ok" })
		eq(frame.Name, "ok")
		eq(ran, false)
	end)
end)

test("create/reactive-property-and-children", function()
	root(function(destroy)
		local title, kids = source("a"), source({})
		local frame = create("Frame")({ Title = title, kids })
		eq(frame.Title, "a")
		title("b")
		eq(frame.Title, "b")
		local a, b = create("Frame")({ Name = "a" }), create("Frame")({ Name = "b" })
		kids({ a, { b } })
		eq(#frame:GetChildren(), 2)
		kids({ b })
		eq(#frame:GetChildren(), 1)
		destroy()
		eq(#frame:GetChildren(), 0)
	end)
end)

-- spring() ------------------------------------------------------------------------

test("spring/reaches-the-target-and-stops", function()
	for _, case in { { 0, 100 }, { 100, 101 }, { -5, 1e6 } } do
		root(function()
			local target = source(case[1])
			local spring = vide.spring(target, 0.2, 1)
			eq(spring(), case[1])
			target(case[2])
			for _ = 1, 400 do
				vide.step(1 / 60)
			end
			eq(spring(), case[2])
		end)
	end
end)

known("bug/spring-to-zero-finishes", "upstream bug: the tolerance is relative to the target, so zero is never reached", function()
	root(function()
		local target = source(100)
		local spring = vide.spring(target, 0.2, 1)
		target(0)
		for _ = 1, 120 do
			vide.step(1 / 60)
		end
		eq(spring(), 0)
	end)
end)

test("context/nesting", function()
	local theme = vide.context("default")
	root(function()
		eq(theme(), "default")
		theme("light", function()
			eq(theme(), "light")
			theme(nil, function()
				eq(theme(), nil)
			end)
			eq(theme(), "light")
			effect(function()
				eq(theme(), "light")
			end)
		end)
	end)
end)

test("module/invalid-members", function()
	throws(function()
		return vide.nope
	end, "nope is not a valid member of vide")
	throws(function()
		vide.nope = 1
	end, "nope is not a valid member of vide")
end)

eq(mock.typeof(mock.Instance.new("Frame")), "Instance")
H.finish("test/tests.json")
