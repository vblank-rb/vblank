# frozen_string_literal: true

require "test_helper"
require VBlank.root.join("tools/rubocop/next_instead_of_wrapping").to_s

# A game verb's block that wraps all its lines in one test, or guards them with a flag it sets itself,
# stops a commit: the plain Ruby compiler builds `next`, so the block says that. The fixtures are the
# shapes of the examples this was written against (snake, breakout), and of the ones left alone
# (corridor, pacman, scoreboard, piano).
class TestNextInsteadOfWrapping < Minitest::Test
  runs_on_the_main_ractor! # RuboCop keeps its registry of cops in the process

  # snake.rb: the tries are wrapped in `unless placed`, which the block sets itself.
  def test_a_block_wrapped_in_unless_on_a_flag_it_sets_is_flagged
    source = <<~RUBY
      FOOD_TRIES.times do
        unless placed
          roll :food_x, 1..5
          roll :food_y, 1..5
          placed = true
          repeat(xs.length) do |i|
            placed = false if xs[i] == food_x && ys[i] == food_y
          end
        end
      end
    RUBY

    assert_equal ["unless"], flagged(source)
  end

  # breakout.rb: the walk's whole body is `if alive`, with another test inside.
  def test_a_block_wrapped_in_an_if_holding_another_test_is_flagged
    source = <<~RUBY
      bricks.each do |b|
        if alive[b[:name]] == 1
          if ball.overlaps?(box(b[:x], b[:y], 8, 4))
            alive[b[:name]] = 0
            score += b[:points]
          end
        end
      end
    RUBY

    assert_equal ["if"], flagged(source)
  end

  def test_a_block_wrapped_in_an_if_of_many_lines_is_flagged
    source = <<~RUBY
      every(2) do
        if running
          a += 1
          b += 1
          c += 1
          d += 1
          e += 1
        end
      end
    RUBY

    assert_equal ["if"], flagged(source)
  end

  def test_a_flag_the_block_sets_that_guards_a_line_is_flagged
    source = <<~RUBY
      repeat(5) do |i|
        done = true if i == 3
        a += 1 unless done
        done = true
        b += 1 if !done
      end
    RUBY

    assert_equal %w[unless if], flagged(source)
  end

  # corridor.rb, pacman.rb, scoreboard.rb and piano.rb: a short test around a few flat lines.
  def test_a_short_single_test_is_left_alone
    source = <<~RUBY
      repeat(GOLD.length) do |g|
        if gold_at[g] == cell && taken[g] == 0
          taken[g] = 1
          score += 1
          beep :chime
        end
      end
      every(60) do
        if lit < PIPS
          bar.set_tile lit + 1, 0, "#"
          lit += 1
        end
      end
      MELODY.each do |letter, dur|
        if seq == cursor
          piano.play(MEL_PITCH[letter])
          rhand.face(MEL_FACE[letter])
          chord_lights.each(&:show)
        end
      end
    RUBY

    assert_empty flagged(source)
  end

  def test_a_block_that_already_uses_next_is_left_alone
    source = <<~RUBY
      bricks.each do |b|
        next unless alive[b[:name]] == 1

        if ball.overlaps?(box(b[:x], b[:y], 8, 4))
          alive[b[:name]] = 0
        end
      end
      xs.each { |x| total += x }
      3.times do |i|
        if i.odd?
          a += 1
        else
          b += 1
        end
      end
    RUBY

    assert_empty flagged(source)
  end

  # breakout.rb and snake.rb: a flag toggled, or a test that picks between two sides.
  def test_a_flag_that_picks_between_two_sides_is_left_alone
    source = <<~RUBY
      every(0.5, :seconds) do
        if blink
          blink = false
        else
          blink = true
        end
      end
      repeat(2) do
        dead = hx > 3
        if dead
          state = 2
        else
          state = 1
        end
      end
    RUBY

    assert_empty flagged(source)
  end

  def test_a_flag_set_outside_the_block_is_left_alone
    source = <<~RUBY
      done = false
      repeat(5) do |i|
        a += 1 unless done
      end
      other.each { |x| x }
    RUBY

    assert_empty flagged(source)
  end

  private

  # The calls the cop flags in +source+, by the keyword each one flags, in the order met. The settings are
  # made each time: a test class's constants are frozen, and RuboCop fills its own in.
  def flagged(source)
    settings = RuboCop::Config.new({ "VBlank/NextInsteadOfWrapping" => { "Enabled" => true } }, "/project/.rubocop.yml")
    processed = RuboCop::ProcessedSource.new(source, 3.4, "examples/planted.rb")
    report = RuboCop::Cop::Commissioner.new([RuboCop::Cop::VBlank::NextInsteadOfWrapping.new(settings)]).investigate(processed)
    assert_empty report.errors
    report.offenses.sort_by { |offense| offense.location.line }.map { |offense| offense.location.source }
  end
end
