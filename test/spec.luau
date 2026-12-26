--!strict
--!optimize 2

-- Extra Vide spec. Run from the repo root: `lune run test/spec` (optional arg: id filter).
-- First runs the upstream suite (test/tests.luau) with the real luau binary (LUAU=<path> or
-- `luau` on PATH) and records every case, then covers invariants the upstream suite leaves
-- out: graph fuzz against a plain recomputation, error isolation, dynamic scopes and leaks.
-- Results by id go to test/tests.json.

local H = require("./harness")
local test, eq, deepEq, throws = H.test, H.eq, H.deepEq, H.throws
local vide = require("../src/lib")
local graph = require("../src/graph")
local mock = require("./mock")
local root, source, derive, effect = vide.root, vide.source, vide.derive, vide.effect
local create, cleanup, batch = vide.create, vide.cleanup, vide.batch
local mockCreate = vide.create :: mock.Create

-- These parameterized tests exercise multiple component signatures with the same body.
type Rows = (input: () -> any, component: (...any) -> ...any) -> () -> any
local rows: { [string]: Rows } = { indexes = vide.indexes, values = vide.values, show = vide.show }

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
		local function rand(n: number): number
			x = (x * 1103515245 + 12345) % 2147483648
			return (x // 65536) % n + 1
		end
		for _, strict in { false, true } do
			vide.strict = strict
			local destroy = root(function()
				local nodes: { () -> number } = {}
				local setters: { (number) -> () } = {}
				local compute: { () -> number } = {}
				local seen: { number } = {}
				for i = 1, 5 do
					local value = rand(100)
					local set = source(value)
					nodes[i] = set
					compute[i] = function()
						return value
					end
					setters[i] = function(new)
						value = new
						set(new)
					end
				end
				for i = 6, 25 do
					local a, b, c = rand(i - 1), rand(i - 1), rand(i - 1)
					local kind = rand(3)
					local function run(get: (number) -> number): number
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
								setters[rand(5)](rand(100))
							end
						end)
					else
						setters[rand(5)](rand(100))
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
		local a, runs = source(1 :: number | {}), 0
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
			effect(function(): ()
				error("bang")
			end)
		end)
	end, "bang")
	quiet()
end)

test("bug/one-failing-effect-does-not-stop-the-others", function()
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

test("bug/cleanup-error-still-destroys-everything", function()
	local a, log, runs = source(1), {}, 0
	local destroy = root(function()
		cleanup(function()
			table.insert(log, 1)
		end)
		cleanup(function(): ()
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
			local function rand(n: number): number
				x = (x * 1103515245 + 12345) % 2147483648
				return (x // 65536) % n + 1
			end
			local alive = 0
			local input = source({})
			local output: () -> { () -> string }
			local destroy = root(function()
				output = rows[name](input, function(a, b)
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
		local function branch(name: string)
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

test("bug/delayed-cleanup-error-updates-the-output", function()
	for _, name in { "indexes", "values", "show" } do
		local input = source(if name == "show" then true else { 1 })
		local output: () -> unknown
		root(function()
			output = rows[name](input, function()
				cleanup(function(): ()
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

test("bug/actions-run-in-priority-order", function()
	root(function()
		for _ = 1, 20 do
			local log = {}
			local function action(priority: number)
				return vide.action(function()
					table.insert(log, priority)
				end, priority)
			end
			create("Frame")({ action(1000), action(5), action(1), action(50), action(-3), action(0.5), action(7) })
			deepEq(log, { -3, 0.5, 1, 5, 7, 50, 1000 })
		end
	end)
end)

test("bug/children-moved-elsewhere-keep-their-parent", function()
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
		local frame = mockCreate("Frame")({
			Name = "outer",
			create("Frame")({
				Name = "inner",
				{ create("Frame")({ Name = "deep" }), Size = 5 },
			}),
			{ Title = "x", { Other = "y" } },
		})
		local inner = assert(frame:FindFirstChild("inner"))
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
			mockCreate("Frame")({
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
		local frame = mockCreate("Frame")({ Title = title, kids })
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

test("bug/spring-to-zero-finishes", function()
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
	local theme = vide.context("default" :: string?)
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
		return (vide :: { [string]: unknown }).nope
	end, "nope is not a valid member of vide")
	throws(function()
		(vide :: { [string]: unknown }).nope = 1
	end, "nope is not a valid member of vide")
end)

-- Found in review, not fixed upstream -----------------------------------------------

test("bug/cleanup-error-in-switch-forgets-the-branch", function()
	local key, made, fail = source("a"), 0, true
	local output: () -> unknown
	root(function()
		output = vide.switch(key)({
			a = function()
				made += 1
				cleanup(function()
					if fail then
						error("boom")
					end
				end)
				return `a{made}`
			end,
			b = function()
				return "b"
			end,
		})
	end)
	throws(function()
		key("b")
	end, "boom")
	eq(output(), "b")
	fail = false
	key("a")
	eq(output(), "a2")
	quiet()
end)

for _, name in { "indexes", "values" } do
	test(`bug/cleanup-error-in-{name}-destroys-every-row`, function()
		local input, alive, fail = source({ 1, 2, 3 }), 0, true
		local output: () -> { {} }
		root(function()
			output = rows[name](input, function()
				alive += 1
				cleanup(function()
					alive -= 1
					if fail then
						error("boom")
					end
				end)
				return {}
			end)
		end)
		throws(function()
			input({})
		end, "boom")
		eq(alive, 0)
		eq(#output(), 0)
		fail = false
		input({ 1, 2 })
		eq(alive, 2)
		eq(#output(), 2)
		quiet()
	end)

	test(`bug/failing-row-in-{name}-keeps-the-others`, function()
		local input = source({})
		local output: () -> { {} }
		root(function()
			output = rows[name](input, function(a, b)
				if (if name == "indexes" then b else a) == 2 then
					error("boom")
				end
				return {}
			end)
		end)
		throws(function()
			input({ 1, 2 })
		end, "boom")
		input({ 1 })
		eq(#output(), 1)
		quiet()
	end)

	test(`bug/failing-row-effect-in-{name}-updates-the-others`, function()
		local input = source({ "a", "b", "c" })
		local seen: { [string | number]: string | number } = {}
		root(function()
			rows[name](input, function(a, b)
				local row = if name == "indexes" then b else a
				local dynamic = if name == "indexes" then a else b
				effect(function()
					local value = dynamic()
					if seen.fail and row == seen.fail then
						error("boom")
					end
					seen[row] = value
				end)
				return {}
			end)
		end)
		if name == "indexes" then
			seen.fail = 1
			throws(function()
				input({ "x", "y", "z" })
			end, "boom")
			eq(seen[2], "y")
			eq(seen[3], "z")
		else
			seen.fail = "c"
			throws(function()
				input({ "c", "a", "b" })
			end, "boom")
			eq(seen.a, 2)
			eq(seen.b, 3)
		end
		quiet()
	end)
end

test("bug/one-failing-spring-effect-keeps-the-rest-running", function()
	local seen, cleaned = {}, 0
	local output: () -> unknown
	local destroy = root(function()
		for i = 1, 6 do
			local target = source(0)
			local spring = vide.spring(target, 1, 1)
			effect(function()
				local value = spring()
				if i % 2 == 0 and value > 0 then
					error("boom")
				end
				seen[i] = value
			end)
			target(100)
		end
		local shown = source(true)
		output = vide.show(shown, function()
			cleanup(function()
				cleaned += 1
			end)
			return "x", 0.1
		end)
		shown(false)
	end)
	for _ = 1, 30 do
		pcall(vide.step, 1 / 60)
	end
	for i = 1, 5, 2 do
		eq(seen[i] > 5, true, `spring {i} ({seen[i]})`)
	end
	eq(output(), nil)
	eq(cleaned, 1)
	destroy()
end)

test("bug/one-failing-timeout-keeps-the-rest-on-time", function()
	local cleaned = 0
	root(function()
		for i = 1, 5 do
			local shown = source(true)
			vide.show(shown, function()
				cleanup(function(): ()
					cleaned += 1
					error("boom")
				end)
				return i, 1
			end)
			shown(false)
		end
	end)
	throws(function()
		vide.step(2)
	end, "boom")
	eq(cleaned, 5)
end)

test("bug/cleanup-that-writes-a-source-does-not-rerun-the-dying-effect", function()
	local a, log, n = source(1), {}, 0
	local destroy = root(function()
		effect(function()
			a()
			n += 1
			local me = n
			table.insert(log, "+" .. me)
			cleanup(function()
				table.insert(log, "-" .. me)
				if me == 1 then
					a(2)
				end
			end)
		end)
	end)
	destroy()
	deepEq(log, { "+1", "-1" })
	quiet()
end)

test("bug/failed-children-update-does-not-leak-into-the-next", function()
	root(function()
		local a, b = create("Frame")({}), create("Frame")({})
		local kids = source({})
		local frame = create("Frame")({ kids })
		pcall(kids :: ({any}) -> {any}, {
			a,
			b,
			function()
				error("boom")
			end,
		})
		kids({})
		eq(#frame:GetChildren(), 0)
	end)
end)

test("bug/moving-a-child-between-two-lists-of-one-parent", function()
	root(function()
		local child = create("Frame")({})
		local first, second = source({ child }), source({})
		local frame = create("Frame")({ first, second })
		batch(function()
			first({})
			second({ child })
		end)
		eq(#frame:GetChildren(), 1)
		batch(function()
			first({ child })
			second({})
		end)
		eq(#frame:GetChildren(), 1)
	end)
end)

test("bug/untracked-write-to-a-read-source", function()
	root(function()
		local n, runs = source(0), 0
		effect(function()
			runs += 1
			if n() < 3 then
				vide.untrack(function()
					n(n() + 1)
				end)
			end
		end)
		eq(n(), 3)
		eq(runs >= 4, true)
	end)
	quiet()
end)

test("bug/root-returns-everything", function()
	local packed = table.pack(root(function()
		return nil, nil, 5, nil
	end))
	eq(packed.n, 5)
	eq(packed[4], 5)
end)

test("bug/root-reports-the-original-error", function()
	throws(function()
		root(function(destroy)
			destroy()
			error("original")
		end)
	end, "original")
	throws(function()
		root(function()
			cleanup(function(): ()
				error("from cleanup")
			end)
			error("original")
		end)
	end, "original")
	quiet()
end)

test("bug/batch-reports-the-setter-error", function()
	root(function()
		local a = source(1)
		effect(function()
			if a() == 2 then
				error("from effect")
			end
		end)
		throws(function()
			batch(function()
				a(2)
				error("original")
			end)
		end, "original")
	end)
	quiet()
end)

test("bug/failed-context-component-is-destroyed", function()
	local theme, cleaned = vide.context(1), 0
	root(function()
		pcall(theme :: (number, () -> ()) -> (), 2, function(): ()
			cleanup(function()
				cleaned += 1
			end)
			error("boom")
		end)
		eq(cleaned, 1)
	end)
	quiet()
end)

test("bug/nested-step-inside-a-timeout", function()
	local cleaned = 0
	root(function()
		for i = 1, 3 do
			local shown = source(true)
			vide.show(shown, function()
				cleanup(function()
					cleaned += 1
					vide.step(1)
				end)
				return i, 1
			end)
			shown(false)
		end
	end)
	vide.step(2)
	eq(cleaned, 3)
end)

-- Two equal values in non-strict mode share one row; the row of a value that is gone must go.
test("values/duplicates-do-not-hide-a-removed-row", function()
	local input, alive = source({ "a", "b" }), 0
	local output: () -> { {} }
	root(function()
		output = vide.values(input, function()
			alive += 1
			cleanup(function()
				alive -= 1
			end)
			return {}
		end)
	end)
	input({ "a", "a" })
	eq(alive, 1)
	eq(#output(), 1)
end)

-- Second review round ---------------------------------------------------------------

test("bug/nested-untracked-writes", function()
	root(function()
		local n, runs = source(0), 0
		effect(function()
			runs += 1
			if n() < 3 then
				vide.untrack(function()
					n(n() + 1)
					n(n() + 1)
				end)
			end
		end)
		eq(n() >= 3, true)
		n(0)
		eq(n() >= 3, true)
	end)
	quiet()
end)

test("bug/cleanup-that-destroys-the-root-during-a-rerun", function()
	local a, runs, cleaned = source(1), 0, 0
	local destroy: () -> ()
	destroy = root(function()
		effect(function()
			a()
			runs += 1
			cleanup(function()
				cleaned += 1
				destroy()
			end)
		end)
	end)
	pcall(a :: (number) -> number, 2)
	a(3)
	eq(runs, 1)
	eq(cleaned, 1)
	quiet()
end)

test("bug/failed-children-are-released-on-destroy", function()
	for _, case in { "first", "later", "nested" } do
		local frame = mock.Instance.new("Frame")
		local a, b = mock.Instance.new("Frame"), mock.Instance.new("Frame")
		local function bad()
			error("boom")
		end
		local destroy = root(function()
			local kids = source(if case == "first" then { a, b, bad } else {})
			pcall(vide.apply(frame), { kids })
			if case == "later" then
				pcall(kids :: ({any}) -> {any}, { a, b, bad })
			elseif case == "nested" then
				pcall(kids :: ({any}) -> {any}, {
					function()
						return { a, b, bad }
					end,
				})
			end
		end)
		destroy()
		eq(#frame:GetChildren(), 0, case)
	end
end)

test("bug/refreshing-a-list-does-not-take-a-moved-child-back", function()
	local a, b, child = mock.Instance.new("Frame"), mock.Instance.new("Frame"), mock.Instance.new("Frame")
	local destroy = root(function()
		local first, second = source({ child }), source({})
		vide.apply(a)({ first })
		vide.apply(b)({ second })
		second({ child })
		eq(child.Parent, b)
		first({ child })
		second({})
		eq(child.Parent, nil)
	end)
	destroy()
	eq(child.Parent, nil)
end)

for _, name in { "indexes", "values", "switch" } do
	test(`bug/delayed-cleanup-that-brings-its-row-back-{name}`, function()
		local input = source(if name == "switch" then "a" else { "a" })
		local output: () -> unknown
		local made = 0
		root(function()
			local function component()
				made += 1
				local me = made
				cleanup(function()
					if me == 1 then
						input(if name == "switch" then "a" else { "a" })
					end
				end)
				return `row{me}`, 1
			end
			output = if name == "switch"
				then vide.switch(input)({ a = component })
				else rows[name](input, component)
		end)
		input(if name == "switch" then "gone" else {})
		vide.step(2)
		local out = output()
		eq(if type(out) == "table" then (out :: {string})[1] else out, "row2")
		quiet()
	end)

	test(`bug/delayed-rows-stop-with-their-root-{name}`, function()
		local input = source(if name == "switch" then "a" else { "a" })
		local output: () -> unknown
		local updates = 0
		local destroy = root(function()
			local function component()
				return "row", 1
			end
			output = if name == "switch"
				then vide.switch(input)({ a = component })
				else rows[name](input, component)
		end)
		input(if name == "switch" then "gone" else {})
		local destroyObserver = root(function()
			effect(function()
				output()
				updates += 1
			end)
		end)
		destroy()
		vide.step(2)
		eq(updates, 1)
		destroyObserver()
	end)
end

test("bug/failing-switch-branch-clears-the-output", function()
	local key = source("a")
	local output: () -> unknown
	root(function()
		output = vide.switch(key)({
			a = function()
				return "a"
			end,
			b = function()
				error("boom")
			end,
		})
	end)
	throws(function()
		key("b")
	end, "boom")
	eq(output(), nil)
end)

for _, name in { "indexes", "values" } do
	test(`bug/failing-component-in-{name}-still-updates-the-rest`, function()
		local input, alive = source({ 9 }), {}
		local output: () -> { number }
		root(function()
			output = rows[name](input, function(a, b)
				local value = if name == "indexes" then a() else a
				if value == 2 then
					error("boom")
				end
				alive[value] = true
				cleanup(function()
					alive[value] = nil
				end)
				return value
			end)
		end)
		throws(function()
			input({ [11] = 1, [12] = 2, [13] = 3 })
		end, "boom")
		deepEq(alive, { true, nil, true })
		deepEq(sorted(output()), { 1, 3 })
	end)
end

test("bug/strict-destroy-inside-root-can-be-retried", function()
	vide.strict = true
	local cleaned, destroy = 0, nil
	destroy = root(function(d)
		cleanup(function()
			cleaned += 1
		end)
		throws(d, "attempt to destroy an active scope")
	end)
	destroy()
	vide.strict = false
	eq(cleaned, 1)
end)

test("bug/changed-outside-a-scope-does-not-connect", function()
	local frame, calls = mock.Instance.new("Frame"), 0
	pcall(function()
		vide.apply(frame)({
			vide.changed("Title", function()
				calls += 1
			end),
		})
	end)
	frame.Title = "x"
	eq(calls, 0)
end)

test("bug/toggling-strict-in-an-action", function()
	vide.strict = true
	root(function()
		create("Frame")({
			Name = "a",
			vide.action(function()
				vide.strict = false
			end),
		})
		vide.strict = true
		create("Frame")({ Name = "b" })
	end)
	vide.strict = false
end)

test("bug/indexes-with-a-custom-iterator", function()
	local keys = { "a", "b" }
	local data = setmetatable({}, {
		__iter = function()
			local i = 0
			return function()
				i += 1
				return keys[i], keys[i]
			end
		end,
	})
	local input = source(data)
	local output: () -> { unknown }
	root(function()
		output = vide.indexes(input, function(value)
			return value
		end)
	end)
	eq(#output(), 2)
	keys = { "a", "a" }
	input(data)
	eq(#output(), 1)
end)

test("bug/switch-compares-keys-by-identity", function()
	local meta = {
		__eq = function()
			return true
		end,
	}
	local a, b = setmetatable({}, meta), setmetatable({}, meta)
	local key, alive = source(a :: {}), 0
	root(function()
		local function component()
			alive += 1
			cleanup(function()
				alive -= 1
			end)
			return "x"
		end
		vide.switch(key)({ [a] = component, [b] = component })
	end)
	key(table.freeze({}))
	key(a)
	key(b)
	eq(alive, 1)
end)

test("create/equal-priorities-keep-their-order", function()
	root(function()
		local log = {}
		local function action(name, priority)
			return vide.action(function()
				table.insert(log, name)
			end, priority)
		end
		create("Frame")({ action("a", 2), action("b", 1), action("c", 2), action("d", 1), action("e") })
		deepEq(log, { "b", "d", "e", "a", "c" })
	end)
end)

eq(mock.typeof(mock.Instance.new("Frame")), "Instance")
H.finish("test/tests.json")
