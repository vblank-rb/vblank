# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# A map bigger than the Color's grid of cells sends the cells a game changes to picture memory in
# the blank, one at a time by the processor (Runtime::BigMaps), and picture memory takes no write
# while the display reads it (Pan Docs, "Accessing VRAM and OAM"). These games change more cells
# than a blank holds beside the tiles that change picture on the same pass.
class TestGBCBigMapCellsInTheBlank < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  FRAMES_PLAYED = 40
  # A blank that moves puts the sound out by a few lines, so a game plays this long for a wake to
  # come due between the blank counted and the blank there is.
  FRAMES_FOR_LATE_SOUND = 90
  LINE_CYCLES = 2 * 456 # a line's dots; the emulator counts two cycles a dot
  FRAME_CYCLES = VBlank::Console::GBCHardware::LINES * LINE_CYCLES
  # The lines of the blank, after which the display draws again.
  BLANK_LINES = VBlank::Console::GBCHardware::LINES - VBlank::Console::GBCHardware::SCREEN_HEIGHT
  # The passes between two changes of the cells, so a change that goes in late is still seen.
  PASSES_BETWEEN_CHANGES = 8
  # The last pass on which the stepped game changes its cells.
  LAST_CHANGE = 16
  # A character for each tile of a group but the two the rest of the map is made of.
  TILE_KEYS = [*"c".."z", *"A".."Z", *"0".."9", *"!".."-"].freeze

  VBlank::Testing::InRactors.share_constants(self)

  def test_cells_that_miss_their_blank_are_written_in_the_next_one
    [{ group: 40, cells: 60, scrolls: false }, { group: 70, cells: 24, scrolls: true }].each do |game|
      GBC::CheckedRun.new.run(changed_cells_game(**game), frames: FRAMES_PLAYED)
    end
    pass
  end

  # A view moved a pixel stays on its cell and works nothing out, so a long list of changed cells
  # would be left for the processor to write. The whole view goes in by the console's copy
  # instead, which holds a pass that changes them to two frames.
  def test_many_cells_changed_under_a_view_that_stays_on_its_cell_go_in_with_the_view
    program = -> { changed_cells_game(group: 30, cells: 60, scrolls: true) }

    GBC::CheckedRun.new.run(program.call, frames: FRAMES_PLAYED)
    run = GBC::HeadlessRun.new.run(program.call, frames: FRAMES_PLAYED)

    assert_equal 2, (1...run[:pass]).map { |pass| run.frames_took(pass) }.max
  end

  # A view stepped a cell over and back beside a looping recording and a tile that changes
  # picture: the cells miss their blank, and the pass still has to end. The run stops a pass
  # that does not end in 600 frames.
  def test_a_view_stepped_over_and_back_beside_a_recording_never_sticks
    GBC::CheckedRun.new.run(stepped_view_game(rate: nil, cells: 0), frames: FRAMES_PLAYED)
    pass
  end

  # The driver holds the wakes that come due in a blank that has copies to make, until they are
  # made. Cells that missed are such a copy, and the sound has to stay in order round them.
  def test_the_sound_stays_in_order_where_cells_miss_a_blank
    GBC::CheckedRun.new.run(stepped_view_game(rate: 500, cells: 0, rows: 48, columns: 64), frames: FRAMES_PLAYED)
    pass
  end

  # Cells that missed a blank are written in the next, which can take until the display is part
  # way down the screen. A bent row's scroll is set at the screen's top and at each line's end, so
  # what sets the first row's has to come before those writes.
  def test_bent_rows_stay_in_place_where_cells_miss_a_blank
    [0, 24].each do |cells|
      program = stepped_view_game(rate: nil, cells: cells, bends: true)
      GBC::CheckedRun.new.run(program, frames: FRAMES_PLAYED)
    end
    pass
  end

  # A sound driver woken this often, each wake with four voices to change, leaves the blank no room
  # for the cells. They are then written while the display draws, in the gap that ends each line.
  # A cell written so can show half old for that one frame, so the screen is read after the last
  # change has had time to settle.
  #
  # A cell's wait for a gap and its two writes are safe only together: a wake taken between them
  # leaves the writes for when the display draws again, and the cell is lost. The interrupts are
  # held off from one to the other. At the slower of these two rates a wake comes there.
  def test_cells_go_in_between_lines_when_sound_leaves_the_blank_no_room
    [900, 1000].each do |rate|
      program = -> { stepped_view_game(rate: rate, cells: 24) }

      played = GBC::HeadlessRun.new.run(program.call, frames: FRAMES_PLAYED)
      wanted = VBlank::IR::Backends::Reference.new.run(program.call, frames: FRAMES_PLAYED)

      apart = pixels_apart(wanted.screen, played.screen)
      assert_empty apart.first(8), "pixels that differ at #{rate}, as [x, y]"
      missed = lines_after_the_blank_began(program.call, "rt_big_view_missed_cell")
      assert_operator missed.max, :>=, BLANK_LINES
    end
  end

  # Sound on the timer counts the screen's frames from the first one, and the display switched
  # off and on starts a frame over (Pan Docs, "LCD Control"). So beside such sound a view that
  # stays on its cell leaves the changed cells to the blank: the whole view put in by the
  # console's copy can need the display off, and the sound then ran late.
  def test_sound_keeps_its_time_where_cells_change_under_a_view_that_stays_on_its_cell
    %i[driver recording].each do |sound|
      GBC::CheckedRun.new.run(changed_cells_game(group: 40, cells: 48, scrolls: true, sound: sound, every: 2),
                              frames: FRAMES_FOR_LATE_SOUND)
    end
    pass
  end

  private def pixels_apart(wanted, played)
    columns = (0...VBlank::Console::GBCHardware::SCREEN_WIDTH).to_a
    rows = (0...VBlank::Console::GBCHardware::SCREEN_HEIGHT).to_a
    columns.product(rows).reject { |x, y| wanted.pixel(x, y) == played.pixel(x, y) }
  end

  # The lines from the start of the last blank to each arrival at +label+, over the frames played.
  private def lines_after_the_blank_began(program, label)
    VBlank::Diagnostics::Emulator.load!
    cartridge = GBC.new.build(program)
    at = cartridge.built.code.fetch(label).address
    vector = VBlank::Console::GBCHardware::VBLANK_VECTOR
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.gbc")
      File.binwrite(path, cartridge.bytes)
      core = RubyGBAEmulator::Core.new(path, dir, nil)
      core.record_arrivals([at, vector])
      blank = nil
      lines = Array.new(FRAMES_PLAYED) do
        core.run_frame
        core.take_arrivals.filter_map do |pc, *, cycle|
          next (blank = cycle) && nil if pc == vector

          ((cycle - blank) % FRAME_CYCLES) / LINE_CYCLES if blank
        end
      end
      core.destroy
      lines.flatten
    end
  end

  # A map of +columns+ cells by +rows+ whose view steps a cell over and back every two passes,
  # with one tile that changes picture, a bar, a song and a looping recording. With +rate+ the
  # sound driver wakes that many times a second. +cells+ cells are changed with set_tile every
  # four passes, until LAST_CHANGE. With +bends+ every other row is a pixel to the side.
  private def stepped_view_game(rate:, cells:, rows: 24, columns: 40, bends: false)
    last_change = LAST_CHANGE
    VBlank.game("STEPPED", consoles: %i[gbc]) do
      screen :tiled
      colors :art, %i[black yellow cyan magenta]
      3.times { |p| image :"lit#{p}", width: 8, height: 8, colors: :art, places: Array.new(64, p + 1) }
      2.times { |p| image :"still#{p}", width: 8, height: 8, colors: :art, places: Array.new(64) { |i| ((i + p) % 3) + 1 } }
      board = tile_pictures :board, tiles: { t0: %i[lit0 lit1 lit2] }, colors: :art
      tiles :field, "A" => board[:t0], "." => :still0, "#" => :still1
      map = Array.new(rows) { |r| Array.new(columns) { |c| r + c == 0 ? "A" : (((r + c) % 3).zero? ? "#" : ".") }.join }
      ground = background :ground, tiles: :field, map: map
      ground.scroll_each_row { |row| row & 1 } if bends
      tiles :bar_tiles, "#" => :still1
      score = status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: 128
      score.covers_sprites = true
      enable_sound
      rate ? sound_driver(interrupts_per_second: rate) : sound_driver
      drone = sample :hum, pcm: ([80] * 16) + ([-80] * 16)
      song(:tune) do
        tempo 900
        shake = { depth: 2, speed: 8 }
        voice(:lead) { 16.times { note :C4, :sixteenth, vibrato: shake; note :G4, :sixteenth, vibrato: shake } }
        voice(:bass) { 16.times { note :G3, :sixteenth, vibrato: shake; note :C3, :sixteenth, vibrato: shake } }
        voice(:wave, plays: :triangle) { 16.times { note :C4, :sixteenth; note :E4, :sixteenth } }
        voice(:hiss, plays: :noise) { 16.times { note :C4, :sixteenth; note :C6, :sixteenth } }
      end
      pass = 0
      game_loop do
        pass += 1
        play_song :tune if pass == 3
        drone.play(loop: true) if pass == 3
        if pass % 4 == 0 && pass <= last_change
          filling = pass % 8 == 0 ? 1 : 0
          cells.times do |i|
            filling == 1 ? ground.set_tile(i % 20, 2 + (i / 20), "#") : ground.set_tile(i % 20, 2 + (i / 20), ".")
          end
        end
        board.show((pass / 2) % 3) if pass % 2 == 0
        if (pass / 2) % 2 == 1
          ground.scroll_to(8, 0)
        else
          ground.scroll_to(0, 0)
        end
      end
    end.program(console: :gbc)
  end

  # A map of 40 cells each way whose first +group+ cells change picture together, as +cells+ others
  # are changed with set_tile, every +every+ passes. With +scrolls+ the view moves a pixel to and
  # fro each pass. +sound+ plays a song on the sound driver (:driver), or a song and a looping
  # recording with no driver (:recording).
  private def changed_cells_game(group:, cells:, scrolls:, sound: nil, every: PASSES_BETWEEN_CHANGES)
    keys = TILE_KEYS.first(group)
    VBlank.game("CELLS", consoles: %i[gbc]) do
      screen :tiled
      colors :art, %i[black red green blue]
      3.times { |p| image :"g#{p}", width: 8, height: 8, colors: :art, places: Array.new(64, p + 1) }
      image :one, width: 8, height: 8, colors: :art, places: Array.new(64, 1)
      image :two, width: 8, height: 8, colors: :art, places: Array.new(64, 2)
      board = tile_pictures :board, tiles: Array.new(group) { |t| [:"t#{t}", %i[g0 g1 g2]] }.to_h, colors: :art
      tiles :field, { "." => :one, "#" => :two }.merge(keys.zip(Array.new(group) { |t| board[:"t#{t}"] }).to_h)
      rows = keys.each_slice(20).map { |row| row.join.ljust(40, ".") }
      ground = background :ground, tiles: :field, map: rows + Array.new(40 - rows.length) { "." * 40 }
      hum = nil
      if sound
        enable_sound
        sound_driver if sound == :driver
        hum = sample :hum, pcm: ([80] * 16) + ([-80] * 16) if sound == :recording
        song(:tune) do
          tempo 150
          8.times { note :C4, :eighth; note :G4, :eighth }
        end
      end
      pass = 0
      changed = 0
      game_loop do
        pass += 1
        play_song :tune if sound && pass == 3
        hum.play(loop: true) if hum && pass == 3
        ground.scroll_to(pass & 1, 0) if scrolls
        if pass % every == 0
          changed = 1 - changed
          board.show((pass / every) % 3)
          if changed == 1
            cells.times { |i| ground.set_tile i % 20, 5 + (i / 20), "#" }
          else
            cells.times { |i| ground.set_tile i % 20, 5 + (i / 20), "." }
          end
        end
      end
    end.program(console: :gbc)
  end
end
