# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A board looked over a square at a time: a long method, handed each square's number in turn.
class CopiedBoard
  attr_reader :moves, :total

  def initialize
    @cells = Array.new(45) { |i| (i % 3) % 2 }
    @can = Array.new(4, 0)
    @moves = 0
    @total = 0
  end

  # Moves a piece, so that no pass looks over the same board as the one before.
  def stir(turn)
    @cells[turn % 45] = (turn % 3)
  end

  def look_at(square)
    piece = @cells[square]
    best = 0
    4.times { |way| @can[way] = 0 }
    if square + 4 < 45
      neighbor = @cells[square + 4]
      if neighbor == 0
        @can[0] = 1
        best = 1
      elsif neighbor != piece
        @can[0] = 2
        best = 2
      end
    end
    if square + 5 < 45
      neighbor = @cells[square + 5]
      if neighbor == 0
        @can[1] = 1
        best = 1
      elsif neighbor != piece
        @can[1] = 2
        best = 2
      end
    end
    if square - 4 >= 0
      neighbor = @cells[square - 4]
      if neighbor == 0
        @can[2] = 1
        best = 1
      elsif neighbor != piece
        @can[2] = 2
        best = 2
      end
    end
    if square - 5 >= 0
      neighbor = @cells[square - 5]
      if neighbor == 0
        @can[3] = 1
        best = 1
      elsif neighbor != piece
        @can[3] = 2
        best = 2
      end
    end
    @total += @can[0] + @can[1] + @can[2] + @can[3] + best + square
    @total &= 0xFFFF
    @moves += 1 if best == 1
    6.times do |way|
      @total += 3 if @total > 900 + way
      @total -= 1 if @moves > @total
      @moves += 2 if best > way
      @moves &= 0x7FF
    end
    best
  end

  # A number worked out in Ruby from the square's, with a Float and past 32 bits.
  def weigh(square)
    piece = @cells[square]
    far = (square * 0.7).to_i
    big = (square * 100_000 * 100_000) % 97
    low = (1 << (square % 40)) % 101
    @total += far + big + low + piece
    @total += @cells[far % 45] if piece == 0
    @total += @cells[(square + 7) % 45] if piece == 1
    @total += @cells[(square + 11) % 45] if piece == 2
    @total &= 0xFFFF
    32.times do |way|
      @total += way if @total > 900 + way
      @total &= 0x7FFF
    end
  end
end

# A long method that asks another long method about each square, and reads its answer.
class CopiedAsker
  attr_reader :found

  def initialize(board)
    @board = board
    @found = 0
  end

  def ask(square)
    best = @board.look_at(square)
    60.times { @found += 1; @found &= 0x7FF }
    @found += best + square
  end
end

# A short method handed each number: its copies are many, and each is small.
class CopiedTally
  attr_reader :total

  def initialize = @total = 0

  def tally(square)
    40.times { @total += 1 }
    @total += square
    @total &= 0xFFFF
  end
end

# A long method of numbers alone, which a timer's `on_tick` block can run.
class CopiedSums
  attr_reader :total

  def initialize = @total = 0

  def take_in(number)
    60.times { @total += 1; @total &= 0x7FF }
    @total += number
  end
end

# A long method that draws for the player at this machine alone.
class CopiedMarker
  attr_reader :sum

  def initialize(game)
    @game = game
    @sum = 0
  end

  def show(square)
    60.times { @sum += 1; @sum &= 0x7FF }
    @sum += square
    @game.drawing_for_local_player { |me| @game.draw_rect_at(@sum & 63, 20, 2, 2, :red) if me == 1 }
  end
end

# Long methods whose copies differ in more than a number: a picture, a fraction, the list read.
class CopiedKinds
  attr_reader :total

  def initialize(game)
    @game = game
    @total = 0
    @small = Array.new(64) { |i| i % 3 }
    @large = Array.new(64) { |i| 1000 + i }
  end

  def stamp(square)
    60.times { @total += 1; @total &= 0x7FF }
    @total += square
    @game.blit((square.even? ? :copied_red : :copied_blue), (square.even? ? 0 : 3), 0)
  end

  def drift(square, step)
    place = step
    60.times { @total += 1; @total &= 0x7FF }
    place += @total % 4
    @total += (place * 2).to_i + square
    @total &= 0xFFF
  end

  def pick(square)
    list = square.even? ? @small : @large
    held = list[square]
    list[square] = (held + 1) & 1023
    60.times { @total += 1; @total &= 0x7FF }
    @total += held + square
    @total &= 0xFFF
  end
end

# The routines a method is built into, one for each number it was handed, made one (IR::CopiedRoutines).
class TestCopiedRoutines < Minitest::Test
  include RubyAnswers

  def test_a_method_handed_each_squares_number_is_one_routine_named_for_the_method
    program = built_program(:compiled, &looking_at_each_square)

    assert_equal %w[CopiedBoard_look_at], routines(program, "look_at").map { |routine| routine.name.to_s }
  end

  def test_the_numbers_handed_over_are_listed_among_the_hidden_variables
    rom = VBlank.build("COPIED", console: :gba, out: StringIO.new, err: StringIO.new, &looking_at_each_square)

    assert_includes rom.hidden_variables.map(&:why), :handed
  end

  def test_many_calls_of_a_short_method_keep_their_numbers_written_in
    program = built_program(:compiled) do
      tally = CopiedTally.new
      t = 0
      game_loop do
        64.times { |i| tally.tally(i) }
        t = tally.total
      end
    end

    assert_equal 64, routines(program, "tally", of: "CopiedTally").size
  end

  # A handler can run between any two lines of the game, and so between a number and its call.
  def test_a_method_a_timers_handler_runs_is_left_as_copies
    program = built_program(:compiled) do
      sums = CopiedSums.new
      t = 0
      timer(:beat, per_second: 2).on_tick { 31.times { |i| sums.take_in(i) } }
      game_loop { t = sums.total }
    end

    assert_equal 31, routines(program, "take_in", of: "CopiedSums").size
  end

  def test_copies_that_draw_two_pictures_are_two_routines
    game = proc do
      screen :bitmap
      image(:copied_red, "#" => :red) { "#" }
      image(:copied_blue, "#" => :blue) { "#" }
      kinds = CopiedKinds.new(self)
      game_loop { 64.times { |i| kinds.stamp(i) } }
    end

    names = routines(built_program(:compiled, &game), "stamp", of: "CopiedKinds").map { |routine| routine.name.to_s }
    screen = played_game(2, &game).screen

    assert_equal %w[CopiedKinds_stamp CopiedKinds_stamp_shape2], names.sort
    assert_equal [VBlank::Graphics::Color.resolve(:red), VBlank::Graphics::Color.resolve(:blue)], [screen.pixel(0, 0), screen.pixel(3, 0)]
  end

  def test_copies_that_hold_a_fraction_and_a_whole_number_are_two_routines
    game = proc do
      kinds = CopiedKinds.new(self)
      t = 0
      game_loop do
        64.times { |i| kinds.drift(i, i.even? ? 0.5 : 1) }
        t = kinds.total
      end
    end

    assert_equal 2, routines(built_program(:compiled, &game), "drift", of: "CopiedKinds").size
    agrees("a fraction and a whole step", reads: %i[t], passes: 3, on: COMPILER, &game)
  end

  def test_copies_that_read_lists_of_two_widths_are_two_routines
    game = proc do
      kinds = CopiedKinds.new(self)
      t = 0
      game_loop do
        64.times { |i| kinds.pick(i) }
        t = kinds.total
      end
    end

    assert_equal 2, routines(built_program(:compiled, &game), "pick", of: "CopiedKinds").size
    agrees("a byte list and a wider one", reads: %i[t], passes: 3, on: COMPILER, &game)
  end

  def test_the_one_routine_answers_as_ruby_does
    agrees("31 squares looked at", reads: %i[m t], passes: 4, on: COMPILER, &looking_at_each_square)
  end

  # The builder knows each view by its own line, and looks for a player number outside them once the
  # copies are one routine.
  def test_a_view_in_a_method_made_one_routine_builds_for_a_computer
    game = proc do
      screen :bitmap
      marker = CopiedMarker.new(self)
      t = 0
      game_loop do
        40.times { |i| marker.show(i) }
        t = marker.sum
      end
    end

    for_computer = VBlank::Cartridge::Options.new(for_computer: true)
    program = VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game), options: for_computer).program

    assert_equal 1, routines(program, "show", of: "CopiedMarker").size
  end

  def test_each_number_keeps_a_routine_with_the_shortcut_off
    off = VBlank::RubyCompiler::Shortcuts.without(:copied_routines_merged)

    program = built_program(:compiled, shortcuts: off, &looking_at_each_square)

    assert_equal 31, routines(program, "look_at").size
  end

  # What each call hands back is added up after it, and is the next call's to overwrite.
  def test_an_answer_of_each_call_reaches_the_caller
    game = proc do
      board = CopiedBoard.new
      found = turn = 0
      game_loop do
        turn += 1
        board.stir(turn)
        31.times { |i| found += board.look_at(i + 5) * (i + 1) }
        found &= 0xFFFF
      end
    end

    assert_equal 1, routines(built_program(:compiled, &game), "look_at").size
    agrees("each square's answer, weighed", reads: %i[found], passes: 4, on: COMPILER, &game)
  end

  # Each copy of the caller was built with a copy of the callee of its own, and reads that copy's
  # answer from a variable of its own.
  def test_a_method_that_reads_the_answer_of_a_copied_method_is_one_routine_too
    game = proc do
      board = CopiedBoard.new
      asker = CopiedAsker.new(board)
      found = turn = 0
      game_loop do
        turn += 1
        board.stir(turn)
        31.times { |i| asker.ask(i + 5) }
        found = asker.found
      end
    end
    program = built_program(:compiled, &game)

    assert_equal %w[CopiedBoard_look_at], routines(program, "look_at").map { |routine| routine.name.to_s }
    assert_equal %w[CopiedAsker_ask], routines(program, "ask", of: "CopiedAsker").map { |routine| routine.name.to_s }
    agrees("each square asked about", reads: %i[found], passes: 4, on: COMPILER, &game)
  end

  def test_numbers_worked_out_from_the_squares_number_stay_rubys
    game = proc do
      board = CopiedBoard.new
      t = turn = 0
      game_loop do
        turn += 1
        board.stir(turn)
        40.times { |i| board.weigh(i) }
        t = board.total
      end
    end

    assert_equal %w[CopiedBoard_weigh], routines(built_program(:compiled, &game), "weigh").map { |routine| routine.name.to_s }
    agrees("a Float step, a long product and a long shift of each square", reads: %i[t], passes: 4, on: COMPILER, &game)
  end

  def test_a_few_calls_of_a_method_keep_their_numbers_written_in
    program = built_program(:compiled) do
      board = CopiedBoard.new
      t = 0
      game_loop do
        2.times { |i| board.look_at(i) }
        t = board.total
      end
    end

    assert_equal 2, routines(program, "look_at").size
  end

  private

  def routines(program, method, of: "CopiedBoard")
    program.walk.select { |node| node.kind == :func && node.name.to_s.match?(/\A#{of}_#{method}(_|\z)/) }
  end

  def looking_at_each_square
    proc do
      board = CopiedBoard.new
      m = t = turn = 0
      game_loop do
        turn += 1
        board.stir(turn)
        31.times { |i| board.look_at(i + 5) }
        m = board.moves
        t = board.total
      end
    end
  end
end
