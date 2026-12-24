# See what your game is doing

When something looks wrong, do not guess. VBlank shows what your game did. This page uses the game that `vblank new` writes.

```sh
vblank new pong
cd pong
bundle install
```

## A picture of one moment

To see one moment without playing, write down which buttons to hold, and let VBlank hold them. That is a script. The new project has one, `play.rb`:

```ruby
# in play.rb
VBlank.playthrough "move the paddle" do
  wait frames: 30
  hold :right, frames: 40
  moment :at_the_right
  hold :left, frames: 80
  moment :at_the_left
end
```

A frame is one picture, and there are about sixty a second. Each `moment` names a picture to take.

```sh
bundle exec vblank run pong.rb --script play.rb \
  --no-window --pictures-in build/shots
```

This writes `build/shots/at_the_right.png` and `build/shots/at_the_left.png`.

## A video

A video shows how something moves, and you can send it to somebody:

```sh
bundle exec vblank film pong.rb --script play.rb
```

This writes `build/pong.mp4`. Add `--sound` to hear it. It needs ImageMagick and ffmpeg (on a Mac, `brew install imagemagick ffmpeg`).

### The same moment again

To film the same moment after each change, write it down once, in a film file:

```ruby
# films/serve.rb
side "pong", "build/pong.gba"  # a cartridge, by name
parts 1..150             # which frames to show
hold :right, on: 30..70  # in place of a script
scale 3                  # three times the size
```

A film shows cartridges, so build the game first:

```sh
bundle exec vblank build pong.rb
bundle exec vblank film serve
```

This writes `build/films/serve.mp4`. `vblank help film` tells the rest.

### Before and after

To see a change beside the game as it was, keep a copy of the cartridge:

```sh
cp build/pong.gba build/old.gba
```

Change something, for example `speed_y = 2` to `speed_y = 3`, and film both:

```sh
bundle exec vblank film pong.rb --script play.rb --beside build/old.gba
```

Your game is on the left and the old one on the right, with the same buttons.

## Why is it slow?

A game slows down when one frame holds more work than the console can do. This says which work:

```sh
bundle exec vblank profile pong.rb --console gba
```

`--console` names which of the game's consoles to measure. `--keys right a` measures with those buttons held.

## What fills the memory?

A game that asks for more memory than the console has does not build. This lists each number and Array by name, with its size:

```sh
bundle exec vblank memory pong.rb --console gba
```

To see what a change costs, save the list first, make the change, and compare:

```sh
bundle exec vblank memory pong.rb --console gba \
  --format json > before.json
bundle exec vblank memory pong.rb --console gba --against before.json
```

## Did a change break something?

To check that nothing looks different, keep the old cartridge, change the game, and compare the two on the same buttons:

```sh
bundle exec vblank build pong.rb
cp build/pong.gba build/old.gba
# change the game, then:
bundle exec vblank compare build/old.gba pong.rb \
  --script play.rb --console gba
```

It says the first frame that differs, if there is one. Add `--reports-in reports` to keep a picture of that frame.
