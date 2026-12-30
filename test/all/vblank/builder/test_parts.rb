# frozen_string_literal: true

require "test_helper"
require "first_pass_presses"
require "pack_place_games"
require "tmpdir"

# A new game: `part :play` says that what the game declares from that line on is its play, and
# `start_over :play` puts all of it back as it was declared, on the pass the new game starts.
# What the game keeps between games stays as it is: a high score kept with save_var, the
# random numbers, and whatever was declared outside the part.
#
# The Advance's cartridge playing the same game in the emulator is in
# test/lowering/gba/vblank/builder/test_parts_cartridge.rb.

DrawnSpot = Struct.new(:x)

# An object that makes a viewer as it is made, and moves it.
class ViewerRig
  def initialize(game) = @eye = game.viewer(:eye, at: [0.0, 0.0, 0.0])

  def forward = @eye.move(:ahead, by: 1.0)
end

# The game both files play, and how they play it.
module PartGames
  include FirstPassPresses

  # A small game that ends and starts again. A plays: the score, the lives, a speed with a
  # fraction, the state, a list, a list that starts full and a pool all change, and a number
  # is rolled. B is game over: the best score is kept, and a new game starts. The best score is
  # declared above the part, and the part ends at `part :between_games`, so what is declared
  # before and after it is kept between games.
  private def game_that_starts_again
    built do
      screen :tiled, backdrop: :black
      best = 0
      part :play
      score = 0
      lives = 3
      speed = 1.5
      state = :playing
      trail = list :trail, capacity: 4, width: :byte
      marks = list :marks, capacity: 3, full_of: 7
      sparks = pool :spark, x: 0, capacity: 3
      part :between_games
      games = 1
      first_roll = 0
      next_roll = 0
      # The list, the full list and the pool in one number, for a reader that sees variables only.
      shape = 0
      game_loop do
        shape = trail.length + (marks[0] * 10) + (sparks.count * 100)
        if pressed(:a)
          score += 50
          lives -= 1
          speed += 1.0
          state = :over
          trail.push 9
          marks[0] = 2
          sparks.spawn(x: 5)
          rolled = rand(1..1000)
          if first_roll == 0
            first_roll = rolled
          else
            next_roll = rolled
          end
        end
        if pressed(:b)
          best = score if score > best
          games += 1
          start_over :play
        end
      end
    end
  end

  # A part that draws while setting up: a number a name holds, one worked out from a draw and an
  # Array's item. Each grows by ten a pass, the part starts over on the third pass, and the
  # game keeps their sum as setup left it (+first+) and as the fourth pass finds it (+back+).
  private def game_that_draws_while_setting_up
    built do
      screen :tiled, backdrop: :black
      passes = 0
      first = 0
      back = 0
      part :play
      kept = rand(3..3)
      more = rand(4..4) + 1
      row = [rand(5..5), 0]
      game_loop do
        passes += 1
        first = kept + more + row[0] if passes == 1
        back = kept + more + row[0] if passes == 4
        kept += 10
        more += 10
        row[0] += 10
        start_over :play if passes == 3
      end
    end
  end

  private def built(&block)
    VBlank.game("PARTS", consoles: [game_console], &block)
          .program(console: game_console, variant: VBlank::Testing.variant)
  end

  # Each button on a frame of its own, two apart: frame number => button.
  private def presses(*buttons) = buttons.each_with_index.to_h { |button, i| [(i * 2) + 2, button] }

  # The game played with +buttons+, counted from the game's first pass.
  private def played(program, *buttons)
    game_player(save: VBlank::IR::SaveImage.new).input_each_frame(&presses_from_first_pass(presses(*buttons)))
                                    .run(program, frames: (buttons.length * 2) + 6)
  end

  PLAY_VARIABLES = %i[score lives speed state].freeze
end

class TestParts < Minitest::Test
  include PartGames

  def test_start_over_puts_the_play_back_as_declared
    fresh = played(game_that_starts_again)
    again = played(game_that_starts_again, :a, :b)

    assert_equal PLAY_VARIABLES.map { |name| fresh[name] }, PLAY_VARIABLES.map { |name| again[name] }
    assert_empty again.list(:trail)
    assert_equal [7, 7, 7], again.list(:marks)
    assert_empty again.pool(:spark, :x).compact
  end

  # `start_over` puts back the numbers setup drew, and draws no new ones.
  def test_start_over_puts_back_what_setup_drew
    run = game_player.run(game_that_draws_while_setting_up, frames: 8)

    assert_equal [13, 13], [run[:first], run[:back]]
  end

  # A line of a routine setup calls is a line of setup.
  def test_start_over_puts_back_what_a_routine_setup_called_gave
    run = game_player.run(built do
      screen :tiled, backdrop: :black
      passes = 0
      back = 0
      part :play
      x = 3
      func(:bump) { x += 1 }
      call :bump
      game_loop do
        passes += 1
        back = x if passes == 4
        x += 10
        start_over :play if passes == 3
      end
    end, frames: 8)

    assert_equal 4, run[:back]
  end

  # A `start_over` that setup runs makes the routine's own lines lines of setup too, so what a
  # later line is worked out from has been put back by then.
  def test_start_over_that_setup_runs_leaves_what_setup_gave
    run = game_player.run(built do
      screen :tiled, backdrop: :black
      part :play
      x = 3
      y = 0
      part :saved
      files = save_data(:f, copies: 1) { keep x }
      files[0].load
      start_over :play
      repeat(rand(1..1)) { y = x + 1 }
      passes = 0
      back = 0
      game_loop do
        passes += 1
        y += 10
        x += 10
        if passes == 3
          start_over :play
          back = y
        end
      end
    end, frames: 8)

    assert_equal 4, run[:back]
  end

  # A `start_over` on a line of setup puts back what the part holds at that line, so the lines after
  # it work from those numbers, as Ruby's order of lines has them.
  def test_start_over_in_setup_puts_back_the_numbers_of_its_line
    run = read_at_most(8) do |note_reading|
      game_player.run(built do
        note_reading.call
        v1 = 3
        part :p
        v3 = 8
        part :q
        start_over :p
        v0 = v3 + v1
        v3 = v0 + 1
        scene(:level) { v0 += 1; v3 = v1; start_over :q if pressed(:a) }
        game_loop {}
      end, frames: 8)
    end

    assert_equal [11, 12], [run[:v0], run[:v3]]
  end

  # The part holds a sprite and a viewer, and the game loop waits above itself with a block that
  # also starts the part over.
  def test_start_over_in_setup_of_a_part_with_a_sprite_and_a_viewer_ends_the_build
    run = read_at_most(8) do |note_reading|
      game_player.run(built do
        note_reading.call
        screen :bitmap
        seen = 0
        across = 0
        part :p
        image :dot, "#" => :red do
          "##"
        end
        hero = sprite :dot, at: [10, 10]
        hero.move_to 40, 20
        viewer :eye, at: [1, 2, 3]
        n = 8
        start_over :p
        n = n + 4
        part :main
        once_a_frame { start_over :p if pressed(:b) }
        wait_vblank
        game_loop do
          hero.x += 1
          seen = n
          across = hero.x
        end
      end, frames: 4)
    end

    assert_equal 12, run[:seen]
    assert_operator run[:across], :>, 40
  end

  # Two parts whose numbers feed each other, started over twice each, and one number that shrinks.
  def test_start_overs_in_setup_of_parts_that_feed_each_other_end_the_build
    run = read_at_most(8) do |note_reading|
      game_player.run(built do
        note_reading.call
        a = 100
        b = 0
        c = 0
        passes = 0
        back_a = 0
        back_b = 0
        back_c = 0
        part :p
        x = 8
        row = [1, 2]
        part :q
        y = 5
        start_over :p
        y = x + y
        start_over :q
        x = y + x
        start_over :p
        start_over :p
        row[0] = x + row[1]
        x -= 3
        part :main
        game_loop do
          passes += 1
          x += 1
          y += 1
          row[0] += 1
          start_over :p, :q if passes == 3
          if passes == 4
            back_a = x
            back_b = y
            back_c = row[0]
          end
        end
      end, frames: 8)
    end

    assert_equal [19, 14, 24], [run[:back_a], run[:back_b], run[:back_c]]
  end

  # A scene object's `initialize` is setup too.
  def test_start_over_in_a_scene_class_initialize_is_a_line_of_setup
    run = read_at_most(8) do |note_reading|
      game_player.run(built do
        note_reading.call
        part :p
        x = 8
        starts = Class.new do
          def initialize(game, x)
            game.start_over :p
          end
        end
        starts.new(self, x)
        x = x + 4
        game_loop { x += 1 if pressed(:a) }
      end, frames: 8)
    end

    assert_equal 12, run[:x]
  end

  # A `func` with a `start_over` in it is one routine for setup and play, and a later line of
  # setup works from what it put back.
  def test_start_over_in_a_func_that_setup_calls_ends_the_build
    run = read_at_most(8) do |note_reading|
      game_player.run(built do
        note_reading.call
        passes = 0
        seen = 0
        part :play
        x = 8
        func(:again) { start_over :play }
        call :again
        x = x + 4
        game_loop do
          passes += 1
          x += 1
          call :again if passes == 3
          seen = x if passes == 4
        end
      end, frames: 8)
    end

    assert_equal 13, run[:seen]
  end

  # A number that came from a save goes back to what setup gave it before the save did, at a
  # line of setup too: 9 here, not the loaded number stepped to 10.
  def test_start_over_in_setup_puts_a_saved_number_back_to_its_declared_start
    run = game_player.run(built do
      screen :tiled, backdrop: :black
      direct = 0
      before_the_load = 0
      through_func = 0
      part :play
      x = 3
      other = 5
      part :saved
      files = save_data(:f, copies: 1) { keep x, other }
      func(:again) { start_over :play }
      x = 9
      call :again
      before_the_load = x
      files[0].save
      files[0].load
      x += 1
      start_over :play
      direct = x
      files[0].load
      x += 1
      call :again
      through_func = x + other
      game_loop do
        direct += 0
        before_the_load += 0
        through_func += 0
      end
    end, frames: 8)

    assert_equal [9, 9, 14], [run[:before_the_load], run[:direct], run[:through_func]]
  end

  # A timer counts from nought again, and an Array of Structs keeps what setup put in it.
  def test_start_over_in_setup_keeps_what_an_array_of_structs_holds_and_counts_a_timer_again
    spark = Struct.new(:x)
    run = game_player.run(built do
      screen :tiled, backdrop: :black
      size = 0
      first = 0
      fired = 0
      passes = 0
      part :play
      sparks = Array.new(capacity: 4)
      sparks << spark.new(3)
      func(:again) { start_over :play }
      start_over :play
      call :again
      sparks << spark.new(7)
      part :main
      game_loop do
        passes += 1
        size = sparks.size
        first = sparks[0].x
        fired += 1 if passes == 1
      end
    end, frames: 8)

    assert_equal [2, 3], [run[:size], run[:first]]
  end

  # A viewer stands where setup put it, after a `start_over` of setup.
  def test_start_over_in_setup_leaves_a_viewer_where_it_stands
    run = game_player.run(built do
      screen :tiled, backdrop: :black
      part :play
      eye = viewer :eye, at: [1.0, 2.0, 3.0]
      func(:again) { start_over :play }
      eye.at(4.0, 5.0, 6.0)
      start_over :play
      call :again
      game_loop { eye.at(4.0, 5.0, 6.0) if pressed(:a) }
    end, frames: 8)

    assert_equal [4, 5, 6], viewer_numbers(run, :eye).first(3)
  end

  # Yields a proc for a game block to call once on each reading, which stops the build past
  # `limit` readings, so a build that never ends fails. The count is kept in a file, since a build
  # puts back what the game block changes outside itself before it reads the game again. The stop
  # is a throw, which passes the build's own rescues.
  private def read_at_most(limit)
    Dir.mktmpdir do |dir|
      count = File.join(dir, "readings")
      note_reading = lambda do
        File.write(count, "x", mode: "a")
        throw :read_too_often if File.size(count) > limit
      end
      result = nil
      ended = catch(:read_too_often) do
        result = yield note_reading
        true
      end
      assert ended, "the build read the game more than #{limit} times"
      result
    end
  end

  # A record that keeps a part keeps a number setup drew, as it keeps one a line wrote: one a name
  # holds, one two names held, and an Array's item.
  def test_a_kept_part_keeps_a_number_setup_drew
    game = lambda do
      built do
        screen :tiled, backdrop: :black
        passes = 0
        found = 0
        copy = 0
        item = 0
        part :play
        x = rand(3..3)
        drawn = rand(4..4)
        y = drawn
        row = [rand(5..5), 0]
        read_only = drawn
        files = save_data(:f, copies: 1) { keep part: :play }
        game_loop do
          passes += 1
          same = read_only + drawn
          if passes == 1
            files[0].load
            found = x
            copy = y
            item = row[0]
          end
          x += 1
          y += 1
          row[0] += 1
          files[0].save if pressed(:b)
        end
      end
    end
    save = VBlank::IR::SaveImage.new
    game_player(save: save).input_each_frame(&presses_from_first_pass(presses(:b))).run(game.call, frames: 40)
    second = game_player(save: save).run(game.call, frames: 10)

    assert_operator second[:found], :>, 3
    assert_operator second[:copy], :>, 4
    assert_operator second[:item], :>, 5
  end

  # What a copy loads while setting up is no part of what setup gave: a new game is the number
  # drawn, plus one, whatever the save held.
  def test_start_over_after_a_load_puts_back_what_setup_drew
    game = lambda do
      built do
        screen :tiled, backdrop: :black
        part :play
        x = rand(3..3) + 1
        part :saved
        files = save_data(:f, copies: 1) { keep x }
        files[0].load
        passes = 0
        found = 0
        back = 0
        game_loop do
          passes += 1
          found = x if passes == 1
          x += 1
          files[0].save if pressed(:b)
          if pressed(:a)
            start_over :play
            back = x
          end
        end
      end
    end
    second = saved_then_started_over(game)

    assert_operator second[:found], :>, 4, "the save holds what the first run made of x"
    assert_equal 4, second[:back]
  end

  # What a line of setup makes of a loaded number is from the save too; what a line sets without it
  # is not.
  def test_start_over_after_a_load_puts_back_the_declared_start_of_a_stepped_number
    game = lambda do
      built do
        screen :tiled, backdrop: :black
        part :play
        x = 3
        other = 1
        part :saved
        files = save_data(:f, copies: 1) { keep x }
        files[0].load
        x += 1
        other = x
        other = 8
        passes = 0
        found = 0
        back = 0
        back_other = 0
        game_loop do
          passes += 1
          found = x if passes == 1
          x += 1
          other += 1
          files[0].save if pressed(:b)
          if pressed(:a)
            start_over :play
            back = x
            back_other = other
          end
        end
      end
    end
    second = saved_then_started_over(game)

    assert_operator second[:found], :>, 4, "the save holds what the first run made of x"
    assert_equal [3, 8], [second[:back], second[:back_other]]
  end

  # A `keep` of a name, a field or a list of things keeps each place's own number, also where the
  # place shares a drawn number with another.
  def test_a_record_keeps_the_number_of_the_place_named_where_it_shares_a_draw
    game = lambda do
      built do
        screen :tiled, backdrop: :black
        stepped = rand(3..3)
        drawn = rand(4..4)
        shared = drawn
        spot = drawn
        place = DrawnSpot.new(drawn)
        passes = 0
        found = []
        found_stepped = 0
        found_shared = 0
        found_field = 0
        found_listed = 0
        files = save_data(:f, copies: 1) { keep stepped, shared, place.x }
        listed = save_list
        listed.keep spot
        listed.keep_in files
        stepped += 1
        game_loop do
          passes += 1
          if passes == 1
            files[0].load
            found_stepped = stepped
            found_shared = shared
            found_field = place.x
            found_listed = spot
          end
          same = drawn + 1
          stepped += 10
          shared += 10
          place.x += 10
          spot += 10
          files[0].save if pressed(:b)
        end
      end
    end
    save = VBlank::IR::SaveImage.new
    game_player(save: save).input_each_frame(&presses_from_first_pass(presses(:b))).run(game.call, frames: 40)
    second = game_player(save: save).run(game.call, frames: 4)
    fresh = [4, 4, 4, 4]

    %i[found_stepped found_shared found_field found_listed].zip(fresh).each do |name, start|
      assert_operator second[name], :>, start + 9, "#{name} is what the first run saved"
    end
  end

  # A place that shares a number setup counted is kept by that place too.
  def test_a_record_keeps_the_number_of_a_place_that_shares_a_counted_number
    game = lambda do
      built do
        screen :tiled, backdrop: :black
        n = 4
        repeat(2) { n += 1 }
        place = DrawnSpot.new(n)
        passes = 0
        found = 0
        counted = 0
        files = save_data(:f, copies: 1) { keep place.x }
        game_loop do
          passes += 1
          if passes == 1
            files[0].load
            found = place.x
            counted = n
          end
          place.x += 10
          files[0].save if pressed(:b)
        end
      end
    end
    save = VBlank::IR::SaveImage.new
    game_player(save: save).input_each_frame(&presses_from_first_pass(presses(:b))).run(game.call, frames: 40)
    second = game_player(save: save).run(game.call, frames: 4)

    assert_operator second[:found], :>, 15, "found is what the first run saved"
    assert_equal 6, second[:counted]
  end

  # A number only a load writes is still changed in play, so a new game puts back the number drawn.
  def test_start_over_puts_back_a_drawn_number_only_a_load_changes
    game = lambda do |steps|
      built do
        screen :tiled, backdrop: :black
        part :play
        x = rand(3..3)
        part :saved
        files = save_data(:f, copies: 1) { keep x }
        found = 0
        back = 0
        passes = 0
        game_loop do
          passes += 1
          if passes == 1 && !steps
            files[0].load
            found = x
          end
          x += 1 if steps
          files[0].save if steps && pressed(:b)
          if pressed(:a)
            start_over :play
            back = x
          end
        end
      end
    end
    save = VBlank::IR::SaveImage.new
    game_player(save: save).input_each_frame(&presses_from_first_pass(presses(:b))).run(game.call(true), frames: 40)
    second = game_player(save: save).input_each_frame(&presses_from_first_pass(presses(:a))).run(game.call(false), frames: 10)

    assert_operator second[:found], :>, 3, "the save holds what the first game made of x"
    assert_equal 3, second[:back]
  end

  # A record that keeps a part names each number as the game does, so a game whose lines move
  # around loads each number into its own place.
  def test_a_kept_part_loads_each_drawn_number_into_its_own_place_after_lines_move
    game = lambda do |gold_first|
      built do
        screen :tiled, backdrop: :black
        passes = 0
        found_lives = 0
        found_gold = 0
        part :play
        lives = rand(3..3)
        gold = rand(100..100)
        files = save_data(:f, copies: 1) { keep part: :play }
        game_loop do
          passes += 1
          if gold_first
            gold += 10
            lives += 1
          else
            lives += 1
            gold += 10
          end
          if passes == 1
            files[0].load
            found_lives = lives
            found_gold = gold
          end
          files[0].save if pressed(:b)
        end
      end
    end
    save = VBlank::IR::SaveImage.new
    game_player(save: save).input_each_frame(&presses_from_first_pass(presses(:b))).run(game.call(false), frames: 40)
    second = game_player(save: save).run(game.call(true), frames: 4)

    assert_operator second[:found_lives], :<, 100
    assert_operator second[:found_gold], :>=, 100
    assert_operator second[:found_lives], :>, 4, "the save was read"
  end

  # A `keep` of names that share a drawn number names each as the game does, so moving lines of the
  # loop loads each into its own place.
  def test_a_record_loads_copies_of_drawn_numbers_into_their_own_places_after_lines_move
    game = lambda do |gold_first|
      built do
        screen :tiled, backdrop: :black
        passes = 0
        found_lives = 0
        found_gold = 0
        few = rand(3..3)
        lives = few
        many = rand(100..100)
        gold = many
        files = save_data(:f, copies: 1) { keep lives, gold }
        game_loop do
          passes += 1
          if gold_first
            gold += 10
            lives += 1
          else
            lives += 1
            gold += 10
          end
          same = few + many
          if passes == 1
            files[0].load
            found_lives = lives
            found_gold = gold
          end
          files[0].save if pressed(:b)
        end
      end
    end
    save = VBlank::IR::SaveImage.new
    game_player(save: save).input_each_frame(&presses_from_first_pass(presses(:b))).run(game.call(false), frames: 40)
    second = game_player(save: save).run(game.call(true), frames: 4)

    assert_operator second[:found_lives], :<, 100
    assert_operator second[:found_gold], :>=, 100
    assert_operator second[:found_lives], :>, 4, "the save was read"
  end

  # The second of two runs of +game+ with one save memory: the first saves, the second starts over.
  private def saved_then_started_over(game)
    save = VBlank::IR::SaveImage.new
    game_player(save: save).input_each_frame(&presses_from_first_pass(presses(:b))).run(game.call, frames: 40)
    game_player(save: save).input_each_frame(&presses_from_first_pass(presses(:a))).run(game.call, frames: 10)
  end

  # A list setup changed and then loaded a save into gets back what setup made of it, with a save
  # to load or with none.
  def test_start_over_after_a_load_puts_back_what_setup_made_of_a_list
    game = lambda do
      built do
        screen :tiled, backdrop: :black
        part :play
        row = [3, 7]
        repeat(2) { row[0] += 5 }
        part :saved
        files = save_data(:f, copies: 1) { keep row }
        files[0].load
        found = 0
        first = 0
        second = 0
        passes = 0
        game_loop do
          passes += 1
          found = row[0] if passes == 1
          row[0] += 1
          files[0].save if pressed(:b)
          if pressed(:a)
            start_over :play
            first = row[0]
            second = row[1]
          end
        end
      end
    end
    fresh = game_player(save: VBlank::IR::SaveImage.new)
            .input_each_frame(&presses_from_first_pass(presses(:a))).run(game.call, frames: 10)
    loaded = saved_then_started_over(game)

    assert_equal [13, 7], [fresh[:first], fresh[:second]]
    assert_operator loaded[:found], :>, 13, "the save holds what the first run made of the list"
    assert_equal [13, 7], [loaded[:first], loaded[:second]]
  end

  def test_start_over_leaves_what_is_kept_between_games
    again = played(game_that_starts_again, :a, :b)

    assert_equal 50, again[:best], "declared above the part"
    assert_equal 2, again[:games], "declared below the part"
  end

  # A save_var keeps its number between games even where a part declares it.
  def test_start_over_leaves_a_save_var_in_the_part_alone
    run = played(built do
      screen :tiled, backdrop: :black
      part :play
      best = save_var :best, 0
      score = 0
      game_loop do
        if pressed(:a)
          score += 50
          best = score
        end
        start_over :play if pressed(:b)
      end
    end, :a, :b)

    assert_equal [0, 50], [run[:score], run[:best]]
  end

  # A new game is not a replay: the random numbers roll on from where the last game left them.
  def test_start_over_leaves_the_random_numbers_rolling_on
    again = played(game_that_starts_again, :a, :b, :a)

    refute_equal 0, again[:first_roll]
    refute_equal again[:first_roll], again[:next_roll]
  end

  # The second game plays as the first did: the pool spawns into its first slot again.
  def test_the_next_game_plays_after_start_over
    first = played(game_that_starts_again, :a)
    second = played(game_that_starts_again, :a, :b, :a)

    assert_equal first.pool(:spark, :x).compact, second.pool(:spark, :x).compact
    assert_equal [9], second.list(:trail)
    assert_equal first[:score], second[:score]
  end

  # With a block, the part is what the block declares, and nothing after it.
  def test_a_part_given_a_block_ends_with_the_block
    run = played(built do
      screen :tiled, backdrop: :black
      # var: a part holds what its block declares, and a plain number set there is the block's.
      part(:play) { var :score, 0 }
      kept = 0
      score = var :score, 0
      game_loop do
        if pressed(:a)
          score += 5
          kept += 5
        end
        start_over :play if pressed(:b)
      end
    end, :a, :b)

    assert_equal [0, 5], [run[:score], run[:kept]]
  end

  # A scene names a part too: what its body declares. These bodies and routines keep `var`: it
  # declares a number there, where a plain one is new on each pass.
  def test_start_over_takes_the_name_of_a_scene
    run = played(built do
      screen :tiled, backdrop: :black
      mode = :level
      scene :level do
        steps = var :steps, 4
        steps += 1 if pressed(:a)
        start_over :level if pressed(:b)
      end
      game_loop { call mode }
    end, :a, :a, :b)

    assert_equal 4, run[:steps]
  end

  # A routine written while a part is in force is in the part, though its body is built later.
  def test_a_func_and_a_scene_written_after_part_are_in_it
    run = played(built do
      screen :tiled, backdrop: :black
      mode = :level
      part :play
      func(:tally) do
        coins = var :coins, 0
        coins += 1
      end
      scene :level do
        steps = var :steps, 4
        if pressed(:a)
          steps += 1
          call :tally
        end
        start_over :play if pressed(:b)
      end
      game_loop { call mode }
    end, :a, :a, :b)

    assert_equal [4, 0], [run[:steps], run[:coins]]
  end

  # A routine written inside a scene is the scene's, as its body's own lines are.
  def test_a_func_written_inside_a_scene_is_in_the_scene
    run = played(built do
      screen :tiled, backdrop: :black
      mode = :level
      scene :level do
        func(:tally) do
          coins = var :coins, 0
          coins += 1
        end
        call :tally if pressed(:a)
        start_over :level if pressed(:b)
      end
      game_loop { call mode }
    end, :a, :a, :b)

    assert_equal 0, run[:coins]
  end

  # `after` counts again from the new game, so it fires in the second game too.
  def test_after_fires_again_in_the_next_game
    run = played(built do
      screen :tiled, backdrop: :black
      fired = 0
      part :play
      game_loop do
        after(2) { fired += 1 }
        start_over :play if pressed(:b)
      end
    end, :a, :a, :b)

    assert_equal 2, run[:fired]
  end

  # A job of `each_pass` that the last game started is stopped in the new one.
  def test_a_running_each_pass_job_stops_in_the_next_game
    run = played(built do
      screen :tiled, backdrop: :black
      ticks = 0
      part :play
      each_pass(:count) { |_job| ticks += 1 }
      game_loop do
        each_pass(:count).start if pressed(:a)
        start_over :play if pressed(:b)
      end
    end, :a, :b)
    stopped = run[:ticks]
    longer = played(built do
      screen :tiled, backdrop: :black
      ticks = 0
      part :play
      each_pass(:count) { |_job| ticks += 1 }
      game_loop do
        each_pass(:count).start if pressed(:a)
        start_over :play if pressed(:b)
      end
    end, :a, :b, :up)

    assert_equal stopped, longer[:ticks], "no tick after the new game"
  end

  # A sprite goes back to its `at:` and shows as declared. On a tiled screen the console draws it.
  def test_a_sprite_goes_back_to_where_it_was_declared
    run = played(built do
      screen :tiled
      image(:ball, "#" => :white) { "########\n" * 8 }
      at_x = 0
      at_y = 0
      part :play
      ball = sprite :ball, at: [10, 20]
      game_loop do
        ball.move_to(50, 60) if pressed(:a)
        start_over :play if pressed(:b)
        at_x = ball.x
        at_y = ball.y
      end
    end, :a, :b)

    assert_equal [10, 20], [run[:at_x], run[:at_y]]
  end

  # On a bitmap screen the game paints the sprite: it is painted at its `at:` again, and
  # what it covered where it stood is put back.
  def test_a_painted_sprite_goes_back_and_its_last_place_is_cleaned
    run = played(built do
      screen :bitmap
      clear_screen :blue
      image(:ball, "#" => :red) { "####\n" * 4 }
      part :play
      ball = sprite :ball, at: [10, 20]
      game_loop do
        ball.move_to(50, 60) if pressed(:a)
        start_over :play if pressed(:b)
      end
    end, :a, :b)

    assert_equal Color.resolve(:red), run.screen.pixel(11, 21)
    assert_equal Color.resolve(:blue), run.screen.pixel(51, 61)
  end

  # A sprite that lines of setup moved, turned or hid comes back as they left it, the console's
  # own sprites and painted ones alike, one play never shows among them.
  def test_a_sprite_setup_moved_turned_or_hid_comes_back_that_way
    %i[tiled bitmap].each do |kind|
      run = played(game_with_sprites_setup_changed(kind), :a, :b)
      white = Color.resolve(:white)

      assert_equal [30, 40], [run[:at_x], run[:at_y]], "#{kind}: moved by setup"
      assert_equal white, run.screen.pixel(31, 41), "#{kind}: drawn where setup moved it"
      refute_equal white, run.screen.pixel(51, 61), "#{kind}: not left where play moved it"
      refute_equal white, run.screen.pixel(61, 21), "#{kind}: hidden by setup"
      refute_equal white, run.screen.pixel(151, 21), "#{kind}: hidden, and play never shows it"
      assert_equal Color.resolve(:red), run.screen.pixel(91, 21), "#{kind}: turned by setup"
    end
  end

  # A `hide` under a test that setup asked: a sprite comes back shown where the test failed, and
  # hidden where it held.
  def test_a_sprite_setup_hid_under_a_test_comes_back_as_the_test_left_it
    %i[bitmap tiled].product([1, 3]).each do |kind, drawn|
      run = played(game_with_a_hide_under_a_test(kind, drawn), :a, :b)
      message = "#{kind}, drawn #{drawn}"

      if drawn > 2
        refute_equal Color.resolve(:white), run.screen.pixel(11, 21), "#{message}: hidden by setup"
      else
        assert_equal Color.resolve(:white), run.screen.pixel(11, 21), "#{message}: left showing by setup"
      end
    end
  end

  private def game_with_a_hide_under_a_test(kind, drawn)
    built do
      screen kind
      clear_screen :blue if kind == :bitmap
      image(:ball, "#" => :white) { "########\n" * 8 }
      at_x = 0
      part :play
      n = rand(drawn..drawn)
      ball = sprite :ball, at: [10, 20]
      repeat(2) { if n > 2 then ball.hide end }
      game_loop do
        ball.hide if pressed(:a)
        start_over :play if pressed(:b)
        at_x = ball.x
      end
    end
  end

  private def game_with_sprites_setup_changed(kind)
    built do
      screen kind
      clear_screen :blue if kind == :bitmap
      image(:ball, "#" => :white) { "########\n" * 8 }
      image(:left, "#" => :white) { "########\n" * 8 }
      image(:right, "#" => :red) { "########\n" * 8 }
      at_x = 0
      at_y = 0
      part :play
      moved = sprite :ball, at: [10, 20]
      moved.move_to(30, 40)
      hidden = sprite :ball, at: [60, 20]
      hidden.hide
      turned = sprite :walker, at: [90, 20], facing: { left: :left, right: :right }
      turned.face :right
      never = sprite :ball, at: [150, 20]
      never.hide
      game_loop do
        if pressed(:a)
          moved.move_to(50, 60)
          hidden.show
          turned.face :left
        end
        start_over :play if pressed(:b)
        at_x = moved.x
        at_y = moved.y
      end
    end
  end

  private def viewer_numbers(run, viewer)
    VBlank::IR::PlaceDrawing::VIEWER_PARTS.map do |part|
      run[VBlank::Messages::MadeNames.make(:viewer_part, viewer: viewer, part: part)]
    end
  end

  # The game that puts a viewer back: setup turns it, A moves and tips it, and B starts over.
  # The viewer declared above the part is kept between games.
  private def game_with_viewers
    built do
      screen :tiled, backdrop: :black
      kept = viewer :kept, at: [0.0, 0.0, 0.0]
      part :play
      eye = viewer :eye, at: [1.0, 2.0, 3.0]
      eye.turn :left, by: 90
      game_loop do
        if pressed(:a)
          eye.move :ahead, by: 0.5
          eye.turn :up, by: 30
          kept.move :ahead, by: 0.5
        end
        start_over :play if pressed(:b)
      end
    end
  end

  def test_start_over_puts_a_viewer_back_where_setup_left_it
    as_setup = played(game_with_viewers)
    again = played(game_with_viewers, :a, :b)

    assert_equal viewer_numbers(as_setup, :eye), viewer_numbers(again, :eye)
    assert_equal 0.5, viewer_numbers(again, :kept)[2], "outside the part, it stays where the game left it"
  end

  def test_start_over_stops_a_viewers_glide
    run = played(built do
      screen :tiled, backdrop: :black
      under_way = 0
      part :play
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop do
        eye.glide_to [4.0, 0.0, 0.0], looking_at: [0.0, 0.0, 0.0], frames: 30 if pressed(:a)
        if pressed(:b)
          start_over :play
          under_way = 1 if eye.gliding?
        end
      end
    end, :a, :b)

    assert_equal 0, run[:under_way]
    assert_equal [0, 0, -4], viewer_numbers(run, :eye).first(3)
  end

  def test_start_over_starts_a_glide_setup_asked_for_again
    run = played(built do
      screen :tiled, backdrop: :black
      from = 0.0
      under_way = 0
      part :play
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      eye.glide_to [0.0, 0.0, -8.0], looking_at: [0.0, 0.0, 0.0], frames: 2
      game_loop do
        if pressed(:b)
          start_over :play
          from = eye.spot[2]
          under_way = 1 if eye.gliding?
        end
      end
    end, :a, :a, :b)

    assert_equal [-4, 1], [run[:from], run[:under_way]]
    assert_equal(-8, viewer_numbers(run, :eye)[2], "and it arrives again")
  end

  # A circle keeps its angle from one step to the next. The new game's circle begins where the
  # viewer was declared.
  def test_start_over_begins_a_viewers_circle_again
    circling = lambda do
      built do
        screen :tiled, backdrop: :black
        part :play
        eye = viewer :eye, at: [0.0, 0.0, -4.0]
        game_loop do
          eye.orbit :left, around: [0.0, 0.0, 0.0], by: 10 if pressed(:a)
          start_over :play if pressed(:b)
        end
      end
    end

    assert_equal viewer_numbers(played(circling.call, :a), :eye),
                 viewer_numbers(played(circling.call, :a, :a, :b, :a), :eye)
  end

  def test_start_over_puts_back_a_viewer_a_scene_declares
    run = played(built do
      screen :tiled, backdrop: :black
      mode = :level
      scene :level do
        eye = viewer :eye, at: [0.0, 0.0, 0.0]
        eye.move :ahead, by: 1.0 if pressed(:a)
        start_over :level if pressed(:b)
      end
      game_loop { call mode }
    end, :a, :a, :b)

    assert_equal 0, viewer_numbers(run, :eye)[2]
  end

  def test_start_over_puts_back_a_viewer_an_object_makes
    run = played(built do
      screen :tiled, backdrop: :black
      part :play
      rig = ViewerRig.new(self)
      game_loop do
        rig.forward if pressed(:a)
        start_over :play if pressed(:b)
      end
    end, :a, :a, :b)

    assert_equal 0, viewer_numbers(run, :eye)[2]
  end

  # A viewer started from the data pack, spot and facing, declared in the scene that turns and
  # moves it on A. B starts the game over.
  private def game_with_a_pack_viewer_in_a_scene
    Dir.mktmpdir do |folder|
      from = PackPlaceGames.original(folder)
      built do
        pack = PackPlaceGames.room_pack(self, from)
        screen :tiled, backdrop: :black
        mode = :level
        ahead_then = 0.0
        scene :level do
          eye = viewer :eye, at: pack[:start].as_numbers(at: 0, count: 3, width: :word, signed: true),
                             facing: pack[:start].as_numbers(at: 12, count: 9, width: :word, signed: true)
          if pressed(:a)
            eye.turn :left, by: 90
            eye.move :ahead, by: 1.0
          end
          if pressed(:b)
            start_over :level
            ahead_then = eye.spot[2]
          end
        end
        game_loop { call mode }
      end
    end
  end

  # The same game with the viewer declared above the game loop, which is the answer for it.
  private def game_with_a_pack_viewer_above_the_loop
    Dir.mktmpdir do |folder|
      from = PackPlaceGames.original(folder)
      built do
        pack = PackPlaceGames.room_pack(self, from)
        screen :tiled, backdrop: :black
        eye = viewer :eye, at: pack[:start].as_numbers(at: 0, count: 3, width: :word, signed: true),
                           facing: pack[:start].as_numbers(at: 12, count: 9, width: :word, signed: true)
        game_loop do
          if pressed(:a)
            eye.turn :left, by: 90
            eye.move :ahead, by: 1.0
          end
        end
      end
    end
  end

  def test_a_viewer_from_the_pack_a_scene_declares_stays_where_the_game_moves_it
    above = played(game_with_a_pack_viewer_above_the_loop, :a)
    in_a_scene = played(game_with_a_pack_viewer_in_a_scene, :a)

    assert_equal viewer_numbers(above, :eye), viewer_numbers(in_a_scene, :eye)
  end

  def test_start_over_puts_back_a_viewer_from_the_pack_a_scene_declares
    fresh = played(game_with_a_pack_viewer_in_a_scene)
    again = played(game_with_a_pack_viewer_in_a_scene, :a, :b)

    assert_equal(-0.5, again[:ahead_then], "back on the pass that starts over")
    assert_equal viewer_numbers(fresh, :eye), viewer_numbers(again, :eye)
  end

  private def refused(&block)
    assert_raises(ArgumentError) { built { screen :tiled; instance_eval(&block) } }.message
  end

  def test_a_load_in_setup_that_changes_a_shared_number_is_refused_at_the_load
    error = assert_raises(StandardError) do
      built do
        screen :tiled, backdrop: :black
        r = rand(3..3)
        x = r
        files = save_data(:f, copies: 1) { keep x }
        files[0].load
        game_loop do
          x += 1
          r += 1
        end
      end
    end

    assert_match(/A `load` in setup that changes a number/, error.message)
    assert_match(/files\[0\]\.load/, File.readlines(__FILE__)[error.message[/test_parts\.rb:(\d+)/, 1].to_i - 1])
  end

  def test_an_unknown_part_is_a_friendly_error
    message = refused do
      part :play
      score = 0
      game_loop do
        score += 1
        start_over :ply
      end
    end
    assert_match(/no part or scene :ply/, message)
    assert_match(/:play/, message)
  end

  def test_a_part_named_like_a_scene_is_a_friendly_error
    message = refused do
      part :level
      _x = 1
      scene(:level) { _y = 1 }
    end
    assert_match(/part :level and scene :level/, message)
  end

  def test_a_name_that_cannot_name_a_part_is_a_friendly_error
    message = refused { part :"two words" }
    assert_match(/cannot name a part/, message)
  end

  def test_naming_a_save_var_is_a_friendly_error
    message = refused do
      save_var :best, 0
      game_loop { start_over :best }
    end
    assert_match(/:best is a save_var/, message)
  end

  # `var`: a plain number's part is not named when the block reaches the build through a second
  # `instance_eval`, as it does through `refused`. The next test asks the same of a plain number.
  def test_naming_a_variable_is_a_friendly_error
    message = refused do
      part :play
      var :score, 0
      game_loop { start_over :score }
    end
    assert_match(/:score is a variable/, message)
    assert_match(/part :play/, message)
  end

  def test_naming_a_plain_number_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      built do
        screen :tiled
        part :play
        score = 0
        game_loop do
          score += 1
          start_over :score
        end
      end
    end
    assert_match(/:score is a variable/, error.message)
    assert_match(/part :play/, error.message)
  end

  def test_start_over_with_no_name_is_a_friendly_error
    message = refused { game_loop { start_over } }
    assert_match(/start_over needs the name of a part/, message)
  end
end
