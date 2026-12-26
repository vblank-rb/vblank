# frozen_string_literal: true

require "vblank"

# Games for the tests of playing a test's own `play` on one console's build (test_play_on_console).
module PlayConsoleGames
  # A square that moves right two pixels a pass.
  WALKER = VBlank.game("WALKER", consoles: %i[gba gbc]) do
    x = 20
    game_loop do
      x += 2 if held(:right)
      clear_screen :black
      fill_rect x, 40, 8, 8, :green
    end
  end

  # The same screen and names as WALKER, moving one pixel a pass. A test builds WALKER's cartridge
  # from this program, to stand for a build that is wrong on one console.
  WRONG_WALKER = VBlank.game("WALKER", consoles: %i[gba gbc]) do
    x = 20
    game_loop do
      x += 1 if held(:right)
      clear_screen :black
      fill_rect x, 40, 8, 8, :green
    end
  end

  # A square that moves a pixel a pass, or three in the slice that sets its step.
  SLICED = VBlank.game("SLICED", consoles: %i[gba gbc], slices: { quick: { settings: { step: 3 } } }) do
    step = setting :step, 1
    x = 20
    game_loop do
      x += step if held(:right)
      clear_screen :black
      fill_rect x, 40, 8, 8, :green
    end
  end

  # A game that reads a second controller, which the Color does not have.
  TWO_PLAYERS = VBlank.game("TWOPLAY", consoles: %i[gba gbc]) do
    x = 20
    game_loop do
      x += 2 if held(:right, player: 2)
    end
  end

  # A game that keeps how many times A was pressed.
  KEEPER = VBlank.game("KEEPER", consoles: %i[gba gbc]) do
    presses = save_var :presses, 0
    game_loop do
      presses += 1 if pressed(:a)
    end
  end

  # A game whose pass takes more than a frame on the Color while right is held, and which counts
  # the frames that go by as well as the passes it moves.
  SLOW = VBlank.game("SLOW", consoles: %i[gba gbc]) do
    moved = 0
    beats = 0
    busy = 0
    game_loop do
      if held(:right)
        moved += 1
        repeat(3000) { busy += 1 }
      end
      once_a_frame { beats += 1 }
    end
  end
end
