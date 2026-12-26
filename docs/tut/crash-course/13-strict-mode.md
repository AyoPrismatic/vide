# Strict Mode

While developing UI with Vide, you should use Vide's strict mode, which can
be set with `vide.strict = true` once when you first require Vide. Strict mode
will add extra safety checks and emit better error traces, particularly when
errors occur in property bindings.

This fork requests optimization level 2, so runtime strict mode defaults to
off. Set `vide.strict = true` explicitly to run the checks during development.

Strict mode will run derived sources and effects twice each time they update.
This is to help ensure that derived source computations are pure, and that any
cleanups made in derived sources or effects are done properly.

```luau
local source = vide.source
local effect = vide.effect

vide.strict = true

local count = source(0)

local ran = 0
effect(function()
    count()
    ran += 1
end)

print(ran) -- 2
count(1)
print(ran) -- 4
```

A full list of what strict mode will do can be found
[here](../../api/strict-mode).
