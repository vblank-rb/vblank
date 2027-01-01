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

Write two kinds of test, in this order.

**First, test the rules of your game as plain Ruby.** A rule such as who has three in a row needs no screen and no buttons. Put the rules in a class in a file of their own, and give them a board drawn as text, which anybody can read:

```ruby
# rules.rb
class Rules
  LINES = [[0, 1, 2], [3, 4, 5], [6, 7, 8], [0, 3, 6], [1, 4, 7], [2, 5, 8], [0, 4, 8], [2, 4, 6]].freeze

  def self.won?(cells, mark) = LINES.any? { |line| line.all? { |at| cells[at] == mark } }
end
```

```ruby
# test/test_rules.rb
require "minitest/autorun"
require_relative "../rules"

class RulesTest < Minitest::Test
  def test_three_in_a_row_wins
    cells = <<~BOARD.scan(/[xo.]/)
      xxx
      oo.
      ...
    BOARD

    assert Rules.won?(cells, "x")
    refute Rules.won?(cells, "o")
  end
end
```

Such a test runs at once, so you can have many of them.

**Then play the game, for a few things that only a play can show:** a button does what it says, the player sees the result, and the sound plays. The new project has tests of this kind in `test/test_pong.rb`. Each one reads like what a player does:

```ruby
# in test/test_pong.rb
require "vblank/testing"
require_relative "../pong"

class PongTest < Minitest::Test
  include VBlank::Testing::Play

  def test_the_paddle_sends_the_ball_back
    play Pong do
      steer "the paddle under the ball" do |game|
        next :done if game[:hits] >= 1

        game[:ball_x] > game[:paddle_x] + 12 ? [:right] : [:left]
      end
      assert_played :bounce

      wait frames: 2
      assert_text "HITS 1"
    end
  end
end
```

`game[:hits]` reads a variable of the game by its name. `assert_text` looks for words on the screen, `assert_shown` for a sprite, and `assert_played` for a sound or a song. Where you can, check something that a player sees or hears. Where you check a number, give it a name, such as `CENTER_SQUARE = 4`, so that the test can be read. When a check fails, the message gives each step and its buttons, a picture of the screen, the game's variables, and a command that plays the same buttons again.

Run the tests:

```sh
bundle exec rake test
```

`rake test` plays the game on VBlank's own interpreter, not on a console. A game can pass there and be wrong on a cartridge. To check for that, run:

```sh
bundle exec rake test:consoles
```

It plays the same tests again for each console of the game, and plays each console's cartridge in an emulator. A difference fails the test and names the step. At the end it says what it checked on each console, and what it did not check and why. It cannot check the Game Boy Advance yet.

While you work on one console, check only that one, which is quicker: `CONSOLE=gbc bundle exec rake test:consoles`. Check every console before you give the game to somebody.

When you find a fault, write a test that shows it, then fix it.

When a whole screen must stay as it is, such as the title or the board after a move, write `assert_looks_like :title` at that point of a play. It checks the screen against a picture. The first time, there is no picture: the test waits for you, and the run says so. Run the tests, then run `bundle exec vblank approve` in your terminal. It shows you each new picture and asks yes or no.

A picture that you approve goes into `test/pictures/`, which you commit with the game. From then on, one pixel that differs fails the test. Only a person approves a picture, so look at each one yourself. An AI that helps you must leave that to you. Use a few of these, for the screens that matter. A check of one thing, such as `assert_text`, still passes when you move something else.

If the screens of your game must not be committed, for example because they show the art of a game that you remake, keep the pictures in another folder. Run `bundle exec vblank approve --keep-pictures-in ~/approved` one time, and commit `test/pictures/approved.txt`, which names the folder. A computer without the pictures can still check a screen, but it cannot show the difference.

## Make the cartridge

Before you give the game to anybody, make the cartridge, and play that too:

```sh
bundle exec vblank build pong.rb
```

This writes `build/pong.gba` and `build/pong.gbc`, one for each console that the game names. Open one in an emulator, or copy it to a flash cartridge.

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
