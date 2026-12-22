# Plain Ruby in a game

Write the game as Ruby. Setup runs once, as Ruby, while VBlank builds the game, and the code in the game blocks (`game_loop`, `scene`, `func`, `every`, `after`, `repeat`, `each_pass`, a timer's `on_tick` and a menu's `item`) is compiled from its tree and played by the console every frame. A name that game code changes is a number the game keeps. A name nothing in game code changes stays plain Ruby and costs nothing.

```ruby
screen :bitmap
size = 8 * 2               # worked out once, while building
hp = 3                     # a number the game keeps
game_loop do
  hp -= 1 if pressed(:a)   # tested and changed on every pass
  clear_screen :black
  draw_rect_at 10, 10, size, size, :red if hp > 0
  draw_text "HP #{hp}", 10, 60, :white, digits: 2
end
```

Numbers, `if`, `while` and `each` loops, `case`, Arrays, Hashes, Structs and small classes with methods work as Ruby says. What cannot work stops the build with a message that names the line and says what to write instead. The compiler explains each gap at build time, in its own message, so this page lists only what it refuses most often. `plain_ruby:` is gone from `VBlank.game`: there is one way to build plain Ruby, and a game that names the setting is told to take it out.

`zip` of Arrays that setup makes and the game never changes is built: `names.zip(spots).each { |name, spot| ... }` walks two Arrays side by side, as Ruby does, and an Array that is shorter gives nil for the pairs it has no item for. `zip` of an Array the game changes is refused.

Setup can make its lines in a loop, such as `Array.new(3) { |i| draw_number i, 8 + (i * 24), 8, :white }` or `names.map.with_index { |name, i| ... }`. Some lines read a number again on each frame, for example a number on the HUD of a tiled screen, or the `rate:` of a sprite. In a loop, such a line can use the number of the loop. It can also use values that the game never changes. Do not set a local in the loop from a number that the game changes, such as `n = score`. The local keeps its first value, and the line shows that value on each frame. To show the number as it changes, give the line the number itself: `draw_number score, 8, 8, :white`.

## Refused

Each row below stops the build at that line, before anything is built. The message names the file and the line, which this page leaves out. A test (`test/all/vblank/test_plain_ruby_guide.rb`) builds each example and fails if a refused one builds, or if its message is not the one quoted.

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
<summary>Don't: walk a Range with no start, <code>(..n).each</code>. Do: give it a start</summary>

Ruby cannot walk a Range with no start, and stops a game that tries. A Range with no end, `(n..).each`, is fine: it goes on until the block leaves it with `break`, as in Ruby. The build counts such a walk for a few seconds and refuses one that is not left by then. A `break` that gives a value out of a walk the game plays is refused like any: set a variable, then `break` alone. A walk from a fraction stops the game, as in Ruby (`can't iterate from Float`).

Refused:

```ruby
screen :bitmap
n = 0
total = 0
game_loop do
  (..n).each { |i| break if i > n + 3 }
  n += 1
end
```

VBlank says:

```
A walk of a Range with no start. Ruby cannot walk a Range with no start either.
To fix this, give the Range a start.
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

## When plain Ruby is not enough

`var :name, start` makes a game number directly, and a game needs it only to keep a number narrow.

```ruby
screen :bitmap
flag = var :flag, 0, width: :byte
game_loop do
  flag = 1 if pressed(:a)
end
```

Anything else that seems to need a lower-level verb or VBlank's own classes is a gap in VBlank: report it with the line that did the wrong thing.
