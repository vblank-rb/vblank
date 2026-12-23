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

First add the gem, `gem "vblank"`, to your game's Gemfile. [Installing](https://vblank.app/docs/getting-started/installing/) gives the whole line, and what the window needs: SDL3 and the `fiddle` gem. With a Gemfile, write `bundle exec` before `vblank`.

Save it as `catch.rb` and type `vblank run catch.rb` to play it in a window. `ruby catch.rb` makes `catch.gba`, which plays on a Game Boy Advance or in an emulator. `held`, `draw_text` and the other drawing words come from VBlank. The rest is Ruby.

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

## Repeat things

`times`, `each` and ranges work as you expect. Here one loop draws eight bars that rise and fall.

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
  Ball.new(20 + i * 36, 20 + i * 18, 2, dy, color)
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
<summary>Don't: <code>rand(100)</code>. Do: <code>rand(0...100)</code></summary>

`rand` takes a range.

Refused:

```ruby
screen :bitmap
luck = 0
game_loop do
  luck = rand(100)
end
```

VBlank says:

```
roll/rand needs a range of whole numbers, like 0..9 or 0...10. You gave 100.
```

Write instead:

```ruby
screen :bitmap
luck = 0
game_loop do
  luck = rand(0...100)
end
```

</details>

<details>
<summary>Don't: <code>sample</code> in the game. Do: <code>fetch</code> a place picked by <code>rand</code></summary>

`sample` works in setup, and not yet while you play.

Refused:

```ruby
screen :bitmap
colors = %i[red blue]
game_loop do
  clear_screen colors.sample
end
```

VBlank says:

```
`sample` on Array cannot run on the console yet.
```

Write instead:

```ruby
screen :bitmap
colors = %i[red blue]
game_loop do
  clear_screen colors.fetch(rand(0...colors.size))
end
```

</details>

Found something Ruby does that your game does not? That is our bug, and we want it. [Open an issue](https://github.com/vblank-rb/vblank/issues) with the line that did the wrong thing.
