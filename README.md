# VBlank

**Write a retro game in plain Ruby, and build it for the consoles it was made for.**

[Documentation](https://vblank.app/docs/)

![Six games built with VBlank, running at once in an emulator: Pac-Man, a first-person maze, a walk through a scrolling world, Breakout, a shooter, and a lantern-lit cave](assets/examples.gif)

> Six of the [examples](examples/), each a real Game Boy Advance cartridge running in an emulator.

You write Ruby: locals, `if`, loops, Arrays and classes of your own, as [Plain Ruby in a game](PLAIN_RUBY.md) tells. VBlank turns it into a cartridge that boots on the real console or in any emulator, and the same game can also be a program for a computer or a page in a browser. The framework manages the machine: no video memory, no registers, no assembly. It draws with tiles, sprites, layers and a painted screen, and shows places in 3D.

It is made for somebody who knows Ruby and has never touched an old console. You name colours, not palettes; you say `sprite` and `blit`, not OAM and DMA. A verb is plain to call, and takes settings that make it cheaper when a game on a small machine needs them.

The toolchain is shaped around fast, readable feedback while building a game, for a person or an agent: a mistake is explained before anything is built, a game plays in a window without a compiler, and a test plays it on every target at once.

## Where a game runs

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/where-a-game-runs-dark.svg">
  <img alt="How much of each target's hardware VBlank drives: Game Boy Advance 46 of 52, Super Nintendo 19 of 43, Sega Genesis 25 of 53, Game Boy Color 30 of 45, PlayStation 30 of 64, DOS 22 of 28, Desktop program 15 of 37, Web page 15 of 24" src="assets/where-a-game-runs-light.svg" width="640">
</picture>

Each bar counts the target's hardware features, checked against its documentation, and how many VBlank supports. The desktop program is played and tested on the Mac; Windows and Linux builds are made but not yet run there. `vblank run` also plays any game on Ruby and SDL3, with no compiler, as a tool for trying and stepping through a game while you write it.

Every game says which consoles it is for, and a build makes a cartridge for each one. What a console cannot do is refused at build time, in plain words, so a game either plays the same there or does not build.

## Install

You need Ruby 4.1 or later: with [mise](https://mise.jdx.dev), type `mise use ruby@4.1.0` in the folder you work in. VBlank is not on rubygems.org yet, so it is built from its source:

```bash
brew install mgba sdl3                     # on a Mac
git clone --depth 1 https://github.com/vblank-rb/vblank.git
cd vblank
gem build vblank.gemspec
gem install ./vblank-*.gem                 # builds the emulators: a minute or more
cd ..
vblank new pong                            # a game of your own, in pong/
```

On Debian or Ubuntu, the first line is `sudo apt install build-essential libmgba-dev libsdl3-dev`. `vblank new` writes a whole project, with an example game to replace, a test and a README that says what to type next. The project's Gemfile gets VBlank from GitHub by itself, so the copy you cloned can then be deleted.

On Windows, do not type the first line. Install these packages in MSYS2: `make`, `patch`, `mingw-w64-ucrt-x86_64-gcc`, `mingw-w64-ucrt-x86_64-libffi`, `mingw-w64-ucrt-x86_64-mgba` and `mingw-w64-ucrt-x86_64-sdl3`. Then put MSYS2 on PATH. In PowerShell, type:

```powershell
$env:PATH = "C:\msys64\ucrt64\bin;C:\msys64\usr\bin;$env:PATH"
```

In Git Bash, type:

```bash
export PATH="$PATH:/c/msys64/ucrt64/bin:/c/msys64/usr/bin"
```

Type that line again in each new terminal. These steps were tried with Ruby from mise, and the `gem` lines in PowerShell.

A Ruby that Microsoft's compiler built (`ruby -v` shows `mswin`) also needs Visual Studio, or the Build Tools for Visual Studio, with the workload "Desktop development with C++". The emulators find it by themselves.

## A first game

```ruby
require "vblank"

Walk = VBlank.game "WALK", consoles: %i[gba gbc] do
  # A screen you paint on, pixel by pixel
  screen :bitmap
  x = 40
  y = 40

  game_loop do
    x -= 1 if held(:left)
    x += 1 if held(:right)
    y -= 1 if held(:up)
    y += 1 if held(:down)

    clear_screen :black
    draw_text "WALK", :center, 8, :white
    draw_rect_at x, y, 8, 8, :yellow
  end
end

Walk.write_if_main
```

```bash
vblank new pong                            # a new project in pong/, with an example game
vblank build walk.rb                       # build/walk.gba and build/walk.gbc
vblank build walk.rb --console gbc         # the Color's cartridge alone
vblank build walk.rb --format=native       # a program for this computer
vblank build walk.rb --format=web          # build/walk.html
vblank run walk.rb --browser               # play it in a browser; every reload rebuilds it
vblank run walk.rb                         # play it in a window, as Ruby with YJIT
vblank run walk.rb --script steps.rb       # a script plays it: nobody at the controls
vblank run walk.rb --tape steps.tape --write-mgba-script steps.lua
                                           # the same presses, written for mGBA
```

What you open goes in a `build/` folder beside the game. VBlank never deletes anything there, so a save that an emulator keeps beside its cartridge stays.

`vblank run` is the one command that plays a game. Ruby runs the game, with YJIT, unless `--on js` or `--on native` says another way. With no `--tape` and no `--script`, you play it. With either, nobody is at the controls, and a window shows the play if the output is a terminal. It does not play a cartridge: to play a tape on a console, write it for mGBA or BizHawk. `vblank` also finds where two builds of a game start to differ (`compare`), and measures where a cartridge's frames go (`profile`). `vblank help` lists every command.

## How it works

**Mistakes explain themselves.** The worst part of working on an old console is that a mistake rarely says what went wrong — you get a black screen, or garbled pictures, or a crash far from its cause. VBlank checks the game before it builds and says what happened and how to fix it: *drew something but never chose a screen*, *a game loop that never waits for the screen*, *a comparison used as a Ruby `if`*. A serious problem stops the build; a smaller one prints a warning. Fixes are suggested, never made silently.

**One description of the game, many targets.** The language does not write machine code as it goes. Each verb records what the game does, and the whole game is checked before anything is made. A backend then turns that description into its target: an Advance, Color, Super Nintendo or Genesis cartridge, a PlayStation program, C, JavaScript, or Ruby. A Ruby interpreter runs the same description too, and it is the answer every target is tested against. A new console is a new backend, not a new language.

**Add verbs without touching the compiler.** A game can register a module of its own verbs, written in the same verbs it already uses, and from then on they read like the built-in ones. Because such a verb is made only of other verbs, it works on every target the day it is written. Screen shake and fades ship this way: see [`lib/vblank/effects/packs/`](lib/vblank/effects/packs/).

**See where the time went.** `rom.profile` (or `vblank profile game.rb`) shows what the build made and where a running cartridge spent its frames, routine by routine, measured in the emulator rather than estimated. The build uses the same measurement to choose which routines go in the console's fastest memory.

## Testing a game

A game's tests play it through the library's test helper, and each test runs on every target the game is for, compared frame by frame against the interpreter:

```ruby
require "vblank/testing"

class Minitest::Test
  include VBlank::Testing
end

def test_holding_right_walks
  played = game_player.hold(:right).run(Walk.program, frames: 6)
  assert_equal 46, played[:x]
end
```

In the game's Rakefile, `require "vblank/testing/rake_tasks"` and `VBlank::Testing::RakeTasks.new` give it a `rake test` that does this. A game that names slices (`slices:` where it is named) can build the smallest slice a test needs, and keep a few end-to-end tests that build the whole game in `test/whole/`: `sliced_from { MyGame.game }` in the test helper, `slice :red_board` and `sliced_game` in a test class, `whole_game` in a class under `test/whole/`. `rake test` leaves `test/whole/` out, `rake test:whole` plays it, and `rake test:all` plays both. The comments in [`lib/vblank/testing/`](lib/vblank/testing/) describe the rest.

## Examples

Every file in [`examples/`](examples/) is a complete game or demo that teaches one idea, and its header comment explains the hardware it touches. Build any of them with `ruby examples/<name>.rb`. Good places to start:

- [`pong.rb`](examples/pong.rb) — paddles, a ball, collision, scoring, music and a title menu.
- [`pacman.rb`](examples/pacman.rb) — a tiled maze, sprites, a chasing ghost and a live score; it builds for the Advance, the Color, the Super Nintendo and the PlayStation.
- [`breakout.rb`](examples/breakout.rb) — a wall of bricks, lives and scenes on a screen that never tears.
- [`shmup.rb`](examples/shmup.rb) — a game split across files, with a play, game-over and restart flow.
- [`raycaster.rb`](examples/raycaster.rb) — a first-person maze, drawn the Wolfenstein way.
- [`cube3d.rb`](examples/cube3d.rb) — a textured crate in 3D, flown round with the buttons.
- [`two_rooms.rb`](examples/two_rooms.rb) — two rooms in 3D, the far one drawn only through the doorway.
- [`lit_corridor.rb`](examples/lit_corridor.rb) — a corridor in 3D lit by a lamp that flickers, each face lit from its corners.
- [`wanderers.rb`](examples/wanderers.rb) — several players at once on a computer, one on a console, from one file.

## Using it in a game

VBlank is one gem. `vblank new` writes a Gemfile that names it. To add it to a game you have, write this in the game's Gemfile:

```ruby
gem "vblank", git: "https://github.com/vblank-rb/vblank.git"
```

Building a cartridge needs only Ruby 4.1 or later. Checking or measuring one runs it in an emulator, and the emulators ship inside the gem: installing it builds them where the machine has a C compiler and the emulator's library. Where it cannot, the install still finishes, and the first check that needs an emulator says what is missing and how to fix it (install the tools, then `gem pristine vblank`).

| To… | you need |
|---|---|
| build a cartridge, or run a game in the interpreter | Ruby |
| build a web page, or `vblank run --browser` | Ruby, and a browser to play it |
| play a game in a window, `vblank run` | SDL3 |
| build a program for a computer | zig 0.17 |
| import a picture from a PNG | ImageMagick (`.aseprite` files are read in Ruby) |
| test a game as JavaScript | node 18 or later |
| check or measure a cartridge | a C compiler and libmgba when the gem is installed |

## Status

Pre-1.0. Full games work end to end on the Game Boy Advance, and every other build is checked against the same answers, frame by frame or pass by pass. The Super Nintendo and the Genesis are close behind; the Color and the PlayStation are catching up.

## Where it is headed

**Every console as capable as the Advance.** A game written once should build for each console it names, refused only where the hardware truly cannot.

**More players.** Several players on one machine, and over the network, from the same game file.

**A screen of the target's own size.** A program or a web page is not bound to a console's screen, and a game should be able to use the room it is given.

Ports of larger retail games, kept in their own repositories (a Wolfenstein 3D port is public as [vblank-wolf3d](https://github.com/jamescook/vblank-wolf3d)), test the engine at scale. A new game never needs what they need: reading data from an original is an option a game names, not part of the path.

## The name

VBlank is the pause after every frame, when the screen has finished drawing and it is safe to change the picture. Every machine a game here runs on has one.
