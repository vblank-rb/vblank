# The plain Ruby compiler

This page says what each line of plain Ruby game code means when a game is built by VBlank's
compiler from plain Ruby to the IR, and why each rule is the rule. It is the design the compiler is
built to. Where today's front end (the source rewrite in `lib/vblank/dsl/plain_ruby*.rb`) does
something else, the page says so.

The short version: **setup code runs as Ruby; per-frame code is compiled from its tree, with the
real objects setup made in hand; a place per-frame code writes lives on the console, and anything
else stays Ruby.** No answer comes from how a line is spelled or how its file was loaded.

## Why a compiler

Today a game block runs once at build time with its per-frame lines patched as text: `if`, `&&`
and `x = 1` become calls that look at the value they are handed and record IR when it is a game
number. That works for the spelling it was written for. Every hard question (is this a game
number, is this part kept, is this Array a list the game changes) is answered by patterns in the
source, so each new spelling of one idea is a new bug or a new refusal. PLAIN_RUBY.md lists 94
"Don't" cases, and games carry workarounds such as `field = (@field ||= Thing.new(...))` in every
scene.

A compiler answers those questions from what the program does: which places per-frame code writes,
found on the real objects, and what kind of value reaches each one. The verbs stay as they are;
they are what the compiler emits into. The lowerings learn two new IR kinds, `stop` and `log`
(below), and nothing else.

## Turning it on

```ruby
VBlank.game "PINBALL", consoles: %i[gbc], plain_ruby: :compiled do
  ...
end
```

`plain_ruby: :compiled` builds the game on the compiler. `plain_ruby: :rewritten` is today's front
end and the default while both exist. The setting names what is chosen in words a game author
reads (how plain Ruby is read), not "new" and "old", which stop meaning anything the day the old one
goes. When every game and example builds on the compiler, the default flips, then the rewrite and
the setting are removed together.

Both front ends sit behind one seam: `VBlank.build` asks for the game's block, and gets back a
block that records the game on a builder. `DSL::PlainRuby.game_block` is one adapter and
`RubyCompiler.game_block` is the other; `Cartridge::EvaluatedGame`, the checks and every lowering
see the same kind of block and the same IR either way. That is what lets a test play one case on
both and compare.

## Setup and per-frame code

**Per-frame code** is compiled. It is the blocks of the game verbs (`game_loop`, `scene`, `func`,
`once_a_frame`, `every`, `after`, `repeat`, `each_pass`, a timer's `on_tick`, a menu's `item`, a
data pack's `fill_from_copy`), and every method, block and lambda they reach, however many calls
down, in whatever file it is written and however that file was loaded.

**Setup code** runs as real Ruby, once, while the game is built. It is everything else: the
`VBlank.game` block outside the game verbs' blocks, class and module bodies, every method setup
code calls, every `once { }` block and make-once right side (see "Making parts once"), and the
files and gems the game loads.

A method is per-frame code because of where it is reached from, not because of what its lines
say: `FadedScreen#step` called from `initialize` runs as Ruby, and called from a scene is compiled.
Decision: the split follows the call, because the same method is often both (a part's `restart`
is called while setting up and by a scene), and Ruby gives it one meaning wherever it is called.

Decision: how a file was loaded decides nothing, and game files load with plain `require` and
`require_relative`. A file loads as ordinary Ruby. When per-frame code calls a method, the
compiler takes the real `Method` from the receiver's real class, reads its `source_location`,
parses that file with Prism (once per file) and finds the `def` or block at that line. So what is
compiled is what per-frame code reaches, never what a file was loaded as. A gem's Ruby method
reached from per-frame code is compiled like the game's own, inside the subset.
`VBlank.require_game_file` exists only because the rewrite must rewrite a file's text before Ruby
loads it; it stays for the rewrite and goes with it. Under the rewrite, the way a file was loaded
chose whether its lines were read as game code, which gave a silent wrong answer whenever the
author picked the other one.

The limits are those of reading the source back. A method with no Ruby source (made by `eval` or a
string `class_eval`, or written in C, as a gem's native method is) reached from per-frame code is
refused with the one error, naming the method and where it was defined. A file changed on disk after
it loaded no longer matches the methods Ruby holds, so the lines `source_location` gives point at
other code. The compiler refuses such a file rather than reading it again: `VBlank.game` notes the
time the game was declared, and a file whose modified time is later, or whose line holds no `def`
or block of that method's name, stops the build with "`hud.rb` changed after it was loaded. To fix
this, build again." Reading it again cannot help, since the classes in memory are the old code and
the compiled code would not match what setup ran.

Setup code sees every game number at its start, since nothing plays while the game is built. Setup
is the build machine's Ruby: `Time.now` there is the time the game was built, and `rand` there is a
number picked once, while building. Both are fine for what setup does (a build stamp, a level laid
out once) and neither ever reaches the console.

Setup is real Ruby, so a setup loop that never ends hangs the build, as Ruby would. A watchdog says
so: a thread that wakes when setup has run for about ten seconds reads the main thread's backtrace
and prints where it is, `Still building after 10 s, at game.rb:12 (n -= 1 while n)`, again while it
runs. Where that line is a `while` or `until` whose test is a bare local holding a number, it adds
the teaching line: every number is true in Ruby, 0 too, so compare it. It is a notice, never a
stop, since heavy setup (unpacking a game's data) can rightly take longer; it costs nothing while
setup runs, with no TracePoint.

## Known and played values

The compiler walks per-frame code with an abstract interpreter. Every expression gives one of two
things:

- **known**: a real Ruby object, the same one Ruby would have at that line on every pass. A
  literal, an allowed constant (below), a part setup made, or the answer of a pure call (below) on
  known inputs.
- **played**: a value that lives on the console, given as an IR expression of a kind (below).
  Reading a played place gives one, and so does a verb that answers the console's state
  (`pressed(:a)`, `rand`), a call that is not pure, and any working-out that uses one.

What is known is worked out while building and costs the console nothing: `size = 8 * 2` in a
game loop is 16 in the cartridge. A test on a known value is decided while building, and only the
branch Ruby takes is compiled, so `if console == :gbc` costs nothing and may hold code the other
console cannot build.

A per-frame local (first written in per-frame code) is followed as the walk goes: after `x = 3` it
is known, after `x = hp` it is played. Where two paths meet with different values for it (after an
`if` on a played test, round a loop the game runs) it becomes a console variable that holds
whichever the game took. Its start is fresh on each pass, as Ruby's block locals are.

**The walk changes nothing setup made.** It reads real objects and never writes them, never calls
a method that changes one, and never runs code that is not pure (below). A change per-frame code
makes to a setup object is a write of a place, which makes that place played; it is not made to the
Ruby object while building.

### When Ruby reads a played value

A played value is what it was where Ruby worked it out, however late the game reads it. A read of a
place gives the place's handle, which the console reads where the statement using it runs, so
`x + (x += 1)` would see the write on its right side, and an Array kept in a local would see its
items change after it was made. So a played operand, an Array's item, a Range's end and a `case`'s
subject are each taken with where the build stood when Ruby worked them out (RubyCompiler::Order),
and at their use the statements recorded since are read: where none can write what the value reads
(IR::Unchanging proves it for each one, from the tree that was recorded, never from how the line
is spelled), the handle is used as it is, at no cost; otherwise the value is copied into a hidden
variable where Ruby read it, and the use reads the copy. A call of a routine, a wait, a value that
reads a button or a list, and a use inside a loop the game runs that opened after the value was
taken have no such proof, and keep a copy. An assignment gives the place it wrote, a compound
assignment reads its place before its right side, and `a, b = b, a` works its whole right side
out before it writes.

### Leaving part way

`return` under a test the game makes, in a game object's method, and `next` under one in a block of
per-frame code, are a flag of the method's or block's own: false where the walk starts it, set
where the game leaves, and every line after one that may set it runs only while it is false. A
method's answer is then a variable each way out writes (RubyCompiler::Exits). Under a known test
the walk only stops walking the path. Leaving inside a loop the game runs sets the flag and
breaks that loop, and each loop around it breaks after the line that may have set the flag; a
known loop around such a way out is walked as the game's, so no round runs after the one that
left. Leaving from inside an expression (`@n += (v > 2 ? (return 4) : 5)`, `if v > 2 && (return 4)`)
ends the line there too: where no loop is around it, the line is walked in a loop of one round, which
leaving breaks out of.

`a && b` and `a || b` on a test the game makes are a test where nothing reads more of them (the test of
an `if`, a `while`, a `!`), and there a number on the right is true. Kept for its value (`x = a > 2 || hp`)
it would be true on one pass and a number on another, a tagged value, so it is refused. An `if` on tests
joined by `&&`, one of which writes a local or leaves, is a branch inside a branch, so its body reads what
they wrote.

## Constants in per-frame code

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

### Stand-ins

A few standard classes are stood in by VBlank's own where their meaning holds on a console. A
stand-in is reached only from per-frame code; in setup the class is Ruby's own.

| Stand-in | What it answers | What it refuses |
|---|---|---|
| `Random` | `Random.new(seed)` is a generator of the game's own random numbers (the `rand`, `roll` and `chance` verbs, `.claude/dsl/randomness.md`); it answers `rand`, `rand(n)`, `rand(range)` and `rand` with no argument, a fraction below 1. The game has one stream, so one `Random` | `Random.new` with no seed in per-frame code (Ruby seeds it from the machine), a second `Random`, a `Random` setup has drawn from, `rand(float)`, `seed`, `bytes`, `Random.rand`, `Random.urandom`; not built yet: `Array#sample` and `shuffle` taking `random:` |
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

## Calls

A call in per-frame code goes one of five ways, chosen by the receiver's real class and the method
it reaches, never by the file it is in:

1. **A method with Ruby source** (a `def`, a `define_method` block, a lambda, a block): walked.
   Its body is per-frame code with `self` the real receiver. The tree comes from the method's
   `source_location` parsed by Prism, cached per file. `attr_reader`, `attr_writer`,
   `attr_accessor`, Struct and Data members, `Forwardable`'s `def_delegator(s)`, `Comparable`'s
   operators and `Struct#==` have no Ruby source and are primitives the compiler knows. A method made
   by `eval` of a string, or by `class_eval` with a string, has no source to read and is refused in
   per-frame code with the one error; `define_method` with a block, in setup, is fine.
2. **A verb or a handle's method** (Builder, `DSL::Value`, a sprite, a list): called for real while
   building, handed played values as the IR handles the verbs already take. This is how IR is made.
3. **A pure core method on known inputs**: called for real while building, and its answer is
   known. `RubyCompiler::CoreEffects` is the table that says which core methods are pure (`+`,
   `Integer#abs`, `Array#size`, `Array#map` with a pure block, `Hash#fetch`, `String#upcase`,
   `Comparable#clamp`, `Math.sqrt` ...). A block handed to one must be pure too, which the walk
   checks.
4. **Any other core method**: compiled, from the prelude (below). This covers a pure method with a
   played input, a method that changes its receiver (`push`, `<<`, `[]=`, `sort!`, `clear`,
   `delete`, `String#<<`, `upcase!`), which is a write of the receiver's place whatever its
   arguments, and a method that draws a random number (`Array#sample`, `shuffle`, `Kernel#rand`, a stood-in
   `Random#rand`), which draws from the game's own random numbers, as `rand` does,
   on every pass.
5. **A method with no Ruby source outside the core** (a gem's C extension): refused with the one
   error, which says to do that work in setup or in a `once` block.

`CoreEffects` takes the place of today's `CallChanges` and `ItemQuestions`: one table, keyed by
class and method, of pure, changes-its-receiver, or draws-a-random-number.

**Tests and loops** mean what Ruby says, with Ruby's truth (only nil and false are false). A test
on a known value compiles one branch; on a played value both, as the game's branch. `while`,
`until`, `loop`, `times`, `upto`, `step`, `each`, `for` over played bounds or a played collection
are loops the game runs; over known ones the build goes round while building, each round written out
with its own known values, up to 64 rounds, and a longer count is a loop the game runs with its count
known. A known loop with a `break` or `next` under a played test is the game's loop: the rounds
walked are taken back and it is compiled again as one. Decision: write out at most 64 rounds, since a
round that reads a Ruby Array by its index needs the Array as a table, which is the collections' task;
the profile line (`rom.profile`) says which a loop became. `break`, `break value`, `next`, `redo`, `return` from a method or a routine,
and `next` and `break` in `game_loop` mean Ruby's jumps. `begin`, `rescue`, `ensure` and `retry`
are compiled for the errors the game raises and for the errors Ruby raises as the game plays (below).

**Errors.** Ruby raises an error as a line runs, and so does the game. A `raise`, and an error
Ruby itself would raise (a method on nil, `sort!` on Structs with no `<=>`, a write to a frozen
Struct, a `Rational` from a negative power), is compiled as a **stop**: on the pass the line runs,
the game stops with the error's message and line, on every lowering. The build stops instead only
when the error is on every path from power-on (it is in setup, or it runs on the first pass under
no test the game makes), since then no play of the game avoids it. An error on a path that may run
is a build warning naming the line, so it is not first met on a console.

`stop` is a new IR kind: a message number, which the build keeps the text for, the way a `log`
line's is kept. Each lowering ends the game there and makes the message readable (the
interpreter raises `IR::ProgramError` with it; the C, JavaScript and Ruby builds print it; each
console halts with the number where its reader finds it). It is added by the epic's third task, on
every lowering, and goes in the conformance fixture. The existing `stop_full` (a full list) becomes
one use of it.

**Pattern matching**, multiple assignment, splats, keyword arguments, `defined?`, `__method__`,
`instance_variable_get` and `send` with a known name mean what Ruby says. Reflection with a played
name is refused.

## Which places are played

**A place is played when per-frame code writes it.** The places are:

- a setup local per-frame code can see: a local of the `VBlank.game` block or of a scope outside it;
- a local a lambda or block made in setup captured, keyed by the real binding it closed over, so
  two calls of `def counter = (n = 0; -> { n += 1 })` give two places;
- an instance variable of a real object, a class's instance variable, and a class variable
  (`@@count`), keyed by the class that holds it;
- a field of a real Struct, an item of a real Array, a value of a real Hash at a key, and the
  characters of a real String (`label << "!"`, `upcase!`);
- a global variable the game defines (`$level`): one fixed place. Ruby's own globals (`$stdout`,
  `$0`, `$~`, `$;`) are refused.

Anything else setup made stays Ruby, and per-frame code reads it as known.

Places are keyed by the real object, never by a name in the source: `@frames` of one
`FadedScreen` is a different place from `@frames` of another, and a writer `dial.level += 3`
makes `level` played on that dial alone. The compiler finds the played places by walking the
per-frame code from every game block, writing nothing, and noting every place written; then it
walks again with those places played, since a test that was known may now be played and reach more
code. It stops when a round finds no new place. The set only grows and the places are finite, so it
always stops.

A place also has a **path**: how setup reaches it from the game block's locals, such as
`copyright.@screen.@frames`. The path names the place's game variable (`player[:name]` in a test,
the profile, a save's layout) as today's names do, and it stays the same when the build runs again,
which "Making parts once" needs.

A throwaway prototype of the walk, run on Pokemon Pinball's copyright screen copied out of the
game, with a stub builder, found exactly the instance variables the game names with
`game_variables`, plus the two `var` handles, in two rounds, with no `game_variables` line read. It
also left out one the game names, `@first_frame`, because for the copyright screen's object the
branch that writes it is decided known and never taken. That is the gain of keying by object: a
place is played on the parts whose code writes it.

A played place starts at power-on from the value it holds when the build reaches the game: its
setup value. Two builds of one game (one per console) start from the same objects, since the build
never changes them.

A place setup gives a `var` handle (`showing = var :showing, 0`, `@phase = builder.var(...)`) is
that variable: per-frame writes go into it, and it keeps the name, width and save setting the
`var` line gave. Ruby's `var` answers its start, so a place holding a number that per-frame code
changes is what Ruby sees too.

### What the rewrite guessed, and the rule that replaces it

| Today (rewrite) | What it guesses from the text | The compiler's rule |
|---|---|---|
| `Builder::Session` (`recording?`) | Whether a line runs as game code is a flag set while a game verb's block runs | Per-frame code is what game blocks reach by calls; the walk knows, and no flag exists while real Ruby runs |
| `LocalNames` (`game_array?`, `GAME_VERBS`, `RUBY_ITERATORS`) | Which local names are game state, from the verbs written near them; whether an `.each` is Ruby's or the game's from the receiver's spelling | A local is played when per-frame code writes it, keyed by its binding; a walk over a known collection is unrolled and one over a played one is a loop, by the value |
| `InstanceVariables` (`mark_changing`, `game_variables`), `library_file?` | Which instance variables are game state, from spellings such as `@x = 1 - @x`, the author's marks, or the file's way of loading | Played when per-frame code writes it, on that object, whatever the file; `game_variables` is read only for a chosen name and `saved: false` |
| `Writes.write` | Whether a write replaces a value or goes into the variable a name holds, from the place's spelling | Ruby's write, always: a played place takes the value; a known place written under a played test is played, since per-frame code writes it |
| `Steps` (`game_test?`, `equal_test`) | At run of the rewritten code, whether a value is the game's, and fixes for Ruby asking the wrong side (`3 == hp`) | Known or played is decided by the walk before any IR is made; an operator on a played value is compiled whichever side it is on |
| `Promotion` | When a plain value must become a game variable, from tests open around a line | A per-frame local becomes a console variable where paths with different values meet; a setup place by the written rule |
| `CallChanges`, `ItemQuestions` | Which calls change their receiver | `CoreEffects`, and known or played bounds |

## Making parts once

A scene's body runs every frame, so a line there that makes a part makes a new one each pass, as
in Ruby. Ruby's way to keep one is `||=` on a place that outlives the pass, and games today write
`field = (@field ||= Field.new(...))` to keep it and still have a short local name.

The compiler gives the scene a place to make parts once, and keeps `||=` as its short form:

```ruby
scene :red_field do
  art   = once { ScreenUnpacking.art(pack, :red_field_bottom) }
  field = once { RedFieldBottom.sprites(self, art, scroll, saver.x) }
  screen = once { FadedScreen.new(self, :red_field, art, white_frames: RED_FIELD_WHITE_FRAMES) }
  screen.step
end
```

`once { ... }` is a verb: its block is setup code, run as real Ruby the first time the build reaches
that line, inside the scene, so what the block declares (a screen, sprites, routines) belongs to
the scene as it does today. Every pass after gets the same object back. A `once` is keyed by where
its block starts, line and column, so two on one line are two, and by `self`: in a method that two parts run, each part has its own. In plain Ruby, `once` is
`@once[site] ||= yield` on `self`, so it means what Ruby means, nil kept as well. A part's method
reaches it through the builder the part was handed (`game.once { ... }`), and `self` in the block
is still the part: its instance variables and its class's constants are the ones the block reads.

Decision: a verb, not a new kind of block, because the parts must be locals of the scene body
(Ruby blocks do not leak locals out, so a `setup do ... end` inside a scene would force instance
variables again) and because a verb is plain Ruby to read: it is a call with a block.

`@x ||= rhs` in per-frame code is the same thing when `@x` is nil or false as the build reaches it
and nothing else in per-frame code writes `@x`: the right side runs once, as setup code.

A `once` that changes a part setup made (`once { counter.bump }`, `once { list << 1 }`), or writes a
local, is made as the game plays (below): Ruby changes it on the pass the once first runs, so the
lines before it on that pass read it as it was (Places#changed_part compares what every object
setup's locals reach holds before and after, and each local is compared with what it held).

### A played value reached from a `once`

Ruby runs a `once` block on the pass it is first reached, and setup runs it while building. The
two give the same answer unless the block reads a played value, at any depth. Watching for the
reads cannot be made safe: Ruby's `if` asks its value nothing, a Symbol's `==` and `===` compare
by identity, and a core method written in C (`Struct#==`, `Array#include?`) reads the fields of
an object it was handed with no call on it. So the rule is **reachability**, decided before the
block runs (Once#played_reach): the once runs while building only where nothing it can reach is
played. What it can reach is every local, instance variable of `self`, constant, global and class
variable its tree names, and what each holds; `self` where it names `self` and `self` is a part;
and every object those reach at any depth: a part's fields, a Struct's members, an Array's or
Hash's items, a Module's own instance variables, the locals a Proc was made with (Places#reach).
Where `self` is the builder, which holds every instance variable of the game block, it is never
followed: only the instance variables its tree names count, since no other code reads them by
name, and each is followed into what it holds. A call that finds a place, a constant or an object
by a name or a value given (`send`, `instance_variable_get`, `eval`, `const_get`, `ObjectSpace`)
makes it played at once.

While the block runs, each method and block of a game file it enters is held to the same rule by
its own tree (RubyCompiler::SetupWatch, a TracePoint that skips VBlank's own methods): a played
local or a played field of its `self` it names, and what the locals, fields, constants, globals
and class variables it names hold. A method of VBlank's that the block reaches through `super`
or a verb is not looked at: VBlank's code reads no place of the game's, and where it calls back
into the game's own code, that code is a frame of a game file and is held to the rule.
A verb of the builder or a handle's method that answers a value the game works out (`pressed(:a)`)
makes it played too.

The rule asks what the block could read, never what it does read: a once that reaches a played
place and never looks at it is made as the game plays as well, which costs a flag and a test on
every pass and is never a wrong answer. What the block can reach is also what it is held to for
changes (Places#changed_part), and what is put back when the build starts again.

If the block reaches a played value, that `once` is **made as the game plays**, and the build runs
again from the start with that `once`, by its key, marked so. Starting again is what undoes the
half-run block: the sprites, screens and routines it declared before the signal, and anything it
changed on setup's objects, are gone with the build they were made in, so no verb needs a way to
take a declaration back. In the build that follows, the block is not run while building. The first
pass that reaches the line runs the block as written as per-frame code, whatever it holds, and a
flag remembers it ran. Its verbs keep their meaning there as anywhere in per-frame code: a declaring
verb (`sprite`, `screen`) declares while building, and a verb the game may not call in per-frame
code is refused, naming the verb. The build warns, naming the line and why
(IR::Guardrails::Checks::OnceMadeAsPlayed). Its answer is kept in a variable where it is a number,
a flag or a state, and is the object
itself where it is known (a part, nil); a once reached at two places that gives a part at one and
another answer at the other is refused for now. A `return`, `break` or `next` out of the block is
refused for now, since Ruby then keeps no answer and runs the block again on the next pass.

`@x ||= rhs` made as the game plays keeps its answer the same way, and nothing else may read `@x`:
Ruby reads nil there on the passes before, and nil in a place is a choice not built yet. Its answer
must be a number or a state, which Ruby takes as true.

Places are found as the walk goes, so a `once` may run before a place it reaches is known to be
played. When the walk ends with played places that a `once` run earlier did not see, the
build runs again from the start, with the played places carried in by their paths, until no new
place appears. Setup is plain Ruby and runs the same way each time. Today's rewrite already builds a
game again when game code read an instance variable before changing it, so this is no new cost in
kind. The start of a played value is never read silently.

### Parts made as the game plays: making sites

Every `new` of a class with instance variables or fields, and every `dup`, `clone` and `Data#with`,
reached in per-frame code is a **making site**, whatever its arguments, except inside `once` and a
make-once `||=`. Ruby makes a new object each time the line runs, and so does the game.

Each site has a **room**: a fixed number of objects of its class, set aside before the game
starts. A reference to one is its slot in the room. An object no place outlives the pass with (a
`Vec` made by `pos + vel + wind` and dropped once the sum is kept) gives its slot back when the
pass ends. An object kept in a place that outlives the pass keeps its slot until no place holds it,
which the game counts for that site's objects only. The room is the most the build can see live at
once: the objects one pass makes where every loop is known; otherwise the site's setting,
`VBlank.game ..., rooms: { Vec => 16 }`, or a default of 8. A site with no room the build could see
warns, naming the room and what it costs in memory. Making an object in a full room stops the game
in plain words, naming the class and the room, as a full Array does.

An object whose fields only `initialize` sets, and that nothing asks `equal?` or `object_id` of (a
frozen Struct, a Data, most value classes such as `Vec`), is kept by value instead: its fields
travel with it, and it needs no room and no counting.

So `spots << Spot.new(1, 2)` eight times holds eight Spots, `@point = Point.new(1, 1)` sets a new
point, and `pos = pos + vel + wind` builds, as Ruby says.

**Built so far: objects kept by value** (RubyCompiler::Making, Kinds::Made, Kinds::MadeVariable).
A making site's object is never a real Ruby object while the walk holds it: it is its fields, each
known or played. `new` of a Struct or a Data sets the members from the arguments as Ruby's own
`initialize` does (positional or keyword); `new` of a game's class walks its `initialize` with the
object as `self`; `dup`, `clone` and Data's `with` copy the fields there are now. A local of the
pass holds the object as it is, each played field taken as Ruby worked it out (Order); a place that
outlives the pass, or a local a played test or loop writes, holds a variable for each field, so
`pos = pos + vel` and `pos = Vec.new(pos.y, pos.x)` cost what the same lines written with a number
per field cost on the Advance (test/lowering/gba/vblank/ruby_compiler/test_made_objects_cost.rb). A
place setup left holding a real object of a game's own class starts from that object's fields, and
the object is that place's start (Places#kept_start).

Kept by value is exact only while nothing can tell an object from an equal copy, so the rule is
safe by construction, not found case by case:

- Only `initialize` sets a field, and only where it began: a write after the object is made makes
  its site's objects slots of a room instead (below), and a write inside a played test or loop of
  its `initialize` is refused for now.
- `equal?`, `object_id`, `__id__` and `hash` on a made object are refused; `==` of a Struct or Data
  compares members, and a game's own `==` is walked.
- A made object handed to a verb, a core method, a setup Array or a written-out Array is refused,
  so no real Ruby code ever holds one; a game's own method is walked with it.
- A setup object that a place keeps by value, changed through another name (`spawn.x += 1` where
  `pos` started as the same object), is refused whichever line the walk meets first, since Ruby
  would show the change through the place too.

**A once made as the game plays that gives a new object** keeps that one object: its fields are
variables of their own, written on the pass the once runs, and the game may change it after. Every
name for it is the one object, so `equal?` on it is known. It is a room of one, made by the once's
flag rather than counted. The object must be held by nothing else when the once gives it (a local
or a field holding it too is refused), and keeping it in another place is refused for now.

**Built so far: rooms the build can see** (Making#room_slot!, Kinds::HeldObject). A site whose
objects have a field written after they are made (`v.x = 3`, a `bump` changing `@count`) is found
as the walk goes: the first such write stops the build (Making::ChangedAfterMade), and the game is
built again from the start with that site marked, as a `once` made as the game plays is. A place
that held objects of several sites (a local given one under a test) passes on each site it was
given, so a change through it marks them all. In the build after, each time the walk meets the
site is a slot of the site's room: a variable for each field, set where the object is made. Every
name for it is that one object, so a change through one name shows through every other, and
`equal?` is known (one slot is never an object kept by value). A local of the pass given the
object under a test holds that one object; given another, it would be a choice, refused for now.

This is the room the design asks for wherever the build sees every slot: an object no place
outlives the pass with is gone when the pass ends, and the next pass makes it again in the same
slot. Where one slot could hold two of a site's objects at once (a place that lasts past the pass
holds one, a local of the pass is given a second, or the site is in a loop the game runs or a
verb's block, where every round is the same slot), the build stops (Making::NeedsRoom) and starts
again with the class in a room of many slots, below.

**Built so far: the room of many slots** (RubyCompiler::ObjectRoom, Kinds::ObjectReference,
Kinds::RoomField). Decisions, each the one easiest to undo:

- **One room per class, not per site.** A place given objects of two lines (`@ball` made in setup
  and again by a reset line) then holds a number into one room. A class whose objects need one is
  noted by its name and carried into every later build, as a site whose objects change is; from
  then on every object of the class is a slot, made anywhere. A class with no name is refused.
- **What sends a class there**: an object of a room the build can see given to a place that lasts
  past the pass, or to a local that held another; one made in a loop the game runs or a verb's
  block; a change to the fields of an object setup made that a place kept by value; another object
  setup made given to such a place, or to a local the game sets under a test; and `equal?` asked
  of objects kept by value, which a room answers exactly.
- **The size** is the game's setting, `VBlank.game ..., rooms: { Ball => 16 }` (Settings#rooms,
  kept by the class's name), or 8. A room whose size the game did not give warns once, naming the
  class, the size, the memory it takes and the setting
  (IR::Guardrails::Checks::ObjectRoomGuessed).
- **The room** is a list for each field (a number or a fraction a word, a flag or a state a byte),
  a list of holders and a list of the pass each slot was last made or let go of in, all set aside
  before the game starts, and a pass number that goes up at the top of each pass of the
  `game_loop`. An object is the number of its slot; every name for it holds that number, so a
  change through one shows through all, and `equal?` is a test of two numbers. A number read from
  a place is taken as Ruby took it (Order), so `old = @ball; @ball = Ball.new; old.move(1)` moves
  the old ball.
- **Holders are counted** for the places that last past the pass (a local or a field of setup's,
  an instance variable of a part or of the game block): a write holds the new slot once more and
  lets go of the old. A local of the pass is not counted, since it is gone when the pass ends. So
  a slot is free when nothing counted holds it and it was not made or let go of in this pass,
  which a local may still read. Making an object looks through the slots for a free one; where
  none is free, the game stops naming the line, the room's size and the setting
  (ObjectRoom#take_slot!). Ruby would have freed some of them; a game that makes many objects in
  one pass and drops them needs a room as big as that pass makes, and so does a loop that gives a
  kept place a new object on every round (`while i < 10; @b = Ball.new(i)`). The stop says so: an
  object made or let go of in a pass keeps its place until the pass ends. Freeing a slot at once
  where the walk proves no local of the pass, nor a value the walk holds for later, can hold it is
  not built.
- **Objects setup made** of such a class each have a slot of their own from power-on, their fields
  set before the game starts (ObjectRoom#pinned_slot). Every name that reaches one, a place the game
  changes or one it never changes, reaches that slot (Making#slot_of_setup_object), so
  `ball = Ball.new; @ball = ball` agrees with Ruby whichever name changes it. Each place the game
  counts that starts holding it is one of its holders from power-on
  (ObjectRoom#counted_start_slot), so its slot is freed as any is once they let go. Where the walk
  reads it through a name the game never changes (a setup local, a field of setup's, a constant),
  no count knows when that name lets go, so the slot is held for the whole game
  (ObjectRoom#held_start_slot); the stop says that too. A `once` that can reach one is made as the
  game plays (Places#played_in), since the slot holds its fields now.
- **The first holder of a new object** set in the lines that run once each time it is made (no
  test or loop the game makes between) sets the slot's holders to one, since a slot found free
  holds nothing, rather than adding one.
- **A field of an object in a room can hold another object**, of its own class or another
  (ObjectRoom#write_object): the number of the held object's slot, in a list of the holder's room.
  The held class needs a room as well, so a class whose objects such a field holds gets one
  (ObjectRoom#refuse_object_outside_room!), small values among them. The field is one of the held object's
  holders, as a place that lasts past the pass is: a write of it holds the new object, then lets go
  of the old. `dup` and `clone` copy the number, so the copy holds the same object and counts as
  a holder of it. A field holds objects of one class. An object setup left in a field of another has a
  slot of its own from power-on, held by that field, and an object may hold itself.
- **A freed object lets go of what it holds when its slot is taken again**
  (ObjectRoom#let_go_of_freed_fields!), not when it is let go of: a local of the pass may still
  hold it, or a later line of the pass put it back in a place. By the time its slot is taken, nothing
  held it when the pass began, so no local of the pass can have reached what it holds, and that is
  free at once where nothing else holds it. So a chain is let go of a link at a time, with no
  recursion and no long walk in one pass. A room found full first has every freed object
  of the rooms that can hold its objects, through any number of fields, let go of what it holds,
  round after round until a round frees nothing (RoomSearch#let_go_of_freed!, at most one round
  for each slot and one more), and then looks for a slot again. A game with no object in a field
  has none of this.
- **Decision E**: objects that hold each other in a loop keep their slots when nothing else holds them,
  where Ruby's collector would free them. When a room is full, and not before, the game looks for
  such a loop among the objects that can hold the room's (RoomSearch#find_loop!): it takes each
  field's hold off what it holds, so what is left with a holder is held by a place, marks what those
  and the objects of this pass reach, and what is left unreached is held by a loop alone. The stop
  then says that objects that hold each other in a loop keep places in the room, and names each field
  of the loop and the class it holds. Where the game still reaches every object, the stop names no
  loop.
- **`||=` and `&&=`** on a field or a place that holds a number, a state or an object are decided while
  building, since it is never nil or false; on true or false they are refused.
- **`==`, `eql?` and `===` of a Struct that holds objects** ask each member as Ruby's Struct does, and
  only where those before it were equal: whether the two are one
  object, then the member's own method where the game wrote one. A Struct that can hold another of its
  own class is refused, since the walk writes the comparison out and Ruby's goes to any depth.
- **A place that keeps a value by value can start as one holding another object** (`@pair =
  Pair.new(ball, 1)`): the object is kept by value in it, or is its slot where its class has a room,
  and the place counts as a holder of it (Kinds::MadeVariable.started). One that holds itself needs a
  room.

Still refused, each in plain words: a field that holds nil, and a place
that starts as nil (a choice with nil); a `once` made as the game plays that gives an object of a
room; a place or a field given objects of two classes; an object of a room in a written-out Array; an object
kept, or handed to a method, by its own `initialize` (`@me = self`); more objects setup made of one class than its room
holds; `object_id` and `hash` of a made object; a game whose per-frame code is outside a
`game_loop`, which has no pass number, and a second `game_loop` in a game with a room, which would
count passes of its own (a `game_loop` inside per-frame code is refused by the walk already);
`start_over` and `keep part:` in a game with a room, since putting a part back would have to put
back each slot's fields and holders with the places that hold them; a block given to `on_tick` as
per-frame code (the walk refuses it whatever it holds), and one given in setup, or a background's
bend, that uses an object of a room or calls a routine that does: it runs between any two lines of
the game, in the middle of a step of a room's too (PerFrameVerbs#refuse_rooms_between_lines!). An `every` or an
`after` block runs where it is written, inside the pass, so a local of the pass it reads holds its
object as it does anywhere else.

What a slot costs on the Advance is pinned in
test/lowering/gba/vblank/ruby_compiler/test_made_objects_cost.rb: with its fields made from numbers
the game works out, what the same fields by hand cost; a field made from a number written in the
game is set where the object is made, where a number by hand stays known until written, a gap to
mend. A parameter a method is given is a copy the build leaves out where the method reads it before
the number it was given from can change (Builder#parameter_copy_variable, IR::UnneededCopies), so
`initialize` costs nothing past a number by hand.
A field of an object in a room costs what the same field kept by hand in a list of numbers costs;
the room costs a search where an object is made, the full-room stop, and the holder counts where a
place is given one, against a list by hand that takes its next item and cannot know whether
something still holds it (KEPT_OBJECT_ROOM there), and one addition a pass. A field of a held object,
read or changed through its holder (`@ship.trail.x += 1`), costs what the same two lists by hand
cost. Giving a field another object costs its counts past a list by hand (HELD_FIELD_COUNTS), and
making an object that holds one costs its room (HOLDER_MADE).

Objects a game keeps in a setup Array are the collections' work, and not built yet (see "Built so
far: Arrays of numbers that setup made").

Today's front end's refusal of a part made under `plan unless @planned` (Uses#once_guard_flag)
stays: the compiler refuses that shape too, for the flag that starts as nil, and the instance
variable that holds the part starts as nil too (a choice with nil).

### Several known objects in one place

A played place that holds one of several objects (a Struct made under an `if`, two parts kept in
one name, `pick = big ? sprite_a : sprite_b`) is a **choice**: a small number saying which. A call
on it is a `case` over the objects, each arm compiled with that object known. nil is one of the
choices, so `@point` read before the routine that sets it gives Ruby's `NoMethodError` as a stop,
on the pass it happens. A choice among the things of one Array (`@target = enemies[i]`) is an index
into that Array, one arm whatever the count, since the things share a class.

## The kinds of value

| Kind | On the console | Notes |
|---|---|---|
| Integer | 32-bit signed (`IR::Int32`) | Past 2**31 it wraps, on every lowering alike; Ruby makes a Bignum. The interpreter can be told to stop on a wrap, for a test that wants to know |
| Float | a fraction, fixed point | Precision is the fraction's, not a double's: the one other named difference from Ruby |
| true, false | a flag | |
| nil | a flag or a choice member | |
| Symbol | a state: a number per name | Compared with `==`, called with `call`; `:"level#{n}"` is a state worked out from a number, matched against the routines declared |
| Mixed (a place given values of two kinds) | a **tagged value**: a number and a byte saying its kind | `alive = hp` after `alive = true`; `[0, 1.5]`; `Array.new(8)` of nils. Every operation checks the tag, as Ruby does. Kept in a place, it warns as a cost; a tagged answer used at once (`lives.nonzero? \|\| 1`) is a test and costs nothing more |
| Part, Struct, Data | a setup object, or a making site's object; its played fields are console variables | Methods walked; `<=>` and `Comparable` compiled |
| Choice | a number over known objects, or an index into one Array | See above |
| Array of numbers | a list with room | Room below |
| Array of Arrays | a list of lists | Rows of one known size are one block of memory |
| Array of Structs, or of parts | a pool | As today, with Ruby's order of a walk while it changes; an Array of a game class's objects is a pool of their played fields |
| Hash | keyed slots, with room for keys added | Known keys are slots; a played key is looked up |
| String | known text, or played text with a room | Drawn, compared, padded, formatted, logged; see below |
| Range | known, or two played ends | |
| Proc, lambda, Method | known; its body walked where it is called | |
| Enumerator | a known collection and a played position | `steps.next` in a loop the game runs |
| table | as today | |

**Room.** A console sets memory aside before the game starts, so every played collection has a
room. It is, in order: the `capacity:` the game gave; the most items the build can see the
collection hold (its start, and what known loops add); otherwise the `rooms:` setting for that line,
or a default of 16 with a warning naming it. A copy (`sort`, `map`, `select`, `dup`, `first(2)`,
`uniq`, `+`) has a scratch room the size of its source's. Growing past a room stops the game in
plain words. The build has no range analysis, so `Array.new(n, 0)` and `(0...n).map` with a played
`n` take the setting or the default.

**`capacity:`, `width:` and `fast:` in setup.** Setup is real Ruby, and Ruby's `Array.new` refuses
these keywords. While a game builds on the compiler, `Array.new` takes them: VBlank prepends a
method to `Array.new` that, on a thread that is building, takes the three keywords off, makes Ruby's
Array, and keeps the settings in a table keyed by that Array. A call without them is Ruby's own, so
a gem sees no change; a call with them would have raised in Ruby, so nothing that worked changes.

**Built so far: Arrays of numbers that setup made** (RubyCompiler::ArrayRoom, ArrayCalls,
ArraySettings). An Array of whole numbers or of fractions that setup made and per-frame code changes,
reached by a local of setup, a part's or the game block's instance variable, or a known place in
another Array, is a list in memory. Decisions, each the one easiest to undo:

- **Which Arrays change** is found as places are: the first changing call on an Array keys it by its
  path (Places::ArrayKey), and the game is built again knowing it. Every name the walk meets the Array
  by gives one ArrayRoom, so an alias shows every change and `equal?` is known.
- **The size** is known while building where per-frame code only gives items new values
  (Places::ArraySizeKey marks one whose size changes): `size` is a number in the code and a known place
  has no check.
- **The kind** is what setup's items are. An Array setup left empty takes the kind of the first item
  the game gives it (Places::ArrayKindKey): until a build has met that line the Array is walked as the
  empty one it is, and one nothing is ever added to stays so.
- **Flags and Symbols** are a kind of item as well (ArrayRoom::NAMED_KINDS): `true` and `false` are 0 and 1, and a
  Symbol is the number the game gave its name, a byte each. A read gives back the test or the Symbol
  (a State, whose names are any the game gives, since a later write may add one), and a read past the
  end is nil as it is for a table (ArrayRoom#nil_in_item?). One Array holds one kind, and nil beside
  them is refused, as is `sum`, `min` and `max` of them, where Ruby stops with an error the console
  cannot say. An Array of them in a place that holds several Arrays (ArrayPool) keeps a word each, the
  pool's own width. A save record keeps an Array of numbers, fractions, flags or Symbols as its list (`keep taken`), where the game does not change its size and it holds no nil.
- **The room** is `capacity:`, else what setup left in the Array where nothing adds to it, else 16
  (ArrayRoom::DEFAULT_ROOM, which has no source yet) with a warning naming it
  (IR::Guardrails::Checks::ArrayRoomGuessed). A setting by line (`rooms:`) is not built. An item past
  the room stops the game, in the words a full list stops with.
- **`capacity:`, `width:` and `fast:`** reach `Array.new` in setup and in a `once` run while building.
- **Methods**: `[]`, `[]=`, `+=` on an item and its relatives, `size`, `length`, `empty?`, `first`,
  `last`, `<<`, `push`, `append` (one item), `pop`, `shift`, `clear`, `each`, `each_with_index`, `sum`,
  `min`, `max`, `include?`, `equal?` and the questions every object answers. The questions that walk, `find`, `any?`, `all?`,
`none?`, `one?`, `count`, `min_by`, `max_by`, `find_index` and `index`, are written out as the `each` a person
would write (ArrayWalks) and leave at the first item that decides the answer, on an Array, a flag or Symbol Array, an
Array of objects and a Range of numbers alike. `delete(x)` takes every equal item out and gives the item or nil
(ArrayReorders#delete_equal_items). `==` and `!=` of two Arrays the game changes, or of one and an Array of whole
numbers, ask the sizes and then each pair, leaving at the first that differs (ArrayCalls#arrays_equal). `each_slice(n)`
of an Array whose size the build knows, with a whole number of slices and a block that takes `n` names, is a counted
walk (Loops#slices_walk). `tally` is refused in plain words: the Hash it makes has keys the game works out. `each` goes by index and
  asks the size again on every round where the block may change it, as Ruby's does; where every line
  of the block is proven to leave it alone, it is a counted loop.
- **A place** the game works out is checked: a negative one counts from the end. A loop's number below
  the size, a mask and a remainder of a known number are proven in the Array and need no check
  (PerFrameVerbs#place_below), which is read from the value's tree and no analysis of ranges.
- **Where Ruby gives nil** (a read past the end, `pop`, `shift`, `first`, `max` of an empty Array used
  for what it gives) the game stops on that pass in plain words, since a number or nil in one place is
  a choice not built yet. A test of such an answer for nil (`while (x = queue.shift)`, `xs[i].nil?`,
  `if xs[i]`) is refused while building. A `pop` or `shift` nothing reads the answer of does nothing on
  an empty Array. A write at the size or past it, which makes an Array longer in Ruby, stops the game
  too.
- **`&&`, `||`, `and`, `or` and a `when`'s second test** whose right side does something (a check, a
  change of a number, a write of a local, a `break`, `next` or `return`) are a branch the game takes
  (Branches#joined_test), so `i < q.size && q[i] == 3` reads the item only where Ruby does. On a line of
  their own they are the `if` or `unless` they mean.
- **A method's answer nothing reads** is not worked out: its last line may be an `if` with no `else`
  or a `q.shift`. A writer's answer is read by nothing, since Ruby gives what was assigned.
- **An Array, a Hash or a Set that holds one the game changes, or an object**, is Ruby's own with setup's
  contents, so a `when` that compares it with another is refused, and an Array of Arrays the game changes
  is handed to no verb.
- **`width:`** narrower than a word on an Array of fractions is refused: a fraction fills a word.

Refused for now, each in plain words: an Array made in per-frame code and then changed; a name or a
field given another Array; items of two kinds, flags, Symbols, nil, objects; an Array never changed,
read at a place the game works out (a table); every other Array method; `for` over one; an Array
handed to a verb; one held only by a constant; `start_over` and `keep part:` in a game that changes one;
and a block that runs between two lines of the game that uses one.

What they cost on the Advance is pinned in test/lowering/gba/vblank/ruby_compiler/test_arrays_cost.rb:
what a list by hand costs at a known or proven place, for `+=` on an item, `sum` and `push`. A checked
place and a walked item cost more, each a gap named there.

**Played text** is known pieces, played numbers and played characters, with a room (the most
characters the build can see: a 32-bit number is at most 11; otherwise the setting or a default). It
answers `size`, `+`, `<<`, `*` by a known count, `==`, `center`, `ljust`, `rjust`, `upcase`,
`downcase`, `to_s`, `to_i`, `format` and `String#%` with `%d`, `%s`, `%x` and their widths and
padding, and drawing and logging. A String method with no meaning on the console's text
(`encode`, `unpack1`, a Regexp) on played text is refused.

**Built** (PlayedText, PlayedTexts, TextRoom): played text is a list of character codes, a byte each, made again where
its line runs, as Ruby makes a String. `"HP #{hp}"`, `hp.to_s` (and `to_s(2)`, `to_s(8)`, `to_s(16)`), `+` of words
and text, and `format` or `String#%` of played numbers make it. A number is its digits, with a sign first where it is
below 0, so the words after it move as it grows, as Ruby's do. It answers `size`, `length`, `empty?`, `+`, `<<`, `*` by
a number written out, `==`, `!=`, `===`, `upcase`, `downcase`, `center`, `ljust` and `rjust` by a width and a pad of one
letter written out, `to_i`, `getbyte`, `sum`, `dup` and `to_s`, and `draw_text` draws it as a list of codes.
`format` takes `%d %i %s %x %X %o %b %%`, the flags `-`, `0`, `+` and a space, and a width.

- **The room is counted by the build.** A whole number is at most 11 characters (a sign and ten digits), a piece of
  words is its length, `<<` adds what it is given. No push checks that the room is full. A `<<` on text made outside
  the loop it is in, or in a loop whose rounds only the game can tell, is refused, since that would break the count.
- **Where Ruby gives nil** (`getbyte` past the end) or writes something no digits here do (`%x` of a number below 0,
  which Ruby writes as `..f`) the game stops on that pass in plain words.
- **`digits:` keeps the old room.** `draw_text "HP #{hp}", 8, 8, :white, digits: 3` draws the words as the old front end
  does (DSL::TextWithNumbers): each number right-aligned in a room of 3, so the words after it stay put. It is only
  that, a room the game asked for, and it takes only words written in the call. A tiled screen keeps it too, with 4 as
  the default, since each digit there is a sprite of its own. Without `digits:` on a painted screen, the words are
  spaced as Ruby spaces them: `"HP #{hp}!"` is "HP 5!" and "HP 15!". **A game that drew `"HP #{hp}"` on the compiler
  before and relied on the 4-digit room now gets Ruby's spacing, and adds `digits: 4` to keep the old one.**
- **Costs.** Building a line of words and a number is a few hundred instructions a pass; a format of two numbers in
  widths is about twice that (test_played_text_cost.rb). A text that can hold more than 40 characters warns
  (IR::Guardrails::Checks::PlayedTextLarge). Drawing played text is the real cost: `draw_text` of a list of codes
  (DSL::ListText) takes several times what `draw_number` takes for the same digits. The test pins the gap.
- **Still refused**, each in plain words: a fraction in words (Ruby's `0.5` text), a width, count or pad the game works
  out, a base other than 2, 8, 10 or 16, a letter past ASCII, `%c`, a precision, a text kept in a place that outlives the
  pass or one of several (a test picking between two texts), an Array of played texts, played text handed to a verb
  other than `draw_text`, `call :"level#{level}"` (a Symbol made from text), and every String method with no meaning on the console (`encode`, `unpack1`, a Regexp). On a tiled screen the words are the
  sprites' room, so a String method on them is refused as it was.

## The prelude: Ruby's core, written in Ruby

Ruby's core methods on played values are written once, as plain Ruby, in
`lib/vblank/ruby_compiler/prelude/` (`Integer#gcd`, `Array#rotate!`, `Enumerable#tally`,
`String#center`), and compiled like game code wherever a game calls them. A few that need the
console's own instructions (`+`, `<<`, `divmod`, a list's `<<`) are primitives the compiler emits
directly. Decision: Ruby, not a table of IR emitters, because "most Ruby works" then grows by
writing Ruby that `test/ruby_answers.rb` checks against Ruby itself, and every lowering gets each
method for nothing. A core method neither in the prelude nor a primitive is refused by name until
someone writes it, which is a line of Ruby, not a change to the compiler.

### Fast paths come from what games write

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

## Costs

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
a verb where VBlank has one for the job. The same shape covers every refusal but a constant outside the subset, which keeps today's words (above): a
value of a class outside the subset, `eval` and its relatives, `system`, backticks, `exec`, `fork`,
`spawn`, `require` and `load` in per-frame code, a method with no Ruby source outside the core,
a method made by a string `eval`, `method_missing` and `respond_to_missing?` reached with a played
name, `define_method`, `class_eval`, `Struct.new`, `Class.new`, `alias` and `undef` in per-frame
code (making a class while the game plays), `BEGIN` and `END`, Ruby's own globals, reflection with
a played name, flip-flops, and a core method the prelude does not have yet. The class is
`RubyCompiler::Refused`, a `BuildError`.

## The debug log

`puts hp`, `p hp` and `print "x=#{x}"` in per-frame code write a line to the game's debug log,
with the frame it was written on. In setup code they print while building, as Ruby does.

Each line is kept on the console as a number for its line of source and the played numbers in it,
never as text: the text is made on the computer reading the log, by Ruby's own `to_s` and
`inspect`, so it matches Ruby's output exactly and costs the console a few words a line.

| Where it plays | Where the log goes |
|---|---|
| Interpreter | `interpreter.log`, a list of lines with their frames; a test reads it |
| C, JavaScript and Ruby builds | standard error, and the same list for a test; the browser's console on a web page |
| Each console, in its emulator | a ring in the cartridge's memory, read back each frame by the console's reader (the same seam `Verifier` uses); on the Advance, also mGBA's debug port when it is there |
| `vblank run` | below the window, as it plays |

A full ring drops the oldest line and counts what it dropped. `VBlank.game ..., debug_log: false`
leaves every `puts` out of the cartridge, for a shipped build, and the build says how many it left
out. The log is a new IR kind (`log`), added by the epic's fifth task; it goes in the conformance
fixture and every lowering learns it.

## The shortcuts, and turning each off

The compiler takes a shortcut wherever it can prove one: it works an answer out while building, drops a test it knows
cannot fail, keeps a part by value, makes an Array a table. Each is one entry of `RubyCompiler::Shortcuts` (the list is
a comment on that class and is read from it by its tests). Off, a shortcut builds the plain form, which is right with no
proof. One object holds the switches, and the compiler asks it (`shortcuts.proved(:name) { proof }`), so no flag is
spread through the code.

| shortcut | off, the build does this instead |
|---|---|
| `branches_not_taken` | walks both sides of a test on a known value |
| `not_nil` | tests a value that may be nil at each use |
| `class_narrowing` | branches on each object a place may hold |
| `parts_by_value` | gives every object a slot in its class's room |
| `known_once_part` | makes a `once` part as the game plays, behind a flag |
| `array_tables` | keeps an Array no line changes as a list the game keeps |
| `row_reuse` | gives every Array made a row of its own |
| `copies_left_out` | copies a played value where Ruby read it |
| `copies_dropped` | keeps every variable the compiler made, none sharing a slot |
| `narrow_tables` | keeps every table entry as a signed word |
| `place_checks` | tests a place against the Array's size before use |
| `loop_places` | tests a read at a `repeat`'s number like any place |
| `replaced_arrays` | gives an Array a name is given in place of another a row that no variable holds, found as the game plays |
| `item_against_variable` | keeps a flag for nil on an Array item read only to be compared with a variable's number |
| `floors_of_nonnegatives` | keeps the remainder taken off before every divide of a played number |
| `sizes_in_flow` | checks at every push that the Array is not full, at every read of an end that it is not empty, and at every place that it is in the Array, even where the lines above answered it (`IR::KnownSizes`, which only leaves a check out and changes nothing else) |

Not switchable, since a kind must be known to build at all: a literal, Symbol, constant or part of setup is the real
Ruby object (`literals_are_known`); a core method on known values has one answer (`known_answers`); a value's kind
decides how wide it is kept (`kinds_decide_widths`); and a loop over a known count is written out
(`known_loops_written_out`).

`VBLANK_PLAIN` names the shortcuts that are off: a comma list of names, or `1` for every shortcut whose plain form builds
all the tests' games. `rake test:compiler PLAIN=1` runs the written tests that way, and `PLAIN=name,name` turns off
those alone. It is run by hand, not in the suite, and leaves out the cost tests, which hold what the shortcuts build.
A test that holds what one shortcut builds (the variables a call keeps, a table's width) skips itself with
`skip_when_shortcut_is_off`.

### What off does not build

These shortcuts are left on by `PLAIN=1`, since their plain form does not build every game. Each is a finding, in the
`limit` of its entry, and still turns off by name:

- `branches_not_taken`: a side the known test rules out may hold code that cannot build there.
- `not_nil`, `class_narrowing`, `place_checks`: a value that may be nil is refused where a call needs a number or one
  class, and Ruby's own test would have ruled it out.
- `parts_by_value`: a room holds numbers, flags, Symbols and objects, not an Array, a String or the game.
- `known_once_part`: the part made as the game plays is held the same way.
- `array_tables`: `values_at`, `for`, nil items and Strings are built only as tables.
- `copies_left_out`: a verb that follows a number refuses a copy.

### Planted faults

`test_shortcuts_off.rb` holds one planted fault for each shortcut: a `Shortcuts` subclass (`PlantedProof`) whose `proved` gives
a wrong answer to one name while it is on. A game is played four ways: right with all on, the fault is seen, the fault is
gone with that switch off, and right with every switch off. The fault lives in the test and never in a shipped path.
The table width fault is read from the IR table nodes, since the interpreter does not narrow table entries.

## Every Prism node is decided

The compiler keeps a table with one row for each node class of the Prism that VBlank loads
(`Prism::Node`'s subclasses, read at load; Prism 1.9.0's `config.yml` lists 151 and Ruby 4.0's
loaded Prism has 152). Each row has two marks, one for per-frame code and one for setup: compiled,
runs as Ruby, or refused with the one error. A test fails on a node class with no row, so a new
Prism with a new kind fails until somebody decides. Decision: the loaded classes, not a path into
the gem's install, since they are what parses the game.

Setup runs as Ruby, so in setup every row is "runs as Ruby". In per-frame code these rows are
refused (the node-table test holds `RubyCompiler::NodeTable` to this list):

- `XStringNode`, `InterpolatedXStringNode`: a command in backticks.
- `PreExecutionNode`, `PostExecutionNode`: `BEGIN` and `END`.
- `FlipFlopNode`: a flip-flop.
- `MatchLastLineNode`, `InterpolatedMatchLastLineNode`: a Regexp alone as a test.
- `UndefNode`, `AliasGlobalVariableNode`, `AliasMethodNode`, `ClassNode`, `ModuleNode`,
  `SingletonClassNode`, `DefNode`: a class or a method made while the game plays.
- `ImaginaryNode`, `RationalNode`: the console has no complex or rational numbers.
- `ErrorRecoveryNode`, `MissingNode`: code Prism could not read (Prism 2's stand-in for a syntax
  error, and Prism 1's), met only in a file changed after it was loaded.

Every other row is compiled. `BackReferenceReadNode` and `NumberedReferenceReadNode` go with
Regexp, refused on played text and known on known text.

A game's bundle resolves its own Prism, so the table holds both lines: a row for a kind one line has
and the other lacks (Prism 2 added `NoBlockParameterNode` and renamed `MissingNode` to
`ErrorRecoveryNode`) is kept, and is simply absent where the loaded Prism has no such class.

## Where it sits

`lib/vblank/ruby_compiler/`, module `VBlank::RubyCompiler`, with its front door
`ruby_compiler.rb`. It is a module of its own, not more files in `dsl/`, because what it is (a
compiler from Ruby to the IR) is not a thing a game names, and the old files there go when it is
done. Its interface is one method, `RubyCompiler.game_block(block, settings)`, the same shape as
`DSL::PlainRuby.game_block`; everything else is inside: the walk (`Walk`), the fixed point over
written places (`Places`), the kinds (`Kinds`), the constant rule (`Constants`), the effects table
(`CoreEffects`), making sites and rooms (`Sites`), the node table (`NodeTable`), the prelude, the
refusal and the cost warnings. It emits through the builder's own verbs and containers, and adds
the `stop` and `log` kinds to the IR.

## How fast it builds

Measured on this design's branch (the numbers are on the bead): on the largest examples, the
rewrite with its Prism parse is a small part of a build, the game's reading (setup run and
recording) a few times more, the IR checks about half the reading, and the console's lowering most
of the build. Prism's parse is already in C and is a small part of the rewrite. On a scratch copy
of Pokemon Pinball (which builds only part way on this commit) Prism parsed all of the game's files
in a sliver of the time spent loading and rewriting them, and the first build on a cold machine
spent far longer compiling the game's own unpacking as C than in any Ruby phase.

So Prism is not where a build spends its time, and neither is the front end on the examples. The
compiler stays in Ruby, as the framework is. Budget: on every example and every VBlank game, the
compiler's reading (its rounds of the walk, any second run of setup, and its compiling walk) takes
no longer than the rewrite's reading of the same game. The walk interprets only per-frame code, and
setup, the heavy part, runs as Ruby at Ruby's speed; `once` keeps data work (unpacking art) out of
the walk. The prototype walked the copyright screen's per-frame code, both rounds, in a few
milliseconds. If a game misses the budget, the first fixes are in Ruby: cache each method's walk by
its known inputs, and walk a round only from what the last round changed. C is on the table only
with a measurement showing the compiler is the slow part after those.

## The order of the work, and each part's answer key

1. **Opt in, refuse, and the node table** (the epic's second task). A minimal game builds on
   `plain_ruby: :compiled`; the one error; the constant rule and its `allow:`; the node-table test. Answer key: Ruby
   through `test/ruby_answers.rb`, and this page.
2. **The core** (third task): numbers, fractions, flags, states, tests, loops, jumps, errors and
   the `stop` kind on every lowering, methods, parts, Structs, Data, `once` and what it reaches, making
   sites and rooms, choices, tagged values, `CoreEffects`, the written-place fixed point, the
   prelude's number methods, `division:`. `RubyAnswers` gains a way to play each case on both front
   ends; the `refused` cases the appendix gives to this task become `agrees` cases on the compiler.
   Answer key: Ruby, then the rewrite where it agrees with Ruby; a difference is named as the
   compiler's bug or the rewrite's.
3. **Collections and costs** (fourth task): Arrays, Arrays of Arrays, pools, Hashes, text, rooms
   for collections, the prelude's collection and text methods, the cost warnings. Every example
   builds on the compiler and plays the same over a fixed tape. Answer key: Ruby; every example on
   both front ends, screen and sound compared, with the compiler on `division: :toward_zero` where
   the example divides a number that can be negative; `rake emitted:check`, with growth reported.
4. **The debug log** (fifth task), after the core: the `log` kind on every lowering.
5. **Each game** (the remaining tasks), by that game's own session, in its own repository: turn the
   setting on, remove the rewrite's workarounds (`VBlank.require_game_file` becomes
   `require_relative`; `x = (@x ||= ...)` becomes `x = once { ... }`;
   `game_variables` lines kept only for names and saves; checks that test a value's class removed),
   and play the game's tapes on both. "Plays the same" compares the compiler on
   `division: :toward_zero`, since the rewrite rounds toward zero; a game that then moves to Ruby's
   division lists the differences that follows on its own bead. Answer key: the game's tests and
   tapes, and the original.

## Appendix: PLAIN_RUBY.md's 94 cases on the compiler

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
| `case hp in Integer => n` | Ruby | 3 | | A played value's kind is known, so a class pattern is decided |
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
| `sparks.min(2)` | Warns | 4 | R | A copy |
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

### Where the compiler differs from this table (gba-0fzvl.20)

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
