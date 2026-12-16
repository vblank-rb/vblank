# frozen_string_literal: true

require "test_helper"

# A tune played from the frame's blank, beside rows bent with scroll_each_row. A frame of music
# takes several screen lines, and each bent row is scrolled by the display's interrupt as the line
# before it ends, so music that held that interrupt off would leave the rows drawn meanwhile as
# the row before them. The picture of every frame is held to the interpreter's.
class TestGBCMusicBentRows < Minitest::Test
  FRAMES = 120

  private def busy_tune(keys)
    score = VBlank::Audio::Score
    notes = ->(key) { (0...32).map { |at| score::Note.new(at: at, key: key, length: 1) } }
    high, middle, low = keys
    score.new(tempo: 240, ticks_per_beat: 48, length: 32,
              parts: [score::Part.new(notes: notes.(high)), score::Part.new(notes: notes.(middle)),
                      score::Part.new(plays: :wave, notes: notes.(low)), score::Part.new(plays: :noise, notes: notes.(:A5))])
  end

  private def bent_rows_game
    tune = busy_tune(%i[C4 E4 G3])
    VBlank.game("BENT MUSIC", consoles: %i[gbc]) do
      screen :tiled
      image :bar, "." => :transparent, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      tiles :stripes, "#" => :bar
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      enable_sound
      music = songs :music, [tune]
      music.play 0
      water.scroll_each_row { |row| row & 7 }
      game_loop {}
    end.program(console: :gbc)
  end

  # Each pass is a loop of work, a different amount for each of sixty-four passes, so passes end
  # at every part of a frame and the frames of music they owe are played there.
  private def long_passes_game
    tune = busy_tune(%i[C4 E4 G3])
    VBlank.game("LONG MUSIC", consoles: %i[gbc]) do
      screen :tiled
      image :bar, "." => :transparent, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      tiles :stripes, "#" => :bar
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      enable_sound
      music = songs :music, [tune]
      music.play 0
      water.scroll_each_row { |row| row & 7 }
      count = 0
      busy = 0
      game_loop do
        count += 1
        (((count & 63) * 20) + 100).times { busy += 1 }
      end
    end.program(console: :gbc)
  end

  # A tune named `this_frame: true` plays its first frame where the game names it, part way down
  # the screen.
  private def tune_started_here_game
    first = busy_tune(%i[C4 E4 G3])
    second = busy_tune(%i[D4 F4 A3])
    VBlank.game("HERE MUSIC", consoles: %i[gbc]) do
      screen :tiled
      image :bar, "." => :transparent, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      tiles :stripes, "#" => :bar
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      enable_sound
      music = songs :music, [first, second]
      water.scroll_each_row { |row| row & 7 }
      count = 0
      game_loop do
        count += 1
        music.play 0, this_frame: true if (count & 7) == 1
        music.play 1, this_frame: true if (count & 7) == 5
      end
    end.program(console: :gbc)
  end

  # Stopping a tune writes every voice quiet where the game says so.
  private def tune_stopped_game
    tune = busy_tune(%i[C4 E4 G3])
    VBlank.game("STOP MUSIC", consoles: %i[gbc]) do
      screen :tiled
      image :bar, "." => :transparent, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      tiles :stripes, "#" => :bar
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      enable_sound
      music = songs :music, [tune]
      water.scroll_each_row { |row| row & 7 }
      count = 0
      game_loop do
        count += 1
        music.play 0 if (count & 3) == 1
        music.stop if (count & 3) == 3
      end
    end.program(console: :gbc)
  end

  private def assert_passes_show_as_the_interpreter(program, frames: FRAMES)
    VBlank::IR::Backends::GBC::CheckedRun.new.run(program, frames: frames) # raises where the two part
  end

  # Every frame the console shows, the ones in the middle of a pass too, against the picture the
  # interpreter draws, which none of these games changes.
  private def assert_every_frame_shows_as_the_interpreter(program, frames: FRAMES)
    screen = Reference.new.run(program, frames: 4).screen
    description = VBlank::Console::COLOR
    VBlank::Diagnostics::Emulator.load!
    reader = VBlank::Diagnostics::Verifier.new(VBlank::IR::Backends::GBC.new.build(program), frames: 20)
    expected = Array.new(description.screen_height) do |y|
      Array.new(description.screen_width) { |x| screen.pixel(x, y) }
    end.flatten

    frames.times do |frame|
      reader.step
      shown = reader.frame_gba
      wrong = shown.each_index.find { |at| shown[at] != expected[at] }

      assert_nil wrong, -> { "frame #{frame + 20}: row #{wrong / description.screen_width} is not the interpreter's" }
    end
  ensure
    reader&.close
  end

  def test_the_passes_of_a_game_with_a_tune
    assert_passes_show_as_the_interpreter(bent_rows_game)
  end

  def test_every_frame_of_a_game_with_a_tune
    assert_every_frame_shows_as_the_interpreter(bent_rows_game)
  end

  def test_every_frame_of_a_game_whose_passes_owe_frames_of_music
    assert_every_frame_shows_as_the_interpreter(long_passes_game, frames: 600)
  end

  def test_every_frame_of_a_game_that_starts_tunes_where_it_names_them
    assert_every_frame_shows_as_the_interpreter(tune_started_here_game, frames: 240)
  end

  def test_every_frame_of_a_game_that_stops_its_tune
    assert_every_frame_shows_as_the_interpreter(tune_stopped_game, frames: 240)
  end
end
