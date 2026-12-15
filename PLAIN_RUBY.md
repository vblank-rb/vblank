# Plain Ruby in a game

**Rule of thumb.** Simple Ruby works: numbers, `if`, `while` and `each` loops, Arrays of numbers, Structs, and small classes with methods. Clever Ruby often does not work: chains of `map` and `select` on an Array the game changes, text that does more than show a number the game changes, Arrays inside Arrays, Hashes that get new keys or are copied, and metaprogramming such as `eval`.

When a line cannot work, VBlank stops the build with a message. The message names the line and tells you what to write instead. A few lines build with no message and do something you do not expect.

The lists at the end of this page give each case: [Looks refused, but works](#looks-refused-but-works), [Refused](#refused), [Builds, but surprises you](#builds-but-surprises-you) and [What costs more](#what-costs-more).

## Built now, or played later

The game file runs once, while VBlank builds the game. The code inside a game block is recorded, and the console plays it every frame. A test, a sum or a loop on a number the game keeps is part of the game, and the same line on a plain Ruby value is worked out once, while building.

```ruby
screen :bitmap
size = 8 * 2               # worked out once, while building
big = true                 # a plain value: its test is decided while building
hp = 3                     # a number the game keeps
game_loop do
  hp -= 1 if pressed(:a)   # tested and changed on every pass
  clear_screen :black
  draw_rect_at 10, 10, size, size, :red if hp > 0
  draw_text "BIG", 10, 40, :white if big
  draw_text "HP #{hp}", 10, 60, :white, digits: 2
end
```

The game blocks are `game_loop`, `scene`, `func`, `once_a_frame`, `every`, `after`, `repeat`, `each_pass`, a timer's `on_tick` and a menu's `item`. `"HP #{hp}"` and `hp.to_s` put a number the game keeps into drawn text, as `draw_number` draws it.

Limits: see [Looks refused, but works › Text that works](#text-that-works).

## Game variables

A name that game code changes is a number the game keeps. A name that nothing in game code changes stays plain Ruby and costs nothing. A kept name can start as a whole number, a Float, `true` or `false`, a symbol, `nil`, or a sum of constants.

```ruby
screen :bitmap
speed = 2                  # never changed in game code: plain Ruby
x = 240 / 2                # a sum worked out while building
fall = 0.5
alive = true
mode = :title
game_loop do
  x += speed
  fall += 0.25 if alive
  alive = false if x > 200
  mode = :over unless alive
end
```

A symbol is a game state: compare it with `==`, and `call mode` runs the routine or scene of that name. Each name is its own number, so two names given one number are two numbers, and the same name in two routines is two.

Limits: see [Refused › Numbers and tests](#numbers-and-tests) and [Builds, but surprises you](#builds-but-surprises-you).

## Changing a variable

`=`, `+=`, `-=`, `*=`, `|=` and `&=` change a number the game keeps, and a name holds a value, as in Ruby. `a, b = b, a` swaps two numbers on every pass. `x ||= 2` changes only `false` or `nil`, as in Ruby, so a number, 0 too, is kept.

```ruby
screen :bitmap
hp = 5
best = 0
x = 10
game_loop do
  hp -= 1 if pressed(:a)
  best = hp if hp > best       # best keeps hp's number, not hp itself
  x += 3 if pressed(:b)
  x.clamp!(0, 100)
end
```

Numbers have these methods, as Ruby's do:

- `abs`, `clamp` and `approach`, and `abs!`, `clamp!` and `approach!`, which change the number they are called on.
- `floor`, `ceil`, `round` and `truncate` give a whole number from a fraction. `round` takes a half away from zero: -2.5 becomes -3.
- `anybits?(MASK)`, `allbits?(MASK)` and `nobits?(MASK)` test the bits of a whole number, for a number the game keeps and for a loop's index. They work on `plain_ruby: :compiled`. On `plain_ruby: :rewritten`, write `(n & MASK) != 0`, `(n & MASK) == MASK` or `(n & MASK) == 0`, which work on both.
- `succ` and `pred` add or take away 1 from a whole number, and `q, r = cell.divmod(30)` gives Ruby's answer, for negative numbers too.
- `x**2` works where the power is written in the game, from 0 to 32.

Limits: see [Refused › Numbers and tests](#numbers-and-tests).

## Tests

`if`, `elsif`, `else`, `unless`, `case`, the ternary and the trailing forms work as in Ruby. Only `nil` and `false` are false, as in Ruby, and `&&`, `||` and `!` skip the right side as Ruby does. A `case` on a number the game keeps takes numbers, symbols, ranges, comma lists and constants, and a `case` whose arms each `call` a scene is the game's scene dispatch.

```ruby
screen :bitmap
hp = 3
shown = 0
game_loop do
  hp -= 1 if pressed(:a)
  shown = hp > 0 ? 1 : 0
  case hp
  when 3 then shown += 10
  when 1..2 then shown += 20
  else shown += 30
  end
end
```

Compare a number to test it: `if hp > 0`. Limits: see [Builds, but surprises you](#builds-but-surprises-you) and [Refused › Numbers and tests](#numbers-and-tests).

## Loops

`while` and `until` on a test the game makes are loops in the game. `n.times`, `upto`, `downto`, `step`, `(a...b).each` and `for i in a...b` go round as often as Ruby says, and when a count or an end is a number the game keeps, the game counts it as it plays. `break` and `next` work in every loop, as in Ruby.

```ruby
screen :bitmap
wanted = 3
found = 0
game_loop do
  wanted += 1 if pressed(:a)
  at = 0
  found = 0
  while at < 10
    at += 1
    next if at.odd?          # skip the odd numbers
    if at * at > wanted * 4  # the first even number past the mark
      found = at
      break
    end
  end
end
```

A `loop do` runs while building, as Ruby runs it, until its `break` or `next` is under a test the game makes. From that round on, it is a loop the game runs. Limits: see [Refused › Loops and leaving a block](#loops-and-leaving-a-block) and [What costs more](#what-costs-more).

## Instance variables

A part of a game is a plain class. An instance variable that game code changes is a number the game keeps, as a local is. Game code anywhere reads that number: another routine, `attr_reader`, or a writer such as `lamp.lit = 1`.

```ruby
# A lamp whose on-or-off number the game keeps
class Lamp
  def initialize(build)
    @lit = 0
    build.func(:switch_lamp) { @lit = 1 - @lit }
  end

  attr_reader :lit
end
```

An instance variable handed another place's number (`@held = cursor.selection`, an argument, a slot `@states[0]`, or a local) holds that number, as in Ruby. If game code gives it another number (`@held = 5`, `@held += 1`), it keeps a number of its own, and the other place keeps its number. To change the other place, change it there: `cursor.selection = 5`. An instance variable that game code only reads reads the other place's number as it is at that time. A changing verb on what it holds (`@place.increase!(1)`) changes the other place, as in Ruby.

The number is named after the class and the instance variable: `lamp_lit` for `@lit` of a `Lamp`, and `score` for the game block's own `@score`. In the class body, `game_variables busy: :lamp_wait` gives the number a name of your own, and `game_variables :damage, saved: false` keeps numbers out of a save. Given to a Hash, the name starts each entry's: `game_variables ratios: :tally_ratios` makes `@ratios[:kill]` `tally_ratios_kill`.

Limits: see [Refused › Parts and instance variables](#parts-and-instance-variables) and [Builds, but surprises you](#builds-but-surprises-you).

## Parts made in game code

A `game_loop`, a scene and a `func` run every frame, so a line there that makes a part makes a new one on every pass. Keep the part with `||=`: it is made the first time the line runs, and the same part is used after, in Ruby and in the game. The right side can be any method that makes the part, however many calls down (`@field ||= Field.sprites(art)`), since Ruby runs it once and keeps what it gives back. What the right side adds to a plain Ruby Array is added once too, as Ruby does, and so is a change it makes to a number of any object (`@drains += 1` in a part made above the game loop). If no other game code changes that number, it stays a Ruby number, as it does above the game loop, so it can name a routine (`:"drain#{@drains}"`). If it gives back `nil`, Ruby runs it again on the next pass, so a part it makes that changes is refused, and so is a change it makes to a plain Ruby Array or a number. A local works too: `counter = nil` above the game loop, then `counter ||= Counter.new` in it. A part like that, or a `once`, that draws text or a number on a tiled screen is refused when the build must make it as the game plays: the text would show on the first pass only, and only on the Game Boy Advance. Draw the text in the scene's body, above `game_loop`, or in a scene class's `initialize`.

A `||=` or `once` in game code that changes an object it did not make, and fills an Array or hands a block to another object, is refused. Ruby runs it on the first pass that reaches it, and a line before it can read that object first, so the game cannot keep Ruby's order of changes. Make the part in a scene class's `initialize`, or above `game_loop`, and fill the Array or hand the block there (`@plan ||= plan` that fills a buffer, `@hooked ||= Hooked.new(hooks)` that gives `hooks` a block).

```ruby
# A ship kept with ||=: made the first time the line runs, and the same ship after
Ship = Struct.new(:x, :y)
screen :bitmap
game_loop do
  ship = (@ship ||= Ship.new(120, 80)) # made inside the loop, as a scene makes what is its own
  ship.x += 1
  clear_screen :black
  draw_rect_at ship.x, ship.y, 4, 4, :white
end
```

A scene that has sprites, backgrounds or setup of its own is a class that inherits `VBlank::Scene`. Its `initialize` runs one time, while the game is built, and what it declares (sprites, backgrounds, text) is on screen only while that scene is. Its `update` runs each frame the game calls it. An inline `scene :name do ... end` block holds only what runs each frame.

```ruby
# A ship made in the scene's initialize, which is on screen while the scene is
class ShownShip
  def initialize(build) = @sprite = build.sprite(:ship, at: [120, 80])
  def step = @sprite.move(1, 0)
end

class Play < VBlank::Scene
  def initialize = @ship = ShownShip.new(self)
  def update = @ship.step
end

screen :tiled
image(:ship, "#" => :white) { "########\n" * 8 }
play = scene Play
game_loop { play.update }
```

On the plain Ruby compiler a scene can be a class. Its `initialize` is run once, while the game is built, and what it declares belongs to that scene. Its `update` is game code. The game keeps the scene as an object and calls `update` on it: the scene that ran in a pass is the one on screen. Inside both methods the scene answers the game's verbs (`sprite`, `pressed`), so a part made with `Thing.new(self)` works as it does in a scene block.

```ruby
class Sea < VBlank::Scene
  def initialize
    @ship = ShownShip.new(self)
  end

  def update = @ship.step
end

screen :tiled
image(:ship, "#" => :white) { "########\n" * 8 }
sea = scene Sea
game_loop { sea.update }
```

`super` in a method of a part reaches the method above it in the part's class, written with arguments or with none (its own are handed on, keywords too). It is refused when it is given a block, or when the method above it is Ruby's own.

A scene block's settings go on the `scene` line, after what `initialize` is handed: `scene Sea, fast: false, loads_first: true`. They are the scene's, and `initialize` is not given them.

Limits: see [Refused › Parts and instance variables](#parts-and-instance-variables), [Builds, but surprises you](#builds-but-surprises-you) and [What costs more](#what-costs-more).

## Structs

`point.x += 1` in game code makes `x` of a Struct made above the game loop a number the game keeps. Game code reads it any way Ruby reads a Struct: `point.x`, `point[:x]`, `to_a`, `each`, `dig` or a pattern. A field keeps its own copy of a number, as in Ruby, so a later change to `score` leaves `Point.new(score, 0)` alone, and a `Data` object keeps its numbers the same way.

```ruby
# A point made from the score, which keeps the score it was given
Point = Struct.new(:x, :y)
screen :bitmap
score = 0
point = Point.new(score, 50)
game_loop do
  score += 1
  point.x += 2
  point.x, point.y = point.y, point.x if pressed(:a)   # a swap
  clear_screen :black
  draw_rect_at point.x, point.y, 2, 2, :white
end
```

Limits: see [Refused › Parts and instance variables](#parts-and-instance-variables) and [What costs more](#what-costs-more).

## Hashes

A Hash written out with keys known while building, such as `h = { a: 1, b: 2 }`, keeps one number for each key that game code changes. The numbers are named after the local and the key, `h_a` and `h_b`. A key is known while building when it is a number, a symbol or a constant written out, or the name that a Ruby loop over something written out gives, as in `SIDES.each { |side| @counters[side] += 1 }`.

```ruby
screen :bitmap
h = { a: 1, b: 2 }
m = 0
game_loop do
  h[:b] = 0 if pressed(:a)
  m = (h[:a] += 3)           # m gets the new number, as in Ruby
end
```

A Hash that game code only reads, or hands to a verb, stays a Ruby Hash, and so does one whose keys get values known while building (`options[:press] = :a`, then `menu :main, **options`). Ruby makes such a Hash again on each pass, with the same values.

Limits: see [Refused › Hashes](#hashes-1).

## Arrays

An Array that game code changes is a list the game keeps, named after its local: `trail`, or `walker_trail` in a file `walker.rb`. A console sets the memory of a list aside before the game starts, so an Array that game code adds to needs `capacity:`, the most items it can hold. `Array.new(4, 0, capacity: 8)` starts with 4 items and has room for 8, and `[3, 1, 4]` has 3 items and no room for more. With `plain_ruby: :compiled`, an Array with no `capacity:` has room for 16 items in all, and the game stops when it is full.

```ruby
screen :bitmap
hero_x = 0
trail = Array.new(capacity: 4)   # empty, with room for 4
game_loop do
  hero_x += 1 if held(:right)
  trail.shift if trail.size == 4
  trail << hero_x
  clear_screen :black
  trail.each { |x| draw_rect_at x, 50, 2, 2, :red }
end
```

Limits: see [Refused › Arrays](#arrays-1), [Builds, but surprises you](#builds-but-surprises-you) and [What costs more](#what-costs-more).

### What an Array the game keeps can do

| Method | What it does |
|---|---|
| `<<`, `push`, `append` | Adds to the end; stops the game if it is full |
| `shift` | Drops the first item and hands it back |
| `pop` | Drops the last item and hands it back |
| `[]`, `[]=`, `+=` on an item | Reads or changes one item |
| `first`, `last` | Reads the first or the last item |
| `size`, `length`, `empty?` | Tells how many items it holds |
| `fill` | Sets every item to one number |
| `copy_from` | VBlank's, not Ruby's: copies a run of a `table` in at once |
| `each`, `each_with_index`, `each_index` | A loop over the items, run as the game plays |
| `sum`, `min`, `max`, `include?` | Looks at every item; `min` and `max` of none are 0 |
| `==`, `!=`, `eql?` with an Array | Compares every item, as Ruby does: equal only when the sizes match and each pair of items is equal |
| `sort!`, `sort_by!`, `reverse!` | Puts the items in order (see below) |

A part keeps one in an instance variable: it makes the Array with `capacity:` in `initialize`, and adds to it in a method of the same class body. A part's Array read at an index the game works out is a list too, in its class (`@counts[at] += 1`) or through its reader (`tally.counts[at] += 1`).

### Sorting

- `sort!` puts the items in order, the smallest first, as Ruby's does. Items that are level keep their order.
- `sort! { |a, b| b <=> a }`, `sort_by! { |n| -n }` and `sort!.reverse!` put the biggest first.
- What a sort costs is under [What costs more](#what-costs-more).

```ruby
# Keep the last five scores, biggest first
screen :bitmap
scores = Array.new(5, 0)
t = 0
game_loop do
  t += 1
  scores[t % 5] = (t * 37) % 100
  scores.sort! { |a, b| b <=> a }
  scores.each_with_index { |score, at| draw_rect_at at * 10, 100 - score, 8, score, :green }
end
```

### Arrays that stay Ruby

An Array used only while the game is built stays a Ruby Array, and so does an Array of sprites or of anything but numbers. A Ruby loop in a game block runs while building, so an Array it fills with numbers known then is Ruby's, made again on every pass. Such an Array can hold numbers the game works out, and `[a, b].max`, `min`, `minmax`, `count`, `any?`, `all?`, `none?` and `include?` give Ruby's answer as the game plays. An Array of numbers, words or symbols known while building answers `&`, `|`, `-`, `uniq`, `difference`, `intersection`, `union` and `intersect?` as Ruby does, with the answer known too. `each` of more than 64 pairs that the game does not change (`CORNERS.each { |x, y| ... }`, or a Hash with `[x, y]` keys) is built once for each pair, up to 4096 of them; with a `break` or `next` that the game decides, it is refused. In a data pack's routine, a loop of more than 64 rounds can name a slot by its round (`VOICES.each_with_index { |voice, at| pack[:"voice_#{at}"]... }`), up to 4096 rounds, where the name is written in the loop's own block. The labels of a port (`VBlank::Original::Labels`) answer `offset`, `address` and `include?` there, for a name that is known while building. `VBlank::Original.copies_hidden?` says whether the build is a shell's, so the code that runs each pass and a data pack's routine cannot ask it: do not branch on it there, and read the value you need above the unpacking routine and keep it in a constant. A data pack's routine also cannot read `ENV` or a value kept in a `Ractor` (`Ractor[:name] ||= ...`), in its own lines or in a method it calls; the fix is the same. An Array of your own objects or `Data` that the game does not change answers `uniq` with a block or a symbol (`rooms.uniq(&:area)`), if the block gives numbers, words or symbols that are known while building. `Array(x)` of a value known while building is Ruby's too: nil is no items, an Array is itself, and a word, number or symbol is the one item.

```ruby
# Arrays that stay plain Ruby
screen :bitmap
steps = [1, 2]
steps << 3                       # changed while building: a Ruby Array of three
total = 0
game_loop do
  total = steps.sum
  xs = []
  3.times { |n| xs << (n * 8) }  # a Ruby loop: a Ruby Array of 0, 8 and 16
  xs.each { |x| draw_rect_at x, 10, 4, 4, :red }
end
```

A Range of game numbers, `low..high`, builds. `a <=> b` and `[a, b] <=> [c, d]` in game code are numbers the game works out, -1, 0 or 1, as Ruby's are. Limits: see [Refused › Arrays](#arrays-1).

### An Array of Structs

Many things of one kind, each with fields, are an Array of Structs: bullets, enemies, sparks. Where game code puts `Spark.new(...)` into an Array made with `capacity:`, the game keeps it as a pool. Each thing a walk hands the block is a `Spark` whose fields change where they stand. A field takes a whole number, a fraction or a number the game works out, as `spark.vy = 1.5` does.

```ruby
Spark = Struct.new(:x, :y, :vy)
screen :bitmap
sparks = Array.new(capacity: 32)
frame = 0
game_loop do
  frame += 1
  sparks.shift if sparks.size == 32        # full: take out the oldest
  sparks << Spark.new(frame % 240, 0.0, 1.5)
  sparks.each { |s| s.y += s.vy }
  sparks.delete_if { |s| s.y > 150 }
  clear_screen :black
  sparks.each { |s| draw_rect_at s.x, s.y, 2, 2, :yellow }
end
```

- `<<`, `push` and `append` put a thing in. `shift` takes out the oldest, `clear` takes out all, and `delete_if` and `reject!` take out those the block's test holds for.
- `each` walks them oldest first, `reverse_each` newest first, and `each_with_index` gives the place in the walk too. `size`, `length`, `count`, `empty?` and `any?` count them.
- A method of your own can hand each thing to the block it is given: `def each_drop = @drops.each { |drop| yield drop }`.
- `put_in_layer` puts every thing in another layer: `sparks.put_in_layer %i[back front], showing: up`. On an Array that no line adds to, it moves nothing.
- `a == b` when every field is equal, and `a.equal?(b)` when they are the same thing. A thing kept in a name after its walk (`pick = s if s.x == 10`) is still that thing.
- A field holds fractions where a line puts one in. A member can have any name Ruby allows, and a member named as what a thing answers, such as `left` or `move`, means the member.
- A part keeps one the same way: `@enemies = Array.new(capacity: 8)` in `initialize`, and `@enemies << Enemy.new(...)` in a method of the same class. `Array.new` takes `fast:` too.

Limits: see [Refused › Arrays of Structs](#arrays-of-structs) and [Builds, but surprises you](#builds-but-surprises-you).

### Sorting an Array of Structs

- `sort_by! { |s| s.y }` puts them in order by one field, the smallest first. `sort_by! { |s| -s.y }` or `sort_by!(&:y).reverse!` put the biggest first.
- `sort_by! { |s| [s.y, -s.x] }` sorts by `y`, and where two have the same `y`, by `x`, the biggest first. A sort changes the order of the walk, and so the order of drawing.
- A Struct can give its own order, as in Ruby: `include Comparable` and `def <=>(other) = y <=> other.y` in its block. Write `other.y <=> y` for the biggest first, and `[y, x] <=> [other.y, other.x]` for ties.
- With that order, `sort!` sorts, and `min`, `max` and `minmax` give the things it puts first and last. `<`, `>`, `<=`, `>=` and `between?` compare two things, `==` holds where `<=>` gives 0, and `eql?` compares every field.
- A comparing block, `sort! { |a, b| b.y <=> a.y }` or `max { |a, b| a.x <=> b.x }`, orders by itself, by the same rule.
- On an empty Array, `min` and `max` give no thing, and as a test the answer is false, as Ruby's nil: `if (m = things.min)`.

### Showing an Array of Structs as sprites

- On a tiled screen, `drawn_as :spark` in the Struct's block shows each thing as a sprite at its `x` and `y`.
- `drawn_as facing: {...}, frames: [...], rate: 8` takes what a sprite takes. Name only the picture that faces right: the picture that faces left is that picture, mirrored.
- `layer: :swimmers` puts each thing in that layer, and `sparks.put_in_layer :walking` moves every thing to another layer.
- A thing in a walk answers `face`, `draw_with`, `move`, `overlaps?`, its edges and the screen-edge tests, as a sprite does. `sparks.blocked_by(room)` stops each thing at the walls of the background `room` when it moves.

## Splitting a game into files

A file of game code is loaded with `VBlank.require_game_file`, never `require_relative`, and VBlank checks its methods and blocks as it checks a game block. Its locals stay its own, and its constants and methods are shared with the game. A Struct or Data class can also be in a file loaded with plain `require`, and its objects keep the numbers they were made from, as in Ruby.

```ruby
VBlank.require_game_file "lamp"   # lamp.rb, beside this file

VBlank.game "LAMPS", consoles: %i[gba] do
  screen :bitmap
  lamp = Lamp.new(self)
  game_loop { call :switch_lamp if pressed(:a) }
end
```

Limits: see [Refused › Parts and instance variables](#parts-and-instance-variables).

## The plain Ruby compiler

A new way to read plain Ruby is being built. It is not ready for a whole game yet. To try it, write `plain_ruby: :compiled` where the game is named: `VBlank.game "COUNTER", consoles: %i[gba], plain_ruby: :compiled do`. The code above the game verbs then runs as Ruby, and the blocks of `game_loop`, `scene` and the other game verbs are compiled. So far it builds numbers, yes or no values, Symbols and Strings that the game picks among Strings written in the code (`label = "LOW" if hp < 2`, then `draw_text label`, `label == "LOW"`, `label.size`; an Array of Strings the game does not change can be read at a place the game works out, `NAMES[n % 3]`), Arrays of `true` and `false` or of Symbols (`taken[i] = true`, `states[i] == :awake`; `[]`, `[]=`, `<<`, `pop`, `size`, `include?`, `each`), tests and `case` (`case ... in` too: a Struct by its members, `in { x: }`, or in order, `in [first, *]`; a number by value, range or class, with `=>`, `|` and an `if` or `unless` guard; a find pattern `[*, 3, *]`, also with a name inside it (`[*, 3 => n, *]`), a name for `*rest`, a pinned value `^n` and a Struct's `**rest` or `**nil` too, also holding numbers the game works out; a find pattern that names the items before or after it (`[*before, 3, *]`), on an Array that holds more items than it asks for, is refused), loops and counted walks with `break` and `next` (`next` also ends one run of a block given to `repeat`, `every` or a walk of an Array, and `break` leaves a `repeat` or ends one run of an `every` block, also beside a `next`), the methods of your own classes and Structs, with defaults, a `*rest` parameter that is given values known while building (`def of(part, *names)`; a line that changes it, `names << x`, is refused), and keywords (`show(cells, now: true)`), and a block given to one of your methods, on an object set up above the game verbs or made as the game plays (`lines.letter(n) { |x, y| ... }`, with `yield` or `&block`, which it can hand on to `menu`: `@b.menu(:main, &rows)`), an `ensure` that sets variables back (`ensure @now = false`), and `return` and `break` out of a block given to them where no test the game makes is around the line, a Symbol or a block handed on to `each`, `each_key` and `times` (`parts.each(&:hide)`), `each_char` of a String written in the code, `each_byte` (also `each_byte.with_index`) of a String known while building, `each.with_index(1)`, `reverse_each` on an Array (the last item first; its block must not change how many items it holds), `drop`, `take`, `+` and `[]` of a range on an Array made above the game verbs that the game does not change, and `==`, `include?`, `all?`, `any?`, `none?` and `one?` given a class of Ruby's (`step.all?(String)`), and a Hash's `[]` and `fetch` (also `fetch(key) { ... }`, whose block runs only where the Hash lacks the key) on data made of numbers, Strings, Symbols and Arrays and Hashes of those (worked out while building), `(0...n).step(4).each`, `find`, `any?`, `all?`, `none?`, `one?`, `count`, `sum`, `min`, `max`, `min_by`, `max_by`, `find_index` and `index` on an Array of numbers, yes or no values, Symbols or your own objects, or on a Range of numbers (`(0...n).find { ... }`), with a block or without one where Ruby allows (`glyph = GLYPHS.find { |each| each.name == name }`; a block given to them that changes the game is refused; each leaves as soon as the answer is known, and `find`, `find_index`, `index`, `min_by` and `max_by` give `nil` for none), `then` and `yield_self` given a block (`w.then { |n| n.odd? ? n + 1 : n }`, also `&.then`), `compact` of an Array written out of numbers the game works out (`[a, b].compact`), `strip`, `lstrip`, `rstrip`, `bytesize` and `b` of a String known while building, `delete(value)` on an Array of numbers that the game changes, `==` and `!=` of two Arrays of numbers, `include?` of a Range of numbers, and `each_slice(n)` of an Array of a size the build knows that holds a whole number of slices, whose block names every item (`each_slice(2) { |a, b| ... }`). `map` of an Array or a Range of up to 64 items that the game does not change gives an Array of what the block gives, numbers, yes or no values, Symbols or text, and `Array.new(n) { ... }` may give text too. `tally` makes a Hash as the game plays, and is refused, a block's names that take an Array apart (`rows.each_with_index { |(x, y), at| ... }`), a proc or lambda made on a line of its own in the code that runs each pass and called on that pass (`step = proc { |by| x += by }`), a lambda handed to a method of your own as an argument or a keyword (`dispatch(cell, door: lambda { ... }, wall: -> { ... })`, also `(lambda { ... } if held)`, which is nil where the test fails) and called there with `call`, and verbs. The effect verbs (`iris_out`, `pixelate_out`, `fade_music_in` and the rest) run there too, and so do the blocks of `inside`, `menu` and a number's `bounce!`. A `menu` made on one side of a test can be held in a local there (`rows = menu(...) { ... }`), and `rows.picked = 1` sets its cursor, on the side where the local is made. A block given to a menu row's `item`, or to `layer`, is refused there. A light's `shape` block is built as a bend's is, asked each row as the screen is drawn. The block of `redraw_on_change` is built as a `func` is. The routine of a data pack (`slots.fill_from_copy`) is game code too, and so is a format of your own, from a file that you load with `require_relative`. A routine in a file that `VBlank.require_game_file` loaded is built as this page tells. A helper method written at the top of the game's file, outside the game and outside any class, is called from game code as Ruby calls it, and built where it is called. In the code above the game verbs, a sprite's `x` and `y` can be set with `=` to a plain number (`hero.x = 40`). A save record keeps a plain number there: `files.keep hearts`, `files.keep part.hearts` or `files.keep stats.lives`, also in a record's block or in a method that this code calls. The build reads the line to find which name, instance variable or field holds the number, and a load puts the number back there. `files[n].peek(part.hearts)` reads it from a copy. A number worked out from others (`hearts + 1`), or given by `*`, cannot be kept. An Array of numbers, yes or no values or Symbols is kept as it is (`files.keep taken`) when its size does not change. A name first set in the code that runs each pass is set again on each pass, so `saves_keep_everything` does not ask for it. In the game block, `game_variables :hearts` names the number in `@hearts` `hearts`, as `game_variables hearts: :hearts` does. A name first set to a number under a test the game makes is that number on that side of the test, so a verb that wants a number written in the code takes it there (`left = 64` then `draw_number n, left, 20, :white`). The facts of a port (`VBlank::Original::Facts`) can be read in a method of a game module that an unpacking routine calls: `facts.of(...)` gives what the files held, and the same on every build. A block that builds a new Hash from them (`transform_keys`, `map`) is refused. Write the Hash the way the code needs it in a constant above the game verbs instead. A Hash that the code above the game verbs writes, and that game code only reads, works as a lookup table there, also at a key the game works out: `costs[kind]`, `costs.fetch(kind, 0)` and `costs.key?(kind)`, where the keys are whole numbers, Symbols, `true` or `false`, and the values are numbers, `true` or `false`, Symbols or `nil`. At a key written out or worked out above the game verbs, such as a step `[:make, 3]` of data in words, `[]` and `fetch` give any value the Hash holds, a `Data` object too. A frozen Hash whose values are `Data` objects of one class can also be read at a key the game works out (`MOVES[name].dx`); a key that is not there stops the game. A Hash made with a default block (`Hash.new { |h, k| h[k] = k * 2 }`) can be read with `[]`. A key the Hash holds gives its item. A key it lacks gives what the block gives, and the store the block makes is the same as not seeing it. The block must be one line, `{ |h, k| h[k] = expr }` or `{ |h, k| expr }`, and `expr` must be a number, `true`, `false`, `nil` or a Symbol worked out from `k` with operators and tests (`k * 2`, `k > 3 ? 1 : 0`), so a block that gives an object (`Point.new`, an Array, a String) is refused. It may use only `k`: no other local, no instance or global variable, no `self`, no call without a receiver, no block of its own, and no `h`. Any other block is refused, and so is a line that asks such a Hash for `size`, `keys`, `each`, `key?`, `fetch` or any other call that shows which keys it holds, with the words "The default block of this Hash cannot run on the console". Game code can change the item of a Hash at a Symbol or whole number key that the Hash has (`balls[0][:x] += 1`): the game keeps one number for that item. A key the Hash does not have can be given too (`h[:b] = n if n > 2`): the game keeps a number and a yes-or-no for it, and `key?`, `fetch`, `size` and `each` answer as Ruby does. The `keys` and `values` of such a Hash, and a read of one at a key the game works out, are refused. `select` and `reject` on a Hash may use a test the game works out, and `delete`, `store`, `merge!`, `update` and `clear` change the keys, also at a key the game works out. A walk of a Hash of more than 64 keys goes round a table of them. Any other change to a Hash is refused. A frozen Array of `Data` objects of one class, or of Structs frozen above the game verbs, works as a table too, also at a place the game works out: `STATES[state].ticks` reads one table for each field that a line reads. Each field must hold numbers, `true` or `false`, Symbols or `nil`. A place past the end stops the game, also where the code tests the answer for `nil`. An Array of your own Structs or objects, of one class, can be read at a place the game works out (`foes[i].x += 1`), walked with `each`, and changed with `<<`, `push`, `pop`, `shift`, `clear`, `delete_at`, `delete_if`, `reject!`, `sort!` with a block, `sort_by!` and `foes[i] = Foe.new(...)`. An Array of numbers that the code above the game verbs made can use `delete_at`, `delete_if`, `reject!`, `sort!` and `sort_by!` too. Ruby does not say where two items that are level go in a sort: here they keep the order that they had. A block given to `sort!` must not change the game. An Array made with `Array.new(capacity: 8)` of a Struct `drawn_as` a picture shows each thing as a sprite, as this page tells: add things with `<<`, take out the oldest with `shift`, and use `clear`, `each`, `reverse_each` (the newest thing first), `each_with_index`, `delete_if`, `reject!`, `size`, `empty?` and `put_in_layer`, and the thing's verbs (`face`, `draw_with`, `overlaps?`, `off_screen?`). The Struct can be one that a method makes as the game is built, if Ruby's `set_temporary_name` gives it a name: `Struct.new(:x, :y) { drawn_as picture }.tap { |kind| kind.set_temporary_name("Thing(enemies)") }`. Give each such Struct its own name. Its things are drawn where the code above the game verbs made the Array: in front of the sprites made before that line, behind those made after it, and in the layer whose block made it. A field of an object, or the items of an Array the game changes, that hold whole numbers and are given a fraction hold fractions from then on, so `s.y = 3` then `s.y = 0.5` works, and a line that only adds and compares answers as Ruby does. Where a line asks what a number is (a divide or remainder, `class`, `is_a?`), each number stays the kind it was given, so `3 / 2` is 1 and `0.5 / 2` is 0.25. Words made of a number that may be a fraction beside a whole number (`"#{s.y}"`) are refused. A local can hold a whole number at one time and a fraction at another (`x = hp`, then `x = 0.5`), and `3 == 3.0` is true as in Ruby. The code above the game verbs can give such an Array to `draw_in_order`. Inside a walk of such an Array, the code cannot add to it or take from it, also through a `func` that the walk calls. A thing must be new on the line that adds it, and it cannot be read at a place (`drops[0]`). A thing kept in a variable past the pass stays that thing, as in Ruby: after it leaves the Array it keeps the fields it had, and two variables that hold it share it. A variable that holds such a thing and also other objects is refused. Each name for an object is that one object, as in Ruby. The objects of that class are kept in a room of a fixed size: twice the `capacity:` of each `Array.new` that holds them, plus 8, or the size that `rooms: { Foe => 20 }` on `VBlank.game` gives. If the room is full, the game stops and tells you. A field of such an object can hold a sprite that the code above the game verbs made. A name can hold one of several sprites or backgrounds that the code above the game verbs made, and be set to another as the game plays (`hero = turn.odd? ? left : right`, or `hero = right` under a test), and so can a method's answer (`return left if turn.odd?`). An Array of sprites or backgrounds can be read at a place the game works out (`bodies[turn % 2].x += 2`), and an item can be given one of the Array's own (`bodies[0] = turn.odd? ? left : right`); only `[]`, `[]=`, `first`, `last`, `fetch`, `at`, `size`, `length` and `empty?` are answered on one the game changes, and a sprite it did not hold when setup left it is refused. A Struct's `to_a` can hold such a pick. A name can also be set to a sprite that a scene makes, and read in another scene or before the line that makes it. It also builds a new object of your own Struct, Data or class made as the game plays (`pos = pos + vel`, `point.dup`, `reading.with(level: 2)`), if only `initialize` sets its fields. On it, `/` rounds down as Ruby does, `-7 / 2` is -4, and a number divided by 0 stops the game with Ruby's words. To round toward zero as this page tells, also write `division: :toward_zero`. Other Ruby in those blocks stops the build with a message that says "cannot run on the console yet". Then remove the setting, or write `plain_ruby: :rewritten`, the default, to build the game as this page tells. `eval`, `system`, files and libraries in those blocks are refused there too, with a message that says why. A method of your own class with one of those names (`def spawn`) is yours, and runs as Ruby calls it. A constant that holds a number or a Symbol can be read there from any file. Ruby never comes back from `game_loop`, so it never runs a line below it. On the compiler, only a `func` or a `scene` with a Symbol for its name and plain values for its settings can be below `game_loop`. Any other line there stops the build, and so does code after `game_loop` on its own line. The compiler can run the code above the game verbs more than once while it builds the game. Before each run after the first, it puts back what that code can change outside the game: the constants and globals that it names, the variables of the game's modules and classes that it names, what these hold, and the locals of the file around `VBlank.game`. So a value that a module keeps (`@facts ||= ...`) is worked out again on each run, as Ruby works it out once. If the build cannot put something back (the state of a `Random` that a constant holds, a constant set to another object, or an object frozen since), it stops and names it. The build copies what that code can change on each run, but not a frozen object. If that code reads big data that is not frozen, the build tells you. Freeze big data that the game keeps in a constant or a module: `JSON.parse(text, freeze: true)`, or `.freeze` on a table. `Random.new(seed)` and its `rand` (a whole number, a range, or nothing, which gives a fraction below 1) draw the game's own random numbers, as `seed` then `rand` do. The numbers are the game's, so a seed gives the same numbers on every console, not the numbers Ruby gives. A game has one stream, so it can use one `Random`; a `Random` made above the game verbs starts the stream at its seed, and one made in the code that runs each pass starts it again on each pass, as a new `Random` does in Ruby. `Random.new` with no seed, `Random.rand`, `bytes` and the other methods are refused. `srand` in the game is refused too, also as `Kernel.srand` or `Random.srand` in setup or in a method that setup calls, since it seeds Ruby's generator and not the game's; write `seed n` or `Random.new(n)`. `Time.now`, `Time.new` with no argument, `Date.today` and `DateTime.now` read the console's clock, and answer `year`, `month` (`mon`), `day` (`mday`), `wday`, and, for a Time or a DateTime, `hour`, `min` and `sec` (a DateTime also `minute` and `second`), as Ruby does. Any other method of them is refused. They build only on a console whose clock keeps the date. Where the cartridge has no clock, or the clock was never set, the game stops and says so on the pass that reads it.

A number that a verb goes on showing follows the game as it changes, also where the code above the game verbs gives it. These verbs are `draw_number` and `draw_text` on a tiled screen, `layer` with `transparency:`, `shows:` or `shows_behind:`, and `mark` with `offset:`. The compiler builds that number as game code where it is written, so `score = 0`, then `draw_number score, 8, 8, :white` above `game_loop`, shows the score as it changes. A number that the game never changes stays as it is. A number that a block or a method of setup hands such a verb follows nothing, so it must be one that the game never changes. The build stops with a message that names the line, and says how to write it, in these cases:

- A test above `game_loop` of a number that the game changes picks if such a line shows (`draw_text "GO", 8, 8, :white if blink == 1`).
- The code above the game verbs changes the number on a later line.
- A block or a method of setup hands the verb a number that the game changes.
- The game works the number out in steps, such as a test (`flag == 0 ? low : high`).
- `draw_text` is given words that setup works out (`label = "S #{score}"`), not words written out or kept in a constant.

## Looks refused, but works

These lines can look like a game cannot run them. With `plain_ruby: :compiled` they build, and they do what Ruby does. The default way, `plain_ruby: :rewritten`, refuses them. Open a row to see the code and what it does.

### Tests that work

<details>
<summary><code>x = if ... end</code> with no <code>else</code></summary>

When the test fails, the answer is nil, as in Ruby. Ask `shown.nil?`, or give a number with `shown || 0`.

```ruby
screen :bitmap
hp = 3
shown = 0
game_loop do
  hp -= 1 if pressed(:a)
  shown = if hp > 1 then 5 end
  clear_screen :black if shown.nil?
end
```

</details>

<details>
<summary><code>case hp in Integer =&gt; n</code></summary>

A pattern can name the number, and an `if` after it can test the name.

```ruby
screen :bitmap
hp = 3
shown = 0
game_loop do
  hp -= 1 if pressed(:a)
  case hp
  in Integer => n if n > 2 then shown = n
  else shown = 0
  end
end
```

</details>

### Text that works

<details>
<summary><code>"HP #{hp}".center(12)</code></summary>

The text can hold a number that the game changes, and `center`, `ljust` and `rjust` pad it as Ruby pads it. Draw the padded text as it is.

```ruby
screen :bitmap
hp = 3
game_loop do
  hp -= 1 if pressed(:a)
  draw_text "HP #{hp}".center(12), 10, 10, :white
end
```

</details>

<details>
<summary><code>label = "LOW" if hp &lt; 2</code></summary>

A String that the game picks as it plays, from Strings written in the code, works as it does in Ruby. The game keeps which of the Strings the name holds, and `draw_text`, `==`, `case`, `size` and `+` read it. An Array of Strings can have an item set (`names[i] = "LOW"`, or `nil`) and read (`names[i].size`, `draw_text names[i]`). The name can hold `nil` too (`label = nil`, then `label = "LOW"`, tested with `label.nil?`, `if label` or `label&.size`; `label || "NONE"` and `label ||= "NONE"` give a String that is never nil). A field of an object or Struct (made at setup or as the game plays) can hold a picked String or nil the same way. A local, a field of an object or Struct, or an Array item can hold a String at one time and a number or `true` or `false` at another (`shown = hp`, then `shown = "LOW" if hp < 2`), and `==` and `case` tell which; `draw_text` of it where it holds a number, or a number added to the String, stops the game as Ruby does. A picked String that may be `nil` can be put in a longer one (`"Hi #{name}!"`), where nil gives no letters. The same place can hold `nil` too, or a Symbol (`mode = :idle`, then `mode = 3`). A String that grows from itself in code that runs each pass (`label += "b"`) is refused, saying to keep a number and pick the String. A String that the game works out with a number in it (`"HP #{hp}"`) can be given to a local that holds Strings (`label = "HP #{hp}"` beside `label = "DEAD"`), to a field of an object, or to an item of an Array.

```ruby
screen :bitmap
hp = 3
label = "OK"
game_loop do
  hp -= 1 if pressed(:a)
  label = "LOW" if hp < 2
  clear_screen :black
  draw_text label, 10, 10, :white
  draw_text "!", 60, 10, :red if label == "LOW"
end
```

</details>

<details>
<summary><code>call :"level#{level}"</code></summary>

The game can name a routine with a number that it changes. The routines that the name can be are the ones written with a whole number in their name, here `level1` and `level2`. The game picks one of them as a `case` on the number would. If the number names none, the game stops. The name can be kept first, in a local, a field or an Array, and called from there: `name = :"level#{level}"`, then `call name`.

```ruby
screen :bitmap
level = 1
func(:level1) { clear_screen :blue }
func(:level2) { clear_screen :green }
game_loop do
  level = 3 - level if pressed(:a)
  call :"level#{level}"
end
```

</details>

### Loops that work

<details>
<summary><code>next</code> out of <code>game_loop</code> under a game test</summary>

`next` ends the pass there, as in Ruby. The lines after it do not run on that pass.

```ruby
screen :bitmap
hp = 3
game_loop do
  hp -= 1 if pressed(:a)
  next if hp > 2
  clear_screen :black
end
```

</details>

<details>
<summary><code>break</code> on a game test in <code>3.times</code></summary>

`break` ends `3.times` at once, as in Ruby, also where the test is one that the game makes.

```ruby
screen :bitmap
hp = 3
total = 0
game_loop do
  hp -= 1 if pressed(:a)
  3.times do |i|
    break if hp > i
    total += 1
  end
end
```

</details>

### Arrays that work

<details>
<summary><code>trail = []</code>, then <code>trail &lt;&lt; x</code></summary>

An empty Array that the game adds to has room for 16 items. When it is full and the game adds one more, the game stops and tells you. To make more room, write `Array.new(capacity: 32)`.

```ruby
screen :bitmap
trail = []
game_loop do
  trail << 1 if trail.size < 16
end
```

</details>

<details>
<summary><code>Array.new(8)</code></summary>

Each item is nil, as in Ruby. Give an item a number before you use it as a number, and ask `slots[1].nil?` to tell. To start with numbers, write `Array.new(8, 0)`.

```ruby
screen :bitmap
slots = Array.new(8)
game_loop do
  slots[0] = 1
  slots[0] += 1 if slots[1].nil?
end
```

</details>

<details>
<summary><code>Array.new(n, 0)</code> with a game number</summary>

The Array starts with as many items as `n` is on that pass, each of them 0.

```ruby
screen :bitmap
n = 4
game_loop do
  n += 1 if pressed(:a)
  row = Array.new(n, 0)
  row[0] += 1
end
```

</details>

<details>
<summary><code>rotate!</code></summary>

`rotate!` moves each item one place to the left, and the first item goes to the end, as in Ruby.

```ruby
screen :bitmap
marks = [3, 1, 4]
game_loop do
  marks.rotate!
end
```

</details>

<details>
<summary><code>flat_map</code> of an Array the game changes</summary>

`flat_map` gives one Array of everything the block gave, as in Ruby. The block must give an Array
written out, or an `if` whose sides each give one.

```ruby
screen :bitmap
marks = Array.new(capacity: 8)
n = 0
game_loop do
  n += 1
  marks << n if marks.size < 8
  pairs = marks.flat_map { |x| [x, x + n] }
end
```

</details>

<details>
<summary><code>a == b</code> on two Arrays the game keeps</summary>

Two Arrays are equal when their items are, as in Ruby. `eql?` and `!=` work the same way.

```ruby
screen :bitmap
a = [1, 2]
b = [1, 2]
same = 0
game_loop do
  a[0] += 1 if pressed(:a)
  b[1] += 1 if pressed(:b)
  same = 1 if a == b
end
```

</details>

<details>
<summary><code>grid[0][1] += 1</code> on Arrays inside an Array</summary>

Each inner Array is one Array, as in Ruby. A change to one of its items is a change the game keeps.

```ruby
screen :bitmap
grid = [[0, 0], [0, 0]]
game_loop do
  grid[0][1] += 1 if pressed(:a)
end
```

</details>

<details>
<summary><code>[a, b].find { ... }</code> with game numbers</summary>

`find` gives the first item that the test accepts, and nil when none is, as in Ruby.
```ruby
screen :bitmap
a = 1
b = 2
pick = 0
game_loop do
  a += 1
  pick = [a, b].find { |n| n > 2 }
  pick = 0 if pick.nil?
end
```

</details>

<details>
<summary><code>max_by</code> and <code>min_by</code> on game numbers</summary>

They give the item with the biggest or the smallest answer of the block, as in Ruby.

```ruby
screen :bitmap
a = 1
b = 2
best = 0
game_loop do
  a += 1
  best = [a, b].max_by { |n| n }
end
```

</details>

<details>
<summary><code>answers[0] = hp == 1</code> in an Array of numbers, and a field or Struct member given a test then a number</summary>

An item of an Array, a field of an object and a member of a Struct can hold true or false at one time and a whole
number at another, as in Ruby. The console keeps a byte beside the number that says which it holds now. A number is
true whatever it is, `answers[0] == 3` is false while it holds `true`, and `answers[0] + 1` stops the game while it
holds `true` or `false`. Two such places can be compared with `==`. An Array like this answers `[]`, `[]=`,
`at`, `first`, `last`, `fetch`, `size`, `length`, `empty?`, `<<`, `push`, `pop`, `shift`, `unshift`, `clear`, `reverse!`,
`rotate!`, `each`, `each_with_index`, `count`, `any?`, `all?`, `find`, `include?`, `index`, `sum` (which stops the game at a
flag, as Ruby's TypeError does) and `==` between two Arrays. `select` and `map` on an Array the game changes, and the
other verbs, are refused, naming the verb. A save record keeps such an Array with its size, and where it may hold nil, which
items are nil. An Array that setup fills with both kinds
(`[true, 1]`), and an empty one whose first item is either kind, are built.

```ruby
screen :bitmap
answers = [0, 0]
hp = 3
trues = 0
game_loop do
  hp = (hp + 1) % 4
  answers[0] = hp == 1
  answers[1] = hp
  answers[0] = hp if hp == 3
  trues += 1 if answers[0] == true
end
```

</details>

### Hashes that work

<details>
<summary><code>v = h.values</code> of a game Hash</summary>

`values` gives an Array of what the Hash holds on that pass, and `sum` adds it up, as in Ruby.

```ruby
screen :bitmap
h = { a: 1, b: 2 }
total = 0
game_loop do
  h[:a] += 1
  v = h.values
  total = v.sum
end
```

</details>

<details>
<summary><code>h[:b] = 2</code> with a key the Hash does not have</summary>

Every key that a line writes is known when the game is built, so the game keeps a number and a yes-or-no for each. `key?` and `size` answer as Ruby does, `h[:b]` is nil until the key is given, and `each` skips a key the Hash does not hold. A Hash that a line makes on each pass starts with its own keys again on each pass.

```ruby
screen :bitmap
h = { a: 1 }
n = 0
shown = 0
game_loop do
  n += 1
  h[:b] = n if n > 2
  shown = h.key?(:b) ? h[:b] : h.size
end
```

</details>

<details>
<summary><code>h.delete(:b)</code>, <code>store</code>, <code>merge!</code>, <code>clear</code>, and <code>h[at]</code> with a key the game works out</summary>

A key that the code writes is a place the game keeps, so it can be given, deleted and read as in Ruby. A key the game works out is looked up among the keys the code writes, and among the whole numbers that it is proved to be below. A key that is none of them stops the game, saying so, since the game cannot make a new place as it plays.

```ruby
screen :bitmap
h = { 0 => 1, 1 => 2 }
at = 0
n = 0
game_loop do
  n += 1
  at = 1 - at
  h[at] += 1
  h.delete(0) if n == 4
  h.merge!({ 2 => n }) if n == 6
end
```

</details>

<details>
<summary><code>c = h.dup</code>, <code>merge</code>, <code>select</code> of a game Hash, or a local that holds one of two Hashes</summary>

The copy keeps the numbers that the Hash held when the copy was made, as in Ruby. A local that holds a Hash made on one side of a test, and another on the other side, is read and written as the Hash it holds.

```ruby
screen :bitmap
h = { a: 1, b: 2 }
n = 0
shown = 0
game_loop do
  n += 1
  h[:a] += 1
  c = h.dup
  h[:b] += 5
  d = n.odd? ? { a: n } : { a: 10 }
  shown = c[:a] + c[:b] + d[:a]
end
```

A Hash that a place holds past the pass, and that a line reads before the line that makes it, is refused.

</details>

### Arrays of Structs that work

<details>
<summary><code>min_by</code> of an Array of Structs</summary>

It gives the thing with the smallest answer of the block, as in Ruby.
```ruby
Spark = Struct.new(:x, :y)
screen :bitmap
sparks = Array.new(capacity: 8)
game_loop do
  sparks << Spark.new(1, 2) if sparks.size < 8
  low = sparks.min_by { |s| s.y }
  clear_screen :black if low.nil?
end
```

</details>

<details>
<summary>Sorting an Array of Structs inside a walk of it</summary>

`sort_by!` in the block of `each` sorts the Array, as in Ruby. The walk goes on with the Array in its new order.

```ruby
Spark = Struct.new(:x, :y)
screen :bitmap
sparks = Array.new(capacity: 8)
game_loop do
  sparks << Spark.new(1, 2) if sparks.size < 8
  sparks.each do |s|
    s.y += 1
    sparks.sort_by! { |t| t.y }
  end
end
```

</details>

<details>
<summary><code>s.clamp(low, high)</code> of a thing</summary>

A Struct with a `<=>` of its own, and `Comparable`, answers `clamp` as in Ruby. It gives `low` or `high` where the thing is outside them.

```ruby
Spark = Struct.new(:x, :y) do
  include Comparable
  def <=>(other) = y <=> other.y
end
screen :bitmap
sparks = Array.new(capacity: 8)
low = Spark.new(0, 0)
high = Spark.new(0, 9)
game_loop do
  sparks << Spark.new(1, 2) if sparks.size < 8
  sparks.each { |s| s.y = s.clamp(low, high).y }
end
```

</details>

<details>
<summary>A <code>&lt;=&gt;</code> that adds fields, in <code>sort!</code></summary>

`sort!` asks the `<=>` of the Struct, as Ruby does.
```ruby
Spark = Struct.new(:x, :y) do
  include Comparable
  def <=>(other) = (x + y) <=> (other.x + other.y)
end
screen :bitmap
sparks = Array.new(capacity: 8)
game_loop do
  sparks << Spark.new(1, 2) if sparks.size < 8
  sparks.sort!
end
```

</details>

### Parts that work

<details>
<summary>Read <code>@point</code> that a <code>func</code> sets</summary>

The `func` runs when the game calls it, so `@point` holds its Struct after `call :place`, as in Ruby.

```ruby
Point = Struct.new(:x, :y)
screen :bitmap
func(:place) { @point = Point.new(5, 5) }
game_loop do
  call :place
  draw_rect_at @point.x, @point.y, 2, 2, :white
end
```

</details>

<details>
<summary><code>part.method(:add)</code> and <code>&amp;part.method(:add)</code></summary>

A Method of a game's object that is made above the game loop is Ruby's own: `call`, `.()` and `[]` call the method it names, even a private one. `each(&add)`, with `add` holding the Method, and `each(&part.method(:add))`, written inline, hand it on as a block, and the Method keeps the object `part` was when the block was made. A Method made in code the game plays (`m = part.method(:add)` in the game loop) is refused. So is every Proc made from a method (`part.method(:add).to_proc`): write the block instead, `{ |v| part.add(v) }`. So is a Method handed to a walk that gives its block more than one item (`each_with_index(&part.method(:add))`): call the method, or write a block.

```ruby
Counter = Struct.new(:total) do
  def add(by) = self.total += by
end
screen :bitmap
counter = Counter.new(0)
add = counter.method(:add)
n = 0
game_loop do
  n += 1
  [n, 2].each(&add)
  add.call(1)
end
```

</details>

### Settings that work

<details>
<summary><code>counts[0] &amp;&amp;= value</code> on a number</summary>

A number is always true, so `&&=` sets it, as in Ruby.

```ruby
screen :bitmap
counts = [0, 0]
game_loop do
  counts[1] += 1
  counts[0] &&= counts[1]
end
```

</details>

<details>
<summary><code>flags[:open] ||= true</code> on <code>false</code></summary>

`||=` sets the item when it holds `false` or nil, and leaves it when it holds `true`, as in Ruby.

```ruby
screen :bitmap
flags = { open: false }
game_loop do
  flags[:open] ||= true if pressed(:a)
end
```

</details>

### Numbers that work

<details>
<summary><code>lives.nonzero? || 1</code></summary>

`nonzero?` gives the number, or nil when the number is 0, as in Ruby. So `||` gives the number, or 1 when the number is 0.

```ruby
screen :bitmap
lives = 3
shown = 0
game_loop do
  lives -= 1 if pressed(:b)
  shown = lives.nonzero? || 1
end
```

</details>

<details>
<summary><code>hp.fdiv(2)</code></summary>

`fdiv` divides two whole numbers and gives a fraction, as in Ruby. A fraction on the console keeps 16 bits after the point, so `fdiv(3)` is close to the answer, not exact. A divisor of 0 stops the game, because a fraction cannot hold Ruby's Infinity.

```ruby
screen :bitmap
hp = 3
ratio = 0.0
game_loop do
  hp -= 1 if pressed(:a)
  ratio = hp.fdiv(2)
end
```

</details>

<details>
<summary><code>for m in marks</code> over an Array the game keeps</summary>

A `for` loop goes round the items the Array holds as the game plays, as `each` does.

```ruby
screen :bitmap
marks = Array.new(capacity: 4)
total = 0
game_loop do
  marks << 1 if marks.size < 4
  for m in marks do total += m end
end
```

</details>

<details>
<summary><code>0.step(10, by)</code> with a game number as the step</summary>

The game goes round (10 - 0).div(by) + 1 times, or not at all where that is below 1. A step of 0 stops the game with Ruby's words.

```ruby
screen :bitmap
by = 1
total = 0
game_loop do
  by += 1 if pressed(:a)
  0.step(10, by) { |i| total += i }
end
```

</details>

<details>
<summary><code>(0...n).map</code> with a game number <code>n</code></summary>

The Array of what the block gave is made as the game plays, in a room that holds as many items as the game can make.

```ruby
screen :bitmap
n = 1
total = 0
game_loop do
  n += 1 if pressed(:a)
  doubled = (0...n).map { |i| i * 2 }
  total += doubled.sum
end
```

</details>

<details>
<summary><code>steps.next</code> on an Enumerator made above the game</summary>

Each call gives the next item, and the game keeps how far it has gone. Past the last item Ruby raises StopIteration: that ends the `loop do` it is in, and stops the game where it is in none.

```ruby
screen :bitmap
steps = [1, 2, 3].each
total = 0
game_loop do
  loop do
    break if pressed(:b)
    total += steps.next
  end
end
```

</details>

<details>
<summary><code>break 5</code> in a loop the game runs</summary>

The loop gives the value of its `break`, or nil where it ends by its test, as in Ruby.

```ruby
screen :bitmap
at = 0
found = 0
game_loop do
  at = 0
  found = while at < 10
    at += 1
    break 5 if at > 3
  end
  found = 0 if found.nil?
end
```

</details>

<details>
<summary><code>marks.unshift(9)</code>, <code>marks.sort</code>, <code>marks.uniq</code> and <code>marks.min(2)</code></summary>

`unshift` puts the item first and moves the others along. `sort`, `uniq` and `min` or `max` with a count make a new Array, in a room of its own that holds as many items as `marks` can. The Array of `sort` and `min(2)` is in order, the smallest first; `uniq` keeps the first of each. All four give Ruby's answer, for whole numbers and fractions. A count below 0 stops the game, as in Ruby. `min` and `max` with a count are built for an Array of your own objects too: the new Array holds the same objects, in the order of their `<=>`. `sort` and `uniq` are not built for an Array of your own objects, and none of the four for an Array that may hold `nil`.

```ruby
screen :bitmap
marks = Array.new(capacity: 8)
n = 0
low = 0
game_loop do
  n += 1
  marks.clear if marks.size >= 6
  marks.unshift(n % 4)
  low = marks.sort.first + marks.uniq.size + marks.min(2).sum
end
```

</details>

<details>
<summary><code>[a, b].sort</code> and <code>[a, b].uniq</code> of game numbers</summary>

An Array of numbers the game works out is sorted, or made unique, as the game plays.

```ruby
screen :bitmap
a = 1
b = 2
best = 0
n = 0
game_loop do
  a += 1
  best = [a, b].sort.last
  n = [a, b, a].uniq.size
end
```

</details>

<details>
<summary><code>marks.fill(0)</code></summary>

`fill` sets every item the Array holds to the value. VBlank's own `fill 0, from: at, count: 8` sets a run of them, and `copy_from` copies a run of a `table` in (see "Arrays"). A value that is nil, or an Array of other than whole numbers, is not built.

```ruby
screen :bitmap
marks = Array.new(capacity: 4)
total = 0
game_loop do
  marks << 1 if marks.size < 4
  marks.fill(2)
  total += marks.sum
end
```

</details>

<details>
<summary><code>hp.gcd(4)</code> and <code>hp.lcm(4)</code></summary>

`gcd` gives the greatest whole number that divides both numbers. `lcm` gives the smallest number that both divide, or 0 where one is 0. Both are as in Ruby, for numbers up to 32 bits.

```ruby
screen :bitmap
hp = 3
g = 0
m = 0
game_loop do
  hp += 1
  g = hp.gcd(4)
  m = hp.lcm(4)
end
```

</details>

<details>
<summary><code>hp.digits</code>, <code>hp.bit_length</code>, <code>hp.ceildiv(3)</code>, <code>Integer.sqrt(hp)</code> and <code>hp.integer?</code></summary>

These answer as in Ruby for whole numbers up to 32 bits. `digits` gives the digits of a number that is 0 or more, the last digit first, in an Array of at most 10 items. `Integer.sqrt` gives the biggest whole number whose square is no more than the number. `digits` and `Integer.sqrt` of a number below 0 stop the game, as Ruby raises an error there. `hp.size` is 8, as Ruby answers for every whole number; a name that holds text at one time and a number at another answers `size` the way each holds.

```ruby
screen :bitmap
hp = 3
n = 0
bits = 0
up = 0
root = 0
game_loop do
  hp += 1
  n = hp.digits.size
  bits = hp.bit_length
  up = hp.ceildiv(3)
  root = Integer.sqrt(hp)
end
```

</details>

<details>
<summary><code>alive = hp</code> when <code>alive</code> started as <code>true</code></summary>

A name can hold true or false at one time and a whole number at another, as in Ruby. A number is true whatever it
is, so `if alive` is false only where `alive` is `false`. `alive == 3` is false while it holds `true`, and
`alive + 1` stops the game while it holds `true` or `false`, as Ruby's NoMethodError does.

```ruby
screen :bitmap
alive = true
hp = 3
ups = 0
game_loop do
  hp = (hp + 1) % 4
  alive = hp if hp.odd?
  alive = false if hp == 0
  ups += 1 if alive
end
```

</details>

**A `raise` that holds a number the game works out.** `raise ArgumentError, "floor #{floor} does not exist"` stops the game where the line runs, with the words Ruby prints and the number the game had as it stopped. The interpreter shows the number. A cartridge, and a game built for a computer, keep only the words and show `(a number)` in its place.

## Refused

VBlank stops the build at each of these lines, before it builds anything. Each message names the file and the line, which this page leaves out. Open a row to see why, the refused code, the message, and the fix.

### Numbers and tests

<details>
<summary>Don't: <code>while left</code> on a bare number. Do: <code>while left &gt; 0</code></summary>

In Ruby every number is true, even 0, so this loop never stops.

Refused:

```ruby
screen :bitmap
left = 3
game_loop do
  left -= 1 while left
end
```

VBlank says:

```
A loop on a number with no comparison cannot run on the console.
This loop's test is a number that the game keeps, with no comparison. In Ruby, every number is true, 0 too. So a `while` on it never stops.
To fix this, compare the number. For a number that is not 0, write `n != 0` or `n > 0`.
```

Write instead:

```ruby
screen :bitmap
left = 3
game_loop do
  left -= 1 while left > 0
end
```

</details>

<details>
<summary>Don't: a loop on plain numbers that never ends. Do: a test that can fail</summary>

Ruby runs a loop on plain values while it builds the game. Every number is true there, so the loop would never end, and VBlank stops the build.

Refused:

```ruby
screen :bitmap
n = 5
n -= 1 while n
game_loop do
  clear_screen :black
end
```

VBlank says:

```
A loop on a number with no comparison cannot run on the console.
This loop's test is a number that the game keeps, with no comparison. In Ruby, every number is true, 0 too. So a `while` on it never stops.
To fix this, compare the number. For a number that is not 0, write `n != 0` or `n > 0`.
```

Write instead:

```ruby
screen :bitmap
n = 5
n -= 1 while n > 0
game_loop do
  clear_screen :black
end
```

</details>

<details>
<summary>Don't: <code>hp + 1</code> on its own line. Do: <code>hp += 1</code></summary>

`hp + 1` makes a new number and does not change `hp`, so the line does nothing.

Refused:

```ruby
screen :bitmap
hp = 3
game_loop do
  hp -= 1 if pressed(:b)
  hp + 1
end
```

VBlank says:

```
You worked out a number and then did nothing with it. So the program is unchanged and the work is thrown away. `flags | 4` gives you a NEW number and leaves `flags` as it was. To change the variable, write `flags |= 4`, and `hp += 1` for `hp + 1`. If you wrote that already, this line is in code that VBlank does not read as a game. To fix this, move the line into your `VBlank.game` block. If the line is in a file of its own, load that file with `VBlank.require_game_file`, not `require_relative`.
```

Write instead:

```ruby
screen :bitmap
hp = 3
game_loop do
  hp -= 1 if pressed(:b)
  hp += 1
end
```

</details>

<details>
<summary>Don't: <code>2**level</code> with a game number as the power. Do: multiply in a loop</summary>

The game can raise a number only to a power written in the code, from 0 to 32.

Refused:

```ruby
screen :bitmap
level = 1
points = 0
game_loop do
  level += 1 if pressed(:a)
  points = 2**level
end
```

VBlank says:

```
This line raises a number to a power that the game works out as it plays. VBlank can only use a power written in the game, from 0 to 32, like `x**2`. To fix this, multiply in a loop.
```

Write instead:

```ruby
screen :bitmap
level = 1
points = 0
game_loop do
  level += 1 if pressed(:a)
  points = 1
  level.times { points *= 2 }
end
```

</details>

<details>
<summary>Don't: <code>speed.round(1)</code>. Do: <code>speed.round</code></summary>

A number the game keeps rounds only to a whole number.

Refused:

```ruby
screen :bitmap
speed = 0.5
shown = 0.0
game_loop do
  speed += 0.25
  shown = speed.round(1)
end
```

VBlank says:

```
`round` with a number of digits is not something a game's number does. It rounds to a whole number only. To fix this, write `round` with no number.
```

Write instead:

```ruby
screen :bitmap
speed = 0.5
shown = 0
game_loop do
  speed += 0.25
  shown = speed.round
end
```

</details>

<details>
<summary>Don't: <code>if ship.x</code> above the game loop, on a number the game works out. Do: test it in the loop</summary>

The code above the game loop runs as Ruby, once, while the game builds. Ruby takes every value as true, and it does not know what the game will hold later. So a test on a number the game works out (a sprite's `x`, a part's field, a game variable), with no comparison, would always build its first side. VBlank stops the build instead. A test with a comparison is stopped too, and a test on a plain Ruby value (a Symbol, `nil`, a number written in the code) is Ruby's own and builds. A test that stands on a line with other code before it, or inside another test, is left to Ruby.

Refused:

```ruby
screen :bitmap
image(:dot, "#" => :white) { "#" }
ship = sprite(:dot, at: [4, 4])
ship.hide if ship.x
game_loop do
end
```

VBlank says:

```
A test on a value the game works out cannot run above the game loop. Ruby takes it as true, so the first side of the test would always be built. To fix this, move the test into the `game_loop` or a `scene`.
```

Write instead:

```ruby
screen :bitmap
image(:dot, "#" => :white) { "#" }
ship = sprite(:dot, at: [4, 4])
game_loop do
  ship.hide if ship.x > 2
end
```

</details>

### Loops and leaving a block

<details>
<summary>Don't: walk a Range with no end, <code>(n..).each</code>. Do: give it an end</summary>

Ruby ends the walk with `break`. The compiler does not build a walk of a Range with no end yet. A Range with no start, `(..n).each`, is refused the same way, and Ruby itself stops a game that walks one.

Refused:

```ruby
screen :bitmap
n = 0
total = 0
game_loop do
  (n..).each { |i| break if i > n + 3 }
  n += 1
end
```

VBlank says:

```
A walk of a Range with no end cannot run on the console yet.
The plain Ruby compiler builds only part of Ruby so far, and this is not in that part.
To fix this, write that part of the game another way, with what the compiler builds.
```

Write instead:

```ruby
screen :bitmap
n = 0
total = 0
game_loop do
  (n..n + 3).each { |i| total += i }
  n += 1
end
```

</details>

### Arrays

<details>
<summary>Don't: whole game numbers and fractions in one Array. Do: <code>.to_f</code></summary>

An Array holds whole numbers or fractions, not both. VBlank reads which from what goes in: its start, and every value that game code puts in with `<<`, `push`, `[]=` and the like. A Float, a name given one, or `.to_f` makes an Array of fractions, and a whole number written out, such as `0`, fits either kind.

Refused:

```rb
screen :bitmap
hp = 3
speeds = Array.new(capacity: 4)
game_loop do
  hp -= 1 if pressed(:a)
  speeds << hp if speeds.size < 4
  speeds << 0.5 if speeds.size < 4
end
```

VBlank says:

```
`speeds` holds numbers with a fraction, since the line at game.rb:7 puts one into it. This line puts in a whole number the game works out, and there is no way to tell what it counts. To fix this, use `.to_f` on the whole number, or `.to_i` on the fraction at game.rb:7.
```

Write instead:

```ruby
screen :bitmap
hp = 3
speeds = Array.new(capacity: 4)
game_loop do
  hp -= 1 if pressed(:a)
  speeds << hp.to_f if speeds.size < 4
  speeds << 0.5 if speeds.size < 4
end
```

</details>

<details>
<summary>Don't: <code>Array.new(capacity: 4, holds: :fraction)</code>. Do: drop <code>holds:</code> (rare)</summary>

In game code, `Array.new` takes only `capacity:`, `width:` and `fast:`. What goes into the Array decides if it holds fractions.

Refused:

```ruby
screen :bitmap
speeds = Array.new(capacity: 4, holds: :fraction)
game_loop do
  speeds << 1 if speeds.size < 4
end
```

VBlank says:

```
`Array.new` is given `holds:`, which it does not take. It takes `capacity:`, `width:` and `fast:`. To fix this, remove it.
```

Write instead:

```ruby
screen :bitmap
speeds = Array.new(capacity: 4)
game_loop do
  speeds << 1.0 if speeds.size < 4
end
```

</details>

<details>
<summary>Don't: index a <code>game_variables</code> Array through its reader. Do: a method (rare)</summary>

An Array named with `game_variables` has one number for each index, made from its first numbers. So VBlank cannot find the number at an index that the game works out.

Refused:

```ruby
class Tally
  game_variables :counts
  attr_reader :counts

  def initialize
    @counts = [0, 0, 0]
  end
end
screen :bitmap
tally = Tally.new
at = 0
game_loop do
  at = (at + 1) % 3
  tally.counts[at] += 1
end
```

VBlank says:

```
This Array holds game variables, and this line takes one at an index that is worked out as the game plays. VBlank made a variable for each index where the Array got its first numbers, so it cannot find this one. To fix this, read the Array at the index in its class, like `def count_at(at) = @counts[at]`, and call that method here.
```

Write instead:

```ruby
class Tally
  game_variables :counts

  def initialize
    @counts = [0, 0, 0]
  end

  def bump(at) = @counts[at] += 1
end
screen :bitmap
tally = Tally.new
at = 0
game_loop do
  at = (at + 1) % 3
  tally.bump(at)
end
```

</details>

<details>
<summary>Don't: give one Array to two parts that both change it. Do: one Array each (rare)</summary>

In Ruby the two parts share one Array. The game keeps an Array for each part, so they cannot share.

Refused:

```ruby
class Tally
  def initialize(counts)
    @counts = counts
  end

  def bump(at) = @counts[at] += 1
end
screen :bitmap
counts = [0, 0, 0]
left = Tally.new(counts)
right = Tally.new(counts)
at = 0
game_loop do
  at = (at + 1) % 3
  left.bump(at)
  right.bump(at)
end
```

VBlank says:

```
`@counts` of a `Tally` holds the same Array as `@counts` of a `Tally` (at tally.rb:3). In Ruby, the two share one Array, so a change through one shows through the other. The game keeps an Array for each, so they cannot share. To fix this, keep the Array in one part, and read it through that part in the other. Or, if each part must have its own numbers, give each part a copy made with `dup`.
```

Write instead:

```ruby
class Tally
  def initialize(counts)
    @counts = counts
  end

  def bump(at) = @counts[at] += 1
end
screen :bitmap
left = Tally.new([0, 0, 0])
right = Tally.new([0, 0, 0])
at = 0
game_loop do
  at = (at + 1) % 3
  left.bump(at)
  right.bump(at)
end
```

</details>

### Hashes

<details>
<summary>Don't: <code>h.keys</code> or <code>h.values</code> of a game Hash that gains or loses keys. Do: ask for a key by name</summary>

When a line adds or deletes a key, the game keeps a number and a yes-or-no for each key the code writes. The list of keys that the Hash holds is known only as the game plays, so `keys`, `values`, a copy and `map` of such a Hash are refused. `key?`, `fetch`, `size` and `each` work.

Refused:

```ruby
screen :bitmap
h = { a: 1 }
n = 0
game_loop do
  n += 1
  h[:b] = n if n > 2
  n = h.keys.size
end
```

VBlank says:

```
`keys` of a Hash that gains or loses a key while the game plays is not built yet on the plain Ruby compiler.
The keys such a Hash holds are known only as the game plays.
To fix this, ask the key you want with `key?`, or walk the Hash with `each`.
```

Write instead:

```ruby
screen :bitmap
h = { a: 1 }
n = 0
game_loop do
  n += 1
  h[:b] = n if n > 2
  n = h.key?(:b) ? 2 : 1
end
```

</details>

<details>
<summary>Don't: change a part's Array of names in game code. Do: <code>game_variables :used</code> (rare)</summary>

A part's Hash or Array that holds only symbols stays a Ruby one: names filled while the part is set up, as `@used |= names` in `initialize`. Game code can ask about it, as `@used.intersect?(AIMS)`, and Ruby answers while it builds the game.

Refused:

```ruby
class Aim
  def initialize(build)
    @used = []
    @used |= %i[left]
    build.func(:aim_right) { @used[0] = :right }
  end
end
```

VBlank says:

```
This line changes `@used` while the game plays. `@used` holds only names, so it stays a plain Ruby value, and the game does not see the change. To fix this, add `game_variables :used` to `Aim`.
```

Write instead:

```ruby
class Aim
  game_variables :used

  def initialize(build)
    @used = []
    @used |= %i[left]
    build.func(:aim_right) { @used[0] = :right }
  end
end
```

</details>

### Arrays of Structs

<details>
<summary>Don't: an Array of <code>Data</code> objects that game code changes. Do: <code>Struct.new</code></summary>

The fields of a `Data` object cannot change, and an Array that game code changes holds things whose fields change.

Refused:

```rb
Spot = Data.define(:x, :y)
screen :bitmap
spots = Array.new(capacity: 8)
game_loop do
  spots << Spot.new(1, 2) if spots.size < 8
  spots.each { |s| draw_rect_at s.x, s.y, 1, 1, :red }
end
```

VBlank says:

```
`spots` holds things made from Spot, which is not a Struct. An Array of things that game code changes holds Structs. To fix this: A `Data` thing cannot change its fields. Make it with `Struct.new`.
```

Write instead:

```ruby
Spot = Struct.new(:x, :y)
screen :bitmap
spots = Array.new(capacity: 8)
game_loop do
  spots << Spot.new(1, 2) if spots.size < 8
  spots.each { |s| draw_rect_at s.x, s.y, 1, 1, :red }
end
```

</details>

<details>
<summary>Don't: <code>sort!</code> on Structs with no <code>&lt;=&gt;</code>. Do: <code>sort_by! { |s| s.y }</code></summary>

A Struct has no order of its own unless it gives a `<=>`.

Refused:

```ruby
Spark = Struct.new(:x, :y)
screen :bitmap
sparks = Array.new(capacity: 8)
game_loop do
  sparks << Spark.new(1, 2) if sparks.size < 8
  sparks.sort!
end
```

VBlank says:

```
comparison of Spark with Spark failed (ArgumentError)
```

Write instead:

```ruby
Spark = Struct.new(:x, :y)
screen :bitmap
sparks = Array.new(capacity: 8)
game_loop do
  sparks << Spark.new(1, 2) if sparks.size < 8
  sparks.sort_by! { |s| s.y }
end
```

</details>

<details>
<summary>Don't: <code>shift</code>, then <code>&lt;&lt;</code>, in one walk. Do: add the new thing after the walk</summary>

A thing taken out inside a walk gives its place back only when the walk ends. So a full Array has no room for the new thing yet, and the game stops on that pass.

Refused:

```ruby
Spark = Struct.new(:x, :y)
screen :bitmap
sparks = Array.new(capacity: 8)
game_loop do
  sparks << Spark.new(1, 2) if sparks.size < 8
  sparks.each do |s|
    sparks.shift if s.y > 5
    sparks << Spark.new(0, 0)
  end
end
```

VBlank says:

```
`sparks` is full: it has room for 8 items, and a console cannot make it bigger. To fix this, take an item out or test its size before you add one, or give it a larger capacity.
```

Write instead:

```ruby
Spark = Struct.new(:x, :y)
screen :bitmap
sparks = Array.new(capacity: 8)
game_loop do
  sparks << Spark.new(1, 2) if sparks.size < 8
  sparks.each { |s| s.y += 1 }
  sparks.shift if sparks.size == 8
  sparks << Spark.new(0, 0)
end
```

</details>

### Parts and instance variables

<details>
<summary>Don't: <code>flock.dots &lt;&lt; Dot.new(...)</code> from outside the class. Do: a method</summary>

The game keeps a part's Array only where code in its own class changes it. Otherwise the Array changes one time, while VBlank builds the game.

Refused:

```ruby
Dot = Struct.new(:x, :y)

class Flock
  attr_reader :dots

  def initialize
    @dots = Array.new(capacity: 8)
  end
end
screen :bitmap
flock = Flock.new
game_loop do
  flock.dots << Dot.new(1, 0) if pressed(:a)
end
```

VBlank says:

```
This line changes `@dots` of a `Flock` with `<<`, from outside its class. VBlank makes the game keep a part's Array only where code in its class changes it. Here it is still a plain Ruby Array, so this line changes it one time, while VBlank builds the game. To fix this, make `@dots` with `Array.new(capacity: 8)`, and add to it in a method of its class, in the same class body, like `def add(number) = @dots << number`. For a Struct, make each thing in that method, like `@dots << Point.new(x, y)`. Then call that method here.
```

Write instead:

```ruby
Dot = Struct.new(:x, :y)

class Flock
  def initialize
    @dots = Array.new(capacity: 8)
  end

  def add(x)
    @dots << Dot.new(x, 0) if @dots.size < 8
  end
end
screen :bitmap
flock = Flock.new
game_loop do
  flock.add(1) if pressed(:a)
end
```

</details>

<details>
<summary>Don't: fill a part's Array from a reopened class. Do: the first body (rare)</summary>

VBlank reads the class body that makes the Array to know what the Array holds. A method in the reopened class does not count. The same message comes for a game loop line that adds to a part's plain Array on every pass, such as `hooks.after { @count += 1 }`.

Refused:

```ruby
Dot = Struct.new(:x, :y)

class Flock
  def initialize
    @dots = []
  end
end

class Flock
  def add(x) = @dots << Dot.new(x, 0)
end
```

VBlank says:

```
This line changes `@dots` with `<<` while the game plays, and `@dots` is still a plain Ruby Array. So it changes one time, while VBlank builds the game. The game keeps the Array when the class body that makes it also adds to it. To fix this, make `@dots` with `Array.new(capacity: 8)`, and add to it in a method of its class, in the same class body, like `def add(number) = @dots << number`. For a Struct, make each thing in that method, like `@dots << Point.new(x, y)`.
```

Write instead:

```ruby
Dot = Struct.new(:x, :y)

class Flock
  def initialize
    @dots = Array.new(capacity: 8)
  end

  def add(x) = @dots << Dot.new(x, 0)
end
```

</details>

<details>
<summary>Don't: make a part above <code>VBlank.game</code> and change its Array. Do: make it inside</summary>

The game keeps a part's Array or Hash only when the part is made inside the game block. A part made above it is made one time, before VBlank builds the game, and a game built for two consoles cannot share it.

A part whose numbers alone change works anywhere. So does an Array of Structs made above it, such as `dots = [Dot.new(3, 0)]`: game code can walk it and change each Struct's numbers, and the Array stays a Ruby Array of the same size.

With this class in `tallies.rb`:

```rb
class Tallies
  def initialize
    @counts = [0, 0, 0]
  end

  def bump(at) = @counts[at] += 1
end
```

Refused:

```rb
VBlank.require_game_file "tallies"

tallies = Tallies.new

VBlank.game "TALLY", consoles: %i[gba] do
  screen :bitmap
  at = 0
  game_loop do
    at = (at + 1) % 3
    tallies.bump(at)
  end
end
```

VBlank says:

```
This line needs the game to keep `@counts` of a `Tallies`. Your code made this `Tallies` outside the `VBlank.game` block, so the game cannot keep `@counts`. To fix this, make the `Tallies` inside the `VBlank.game` block.
```

Write instead:

```rb
VBlank.require_game_file "tallies"

VBlank.game "TALLY", consoles: %i[gba] do
  screen :bitmap
  tallies = Tallies.new
  at = 0
  game_loop do
    at = (at + 1) % 3
    tallies.bump(at)
  end
end
```

</details>

<details>
<summary>Don't: set <code>@open</code> in a method and test it elsewhere. Do: <code>game_variables :open</code></summary>

VBlank cannot see in the source that the game changes `@open`. So Ruby decides the test once, while it builds the game.

Refused:

```ruby
class Door
  def initialize(build)
    @open = false
    build.func(:open_door) { open! }
    build.func(:draw_door) { build.draw_rect_at 0, 0, 4, 4, :green if @open }
  end

  def open! = @open = true
end
```

VBlank says:

```
`@open` is changed while the game plays (at door.rb:8), and a test on it decides what the game does (at door.rb:5). `@open` is a plain Ruby value, so the game does not see the change. Ruby decided the test once, while it built the game, from the value (`true` or `false`) it held then. To fix this, add `game_variables :open` to Door.
```

Write instead:

```ruby
class Door
  game_variables :open

  def initialize(build)
    @open = false
    build.func(:open_door) { open! }
    build.func(:draw_door) { build.draw_rect_at 0, 0, 4, 4, :green if @open }
  end

  def open! = @open = true
end
```

</details>

<details>
<summary>Don't: make a Struct under an <code>if</code> and use it after. Do: make it above the loop</summary>

In Ruby, the line after the `if` can use the Struct that an earlier pass made. VBlank cannot follow which one.

Refused:

```rb
Point = Struct.new(:x, :y)
screen :bitmap
hp = 3
game_loop do
  hp -= 1 if pressed(:a)
  if hp > 1
    point = Point.new(5, 5)
  end
  draw_rect_at point.x, 5, 2, 2, :white
end
```

VBlank says:

```
This line uses `x` of an object of `Point` that game code makes again on each pass. The code that makes it is in another place than this line: under an `if` that ends before this line, or in the game loop, another `func` or a scene. So in Ruby this line can use the object from an earlier pass, and VBlank cannot follow which one. To fix this, make the `Point` above the game loop, or keep it in an instance variable, like `@point ||= Point.new(...)`.
```

Write instead:

```ruby
Point = Struct.new(:x, :y)
screen :bitmap
hp = 3
point = Point.new(0, 5)
game_loop do
  hp -= 1 if pressed(:a)
  point.x = 5 if hp > 1
  draw_rect_at point.x, 5, 2, 2, :white
end
```

</details>

<details>
<summary>Don't: sum in a lambda passed with <code>&amp;</code>. Do: <code>@counts.each { ... }</code> (rare)</summary>

VBlank cannot tell what a lambda or a helper walks before it runs. So a local that the block changes cannot be a game number.

Refused:

```ruby
class Tally
  def initialize(build)
    @counts = [0, 0, 0]
    build.func(:count_up) { @counts[1] += 1 }
    build.func(:add_up) { build.draw_rect_at total, 0, 2, 2, :white }
  end

  def total
    sum = 0
    add = ->(c) { sum += c }
    @counts.each(&add)
    sum
  end
end
```

VBlank says:

```
This line changes `sum` in a block, by a number the game works out as it plays. VBlank cannot tell what the block walks before it runs, so `sum` cannot be a game number. The game would keep only the last change. To fix this, walk the Array by its instance variable in this method, like `@things.each`.
```

Write instead:

```ruby
class Tally
  def initialize(build)
    @counts = [0, 0, 0]
    build.func(:count_up) { @counts[1] += 1 }
    build.func(:add_up) { build.draw_rect_at total, 0, 2, 2, :white }
  end

  def total
    sum = 0
    @counts.each { |c| sum += c }
    sum
  end
end
```

</details>

<details>
<summary>Don't: read a part's Array, then change it by its reader. Do: a method (rare)</summary>

A line that changes a part's Array through its reader makes the Array the game's for that one part, and the first use in game code must be that line. Code that reads the Array before the change gets a plain Ruby Array, which does not see the change.

Refused:

```ruby
class Tally
  attr_reader :counts

  def initialize
    @counts = [0, 0, 0]
  end
end
screen :bitmap
tally = Tally.new
at = 0
game_loop do
  draw_rect_at tally.counts[0], 0, 2, 2, :white
  at = (at + 1) % 3
  tally.counts[at] += 1
end
```

VBlank says:

```
This line changes `@counts` of a `Tally` as the game plays, or reads it at an index the game works out. Game code reads it before this line (at tally.rb:2), and there it is a plain Ruby Array: it keeps the numbers Ruby gave it, so it does not see this change. To fix this, change the Array in a method of its class, like `def bump(at) = @counts[at] += 1`, and call that method here.
```

Write instead:

```ruby
class Tally
  attr_reader :counts

  def initialize
    @counts = [0, 0, 0]
  end

  def bump(at) = @counts[at] += 1
end
screen :bitmap
tally = Tally.new
at = 0
game_loop do
  draw_rect_at tally.counts[0], 0, 2, 2, :white
  at = (at + 1) % 3
  tally.bump(at)
end
```

</details>

<details>
<summary>Don't: <code>@counts.first(2)</code> or <code>@counts[0..]</code> of named numbers. Do: one item (rare)</summary>

In Ruby the part is a copy. Here it holds the same game numbers, so a change to it changes the Array too.

Refused:

```ruby
class Tally
  game_variables :counts

  def initialize(build)
    @counts = [0, 0, 0]
    build.func(:count_up) { @counts[1] += 1 }
    build.func(:show) { build.draw_rect_at @counts.first(2).sum, 0, 2, 2, :red }
  end
end
```

VBlank says:

```
This Array holds game variables, and this line takes a part of it, like `counts[0..]` or `counts.first(2)`. In Ruby the part is a copy, but here it would hold the same variables, so a change to it would change the Array too. To fix this, read the items one at a time, like `counts[0]`.
```

Write instead:

```ruby
class Tally
  game_variables :counts

  def initialize(build)
    @counts = [0, 0, 0]
    build.func(:count_up) { @counts[1] += 1 }
    build.func(:show) { build.draw_rect_at @counts[0] + @counts[1], 0, 2, 2, :red }
  end
end
```

</details>

<details>
<summary>Don't: copy named numbers, as in <code>@counts.dup</code>. Do: read one item (rare)</summary>

In Ruby the copy is its own Array. Here it holds the same game numbers. This includes `clone`, `rotate`, `values_at`, `+`, `[*counts]` and `Array.new(counts)`.

Refused:

```ruby
class Tally
  game_variables :counts

  def initialize(build)
    @counts = [0, 0, 0]
    build.func(:count_up) { @counts[1] += 1 }
    build.func(:show) { build.draw_rect_at @counts.dup[1], 0, 2, 2, :red }
  end
end
```

VBlank says:

```
This Array holds game variables, and this line takes a copy of it, like `counts.dup` or `counts.reverse`. In Ruby the copy is its own. Here the copy would hold the same variables, so a change to it would change the Array too. To fix this, read the items one at a time, like `first = counts[0]`.
```

Write instead:

```ruby
class Tally
  game_variables :counts

  def initialize(build)
    @counts = [0, 0, 0]
    build.func(:count_up) { @counts[1] += 1 }
    build.func(:show) { build.draw_rect_at @counts[1], 0, 2, 2, :red }
  end
end
```

</details>

<details>
<summary>Don't: <code>Counter.new</code> in the game loop. Do: <code>@counter ||= Counter.new</code></summary>

The game loop runs every frame, and in Ruby each new part starts again from `initialize`. So a part whose numbers or Arrays change cannot be made there. A part whose numbers never change, such as a spot that only answers questions, can be made anywhere.

Refused:

```ruby
class Counter
  attr_reader :n

  def initialize
    @n = 0
  end

  def bump = @n += 1
end
screen :bitmap
game_loop do
  counter = Counter.new
  counter.bump
  draw_rect_at counter.n, 0, 2, 2, :white
end
```

VBlank says:

```
This line makes a new `Counter` in code that runs every frame. Its numbers change as the game plays, and in Ruby each new one starts again from `initialize`. To fix this, make it above the game loop, or keep it in an instance variable, like `@part ||= Counter.new(...)`, so it is made one time.
```

Write instead:

```ruby
class Counter
  attr_reader :n

  def initialize
    @n = 0
  end

  def bump = @n += 1
end
screen :bitmap
game_loop do
  counter = (@counter ||= Counter.new)
  counter.bump
  draw_rect_at counter.n, 0, 2, 2, :white
end
```

</details>

<details>
<summary>Don't: <code>plan unless @planned</code> to make a part one time. Do: <code>@plan ||= plan</code></summary>

In Ruby, `plan unless @planned` runs `plan` one time when `plan` sets `@planned`. VBlank builds code that runs every frame as if every pass can run it, so a part that `plan` makes there is made on every pass. Keep it with `||=` instead. If `plan` only makes the part, keep the part (`@buffer ||= Buffer.new`). If `plan` also changes the part, keep what `plan` gives, and give back something that is not `nil` or `false`.

Refused:

```ruby
class Buffer
  attr_reader :filled

  def initialize
    @filled = 0
  end

  def place = @filled += 1
end

class Bonus
  def initialize(build) = @build = build

  def step
    plan unless @planned
    @build.call :bonus_count
  end

  def plan
    @planned = true
    buffer = Buffer.new
    buffer.place
    filled = buffer.filled
    @build.func(:bonus_count) { @build.draw_rect_at filled, 0, 2, 2, :white }
    buffer
  end
end
screen :bitmap
bonus = Bonus.new(self)
func(:bonus_frame) { bonus.step }
game_loop { call :bonus_frame }
```

VBlank says:

```
This line makes a new `Buffer` in code that runs every frame. A test on `@planned` stops this code after the first pass, because this code sets `@planned`. Ruby runs this line one time. But VBlank builds code that runs every frame as if every pass can run it. To fix this, keep the part in an instance variable, like `@part ||= Buffer.new(...)`. If the method that makes the part also changes it, keep what that method gives, like `@plan ||= plan(...)`. Then remove the test on `@planned`.
```

Write instead:

```ruby
class Bonus
  def step
    @plan ||= plan
    @build.call :bonus_count
  end
end
```

</details>

<details>
<summary>Don't: keep two different things in one name with <code>||=</code>. Do: a name each</summary>

Ruby keeps what the line that runs first makes, and VBlank cannot know which line that is.

Refused:

```rb
Bat = Struct.new(:x)
Rat = Struct.new(:x)
screen :bitmap
game_loop do
  @enemy ||= Bat.new(1) if pressed(:a)
  @enemy ||= Rat.new(2)
  @enemy.x += 1
end
```

VBlank says:

```
`@enemy` keeps `Bat.new(1)` on one line (at game.rb:5), and `Rat.new(2)` on this line. In Ruby, `@enemy` keeps what the line that runs first makes as the game plays, and VBlank cannot know which line that is. To fix this, keep each one in a name of its own, or make `@enemy` above the game loop.
```

Write instead:

```ruby
Bat = Struct.new(:x)
Rat = Struct.new(:x)
screen :bitmap
game_loop do
  @bat ||= Bat.new(1)
  @rat ||= Rat.new(2)
  @rat.x += 1
end
```

</details>

<details>
<summary>Don't: give <code>@point</code> a new Struct after game code read it. Do: change its fields</summary>

In Ruby, the read gets the Struct that an earlier pass gave `@point`, and VBlank cannot follow that.

Refused:

```rb
Point = Struct.new(:x, :y)
screen :bitmap
@point = Point.new(1, 1)
game_loop do
  @point.x += 1
  draw_rect_at @point.x, @point.y, 2, 2, :white
  @point = Point.new(1, 1) if @point.x > 100
end
```

VBlank says:

```
This line gives `@point` a new `Point`, and game code read the `Point` that `@point` held before. In Ruby, that read gets the `Point` an earlier pass gave `@point`. VBlank cannot follow that. To fix this, keep one `Point` and change its fields, like `@point.x = 1`.
```

Write instead:

```ruby
Point = Struct.new(:x, :y)
screen :bitmap
@point = Point.new(1, 1)
game_loop do
  @point.x += 1
  draw_rect_at @point.x, @point.y, 2, 2, :white
  @point.x = 1 if @point.x > 100
end
```

</details>

<details>
<summary>Don't: freeze a Struct that holds game numbers. Do: leave it unfrozen (rare)</summary>

This is for a Struct or Data class from a file loaded with plain `require`. VBlank must change the object to keep the numbers in its fields.

Refused:

```rb
require_relative "point"          # Point = Struct.new(:x, :y)

VBlank.game "FROZEN", consoles: %i[gba] do
  screen :bitmap
  hp = 0
  game_loop do
    hp += 1
    point = Point.new(hp, 0).freeze
    draw_rect_at point.x, point.y, 2, 2, :white
  end
end
```

VBlank says:

```
Game code uses an object of `Point` that is frozen, or is in something frozen (Point). Its fields hold numbers the game works out, and VBlank must change the object to keep them. To fix this, do not freeze it.
```

Write instead:

```rb
require_relative "point"          # Point = Struct.new(:x, :y)

VBlank.game "FROZEN", consoles: %i[gba] do
  screen :bitmap
  hp = 0
  game_loop do
    hp += 1
    point = Point.new(hp, 0)
    draw_rect_at point.x, point.y, 2, 2, :white
  end
end
```

</details>

<details>
<summary>Don't: read a Data object as <code>it</code> or <code>_1</code>. Do: name the parameter (rare)</summary>

This is for a Data class from a file loaded with plain `require`. VBlank must give the block a copy of the object, and it can only do that for a named parameter.

Refused:

```rb
require_relative "spot"           # Spot = Data.define(:x, :y)

VBlank.game "SPOTS", consoles: %i[gba] do
  screen :bitmap
  hp = 0
  game_loop do
    hp += 1
    spots = [Spot.new(hp, 0)]
    spots.each { draw_rect_at it.x, it.y, 2, 2, :white }
  end
end
```

VBlank says:

```
This block reads an object of `Spot` as `it` or `_1`. Its fields hold numbers the game works out. VBlank must give the block a copy of the object to keep them. To fix this, name the block's parameter, like `{ |point| ... }`.
```

Write instead:

```rb
require_relative "spot"           # Spot = Data.define(:x, :y)

VBlank.game "SPOTS", consoles: %i[gba] do
  screen :bitmap
  hp = 0
  game_loop do
    hp += 1
    spots = [Spot.new(hp, 0)]
    spots.each { |spot| draw_rect_at spot.x, spot.y, 2, 2, :white }
  end
end
```

</details>

### Setting values

<details>
<summary>Don't: set <code>score</code> above <code>VBlank.game</code> and change it inside. Do: set it inside</summary>

A number set outside the game block changes one time, while VBlank builds the game. The game never sees the change.

Refused:

```rb
score = 0

VBlank.game "SCORE", consoles: %i[gba] do
  screen :bitmap
  game_loop do
    score += 1 if pressed(:a)
  end
end
```

VBlank says:

```
`score` is set outside the game block, so the game cannot change it. To fix this, move the line that sets `score` into the block.
```

Write instead:

```rb
VBlank.game "SCORE", consoles: %i[gba] do
  screen :bitmap
  score = 0
  game_loop do
    score += 1 if pressed(:a)
  end
end
```

</details>

### Reaching outside the game

<details>
<summary>Don't: <code>eval</code>, <code>system</code> and the like in game code. Do: plain code</summary>

These reach outside the game, and a console cannot run them.

Refused:

```ruby
screen :bitmap
hp = 3
game_loop do
  hp -= 1
  eval("1")
end
```

VBlank says:

```
`eval` cannot run on the console.
The game runs on the console, and the console has no Ruby to read text as code.
To fix this, do this work above the game block, or write the code out.
```

Write instead:

```ruby
screen :bitmap
hp = 3
game_loop do
  hp -= 1
end
```

</details>

<details>
<summary>Don't: a library such as <code>JSON</code> in game code. Do: use it above the block</summary>

The game block tells what the game does as it plays, and a library outside the game cannot run there.

Refused:

```ruby
screen :bitmap
hp = 3
game_loop do
  hp -= 1
  hp = JSON.parse("[1]").first
end
```

VBlank says:

```
`JSON` is not part of your game, so this block cannot use it. This block describes what the game does as it plays. If you need `JSON` while building, use it above the block and keep the result in a constant. If this library is safe here, add it with `allow:`.
```

Write instead:

```ruby
screen :bitmap
hp = 3
game_loop do
  hp -= 1
  hp = 1
end
```

</details>

<details>
<summary>Don't: <code>instance_variable_get(:@hp)</code>. Do: <code>@hp</code></summary>

Game code calls a method by its name, and reads an instance variable by its name.

Refused:

```ruby
screen :bitmap
@hp = 3
shown = 0
game_loop do
  @hp -= 1 if pressed(:a)
  shown = instance_variable_get(:@hp)
end
```

VBlank says:

```
`instance_variable_get` cannot run on the console.
The console calls a method or reads a place only by the name written in the game.
To fix this, call the method by its name, or do this above the game block.
```

Write instead:

```ruby
screen :bitmap
@hp = 3
shown = 0
game_loop do
  @hp -= 1 if pressed(:a)
  shown = @hp
end
```

</details>

## Builds, but surprises you

These lines build with no message. They do something that a Ruby reader does not expect.

<details>
<summary>Don't: <code>if hp</code> to test for 0. Do: <code>if hp != 0</code></summary>

In Ruby every number is true, even 0. So the test is always true, as Ruby says.

```ruby
screen :bitmap
hp = 0
seen = 0
game_loop do
  seen += 1 if hp            # always true
end
```

```ruby
screen :bitmap
hp = 0
seen = 0
game_loop do
  seen += 1 if hp != 0
end
```

</details>

<details>
<summary>Don't: <code>Ball.new(selection: @menu.selection)</code> for a number the game changes. Do: hand over the menu</summary>

Code above the game verbs runs as Ruby, once, while the game builds. A number that it hands to a part is copied there. The part keeps that number and does not follow the menu when the game changes it, as Ruby does. The build warns, naming the line and the number: `@menu.selection` is 2 here, and the game changes it as it plays.

Hand the part the object, and read the number where the part uses it. To keep the number that the menu has now on purpose, write `.dup` after it: `@menu.selection.dup`.

```ruby
class Menu
  attr_reader :selection

  def initialize = @selection = 2
  def move(by) = @selection += by
end

class Ball
  def initialize(selection: nil, menu: nil)
    @selection = selection
    @menu = menu
  end

  def selection = @menu ? @menu.selection : @selection
end

# Warns, and the ball keeps 2:
#   @ball = Ball.new(selection: @menu.selection)
# The ball reads the menu where it uses the number, or keeps the start value on purpose:
#   @ball = Ball.new(menu: @menu)
#   start = @menu.selection.dup
```

The warning sees a number that a reader (`attr_reader`, or a method whose last line is one field) answers, where the line hands it on whole: an argument of `new`, a setter or `<<`, or the right side of `=`. It reads the game block and the `initialize` of each part and scene class (and the methods of the same class that it calls), and the menu must be in an instance variable, or in a local of the game block. It does not see a menu that is a parameter, a field read as `@selection`, a number worked out first (`@menu.selection + 1`), or a part made as the game plays.

</details>

<details>
<summary>Don't: <code>x / 2</code> on a negative game number. Do: <code>x.divmod(2)</code></summary>

`/` on a game number rounds toward zero: `-7 / 2` is -3. Ruby rounds down and gives -4. `divmod` gives Ruby's answer.

```ruby
screen :bitmap
x = -7
half = 0
game_loop do
  x -= 1 if pressed(:a)
  half, _ = x.divmod(2)      # -4 for -7, as in Ruby
end
```

</details>

<details>
<summary>Don't: <code>puts hp</code> to see a number. Do: <code>draw_number</code></summary>

`puts` and other harmless Ruby in a game block run once, while VBlank builds the game. They do not run as the game plays.

```ruby
screen :bitmap
hp = 3
game_loop do
  hp -= 1 if pressed(:a)
  clear_screen :black
  draw_number hp, 10, 10, :white
end
```

</details>

<details>
<summary>Don't: push onto a full Array. Do: test <code>size</code> first</summary>

A push onto a full Array stops the game with an error that names the Array. Ruby makes the Array bigger. This is true for an Array of numbers and an Array of Structs.

```ruby
screen :bitmap
trail = Array.new(capacity: 8)
game_loop do
  trail << 1 if trail.size < 8
end
```

</details>

<details>
<summary>Don't: <code>draw_number</code> each frame on a tiled screen. Do: write it once</summary>

On a tiled screen, `draw_number` draws its number again each frame. Ruby draws it once.

Write the line once, above the game loop or in a scene. For an item, as in `shown[at]`, the game reads `at` again each frame too.

```ruby
screen :tiled
score = 0
draw_number score, 8, 8, :white, digits: 3
game_loop do
  score += 1 if pressed(:a)
end
```

</details>

<details>
<summary>Don't: read a local that you gave to a part. Do: read it through the part (rare)</summary>

The part holds the list that the game keeps. The local `src` still holds the Ruby Array, with the numbers from the time of the build.

```ruby
class Tally
  attr_reader :counts

  def initialize(counts)
    @counts = counts
  end
end
src = [0, 0, 0]
tally = Tally.new(src)
# tally.counts[at] += 1 in game code, then:
# src[1]           Ruby's number, from the build
# tally.counts[1]  the game's number
```

</details>

<details>
<summary>Don't: expect one writer name to change one class. Do: nothing (rare)</summary>

Game code such as `dial.level += 3` makes `level` a game number in every part that has a writer `level=`, in every game file that the game loads. This changes the cost and the layout of a save. It does not change the answers.

```ruby
class Dial
  attr_accessor :level

  def initialize
    @level = 0
  end
end
```

</details>

<details>
<summary>Don't: set a lasting count inside <code>game_loop</code>. Do: set it above the loop</summary>

A name first set inside a game block is set again every time the block runs, so it starts again on each pass. The names of a method are set each time the method runs, as in Ruby.

```ruby
screen :bitmap
total = 0                  # lasts: set once, above the loop
game_loop do
  this_pass = 0            # starts at 0 on every pass
  this_pass += 1
  total += this_pass
end
```

</details>

<details>
<summary>Don't: change a method's argument to change the caller's number. Do: return it</summary>

A method's argument is a copy, so a change inside the method leaves the number of the caller as it was. The build warns about such a line.

```ruby
class Medic
  def heal(hp)
    hp += 1                # changes the copy only
    hp
  end
end
# In game code: hp = medic.heal(hp), not medic.heal(hp) alone
```

</details>

<details>
<summary>Don't: expect <code>"HP #{hp}"</code> to fit the number. Do: give <code>digits:</code></summary>

A number in drawn text takes the room that `draw_number` gives it: 4 digits unless `digits:` gives another size. The number is drawn at the right of that room, so a shorter number leaves a gap before it.

```ruby
screen :bitmap
hp = 3
game_loop do
  hp -= 1 if pressed(:a)
  clear_screen :black
  draw_text "HP #{hp}", 10, 10, :white, digits: 1
end
```

</details>

<details>
<summary>Don't: expect every instance variable to be the game's. Do: change it in game code</summary>

VBlank finds the game's instance variables in the source. One is the game's when a line works it out from what it holds (`@lit = 1 - @lit`, `@ticks += 1`, `@counts[at] += 1`), wherever that line is, or when a line sets it inside a game block.

Any other instance variable is plain Ruby. A game one is plain Ruby too until game code first reads or changes it, so a count bumped while building stays a Ruby number there. From then on, game code reads the game's number, even a routine that comes before the one that changes it.

```ruby
screen :bitmap
@ticks = 0
@ticks += 1                # while building: a Ruby number, now 1
game_loop do
  @ticks += 1              # the game's number, which starts at 1
end
```

</details>

<details>
<summary>Don't: put 200 in a <code>width: :byte</code> list. Do: keep numbers that fit</summary>

A number too big for the slot keeps its low bits, with no error. 200 in a `:byte` reads back as -56.

```ruby
screen :bitmap
small = Array.new(4, 0, width: :byte)
game_loop do
  small[0] = 100
end
```

</details>

<details>
<summary>Don't: <code>&lt;&lt;</code> in a walk where a called routine took a place. Do: add after (rare)</summary>

A thing taken out inside a walk gives its place back only when the walk ends. So a `<<` in a walk that needs a place that a routine the walk called took out stops the game, with a message. A `<<` in an `each` of an Array with room joins it at once, and the same walk visits it, as Ruby's does.

```ruby
Spark = Struct.new(:x, :y)
screen :bitmap
sparks = Array.new(capacity: 8)
game_loop do
  sparks.each { |s| s.y += 1 }
  sparks << Spark.new(0, 0) if sparks.size < 8   # after the walk
end
```

</details>

<details>
<summary>Don't: keep a part in a part that is made every pass. Do: keep both (rare)</summary>

A part kept by another part with `||=` is kept only if that other part is kept too. A part made on every pass makes what it keeps on every pass as well.

```ruby
class Keeper
  def counter = (@counter ||= Counter.new)
end
# In the game loop: keeper = (@keeper ||= Keeper.new), not keeper = Keeper.new
```

</details>

<details>
<summary>Don't: expect a kept part's <code>initialize</code> to run each pass. Do: nothing (rare)</summary>

A part kept with `||=` is made once. So what its `initialize` gives another part goes in once, while VBlank builds the game, as in Ruby: a block it adds to the Array of another part (`hooks.after { @count += 1 }`), or names (`costume.wear(%i[crouch leap])`). The block then runs wherever the other part runs it, on every pass.

A push in `initialize` into an Array that the part was given runs each time the line that makes the part runs, as in Ruby. So does all else that `initialize` does in the game, such as drawing or putting up a picture.

```ruby
class Hopper
  def initialize(hooks)
    @count = 0
    hooks.after { @count += 1 }   # added once, run on every pass
  end
end
```

</details>

## What costs more

These lines build and work, and cost the console more memory or more time than you can expect. Some plain Ruby lines need a hidden number that the game keeps for them, and `rom.profile` lists every line that makes one, with what it costs.

<details>
<summary>Don't: give a handed number another in game code to change its owner. Do: change it through its owner</summary>

`@spot = cursor.at`, then `@spot = 0` in game code, keeps a hidden number for `@spot`: one word of quick memory. The cursor keeps its number, as in Ruby. If you mean to move the cursor, write `cursor.at = 0`. If you only read the number, keep it in a plain local, or read `cursor.at` where you use it.

```ruby
# A cursor, and a marker that starts where the cursor is
class Cursor
  game_variables :at
  attr_accessor :at

  def initialize = @at = 3
end

class Marker
  def initialize(cursor) = @spot = cursor.at
  def jump = @spot = 0

  attr_reader :spot
end
screen :bitmap
cursor = Cursor.new
marker = Marker.new(cursor)
game_loop do
  marker.jump if pressed(:a)
  cursor.at += 1 if pressed(:right)
  draw_rect_at marker.spot, cursor.at, 4, 4, :green
end
```

</details>

<details>
<summary>Don't: <code>item = trail.shift</code> when you can avoid it. Do: <code>trail.first</code>, then <code>shift</code></summary>

`item = trail.shift` keeps the dropped item in a hidden number: one word of quick memory, and a copy each time the line runs. `trail.shift` on its own keeps nothing.

```ruby
screen :bitmap
trail = Array.new(4, 0, capacity: 4)
item = 0
game_loop do
  item = trail.first
  trail.shift
  trail << item
end
```

</details>

<details>
<summary>Don't: <code>sum</code> or <code>max</code> of a long list on every pass. Do: keep a running total</summary>

`sum`, `min`, `max`, `include?` and `==` with an Array look at every item, so they cost more the more items the Array holds.

```ruby
# Add up a growing list, and find its best
screen :bitmap
scores = Array.new(capacity: 8)
total = 0
best = 0
game_loop do
  if scores.size < 8
    scores << 3
    total += 3               # a running total costs one addition
  end
  best = scores.max
  scores.each_with_index { |score, at| draw_rect_at at * 10, 100 - score, 8, score, :green }
end
```

</details>

<details>
<summary>Don't: <code>sort!</code> a list on every pass that rarely changes. Do: sort when it changes</summary>

A sort moves items back one at a time. So it costs little for a list that is nearly in order, and more the more items move.

`rom.profile` lists each line that sorts and what it costs. For the smallest item alone, `min` costs less. On an Array of Structs, `sort!` by the `<=>` of the Struct costs the same as `sort_by!`.

```ruby
screen :bitmap
scores = Array.new(5, 0)
t = 0
game_loop do
  t += 1
  if pressed(:a)
    scores[t % 5] = (t * 37) % 100
    scores.sort!             # only when a score changes
  end
end
```

</details>

<details>
<summary>Don't: expect a counting loop to be a loop. Do: write `repeat(n)` where the room matters</summary>

When every number of `n.times`, `upto`, `downto`, `step`, `each` on a range or `for` is known while building, a count of 64 or fewer writes the body out once for each time round. That is the fastest form: a loop the game runs counts and goes back on every round, and works out each number that counts up with `i`, which rounds written out do not. Above 64, the body is one loop that the game runs, with its count known, and it costs the room of one round. `repeat(n) { |i| ... }` makes that loop at any count.

When a count or an end is a number the game keeps, the loop is a loop in the game, and it goes round as many times as the number holds when the loop starts.

```ruby
screen :bitmap
lives = 3
game_loop do
  clear_screen :black
  lives -= 1 if pressed(:a)
  lives.times { |i| draw_rect_at 10 + (i * 20), 10, 8, 8, :blue }   # a loop in the game
  2.times { |i| draw_rect_at 10 + (i * 20), 30, 8, 8, :green }      # written out two times
end
```

</details>

<details>
<summary>Don't: copy a game number into a field far from where you read it. Do: read it near</summary>

A field keeps its own copy of a number, and that copy is a hidden number, which `rom.profile` lists. It costs nothing when all of these are true: the field was given numbers the game keeps (not the item of an Array, and not a button), it is read in the same block as that line, the lines between only draw, test or change other numbers, and no `on_tick` of a timer changes those numbers.

```ruby
Point = Struct.new(:x, :y)
screen :bitmap
score = 0
point = Point.new(score, 50)
game_loop do
  score += 1
  point.x = score
  draw_rect_at point.x, point.y, 2, 2, :white   # read in the same block: no copy kept
end
```

</details>

<details>
<summary>Don't: fill an Array in a kept part's <code>initialize</code>. Do: make the part above</summary>

A part kept with `||=` starts from the numbers that its `initialize` gives. What its `initialize` puts into an Array that it makes there goes in on the first pass only.

A hidden number keeps that to one time, `rom.profile` names it, and a save that keeps the Array keeps that number too. To skip it, make the part above the game loop.

```ruby
class Flock
  def initialize
    @dots = Array.new(capacity: 8)
    @dots << 0                    # goes in on the first pass only
  end
end
# In the game loop: flock = (@flock ||= Flock.new). Above the loop, no hidden number.
```

</details>

<details>
<summary>Don't: a big list in full words if its numbers are small. Do: <code>width:</code>, <code>narrow</code></summary>

Two settings of `Array.new` can be left out, and change only what the list costs:

- `width: :byte` or `width: :half` keeps each item in less memory. A number too big for the slot keeps its low bits (see [Builds, but surprises you](#builds-but-surprises-you)).
- `fast: true` or `fast: false` puts the list in the quick memory or in the roomy one. It changes only how long a read takes.

In the block of a Struct, `narrow :x, :y` keeps each of those fields in half a word, and `narrow kind: :byte` keeps one in a byte, for a big Array of Structs. `narrow place_x: :unsigned_half` keeps a number from 0 to 65535 in half a word.

```ruby
screen :bitmap
small = Array.new(64, 0, width: :byte, fast: false)
game_loop do
  small[0] += 1
end
```

</details>

## When plain Ruby is not enough

`var :name, start` makes a game number directly, and a game needs it only to keep a number narrow.

```ruby
screen :bitmap
flag = var :flag, 0, width: :byte
game_loop do
  flag.store!(1) if pressed(:a)
end
```

Anything else that seems to need a lower-level verb or VBlank's own classes is a gap in VBlank: report it with the line that did the wrong thing.
