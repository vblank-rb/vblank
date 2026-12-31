# Constants in per-frame code, and stand-ins

Part of [the plain Ruby compiler](../plain-ruby-compiler.md).

`examples/sparks.rb` draws its random numbers from a `Random` that setup made:

```ruby
random = Random.new(0x5EED)
game_loop do
  sparks << Spark.new(random.rand(0..(screen_width - 2)), 0, random.rand(1..3) * pace)
end
```

`Random` is a stand-in here: per-frame code reaches VBlank's own `Random`, which draws from the
game's random numbers. A constant the compiler cannot read is refused:

```
constant in per-frame code
   |-- value the subset holds (number, Symbol, frozen String, Struct ...) --> allowed
   |-- class or module whose methods have Ruby source, or are primitives  --> allowed
   |-- a C method of the standard library or a gem                       --> refused
   |                                                       (unless the game names it with allow:)
```



"Plain Ruby" means Ruby's syntax and its core, not the standard library. The rule for a constant
in per-frame code goes by what per-frame code needs of it, never by where its file sits on disk,
and it is the same in the game's own methods and in a gem's Ruby methods that per-frame code
reaches:

- A constant whose value the subset holds (a number, a symbol, a frozen String, a frozen Array or
  Hash of those, a Struct or Data class) is allowed.
- A constant naming a class or module is allowed when every method per-frame code reaches through
  it has Ruby source the walk can read, or is a primitive, in `CoreEffects` or a stand-in. So a
  shared gem's `Vec`, written in Ruby, builds in a scene and inside the gem's own `Vec#+` alike.
- A constant naming a class or module whose method per-frame code reaches has no Ruby source and is
  none of those (a C method of the standard library or of a gem) is refused at the line that
  names the constant, unless the game names it with `allow:`, which vouches that its methods are
  pure: they are then run for real with known inputs, and refused with played ones.

A value of such a class that setup made and per-frame code calls a method on is refused the same
way. There is no list of what is refused: one rule catches every constant, and a constant nobody
thought of is refused with a reason rather than called for real with a wrong answer.

The message is today's (`BlockChecks.refuse_outside_constant!`), kept as the constant form of the
one compiler error, with its `allow:` way out:

```
`JSON` is not part of your game, so this block cannot use it. This block describes what the game
does as it plays. If you need `JSON` while building, use it above the block and keep the result in
a constant. If this library is safe here, add it with `allow:`. (at game.rb:42)
```

A handful of constants get a message of their own, because a plain hint helps:

| Constant | Its message says |
|---|---|
| `Time`, `Date`, `DateTime`, on a lowering with no clock that gives a date | the console has no clock with a date, and names `clock` (`.claude/dsl/clock.md`) where the console has one |
| `Random` with no seed | per-frame code cannot seed from the machine; give a seed, or use `rand`, `roll` or `chance` |
| `File`, `Dir`, `IO` | the console has no files; read it above the block, or in a `once` block |
| `Thread`, `Ractor` | a game runs one thing at a time; use a `Fiber`, `every`, `after` or `each_pass` for work spread over frames |

## Stand-ins

A few standard classes are stood in by VBlank's own where their meaning holds on a console. A
stand-in is reached only from per-frame code; in setup the class is Ruby's own.

| Stand-in | What it answers | What it refuses |
|---|---|---|
| `Random` | `Random.new(seed)` is a generator of the game's own random numbers (the `rand`, `roll` and `chance` verbs, `.claude/dsl/randomness.md`); it answers `rand`, `rand(n)`, `rand(range)` and `rand` with no argument, a fraction below 1. The game has one stream, so one `Random`. The `rand` every object has, `Kernel.rand` and `Random.rand` draw from it too. A number or an end of a range that the game works out goes the way the `rand` verb's does in the game loop, a line for each number it can be | `Random.new` with no seed in per-frame code (Ruby seeds it from the machine), a second `Random`, a `Random` setup has drawn from, `rand(float)`, `seed`, `bytes`, `Random.urandom`; not built yet: `Array#sample` and `shuffle` taking `random:` |
| `Time` | `Time.now` and `Time.new` with no argument read the console's clock (the `clock` verb, `.claude/dsl/clock.md`); a time answers `year`, `month`, `mon`, `day`, `mday`, `wday`, `hour`, `min` and `sec` | every other method (`zone`, `utc`, `strftime`, `+`, `-`, `to_i`, `yday`, the comparisons), `Time.at`, `Time.new` with a date given |
| `Date`, `DateTime` | `Date.today` answers `year`, `month`, `mon`, `day`, `mday` and `wday`; `DateTime.now` those and `hour`, `min`, `minute`, `sec` and `second` | every other method, `Date.new`, `parse`; `hour`, `min` and `sec` of a Date |

The clock's stand-ins build only on a lowering whose `clock` gives a date: the Advance's
cartridge, and the C, JavaScript and Ruby builds. On the Color, the Super Nintendo, the Genesis and
the PlayStation the build refuses them in plain words, naming `clock` where the console has one. On
a cartridge whose clock is not there or was never set as the game plays, `Time.now` stops the game
in plain words saying so, since Ruby's `Time.now` always has an answer and a time of zeros is not
it; a game that may run with no clock asks `clock.present?` first.

The numbers a stood-in `Random` draws are the game's own sequence, not Ruby's Mersenne Twister, so
a seed gives the same numbers on every lowering but not the ones Ruby gives. What Ruby promises
of them holds: their range, their kind, and the same sequence for the same seed. A RubyAnswers case
that draws compares those, never the numbers.

The rule for adding a stand-in: only where it gives Ruby's answer for every method it accepts, and
refuses every other method by name. A method whose answer the console cannot give (a time zone, a
nanosecond from a clock that counts seconds) is refused, never answered with something near.

