# DSL reference: Game code is plain Ruby

How a game's code is written. The map of every page is `.claude/rules/dsl-reference.md`.

A game is ordinary Ruby: locals, `=` and `+=`, `if` and `case`, `&&` and `||`, loops, Arrays, Structs
and methods of its own. The verbs on the other pages (`sprite`, `draw_text`, `pressed` ...) are called
from that Ruby. One compiler (`VBlank::RubyCompiler`; why and what it is in `lib/vblank/ruby_compiler/README.md`) builds
it. **Where plain Ruby does not do what Ruby says, that is a fault in VBlank to report**, not a reason to
write the game another way.

**`PLAIN_RUBY.md` at VBlank's root is the published account of this page**, for game authors.
It is a guide for a first week: games that work, set out by what an author wants to do, and the few lines a
new author is likely to write that do not.

## What builds in a method

A method of the game's, or of a class of its own, is compiled like any other line. These build:

- `return` with a value, early or last, from inside an `if`, a `case`, `times`, `each`, `while` or
  `loop`, and a bare `return`.
- Two values back: `return a, b` and `return [a, b]`, taken apart by `left, right = edges(at)`.
  Where a method has more than one way out, each writes its Array out, or gives a field's or
  another method's, and all the items are of one kind: whole numbers, fractions, true or false,
  or Symbols.
- `next` and `break` in `times`, `each`, `while`, `until` and `loop`. A block given to a method of
  your own takes `next` with a value too.
- `yield`, `block_given?`, default and keyword arguments, splats, `for` and `unless`.
- `ensure` at the end of a method, where each of its lines sets a variable to a value written
  out or to what another variable holds, such as `@busy = false`.
- `attr_accessor` on a class of your own.
- **A method that calls itself (recursion)**, or two that call each other, as a search or a flood fill does. Each call has locals
  of its own, as in Ruby. At most 64 calls can be inside one another, the same on every console; one more stops the
  game with a message that names the line. The picture holds still while such a search thinks. To split a long one
  over passes, keep in an Array what is left to do, and do a part of it on each pass of the game loop. An object
  you pass in is shared, not copied, as in Ruby: if an inner call changes it, the outer call sees the change. A lambda's
  change to a local of the method that made it is seen there too. A method that makes a new object in each call keeps
  one for each depth: calls 20 deep need room for 20, `rooms: { Move => 20 }` on `VBlank.game`.

These do not build yet, and each is refused naming its line:

| not built | write instead |
|---|---|
| `next` or `break` in a block given to `sum` or `count` | an `each` that adds to a variable of your own |
| `break` out of a block given to your own method, under a test the game makes | let the block give its answer, and `return` on it in the method |
| `break` with a value out of an `each` over a Range or an Array, which can also end by itself | set a variable, then `break` alone |
| `return` out of a game block, such as `game_loop` or a `scene` | an `if` around the lines, or move them into a method |
| `rescue` in a method | test for the fault first, and `return` |
| any other `ensure`, and `begin` with `ensure` | write those lines last, and again before each `return` |
| `catch` and `throw` | `return` from a method |
| in a method that calls itself, an Array or a Hash the method makes and reads again after the inner call | make one Array above the game loop, with room for each depth: `@moves[(depth * 8) + n]` |
| a method that calls itself and gives back an object, an Array or a Hash, one made before included | give back a number, such as the object's place in its Array, a name, true, false or nil |
| a lambda or a proc that calls itself | a `def` that calls itself |
| a block handed to a method that calls itself as the game plays | pass a lambda and hand it on, or keep the results in an Array |
| a method that calls itself from inside the block of `once_a_frame`, `each_pass` or `inside` | make the call outside the block |
| `wait_vblank` in a method that calls itself | keep in an Array what is left to do, and do a part on each pass |
| a method that calls itself from both the game and a timer's `on_tick` | call it from one of them, and set a variable in the other |
| a method that calls itself from both the game and a `scroll_each_row` block | work the numbers out in the game loop, and read them in the block |
| `redo` | a `while` that goes round until the turn is good |

## Built now, or played later

A game file runs once, while the game is built. Code inside a game block (`game_loop`, `scene`, `func`,
`once_a_frame`, `every`, `after`, `repeat`, `each_pass`, a timer's `on_tick`, a menu `item`) is compiled
from its tree and plays every time its block does. A test on a number the game keeps becomes a branch in
the game. A test on a plain value (`if console == :gbc`) is decided while building. A test on a game
value above the loop is refused: setup runs as Ruby, which takes any object as true.

A `repeat` above the loop is played later too, in a method of an object as well: `game.repeat(5) { @x += 8 }`. A later line of setup that adds to `@x`, tests it, copies it or sets it again is refused, and the message says what to do: write `5.times { @x += 8 }` where the block needs nothing from the console, or else use `@x` only in the `game_loop`. A field that a `case` or `in` tests against `Integer` or `Float` is not checked, and a line after the `repeat` reads its old number. A number the build knows, as in `game.repeat(5) { @x = 3 }`, stays usable. A local of the game block needs neither: it is read from the console after the `repeat` (`StaleFields`, test: "a number that is no local of the game block" in `test_plain_ruby_answers.rb`).

A `func` that setup calls is played later as well. So do not freeze an object, an Array or a Hash in setup after
a `repeat`, or a call of a `func`, that changes it. The build is refused, and the message tells you about the
`freeze` to take out. That is so where the change is under a test too. An object frozen before the call stops the
game at that change, in Ruby's words (`FrozenError`).

`zip` of Arrays that setup makes and the game never changes is built, since the Array of pairs is known while
building (`numbers.zip(answers).each { |number, (x, y)| ... }`): the pairs are Ruby's own, a shorter Array gives nil
for the pairs it has no item for. `zip` of an Array the game changes is refused
(`ArrayCalls#known_array_call`, test: `test_array_zip.rb`).

Setup can make its lines in a loop, such as `Array.new(3) { |i| draw_number i, 8 + (i * 24), 8, :white }` or `names.map.with_index { |name, i| ... }`. Some lines read a number again on each frame, for example a number on the HUD of a tiled screen, or the `rate:` of a sprite. In a loop, such a line can use the number of the loop. It can also use values that the game never changes. Do not set a local in the loop from a number that the game changes, such as `n = score`. The local keeps its first value, and the line shows that value on each frame. To show the number as it changes, give the line the number itself: `draw_number score, 8, 8, :white` (`ReadingVerbs#array_new?` and `#enumerated_parts`, test: `test_reading_verbs.rb`).

A name or a value can be picked while the game runs (`flash_screen(up ? :red : :white)`,
`beep(up ? 440 : 880)`, `every(fast ? 0.5 : 1.0, :seconds)`, `leading_zeros: n > 3`), where a verb
wants one written in the program. It can be written on the line or kept in a variable first, and it
works in a `VBlank::Scene`, in a part and in your own methods. The line is built once for each name
or value the pick can be, so it costs about what an `if` that writes each one out costs, and a few
instructions more to keep the pick and test it for each one. Two or more picks on one line are built
once for each mix of them, and more than 64 is a friendly error that says how many. A number the game
works out freely (`beep(n * 10)`) has no known values, and the verb refuses it.

## Game variables

A name that game code changes is a number the game keeps. It can start as a whole number, a Float, `true`
or `false`, a symbol, `nil`, or a sum of constants. A name nothing in game code changes stays plain Ruby
and costs nothing. A symbol is a game state: `call mode` runs the routine or scene of that name.
`game_variables` names an instance variable's number, or keeps it out of a save (`saved: false`).

## A read that finds nothing

Ruby gives `nil` for an item past the end of an Array, for `pop` of an empty Array, and for a key that a
Hash does not have. A game can use that `nil` if it handles it, on the same line or a later one:
`(list[i] || 0)`, `list[i].nil?`, `if (item = list[i])`, `list[i]&.abs`, or `case list[i]` with `when nil`.
That is so where the items are numbers or `Data` objects.

If no line handles it, the game stops at the read. The message names the line and tells how to fix it:
give a value (`(list[i] || 0)`, `prices.fetch(kind, 0)`), or test first (`if i < list.size`,
`unless queue.empty?`, `if prices.key?(kind)`). A comparison such as `list[i] == 3`, a `case` with no
`when nil`, `is_a?` and `include?` do not handle it. A `pop` or `shift` with an answer that nothing uses
does not stop the game.

Some reads are different:

- Where the items are other objects (of a class of the game's, or a `Struct`), the game stops even where a
  line tests the answer. Test the index, the key or the size first.
- A letter of a String picked by a number the game works out (`word[i]`) stops the game too, except in a
  `case` with `when nil`. Test the index first.
- An Array of Symbols, of Strings, or of true and false gives `nil` as Ruby does.
- A Hash of numbers that the game changes gives `nil` for a key it lacks, as Ruby does.

## Settings of the compiler

`VBlank.game` takes `division:` (`:floor`, Ruby's, or `:toward_zero`) and `rooms:` (how many objects of a
class the game may make as it plays). A class whose objects are all made in setup needs no `rooms:`
size: its room holds them. `plain_ruby:` was removed: a game that names it gets an `ArgumentError`,
and takes the setting out.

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

Anything that seems to need a lower-level verb or VBlank's own classes is a gap in VBlank. Report it
with the line that did the wrong thing.

An Array takes `width:` and a Struct takes `narrow`, which keep their numbers in less room. Use them
only when `vblank memory` shows that the game is short of room.
