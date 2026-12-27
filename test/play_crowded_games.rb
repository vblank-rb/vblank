# frozen_string_literal: true

require "vblank"

# Games for the tests of a play that reaches a row with more sprites than its console draws
# (test_play_crowded_rows). Each console draws this many sprites of 8 by 8 on a row: the Color 10,
# the Sega Genesis 20, the Super Nintendo 32. The sprites of a game stand on row 40, each 7 pixels
# from the last and of two colors by turns, so that a piece left out shows.
module PlayCrowdedGames
  ROW_LIMITS = { gbc: 10, genesis: 20, snes: 32 }.freeze

  # One more sprite than the console draws stands on row 40 once A is pressed. Before that, as
  # many as the console draws.
  def self.on_press(console, allowed: false, apart: 7, other: :blue)
    number = ROW_LIMITS.fetch(console) + 1
    VBlank.game("PRESS", consoles: [console]) do
      screen :tiled, allow_crowded_rows: allowed
      image(:man, "#" => :red) { Array.new(8) { "########" }.join("\n") }
      image(:other, "#" => other) { Array.new(8) { "########" }.join("\n") }
      men = (0...number).map { |i| sprite :"man#{i}", image: i.even? ? :man : :other, at: [i * apart, 40] }
      last = men.last
      last.hide
      game_loop do
        last.show if pressed(:a)
      end
    end
  end

  # One piece more than the Color's sprite table holds, no row past its limit, once A is pressed:
  # 39 sprites of one piece, and one of two that is hidden until then.
  def self.full_table_on_press
    VBlank.game("TABLE", consoles: %i[gbc]) do
      screen :tiled
      image(:man, "#" => :red) { Array.new(8) { "########" }.join("\n") }
      image(:wide, "#" => :blue) { Array.new(8) { "#" * 16 }.join("\n") }
      39.times { |i| sprite :"man#{i}", image: :man, at: [(i % 10) * 16, 16 * (i / 10)] }
      last = sprite :last, image: :wide, at: [0, 64]
      last.hide
      game_loop do
        last.show if pressed(:a)
      end
    end
  end

  # The one more sprite shows at the tenth pass of the game.
  def self.after_passes(console)
    number = ROW_LIMITS.fetch(console) + 1
    VBlank.game("LATE", consoles: [console]) do
      screen :tiled
      image(:man, "#" => :red) { Array.new(8) { "########" }.join("\n") }
      image(:other, "#" => :blue) { Array.new(8) { "########" }.join("\n") }
      men = (0...number).map { |i| sprite :"man#{i}", image: i.even? ? :man : :other, at: [i * 7, 40] }
      last = men.last
      last.hide
      passes = 0
      game_loop do
        passes += 1
        last.show if passes == 10
      end
    end
  end

  # As many sprites as the console draws, on row 40, and more that stand there to no effect: one
  # off the screen, one hidden, and one in a scene that is never shown.
  def self.at_the_limit(console)
    number = ROW_LIMITS.fetch(console)
    VBlank.game("LIMIT", consoles: [console]) do
      screen :tiled
      image(:man, "#" => :red) { Array.new(8) { "########" }.join("\n") }
      men = (0...number).map { |i| sprite :"man#{i}", image: :man, at: [i * 7, 40] }
      off = sprite :off, image: :man, at: [20, 40]
      off.x = 600
      hidden = sprite :hidden, image: :man, at: [30, 40]
      hidden.hide
      scene :title do
      end
      scene :play do
        sprite :in_play, image: :man, at: [3, 40]
      end
      mode = :title
      game_loop do
        men.first.x += 1 if held(:right)
        call mode
      end
    end
  end

  # One more sprite than the console draws, all from the start, and none of them moves.
  def self.from_the_start(console)
    number = ROW_LIMITS.fetch(console) + 1
    VBlank.game("START", consoles: [console]) do
      screen :tiled
      image(:man, "#" => :red) { Array.new(8) { "########" }.join("\n") }
      image(:other, "#" => :blue) { Array.new(8) { "########" }.join("\n") }
      number.times { |i| sprite :"man#{i}", image: i.even? ? :man : :other, at: [i * 7, 40] }
      game_loop {}
    end
  end

  # Six rows of a Super Nintendo past its strips, each of its own sprites, from the start.
  def self.six_crowded_rows
    VBlank.game("ROWS", consoles: %i[snes]) do
      screen :tiled
      image(:man, "#" => :red) { Array.new(16) { "#" * 16 }.join("\n") }
      image(:other, "#" => :blue) { Array.new(16) { "#" * 16 }.join("\n") }
      men = (0...108).map { |i| sprite :"man#{i}", image: i.even? ? :man : :other, at: [(i % 18) * 13, 10 + ((i / 18) * 30)] }
      game_loop do
        men.each { |man| man.x += 1 if held(:right) }
      end
    end
  end

  # Sixty sprites on one row, which the Advance's limit of time per row does not count yet.
  def self.on_the_advance
    VBlank.game("ADVANCE", consoles: %i[gba]) do
      screen :tiled
      image(:man, "#" => :red) { Array.new(8) { "########" }.join("\n") }
      image(:other, "#" => :blue) { Array.new(8) { "########" }.join("\n") }
      60.times { |i| sprite :"man#{i}", image: i.even? ? :man : :other, at: [i * 4, 40] }
      game_loop {}
    end
  end

  # Fifteen sprites on row 40 once A is pressed: more than the Color draws, fewer than the
  # Genesis does. The first console it names is the Genesis.
  def self.on_two_consoles
    VBlank.game("TWOCON", consoles: %i[genesis gbc]) do
      screen :tiled
      image(:man, "#" => :red) { Array.new(8) { "########" }.join("\n") }
      image(:other, "#" => :blue) { Array.new(8) { "########" }.join("\n") }
      men = (0...15).map { |i| sprite :"man#{i}", image: i.even? ? :man : :other, at: [i * 7, 40] }
      hidden = men.last(5)
      hidden.each(&:hide)
      game_loop do
        hidden.each(&:show) if pressed(:a)
      end
    end
  end
end
