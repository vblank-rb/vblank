# Developing a game

Making a game is a loop: change a line, look at what it did, change it again. The quicker that is, the more you try, and the better your game gets.

## Start from a game that runs

`vblank new` writes a game that runs, a ball and a paddle, with a test and a few notes:

```sh
vblank new pong
cd pong
bundle install
bundle exec vblank run pong.rb
```

The arrow keys move the paddle, X is the A button, and Escape stops. `README.md` in the project lists the programs that your computer needs first.

## Change a line, then see it

Open `pong.rb`, find the line `speed_y = 2`, make it `speed_y = 3`, and save. Then run the game again:

```sh
bundle exec vblank run pong.rb
```

The ball is faster. After the next change, stop the game and run the command again. Or play it in a browser:

```sh
bundle exec vblank preview pong.rb
```

Open the address that it prints. After each change, reload the page. Ctrl-C stops it.

## When the build stops

VBlank stops the build when the game would not work on the console. Read the message from the top: it names the line of your game where it can, and says what to write instead.

## Check that it still works

A test plays the game, holds buttons, and reads your variables by their names. The new project has one, `test/test_pong.rb`:

```sh
bundle exec rake test
```

When you find a fault, write a test that shows it, then fix it.

## Make the cartridge

Before you give the game to anybody, make the cartridge, and play that too:

```sh
bundle exec vblank build pong.rb
```

This writes `pong.gba` and `pong.gbc` beside the game, one for each console that the game names. Open one in an emulator, or copy it to a flash cartridge.

## When something is wrong

| What you see | What to reach for |
| --- | --- |
| It looks wrong at one moment | `vblank run --script`, which takes a picture of that moment |
| It moves wrong, or you want to show somebody | `vblank film`, which makes a video |
| It is slow | `vblank profile` |
| It does not fit | `vblank memory` |
| It worked yesterday | `vblank compare`, which finds the first frame that differs |

[See what your game is doing](see-what-your-game-is-doing.md) takes each of these through an example.

## When the game gets big

When the part that you work on is a long way in, build just that part. [Working on one part of a game](working-on-one-part.md) shows how.
