# DSL reference: Game code is plain Ruby

How a game's code is written. The map of every page is `.claude/rules/dsl-reference.md`.

A game is ordinary Ruby: locals, `=` and `+=`, `if` and `case`, `&&` and `||`, loops, Arrays, Structs
and methods of its own. The verbs on the other pages (`sprite`, `draw_text`, `pressed` ...) are called
from that Ruby. One compiler (`VBlank::RubyCompiler`; why and what it is in `lib/vblank/ruby_compiler/README.md`) builds
it. **Where plain Ruby does not do what Ruby says, that is a fault in VBlank to report**, not a reason to
write the game another way.

**`PLAIN_RUBY.md` at the repository's root is the published account of this page**, for game authors.
It is a guide for a first week: games that work, set out by what an author wants to do, and the few lines a
new author is likely to write that do not. `test/console/gba/vblank/test_plain_ruby_guide.rb` builds every example
in it, plays the working ones, and fails if a refused one builds or says something else. A fence can name
the buttons held while its picture is made (`hold=`; the test says the form). `.claude/rules/dsl-reference.md`
says when a change edits `PLAIN_RUBY.md`.

**Every plain-Ruby form is held to Ruby's own answer** by `test/all/vblank/dsl/test_plain_ruby_answers.rb`
(runner `test/ruby_answers.rb`): each case runs as plain Ruby and as the game on every lowering, and
fails naming the case where the two differ. A new form adds a case there, and each wrong answer a
review finds becomes one: `agrees` (the names read the same), `refused` (a friendly refusal, with a key
phrase), `stops` (the game stops as it plays) or `known_gap` (wrong today, naming the open work).

## Built now, or played later

A game file runs once, while the game is built. Code inside a game block (`game_loop`, `scene`, `func`,
`once_a_frame`, `every`, `after`, `repeat`, `each_pass`, a timer's `on_tick`, a menu `item`) is compiled
from its tree and plays every time its block does. A test on a number the game keeps becomes a branch in
the game. A test on a plain value (`if console == :gbc`) is decided while building. A test on a game
value above the loop is refused: setup runs as Ruby, which takes any object as true.

`zip` of Arrays that setup makes and the game never changes is built, since the Array of pairs is known while
building (`numbers.zip(answers).each { |number, (x, y)| ... }`): the pairs are Ruby's own, a shorter Array gives nil
for the pairs it has no item for. `zip` of an Array the game changes is refused
(`ArrayCalls#known_array_call`, test: `test_array_zip.rb`).

Setup can make its lines in a loop, such as `Array.new(3) { |i| draw_number i, 8 + (i * 24), 8, :white }` or `names.map.with_index { |name, i| ... }`. Some lines read a number again on each frame, for example a number on the HUD of a tiled screen, or the `rate:` of a sprite. In a loop, such a line can use the number of the loop. It can also use values that the game never changes. Do not set a local in the loop from a number that the game changes, such as `n = score`. The local keeps its first value, and the line shows that value on each frame. To show the number as it changes, give the line the number itself: `draw_number score, 8, 8, :white` (`ReadingVerbs#array_new?` and `#enumerated_parts`, test: `test_reading_verbs.rb`).

## Game variables

A name that game code changes is a number the game keeps. It can start as a whole number, a Float, `true`
or `false`, a symbol, `nil`, or a sum of constants. A name nothing in game code changes stays plain Ruby
and costs nothing. A symbol is a game state: `call mode` runs the routine or scene of that name.
`game_variables` names an instance variable's number, or keeps it out of a save (`saved: false`).

## Settings of the compiler

`VBlank.game` takes `division:` (`:floor`, Ruby's, or `:toward_zero`) and `rooms:` (how many objects of a
class the game may make as it plays). `plain_ruby:` was removed: a game that names it gets an
`ArgumentError`, and takes the setting out.

## What is refused

The compiler refuses a line it cannot build by naming the line and what to write instead, in the words
the compiler prints. The cases are `refused` and `stops` cases in `test_plain_ruby_answers.rb` and the
files of `test/all/vblank/ruby_compiler/`. `PLAIN_RUBY.md` lists the few a new author meets first.

A walk of a Range with no end, `(n..).each`, goes on until a `break` leaves it, as in Ruby. A walk the
build works out stops being counted after `MOST_ROUNDS_OF_ENDLESS_WALK` rounds (a few seconds), and a
walk that is not left by then is refused naming its line. A `break` that gives a value out of such a
walk the game runs is refused like any (`refuse_loop_value!`): set a variable and `break` alone. A walk
from a fraction stops the game with Ruby's `can't iterate from Float (TypeError)`.

## When plain Ruby is not enough

`var :name, start` makes a game number directly. A game needs it only to keep a number narrow:
`width: :byte` or `width: :half`. Anything else that seems to need `var`, a lower-level verb or
VBlank's own classes is a gap in VBlank. Report it with the line that did the wrong thing.
