# The plain Ruby compiler

You write your game in plain Ruby. The compiler turns it into one program that every console can
play. This page shows how, with one real game. The deep dives, linked at the end, give each rule in
full.

## Why a compiler

A game for the Game Boy Advance runs on a small machine. It has no Ruby. VBlank must turn your Ruby
into a program that the machine can run.

The first front end (the source rewrite, `lib/vblank/dsl/plain_ruby*.rb`) did this by reading the
text of your code. It looked at how a line was spelled and guessed what it meant. A new spelling of
one idea was a new bug or a new refusal. The "Don't" list in PLAIN_RUBY.md has 94 cases. Games also
carried workarounds such as `field = (@field ||= Thing.new(...))` in every scene.

The compiler does not guess. It makes one rule: **setup code runs as real Ruby. Per-frame code is
compiled from its tree, with the real objects that setup made. A place that per-frame code writes
lives on the console. Everything else stays Ruby.** No answer comes from how a line is spelled or
how its file was loaded.

The verbs stay as they are. The compiler emits into them. The lowerings learn two new IR kinds,
`stop` and `log`, and nothing else.

## Turning it on

```ruby
VBlank.game "SPARKS", consoles: %i[gba gbc], plain_ruby: :compiled do
  ...
end
```

`plain_ruby: :compiled` builds the game with the compiler. `plain_ruby: :rewritten` is the first
front end. It is the default while both exist. When every game builds with the compiler, the default
changes. Then the rewrite and the setting are removed together. The deep dive
[where it sits](plain-ruby-compiler/where-it-sits-and-build-speed.md) tells the rest.

## One real game

`examples/sparks.rb` drops a spark each frame. Each spark falls and leaves a slot when it is off the
screen. This is the center of the file:

```ruby
Spark = Struct.new(:x, :y, :vy)

GAME = VBlank.game("SPARKS", consoles: %i[gba snes gbc dos], plain_ruby: :compiled) do
  screen :bitmap
  random = Random.new(0x5EED)             # setup: runs once, as Ruby, while the game builds
  sparks = Array.new(capacity: 32)        # setup: Ruby makes the Array

  game_loop do                            # per-frame: compiled
    clear_screen :black
    sparks.shift if sparks.size == 32
    sparks << Spark.new(random.rand(0..(screen_width - 2)), 0, random.rand(1..3))
    sparks.delete_if do |s|
      s.y += s.vy                         # a write to a place: s.y lives on the console
      draw_rect_at s.x, s.y, 2, 2, :yellow
      s.y >= screen_height
    end
  end
end
```

Three things happen to this game.

1. **Setup runs once, as Ruby.** `Random.new(0x5EED)` and `Array.new(capacity: 32)` make real
   objects while the game builds. They never reach the console as Ruby.
2. **Per-frame code is walked.** The compiler reads the tree of the `game_loop` block. It finds that
   the block writes `sparks` and the fields of each spark. These places become game variables.
3. **The rest stays Ruby.** `0x5EED` and `32` are known. Their answers are worked out while the game
   builds, and cost the console nothing.

```
  game file (.rb)
       |
       v
  +-----------------+     real Ruby, once      +--------------------------+
  | setup           | -----------------------> | real objects:            |
  | VBlank.game     |                          | random, sparks, Spark    |
  | block, classes, |                          +------------+-------------+
  | requires        |                                       |
  +-----------------+                                       v
                                                +--------------------------+
  +-----------------+     read with Prism      | the walk                 |
  | per-frame code  | -----------------------> | known values: worked out |
  | game_loop, scene|                          | played values: console   |
  | func, every ... |                          | places that code writes  |
  +-----------------+                          +------------+-------------+
                                                            |
                                                            v
                                                    IR (the program tree)
                                                            |
                         +----------+----------+------------+---------+
                         v          v          v            v         v
                      Advance     Color      Super       Genesis   PlayStation
                                             Nintendo       ...        ...
```

The walk keeps two kinds of value. A **known** value is a real Ruby object, the same on every pass.
A **played** value lives on the console. Here is one worked line, taken from a real build:

```ruby
size  = 8 * 2                             # setup: known
lives = 3                                 # setup: a local that per-frame code writes
game_loop do
  lives -= 1 if pressed(:a)               # a played test, a played write
  draw_rect_at 10, 10, size, size, :yellow
end
```

```
  Ruby line               what setup found        node it builds
  ---------               ----------------        --------------
  size  = 8 * 2           known: 16               (nothing: the 16 is written in the node below)
  lives -= 1 if pressed   lives is a place that   If(Pressed :a)
                          the loop writes           Sub var=:lives operand=Int 1
  draw_rect_at ..size..   size is known: 16       DrawRectAt w=Int 16 h=Int 16
```

The same game gives the same tree for every console. Each console lowers the tree in its own way.

## What the compiler refuses

The compiler refuses what a console cannot do. It uses one message with three lines: the file and
line, why, and what to do. This is real output for `eval` in a `game_loop`:

```
refuse.rb:8: `eval` cannot run on the console.
The game runs on the console, and the console has no Ruby to read text as code.
To fix this, do this work above the game block, or write the code out.
```

The message for a class made while the game plays has the same shape. The deep dive
[costs and errors](plain-ruby-compiler/costs-and-errors.md) lists every refusal. The same page tells
which costly lines build with a warning.

## The debug log

The design lets `puts hp`, `p hp` and `print "x=#{x}"` in per-frame code write a line to a debug
log, with the frame number. The console keeps each line as a number and its played values. The text
is made on the computer that reads the log.

The log is not built yet. Today the compiler refuses `puts` in per-frame code, and this is real
output:

```
logtry.rb:7: `puts` cannot run on the console yet.
The plain Ruby compiler builds only part of Ruby so far, and this is not in that part.
To fix this, build the game with `plain_ruby: :rewritten` on `VBlank.game`.
```

The deep dive [the debug log](plain-ruby-compiler/debug-log.md) tells where each lowering will
put the lines.

## Where to read more

| You want to know | Read |
|---|---|
| Which code is setup and which is per-frame | [Setup and per-frame code](plain-ruby-compiler/setup-and-per-frame-code.md) |
| What "known" and "played" mean, and how code leaves part way | [Known and played values](plain-ruby-compiler/known-and-played-values.md) |
| Which constants a game can name, and `Random`, `Time`, `Date` | [Constants and stand-ins](plain-ruby-compiler/constants-and-stand-ins.md) |
| How a call is compiled, tests, loops and errors | [Calls](plain-ruby-compiler/calls.md) |
| Which places the console keeps | [Which places are played](plain-ruby-compiler/played-places.md) |
| `once`, and making a part one time | [Making parts once](plain-ruby-compiler/making-parts-once.md) |
| `Struct.new` and `Vec.new` in per-frame code | [Making sites and rooms](plain-ruby-compiler/making-sites-and-rooms.md) |
| Numbers, text, Arrays, Hashes on the console | [The kinds of value](plain-ruby-compiler/kinds-of-value.md) |
| Ruby's core methods, and the fast paths | [The prelude and fast paths](plain-ruby-compiler/prelude-and-fast-paths.md) |
| Cost warnings, division, the one error | [Costs and errors](plain-ruby-compiler/costs-and-errors.md) |
| Where `puts` goes | [The debug log](plain-ruby-compiler/debug-log.md) |
| Turning each shortcut off | [The shortcuts](plain-ruby-compiler/shortcuts.md) |
| Which Prism nodes are refused | [Every Prism node is decided](plain-ruby-compiler/prism-nodes.md) |
| The files, and how fast a build is | [Where it sits and how fast it builds](plain-ruby-compiler/where-it-sits-and-build-speed.md) |
| The order the work is done in | [The order of the work](plain-ruby-compiler/order-of-work.md) |
| What each of the 94 "Don't" cases does now | [The 94 cases](plain-ruby-compiler/appendix-94-cases.md) |
