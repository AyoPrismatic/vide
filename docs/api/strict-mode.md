# Strict Mode

Vide's runtime checks apply to the whole library. To turn them on during
development, set this option after requiring Vide and before creating any UI.

```luau
vide.strict = true
```

This fork requests optimization level 2 in every module. At that level Vide
defaults to `vide.strict = false`, even when the calling script uses a lower
optimization level. The Luau `--!strict` directive controls static type checking
independently of this setting.

## Runtime checks

1. Reactive scopes run twice when a source updates.
2. Yielding in a reactive scope raises an error.
3. `values()` checks its input for duplicates.
4. `apply()` checks for duplicate properties at the same nesting depth.
5. Destroying an active scope raises an error.
6. Errors include more detailed stack traces.

Running each update twice helps reveal impure computations and missing cleanup.

Accidental yielding within reactive scopes can break Vide's reactive graph,
which strict mode will catch.

As well as additional safety checks, Vide will dedicate extra resources to
recording and better emitting stack traces where errors occur, particularly
when implicit effects are created for instance property updating.

Set `vide.strict = false` to disable these checks for production.
