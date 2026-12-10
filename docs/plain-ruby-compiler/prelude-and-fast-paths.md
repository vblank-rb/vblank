# The prelude and fast paths

Part of [the plain Ruby compiler](../plain-ruby-compiler.md).

A line a game writes, and what it builds:

```ruby
x = x.clamp(0, screen_width - 8)    # two compares, no call
```

```
played value + core method --> in the prelude?   --yes--> compiled like game code
                               a primitive?      --yes--> emitted directly
                               neither           --------> refused by name
```



Ruby's core methods on played values are written once, as plain Ruby, in
`lib/vblank/ruby_compiler/prelude/` (`Integer#gcd`, `Array#rotate!`, `Enumerable#tally`,
`String#center`), and compiled like game code wherever a game calls them. A few that need the
console's own instructions (`+`, `<<`, `divmod`, a list's `<<`) are primitives the compiler emits
directly. Decision: Ruby, not a table of IR emitters, because "most Ruby works" then grows by
writing Ruby that `test/ruby_answers.rb` checks against Ruby itself, and every lowering gets each
method for nothing. A core method neither in the prelude nor a primitive is refused by name until
someone writes it, which is a line of Ruby, not a change to the compiler.

## Fast paths come from what games write

The test for a fast path is the job, not the spelling. When VBlank's own games do a job today,
however they write it, the Ruby way to write that job is made fast, even where the games build it
by hand. Ports reinvent Ruby's own tools all the time (a step counter and a `case` where a Fiber
says the same thing in order), and the compiler should make the Ruby way cheaper than the
workaround rather than lock the workaround in. What is never added is a type no game has a job
for: VBlank ships no vector, rectangle or colour class, since a game's own small value class (a
`Vec` Struct with a `+`) is copied as its numbers and costs what the same arithmetic by hand
costs. A fast path lowers core Ruby rather than adding a class, and carries a cost test.

The ones the games' jobs ask for now:

- `clamp` and `between?` on a number: two compares, no call.
- `&` by a mask and `%` by a power of two: one AND.
- `times`, `upto`, `step`, `each_with_index`: a counted loop.
- `each` over an Array of Structs: a walk of the pool, a list per field.
- `case` over a state: a jump table. A Symbol in per-frame code (`@state = :falling`) is numbered
  at build time and kept in a byte, so a state named by a Symbol costs what an integer constant
  does.
- `anybits?` and `allbits?`: one AND and a test.
- `<`, `>`, `==` on a game's Struct that includes `Comparable`: the compares its `<=>` makes.
- A `Fiber` whose block calls `Fiber.yield`, resumed once a frame, for a sequence spread over
  frames (a screen fading in step by step, a bonus counted up, a scripted intro): a state machine,
  a number for where it paused and its locals kept as the game's places, the same machine a step
  counter and a `case` make by hand and at the same cost. Pokemon Pinball's fading screen and end
  of ball bonus are that job written by hand.

