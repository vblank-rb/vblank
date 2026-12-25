# frozen_string_literal: true

require "test_helper"
require "stringio"

# A Genesis map put up while the game runs, its picture asked at every frame the console shows,
# not at pass ends alone: a frame drawn while the map or the cells changed with it are still going
# in shows a picture the game never had. A map narrower than the plane goes a row at a time
# (Runtime::Tiles's rt_plane_rows_copied), and the blank is 38 lines of the screen.
class TestGenesisMapPutUp < Minitest::Test
  # A recording of a square wave, 15 samples up and 15 down, so its pitch is its rate over 30.
  WAVE = (([100] * 15) + ([-100] * 15)).freeze
  RECORDING_RATE = 13_000

  # A song, and a recording looping under it, started by the game +builder+ is making.
  def self.play_song_and_recording(builder)
    builder.instance_eval do
      enable_sound
      sample(:clip, pcm: WAVE, rate: RECORDING_RATE).play(loop: true)
      song(:tune) do
        tempo 900
        voice(:pad, plays: :wave) { 8.times { note :A3, :eighth; note :C4, :eighth } }
      end
      play_song :tune
    end
  end

  # A narrow room's two maps, red and blue, shown in turns, a map put up on every pass; or none
  # put up, for +putting_up+ false. A song and a recording play for +sounding+.
  def self.alternating_game(putting_up: true, sounding: false)
    VBlank.game("PUT UP COST", consoles: %i[genesis]) do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art
      room = background :room, tiles: :set, map: { red: Array.new(28) { "#" * 40 }, blue: Array.new(28) { "." * 40 } }
      TestGenesisMapPutUp.play_song_and_recording(self) if sounding
      tick = 0
      game_loop do
        tick += 1
        room.show_map tick & 1 if putting_up
      end
    end
  end

  # A green field, then a scene that puts a blue room up and, in the same pass, turns +rows+ of its
  # rows red from the top, +across+ cells each. +kept+ counts them by numbers the game keeps, so
  # loops write them as it plays; the other writes the numbers in the program. +size+ is the
  # room's cells, across and down.
  def self.room_game(rows, kept:, sounding: false, size: [40, 28])
    VBlank.game("MAP PUT UP", consoles: %i[genesis]) do
      screen :tiled
      TestGenesisMapPutUp.play_song_and_recording(self) if sounding
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      background :first, tiles: :set, map: Array.new(28) { "g" * 40 }
      down = rows
      across = 40
      scene(:waiting) { nil }
      scene(:boxed) do
        room = background :room, tiles: :set, map: Array.new(size[1]) { "." * size[0] }
        if kept
          row = 0
          while row < down
            column = 0
            while column < across
              room.set_tile column, row, "#"
              column += 1
            end
            row += 1
          end
        else
          row = 0
          while row < rows
            column = 0
            while column < 40
              room.set_tile column, row, "#"
              column += 1
            end
            row += 1
          end
        end
      end
      state = 0
      tick = 0
      game_loop do
        down = rows if pressed(:a) # a write, so that down is a number the game keeps
        across = 40 if pressed(:a) # a write, so that across is a number the game keeps
        tick += 1
        state = 1 if tick == 3
        call({ 0 => :waiting, 1 => :boxed }, number: :state)
      end
    end
  end

  # A room +wide+ cells across, its two maps shown one after the other, each row unlike the next.
  def self.odd_width_game(wide, sounding: false)
    VBlank.game("ODD WIDTH", consoles: %i[genesis]) do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art
      rows = Array.new(28) { |row| Array.new(wide) { |column| (row + column).even? ? "#" : "." }.join }
      room = background :room, tiles: :set, map: { one: rows, other: rows.reverse.map(&:reverse) }
      TestGenesisMapPutUp.play_song_and_recording(self) if sounding
      tick = 0
      game_loop do
        tick += 1
        room.show_map :other if tick == 3
      end
    end
  end

  # Two backgrounds, each narrower than the plane and with two maps, that change map in one pass.
  def self.two_maps_game
    VBlank.game("TWO MAPS", consoles: %i[genesis]) do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      image(:white_art, "#" => :white) { "########\n" * 8 }
      tiles :back, "#" => :red_art, "." => :blue_art
      tiles :front, "g" => :green_art, "w" => :white_art
      layers :far, :near
      sky = layer(:far) do
        background :sky, tiles: :back, map: { day: Array.new(20) { "#" * 40 }, night: Array.new(20) { "." * 40 } }
      end
      ground = layer(:near) do
        background :ground, tiles: :front, map: { day: Array.new(20) { "g " * 20 }, night: Array.new(20) { " w" * 20 } }
      end
      tick = 0
      game_loop do
        tick += 1
        if tick == 3
          sky.show_map :night
          ground.show_map :night
        end
      end
    end
  end

  # One, six and ten rows of cells, changed from the top row down.
  [1, 6, 10].each do |rows|
    { "kept by the game" => true, "written in the program" => false }.each do |counts, kept|
      define_method(:"test_a_map_put_up_with_#{rows * 40}_cells_changed_shows_whole_counts_#{counts.tr(' ', '_')}") do
        assert_every_frame_is_the_interpreters(TestGenesisMapPutUp.room_game(rows, kept: kept))
      end
    end
  end

  # The put-up waits for nothing, so it shows whole with a song and a recording playing.
  def test_a_map_put_up_with_400_cells_changed_under_a_song_and_a_recording_shows_whole
    [true, false].each do |kept|
      assert_every_frame_is_the_interpreters(TestGenesisMapPutUp.room_game(10, kept: kept, sounding: true))
    end
  end

  # The biggest rooms a put-up with a row of cells is whole at, in a game with a recording, where
  # the processor writes the map's rows: what the runtime's "What can tear" promises.
  [[44, 28], [40, 32]].each do |wide, tall|
    define_method(:"test_a_#{wide}_by_#{tall}_room_put_up_with_40_cells_under_a_recording_shows_whole") do
      [true, false].each do |kept|
        game = TestGenesisMapPutUp.room_game(1, kept: kept, sounding: true, size: [wide, tall])
        assert_every_frame_is_the_interpreters(game)
      end
    end
  end

  # A map put up on every pass leaves a recording alone: it keeps its pitch and loses no wave.
  # Copied by the video chip it would not, since each copy stops the sound processor
  # (docs/genesis/dma-and-the-sound-processor.md).
  def test_a_recording_is_not_disturbed_by_a_map_put_up_on_every_pass
    heard = crossings_of_recording(TestGenesisMapPutUp.alternating_game(sounding: true))
    wave = SAMPLE_RATE * WAVE.size / RECORDING_RATE.to_f
    waves = heard.each_cons(2).sum { |before, after| ((after - before) / wave).round }

    assert_in_delta RECORDING_RATE / WAVE.size.to_f, waves * SAMPLE_RATE / (heard.last - heard.first), 2
    assert_operator heard.each_cons(2).map { |before, after| after - before }.max, :<, wave * 1.25, "no wave is lost"
  end

  [39, 1].each do |wide|
    define_method(:"test_a_map_#{wide}_cells_wide_is_put_up_whole") do
      assert_every_frame_is_the_interpreters(TestGenesisMapPutUp.odd_width_game(wide))
      assert_every_frame_is_the_interpreters(TestGenesisMapPutUp.odd_width_game(wide, sounding: true))
    end
  end

  def test_two_narrow_maps_changed_in_one_pass_show_whole
    assert_every_frame_is_the_interpreters(TestGenesisMapPutUp.two_maps_game)
  end

  # What putting a 40 by 28 map up costs, in lines of the screen: the map alone, shown again
  # on every pass. The budget is the blank less what the cells changed with it need: a blank is 38
  # lines, and a DMA moves a map of this size, 2240 bytes, in 11 of them (Sega's software manual,
  # "DMA transfer capacity": 205 bytes a line of the blank).
  MOST_LINES_A_PUT_UP = 20
  LINES_A_FRAME = 262
  PASSES = 24

  def test_a_narrow_map_is_put_up_in_part_of_a_blank
    assert_put_up_takes_at_most(MOST_LINES_A_PUT_UP, TestGenesisMapPutUp.alternating_game)
  end

  # In a game with recordings the processor writes the rows, at about twenty cycles for two cells.
  MOST_LINES_A_PUT_UP_WRITTEN = 30

  def test_a_narrow_map_is_put_up_within_a_blank_in_a_game_with_recordings
    assert_put_up_takes_at_most(MOST_LINES_A_PUT_UP_WRITTEN, TestGenesisMapPutUp.alternating_game(sounding: true))
  end

  private

  FRAMES_WATCHED = 14
  SAMPLE_RATE = 44_100

  private def assert_put_up_takes_at_most(most, game)
    rom = game.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false)
    result = rom.profile(out: StringIO.new, frames: PASSES)
    lines = result.runtime.select { |spent| spent.routine.to_s.match?(/\Art_(plane|vram)/) }.sum(&:share) * LINES_A_FRAME

    assert_equal({ 1 => PASSES }, result.passes_by_frames, "every pass fits in one frame")
    assert_operator lines, :<=, most, "putting the map up takes #{lines.round(1)} lines"
  end

  # Where the recording's waves cross their middle upward, in the emulator's samples, over the last
  # three seconds of four. It is heard alone, on the FM chip's sixth voice, which the song leaves
  # to it.
  def crossings_of_recording(game)
    rom = game.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false)
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 0)
    reader.hearing(only: [:fm6]).step(240)
    left = reader.audio_samples.each_slice(2).map(&:first).last(3 * SAMPLE_RATE)
    middle = (left.max + left.min) / 2.0
    left.each_cons(2).with_index.filter_map do |(before, after), i|
      i + ((middle - before) / (after - before).to_f) if before < middle && after >= middle
    end
  end

  # Every frame the console shows, from its first with a picture, is one the interpreter showed,
  # none before the one the console showed last.
  def assert_every_frame_is_the_interpreters(game)
    wanted = interpreter_pictures(game)
    shown = console_pictures(game).drop_while { |picture| picture.uniq == [wanted_black] }
    at = 0

    refute_empty shown, "the console showed no picture"
    shown.each_with_index do |picture, frame|
      found = wanted.drop(at).index(picture)
      assert found, "frame #{frame + 1} of the console's pictures is none the interpreter showed: " \
                    "#{picture.each_slice(40).map { |row| row.uniq.join('/') }.uniq.join(', ')}"
      at += found
    end
  end

  def wanted_black = VBlank::Testing.shown(:black)

  # The colour in the middle of each cell of the screen, 40 across and 28 down.
  def cell_colors = Array.new(28) { |row| Array.new(40) { |column| yield((column * 8) + 4, (row * 8) + 4) } }.flatten

  def interpreter_pictures(game)
    reference = VBlank::IR::Backends::Reference.new
    pictures = []
    reference.each_vblank { pictures << cell_colors { |x, y| VBlank::Testing.shown(reference.screen.pixel(x, y)) } }
    reference.run(game.program(console: :genesis), frames: FRAMES_WATCHED)
    pictures
  end

  # The console's picture on each of its first frames. Before the game has set the video chip up
  # it draws a narrower, black screen, read as black.
  def console_pictures(game)
    rom = game.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false)
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 1)
    Array.new(FRAMES_WATCHED) do
      set_up = reader.screen_width == VBlank::Console::GENESIS.screen_width
      cell_colors { |x, y| set_up ? reader.pixel_gba(x, y) : wanted_black }.tap { reader.step(1) }
    end
  end
end
