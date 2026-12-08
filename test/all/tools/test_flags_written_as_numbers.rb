# frozen_string_literal: true

require "test_helper"
require VBlank.root.join("tools/rubocop/flags_written_as_numbers").to_s

# An Array of flags written as 0 and 1 stops a commit: the plain Ruby compiler keeps `true` and `false` in
# an Array, so the numbers say what it builds. The fixtures are examples/corridor.rb's `taken`, and the shapes
# left alone: an Array of counts, and one of the original's own bytes.
class TestFlagsWrittenAsNumbers < Minitest::Test
  runs_on_the_main_ractor! # RuboCop keeps its registry of cops in the process

  # examples/corridor.rb: one slot for each piece of gold, 0 until it is taken.
  def test_an_array_only_set_to_one_and_compared_with_zero_is_flagged
    source = <<~RUBY
      taken = Array.new(GOLD.length, 0, width: :byte)
      game_loop do
        repeat(GOLD.length) do |g|
          if gold_at[g] == cell && taken[g] == 0
            taken[g] = 1
            score += 1
          end
        end
      end
    RUBY

    assert_equal ["Array.new(GOLD.length, 0, width: :byte)"], flagged(source)
  end

  def test_an_instance_variable_array_of_flags_is_flagged
    source = <<~RUBY
      @seen = Array.new(4, 0)
      @seen[at] = 1
      m += 1 if @seen[at] != 0
      @seen[at] = 0
    RUBY

    assert_equal ["Array.new(4, 0)"], flagged(source)
  end

  def test_a_test_written_as_one_or_zero_into_an_array_is_flagged
    source = <<~RUBY
      answers[0] = hp == 1 ? 1 : 0
      answers[1] = ok ? 0 : 1
    RUBY

    assert_equal ["hp == 1 ? 1 : 0", "ok ? 0 : 1"], flagged(source)
  end

  def test_an_array_of_counts_is_left_alone
    source = <<~RUBY
      counts = Array.new(4, 0)
      counts[at] += 1
      m += 1 if counts[at] == 1
    RUBY

    assert_empty flagged(source)
  end

  def test_an_array_that_is_used_for_more_than_flags_is_left_alone
    source = <<~RUBY
      bytes = Array.new(4, 0)
      bytes[at] = 1
      m += 1 if bytes[at] == 1
      total = bytes.sum
      other = Array.new(4, 0)
      other[at] = 1
      m += 1 if other[at] == 1
      show(other)
      list = Array.new(4, 0)
      list[at] = 1
    RUBY

    assert_empty flagged(source)
  end

  def test_an_array_of_another_start_and_a_number_into_an_array_are_left_alone
    source = <<~RUBY
      lives = Array.new(4, 3)
      lives[at] = 1
      m += 1 if lives[at] == 1
      scores[0] = hp > 1 ? 5 : 0
      scores[1] = 1
    RUBY

    assert_empty flagged(source)
  end

  private

  # The code the cop flags in +source+, in the order met. The settings are made each time: a test class's
  # constants are frozen, and RuboCop fills its own in.
  def flagged(source)
    settings = RuboCop::Config.new({ "VBlank/FlagsWrittenAsNumbers" => { "Enabled" => true } }, "/project/.rubocop.yml")
    processed = RuboCop::ProcessedSource.new(source, 3.4, "examples/planted.rb")
    report = RuboCop::Cop::Commissioner.new([RuboCop::Cop::VBlank::FlagsWrittenAsNumbers.new(settings)]).investigate(processed)
    assert_empty report.errors
    report.offenses.sort_by { |offense| offense.location.line }.map { |offense| offense.location.source }
  end
end
