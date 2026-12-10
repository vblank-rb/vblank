# Costs and errors

Part of [the plain Ruby compiler](../plain-ruby-compiler.md).

A line that builds, and what the build says about it:

```ruby
game_loop do
  marks.sort.each { |m| draw_number m, 8, 8 }   # copies every item each frame
end
```

```
cost too high for a small console --> builds, one warning, one rom.profile line
a console cannot do it            --> refused, the one error
```



Correct and slow comes before refused. A construct that is costly on a small console builds as
Ruby says, with one build warning per line and a line in `rom.profile`:

```
Warning: game.rb:42 sorts `marks` into a new Array on every pass.
This copies every item each frame: 24 items now, up to 64.
A faster way: sort it in place, with `marks.sort!`.
```

Each warning says the line and the construct, what it costs in the units the profile counts, and a
cheaper way. `warnings: :quiet` on a line's verb or the game turns a named warning off; the profile
line stays. What warns:

- A copy of a played collection, and a tagged value or a choice of more than a few objects kept in
  a place.
- A collection, text or making site whose room the build could not see, and Arrays inside Arrays.
- A played key looked up in a Hash, and a dispatch over routine names worked out from a number.
- A line that works out a number and drops it (`hp + 1` alone).
- A `once` made as the game plays, and an error on a path that may run.

What PLAIN_RUBY.md lists under "What costs more" today (a running total kept by hand, a sort on
every pass, a copy far from its read) is advice about how often a line runs, which the build cannot
judge; on the compiler those are profile lines, not warnings.

**Division.** `/` and `%` are Ruby's, rounding down, on negative numbers too. By a power of two
that is a shift and a mask, cheaper than rounding toward zero; by anything else it is the console's
divide and a two-instruction correction. `remainder` is Ruby's own truncating remainder, and costs
nothing extra. `VBlank.game ..., division: :toward_zero` makes every `/` and `%` round toward zero,
as C does and as today's rewrite does, on known numbers too: faster on a divisor the compiler cannot see, and not Ruby,
so the setting says so in its name. Where the compiler can see both sides are never negative, the
correction is left out.

## The one compiler error

What a console cannot do stops the build with one message shape, written with the simple-english
skill:

```
game.rb:42: `eval` cannot run on the console.
The game runs on the console, and the console has no Ruby to read text as code.
To fix this, do this work above the game block, or write the code out.
```

Line one: the file and line, the construct in backticks, and "cannot run on the console". Line
two: why, in one sentence about the console. Line three: what to do, starting "To fix this", naming
a verb where VBlank has one for the job. The same shape covers every refusal but a constant outside the subset, which keeps today's words ([constants and stand-ins](constants-and-stand-ins.md)): a
value of a class outside the subset, `eval` and its relatives, `system`, backticks, `exec`, `fork`,
`spawn`, `require` and `load` in per-frame code, a method with no Ruby source outside the core,
a method made by a string `eval`, `method_missing` and `respond_to_missing?` reached with a played
name, `define_method`, `class_eval`, `Struct.new`, `Class.new`, `alias` and `undef` in per-frame
code (making a class while the game plays), `BEGIN` and `END`, Ruby's own globals, reflection with
a played name, flip-flops, and a core method the prelude does not have yet. The class is
`RubyCompiler::Refused`, a `BuildError`.

