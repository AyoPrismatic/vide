# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).

--------------------------------------------------------------------------------

## ayoprismatic/vide 1.0.2

- Restored the upstream `Instances` and `Properties<T>` type exports and the expanded
  set of UI, styling and value classes for `create` (#79, #92, #93, #94). Updated the
  list of runtime strict checks (#106). Unset contexts and yield errors keep the fork's behavior.
- Enabled Luau strict checking and optimization level 2 throughout the package and tests.
  Vide's separate runtime checks default to off at O2. Set `vide.strict = true` to use them.
- Requested native compilation for the spring integration loop. Springs still update their
  cached values when unobserved and skip notifying an empty list of subscribers.
- Preallocated `indexes` and `values` output arrays using the tracked row count.
  Duplicate-property checking uses a direct lookup for each nesting depth.
- Added an offline server and client regression harness in `test/headless.luau` for
  `place.project.json`. It checks property binding, spring updates and cleanup.

## ayoprismatic/vide 1.0.0

Fork of `centau/vide@0.4.1` (452060a). Same public API. Every fix of this fork has a test in
`test/spec.luau`. Tested on mocks, not in Studio.

### Fixed by the Vide authors after 0.4.1 (cherry-picked with their authorship)

- Stack traces in effect errors (#91), global checks outside Roblox (#89), springs that never
  finish at zero (#98), error message for invalid members (#99), graph consistency when
  effects or cleanups error (#100), children unparented after moving to another parent
  (#102), destroyed components in the output when a delayed cleanup errors (#103), lost
  non-string errors in strict mode (#104), actions not in priority order (#107).
- Not taken, because they change behaviour: #101 (an unset context without default throws)
  and #105 (strict mode warns about a yield instead of erroring).

### Fixed by this fork

- An effect could run again while it was being destroyed, or after its own cleanup destroyed it.
- One failing spring effect or timeout stopped the other springs and all delayed destruction,
  and a nested `vide.step()` inside a timeout crashed.
- `indexes()`, `values()` and `switch()`: after an error in a component, a row effect or a
  cleanup, rows were missing, stale or destroyed but still shown. All rows are handled now and
  the first error is thrown at the end. A row brought back by its own delayed cleanup is kept.
  Pending timers stop when their root is destroyed. Two keys that are only equal through
  `__eq` are different branches of `switch()`.
- Children of an update that errored stayed parented, also after destroy. A child that moved
  between two lists of one parent was unparented.
- Writing to a source inside `untrack()` that the effect already reads crashed.
- `root()` dropped return values after a nil. Errors of a cleanup, a second destroy or a flush
  hid the original error in `root()`, `batch()` and components. A context component that
  errored kept its scope. A `destroy()` rejected by strict mode used up the destructor.
- `changed()` outside a scope left its signal connected. Turning strict mode off inside an
  action made a later `apply()` report duplicates.

### Faster and slower

Medians of 11 alternating runs against 0.4.1 on Lune 0.11.1 (Luau 0.740, -O2) with mock
instances. Runs varied by several percent.

- Reading a source -21%, an effect reading 20 sources -6 to -12%, writing a source nobody
  reads -40%, `create()` after 300 different action priorities -79%.
- Updating one or many effects 0 to +9%, creating and destroying effects +3 to +30%, destroying
  2000 effects +7 to +12%. These pay for the error handling added by #100 and this fork.
- `values()` and `indexes()` over 200 rows +17 to +19% in the last run, +83% for `values()` at
  an earlier commit of this fork. Each row update is guarded now.
- Tried and reverted: substeps per spring, cached spring tolerances, closures for bound
  properties, a cache per nesting level in `apply()`, constant-time graph edges (-55% with 400
  rows sharing sources, but +7 to +20% on small updates and a different order of siblings).

--------------------------------------------------------------------------------

## [0.4.1] - 2026-07-11

### Changed

- `branch()` is now allowed to be used within a reactive scope.

### Deprecated

- `create()` overloads. Supported is now only `create(class)(props)`.

### Fixed

- `create()` types in the new solver should now work without `::`.

--------------------------------------------------------------------------------

## [0.4.0] - 2026-01-17

### Added

- `create("ClassName", { props })` and `create(Instance, { props })` syntax.
- `cleanup()` now accepts `thread` types.
- Implicit effects to set children can now recursively create more implicit
  effects to set children.
- `spring()` returns a second value, a setter to set position, velocity and
  impulse.
- Improved `spring()` updating and unscheduling.
- `show()` now receives a source to its callback returning the current value
  of the condition.
- Ignore `false` passed as a child.
- Flag `vide.defaults` to disable the setting of default properties.
- Delayed scope destruction for control flow functions: `show()` `switch()` `indexes()` `values()`.
- Better `create()` types for the new type solver.

### Changed

- A scope can no longer be destroyed while it is active. Strict mode will check
  for this.
- Implicit effects to set children now unparent all children when the effect is
  destroyed.
- Error reporting should be improved with better formatting when effects invoke
  other effects and no more loss of stack traces.
- Nesting parent properties now work, and they are now also checked for
  duplicates like other properties.

### Removed

- Aggregate construction when setting properties with `create()`.

--------------------------------------------------------------------------------

## [0.3.1] - 2024-10-09

### Added

- Context functions now also return results.
- `version` table with current version.

--------------------------------------------------------------------------------

## [0.3.0] - 2024-10-06

### Added

- `context()`.

### Changed

- `root()` now returns its destructor as the first value by default.

### Fixed

- Error stack traces being lost.
- `root()` now destroys the scope automatically if an error occurs during call.

--------------------------------------------------------------------------------

## [0.2.0] - 2023-11-22

### Added

- Batched updates with `batch()`.

### Changed

- Improved graph updating algorithm.
- Graph nodes when destroyed no longer destroy children; only owned.

### Fixed

- Graph edge case where a destroyed node can be readded if it was queued for
  rerun before being destroyed.
- Some properties not being applied when `create()` is used recursively.

--------------------------------------------------------------------------------

## [0.1.1] - 2023-09-30

### Added

- `cleanup()` accepts objects with a `Destroy()` or `Disconnect()` interface.
- `read()` as a utility to read sources or passthrough a non-source value.

### Changed

- Reactive scopes created within reactive scopes are now destroyed on rerun.
- `untrack()` can be called outside of reactive scopes.
- `changed()` will also run its callback with the initial property value.

### Fixed

- `show()` and `switch()` not updating when in strict mode.

--------------------------------------------------------------------------------

## [0.1.0] - 2023-09-20

- Initial release
