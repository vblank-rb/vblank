# Appendix: PLAIN_RUBY.md's 94 cases on the compiler

Part of [the plain Ruby compiler](../plain-ruby-compiler.md).

A case from the table, and how to read its row. The case "`x / 2` on a negative game number" is
`Ruby`: the compiler divides as Ruby does, rounding down, and builds with no warning.



Each "Don't" on PLAIN_RUBY.md (as of this branch), sorted four ways:

- **Ruby**: builds and plays as Ruby says, with no warning; the case goes away. A case where Ruby
  itself raises is here too, as a stop where the line runs.
- **Warns**: builds as Ruby says, with a cost warning and a profile line.
- **Limit**: refused, or stopped as the game plays, as a console limit, in the one error's words.
- **Stays**: Ruby's own answer is a frozen or hung game, or the case is about a VBlank verb or
  setting, not about Ruby.

Each row names the task that builds it (2 to 5: the epic's second to fifth tasks) and the pieces of
this design it rests on, none of which exist yet: **F** the written-place fixed point, **E**
`CoreEffects`, **S** making sites and rooms, **C** choices, **T** tagged values, **P** the
prelude, **R** rooms and scratch copies for collections, **X** played text, **O** `once` and what
it reaches, **K** the `stop` kind, **L** the `log` kind.

| Count | Ruby | Warns | Limit | Stays |
|---|---|---|---|---|
| All 94 | 64 | 22 | 3 | 5 |
| The 71 refused today | 44 | 22 | 2 | 3 |
| The 15 that surprise | 12 | 0 | 1 | 2 |
| The 8 that cost more | 8 | 0 | 0 | 0 |

The guess that about three quarters go away or become warnings holds: 86 of 94 do, and 66 of the 71
refusals. It rests on pieces that are not built. The three riskiest are making sites with rooms,
choices and tagged values: 17 rows rest on one of them. If every one of those 17 ended up refused,
69 of 94 would still build, which is still about three quarters.

| Case (PLAIN_RUBY.md's summary) | On the compiler | Task | Rests on | Why |
|---|---|---|---|---|
| `while left` on a bare number | Stays | 3 | | Ruby's loop never stops; a frozen game stays a teaching error (the guardrail on a loop whose test is always true) |
| A loop on plain numbers that never ends | Stays | 3 | | Setup is real Ruby, so it hangs as Ruby does; the watchdog prints where, with the teaching line, as a notice |
| `hp + 1` on its own line | Warns | 3 | | Ruby does nothing with it; warned, not refused |
| `lives.nonzero? \|\| 1` | Ruby | 3 | T | A tagged answer used at once |
| `alive = hp` when `alive` started as `true` | Warns | 3 | T | A tagged value kept |
| `x = if ... end` with no `else` | Warns | 3 | T | nil in a tagged value kept |
| `case hp in Integer => n` | Ruby | 3 | | A played value's kind is known, so a class pattern is decided; a guard (`if`) is asked where the pattern matched, and a Struct matches by members or in order |
| `hp.fdiv(2)` | Ruby | 3 | P | |
| `2**level` with a game number as the power | Ruby | 3 | P, K | Within 32 bits; a negative power is a `Rational` in Ruby, a stop on the console |
| `speed.round(1)` | Ruby | 3 | P | At the fraction's precision |
| Other Integer methods, such as `hp.gcd(4)` | Ruby | 3 | P | |
| `"HP #{hp}".center(12)` | Ruby | 4 | X | |
| `call :"level#{level}"` | Warns | 3 | | A dispatch over the routines declared with that name |
| Change a String under a game test | Ruby | 4 | C, X | Given another String: a choice; changed in place: played text |
| `next` out of `game_loop` under a game test | Ruby | 3 | | |
| `break` on a game test in `3.times` | Ruby | 3 | | |
| `for m in marks` on an Array the game keeps | Ruby | 4 | F | |
| `0.step(10, by)` with a game number as the step | Ruby | 3 | | The step's sign is tested as Ruby does |
| `(0...n).map` with a game number `n` | Warns | 4 | R | Room from the setting or the default |
| `steps.next` in a `loop do` the game runs | Ruby | 4 | | An Enumerator |
| `break 5` in a loop the game runs | Ruby | 3 | | |
| `trail = []`, then `trail << x` | Warns | 4 | E, R | Room from the setting or the default |
| `Array.new(8)` | Warns | 4 | T | nil items: tagged, kept |
| `Array.new(n, 0)` with a game number | Warns | 4 | R | |
| `rotate!`, `map`, `unshift` and the like | Warns | 4 | E, P, R | `map` copies; `unshift` moves every item |
| `marks.sort` or `sort_by` | Warns | 4 | R | A copy |
| `a == b` on two Arrays the game keeps | Ruby | 4 | P | |
| `answers[0] = hp == 1` | Warns | 4 | T | Tagged items |
| Whole game numbers and fractions in one Array | Warns | 4 | T | Tagged items |
| `grid[0][1] += 1` on Arrays inside an Array | Warns | 4 | R | A list of lists |
| `Array.new(capacity: 4, holds: :fraction)` | Stays | 2 | | A VBlank keyword; refused as unknown |
| `[a, b].find { ... }` with game numbers | Ruby | 4 | P | |
| `max_by`, `sort` or `clamp` on game numbers | Ruby | 4 | P | On a written-out Array of two or three |
| `uniq`, `tally`, `-` and the like on game numbers | Warns | 4 | P, R | Copies; every item against every item |
| Index a `game_variables` Array through its reader | Ruby | 4 | F | |
| Give one Array to two parts that both change it | Ruby | 4 | F | One object, one place |
| Give a game Hash a key it does not have | Warns | 4 | R | Room for added keys |
| `h.delete(:b)`, `merge!`, `clear` on a game Hash | Warns | 4 | E, R | |
| `h.dup`, `merge`, `select` of a game Hash | Warns | 4 | R | A copy |
| Keep `v = h.values` of a game Hash | Warns | 4 | R | A copy |
| `h[at]` with a key the game works out | Warns | 4 | | A lookup |
| Change a part's Array of names in game code | Ruby | 4 | F | A list of states |
| An Array of `Data` objects that game code changes | Ruby | 4 | S | Kept by value |
| `min_by` and other methods a pool does not have | Ruby | 4 | P | |
| Sort an Array of Structs inside a walk of it | Ruby | 4 | | Ruby's walk by index |
| `sparks.min(2)` | Ruby | 4 | | A copy in a room of its own |
| `s.clamp(low, high)` with things of no Array | Ruby | 4 | P | |
| A `<=>` that adds fields | Ruby | 4 | | `<=>` walked like any method |
| `sort!` on Structs with no `<=>` | Ruby | 4 | K | Ruby's ArgumentError, a stop where it runs |
| `shift`, then `<<`, in one walk | Ruby | 4 | | Ruby's walk by index |
| `flock.dots << Dot.new(...)` from outside the class | Ruby | 4 | F, S | |
| Fill a part's Array from a reopened class | Ruby | 4 | F | |
| Make a part above `VBlank.game` and change its Array | Ruby | 4 | F | Starts read, never written |
| Set `@open` in a method and test it elsewhere | Ruby | 3 | F | |
| Read `@point` that only a `func` sets | Ruby | 3 | C, K | A choice with nil; Ruby's error as a stop |
| Make a Struct under an `if` and use it after | Ruby | 3 | S, C | |
| Sum in a lambda passed with `&` | Ruby | 4 | F | A captured local keyed by its binding |
| Read a part's Array, then change it by its reader | Ruby | 4 | F | |
| `@counts.first(2)` or `@counts[0..]` of named numbers | Warns | 4 | R | A copy |
| Copy named numbers, as in `@counts.dup` | Warns | 4 | R | A copy |
| `Counter.new` in the game loop | Ruby | 3 | S | Made again each pass, its slot given back |
| Keep two different things in one name with `\|\|=` | Ruby | 3 | S, C | |
| Give `@point` a new Struct after game code read it | Ruby | 3 | S, C | |
| Freeze a Struct that holds game numbers | Ruby | 3 | S | Frozen: kept by value; the file's way of loading decides nothing |
| Read a Data object as `it` or `_1` | Ruby | 4 | S | Kept by value |
| Set `score` above `VBlank.game` and change it inside | Ruby | 3 | F | |
| `counts[0] &&= value` on a number | Ruby | 4 | | |
| `flags[:open] \|\|= true` on `false` | Ruby | 4 | | |
| `eval`, `system` and the like in game code | Limit | 2 | | The one error |
| A library such as `JSON` in game code | Limit | 2 | | Today's constant rule and message, `allow:` kept |
| `instance_variable_get(:@hp)` | Ruby | 3 | | Reflection with a known name |
| `if hp` to test for 0 | Ruby | 3 | | Ruby's truth |
| `x / 2` on a negative game number | Ruby | 3 | | Ruby's division by default |
| `puts hp` to see a number | Ruby | 5 | L | |
| Push onto a full Array | Limit | 4 | R, K | The console's room; a stop in plain words |
| `draw_number` each frame on a tiled screen | Stays | | | The verb's meaning |
| Read a local that you gave to a part | Ruby | 4 | F | One object, one place |
| Expect one writer name to change one class | Ruby | 3 | F | |
| Set a lasting count inside `game_loop` | Ruby | 3 | | Ruby's block locals |
| Change a method's argument to change the caller's number | Ruby | 3 | | |
| Expect `"HP #{hp}"` to fit the number | Ruby | 4 | X | Played text is Ruby's text |
| Expect every instance variable to be the game's | Ruby | 3 | F | |
| Put 200 in a `width: :byte` list | Stays | | | The setting's meaning |
| `<<` in a walk where a called routine took a place | Ruby | 4 | | Ruby's walk by index |
| Keep a part in a part that is made every pass | Ruby | 3 | S | |
| Expect a kept part's `initialize` to run each pass | Ruby | 3 | O | |
| Give a handed number another to change its owner | Ruby | 3 | F | A played place of its own, as Ruby's |
| `item = trail.shift` when you can avoid it | Ruby | 4 | | A profile line |
| `sum` or `max` of a long list on every pass | Ruby | 4 | | A profile line |
| `sort!` a list on every pass that rarely changes | Ruby | 4 | | A profile line |
| Expect a counting loop to be a loop | Ruby | 3 | | A profile line |
| Copy a game number into a field far from where you read it | Ruby | 3 | | A profile line |
| Fill an Array in a kept part's `initialize` | Ruby | 3 | O | |
| A big list in full words if its numbers are small | Ruby | 4 | | A profile line |

## Where the compiler differs from this table

Every row for numbers, tests, loops, methods, Structs and parts is a case in
`test/all/vblank/ruby_compiler/test_design_appendix.rb` or in a file beside it. The rows below are
refused in plain words, naming the line, not built as the table says. The epic's list of what
per-frame code may use (2026-12-02) came after this table and leaves each of them out:

- `hp.fdiv(2)`, `hp.gcd(4)`, `speed.round(1)`, `2**level` with a number the game works out as the
  power, and `0.step(10, by)` with a step the game works out: refused, no prelude builds them.
- `case hp in Integer => n`, `break 5` out of a loop the game runs, `.freeze` of an object made as
  the game plays, `instance_variable_get(:@hp)`, and `sort!`, `sort` or `clamp` of Structs by their
  own `<=>`: refused.
- `hp + 1` on its own line: refused by the check that finds a number worked out and kept nowhere,
  as on the old front end, not warned.
- `lives.nonzero? || 1` and `alive = hp` where `alive` started as `true`: a place that is a number
  on one line and true or false on another is the tagged value, which stays refused.
- `call :"level#{level}"`: refused, since it needs a Symbol made from played text, which is not built.
- A loop on a plain number in setup that never ends is Ruby's: it hangs, and `SetupNotice` says
  where every ten seconds. `while left` in per-frame code with no `break` in it is refused at the
  first round.
