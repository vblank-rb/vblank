# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# The games these tests play, shared with the Advance cartridge's own tests of the same fills
# (test/lowering/gba/vblank/dsl/test_list_fill_word_cartridge.rb).
module ListFillWordGames
  SIZE = 3328

  # A byte list of SIZE items, all 0, filled each pass as +fill+ says, with a few items read
  # into variables so both backends can be read the same way.
  private def filling(&fill)
    proc do
      screen :tiled
      # A full build refuses a tiled screen with nothing on it.
      image(:dot, "#" => :white) { "########\n" * 8 }
      sprite :dot, at: [0, 0]
      canvas = list :canvas, capacity: SIZE, width: :byte, fast: false
      repeat(SIZE) { canvas.push 0 }
      shade = 0x77
      start = 5
      first = 0
      before = 0
      inside = 0
      after = 0
      last = 0
      held = 0
      game_loop do
        shade += 1 if pressed(:a) # a write, so that shade is a number the game keeps
        start += 1 if pressed(:a) # a write, so that start is a number the game keeps
        instance_exec(canvas, shade, start, &fill)
        first = canvas[0]
        before = canvas[4]
        inside = canvas[6]
        after = canvas[8]
        last = canvas[SIZE - 1]
        held = canvas.length
      end
    end
  end

  READINGS = %i[first before inside after last held].freeze
end

# A list set to one value in one step: `list.fill value`, or a run of it, `list.fill value,
# from: f, count: n`. Clearing a box a game letters text into is the case: thousands of bytes
# set to one value when the box opens, which a loop setting them one at a time spends most of
# a frame on. The same fills on the Advance's cartridge, and what one costs there, are in
# test/lowering/gba/vblank/dsl/test_list_fill_word_cartridge.rb.
class TestListFillWord < Minitest::Test
  include ListFillWordGames
  include RubyAnswers

  private def interpreted(game)
    builder = Builder.new
    builder.instance_eval(&game)
    builder.finalize_program
    run = game_player.run(builder.program, frames: 3)
    READINGS.map { |name| run[name] }
  end

  def test_the_whole_list_takes_a_value_worked_out_as_the_game_runs
    game = filling { |canvas, shade| canvas.fill shade }

    assert_equal [0x77, 0x77, 0x77, 0x77, 0x77, SIZE], interpreted(game)
  end

  # A byte that reads below nothing goes in as the console's byte does: 0xFF is -1.
  def test_a_run_from_a_worked_out_start_sets_only_those_items
    game = filling { |canvas, _shade, start| canvas.fill 0xFF, from: start, count: start - 2 }

    assert_equal [0, 0, -1, 0, 0, SIZE], interpreted(game)
  end

  # Wider slots take the value's low bytes, as many as a slot keeps: a list of halves and one of
  # words, each declared full of a number below nought, then a run of each filled with a number
  # worked out as the game runs. A list of more than 256 is made full too.
  def test_halves_and_words_are_filled_with_the_low_bytes_of_the_value
    builder = Builder.new
    builder.instance_eval do
      halves = list :halves, capacity: 40, width: :half, full_of: -3
      words = list :words, capacity: 40, width: :word, full_of: -70_000
      long = list :long, capacity: 300, width: :half, full_of: 0x1234
      shade = 0x12345
      last = 0
      half_first = 0
      half_run = 0
      half_after = 0
      word_first = 0
      word_run = 0
      word_after = 0
      game_loop do
        shade += 1 if pressed(:a) # a write, so that shade is a number the game keeps
        halves.fill shade, from: 7, count: 30
        words.fill shade * -3, from: 7, count: 30
        half_first = halves[6]
        half_run = halves[36]
        half_after = halves[37]
        word_first = words[0]
        word_run = words[7]
        word_after = words[39]
        last = long[299]
      end
    end
    builder.finalize_program
    run = game_player.run(builder.program, frames: 3)

    assert_equal [-3, 0x2345, -3, -70_000, -0x12345 * 3, -70_000],
                 %i[half_first half_run half_after word_first word_run word_after].map { |name| run[name] }
    assert_equal 0x1234, run[:last]
  end

  private def refused(&game)
    builder = Builder.new
    assert_raises(ArgumentError) { builder.instance_eval(&game) }.message
  end

  def test_a_fill_that_cannot_be_made_is_a_friendly_error
    assert_match(/room for 4/, refused { list(:l, capacity: 4, width: :byte).fill 1, from: 2, count: 3 })
    assert_match(/from: -1/, refused { list(:l, capacity: 4, width: :byte).fill 1, from: -1, count: 2 })
    assert_match(/read-only/, refused { table(:t, [1, 2], width: :byte).fill 0 })
    refusal = refused do
      taken = list(:l, capacity: 4)
      f = 1.5
      game_loop do
        f += 1.0 if pressed(:a) # a write, so that f is a number the game keeps
        taken.fill f
      end
    end
    assert_match(/fraction/, refusal)
  end

  # A list the game shifts wraps round its own memory, so a run of its items is not a run of
  # memory to fill — refused once the whole program is known, wherever the shift is written.
  def test_filling_a_list_the_game_shifts_is_a_friendly_error
    builder = Builder.new
    error = assert_raises(ArgumentError) do
      builder.instance_eval do
        queue = list :queue, capacity: 8, width: :byte
        game_loop do
          queue.fill 0
          queue.shift
        end
      end
      builder.finalize_program
    end

    assert_match(/queue/, error.message)
    assert_match(/shift/, error.message)
  end

  # A game that fills a list from a value another list gives, as long as a count of items: each pass
  # fills with what the last pass wrote there. The count starts at +count_start+ and the place read
  # at +at_start+, which may be outside the list read.
  private def filled_from_another_list(count_start, at_start)
    built_program do
      screen :bitmap
      board = Array.new(8, 0)
      other = Array.new(2, 5)
      count = count_start
      at = at_start
      done = 0
      first = 0
      game_loop do
        count += 1 if pressed(:a) # a write, so that count is a number the game keeps
        at += 1 if pressed(:a) # a write, so that at is a number the game keeps
        board.fill other[at], from: 0, count: count
        done += 1
        other[1] = done
        first = board[0]
      end
    end
  end

  # A run of no items reads nothing, so a value read out of range in it stops no game, as it stops
  # none in the interpreter.
  def test_a_run_of_no_items_never_works_out_its_value
    run = game_player.run(filled_from_another_list(0, 9), frames: 4)

    assert_operator run[:done], :>=, 3
  end

  # A run of items still fills: each pass fills with what the last pass wrote.
  def test_a_run_whose_value_reads_another_list_fills_it
    run = game_player.run(filled_from_another_list(3, 1), frames: 4)

    assert_equal run[:done] - 1, run[:first]
  end
end
