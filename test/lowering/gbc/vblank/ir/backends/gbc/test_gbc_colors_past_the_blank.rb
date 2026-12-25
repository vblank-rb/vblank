# frozen_string_literal: true

require "test_helper"

# A change of every list of colours at once, on a game whose blank a recording's interrupts eat
# into. The console takes no write to its colours while the display draws a line (Pan Docs, "LCD
# Color Palettes"), so a write of them that runs past the blank is partly lost. The cartridge looks
# at the display once they are written, and where it had begun to draw again, sends them all again
# in the next blank, a half at a time (Runtime::Picture#emit_palettes_write).
class TestGBCColorsPastTheBlank < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  SETTLING_PASSES = 5
  EVERY = 8
  FRAMES = 120

  def test_every_list_changed_beside_a_recording_shows
    assert_colors_show(changing_game(recording: true))
    assert_colors_show(changing_game(recording: true, driver: false))
  end

  def test_every_list_changed_beside_a_recording_and_a_sprite_tile_load_shows
    [8, 32].each { |load| assert_colors_show(changing_game(recording: true, load: load)) }
  end

  def test_every_list_changed_on_every_pass_beside_a_recording_shows
    assert_colors_show(changing_game(recording: true, each_pass: true))
    assert_colors_show(changing_game(recording: true, load: 32, each_pass: true))
  end

  def test_every_list_changed_beside_bent_rows_and_a_recording_shows
    assert_colors_show(changing_game(recording: true, bent: 1))
    assert_colors_show(changing_game(recording: false, bent: 1))
  end

  # Fifteen lists are a write that ends a little past the blank, so what it lost is the last
  # sprites' colours, on a game with no bent rows.
  def test_a_write_that_ends_just_past_the_blank_is_sent_again
    assert_colors_show(changing_game(recording: true, lists: 15, every: 4))
  end

  # Bent rows, a status bar, a recording and a sprite tile load leave the blank that sends them
  # again too short as well, so what it lost goes a third time.
  def test_colors_that_miss_a_second_blank_are_sent_a_third_time
    assert_colors_show(changing_game(recording: true, bent: 3, bar: true, every: 3, load: 8))
  end

  # A write can end as the display scans a line for its sprites, with the lines before it drawn and
  # their writes lost. Only line 0's scan comes before any of them.
  def test_a_write_that_ends_in_the_scan_of_a_later_line_is_sent_again
    assert_colors_show(changing_game(recording: true, bent: 3, bar: true, every: 4, cells: 12))
  end

  # Where rows are bent, the scroll waits with the rest of the upload for the next blank: written
  # part way down a frame, it would put the line being drawn out of its place.
  def test_the_rest_of_the_upload_waits_for_a_blank_where_rows_are_bent
    assert_colors_show(changing_game(recording: true, bent: 3, lists: 15, every: 5, cells: 3))
  end

  # A pass whose colours do not all get into its blank is shown a frame later, and no pass takes
  # more than that. Only a pass that changed them can.
  def test_a_write_past_the_blank_costs_the_pass_that_changed_them_one_frame_at_most
    late = late_passes(changing_game(recording: true), FRAMES)

    assert_empty late.reject { |pass, frames| pass % EVERY == 1 && frames == 2 }
  end

  # With all sixteen changing on every pass, a half that misses goes in the next blank, so no pass
  # waits longer than that and each half is sent in its turn.
  def test_every_list_changed_on_every_pass_takes_two_frames_at_most
    [0, 16].each do |load|
      late = late_passes(changing_game(recording: true, each_pass: true, load: load), FRAMES)

      assert_empty late.reject { |_, frames| frames == 2 }, "load #{load}"
    end
  end

  # Thirty-two tiles fill the blank after the pass's own. Colours sent again there go ahead of
  # them, so the tiles can wait for one blank more, and no longer.
  def test_a_load_that_fills_a_blank_waits_one_more_at_most_where_the_colors_go_again
    late = late_passes(changing_game(recording: true, each_pass: true, load: 32), FRAMES)

    assert_empty late.reject { |_, frames| frames.between?(2, 3) }
  end

  # Each of these has every list in by the end of its blank, so none takes a frame more.
  def test_a_game_whose_colors_all_go_in_takes_no_frame_more
    [{ lists: 8, recording: false, driver: false }, { lists: 8, recording: false }, { lists: 16, recording: false },
     { lists: 8, recording: true }, { lists: 12, recording: true }].each do |game|
      GBC::CheckedRun.new.run(changing_game(**game), frames: FRAMES)

      assert_empty late_passes(changing_game(**game), FRAMES), game.inspect
    end
  end

  private

  def assert_colors_show(program)
    GBC::CheckedRun.new.run(program, frames: FRAMES)
    pass
  end

  # The passes that took more than one frame, each with how many.
  private def late_passes(program, frames)
    run = GBC::HeadlessRun.new.run(program, frames: frames)

    (SETTLING_PASSES...run[:pass]).map { |pass| [pass, run.frames_took(pass)] }.reject { |_, took| took == 1 }
  end

  # `lists` lists of colours on the screen, the first seven of the background's and the rest the
  # sprites', all tinted on every +every+th pass or on every pass. +recording+ plays a recording
  # beside a song, on the sound driver unless +driver+ is false; +load+ loads that many sprite tiles
  # with each change; +bent+ bends the rows of the background, each by its number's low bits that
  # +bent+ keeps; +bar+ puts a status bar up; +cells+ changes that many cells of the background on
  # every pass.
  private def changing_game(recording:, lists: 16, driver: true, load: 0, each_pass: false, bent: nil, bar: false,
                            every: EVERY, cells: 0)
    front = [lists - 8, 0].max
    back = [lists, 8].min
    front = [front, load > 0 ? 7 : 8].min # the loaded tiles' list is one of the sprites' eight
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      back.times do |i|
        next if i == 7

        colors :"back#{i}", [:transparent, rgb(30, i * 4, 9), rgb(0, 30, i), rgb(i * 4, 9, 30)]
        image :"flat#{i}", width: 8, height: 8, colors: :"back#{i}", places: Array.new(64) { |a| 1 + ((a + i) % 3) }
      end
      front.times do |i|
        colors :"front#{i}", [:transparent, rgb(31, i * 4, 9), rgb(0, 31, i), rgb(i * 4, 9, 31)]
        image :"dot#{i}", width: 8, height: 8, colors: :"front#{i}", places: Array.new(64) { |a| 1 + ((a + i) % 3) }
        sprite :"dot#{i}", at: [i * 16, 130]
      end
      if load > 0
        colors :ball, [:transparent, rgb(3, 31, 9), rgb(0, 9, 31), rgb(9, 30, 30)]
        3.times { |p| image :"art#{p}", width: 8, height: 8 * load, colors: :ball, places: Array.new(64 * load, p + 1) }
        set = sprite_tiles :ball_tiles, count: load, colors: :ball
        shown = (0...load).to_a.last(24)
        image :face, tiles_from: :ball_tiles, pieces: shown.each_with_index.map { |t, i| [(i % 4) * 8, (i / 4) * 8, t] }
        sprite :face, at: [0, 70]
      end
      flats = (0...back).reject { |i| i == 7 }
      keys = flats.to_h { |i| [(0x400 + i).chr(Encoding::UTF_8), :"flat#{i}"] }
      tiles :field, keys
      last = keys.keys.last
      rows = keys.keys.each_slice(20).map { |row| row.join.ljust(20, last) }
      rows << (last * 20) while rows.size < 18
      ground = background :ground, tiles: :field, map: rows
      ground.scroll_each_row { |row| row & bent } if bent
      status_bar :score, tiles: :field, map: [last * 32, last * 32], top: 112 if bar
      sound_driver if driver
      hum = sample :hum, pcm: Array.new(2048) { |i| (i / 16).even? ? 60 : -60 } if recording
      song :tune do
        tempo 150
        voice(:a) { 16.times { note :C4, :eighth; note :G4, :eighth } }
        voice(:b) { 16.times { note :E4, :eighth; note :C5, :eighth } }
      end
      pass = 0
      game_loop do
        pass += 1
        if pass == 3
          play_song :tune
          hum.play(loop: true) if recording
        end
        cells.times { |n| ground.set_tile n % 20, 8 + (n / 20), pass.even? ? keys.keys.first : last }
        if each_pass
          tint :red, 6 + ((pass & 3) * 10)
          3.times { |p| set.copy_from(:"art#{p}", at: 0, count: load, to: 0) if pass % 3 == p } if load > 0
        end
        unless each_pass
          if pass % every == 0
            tint :red, 6 + (((pass / every) % 3) * 10)
            3.times { |p| set.copy_from(:"art#{p}", at: 0, count: load, to: 0) if (pass / every) % 3 == p } if load > 0
          end
        end
      end
    end
    b.finalize_program
    b.program
  end
end
