# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "first_pass_presses"

# A part that keeps its hearts in a plain number.
class SavedNumbersPart
  attr_accessor :hearts

  def initialize = @hearts = 3
end

# A part whose hearts are another part's, handed on by a method of one line.
class SavedNumbersHolder
  def initialize(part) = @part = part
  def hearts = @part.hearts
  def hearts=(number)
    @part.hearts = number
  end
end

# The same number kept in a Struct's field.
SavedNumbersStats = Struct.new(:hearts)

# The line that keeps the hearts, in a method setup calls, as a game's own parts keep theirs.
module SavedNumbersSetup
  def self.declare(files, part) = files.keep(part.hearts)

  # A method of this file that Ruby runs before it comes back to the line of a `keep`.
  def self.handed_back(files)
    files
  end
end

# A save record keeping a plain number, on the plain Ruby compiler: `keep` is handed the number
# Ruby holds, and reads from the line which place that number is in. What a save and a load put
# back is the interpreter's answer; between saves the game changes the number as Ruby would.
#
# The `var` lines in this file stay: the cases put a `var` line's number beside plain numbers,
# to be kept in the order written.
class TestSaveDataPlainNumbers < Minitest::Test
  include RubyAnswers
  include FirstPassPresses

  private def play(program, store, pressing, frames: 12)
    game_player(save: store).input_each_frame(&presses_from_first_pass(pressing)).run(program, frames: frames)
  end

  # B adds a heart, A saves, START loads, and the game peeks the copy's hearts into `shown`. Two
  # hearts added and saved, one more added and then loaded away: the save's 5 is back, and the
  # power going off and on finds 5 again.
  private def assert_saves_and_loads(program, name)
    store = SaveImage.new
    played = play(program, store, { 2 => :b, 4 => :b, 6 => :a, 8 => :b, 10 => :start })
    assert_equal [5, 5], [played[name], played[:shown]]

    again = play(program, store, {}, frames: 2)
    assert_equal [5, 5], [again[name], again[:shown]]
  end

  def test_a_field_of_a_part_kept_in_a_method_setup_calls_saves_and_loads
    program = built_program(:compiled) do
      files = save_data(:file)
      part = SavedNumbersPart.new
      SavedNumbersSetup.declare(files, part)
      shown = 0
      files[0].load
      game_loop do
        part.hearts += 1 if pressed(:b)
        files[0].save if pressed(:a)
        files[0].load if pressed(:start)
        shown = files[0].peek(part.hearts)
      end
    end

    assert_saves_and_loads(program, :part_hearts)
  end

  def test_a_field_of_a_struct_saves_and_loads
    program = built_program(:compiled) do
      stats = SavedNumbersStats.new(3)
      files = save_data(:file)
      files.keep stats.hearts
      shown = 0
      files[0].load
      game_loop do
        stats.hearts += 1 if pressed(:b)
        files[0].save if pressed(:a)
        files[0].load if pressed(:start)
        shown = files[0].peek(:stats_hearts)
      end
    end

    assert_saves_and_loads(program, :stats_hearts)
  end

  def test_a_local_kept_in_a_record_block_saves_and_loads
    program = built_program(:compiled) do
      hearts = 3
      files = save_data(:file) { keep hearts }
      shown = 0
      files[0].load
      game_loop do
        hearts += 1 if pressed(:b)
        files[0].save if pressed(:a)
        files[0].load if pressed(:start)
        shown = files[0].peek(:hearts)
      end
    end

    assert_saves_and_loads(program, :hearts)
  end

  # The line goes on into a method of the same file before Ruby comes back to the game block: the place is read in the
  # frame that called `keep`, not the method's.
  def test_a_keep_followed_by_a_call_on_its_line_reads_the_callers_place
    program = built_program(:compiled) do
      hearts = 3
      files = save_data(:file)
      SavedNumbersSetup.handed_back(files.keep(hearts))
      shown = 0
      files[0].load
      game_loop do
        hearts += 1 if pressed(:b)
        files[0].save if pressed(:a)
        files[0].load if pressed(:start)
        shown = files[0].peek(:hearts)
      end
    end

    assert_saves_and_loads(program, :hearts)
  end

  def test_a_field_read_through_a_method_of_one_line_saves_and_loads
    program = built_program(:compiled) do
      files = save_data(:file)
      holder = SavedNumbersHolder.new(SavedNumbersPart.new)
      files.keep holder.hearts
      shown = 0
      files[0].load
      game_loop do
        holder.hearts += 1 if pressed(:b)
        files[0].save if pressed(:a)
        files[0].load if pressed(:start)
        shown = files[0].peek(holder.hearts)
      end
    end

    assert_saves_and_loads(program, :holder_part_hearts)
  end

  # Nothing but a load changes the hearts here, and the game reads them each pass: what it reads is
  # the number the load put back, not the 3 setup left.
  def test_a_number_only_a_load_changes_is_read_as_the_load_left_it
    store = SaveImage.new
    saver = built_program(:compiled) do
      hearts = 8
      files = save_data(:file) { keep hearts }
      game_loop { files[0].save if pressed(:a) }
    end
    play(saver, store, { 2 => :a }, frames: 4)
    loader = built_program(:compiled) do
      hearts = 3
      files = save_data(:file) { keep hearts }
      shown = 0
      files[0].load
      game_loop { shown = hearts }
    end

    assert_equal 8, play(loader, store, {}, frames: 2)[:shown]
  end

  # The record keeps the place, and the game starts from what setup left in it when setup ends.
  def test_a_number_setup_changes_after_the_keep_starts_from_what_setup_left
    program = built_program(:compiled) do
      hearts = 3
      files = save_data(:file) { keep hearts }
      hearts = 7
      files.reset
      shown = 0
      game_loop do
        hearts += 1 if pressed(:b)
        files.reset if pressed(:a)
        shown = hearts
      end
    end

    assert_equal [8, 7], [play(program, SaveImage.new, { 2 => :b }, frames: 3)[:shown], play(program, SaveImage.new, { 2 => :b, 4 => :a }, frames: 5)[:shown]]
  end

  # Two places on one line, and a `var` line's number between them, are kept in the order written.
  def test_numbers_and_a_var_line_on_one_line_are_kept_in_their_order
    program = built_program(:compiled) do
      stats = SavedNumbersStats.new(3)
      lives = 2
      level = var :level, 1
      files = save_data(:file)
      files.keep stats.hearts, level, lives
      game_loop do
        if pressed(:b)
          stats.hearts = 9
          level = 4
          lives = 6
        end
        files[0].save if pressed(:a)
        if pressed(:start)
          stats.hearts = 0
          level = 0
          lives = 0
          files[0].load
        end
      end
    end

    played = play(program, SaveImage.new, { 2 => :b, 4 => :a, 6 => :start }, frames: 8)
    assert_equal [9, 4, 6], %i[stats_hearts level lives].map { |name| played[name] }
    record = program.walk.find { |node| node.kind == :save_memory }.records.first
    assert_equal %i[stats_hearts level lives], record.last.map { |item| item[1] }
  end

  # The `*`s hand over `var` lines' numbers, and the plain number after them is the one written last.
  def test_a_number_after_two_splats_of_var_lines_is_kept
    program = built_program(:compiled) do
      stats = SavedNumbersStats.new(3)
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

    record = program.walk.find { |node| node.kind == :save_memory }.records.first
    assert_equal %i[a b c stats_hearts], record.last.map { |item| item[1] }
    assert_equal 9, play(program, SaveImage.new, { 2 => :b, 4 => :a, 6 => :start }, frames: 8)[:stats_hearts]
  end

  def test_a_number_worked_out_from_others_is_refused
    refused("hearts + 1", /save_data :file was asked to keep 4\. A record keeps the game's own state/, on: :compiled) do
      hearts = 3
      files = save_data(:file)
      files.keep hearts + 1
      game_loop { hearts += 1 }
    end
  end

  def test_a_number_handed_by_a_splat_is_refused
    refused("*numbers", /`keep` given a number by `\*`/, on: :compiled) do
      numbers = [3, 4]
      files = save_data(:file)
      files.keep(*numbers)
      game_loop { files[0].save }
    end
  end

  def test_two_calls_of_keep_on_one_line_are_refused
    refused("two keeps", /Two calls of `keep` on one line/, on: :compiled) do
      hearts = 3
      lives = 2
      files = save_data(:file)
      files.keep(hearts) && files.keep(lives)
      game_loop { hearts += lives }
    end
  end

  # Per-frame code hands `keep` the number as it is: no place of setup's, read before any line runs.
  def test_a_plain_number_kept_in_per_frame_code_is_refused
    refused("keep in a func", /save_data :file was asked to keep 3/, on: :compiled) do
      files = save_data(:file)
      func(:start_level) { files.keep 3 }
      game_loop { call :start_level }
    end
    refused("keep of a local in the loop", /save_data :file was asked to keep 3/, on: :compiled) do
      hearts = 3
      files = save_data(:file)
      game_loop { files.keep hearts }
    end
  end

  def test_a_peek_at_a_number_no_record_keeps_is_refused
    refused("peek(3)", /peek .*was given 3/, on: :compiled) do
      hearts = 3
      files = save_data(:file) { keep hearts }
      shown = 0
      game_loop { shown = files[0].peek(3) }
    end
  end
end
