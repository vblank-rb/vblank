# frozen_string_literal: true

require "test_helper"
require "broken_advance_lowering"

# A game's Advance cartridge, the bytes a player gets, played in the emulator and held to the
# interpreter after every pass (GBA::CheckedRun): variables, lists, pools and save memory. The
# picture, sprites and sound are not compared yet. A build made wrong on purpose in the lowering
# is caught, and the step that differs is named.
class TestGBACheckedRun < Minitest::Test
  SavedStats = Struct.new(:hearts)

  GBA = VBlank::IR::Backends::GBA
  Broken = BrokenAdvanceLowering
  Disagreement = VBlank::IR::Backends::RunComparison::Disagreement

  class FaultedRun < GBA::CheckedRun
    def initialize(fault)
      super()
      @fault = fault
    end

    private

    def new_backend = Broken.with(@fault).new
  end

  def test_a_right_build_agrees_with_the_interpreter
    run = GBA::CheckedRun.new.run(counting_game, frames: 30)

    assert_equal 30, run[:ticks]
    assert_equal [300, 300 + 29], [run.list(:trail).first, run.list(:trail).last]
  end

  def test_a_wrong_addition_is_caught_at_the_first_frame_it_shows
    assert_caught(Broken::AddTakesAway, counting_game, /frame 2: .*ticks: cartridge has -1, Reference 1/)
  end

  def test_a_wrong_comparison_is_caught
    assert_caught(Broken::ComparesBackwards, counting_game, /frame \d+: .*late/)
  end

  def test_a_list_write_past_a_byte_is_caught
    assert_caught(Broken::ListKeepsLowByte, counting_game, /frame \d+: .*list :trail/)
  end

  def test_a_save_byte_is_caught
    assert_caught(Broken::SaveDropsTopByte, saving_game,
                  /save memory at 0x7: cartridge has 0x00, Reference 0xFF/, frames: 12)
  end

  # The run ends with the pass the interpreter ends with, so the save memory is as that pass left
  # it, and the next run starts from it.
  def test_a_game_that_writes_its_save_on_every_pass_agrees_twice_over
    painted = program_of do
      steps = save_var :steps, 0
      game_loop { steps += 1 }
    end
    # A screen that turns a page shows the last pass's picture only a frame later, in which the
    # game is already on the next pass.
    turned = program_of do
      screen :bitmap, tear_free: true
      steps = save_var :steps, 0
      game_loop do
        clear_screen :black
        fill_rect steps, 40, 8, 8, :green
        steps += 1
      end
    end

    { painted: painted, turned: turned }.each do |name, program|
      save = VBlank::IR::SaveImage.new
      first = GBA::CheckedRun.new(save: save).run(program, frames: 5)[:steps]
      second = GBA::CheckedRun.new(save: save).run(program, frames: 5)[:steps]

      assert_equal [5, 10], [first, second], name.to_s
    end
  end

  def test_a_loop_that_goes_round_too_few_times_is_caught
    program = program_of do
      sum = 0
      game_loop do
        repeat(7) { |i| sum += i }
      end
    end

    assert_caught(Broken::LoopRoundTooFew, program, /frame \d+: .*sum/)
  end

  def test_the_buttons_of_each_pass_reach_the_game_as_the_interpreter_gives_them
    program = program_of do
      down = 0
      edges = 0
      game_loop do
        down += 1 if held(:right)
        edges += 1 if pressed(:a)
      end
    end
    keys = ->(frame) { [(:right if frame % 5 < 2), (:a if frame % 7 < 3)].compact }

    run = GBA::CheckedRun.new.input_each_frame(&keys).run(program, frames: 40)

    assert_operator run[:down], :>, 10
    assert_operator run[:edges], :>, 3
  end

  # The buttons told pass by pass, as `rake test:consoles` tells them, with passes that take one
  # frame and passes that take several.
  def test_the_buttons_told_by_pass_are_the_ones_each_pass_takes
    presses = Array.new(30) { |at| [(:right if at % 5 < 2), (:a if at % 3 == 0)].compact }
    [0, 100_000].each do |work|
      program = program_of do
        down = 0
        edges = 0
        sum = 0
        turns = 0
        game_loop do
          turns += 1
          repeat(work) { sum += 1 } if turns > 2
          down = down * 3 + 1 if held(:right)
          edges = edges * 3 + 1 if pressed(:a)
        end
      end

      run = GBA::CheckedRun.new.input_each_pass(presses).run(program, frames: 30)

      assert_operator run[:edges], :>, 1
    end
  end

  def test_passes_longer_than_a_frame_keep_the_interpreters_count_of_frames
    program = program_of do
      sum = 0
      beats = 0
      game_loop do
        repeat(100_000) { sum += 1 }
        every(5) { beats += 1 }
      end
    end

    run = GBA::CheckedRun.new.run(program, frames: 12)

    assert_operator run.frames_took(5), :>, 1
  end

  # A pass whose work grows a little at a time crosses the end of a frame. Where it ends as the
  # screen's own interrupt arrives, the wait that follows lasts two frames, and both the game and
  # the interpreter count them both.
  def test_a_pass_that_ends_as_a_frame_does_is_counted_as_the_game_counts_it
    program = program_of do
      work = 23_000
      sum = 0
      game_loop do
        repeat(work) { sum += 1 }
        work += 1
      end
    end

    run = GBA::CheckedRun.new.run(program, frames: 600)

    assert_equal [1, 2], (2..599).map { run.frames_took(it) }.uniq.sort, "the passes must cross the end of a frame"
  end

  # The count a game reads is the same all through a pass, however long the pass takes, and
  # nought until the first wait has ended.
  def test_the_frames_since_power_on_stand_still_through_a_pass
    program = program_of do
      at_start = frames_since_power_on
      early = 0
      late = 0
      sum = 0
      game_loop do
        early = frames_since_power_on
        repeat(60_000) { sum += 1 }
        late = frames_since_power_on
      end
    end

    run = GBA::CheckedRun.new.run(program, frames: 6)

    assert_operator run[:late], :>, 0
    assert_equal run[:early], run[:late]
  end

  def test_a_wait_inside_a_routine_ends_a_pass
    program = program_of do
      n = 0
      func(:pause) { wait_vblank }
      game_loop do
        n += 1
        call :pause
      end
    end

    assert_equal 15, GBA::CheckedRun.new.run(program, frames: 30)[:n]
  end

  def test_a_wait_in_a_loop_within_a_pass_ends_a_pass_each_time
    program = program_of do
      n = 0
      game_loop do
        repeat(3) do
          n += 1
          wait_vblank
        end
      end
    end

    assert_operator GBA::CheckedRun.new.run(program, frames: 30)[:n], :>, 20
  end

  # Two screens whose own routines are too big to stay in the quick memory together take turns
  # there, and each waits for the screen inside its routine. Which copy of the wait the processor
  # reaches depends on which screen's turn it is.
  def test_a_wait_in_a_routine_that_shares_its_place_in_quick_memory_cannot_be_checked
    program = program_of do
      a = 0
      b = 0
      where = 0
      t = 0
      func(:title_work) do
        24.times { 50.times { a += 1 } }
        wait_vblank
      end
      func(:play_work) do
        24.times { 50.times { b += 1 } }
        wait_vblank
      end
      scene(:title) { call :title_work }
      scene(:play) { call :play_work }
      game_loop do
        t += 1
        where = 1 if t == 6
        call({ 0 => :title, 1 => :play }, number: :where)
      end
    end

    error = assert_raises(VBlank::IR::Backends::RunComparison::CannotAnswer) { GBA::CheckedRun.new.run(program, frames: 12) }

    assert_match(/shares its place in the quick memory/, error.message)
  end

  def test_a_game_that_halts_ends_where_the_interpreter_ends
    program = program_of do
      x = 0
      game_loop do
        x += 1
        halt if x >= 9
      end
    end

    assert_equal 9, GBA::CheckedRun.new.run(program, frames: 60)[:x]
  end

  # The screen's interrupt can come on the wait's own instruction, which then runs a second time
  # once the interrupt is over. The game reached one wait, and a pass ends there once. The sizes
  # put the interrupt just before the wait, on it and just after.
  def test_a_wait_the_interrupt_comes_on_is_counted_once
    (1065..1067).each do |size|
      program = program_of do
        q = 0
        n = 0
        repeat(size) { q += 1 }
        game_loop do
          n += 1
          repeat(10) { q += 1 }
        end
      end

      assert_equal 5, GBA::CheckedRun.new.run(program, frames: 5)[:n], "a loop of #{size} turns in setup"
    end
  end

  # The frames a game counts run from its mark, which the cartridge sets as the game loop starts
  # and leaves at nought in a game with no loop. The screen's interrupt may have counted past the
  # mark by the first wait, after a long setup.
  def test_the_first_pass_counts_its_frames_from_the_game_s_mark
    no_loop = compiled_program do
      q = 0
      n = 0
      repeat(20_000) { q += 1 }
      repeat(3) do
        wait_vblank
        n += 1
      end
    end
    saving = compiled_program do
      stats = SavedStats.new(3)
      first = { left: var(:a, 1) }
      second = [var(:b, 2), var(:c, 3)]
      files = save_data(:file)
      files.keep(*first.values, *second, stats.hearts)
      game_loop do
        stats.hearts = 9 if pressed(:b)
        files[0].save if pressed(:a)
        if pressed(:start)
          stats.hearts = 0
          files[0].load
        end
      end
    end

    assert_equal 3, GBA::CheckedRun.new.run(no_loop, frames: 10)[:n]
    assert_equal 3, GBA::CheckedRun.new.run(saving, frames: 8)[:stats_hearts]
  end

  # The picture is not compared, but a test can ask for it, as it asks the interpreter. A painted
  # screen is painted while it is drawn, so the frame a pass ends in can hold part of the pass
  # before; a game halts part way down a frame; a screen that turns its page shows a pass late; and
  # rows bent as the screen is drawn show only in a frame the console drew.
  def test_the_screen_a_test_reads_after_a_run_is_the_interpreter_s
    screens_to_read.each do |name, program|
      shown, model = [GBA::CheckedRun.new, Reference.new].map { |run| every_pixel(run.run(program, frames: 20).screen) }

      assert shown == model, "#{name}: #{shown.zip(model).count { _1 != _2 }} pixels differ"
    end
  end

  # Where the view sits over a painted picture is kept where nothing can read it back, so a test
  # that asks is told so. It is nought where no camera moves it, as the interpreter's is.
  def test_where_a_moved_view_sits_is_refused_and_an_unmoved_one_is_nought
    moved = program_of do
      screen :bitmap
      x = 0
      game_loop do
        x += 1
        camera x, 0
      end
    end
    still = program_of do
      screen :bitmap
      game_loop {}
    end

    screen = GBA::CheckedRun.new.run(moved, frames: 4).screen
    refused = assert_raises(GBA::CheckedRun::CannotAnswer) { screen.camera_x }

    assert_match(/camera_x/, refused.message)
    assert_raises(GBA::CheckedRun::CannotAnswer) { screen.camera_y }
    [still, scrolling_game].each do |program|
      view = GBA::CheckedRun.new.run(program, frames: 4).screen

      assert_equal [0, 0], [view.camera_x, view.camera_y]
    end
  end

  def test_the_screen_a_test_reads_as_each_frame_starts_is_the_interpreter_s
    screens_to_read.except(:halting).each do |name, program|
      shown, model = [GBA::CheckedRun.new, Reference.new].map do |run|
        seen = []
        run.each_vblank { |frame| seen << every_pixel(run.screen) if frame.is_a?(Integer) && frame.between?(2, 12) }
        run.run(program, frames: 14)
        seen
      end

      assert shown == model, "#{name}: the pictures differ at #{shown.zip(model).index { _1 != _2 }}"
    end
  end

  # Two waits with nothing between them are two ends of a pass, as with the interpreter.
  def test_two_waits_one_after_the_other_are_counted_as_two
    program = program_of do
      n = 0
      func(:pause) { wait_vblank }
      game_loop do
        n += 1
        call :pause
        call :pause
      end
    end

    assert_equal 10, GBA::CheckedRun.new.run(program, frames: 30)[:n]
  end

  def test_a_game_that_never_waits_runs_to_its_end
    program = program_of do
      x = var :x, 5
      x = x * x
    end

    assert_equal 25, GBA::CheckedRun.new.run(program)[:x]
  end

  def test_a_game_that_stops_says_why
    program = program_of do
      n = 0
      trail = list :trail, capacity: 4
      game_loop do
        n += 1
        trail.push(n)
      end
    end

    error = assert_raises(VBlank::IR::ProgramError) { GBA::CheckedRun.new.run(program, frames: 30) }

    assert_match(/trail/, error.message)
  end

  def test_a_list_read_past_its_end_cannot_be_checked
    program = program_of do
      n = 0
      seen = 0
      trail = list :trail, capacity: 4
      game_loop do
        n += 1
        seen = trail[n]
      end
    end

    assert_cannot_answer(program, /does not check the places of a list/)
  end

  # The picture, the sprites and the sound are not compared yet, so a game with them is checked on
  # its numbers alone.
  def test_a_game_with_sprites_and_sound_is_checked_on_its_numbers
    program = program_of do
      screen :tiled
      image :box, width: 8, height: 8, data: [:red] * 64
      hero = sprite :box, at: [0, 40]
      x = 0
      game_loop do
        x += 1
        hero.x = x
        beep :high if x % 8 == 0
      end
    end

    assert_equal 30, GBA::CheckedRun.new.run(program, frames: 30)[:x]
  end

  # What the framework keeps in memory for itself on the Advance, where the interpreter keeps
  # nothing or something else: a light's row counter and what it works out on a row (not redone
  # while the light is out), a list of colours' address, which map a big background has copied,
  # and what size a turned background's layer was last told.
  def test_what_the_cartridge_keeps_for_itself_is_left_out
    lit = program_of do
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile
      background :room, tiles: :set, map: ["#" * 32] * 32
      light = spotlight at: [120, 80], radius: 30
      n = 0
      game_loop do
        n += 1
        light.move_to 120, 60 + n
        light.dark = 0 if n > 4
      end
    end
    recolored = program_of do
      screen :tiled
      colors :day, %i[transparent white red]
      colors :night, %i[transparent blue black]
      image :spot, width: 8, height: 8, colors: :day, places: [1] * 64
      tiles :set, "#" => :spot
      room = background :room, tiles: :set, map: ["#" * 32] * 32
      n = 0
      game_loop do
        n += 1
        room.draw_with :night if n > 3
      end
    end
    big = program_of do
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile
      background :wide, tiles: :set, map: ["#" * 80] * 32
      n = 0
      game_loop { n += 1 }
    end
    turned = program_of do
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile
      room = background :room, tiles: :set, map: ["#" * 32] * 32
      n = 0
      game_loop do
        n += 1
        room.scale(2.0) if n < 4
      end
    end

    { lit: lit, recolored: recolored, big: big, turned: turned }.each do |name, program|
      assert_equal 12, GBA::CheckedRun.new.run(program, frames: 12)[:n], name.to_s
    end
  end

  # A letter of a number that changes is drawn on a painted screen by a routine of the Advance's
  # own, which does not keep the row of the letter it is drawing. A wrong number beside it is
  # still caught.
  def test_the_row_of_a_letter_the_cartridge_does_not_keep_is_left_out
    program = compiled_program do
      score = 0
      at = 10
      game_loop do
        score += 1
        at += 1
        draw_text "SCORE #{score}", at, 10, :white
      end
    end

    assert_equal 12, GBA::CheckedRun.new.run(program, frames: 12)[:score]
    assert_caught(Broken::AddTakesAway, program, /score: cartridge has -1, Reference 1/, frames: 12)
  end

  # The Advance sorts in code of its own, so the numbers the sort written as statements would
  # keep are not there to read back.
  def test_the_numbers_a_sort_works_in_are_left_out
    program = compiled_program do
      up = [7, 3, 9, 3, 1]
      first = 0
      passes = 0
      game_loop do
        passes += 1
        up.sort!
        first = up[0]
      end
    end

    assert_equal [1, 3, 3, 7, 9], GBA::CheckedRun.new.run(program, frames: 6).list(:up)
    assert_caught(Broken::AddTakesAway, program, /passes: cartridge has -1, Reference 1/, frames: 6)
  end

  # The cartridge is given its buttons frame by frame from its first wait on. A setup that ends
  # just as a frame does reaches that wait a frame late, and the game counts that frame in its
  # first pass, which the interpreter is told. Both sides must still hear a press in one pass.
  def test_a_press_reaches_both_sides_in_one_pass_after_a_setup_that_ends_as_a_frame_does
    program = compiled_program do
      stats = SavedStats.new(3)
      first = { left: var(:a, 1) }
      second = [var(:b, 2), var(:c, 3)]
      files = save_data(:file)
      files.keep(*first.values, *second, stats.hearts)
      game_loop do
        stats.hearts = 9 if pressed(:b)
        files[0].save if pressed(:a)
        if pressed(:start)
          stats.hearts = 0
          files[0].load
        end
      end
    end

    presses = { 2 => [:b] }
    hearts = GBA::CheckedRun.new.input_each_frame { |frame| presses.fetch(frame, []) }.run(program, frames: 6)[:stats_hearts]

    assert_equal 9, hearts
  end

  # Which set of tiles is in tile memory is kept by the Advance, which has room for one; the
  # interpreter draws from any set and keeps no number for it. So it is compared with the set
  # of the map showing.
  def test_the_set_of_tiles_in_place_is_compared_with_the_one_the_map_showing_draws_from
    program = compiled_program do
      screen :tiled
      image(:shrine_floor, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:clearing_grass, "#" => :green) { (["#" * 8] * 8).join("\n") }
      tiles :shrine, "#" => :shrine_floor
      tiles :clearing, "#" => :clearing_grass
      grid = (0...20).map { "#" * 30 }
      ground = background :ground, tiles: { shrine: :shrine, clearing: :clearing },
                                   map: { shrine: { hall: grid }, clearing: { glade: grid } }
      tick = 0
      game_loop do
        tick += 1
        ground.show_map :glade if tick == 3
        ground.show_map :hall if tick == 6
      end
    end

    assert_equal 10, GBA::CheckedRun.new.run(program, frames: 10)[:tick]
    assert_caught(Broken::SetNumberAWrongOne, program, /__bg_ground_set: cartridge has 0, Reference 1/, frames: 10)
  end

  def test_a_game_with_a_timer_cannot_be_checked
    program = program_of do
      n = 0
      beat = timer :beat, per_second: 100
      game_loop { n = beat.ticks }
    end

    assert_cannot_answer(program, /timer counts the processor's own time/)
  end

  def test_a_game_that_reads_the_clock_cannot_be_checked
    program = program_of do
      n = 0
      game_loop { n = clock.second }
    end

    assert_cannot_answer(program, /clock/)
  end

  def test_a_screen_that_shows_a_late_page_at_once_cannot_check_a_late_pass
    program = program_of do
      screen :bitmap, tear_free: true, late: :show_now
      sum = 0
      game_loop do
        clear_screen :black
        repeat(100_000) { sum += 1 }
      end
    end

    assert_cannot_answer(program, /shows its page at once and does not wait/)
  end

  # A flash chip takes its own time to wipe a block, and a game sees how long by the passes a save
  # takes (`saving?`), which the interpreter cannot know.
  def test_a_game_that_writes_a_flash_chip_while_it_plays_cannot_be_checked
    [64, 128].each do |kilobytes|
      assert_cannot_answer(kept_file_game(save_memory: kilobytes), /flash chip/)
      assert_cannot_answer(counting_save_game(save_memory: kilobytes), /flash chip/)
    end
    # A record too big for battery memory gets a flash chip, named or not.
    big = compiled_program do
      kept = list :kept, capacity: 9000
      repeat(9000) { |i| kept.push(i) }
      files = save_data(:file)
      files.keep(kept)
      game_loop { files[0].save if pressed(:a) }
    end
    error = assert_raises(VBlank::IR::Backends::RunComparison::CannotAnswer) do
      GBA::CheckedRun.new.input_each_frame { |frame| frame.between?(3, 4) ? [:a] : [] }.run(big, frames: 30)
    end

    assert_match(/flash chip/, error.message)
  end

  def test_a_flash_game_that_writes_nothing_while_it_plays_is_checked
    [64, 128].each do |kilobytes|
      still = compiled_program(save_memory: kilobytes) do
        best = save_var :best, 7
        n = 0
        game_loop { n += best }
      end

      assert_equal 70, GBA::CheckedRun.new.run(still, frames: 10)[:n]
    end
  end

  def test_a_game_that_writes_a_save_memory_that_takes_any_byte_is_checked
    [0.5, 8, 32].each do |kilobytes|
      GBA::CheckedRun.new.run(kept_file_game(save_memory: kilobytes), frames: 40)
      GBA::CheckedRun.new.run(counting_save_game(save_memory: kilobytes), frames: 40)
    end
  end

  private

  def kept_file_game(save_memory:)
    compiled_program(save_memory: save_memory) do
      files = save_data(:file)
      hp = 5
      files.keep(hp)
      t = 0
      waited = 0
      game_loop do
        t += 1
        hp += 1
        files[0].save if t == 4
        waited += 1 if files.saving?
      end
    end
  end

  def counting_save_game(save_memory:)
    compiled_program(save_memory: save_memory) do
      steps = save_var :steps, 0
      game_loop { steps += 1 }
    end
  end

  def every_pixel(screen) = Array.new(160) { |y| Array.new(240) { |x| screen.pixel(x, y) } }.flatten

  # A game for each way the console shows a picture.
  def screens_to_read
    painted = program_of do
      x = 0
      sum = 0
      game_loop do
        x += 3
        repeat(20_000) { sum += 1 }
        fill_rect 0, 0, 240, 8, :black
        fill_rect x, 0, 8, 8, :green
      end
    end
    turned = program_of do
      screen :bitmap, tear_free: true
      x = 0
      sum = 0
      game_loop do
        x += 3
        clear_screen :black
        fill_rect x, 40, 8, 8, :green
        repeat(100_000) { sum += 1 }
      end
    end
    halting = program_of do
      screen :bitmap
      fill_rect 8, 8, 8, 8, :white
      fill_rect 200, 150, 8, 8, :white
    end
    bent = program_of do
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      image(:red_tile, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile, "." => :red_tile
      sea = background :sea, tiles: :set, map: ["#." * 16] * 32
      n = 0
      sea.scroll_each_row { |row| (row + n) % 8 }
      game_loop { n += 1 }
    end
    { painted: painted, turned: turned, halting: halting, bent: bent, scrolling: scrolling_game }
  end

  def assert_cannot_answer(program, expected)
    error = assert_raises(VBlank::IR::Backends::RunComparison::CannotAnswer) do
      GBA::CheckedRun.new.run(program, frames: 30)
    end

    assert_match(expected, error.message)
  end

  # The right build of +program+ agrees with the interpreter over the same +frames+, and the build
  # with +fault+ is caught with +expected+ in the words.
  def assert_caught(fault, program, expected, frames: 30)
    GBA::CheckedRun.new.run(program, frames: frames)
    error = assert_raises(Disagreement) { FaultedRun.new(fault).run(program, frames: frames) }

    assert_match(/Game Boy Advance/, error.message)
    assert_match(expected, error.message)
  end

  # Counts passes, keeps the last numbers in a list past a byte, and notes when it passes 8.
  def counting_game
    program_of do
      ticks = 0
      late = 0
      trail = list :trail, capacity: 40
      game_loop do
        ticks += 1
        trail.push(299 + ticks)
        late = 1 if ticks > 8
      end
    end
  end

  # A sprite and a background that the framework moves and scrolls each pass.
  def scrolling_game
    program_of do
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      image(:red_tile, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile, "." => :red_tile
      room = background :room, tiles: :set, map: ["#." * 16] * 32
      image :box, width: 8, height: 8, data: [:green] * 64
      hero = sprite :box, at: [10, 40]
      n = 0
      game_loop do
        n += 1
        hero.x = 10 + n * 3
        room.scroll_to(n, 0)
      end
    end
  end

  def saving_game
    program_of do
      best = save_var :best, 0
      score = 0
      game_loop do
        score -= 1000
        best = score
      end
    end
  end

  def compiled_program(save_memory: nil, &game)
    VBlank.game("CHECKED", consoles: [:gba], save_memory: save_memory, &game).program(console: :gba)
  end

  def program_of(&game)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gba))
    builder.instance_eval(&game)
    builder.finalize_program
    builder.program.copy.tap { |program| program.console = :gba }
  end
end
