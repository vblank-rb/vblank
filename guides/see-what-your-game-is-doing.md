# See what your game is doing

A game does many things at once, sixty times a second. When something looks wrong, guessing at it is slow. VBlank can show you what your game did: a picture of one moment, a video, where the time and the memory went, and where two builds differ.

This page uses the example game that `vblank new` writes, a ball and a paddle. The same commands work on your own game.

```sh
vblank new pong
cd pong
bundle install
```

## A picture of one moment

What did the screen show when the paddle reached the right side? To find out without playing, write down which buttons to hold, and let VBlank hold them. That is a script. The new project has one, `play.rb`:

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

A frame is one picture, and the console draws about sixty a second. The script waits half a second, holds right, names the moment `at_the_right`, holds left, and names a second moment. It does the same thing every time you run it.

```sh
bundle exec vblank run pong.rb --script play.rb \
  --no-window --pictures-in shots
```

This writes `shots/at_the_right.png` and `shots/at_the_left.png`. Open them.

## A video

A picture cannot show how something moves. A video can, and you can send it to somebody who will not run your game:

```sh
bundle exec vblank film pong.rb --script play.rb
```

This writes `pong.mp4` beside the game. Add `--sound` to hear it too. Two other programs make the video, ImageMagick and ffmpeg: on a Mac, `brew install imagemagick ffmpeg`.

### The same moment again

After you change how the ball moves, you want a video of the same moment, the same way. Write it down once, in a film file. A film shows cartridges, so build the game first:

```sh
bundle exec vblank build pong.rb
```

Then write `films/serve.rb`:

```ruby
# films/serve.rb
side "pong", "pong.gba"
parts 1..150
hold :right, on: 30..70
scale 3
```

Line by line:

- `side "pong", "pong.gba"` shows the cartridge `pong.gba`, with `pong` written above its picture.
- `parts 1..150` shows frames 1 to 150, which is two and a half seconds.
- `hold :right, on: 30..70` holds right from frame 30 to frame 70, in place of a script.
- `scale 3` makes the picture three times the size of the console's screen.

```sh
bundle exec vblank film serve
```

This writes `.cache/films/serve.mp4`. After a change, build the game again, and run the same command. What every film of a game needs, such as the folder that the videos go to, can go once in `film_settings.rb`. `vblank help film` tells all of it:

```sh
bundle exec vblank help film
```

### Before and after

The best way to see a change is beside the game as it was. Keep a copy of the cartridge before you change the game:

```sh
cp pong.gba old.gba
```

Now change something, for example `speed_y = 2` to `speed_y = 3`, and film both:

```sh
bundle exec vblank film pong.rb --script play.rb --beside old.gba
```

The video shows your game on the left and the old one on the right. Both get the same buttons on the same frames.

## Why is it slow?

A game that keeps up draws sixty pictures a second. When it does more work in one frame than the console can do, it slows down, and you want to know which work:

```sh
bundle exec vblank profile pong.rb --console gba
```

`--console` names which of the game's consoles to measure. The report says how many frames a second the game reached, how much of each frame was left over, and which parts of your game took the time. `--keys right a` measures with right and A held, and `--scene` measures one scene.

## What fills the memory?

A console has little memory, and a game that asks for more than it has does not build. This lists each number and Array that your game keeps, by its name, with its size:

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

You changed the code, and nothing should look different. Play the old build and the new one side by side, on the same buttons, and let VBlank look at every frame:

```sh
bundle exec vblank build pong.rb
cp pong.gba old.gba
bundle exec vblank compare old.gba pong.rb \
  --script play.rb --console gba
```

Change the game between the second line and the third. If the two show the same pictures, the command says so. If they do not, it says the first frame that differs. With `--reports-in`, it writes that frame into a folder: both screens, a picture of where they differ, and the buttons that lead there.

```sh
bundle exec vblank compare old.gba pong.rb \
  --script play.rb --console gba --reports-in reports
```
