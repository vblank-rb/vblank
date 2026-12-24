# Developing a game

Making a game is a loop. You change a line, you look at what it did, and you change it again. The shorter that round is, the more things you try, and the better your game gets. This page shows the round, and what to reach for when something is wrong.

## Start from a game that runs

A game that runs is easier to change than an empty file. `vblank new` writes one for you, a ball and a paddle, with a test and a few notes:

```sh
vblank new pong
cd pong
bundle install
bundle exec vblank run pong.rb
```

The last command plays the game in a window. The arrow keys move the paddle, and X is the A button. Press Escape to stop. Before `bundle install` works, your computer needs a few programs, which `README.md` in the project lists.

## Change a line, then see it

Open `pong.rb`, find the line `speed_y = 2`, make it `speed_y = 3`, and save. Then run the game again:

```sh
bundle exec vblank run pong.rb
```

The window opens at once and shows the build as it goes, then plays your faster ball. The window does not notice the next change by itself: stop it, and run the command again. A game that you have not changed plays at once.

If you would rather keep one window open, play the game in a browser:

```sh
bundle exec vblank preview pong.rb
```

It prints an address. Open it, and after each change, reload the page: the page is built again from your file. Press Ctrl-C to stop.

## When the build stops

VBlank stops the build when the game would not work on the console, so that you do not get a black screen with no reason. Read the message from the top: it names the line of your game where it can, says what is wrong, and says what to write instead. In the browser, the page shows the same message.

## Check that it still works

A change to one thing can break another. A test plays the game for you, holds buttons, and reads your variables by the names you gave them. The new project has one, `test/test_pong.rb`, which holds right and checks that the paddle moved:

```sh
bundle exec rake test
```

When you find a fault, write a test that shows it before you fix it. Then it cannot come back without you knowing.

## Make the cartridge

`vblank run` plays your game on your computer. Before you give the game to anybody, make the cartridge, and play that too:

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

A big game takes longer to build, and the part you work on can be a long way in. You can give that part a name, and build just that. [Working on one part of a game](working-on-one-part.md) shows how.
