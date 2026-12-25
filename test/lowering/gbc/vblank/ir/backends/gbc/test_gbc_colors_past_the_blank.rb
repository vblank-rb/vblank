# frozen_string_literal: true

require "test_helper"
require "many_tiles"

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
  PASSES = 60

  # The frames fifteen lists changed on every pass took to reach PASSES before the scroll was set
  # ahead of them, still and scrolling across, which is what those games must still not take more
  # than.
  FRAMES_WITH_FIFTEEN_LISTS = 61
  FRAMES_SCROLLING_WITH_FIFTEEN_LISTS = 61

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

  # The wakes held for a blank's copies play after them, and another blank can begin while they
  # play. The wakes made to wait in that one are the same pass's, so another round plays them
  # (Runtime::DriverTimer#emit_next_round_if_blank_passed).
  def test_a_blank_begun_while_the_held_wakes_play_is_followed_by_another_round
    GBC::CheckedRun.new.run(changing_game(recording: true, bent: 3, lists: 14, cells: 40, every: 4), frames: 70)
    pass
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

  # A pass that waits over a second blank plays the wakes held for its copies as the first share
  # of them ends. Where those wakes run past the second blank, the pass ends on a third, and a wake
  # due between them is still this pass's to play.
  def test_the_wakes_of_a_pass_held_over_two_blanks_are_played_in_it
    assert_colors_show(changing_game(recording: true, bent: 3, cells: 30, every: 4))
    assert_colors_show(changing_game(recording: true, bent: 3, cells: 30, every: 8))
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

  # Colors written past the blank hold the rest of the upload into the frame's first lines, so
  # where the scroll is in that rest, a map that scrolls has its first row drawn with the scroll of
  # the frame before.
  def test_a_scrolling_map_has_its_first_rows_in_place_in_every_frame
    [15, 16].each do |lists|
      [:across, :down].each do |scroll|
        _frames, torn = show_first_rows(changing_game(recording: true, lists: lists, each_pass: true, scroll: scroll))

        assert_empty torn, "#{lists} lists, scrolled #{scroll}: frames whose first rows are no pass's near them"
      end
    end
  end

  # Where rows are bent, the line interrupt gives each row its place as the line above ends, and
  # the first row's written after that would put the row coming out of its place.
  def test_bent_rows_have_their_first_rows_in_place_in_every_frame
    _frames, torn = show_first_rows(changing_game(recording: true, bent: 3, lists: 12, every: 4))

    assert_empty torn, "frames whose first rows are no pass's near them, each with the pass shown"
  end

  # A wave that moves gives row 0 a place of its own on every pass, and colors written late bring
  # the line that reads row 1's place before the rows are all copied.
  def test_a_moving_wave_has_its_first_rows_in_place_in_every_frame
    [4, 5, 6, 7].each do |lists|
      _frames, torn = show_first_rows(changing_game(recording: true, lists: lists, each_pass: true, wave: 7), rows: 8)

      assert_empty torn, "#{lists} lists: frames whose first rows are no pass's near them, each with the pass shown"
    end
  end

  # A game that turns the display off to change its tiles reads as line 0 being drawn, so row 0's
  # place is written there too.
  def test_two_bent_scenes_of_tiles_of_their_own_have_row_0_in_place_at_each_change
    GBC::CheckedRun.new.run(swapping_bent_scenes, frames: FRAMES)
    pass
  end

  # Where rows were bent, the scroll that row 0 takes is written for a background that is not.
  def test_a_scrolling_scene_after_a_bent_one_scrolls
    GBC::CheckedRun.new.run(bent_then_scrolling, frames: FRAMES)
    pass
  end

  # The scroll set ahead of the colors must not push a write of them past its blank.
  def test_every_list_changed_on_every_pass_takes_no_frame_more_for_the_scroll
    { nil => FRAMES_WITH_FIFTEEN_LISTS, :across => FRAMES_SCROLLING_WITH_FIFTEEN_LISTS }.each do |scroll, most|
      frames, _torn = show_first_rows(changing_game(recording: true, lists: 15, each_pass: true, scroll: scroll))

      assert_operator frames, :<=, most, "scrolled #{scroll.inspect}"
    end
  end

  private

  # The frames it takes to reach PASSES, and each frame shown on the way whose first `rows` rows
  # are neither those of the pass on screen nor of one of the two before it.
  def show_first_rows(program, rows: 2)
    pictures = first_rows_of_passes(program, rows)
    rom = GBC.new.build(program, title: "TOPROWS")
    places = rom.built.runtime
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.gbc")
      rom.write(path)
      core = RubyGBAEmulator::Core.new(path, dir, nil)
      # Work memory holds what it held at power-on until the cartridge clears it, a few frames in.
      10.times { core.run_frame }
      frames = 10
      torn = []
      buffer = String.new(encoding: Encoding::BINARY)
      while core.bus_read32(places.fetch(GBC::Runtime::Frame::PASSES)) < PASSES
        core.run_frame
        frames += 1
        assert_operator frames, :<, 1000, "the game stopped going on"
        pass = core.bus_read32(places.fetch(GBC::Runtime::Frame::SHOWN))
        next unless pass.between?(SETTLING_PASSES, PASSES - 1)

        shown = first_rows(core.video_buffer_into(buffer), rows)
        torn << [frames, pass] unless ((pass - 2)..pass).any? { |at| pictures[at] == shown }
      end
      [frames, torn]
    ensure
      core&.destroy
    end
  end

  # The interpreter's first `rows` rows of each pass, the first at 0.
  private def first_rows_of_passes(program, rows)
    pictures = []
    interpreter = VBlank::IR::Backends::Reference.new
    interpreter.each_vblank do
      shown = VBlank::IR::Backends::RunComparison.pixels_over(interpreter.screen, 160, 144)
      pictures << shown[0, 160 * rows].dup
    end
    interpreter.run(program, frames: PASSES + 1)
    pictures
  end

  private def first_rows(buffer, rows)
    Array.new(160 * rows) do |i|
      at = i * 4
      (buffer.getbyte(at) >> 3) | ((buffer.getbyte(at + 1) >> 3) << 5) | ((buffer.getbyte(at + 2) >> 3) << 10)
    end
  end

  # A screen of its own tiles whose rows are bent, the place of row 0 away from the scroll's.
  class BentScreen < VBlank::Scene
    def initialize(name, map, by, mask)
      @ground = background name, tiles: name, map: map
      @ground.scroll_each_row { |row| ((row + by) & mask) + by }
    end

    def update; end
  end

  # A screen of its own tiles that scrolls a dot a pass, its rows straight.
  class ScrollingScreen < VBlank::Scene
    def initialize(name, map)
      @ground = background name, tiles: name, map: map
      @at = 0
    end

    def update
      @at += 1
      @ground.scroll_to @at, 0
    end
  end

  # Two screens of 280 tiles each, more together than the console holds, so each change from one to
  # the other turns the display off.
  private def swapping_bent_scenes
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      first_map = ManyTiles.declare(self, :first_tiles, 280, :red)
      second_map = ManyTiles.declare(self, :second_tiles, 280, :blue, from: 280)
      first = scene BentScreen, :first_tiles, first_map, 5, 7
      second = scene BentScreen, :second_tiles, second_map, 12, 3
      pass = 0
      which = 0
      game_loop do
        pass += 1
        tint :green, 6 + ((pass & 3) * 10)
        which ^= 1 if pass % 11 == 0
        first.update if which == 0
        second.update if which == 1
      end
    end
    b.finalize_program
    b.program
  end

  # A bent screen for ten passes, then one that scrolls.
  private def bent_then_scrolling
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      first_map = ManyTiles.declare(self, :first_tiles, 40, :red)
      second_map = ManyTiles.declare(self, :second_tiles, 40, :blue, from: 40)
      first = scene BentScreen, :first_tiles, first_map, 5, 7
      second = scene ScrollingScreen, :second_tiles, second_map
      pass = 0
      game_loop do
        pass += 1
        tint :green, 6 + ((pass & 3) * 10)
        first.update if pass < 11
        second.update if pass >= 11
      end
    end
    b.finalize_program
    b.program
  end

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
  # every pass; +scroll+ scrolls the background a dot a pass, :across or :down.
  private def changing_game(recording:, lists: 16, driver: true, load: 0, each_pass: false, bent: nil, bar: false,
                            every: EVERY, cells: 0, scroll: nil, wave: nil)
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
      phase = 0
      ground.scroll_each_row { |row| (row + phase) & wave } if wave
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
        phase = pass
        ground.scroll_to pass, 0 if scroll == :across
        ground.scroll_to 0, pass if scroll == :down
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
