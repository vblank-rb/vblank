# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A number, a word, a flag or a setting the game picks while it runs (`beep(up ? 440 : 880)`,
# `leading_zeros: up`) and hands to a verb where only one written in the program goes. The verb
# does what it does in the same game with an `if` that writes each value out, which is the answer
# key of every case here. test_names_picked_while_the_game_runs.rb holds the names.
class TestValuesPickedWhileTheGameRuns < Minitest::Test
  include RubyAnswers

  # The passes each pair of games is run for: some that end where the first value is picked and
  # some where the second is, early and late in what an effect of some frames does.
  PASS_COUNTS = [3, 5, 13, 15].freeze

  # What a player sees and hears.
  private def seen_and_heard(game)
    program = built_program(:compiled, &game)
    PASS_COUNTS.map do |passes|
      player = game_player
      player.run(program, frames: passes)
      [player.screen.shown, player.audio.dup]
    end
  end

  # +n+ counts the passes, and the first value is picked in two passes of four.
  private def playing(line, one, two, picked:)
    proc do
      screen :bitmap
      enable_sound
      n = 0
      game_loop do
        n += 1
        up = n % 4 < 2
        clear_screen :black
        draw_rect_at 0, 0, 240, 4, :green
        if picked
          instance_exec(up ? one : two, n, &line)
        elsif up
          instance_exec(one, n, &line)
        else
          instance_exec(two, n, &line)
        end
      end
    end
  end

  private def assert_picks_as_written(one, two, &line)
    written = seen_and_heard(playing(line, one, two, picked: false))

    refute_equal seen_and_heard(playing(line, one, one, picked: false)), written, "this case cannot tell the two values apart"
    assert_equal written, seen_and_heard(playing(line, one, two, picked: true))
  end

  # On two passes, neither one a run ends on: the PlayStation holds a pass's sound to the pass's
  # end.
  def test_a_pitch = assert_picks_as_written(440, 880) { |hz, n| beep hz if n == 2 || n == 9 }

  def test_digits_of_a_number = assert_picks_as_written(2, 4) { |digits, n| draw_number n, 8, 8, :white, digits: digits }

  def test_digits_of_words = assert_picks_as_written(2, 4) { |digits, n| draw_text "N #{n}", 8, 8, :white, digits: digits }

  def test_leading_zeros
    assert_picks_as_written(true, false) { |zeros, _n| draw_number 7, 8, 8, :white, digits: 3, leading_zeros: zeros }
  end

  def test_frames_of_a_fade
    assert_picks_as_written(4, 40) do |frames, n|
      clear_screen :white
      fade_out :black, frames: frames if n == 2 || n == 12
    end
  end

  def test_frames_of_a_flash = assert_picks_as_written(2, 20) { |frames, n| flash_screen :red, frames: frames if n == 2 || n == 12 }

  def test_the_frames_an_every_counts = assert_picks_as_written(2, 5) { |frames, n| every(frames) { draw_rect_at n, 30, 2, 2, :white } }

  def test_the_frames_an_after_counts = assert_picks_as_written(2, 5) { |frames, n| after(frames) { draw_rect_at n, 30, 2, 2, :white } }

  def test_an_amount_of_a_color
    assert_picks_as_written(3, 31) { |red, _n| draw_rect_at 30, 30, 8, 8, rgb(red, 0, 0) }
  end

  def test_an_amount_of_a_color_from_eight_bits
    assert_picks_as_written(24, 248) { |red, _n| draw_rect_at 30, 30, 8, 8, rgb8(red, 0, 0) }
  end

  def test_two_amounts_of_a_color
    assert_picks_as_written(3, 31) { |amount, _n| draw_rect_at 30, 30, 8, 8, rgb(amount, amount, 0) }
  end

  def test_the_end_of_a_random_range
    assert_picks_as_written(4, 90) { |high, _n| draw_rect_at rand(0..high), 30, 8, 8, :white }
  end

  def test_the_start_of_a_random_range
    assert_picks_as_written(4, 90) { |low, _n| draw_rect_at rand(low...100), 30, 8, 8, :white }
  end

  # A game that goes from the long count to the short one: each `every` has a counter of its own,
  # which moves only in the passes that pick it, as the two written out have.
  def test_an_every_whose_count_changes_as_it_plays
    counting = lambda do |picked|
      proc do
        screen :bitmap
        n = 0
        beats = 0
        game_loop do
          n += 1
          if picked
            every(n < 40 ? 30 : 10) { beats += 1 }
          elsif n < 40
            every(30) { beats += 1 }
          else
            every(10) { beats += 1 }
          end
          clear_screen :black
          draw_rect_at beats * 4, 30, 2, 2, :white
        end
      end
    end

    [39, 41, 49, 59, 75].each do |passes|
      written, picked = [false, true].map do |how|
        player = game_player
        player.run(built_program(:compiled, &counting.call(how)), frames: passes)
        player.screen.shown
      end

      assert_equal written, picked, "after #{passes} passes"
    end
  end

  # A number the game works out is none the build knows, so the verb refuses it as before.
  def test_a_number_the_game_works_out_is_refused_as_before
    game = proc do
      screen :bitmap
      enable_sound
      n = 0
      game_loop do
        n += 1
        beep(n * 10)
      end
    end

    error = assert_raises(VBlank::BuildError) { built_program(:compiled, &game) }
    assert_match(/`beep`.*takes only a value that is written in the program/, error.message)
  end

  # Of the values a pick can be, one the verb refuses is named.
  def test_a_value_a_verb_does_not_take_is_named
    game = proc do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        flash_screen :red, frames: n > 3 ? 0 : 8
      end
    end

    error = assert_raises(VBlank::BuildError) { built_program(:compiled, &game) }
    assert_match(/`flash_screen` can be given 0, which it does not take/, error.message)
  end
end
