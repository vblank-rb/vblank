# frozen_string_literal: true

require "test_helper"

# Tiles that change picture, groups of `tile_pictures` and tiles painted from an Array, are copied
# into video memory in the blank after the pass. Video memory takes no write while the display reads
# it (Pan Docs, "Accessing VRAM and OAM"), so what of a copy goes after the blank is lost: a copy
# found to have ended past it is made again in the next one (Runtime::TileCopies).
class TestGBCTileRunsInTheBlank < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  # Six groups: four of 12 tiles and two of 2, each drawn from a list of colours of its own.
  GROUP_SIZES = [12, 12, 12, 12, 2, 2].freeze
  TILE_KEYS = [*"a".."z", *"A".."Z"].freeze
  SHOWN_ON_PASS = 10
  # Sizes of Arrays that fill the half of work memory always in view. The last declared is placed
  # first, and each goes there while it fits, so what is left of it is less than a small Array.
  PAINTED_FILLS = [0x33, 0x55, 0xFF].freeze
  FILLING_SIZES = (([1] * 4) + ([4] * 4) + ([16] * 4) + ([64] * 4) + ([256] * 6)).freeze
  FRAMES_PLAYED = 40

  SWEPT_FRAMES = 200
  LONG_PLAYED = 600
  # The pass after the first show of a game that shows every fourth pass, whose song has just begun.
  FIRST_SHOWN_PASS = 6
  SETTLING_FRAMES = 8
  LINE_CYCLES = 2 * 456 # a line's dots; the emulator counts two cycles a dot
  BLOCK_CYCLES = 2 * 32 # sixteen bytes by the console's own copy
  BLANK_CYCLES = (VBlank::Console::GBCHardware::LINES - VBlank::Console::GBCHardware::SCREEN_HEIGHT) * LINE_CYCLES
  # Line 0's OAM scan, 80 dots, comes before the display first draws, so a copy can end in it.
  OAM_SCAN_CYCLES = 2 * 80
  # How near the end of the blank an ending is left unjudged: the blank is timed by its interrupt,
  # and a copy starts a few instructions after its routine does.
  EDGE_CYCLES = 2 * 40
  ZERO_FLAG_BIT = 7
  MODES = 4

  # The pass of `SHOWN_ON_PASS` shows every group and changes all 16 palettes with a tint, so the
  # blank has the sprite table, the palettes and the tiles to hold, and no room for them all.
  def test_groups_shown_on_the_pass_that_changes_every_palette_show_as_the_interpreter_shows_them
    GBC::CheckedRun.new.run(groups_game, frames: FRAMES_PLAYED)
    pass
  end

  def test_tiles_painted_from_an_array_on_the_pass_that_changes_every_palette_show_as_the_interpreter_shows_them
    GBC::CheckedRun.new.run(painted_game, frames: FRAMES_PLAYED)
    pass
  end

  # A group that misses its blank has part of its new picture in until its copy is made again. That
  # is one frame where the next blank holds what missed, as here, on the pass that shows six groups
  # and changes every palette.
  def test_a_group_the_next_blank_holds_shows_some_of_each_picture_for_one_frame_at_most
    halves = halves_shown(groups_game, group_cells(GROUP_SIZES))

    assert_empty halves.select { |frame, group| halves.include?([frame + 1, group]) }
    assert_empty halves_shown(every_pass_game(groups: [30], sound: :driver, changing_palettes: false), group_cells([30]))
  end

  # 120 tiles are nearly a blank of their own, and none has room for them once it has begun with
  # anything else. So after the blank they miss they go in over two more, and the group shows some
  # of each picture until then: two frames. The pass waits for them, so its picture is whole when it
  # is shown.
  def test_a_group_as_long_as_a_blank_beside_many_cells_shows_some_of_each_picture_until_it_is_in
    game = -> { long_group_beside_cells_game(size: 120, cells: 200) }
    halves = halves_shown(game.call, [(0...120).map { |i| [i % 20, i / 20] }], frames: SWEPT_FRAMES).map(&:first)

    GBC::CheckedRun.new.run(game.call, frames: 90)
    assert_equal 2, halves.chunk_while { |a, b| b == a + 1 }.map(&:size).max
  end

  # A group whose tiles sit apart in picture memory is a copy for each, with the next one's
  # registers written between: more of the blank than the tiles alone, and what is judged to fit.
  def test_a_group_in_several_stretches_shows_whole_on_every_frame
    cells = [(0...12).map { |t| [(t * 2) % 20, (t * 2) / 20] }]

    assert_empty halves_shown(split_run_game(size: 12, sound: false), cells)
  end

  # The frames of +program+ on which a group, whose tiles are at its +cells+, shows two pictures at
  # once, with the group.
  private def halves_shown(program, cells, frames: FRAMES_PLAYED)
    reader = VBlank::Diagnostics::Verifier.new(GBC.new.build(program), frames: 0)
    frames.times.flat_map do |frame|
      reader.step
      cells.each_with_index.filter_map do |of_group, group|
        [frame, group] if of_group.map { |col, row| reader.pixel_gba((col * 8) + 4, (row * 8) + 4) }.uniq.size > 1
      end
    end
  ensure
    reader&.close
  end

  # The first show is still waiting for the blank when the next pass asks for another picture.
  def test_the_last_of_two_shows_on_passes_that_follow_is_the_one_that_shows
    GBC::CheckedRun.new.run(groups_game(shown_again: true), frames: FRAMES_PLAYED)
    pass
  end

  # A game whose every blank is the same: every pass changes every palette and shows a group. The
  # group goes into one of the blanks after, and the game goes on.
  def test_a_group_shown_on_every_pass_that_changes_every_palette_goes_in_and_the_game_goes_on
    program = every_pass_game(groups: [50])

    GBC::CheckedRun.new.run(program, frames: 90)
    run = GBC::HeadlessRun.new.run(program, frames: 90)

    assert_operator run[:pass], :>=, 40
  end

  def test_every_group_shown_on_every_pass_that_changes_every_palette_goes_in_and_the_game_goes_on
    program = every_pass_game(groups: GROUP_SIZES)

    GBC::CheckedRun.new.run(program, frames: 120)
    run = GBC::HeadlessRun.new.run(program, frames: 120)

    assert_operator run[:pass], :>=, 30
  end

  # A recording's samples are sent from a timer's interrupt, and a song plays beside it, so the
  # blank has the least room and an interrupt can come at any point of it.
  def test_groups_go_in_beside_a_recording_and_a_song
    program = every_pass_game(groups: GROUP_SIZES, sound: true)

    GBC::CheckedRun.new.run(program, frames: 120)
    run = GBC::HeadlessRun.new.run(program, frames: 120)

    assert_operator run[:pass], :>=, 25
  end

  # Where a recording has the timer, the sound driver is woken by the screen's lines, and a wake
  # takes several of them. The copy is tried all the same, and the blank has room for it.
  def test_a_group_beside_the_sound_driver_and_a_recording_takes_no_second_frame
    program = every_pass_game(groups: [30], sound: :driver, changing_palettes: false)

    GBC::CheckedRun.new.run(program, frames: 120)
    run = GBC::HeadlessRun.new.run(program, frames: 120)

    assert_equal 1, (5..25).map { |pass| run.frames_took(pass) }.max
  end

  # A bar the sprites go behind, pictures grouped by room, a looping recording and a song take most
  # of every blank before the tiles come to it, and leave less than a group this long takes. The
  # tiles go first in the blanks after, one or two parts of sixteen in each.
  def test_a_group_no_blank_of_a_busy_game_holds_goes_in_by_parts_over_the_blanks_after
    { 40 => 3, 52 => 4 }.each do |size, most_frames|
      program = every_pass_game(groups: [size], sound: :driver, changing_palettes: false, bar: true, rooms: true)

      run = GBC::HeadlessRun.new.run(program, frames: 200)

      assert_operator (5..60).map { |pass| run.frames_took(pass) }.max, :<=, most_frames, "#{size} tiles"
    end
  end

  # One group of 48 tiles, and one of 24 beside one of 8, shown every few passes by a game whose
  # sound driver is woken once a frame, with a bar the sprites go behind and pictures grouped by
  # room. The blank has room for them, so no pass takes a second frame and none shows half.
  def test_a_large_group_beside_a_bar_and_rooms_goes_in_whole_in_the_blank_of_its_pass
    [[48], [24, 8]].each do |groups|
      game = lambda do
        every_pass_game(groups: groups, sound: :once_a_frame, changing_palettes: false, bar: true, rooms: true,
                        show_every: 4)
      end

      run = GBC::HeadlessRun.new.run(game.call, frames: LONG_PLAYED)
      halves = halves_shown(game.call, group_cells(groups), frames: LONG_PLAYED)

      assert_empty (FIRST_SHOWN_PASS...run[:pass]).select { |pass| run.frames_took(pass) > 1 }, groups.inspect
      assert_empty halves.reject { |frame, _| frame < SETTLING_FRAMES * 2 }, groups.inspect
    end
  end

  # Loads of sprite tiles and groups on the same passes, and loads over one another: the game goes
  # on, and no pass takes more than a few frames. Their copies end in the blank's last lines, so a
  # wake of the sound driver can come due just after the blank that ends the pass, and plays then.
  def test_loads_and_groups_on_the_same_passes_never_hold_the_game_up
    [mixed_load_game(load: 128, group: 100), overlapping_loads_game].each_with_index do |program, game|
      GBC::CheckedRun.new.run(program, frames: 60)
      run = GBC::HeadlessRun.new.run(program, frames: 240)

      assert_equal 240, run[:pass], "game #{game}"
      assert_operator (5...240).map { |pass| run.frames_took(pass) }.max, :<=, 4, "game #{game}"
    end
  end

  # An interrupt taken between a copy and the read of the mode would have a later mode read than the
  # copy ended in, and a copy that is in would be made again. The console holds the processor for
  # the whole of a copy, so one that comes due then is waiting as it ends.
  def test_no_interrupt_comes_between_a_copy_and_the_look_at_the_mode
    tried = [big_run_game(sound: true), big_load_game, every_pass_game(groups: GROUP_SIZES, sound: :driver)]
    tried = tried.flat_map { |program| tries_of_copies(program) }

    assert_operator tried.size, :>=, 100
    assert_empty tried.select { |copy| copy[:interrupted] }
  end

  # 128 tiles are more than what is left of any blank, so they go in by parts, and the pass is shown
  # once they are all there.
  def test_a_run_too_big_for_any_blank_goes_in_over_several
    GBC::CheckedRun.new.run(big_run_game, frames: 60)
    pass
  end

  # A copy that ends past the blank is found by the display's mode once it is done, and one that
  # ends in time is never taken for one.
  def test_a_copy_is_made_again_where_it_ends_after_the_blank_and_nowhere_else
    games = [groups_game, every_pass_game(groups: GROUP_SIZES, sound: :driver), every_pass_game(groups: [50]),
             painted_game, big_run_game, every_pass_game(groups: [40], sound: :driver, changing_palettes: false, bar: true),
             every_pass_game(groups: [28], sound: :driver), every_pass_game(groups: [42], sound: :driver),
             split_run_game(size: 10, sound: true), big_load_game,
             every_pass_game(groups: [24, 12, 12], sound: :driver, changing_palettes: false)]
    tried = games.flat_map { |program| tries_of_copies(program) }
    in_time = BLANK_CYCLES + OAM_SCAN_CYCLES
    past = tried.select { |copy| copy[:ends] > in_time }
    inside = tried.select { |copy| copy[:ends] < in_time - EDGE_CYCLES }

    assert_operator past.size, :>=, 5
    assert_operator inside.size, :>=, 100
    assert_empty past.reject { |copy| copy[:missed] }
    assert_empty inside.select { |copy| copy[:missed] }
  end

  # What is left of a run whose pictures are held in the cartridge is read from the bank they are
  # in, whichever bank the game is in.
  def test_groups_whose_pictures_are_in_two_banks_go_on_from_the_right_one
    GBC::CheckedRun.new.run(two_bank_game, frames: FRAMES_PLAYED)
    pass
  end

  # What fits one blank takes no frame longer for being looked at once it is copied.
  def test_groups_that_fit_the_blank_keep_a_frame_a_pass
    program = groups_game(sizes: [12, 12, 12, 2], changing_palettes: false)

    GBC::CheckedRun.new.run(program, frames: FRAMES_PLAYED)
    run = GBC::HeadlessRun.new.run(program, frames: FRAMES_PLAYED)

    assert_empty (8...30).select { |pass| run.frames_took(pass) > 1 }
  end

  # A blank with no run owed tests one flag, however many runs the game has.
  def test_a_blank_with_no_run_owed_costs_the_same_with_12_runs_as_with_2
    assert_equal idle_runs_cycles(2), idle_runs_cycles(12)
  end

  # What says tiles are waiting is read by the display's interrupt, whichever bank of work memory
  # is in view, so it has its places in the half always in view however much of it the game's
  # Arrays take.
  def test_a_game_with_groups_the_driver_a_bar_and_rooms_builds_with_its_arrays_filling_work_memory
    GBC.new.build(every_pass_game(groups: [30], sound: :driver, changing_palettes: false, bar: true, rooms: true, full: true))
    pass
  end

  def test_a_painted_canvas_with_swaying_rows_and_a_recording_builds_with_its_arrays_filling_work_memory
    GBC.new.build(swaying_canvas_game)
    pass
  end

  # A wake of the sound driver runs with the sound program's bank of work memory in view, and the
  # painted tiles are kept in the game's. With a recording and many wakes a frame, one comes at any
  # point of the copies.
  def test_painted_tiles_are_copied_from_the_game_s_bank_whenever_a_wake_comes
    GBC::CheckedRun.new.run(wake_across_blank_game, frames: 120)
    pass
  end

  # Each copy made and then looked at, as the cycle of the blank it ends on, whether it was found to
  # have missed and whether an interrupt came between it and the look.
  private def tries_of_copies(program)
    VBlank::Diagnostics::Emulator.load!
    cartridge = GBC.new.build(program)
    sent, looked = %w[rt_tiles_sent rt_tiles_sent_in].map { |label| cartridge.built.code.fetch(label).address }
    made_and_looked_at(arrivals_at(cartridge, [sent, looked]), sent, looked)
  end

  private def arrivals_at(cartridge, labels)
    h = VBlank::Console::GBCHardware
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.gbc")
      File.binwrite(path, cartridge.bytes)
      core = RubyGBAEmulator::Core.new(path, dir, nil)
      core.record_arrivals([*labels, h::VBLANK_VECTOR, h::STAT_VECTOR, h::TIMER_VECTOR])
      taken = Array.new(SWEPT_FRAMES) do
        core.run_frame
        core.take_arrivals
      end
      core.destroy
      taken
    end
  end

  # A copy starts with its blocks less one in A, and the look at it ends with Z where it is in. An
  # interrupt that finds the blocks still in A came before the mode was read into it; a copy of so
  # few that they could be a mode is left unjudged.
  private def made_and_looked_at(arrivals, sent, looked)
    h = VBlank::Console::GBCHardware
    frame = h::LINES * LINE_CYCLES
    all = arrivals.flatten(1)
    blank = all.filter_map { |pc, *, cycle| cycle % frame if pc == h::VBLANK_VECTOR }.min
    copy = nil
    all.filter_map do |pc, af, *, cycle|
      if pc == sent
        blocks = (af >> 8) + 1
        copy = { ends: ((cycle - blank) % frame) + (blocks * BLOCK_CYCLES), blocks: blocks, interrupted: false }
        nil
      elsif copy && pc == looked
        done = copy.merge(missed: af[ZERO_FLAG_BIT].zero?)
        copy = nil
        done
      elsif copy
        copy[:interrupted] ||= af >> 8 == copy[:blocks] - 1 && copy[:blocks] > MODES
        nil
      end
    end
  end

  # The cycles of the blank's upload from the step before the runs to the step after, in a game of
  # `runs` groups that shows none of them again, one number a frame once it has settled.
  private def idle_runs_cycles(runs)
    VBlank::Diagnostics::Emulator.load!
    cartridge = GBC.new.build(groups_game(sizes: [2] * runs, changing_palettes: false, shown: false))
    steps = %w[rt_bends_first_row rt_big_view].map { |name| cartridge.built.code.fetch(name).address }
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.gbc")
      File.binwrite(path, cartridge.bytes)
      core = RubyGBAEmulator::Core.new(path, dir, nil)
      core.record_arrivals(steps)
      spans = Array.new(20) do
        core.run_frame
        from, to = core.take_arrivals.map(&:last)
        to - from if to
      end
      core.destroy
      spans.drop(10).uniq
    end
  end

  # The cell of each tile of each group, the groups one after another over the screen's rows.
  private def group_cells(sizes)
    cells = (0...sizes.sum).map { |i| [i % 20, i / 20] }
    sizes.map { |size| cells.shift(size) }
  end

  # The game blocks call these back. Every list of colours they declare is one of its own, so that
  # a tint changes all 16 of the console's palettes: 8 for the background and 8 for the sprites.
  def declare_colors(b)
    b.screen :tiled
    8.times do |i|
      b.colors :"back#{i}", [:transparent, b.rgb(31, i * 4, 0), b.rgb(0, 31, i * 4), b.rgb(i * 4, 0, 31)]
      b.colors :"front#{i}", [:transparent, b.rgb(i * 4, 31, 0), b.rgb(31, 0, i * 4), b.rgb(0, i * 4, 31)]
      b.image :"dot#{i}", width: 8, height: 8, colors: :"front#{i}", places: Array.new(64, 1)
      b.sprite :"dot#{i}", at: [i * 16, 100]
    end
  end

  # A status bar of two rows at the foot of the screen, which the sprites go behind.
  def declare_bar(b)
    b.tiles :bar_tiles, "#" => :still7
    score = b.status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: b.screen_height - 16
    score.covers_sprites = true
  end

  # One group of tile pictures a size of +sizes+, three pictures each, and two still tiles from the
  # lists the groups leave, on a background of them in the order of #group_cells. Gives the groups.
  def declare_groups(b, sizes)
    groups = sizes.each_with_index.map do |size, g|
      3.times { |p| b.image :"g#{g}p#{p}", width: 8, height: 8, colors: :"back#{g % 6}", places: Array.new(64, p + 1) }
      tiles = Array.new(size) { |t| [:"t#{t}", [:"g#{g}p0", :"g#{g}p1", :"g#{g}p2"]] }.to_h
      b.tile_pictures :"board#{g}", tiles: tiles, colors: :"back#{g % 6}"
    end
    b.image :still6, width: 8, height: 8, colors: :back6, places: Array.new(64, 1)
    b.image :still7, width: 8, height: 8, colors: :back7, places: Array.new(64, 2)
    set = { "." => :still6, "#" => :still7 }
    drawn = groups.zip(sizes).flat_map { |group, size| Array.new(size) { |t| group[:"t#{t}"] } }
    keys = TILE_KEYS.first(drawn.size)
    b.tiles :field, set.merge(keys.zip(drawn).to_h)
    rows = keys.each_slice(20).map { |row| row.join.ljust(20, ".") }
    b.background :ground, tiles: :field, map: rows + ["." * 20, "#" * 20]
    groups
  end

  # Every declaration is inside the one block: the block is built more than once, and a handle made
  # outside it would be written to by every one of those builds.
  private def program_of(&block)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval(&block)
    b.finalize_program
    b.program
  end

  private def groups_game(sizes: GROUP_SIZES, changing_palettes: true, shown_again: false, shown: true)
    test = self
    program_of do
      test.declare_colors(self)
      groups = test.declare_groups(self, sizes)
      pass = 0
      game_loop do
        pass += 1
        tint :red, 20 + ((pass & 1) * 10) if changing_palettes
        if changing_palettes
          groups.each { |group| group.show 1 } if pass == SHOWN_ON_PASS
          groups.each { |group| group.show 2 } if shown_again && pass == SHOWN_ON_PASS + 1
        elsif shown && (pass & 3) == 0
          groups.each { |group| group.show((pass >> 2) & 1) }
        end
      end
    end
  end

  # Sprite pictures grouped by room, one room shown, with a sprite drawing one of them.
  def declare_rooms(b)
    8.times { |r| b.image :"thing#{r}", width: 16, height: 16, colors: :front0, places: Array.new(256, (r % 3) + 1) }
    rooms = b.picture_groups :rooms, 4.times.to_h { |r| [r, [:"thing#{r * 2}", :"thing#{(r * 2) + 1}"]] }
    rooms.show 0
    b.sprite :thing0, at: [100, 20]
  end

  # Every pass changes all 16 palettes and shows each group's next picture, and counts itself.
  # +show_every+ shows the next picture on every so many passes instead. A +sound+ of :once_a_frame
  # is the sound driver woken about once a frame, with no recording.
  private def every_pass_game(groups:, sound: false, changing_palettes: true, bar: false, rooms: false, full: false,
                              show_every: 1)
    test = self
    program_of do
      test.declare_colors(self)
      shown = test.declare_groups(self, groups)
      test.declare_bar(self) if bar
      test.declare_rooms(self) if rooms
      if sound
        enable_sound
        sound_driver if sound == :driver
        sound_driver interrupts_per_second: 60 if sound == :once_a_frame
        hum = sample :hum, pcm: ([80] * 16) + ([-80] * 16) unless sound == :once_a_frame
        song :tune do
          tempo 150
          8.times { note :C4, :eighth; note :G4, :eighth }
        end
      end
      pads = (full ? FILLING_SIZES : []).map { |size| Array.new(size, 0, width: :byte) }
      pass = 0
      game_loop do
        pass += 1
        pads.each { |pad| pad[0] = pass & 1 }
        if sound && pass == 3
          hum.play(loop: true) unless sound == :once_a_frame
          play_song :tune
        end
        tint :red, 20 + ((pass & 1) * 10) if changing_palettes
        if show_every == 1
          shown.each { |group| group.show((pass >> 1) % 3) }
        elsif pass % show_every == 0
          shown.each { |group| group.show((pass / show_every) % 3) }
        end
      end
    end
  end

  # Every eighth pass a group of +size+ tiles shows its next picture and +cells+ cells below it
  # change, beside a song on the sound driver.
  private def long_group_beside_cells_game(size:, cells:)
    program_of do
      screen :tiled
      colors :lamp, [:transparent, rgb(31, 31, 0), rgb(0, 31, 31), rgb(31, 0, 31)]
      3.times { |p| image :"lit#{p}", width: 8, height: 8, colors: :lamp, places: Array.new(64, p + 1) }
      2.times { |p| image :"still#{p}", width: 8, height: 8, colors: :lamp, places: Array.new(64) { |i| ((i + p) % 3) + 1 } }
      board = tile_pictures :board, tiles: Array.new(size) { |t| [:"t#{t}", %i[lit0 lit1 lit2]] }.to_h, colors: :lamp
      keys = Array.new(size) { |t| (0x100 + t).chr(Encoding::UTF_8) }
      tiles :field, keys.each_with_index.to_h { |key, t| [key, board[:"t#{t}"]] }.merge("." => :still0, "#" => :still1)
      rows = keys.each_slice(20).map(&:join)
      ground = background :ground, tiles: :field, map: rows + Array.new(18 - rows.size, "." * 20)
      enable_sound
      sound_driver
      song(:tune) { tempo 150; 8.times { note :C4, :eighth; note :G4, :eighth } }
      pass = 0
      game_loop do
        pass += 1
        play_song :tune if pass == 3
        if pass % 8 == 0
          board.show((pass / 8) % 3)
          cells.times { |i| ground.set_tile i % 20, 7 + (i / 20), size + ((pass / 8) & 1) }
        end
      end
    end
  end

  # A group of +size+ tiles, a still tile between each and the next in picture memory, so it is
  # +size+ stretches, each a copy of its own. With +sound+, a recording and a song move the moment
  # the blank comes to the copy; without, every pass changes every palette, which does.
  private def split_run_game(size:, sound:)
    test = self
    program_of do
      test.declare_colors(self)
      3.times { |p| image :"art#{p}", width: 8, height: 8, colors: :back0, places: Array.new(64, p + 1) }
      board = tile_pictures :board, tiles: Array.new(size) { |t| [:"t#{t}", %i[art0 art1 art2]] }.to_h, colors: :back0
      set = (0...size).flat_map do |t|
        image :"still#{t}", width: 8, height: 8, colors: :back6,
                            places: Array.new(64) { |at| (at < 8 ? (t >> at) & 1 : 0) + 1 }
        [[TILE_KEYS[t * 2], board[:"t#{t}"]], [TILE_KEYS[(t * 2) + 1], :"still#{t}"]]
      end.to_h
      tiles :field, set
      background :ground, tiles: :field, map: set.keys.each_slice(20).map { |row| row.join.ljust(20, set.keys.last) }
      if sound
        enable_sound
        sound_driver
        hum = sample :hum, pcm: ([80] * 16) + ([-80] * 16)
        song :tune do
          tempo 150
          8.times { note :C4, :eighth; note :G4, :eighth }
        end
      end
      pass = 0
      game_loop do
        pass += 1
        if sound && pass == 3
          hum.play(loop: true)
          play_song :tune
        end
        tint :red, 20 + ((pass & 1) * 10) unless sound
        board.show((pass >> 1) % 3)
      end
    end
  end

  # Two groups with over 16 KB of pictures between them, more than one bank of the cartridge holds.
  # Only the second, in the second bank, changes picture, and it is longer than any blank, so it
  # goes in by parts over several.
  private def two_bank_game
    test = self
    program_of do
      test.declare_colors(self)
      groups = [[30, 20], [130, 7]].each_with_index.map do |(size, count), g|
        pictures = Array.new(count) do |p|
          image :"g#{g}p#{p}", width: 8, height: 8, colors: :"back#{g}", places: Array.new(64, (p % 3) + 1)
          :"g#{g}p#{p}"
        end
        tile_pictures :"board#{g}", tiles: Array.new(size) { |t| [:"t#{t}", pictures] }.to_h, colors: :"back#{g}"
      end
      drawn = groups.zip([30, 130]).flat_map { |group, size| Array.new(size) { |t| group[:"t#{t}"] } }
      keys = Array.new(160) { |i| (0x100 + i).chr(Encoding::UTF_8) }
      tiles :field, keys.zip(drawn).to_h
      background :ground, tiles: :field, map: keys.each_slice(20).map { |row| row.join.ljust(20, keys.first) }
      pass = 0
      game_loop do
        pass += 1
        tint :red, 20 + ((pass & 1) * 10)
        groups.last.show((pass >> 1) % 7)
      end
    end
  end

  # A set of `load` sprite tiles loaded and a group of `group` tiles shown, both every fourth pass,
  # beside a song on the sound driver.
  private def mixed_load_game(load:, group:)
    test = self
    program_of do
      test.declare_colors(self)
      shown = test.declare_groups(self, [group])
      3.times { |p| image :"art#{p}", width: 8, height: 8 * load, colors: :front0, places: Array.new(64 * load, p + 1) }
      set = sprite_tiles :ball_tiles, count: load, colors: :front0
      image :face, tiles_from: :ball_tiles, pieces: [[0, 0, 0]]
      face = sprite :face, at: [40, 20]
      enable_sound
      sound_driver
      song(:tune) { tempo 150; 8.times { note :C4, :eighth; note :G4, :eighth } }
      pass = 0
      game_loop do
        pass += 1
        play_song :tune if pass == 3
        face.x = pass & 63
        if pass % 4 == 0
          3.times { |p| set.copy_from(:"art#{p}", at: 0, count: load, to: 0) if (pass / 4) % 3 == p }
          shown.each { |one| one.show((pass / 4) % 3) }
        end
      end
    end
  end

  # Four sets of sprite tiles, of 64, 32, 64 and 32, all loaded every third pass.
  private def overlapping_loads_game
    sizes = [64, 32, 64, 32]
    program_of do
      screen :tiled
      colors :ball, %i[transparent red green white]
      sets = sizes.each_with_index.map do |size, l|
        3.times { |p| image :"a#{l}_#{p}", width: 8, height: 8 * size, colors: :ball, places: Array.new(64 * size, p + 1) }
        sprite_tiles :"set#{l}", count: size, colors: :ball
      end
      faces = sizes.each_index.map do |l|
        image :"face#{l}", tiles_from: :"set#{l}", pieces: [[0, 0, 0]]
        sprite :"face#{l}", at: [20 * l, 20]
      end
      enable_sound
      sound_driver
      song(:tune) { tempo 150; 8.times { note :C4, :eighth; note :G4, :eighth } }
      pass = 0
      game_loop do
        pass += 1
        play_song :tune if pass == 3
        faces.each { |face| face.x = pass & 63 }
        if pass % 3 == 0
          3.times do |p|
            sets.each_with_index { |set, l| set.copy_from(:"a#{l}_#{p}", at: 0, count: sizes[l], to: 0) if (pass / 3) % 3 == p }
          end
        end
      end
    end
  end

  # A board of 118 tiles painted from an Array, its rows swaying, wiped every 20 passes, beside a
  # song on the sound driver and a looping recording, with Arrays that fill the half always in
  # view.
  private def swaying_canvas_game
    program_of do
      screen :tiled
      colors :ink, %i[transparent red blue green]
      canvas = Array.new(118 * 16, 0xFF, width: :byte)
      box = tiles :box, from: canvas, count: 118, colors: :ink, console_format: true
      ground = background :ground, tiles: :box,
                                   map: (0...18).map { |row| (1..20).map { |col| [((row % 6) * 20) + col, 118].min } }
      enable_sound
      sound_driver
      song(:tune) { tempo 150; 8.times { note :C4, :eighth; note :G4, :eighth } }
      hum = sample :hum, pcm: Array.new(4096) { |i| (i / 16).even? ? 60 : -60 }
      pads = FILLING_SIZES.map { |size| Array.new(size, 0, width: :byte) }
      pass = 0
      ground.scroll_each_row { |row| ((row + pass) >> 1) & 3 }
      game_loop do
        pass += 1
        pads.each { |pad| pad[0] = pass & 1 }
        if pass == 2
          play_song :tune
          hum.play(loop: true)
        end
        if pass % 20 == 10
          canvas.fill((pass & 32) == 0 ? 0x33 : 0x55)
          box.changed
        end
      end
    end
  end

  # 60 tiles painted from an Array and filled again every pass, beside a looping recording and a
  # song the driver is woken for many times a frame, with Arrays that fill the half always in view,
  # so the painted tiles are kept in the game's bank.
  private def wake_across_blank_game
    program_of do
      screen :tiled
      colors :ink, %i[transparent red blue green]
      canvas = Array.new(60 * 16, 0xFF, width: :byte)
      box = tiles :box, from: canvas, count: 60, colors: :ink, console_format: true
      background :ground, tiles: :box, map: (0...3).map { |row| (1..20).map { |col| (row * 20) + col } }
      enable_sound
      sound_driver interrupts_per_second: 960
      song :tune do
        tempo 300
        voice(:a) { 64.times { note :C4, :sixteenth; note :G4, :sixteenth } }
        voice(:b) { 64.times { note :E4, :sixteenth; note :C5, :sixteenth } }
      end
      hum = sample :hum, pcm: Array.new(4096) { |i| (i / 16).even? ? 60 : -60 }
      pads = FILLING_SIZES.map { |size| Array.new(size, 0, width: :byte) }
      pass = 0
      game_loop do
        pass += 1
        pads.each { |pad| pad[0] = pass & 1 }
        if pass == 2
          play_song :tune
          hum.play(loop: true)
        end
        canvas.fill((pass & 1) == 0 ? 0x33 : 0x55)
        box.changed
      end
    end
  end

  # 110 tiles of the background and a 16x16 picture of a sprite, both painted from Arrays of the
  # game's own, on the pass that changes every palette.
  private def painted_game
    test = self
    program_of do
      test.declare_colors(self)
      canvas = Array.new(110 * 16, 0xFF, width: :byte)
      badge = Array.new(128, 0x11, width: :byte)
      box = tiles :box, from: canvas, count: 110, colors: :back0, console_format: true
      (1..7).each { |i| image :"still#{i}", width: 8, height: 8, colors: :"back#{i}", places: Array.new(64, 1) }
      tiles :stills, (1..7).to_h { |i| [i.to_s, :"still#{i}"] }
      face = image :face, from: badge, width: 16, height: 16, colors: :back0
      sprite :face, at: [60, 80]
      rows = (0...5).map { |row| (1..20).map { |col| (row * 20) + col } }
      rows << ((101..110).to_a + ([1] * 10))
      background :ground, tiles: :box, map: rows
      pass = 0
      game_loop do
        pass += 1
        tint :red, 20 + ((pass & 1) * 10)
        if pass == SHOWN_ON_PASS
          canvas.fill 0x00
          box.changed
          badge.fill 0x33
          face.changed
        end
      end
    end
  end

  # 128 tiles written in the console's own form, 16 bytes each: the copy takes nine of the ten
  # lines of the blank, which no blank has left when it comes to it.
  private def big_run_game(sound: false)
    program_of do
      screen :tiled
      colors :ink, %i[transparent red blue green]
      canvas = Array.new(128 * 16, 0xFF, width: :byte)
      box = tiles :box, from: canvas, count: 128, colors: :ink, console_format: true
      background :ground, tiles: :box, map: (0...8).map { |row| (1..20).map { |col| [(row * 20) + col, 128].min } }
      if sound
        enable_sound
        hum = sample :hum, pcm: ([80] * 16) + ([-80] * 16)
      end
      pass = 0
      game_loop do
        pass += 1
        hum.play(loop: true) if sound && pass == 3
        if sound ? (pass & 3) == 0 : pass == SHOWN_ON_PASS
          canvas.fill((pass & 4) == 0 ? 0x0F : 0xF0)
          box.changed
        end
      end
    end
  end

  # A load of 128 sprite tiles, more than any blank holds, on every pass, beside a recording.
  private def big_load_game
    program_of do
      screen :tiled
      colors :ball, %i[transparent red green white]
      image :art, width: 8, height: 8 * 128, colors: :ball, places: Array.new(64 * 128, 1)
      set = sprite_tiles :ball_tiles, count: 128, colors: :ball
      image :face, tiles_from: :ball_tiles, pieces: [[0, 0, 0], [8, 0, 127]]
      sprite :face, at: [40, 40]
      enable_sound
      hum = sample :hum, pcm: ([80] * 16) + ([-80] * 16)
      pass = 0
      game_loop do
        pass += 1
        hum.play(loop: true) if pass == 3
        set.copy_from :art, at: 0, count: 128, to: 0
      end
    end
  end
end
