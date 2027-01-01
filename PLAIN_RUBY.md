# Plain Ruby in a game

Your game is a Ruby program. You write it with variables, `if`, Arrays and Structs, as you write any Ruby. VBlank turns it into a game for a real console, and you do not have to learn how the console works first.

## A whole game

Move the basket left and right, and catch the apples as they fall. This is the whole file.

```ruby picture=loop frames=150 hold=right:15-30,left:40-55,left:85-95
require "vblank"

Catch = VBlank.game "CATCH", consoles: %i[gba] do
  screen :bitmap, tear_free: true
  basket = 105
  apple_x = 100
  apple_y = 0
  score = 0

  game_loop do
    basket -= 4 if held(:left)
    basket += 4 if held(:right)
    basket = basket.clamp(0, 208)

    apple_y += 2
    if apple_y > 138
      caught = apple_x.between?(basket - 8, basket + 32)
      score += 1 if caught
      apple_x = rand(0..232)
      apple_y = 0
    end

    clear_screen :black
    draw_text "SCORE #{score}", 8, 8, :white
    draw_rect_at apple_x, apple_y, 8, 8, :red
    draw_rect_at basket, 146, 32, 8, :yellow
  end
end

Catch.write_if_main
```

First add the gem, `gem "vblank"`, to your game's Gemfile. [Installing](https://vblank.app/docs/getting-started/installing/) gives the whole line, and what the window needs: SDL3. With a Gemfile, write `bundle exec` before `vblank`.

Save it as `catch.rb` and type `vblank run catch.rb` to play it in a window. `ruby catch.rb` makes `build/catch.gba`, which plays on a Game Boy Advance or in an emulator. `held`, `draw_text` and the other drawing words come from VBlank. The rest is Ruby.

## Once, then every frame

A game has two parts. The lines above `game_loop` are setup: they run once, on your computer, while the game is built. The lines inside `game_loop` are the game: the console runs them again and again, sixty times a second.

So do your thinking in setup, with anything Ruby has, and let the game use the answers. Here `Math.sin` works out a wave one time, and the game slides it along. Setup runs only once, so `Time.now` there is the time you built the game.

```ruby picture=loop frames=24
screen :bitmap, tear_free: true
wave = (0...24).map do |i|
  76 + (Math.sin(i * Math::PI / 12) * 50).round
end
step = 0

game_loop do
  step += 1
  clear_screen :black
  24.times do |i|
    y = wave[(i + step) % 24]
    draw_rect_at i * 10, y, 8, 8, :cyan
  end
end
```

## Keep score and lives

Change a number, then put it in a string as you do in Ruby. A whole number in a game goes up to about two billion, and past that it wraps round below zero.

```ruby picture=loop frames=120
screen :bitmap, tear_free: true
score = 0
lives = 3
x = 0

game_loop do
  x += 8
  if x > 232
    x = 0
    score += 10
    lives -= 1 if score % 30 == 0
  end

  clear_screen :black
  draw_text "SCORE #{score}", 8, 8, :white
  draw_text "LIVES #{lives}", 8, 20, :yellow
  draw_rect_at x, 80, 8, 8, :green
end
```

## Make decisions

`if`, `unless`, `case` and `? :` work, and a symbol is a good name for where your game is. Press A to start. As in Ruby, 0 is true, so write `if lives > 0`, not `if lives`.

```ruby picture=loop frames=90 hold=a:30-31
screen :bitmap, tear_free: true
state = :title
x = 0

game_loop do
  clear_screen :black
  case state
  when :title
    draw_text "PRESS A", 96, 76, :white
    state = :run if pressed(:a)
  when :run
    x = (x + 4) % 240
    draw_rect_at x, 76, 10, 10, :red
  end
end
```

A test can also pick what a line is given: a name, a number, a String or a setting such as `leading_zeros:`, written on the line or kept in a variable first, for any verb and for your own methods.

```ruby picture=loop frames=40
screen :bitmap, tear_free: true
beat = 0

game_loop do
  beat += 1
  hurt = beat % 40 < 20
  clear_screen :black
  draw_text "HI", 112, 76, (hurt ? :red : :white)
end
```

## Repeat things

`times`, `each` and ranges work as you expect, and so do `next` to go on to the following turn
and `break` to leave the loop. Here one loop draws eight bars that rise and fall.

```ruby picture=loop frames=50
screen :bitmap, tear_free: true
beat = 0

game_loop do
  beat += 2
  clear_screen :black
  8.times do |col|
    tall = (beat + col * 20) % 100 + 10
    x = col * 30 + 3
    draw_rect_at x, 150 - tall, 24, tall, :cyan
  end
end
```

## Keep many things in an Array

Give each thing its fields with a `Struct`, keep them in an Array, and walk it with `each`. Here are six balls, each with a place, a direction and a color of its own.

```ruby picture=loop frames=120
Ball = Struct.new(:x, :y, :dx, :dy, :color)

screen :bitmap, tear_free: true
colors = %i[red yellow green cyan magenta white]
balls = colors.map.with_index do |color, i|
  dy = i.even? ? 1 : -1
  Ball.new(x: 20 + i * 36, y: 20 + i * 18, dx: 2, dy: dy, color: color)
end

game_loop do
  clear_screen :black
  balls.each do |ball|
    ball.x += ball.dx
    ball.y += ball.dy
    ball.dx = -ball.dx unless ball.x.between?(1, 231)
    ball.dy = -ball.dy unless ball.y.between?(1, 151)
    draw_rect_at ball.x, ball.y, 8, 8, ball.color
  end
end
```

An Array can grow and shrink as you play. Say the most it will hold with `capacity:`, because the console sets that room aside before the game starts, and adding to a full Array stops the game. Press A to add a block, and B to take one off.

```ruby picture=loop frames=120 hold=a:10-10,a:30-30,a:50-50,b:80-80
screen :bitmap, tear_free: true
colors = %i[red yellow cyan]
tower = Array.new(capacity: 10)

game_loop do
  if pressed(:a) && tower.size < 10
    tower << colors[tower.size % 3]
  end
  tower.pop if pressed(:b) && tower.size > 0

  clear_screen :black
  tower.each_with_index do |color, i|
    draw_rect_at 100, 146 - i * 14, 40, 12, color
  end
end
```

A read past the end of an Array stops the game, unless your code tests it for `nil`: write `(heights[column] || 0)` or `if (enemy = waiting.pop)`, or test first with `if column < heights.size`. A key that a Hash does not have stops the game in the same way, except in a Hash that your game changes. That Hash gives `nil`. An Array of Symbols, of Strings, or of `true` and `false` also gives `nil` past its end, and the game goes on.

A game is often many things of one kind that come and go, such as shots. Here a cannon fires by itself. Each shot has a speed of its own, and a shot that leaves the top is taken out, so there is room for the next one.

```ruby picture=loop frames=120
Shot = Struct.new(:x, :y, :speed)

screen :bitmap, tear_free: true
shots = Array.new(capacity: 8)
tick = 0

game_loop do
  # four shots, then a rest while they fly
  tick = (tick + 1) % 120
  if tick % 15 == 1 && tick < 60
    shots << Shot.new(118, 142, 2 + tick % 4)
  end
  shots.each { |shot| shot.y -= shot.speed }
  shots.delete_if { |shot| shot.y < 0 }

  clear_screen :black
  draw_rect_at 108, 148, 24, 10, :green
  shots.each do |shot|
    draw_rect_at shot.x, shot.y, 4, 6, :yellow
  end
end
```

### With a picture

The game above draws each shot itself. Give the Struct a picture with `drawn_as`, and each thing is shown for you at its `x` and `y`: on the screen when you add it, gone when you take it out. It needs `screen :tiled`. Every Array of such things that your game holds is shown, so keep a list of starting places as plain numbers, or in a Struct with no picture. A thing with a picture also knows when it has left the screen, so ask it `off_screen?`.

```ruby picture=loop frames=120
Shot = Struct.new(:x, :y, :speed) do
  drawn_as :shot
end

screen :tiled
image(:shot, "#" => :yellow) { "########\n" * 8 }
image(:cannon, "#" => :green) { "########\n" * 8 }
sprite :cannon, at: [116, 148]
shots = Array.new(capacity: 8)
tick = 0

game_loop do
  tick = (tick + 1) % 120
  if tick % 15 == 1 && tick < 60
    shots << Shot.new(116, 140, 2 + tick % 4)
  end
  shots.each { |shot| shot.y -= shot.speed }
  shots.delete_if { |shot| shot.off_screen? }
end
```

A thing with a picture can do more: `overlaps?` to test a hit, `move` and `clamp_to_screen`, and the Array can stop its things at walls with `blocked_by`. The reference tells the rest: see `ArrayOfThings#blocked_by` for what the Array does, and `Thing#move` for what one thing does.

### When the Array is full

The console sets the room aside before the game starts, so a full Array cannot grow. If you add to it anyway, the game stops and names the Array. When that can happen in your game, choose what gives way, and write it in one line.

In the two lines below, the 8 is the number in the Array's `capacity: 8`.

| What happens to a full Array | Write |
| --- | --- |
| The game stops (what you get if you write nothing) | `shots << Shot.new(116, 140, 3)` |
| The oldest goes, and the new one is added | `shots.shift if shots.size == 8` on the line before the `<<` |
| The new one is left out | `shots << Shot.new(116, 140, 3) if shots.size < 8` |

The oldest one going is what you want for sparks and smoke. Leaving the new one out is what you want for shots that must not vanish while they fly.

### Facing and animation

Give `drawn_as` a list of pictures for a direction, and `rate:` for how many frames each one stays up. You only need to draw them facing right: facing left is the same pictures in a mirror. Then tell each thing which way it faces.

```ruby picture=loop frames=128
Walker = Struct.new(:x, :y, :step) do
  drawn_as facing: { right: [:stride, :stand] },
           rate: 8
end

screen :tiled
image :stand, "#" => :white, "." => :transparent do
  <<~ART
    ..##....
    ..###...
    ..##....
    .####...
    ..##.#..
    ..##....
    ..##....
    ..###...
  ART
end
image :stride, "#" => :white, "." => :transparent do
  <<~ART
    ..##....
    ..###...
    ..##....
    .#####..
    #.##....
    ..##....
    .#..#...
    #....##.
  ART
end
walkers = Array.new(capacity: 2)
walkers << Walker.new(40, 60, 1)
walkers << Walker.new(104, 90, -1)

game_loop do
  walkers.each do |walker|
    walker.x += walker.step
    walker.step = -1 if walker.x >= 104
    walker.step = 1 if walker.x <= 40
    walker.face :right if walker.step > 0
    walker.face :left if walker.step < 0
  end
end
```

### Making a big one smaller

Each field of each thing takes room, and a console has little of it. A game with many things can ask for less. Do that only when `vblank memory` shows that the game is short of room. `narrow :x, :y` in the Struct keeps those fields in half the room, for numbers from -32768 to 32767. `narrow speed: :byte` keeps one in a quarter of the room, for numbers from -128 to 127. A number too big for its field keeps only its low part, so 200 in a `:byte` reads as -56.

```ruby
Shot = Struct.new(:x, :y, :speed) do
  narrow :x, :y, speed: :byte
end

screen :bitmap, tear_free: true
shots = Array.new(capacity: 100)

game_loop do
  if pressed(:a) && shots.size < 100
    shots << Shot.new(118, 150, 3)
  end
  shots.each { |shot| shot.y -= shot.speed }
  shots.delete_if { |shot| shot.y < 0 }

  clear_screen :black
  shots.each do |shot|
    draw_rect_at shot.x, shot.y, 4, 6, :yellow
  end
end
```

An Array of numbers takes `width: :half` or `width: :byte` in the same way: `Array.new(capacity: 100, width: :byte)`.

## A method of your own

Where you write the same lines twice, give them a name with `def`, in the game's block. Call it like any word of the game.

```ruby picture=loop frames=120
screen :bitmap, tear_free: true

def post(x, tall)
  draw_rect_at x, 150 - tall, 8, tall, :green
end

beat = 0
game_loop do
  beat += 1
  clear_screen :black
  post 40, 30
  post 100, beat % 100
  post 160, 60
end
```

Write `def`, not a lambda: a method reads plainly, and you call it by its name.

A method can give back an answer, and `return` can leave it early. Here each bar is as tall as
its place, and a short one walks along the row.

```ruby picture=loop frames=64
screen :bitmap, tear_free: true

def tall(at, short_one)
  return 10 if at == short_one

  30 + at * 14
end

beat = 0
game_loop do
  beat += 1
  clear_screen :black
  8.times do |at|
    high = tall(at, beat / 8 % 8)
    draw_rect_at at * 30 + 3, 150 - high, 24, high, :yellow
  end
end
```

A method can call itself (recursion). Give it a line that stops it first. Here each branch grows
two smaller ones.

```ruby picture=loop frames=64
screen :bitmap, tear_free: true

def branch(x, y, long)
  return if long < 4

  draw_rect_at x, y - long, 2, long, :green
  branch x - long / 2, y - long, long / 2
  branch x + long / 2, y - long, long / 2
end

beat = 0
game_loop do
  beat += 1
  clear_screen :black
  branch 120, 150, 8 + beat % 64
end
```

At most 64 calls can be inside one another. One more stops the game with a message that names the line.

## A class of your own

Split a bigger game into classes. The drawing words belong to the game, so hand your object the game, which is `self` inside the block, and call them on it.

```ruby picture=loop frames=120
class Ball
  def initialize(game, x, speed)
    @game, @x, @y, @speed = game, x, 0, speed
  end

  def update
    @y += @speed
    @speed = -@speed unless @y.between?(0, 150)
    @game.draw_rect_at @x, @y, 8, 8, :magenta
  end
end

screen :bitmap, tear_free: true
balls = [1, 2, 3].map do |i|
  Ball.new(self, i * 60, i + 1)
end

game_loop do
  clear_screen :black
  balls.each(&:update)
end
```

A thing that you make while the game runs cannot keep the game in a field yet. To add balls as you play, give the game to the method that draws instead, as `ball.update(self)` does.

## What is different

A game runs on a console with no Ruby inside it, so a few things cannot run while you play: files, the network, gems, `eval`. Do that work above `VBlank.game`, and let the game use the answers. When a line cannot run, the build stops at that line and says what to write instead, and [Errors and warnings](https://vblank.app/docs/errors/) lists every message. The ones you are likely to meet first are here.

<details>
<summary>Don't: <code>puts</code> in the game. Do: <code>draw_text</code></summary>

A console has no terminal, so put what you want to see on the screen.

Refused:

```ruby
screen :bitmap
hits = 0
game_loop do
  hits += 1 if pressed(:a)
  puts "hits: #{hits}"
end
```

VBlank says:

```
`puts` cannot run on the console yet.
```

Write instead:

```ruby
screen :bitmap
hits = 0
game_loop do
  hits += 1 if pressed(:a)
  clear_screen :black
  draw_text "HITS #{hits}", 8, 8, :white
end
```

</details>

<details>
<summary>Don't: a bare <code>draw_rect_at</code> in your class. Do: <code>@game.draw_rect_at</code></summary>

The drawing words belong to the game, and Ruby does not find them on your object. Hand the object the game and keep it.

Refused:

```ruby
class Dot
  def initialize(x)
    @x = x
  end

  def draw = draw_rect_at(@x, 10, 4, 4, :red)
end

screen :bitmap
dot = Dot.new(20)
game_loop do
  dot.draw
end
```

VBlank says:

```
`draw_rect_at` belongs to the game and not to Dot.
```

Write instead:

```ruby
class Dot
  def initialize(game, x)
    @game = game
    @x = x
  end

  def draw = @game.draw_rect_at(@x, 10, 4, 4, :red)
end

screen :bitmap
dot = Dot.new(self, 20)
game_loop do
  dot.draw
end
```

</details>

Found something Ruby does that your game does not? That is our bug, and we want it. [Open an issue](https://github.com/vblank-rb/vblank/issues) with the line that did the wrong thing.
