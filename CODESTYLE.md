# Code style

## Functional core

The code is a functional core with a thin shell: values go in, new values come out, and only the edges touch the system.

- No global variables, no singletons of our own and no shared mutable state. A global or `static` is a constant or is
  computed anew on every use.
- Logic is a function from values to values: prefer small value types and free functions that a test can call without a
  screen. A decision about workspaces or about when to read them belongs in `StripState`, a decision about geometry or
  motion in StripCore.
- State is a `struct` with one owner. It changes only through its `mutating` transitions, or a function takes the old value
  and returns the next one, as `StripPresentation.update(to:)` and `StripDrawing` do.
- Logic does not act. It returns what to do as an `enum` with values, such as `StripState.Effect` or `StripRedraw`, and the
  shell carries it out.
- Pass the time, the screen and the settings in as parameters. Only the controller and the classes below read them.
- A class is for something with a lifetime: a panel, a timer, a process, a cache. It ends with its object, so prefer
  dropping the object to a `stop()` that resets fields.
- Prefer `let`, and `map`, `filter` and `reduce` to filling a `var` in a loop. A local `var` is fine where a loop reads better.
- Where the cards and letters are displayed in the middle of a motion is read from the presentation layers and passed to
  `StripMotion` as values. Do not derive it from the clock. Only what the layers cannot tell, the velocities and the
  icon spacing, is sampled from the interrupted motion.

## Names and formatting

- Name things as `GLOSSARY.md` does.
- `.swift-format` sets the formatting: 4 spaces, lines up to 140 characters. Format only the lines you change; do not
  mix a repository-wide reformat with other work.
- Fill a line before you wrap it, and align the next one with the first argument.
- Remove dead code together with the feature that used it.

## Types and functions

- Connect parts with values and closures. There are no protocols: add one only for a second real implementation, not
  for a test.
- Every class is `final`. It takes its callbacks as closures in `init`, starts there and cleans up in `deinit`.
- An `enum` without cases groups stateless access to a system, such as `Aero`, `Desktop` and `DockAccess`.
- A `switch` over our own `enum` lists every case, without `default`, so that a new case does not
  compile until it is handled.
- Keep everything `private` until something else needs it, and state `private(set)`. Use `package` access for StripCore
  symbols that only the app or tests need.
- Name a function that creates a layer, a panel or a bitmap `make…`. Name a number that needs explaining as a
  `private static let`; a size used once in a drawing stays where it is drawn.
- Split a long type by topic into extensions in `Type+Topic.swift`, and a long file with `// MARK:`.

## Failures and threads

- A read that can fail returns nil, and the caller keeps what it knew. Show nothing worse than an old picture: do not
  crash or clear the strip.
- Use `!` only where the lines around it or a literal guarantee the value.
- Report with `Log`: `warn` for what the user can fix, `debug` for the rest.
- State lives on the main queue. Slow work runs on a `DispatchQueue` and delivers its result on the main queue; there are
  no locks. `async` is only for ScreenCaptureKit and what it calls.
- Closures that outlive the call capture `[weak self]`.

## Comments

- Comments and docs are in plain English. Comment on why, or on a constraint the code cannot show. Do not narrate the
  code or its history.
- Give a type a `///` line on what it is. On a member, document what its name and type do not tell: what nil means, the
  unit, the coordinates, the order of an array, the queue of a callback.

## Tests

- The name of a test is a sentence about behavior: `aFailedReadKeepsTheCardsAndTheRequestsMadeMeanwhile`.
- Test through the values a type takes and returns, with the time, the screen and the windows passed in. There are no
  mocks and no waiting.
- Put the setup in a small private helper or `struct` whose defaults are the ordinary case, so that a test shows only
  what matters to it. Use `@Test(arguments:)` for variants and `try #require` for what the rest of the test depends on.
