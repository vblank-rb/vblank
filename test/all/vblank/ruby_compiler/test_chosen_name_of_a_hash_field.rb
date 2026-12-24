# frozen_string_literal: true

require "test_helper"

# What the end-of-floor screen counts: a percentage for each kind of thing, in a Hash.
class FloorEndRatios
  game_variables ratios: :tally_ratios, saved: false

  def initialize
    @ratios = { kill: 0, secret: 0 }
  end

  def count(kills)
    @ratios[:kill] += kills
    @ratios[:secret] += 2
  end
end

# Two parts whose Hash fields name entries alike: `t` with `x_y`, and `t_x` with `y`, make t_x_y.
class FloorEndKeys
  game_variables keys: :t

  def initialize = @keys = { x_y: 0 }

  def count = @keys[:x_y] += 1
end

# The second of that pair.
class FloorEndSideKeys
  game_variables side: :t_x

  def initialize = @side = { y: 0 }

  def count = @side[:y] += 5
end

# A Hash of working room a save never keeps.
class FloorEndScratch
  game_variables :scratch, saved: false

  def initialize = @scratch = { kill: 0 }

  def count = @scratch[:kill] += 1
end

# `game_variables ratios: :tally_ratios` names the variable of each entry of the Hash in `@ratios`
# `tally_ratios_kill`, the name a test or a profile reads it by.
class TestChosenNameOfAHashField < Minitest::Test
  def test_each_entry_is_named_after_the_chosen_name_and_its_key
    built = VBlank.game("RATIOS", consoles: [game_console]) do
      screen :bitmap
      summary = FloorEndRatios.new
      game_loop { summary.count(3) }
    end
    run = game_player.run(built.program(console: game_console), frames: 2)

    assert_equal [6, 4], [run[:tally_ratios_kill], run[:tally_ratios_secret]]
  end

  def test_an_entry_named_like_another_variable_is_refused
    error = assert_raises(VBlank::DSL::Refused) do
      VBlank.game("CLASH", consoles: [game_console]) do
        screen :bitmap
        tally_ratios_kill = 0
        summary = FloorEndRatios.new
        game_loop do
          summary.count(3)
          tally_ratios_kill += 1 if pressed(:a) # a write, so that tally_ratios_kill is a number the game keeps
        end
      end.program(console: game_console)
    end

    assert_includes error.message, "tally_ratios_kill"
    assert_includes error.message, "`@ratios[:kill]`"
  end

  def test_a_local_made_before_the_entry_is_refused
    assert_raises(VBlank::DSL::Refused) do
      VBlank.game("CLASHB", consoles: [game_console]) do
        screen :bitmap
        tally_ratios_kill = 0
        summary = FloorEndRatios.new
        game_loop do
          summary.count(3)
          tally_ratios_kill += 1
        end
      end.program(console: game_console)
    end
  end

  def test_a_local_made_after_the_entry_is_refused
    assert_raises(VBlank::DSL::Refused) do
      VBlank.game("CLASHC", consoles: [game_console]) do
        screen :bitmap
        summary = FloorEndRatios.new
        tally_ratios_kill = 0
        game_loop do
          summary.count(3)
          tally_ratios_kill += 1
        end
      end.program(console: game_console)
    end
  end

  def test_two_hashes_whose_entries_make_one_name_are_refused
    error = assert_raises(VBlank::DSL::Refused) do
      VBlank.game("CLASHD", consoles: [game_console]) do
        screen :bitmap
        keys = FloorEndKeys.new
        side = FloorEndSideKeys.new
        game_loop do
          keys.count
          side.count
        end
      end.program(console: game_console)
    end

    assert_includes error.message, "t_x_y"
  end

  def test_a_hash_field_marked_unsaved_keeps_nothing_in_a_save
    built = VBlank.game("SCRATCH", consoles: [game_console]) do
      screen :bitmap
      hearts = 3
      save_data(:file) { keep hearts }
      saves_keep_everything
      room = FloorEndScratch.new
      game_loop do
        room.count
        hearts += 1 if pressed(:a) # a write, so that hearts is a number the game keeps
      end
    end

    assert_equal 2, game_player.run(built.program(console: game_console), frames: 2)[:room_scratch_kill]
  end
end
