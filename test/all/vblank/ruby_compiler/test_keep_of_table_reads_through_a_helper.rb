# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "first_pass_presses"

# A floor's three totals, plain instance fields started from a table read and set again from one
# as the game plays.
class FloorTotals
  game_variables kills: :kill_total, secrets: :secret_total, treasure: :treasure_total

  def initialize(table, lasting)
    @table = table
    @lasting = lasting
  end

  attr_reader :kill_total, :secret_total, :treasure_total

  def declare
    @kill_total = @table[0]
    @secret_total = @table[1]
    @treasure_total = @table[2]
    @lasting.keep @kill_total, @secret_total, @treasure_total
  end

  def reset_floor(floor)
    @kill_total = @table[floor]
    @secret_total = @table[floor + 1]
    @treasure_total = @table[floor + 2]
  end
end

# A keep made by a method of the game's part, of fields started from table reads.
class TestKeepOfTableReadsThroughAHelper < Minitest::Test
  include RubyAnswers
  include FirstPassPresses

  private def totals_game
    built_program(:compiled) do
      screen :bitmap
      table = table(:totals, [5, 7, 9, 11, 13])
      lasting = save_list
      totals = FloorTotals.new(table, lasting)
      totals.declare
      lasting.keep_in(save_data(:game))
      seen_kills = seen_secrets = seen_treasure = floor = 0
      game_loop do
        floor = (floor + 1) % 3
        totals.reset_floor(floor)
        seen_kills = totals.kill_total
        seen_secrets = totals.secret_total
        seen_treasure = totals.treasure_total
      end
    end
  end

  # Floor 1, 2, then 0 again: the totals are the table's entries for that floor and the next.
  def test_totals_started_from_a_table_and_kept_in_a_part_follow_the_floor
    program = totals_game
    [[1, 7, 9, 11], [2, 9, 11, 13], [3, 5, 7, 9]].each do |frames, kills, secrets, treasure|
      played = game_player.run(program, frames: frames)

      assert_equal [kills, secrets, treasure],
                   [played[:seen_kills], played[:seen_secrets], played[:seen_treasure]],
                   "after #{frames} frames"
    end
  end

  private def saving_game
    built_program(:compiled) do
      screen :bitmap
      table = table(:totals, [5, 7, 9, 11, 13])
      lasting = save_list
      totals = FloorTotals.new(table, lasting)
      totals.declare
      files = save_data(:game)
      lasting.keep_in(files)
      floor = kills = secrets = treasure = 0
      game_loop do
        if pressed(:b)
          floor += 1
          totals.reset_floor(floor)
        end
        files[0].save if pressed(:a)
        files[0].load if pressed(:start)
        kills = totals.kill_total
        secrets = totals.secret_total
        treasure = totals.treasure_total
      end
    end
  end

  # Saved on floor 1, moved on to floor 3, loaded: all three totals are floor 1's again.
  def test_the_three_totals_are_saved_and_loaded_back
    store = SaveImage.new
    pressing = { 2 => :b, 4 => :a, 6 => :b, 8 => :b, 10 => :start }
    played = game_player(save: store).input_each_frame(&presses_from_first_pass(pressing))
                                     .run(saving_game, frames: 12)

    assert_equal [7, 9, 11], [played[:kills], played[:secrets], played[:treasure]]
  end
end
