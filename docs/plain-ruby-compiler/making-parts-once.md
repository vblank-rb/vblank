# Making parts once

Part of [the plain Ruby compiler](../plain-ruby-compiler.md).

A scene body runs every frame. These three lines make each part one time:

```ruby
scene :red_field do
  screen = once { FadedScreen.new(self, :red_field, art) }
  screen.step
end
```

```
once { ... } reached
   |-- nothing the block can reach is played --> run as Ruby while building, same object every pass
   |-- the block can reach a played value    --> built again; the block runs on the first pass
                                                  that reaches it, and a flag remembers it ran
```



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

## Which part it goes back with

What a `once` or a `||=` of the game block's own makes belongs to the scene and the parts its line is in, as what a line
there declares does. `start_over :red_field` puts back the fields the game changes, of it and of every object it holds that
the same line made (Places#note_once_part). What it was handed (a constant's Struct, an object of setup's) was there
before, so it is not the scene's and the build refuses to put it back (Places#note_once_made, SetupWatch#older). A
part that lines in two scenes give is refused too, since either can be the one that makes it.

## A played value reached from a `once`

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
and class variables it names hold. A local is told by the scope that declares it, not by its name
alone: a method's parameter `n` is not the game's `n`. The trace is on the methods that OnceAllowList found the block can
call, where no other can run, and on the whole process where one may (see
[Watching setup](watching-setup.md)). A method of VBlank's that the block reaches through `super`
or a verb is not looked at: VBlank's code reads no place of the game's, and where it calls back
into the game's own code, that code is a frame of a game file and is held to the rule.
A verb of the builder or a handle's method that answers a value the game works out (`pressed(:a)`)
makes it played too. A method or block is held to the rule one time for each object setup made that
it runs on, where the values it is handed are numbers, names, nil, true or false: a once changes no
such object, and a method asked of every cell of a map would else read the whole map again at each.

Before that rule is asked, OnceAllowList reads the once and names what it may do. An `each`
of the game's own is on the list: a method handed a block may `yield` to it and ask
`block_given?`, and `enum_for` or `to_enum` of such a method, by its written name, gives what it
yields. `map`, `select`, `filter_map`, `count`, `sum` and the list's other Enumerable calls walk
that, `&.` and `then` are calls like any other, and what walks a step at a time (`next`,
`lazy`) is not on the list. Where the list cannot tell what a value is, it refuses a call on it.
It reads every line, whatever it takes a value's class to be; only the side `block_given?` does not
take is left unread. A method that calls itself before its reading ends is followed only where its
Arrays and Hashes hold what they held in the reading outside. An Enumerator that a block gives is
refused.
The `||=` of an item of a Hash has none of `yield`, `block_given?`, `enum_for` or `then`.

An item made while building is Ruby's answer only where no line can see the Hash before the `||=`
runs. So the build follows the Hash as it follows a field (RubyCompiler::KeptItems): a line that
reads the key, or the whole Hash (`size`, `keys`, a walk), on a path the `||=` is not on, and a
second `||=` that keeps another value at the key, make every `||=` of that Hash a test and a write
as the game plays. What the game cannot make as it plays (a table, an object that holds the game, a
Hash in a Hash) is then refused at its line. A Hash made in per-frame code is not followed.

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

On a tiled screen, text a once draws while the game plays is refused (Once#refuse_text_kept_by_once!). The words and numbers are sprites that the console draws again each pass, and each shows only while the test
it was written under holds. Here that test is "the once has not run", so the text shows on the first pass
alone, and only the Advance shows it: the other consoles place sprites before the wait and never do. The plain DSL does not refuse the same text under a test of the
game's own (`draw_text ... if made == 0`), which is a gate the author wrote and sees. What is refused is the
once the compiler turned into that gate without the author writing it.

`@x ||= rhs` made as the game plays keeps its answer the same way, and nothing else may read `@x`:
Ruby reads nil there on the passes before, and nil in a place is a choice not built yet. Its answer
must be a number or a state, which Ruby takes as true.

Places are found as the walk goes, so a `once` may run before a place it reaches is known to be
played. When the walk ends with played places that a `once` run earlier did not see, the
build runs again from the start, with the played places carried in by their paths, until no new
place appears. Setup is plain Ruby and runs the same way each time. Today's rewrite already builds a
game again when game code read an instance variable before changing it, so this is no new cost in
kind. The start of a played value is never read silently.

