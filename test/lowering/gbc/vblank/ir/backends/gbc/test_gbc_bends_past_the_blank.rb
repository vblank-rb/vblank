# frozen_string_literal: true

require "test_helper"

# Rows that sway on the Color while a pass changes more cells than one blank holds. The cells the
# blank does not reach go in while the display draws, so rows that can move must have their bends in
# place for the line interrupt before that, and rows that never move must not pay for a copy.
# Every frame the console shows is held to the interpreter's picture, not only one a pass.
class TestGBCBendsPastTheBlank < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  PASSES = 60

  # The frames each game took to reach PASSES before its bends were copied only where they
  # changed, when every blank copied them: what it must still not take more than.
  FRAMES_WITH_A_STEADY_SWAY = 176
  FRAMES_WITH_A_STILL_OFFSET = 203
  # The same for games changing more cells than one blank holds, by the cells each changes: what
  # each took when every late cell was asked about on its own.
  FRAMES_WITH_LATE_CELLS = { 28 => 123, 29 => 140, 31 => 126, 32 => 173, 40 => 175 }.freeze

  def test_a_moving_sway_is_whole_in_every_frame
    _frames, torn = show(swaying_game(cells: 28, sway: :moving))

    assert_empty torn, "frames that show no one pass whole, each with the pass on screen"
  end

  # The cells the blank has no room for go in while the display draws: a row of them shows from
  # line 64, the next from line 72, and a third from line 80. They must all be in ahead of the
  # display with lines to spare, not by the luck of where a wake of the sound driver falls.
  def test_more_cells_than_the_blank_holds_are_whole_in_every_frame
    FRAMES_WITH_LATE_CELLS.each do |cells, most|
      frames, torn = show(swaying_game(cells: cells, sway: :moving))

      assert_empty torn, "frames that show no one pass whole with #{cells} cells, each with the pass on screen"
      assert_operator frames, :<=, most, "frames taken with #{cells} cells"
    end
  end

  # A cell eight rows from the one before it has the same low byte of its place in the map, so only
  # the high byte says it is not in the same row.
  def test_late_cells_eight_rows_apart_go_in_where_the_game_asked
    GBC::CheckedRun.new.run(swaying_game(cells: 32, sway: :moving, apart: true), frames: PASSES)
    pass
  end

  # Which rows step aside is picked by a number that moves, though each row's step is fixed.
  def test_a_sway_whose_test_reads_a_moving_number_is_whole_in_every_frame
    _frames, torn = show(swaying_game(cells: 28, sway: :split))

    assert_empty torn, "frames that show no one pass whole, each with the pass on screen"
  end

  # A sway that never moves, and a game that changes no cell, have nothing to copy ahead of late
  # cells, and build no code to do it.
  def test_a_steady_sway_and_a_game_changing_no_cell_build_no_early_copy
    assert builds_early_copy?(swaying_game(cells: 28, sway: :moving))
    refute builds_early_copy?(swaying_game(cells: 28, sway: :steady))
    refute builds_early_copy?(swaying_game(cells: 0, sway: :moving))
  end

  def test_a_steady_sway_is_whole_and_takes_no_more_frames
    frames, torn = show(swaying_game(cells: 28, sway: :steady))

    assert_empty torn, "frames that show no one pass whole, each with the pass on screen"
    assert_operator frames, :<=, FRAMES_WITH_A_STEADY_SWAY
  end

  def test_a_sway_that_could_move_and_does_not_takes_no_more_frames
    frames, torn = show(swaying_game(cells: 32, sway: :still_offset))

    assert_empty torn, "frames that show no one pass whole, each with the pass on screen"
    assert_operator frames, :<=, FRAMES_WITH_A_STILL_OFFSET
  end

  private

  def builds_early_copy?(program)
    GBC.new.build(program, title: "SWAY").built.runtime.key?(GBC::Runtime::Picture::BENDS_MAY_DIFFER)
  end

  # The frames it takes to reach PASSES, and each frame shown on the way that is neither the pass
  # on screen's picture whole nor the one of a pass either side.
  def show(program)
    pictures = passes_of(program)
    rom = GBC.new.build(program, title: "SWAY")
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
        next unless pass.between?(5, PASSES - 1)

        shown = colors(core.video_buffer_into(buffer))
        torn << [frames, pass] unless ((pass - 2)..pass).any? { |at| pictures[at] == shown }
      end
      [frames, torn]
    ensure
      core&.destroy
    end
  end

  # The interpreter's picture of each pass, the first at 0.
  def passes_of(program)
    pictures = []
    interpreter = VBlank::IR::Backends::Reference.new
    interpreter.each_vblank do
      pictures << VBlank::IR::Backends::RunComparison.pixels_over(interpreter.screen, 160, 144).dup
    end
    interpreter.run(program, frames: PASSES + 1)
    pictures
  end

  def colors(buffer)
    Array.new(160 * 144) do |i|
      at = i * 4
      (buffer.getbyte(at) >> 3) | ((buffer.getbyte(at + 1) >> 3) << 5) | ((buffer.getbyte(at + 2) >> 3) << 10)
    end
  end

  # A map of two tiles whose columns show how far along each row sits, rows that sway, cells
  # changed from row 8 down on every pass, and a recording and a song on the sound driver. With
  # +apart+ the cells are written by turns in rows 4 and 12, each one of four tiles.
  def swaying_game(cells:, sway:, apart: false)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image :stripes, width: 8, height: 8, colors: [:black, :white], places: Array.new(64) { |i| i % 2 }
      image :bands, width: 8, height: 8, colors: [:black, :white], places: Array.new(64) { |i| (i / 8) % 2 }
      if apart
        image :dots, width: 8, height: 8, colors: [:black, :white], places: Array.new(64) { |i| (i % 9).zero? ? 1 : 0 }
        image :solid, width: 8, height: 8, colors: [:black, :white], places: Array.new(64, 1)
        tiles :field, "a" => :stripes, "c" => :bands, "d" => :dots, "e" => :solid
      else
        tiles :field, "a" => :stripes, "c" => :bands
      end
      rows = Array.new(32) { |y| (0...32).map { |x| (x + y).even? ? "a" : "c" }.join }
      ground = background :ground, tiles: :field, map: rows
      offset = 0
      case sway
      when :moving then ground.scroll_each_row { |row| (row + offset) & 3 }
      when :steady then ground.scroll_each_row { |row| row & 3 }
      when :still_offset then ground.scroll_each_row { |row| (row + offset) & 3 }
      when :split then ground.scroll_each_row { |row| row > (offset & 63) ? 4 : 0 }
      end
      sound_driver
      hum = sample :hum, pcm: Array.new(2048) { |i| (i / 16).even? ? 60 : -60 }
      song :tune do
        tempo 150
        voice(:a) { 16.times { note :C4, :eighth; note :G4, :eighth } }
      end
      pass = 0
      game_loop do
        pass += 1
        if pass == 3
          play_song :tune
          hum.play(loop: true)
        end
        offset += 1 if sway == :moving || sway == :split
        if apart
          cells.times { |i| ground.set_tile (i / 2) % 20, (i.odd? ? 12 : 4) + (i / 40), (pass + i) & 3 }
        elsif cells > 0
          cells.times { |n| ground.set_tile n % 20, 8 + (n / 20), pass.even? ? "a" : "c" }
        end
      end
    end
    b.finalize_program
    b.program
  end
end
