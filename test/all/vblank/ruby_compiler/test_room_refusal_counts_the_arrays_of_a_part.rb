# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Games keep their Arrays in a part: two Arrays of 70 objects in the fields of one part, held by
# a local of the game, are 140 objects, and the first refusal says so.
class TestRoomRefusalCountsTheArraysOfAPart < Minitest::Test
  include RubyAnswers

  Dot = Struct.new(:x, :y)

  # The same part without a number a game changes: its answer is fixed by setup.
  class FixedLevel
    def initialize
      @a = Array.new(70) { |i| Dot.new(i, i) }
      @b = Array.new(70) { |i| Dot.new(i, i) }
    end

    def total = @a.map(&:x).length + @b.map(&:x).length
  end

  class Level
    def initialize
      @a = Array.new(70) { |i| Dot.new(i, i) }
      @b = Array.new(70) { |i| Dot.new(i, i) }
      @heights = Array.new(500) { |i| i }
    end

    def total(pass) = @a.map(&:x).length + @b.map(&:x).length + pass
  end

  def test_two_arrays_in_the_fields_of_a_part_suggest_the_total_the_first_time
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      VBlank.game("ROOMPART", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        level = Level.new
        total = 0
        pass = 0
        game_loop do
          pass += 1
          total = level.total(pass)
        end
      end.program(console: game_console)
    end

    assert_includes error.message, "140 #{Dot.name} objects"
    assert_includes error.message, "rooms: { #{Dot.name} => 140 }"
  end

  def test_a_total_that_only_setup_fixes_is_run_while_building_and_agrees_with_ruby
    agrees("fixed total", reads: %i[total], passes: 3, on: COMPILER) do
      screen :bitmap
      level = FixedLevel.new
      total = 0
      game_loop { total += level.total }
    end
  end
end
