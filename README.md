> **AI-improved fork.** This is `ayoprismatic/vide`, a fork of [Vide](https://github.com/centau/vide) by centau.
> Its changes were made with AI assistance (Claude) and checked against the upstream test suite and an extra spec (`test/spec.luau`).
> It is not affiliated with or endorsed by the upstream author. For the original package, use `centau/vide` on Wally.
>
> ```toml
> vide = "ayoprismatic/vide@^1.0.0"
> ```
>
> Every change is listed in [CHANGELOG.md](CHANGELOG.md).

<br>

<div align="center">
    <img src="docs/public/full_logo.svg" width="600" />
</div>

Vide is a reactive Luau UI library inspired by [Solid](https://www.solidjs.com/).

- Fully Luau typecheckable
- Declarative and concise syntax.
- Reactively driven.

## Getting started

Read the
[crash course](https://centau.github.io/vide/tut/crash-course/1-introduction)
for a quick introduction to the library.

## Code sample

```luau
local create = vide.create
local source = vide.source

local function Counter()
    local count = source(0)

    return create "TextButton" {
        Text = function()
            return "count: " .. count()
        end,

        Activated = function()
            count(count() + 1)
        end
    }
end
```
