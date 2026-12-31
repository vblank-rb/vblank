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

  # Every console that has a checked run.
  EVERY_CHECKED_CONSOLE = %i[gba gbc snes genesis ps1 dos].freeze

  # A game that counts its passes, from 100 in the build that plays on a computer.
  BUILT_FOR = VBlank.game "BUILT FOR", consoles: %i[gbc] do
    passes = built_for_computer? ? 100 : 0
    game_loop do
      passes += 1
      clear_screen :black
      fill_rect 20, 40, 8, 8, :green
    end
  end

  # WALKER for every console, and the same moving one pixel a pass, to stand for a wrong build.
  ANY_WALKER = VBlank.game("ANYWALK", consoles: EVERY_CHECKED_CONSOLE) do
    x = 20
    game_loop do
      x += 2 if held(:right)
      clear_screen :black
      fill_rect x, 40, 8, 8, :green
    end
  end

  ANY_WRONG_WALKER = VBlank.game("ANYWALK", consoles: EVERY_CHECKED_CONSOLE) do
    x = 20
    game_loop do
      x += 1 if held(:right)
      clear_screen :black
      fill_rect x, 40, 8, 8, :green
    end
  end

  # A game that counts the passes A is down and the times it goes down, and takes more than a
  # frame over each pass in which it goes down.
  SLOW_PRESSES = VBlank.game("SLOWPRESS", consoles: EVERY_CHECKED_CONSOLE) do
    starts = 0
    down = 0
    busy = 0
    game_loop do
      if pressed(:a)
        starts += 1
        repeat(3000) { busy += 1 }
      end
      down += 1 if held(:a)
      clear_screen :black
      fill_rect 20 + (starts * 8), 40, 6, 6, :green
    end
  end

  # A game that takes several frames to set up, and then more than a frame over each of its first
  # passes, counting the times A goes down.
  SLOW_START = VBlank.game("SLOWSTART", consoles: EVERY_CHECKED_CONSOLE) do
    busy = 0
    repeat(60_000) { busy += 1 }
    passes = 0
    starts = 0
    game_loop do
      passes += 1
      repeat(3000) { busy += 1 } if passes < 5
      starts += 1 if pressed(:a)
      clear_screen :black
      fill_rect 20 + (starts * 8), 40, 6, 6, :green
    end
  end

  # A background turned and scaled, which DOS draws in software after the pass's work is done, so a
  # pass takes frames to show and is still ending while the next pass's buttons are chosen.
  TURNED_BOARD = VBlank.game("TURNED", consoles: %i[gba dos]) do
    image :dark, "#" => :black do
      "########\n" * 8
    end
    image :light, "#" => :gray do
      "########\n" * 8
    end
    tiles :backdrop, "#" => :dark, "$" => :light
    checker = (0...32).map { |row| (0...32).map { |column| (row + column).even? ? "#" : "$" }.join }
    screen :rotozoom
    board = background :board, tiles: :backdrop, map: checker
    x = 20
    passes = 0
    game_loop do
      passes += 1
      x += 1 if held(:a)
      x += 10 if pressed(:b)
      board.scale(passes.even? ? 1.0 : 1.5)
    end
  end

  # A screen filled many times over on every pass, which the PlayStation's graphics chip is still
  # drawing for frames after the pass's work is done.
  FILLED_OVER = VBlank.game("FILLOVER", consoles: %i[gba ps1]) do
    screen :bitmap
    x = 20
    game_loop do
      x += 1 if held(:a)
      x += 10 if pressed(:b)
      60.times { fill_rect 0, 0, 240, 160, :blue }
    end
  end

  # A screen painted whole on every pass, which takes a console that shows it after the pass's work
  # frames to show, so that a pass is still ending while the next pass's buttons are chosen.
  BUSY_PICTURE = VBlank.game("BUSYPIC", consoles: EVERY_CHECKED_CONSOLE) do
    screen :bitmap
    x = 20
    passes = 0
    game_loop do
      passes += 1
      x += 1 if held(:a)
      x += 10 if pressed(:b)
      clear_screen(passes.even? ? :blue : :black)
      8.times { |row| 30.times { |column| draw_rect_at column * 8, 8 + (row * 16), 6, 12, :white } }
      draw_rect_at x, 140, 4, 4, :red
    end
  end

  # A game that pushes onto a list with no room once A is down, which stops it on every console.
  PAST_THE_END = VBlank.game("PASTEND", consoles: %i[gba gbc]) do
    trail = Array.new(capacity: 2)
    game_loop do
      trail << 7 if held(:a)
    end
  end

  # PAST_THE_END built wrong two ways, for a cartridge that stops as the model does and not where
  # or why it does: another list fills, or the same list fills a pass early.
  ANOTHER_LIST_FILLS = VBlank.game("PASTEND", consoles: %i[gba gbc]) do
    crumbs = Array.new(capacity: 2)
    game_loop do
      crumbs << 7 if held(:a)
    end
  end

  LIST_FILLS_EARLY = VBlank.game("PASTEND", consoles: %i[gba gbc]) do
    trail = Array.new(capacity: 2)
    first = 1
    game_loop do
      if first == 1
        trail << 7
        first = 0
      end
      trail << 7 if held(:a)
    end
  end

  # A list that fills on the fourth push, for a model that stops some passes after A goes down.
  FILLS_LATER = VBlank.game("LATER", consoles: %i[gba genesis]) do
    trail = Array.new(capacity: 3)
    game_loop do
      trail << 7 if held(:a)
    end
  end

  # A game whose first picture is red, and the same one black, to stand for a wrong build.
  RED_FIRST = VBlank.game("FIRSTSCR", consoles: EVERY_CHECKED_CONSOLE) do
    screen :bitmap
    clear_screen :red
    game_loop {}
  end

  BLACK_FIRST = VBlank.game("FIRSTSCR", consoles: EVERY_CHECKED_CONSOLE) do
    screen :bitmap
    clear_screen :black
    game_loop {}
  end

  # The same two as games that draw and end, with no game loop.
  RED_AND_ENDS = VBlank.game("DRAWNEND", consoles: EVERY_CHECKED_CONSOLE) do
    screen :bitmap
    clear_screen :red
  end

  BLACK_AND_ENDS = VBlank.game("DRAWNEND", consoles: EVERY_CHECKED_CONSOLE) do
    screen :bitmap
    clear_screen :black
  end

  # A game that stops in its first pass, with no button down.
  STOPS_AT_ONCE = VBlank.game("ATONCE", consoles: EVERY_CHECKED_CONSOLE) do
    trail = Array.new(capacity: 2)
    game_loop do
      3.times { trail << 7 }
    end
  end

  # A game that beeps as A goes down.
  BEEPER = VBlank.game("BEEPER", consoles: EVERY_CHECKED_CONSOLE) do
    define_sound :blip, frequency: 880, duty: :half, decay: :fast, volume: 12
    beeps = 0
    game_loop do
      if pressed(:a)
        beep :blip
        beeps += 1
      end
    end
  end

  # BEEPER on the console's sound timer, with a tune behind it, which is how a game that makes
  # sound is written. NOISER is the same with a noise for the beep.
  def self.timer_beeper(title, driver:, noise: false, frequency: 880, sounds: true)
    VBlank.game(title, consoles: EVERY_CHECKED_CONSOLE) do
      # The Super Nintendo's sound program plays no beep or noise of a game on a sound timer yet.
      sound_driver if driver && !built_for?(:snes)
      song(:tune) do
        tempo 120
        voice(:lead) do |v|
          v.note :C4, :half
          v.note :E4, :half
        end
      end
      define_sound :blip, frequency: frequency, duty: :half, decay: :fast, volume: 12
      play_song :tune
      beeps = 0
      game_loop do
        if pressed(:a)
          noise(:hit) if noise && sounds
          beep(:blip) if !noise && sounds
          beeps += 1
        end
      end
    end
  end

  TIMER_BEEPER = timer_beeper("TBEEPER", driver: true)
  TIMER_NOISER = timer_beeper("TNOISER", driver: true, noise: true)
  # With no `sound_driver` written: the PlayStation puts a song on its timer of its own.
  SONG_BEEPER = timer_beeper("SBEEPER", driver: false)
  WRONG_TIMER_BEEPER = timer_beeper("TBEEPER", driver: true, frequency: 440)
  MUTE_TIMER_BEEPER = timer_beeper("TBEEPER", driver: true, sounds: false)

  # A painted screen whose camera A moves further than a Sega Genesis can show, which stops its
  # cartridge.
  FAR_CAMERA = VBlank.game("FARCAM", consoles: %i[gba genesis]) do
    screen :bitmap
    clear_screen :blue
    fill_rect 100, 70, 40, 20, :red
    far = 0
    game_loop do
      far = 200 if pressed(:a)
      camera far, 0
    end
  end
end
