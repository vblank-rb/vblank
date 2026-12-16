# frozen_string_literal: true

require "test_helper"

# A wake of a sound driver's timer is sound work done in an interrupt, and takes several screen
# lines. The picture has work of its own that cannot wait that long: a bent row is scrolled as the
# line before it ends, a covering status bar switches the sprites off on the line before its top,
# and what a pass changed is copied in the blank. Each game here plays music on a fast timer for
# long enough that wakes fall on many different lines, and the checked run holds every pass's
# picture to the interpreter's.
class TestGBCSoundDriverTimerPicture < Minitest::Test
  FRAMES = 120
  LONG_GAME_FRAMES = 1800 # half a minute of a status bar
  WAKES = 250
  BAR_TOP = 128

  private def busy_tune
    score = VBlank::Audio::Score
    notes = ->(key) { (0...32).map { |at| score::Note.new(at: at, key: key, length: 1) } }
    score.new(tempo: 240, ticks_per_beat: 48, length: 32,
              parts: [score::Part.new(notes: notes.(:C4)), score::Part.new(notes: notes.(:E4)),
                      score::Part.new(plays: :wave, notes: notes.(:G3)), score::Part.new(plays: :noise, notes: notes.(:A5))])
  end

  private def program_of(game) = game.program(console: :gbc)

  private def bent_rows_game
    tune = busy_tune
    wakes = WAKES
    VBlank.game("BENT TIMER", consoles: %i[gbc]) do
      screen :tiled
      image :bar, "." => :transparent, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      tiles :stripes, "#" => :bar
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      enable_sound
      sound_driver interrupts_per_second: wakes
      music = songs :music, [tune]
      music.play 0
      water.scroll_each_row { |row| row & 7 }
      game_loop {}
    end
  end

  private def covering_bar_game
    tune = busy_tune
    wakes = WAKES
    solid = Minitest::Test::SOLID_TILE
    top = BAR_TOP
    VBlank.game("BAR TIMER", consoles: %i[gbc]) do
      screen :tiled
      image(:red_art, "#" => :red) { solid }
      image(:green_art, "#" => :green) { solid }
      image(:ball, "#" => :white) { solid }
      tiles :field_tiles, "#" => :red_art
      tiles :bar_tiles, "#" => :green_art
      background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 }
      bar = status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: top
      sprite :ball, at: [40, top - 4]
      bar.covers_sprites = true
      enable_sound
      sound_driver interrupts_per_second: wakes
      music = songs :music, [tune]
      music.play 0
      game_loop {}
    end
  end

  # A square that steps along the top row each pass, and a tint that changes with it: both are
  # copied in the blank, so a blank that starts late shows the top rows as the pass before left
  # them.
  private def copies_game
    tune = busy_tune
    wakes = WAKES
    solid = Minitest::Test::SOLID_TILE
    VBlank.game("COPY TIMER", consoles: %i[gbc]) do
      screen :tiled
      image(:red_art, "#" => :red) { solid }
      image(:ball, "#" => :white) { solid }
      tiles :field_tiles, "#" => :red_art
      background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 }
      ball = sprite :ball, at: [0, 0]
      enable_sound
      sound_driver interrupts_per_second: wakes
      music = songs :music, [tune]
      music.play 0
      count = 0
      game_loop do
        count += 1
        ball.x = count & 127
        tint :blue, (count & 7) * 10
      end
    end
  end

  private def assert_shows_as_the_interpreter(game, frames: FRAMES)
    VBlank::IR::Backends::GBC::CheckedRun.new.run(program_of(game), frames: frames) # raises where the two part
  end

  def test_bent_rows_beside_a_fast_timer
    assert_shows_as_the_interpreter(bent_rows_game)
  end

  def test_a_bar_covering_sprites_beside_a_fast_timer
    assert_shows_as_the_interpreter(covering_bar_game, frames: LONG_GAME_FRAMES)
  end

  def test_a_blanks_copies_beside_a_fast_timer
    assert_shows_as_the_interpreter(copies_game)
  end
end
