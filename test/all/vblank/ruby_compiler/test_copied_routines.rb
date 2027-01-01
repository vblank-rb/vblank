# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Work that makes a pass long, so that a few calls more or less in it do not show: a loop of many
# rounds, which the build takes to run on half the passes. It never does, so no test waits for it.
class CopiedPassWork
  def initialize = @sum = 0

  def work(turn)
    return unless turn < 0

    60_000.times do |i|
      @sum += i
      @sum &= 0xFF
    end
  end
end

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

# Work done a step at a time until it has caught up with the turn, so once on nearly every pass. A
# build cannot tell the loop from one that goes round often.
class CopiedCatchUp
  def initialize = @done = @sum = 0

  def catch_up(turn)
    while @done < turn
      @done += 1
      20.times { |i| @sum = (@sum + i) & 0xFF }
    end
  end
end

# Counts the squares of a kind, which it is handed: the number is read in every round of a loop, as
# many as the board has squares, or as are in use.
class CopiedCounter
  attr_reader :lead

  def initialize
    @squares = Array.new(360) { |i| i % 3 }
    @used = 340
    @lead = @moves = 0
  end

  # The two loops make the pass longer to a build, which cannot know how seldom they run.
  def move(again)
    @moves = (@moves + 1) % 360
    @squares[@moves] = (@squares[@moves] + 1) % 3
    @used = 300 + (@moves % 60)
    return unless again

    360.times { |i| @squares[i] = 0 }
    360.times { |i| @squares[i] += i % 5 }
  end

  # Counts the squares, all of them or the ones in use, in enough lines that one routine is the
  # smaller program.
  def count(kind, all: true)
    found = 0
    if all
      360.times { |i| found += 1 if @squares[i] == kind }
    else
      @used.times { |i| found += 1 if @squares[i] == kind }
    end
    ends = 0
    ends += 1 if @squares[0] == 0
    ends += 1 if @squares[11] == 0
    ends += 1 if @squares[108] == 0
    ends += 1 if @squares[299] == 0
    found += 3 if ends == 4
    found += 2 if ends == 3
    found += 1 if ends == 2
    @lead = kind if found > 32
    @lead = 0 if found < 8 && @lead == kind
    found
  end
end

# Looks for the place where the squares add up to a number that it is handed, and asks about the
# number at the top of each round.
class CopiedSearch
  attr_reader :found

  def initialize
    @squares = Array.new(60) { |i| i % 7 }
    @found = @turn = 0
  end

  def search(number)
    @turn = (@turn + 1) % 60
    @squares[@turn] = (@squares[@turn] + 1) % 7
    at = sum = 0
    while sum + @turn < number
      sum += @squares[at % 60]
      at += 1
    end
    @found += 1 if @squares[at % 60] == 0
    @found += 2 if @squares[at % 60] == 1 && @found == 77
    @found += at
    @found &= 0xFFF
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

# Walkers that each draw a number as they step: a long method with a `rand` in it.
class CopiedWalkers
  attr_reader :far

  def initialize
    @at = Array.new(16, 0)
    @far = 0
  end

  def step(walker)
    @at[walker] += 1 if rand(4) > 1
    @far += @at[walker]
    6.times do |way|
      @far -= 3 if @far > 900 + way
      @far += 1 if @at[walker] > way
      @far &= 0x7FF
    end
  end
end

# Squares ranked and counted: a method that answers with an early `return`, and methods that ask
# it. None is handed a number, so the copies of each are alike line for line.
class CopiedRanks
  attr_reader :total

  def initialize
    @marks = Array.new(16) { |i| i % 5 }
    @square = 0
    @total = 0
  end

  def stir(turn) = @marks[turn % 16] = turn % 5

  def rank
    return 4 if @marks[@square] > 3
    return 2 if @marks[@square] == 2

    6.times do |way|
      @total += 1 if @marks[@square] > way
      @total &= 0x7FF
    end
    1
  end

  def count
    @square = (@square + 1) & 15
    worth = rank
    6.times do |way|
      @total += worth if @total > way
      @total &= 0x7FF
    end
  end

  # Reads an answer after another call has been made.
  def compare
    @square = (@square + 1) & 15
    mine = rank
    @square = (@square + 3) & 15
    theirs = rank
    6.times do |way|
      @total += mine - theirs if mine > way
      @total &= 0x7FF
    end
  end

  # Adds to an answer in a loop that asks again.
  def climb
    @square = (@square + 1) & 15
    best = rank
    3.times do
      @square = (@square + 5) & 15
      best += rank if best < 9
    end
    6.times do |way|
      @total += best if best > way
      @total &= 0x7FF
    end
  end
end

# The routines a method is built into, one for each number it was handed, made one where the game
# gets smaller by much more than a pass gets longer (IR::CopiedRoutines).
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

  # The same calls, with nothing else in the pass. Most of the pass goes to them, and most of the
  # program is their copies.
  def test_copies_that_are_most_of_the_program_are_one_routine_though_most_of_a_pass_goes_to_them
    program = built_program(:compiled) do
      board = CopiedBoard.new
      t = turn = 0
      game_loop do
        turn += 1
        board.stir(turn)
        31.times { |i| board.look_at(i + 5) }
        t = board.total
      end
    end

    assert_equal 1, routines(program, "look_at").size
  end

  def test_copies_that_read_their_number_in_every_round_of_a_loop_keep_it_written_in
    program = built_program(:compiled, &counting_two_kinds(all: true))

    assert_equal 2, routines(program, "count", of: "CopiedCounter").size
  end

  def test_so_do_copies_whose_loop_goes_as_many_rounds_as_a_variable_says
    program = built_program(:compiled, &counting_two_kinds(all: false))

    assert_equal 2, routines(program, "count", of: "CopiedCounter").size
  end

  # A `while` asks its test at the top of each round, so a number read there is read that often.
  def test_so_do_copies_whose_loop_asks_about_the_number_each_round
    program = built_program(:compiled) do
      looker = CopiedSearch.new
      found = 0
      game_loop do
        [30, 41, 42, 43, 44, 35, 36, 37].each { |number| looker.search(number) }
        found = looker.found
      end
    end

    assert_equal 8, routines(program, "search", of: "CopiedSearch").size
  end

  # The number a loop counts with is set at the top of each round before anything reads it, and the
  # count of squares on the method's first line, so neither is copied into the one routine before a
  # call of it. Only the answer is copied out.
  def test_no_number_is_copied_into_a_method_that_sets_it_before_it_reads_it
    game = proc do
      counter = CopiedCounter.new
      first = second = 0
      game_loop do
        counter.move(pressed(:start))
        first = counter.count(1)
        counter.move(false)
        second = counter.count(1)
      end
    end
    program = built_program(:compiled, &game)
    copies = program.walk.select { |node| node.kind == :set && node.value.is_a?(VBlank::IR::Node) && node.value.kind == :var_ref }

    assert_equal 1, routines(program, "count", of: "CopiedCounter").size
    assert_empty(copies.select { |copy| copy.var.start_with?("__handed_") })
    assert_equal 2, copies.count { |copy| copy.value.name.start_with?("__handed_") }
    agrees("squares counted twice a pass", reads: %i[first second], passes: 4, on: COMPILER, &game)
  end

  # A menu that got slower would show, however long a pass of the level beside it is.
  def test_copies_that_a_short_state_runs_are_weighed_with_that_state_alone
    program = built_program(:compiled) do
      counter = CopiedCounter.new
      work = CopiedPassWork.new
      state = turn = black = white = 0
      game_loop do
        turn += 1
        case state
        when 0 then work.work(turn)
        when 1
          counter.move(false)
          black = counter.count(1)
          white = counter.count(2)
        end
        state = pressed(:a) ? 1 : 0
      end
    end

    assert_equal 2, routines(program, "count", of: "CopiedCounter").size
  end

  # Each round of a loop over the squares reads the number that the method was handed.
  private def counting_two_kinds(all:)
    proc do
      counter = CopiedCounter.new
      black = white = 0
      game_loop do
        counter.move(pressed(:start))
        black = counter.count(1, all: all)
        white = counter.count(2, all: all)
      end
    end
  end

  def test_a_short_method_called_a_few_times_in_a_long_pass_is_one_routine
    game = proc do
      tally = CopiedTally.new
      work = CopiedPassWork.new
      t = turn = 0
      game_loop do
        turn += 1
        work.work(turn)
        12.times { |i| tally.tally(i) }
        t = tally.total
      end
    end

    assert_equal %w[CopiedTally_tally], routines(built_program(:compiled, &game), "tally", of: "CopiedTally").map { |each| each.name.to_s }
    agrees("12 numbers added up", reads: %i[t], passes: 4, on: COMPILER, &game)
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
      work = CopiedPassWork.new
      turn = 0
      game_loop do
        turn += 1
        work.work(turn)
        64.times { |i| kinds.stamp(i) }
      end
    end

    names = routines(built_program(:compiled, &game), "stamp", of: "CopiedKinds").map { |routine| routine.name.to_s }
    screen = played_game(2, &game).screen

    assert_equal %w[CopiedKinds_stamp CopiedKinds_stamp_shape2], names.sort
    assert_equal [VBlank::Graphics::Color.resolve(:red), VBlank::Graphics::Color.resolve(:blue)], [screen.pixel(0, 0), screen.pixel(3, 0)]
  end

  def test_copies_that_hold_a_fraction_and_a_whole_number_are_two_routines
    game = proc do
      kinds = CopiedKinds.new(self)
      work = CopiedPassWork.new
      t = turn = 0
      game_loop do
        turn += 1
        work.work(turn)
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
      work = CopiedPassWork.new
      t = turn = 0
      game_loop do
        turn += 1
        work.work(turn)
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
      work = CopiedPassWork.new
      t = turn = 0
      game_loop do
        turn += 1
        work.work(turn)
        40.times { |i| marker.show(i) }
        t = marker.sum
      end
    end

    for_computer = VBlank::Cartridge::Options.new(for_computer: true)
    program = VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game), options: for_computer).program

    assert_equal 1, routines(program, "show", of: "CopiedMarker").size
  end

  def test_copies_of_a_method_that_answers_are_one_routine_and_so_are_the_ones_that_ask_it
    program = built_program(:compiled, &ranking(:count, long_pass: false))

    assert_equal %w[CopiedRanks_rank], routines(program, "rank", of: "CopiedRanks").map { |routine| routine.name.to_s }
    assert_equal %w[CopiedRanks_count], routines(program, "count", of: "CopiedRanks").map { |routine| routine.name.to_s }
  end

  def test_the_one_routine_that_answers_early_agrees_with_ruby
    agrees("each square's rank, counted", reads: %i[total], passes: 5, on: COMPILER, &ranking(:count, long_pass: false))
  end

  def test_an_answer_read_after_another_call_of_the_routine_is_still_right
    agrees("two squares compared", reads: %i[total], passes: 5, on: COMPILER, &ranking(:compare, long_pass: true))
  end

  def test_an_answer_added_to_in_a_loop_that_asks_again_is_still_right
    agrees("the best square found", reads: %i[total], passes: 5, on: COMPILER, &ranking(:climb, long_pass: true))
  end

  private def ranking(method, long_pass:)
    proc do
      ranks = CopiedRanks.new
      work = CopiedPassWork.new
      total = turn = 0
      game_loop do
        turn += 1
        work.work(turn) if long_pass
        ranks.stir(turn)
        case method
        when :count then 12.times { ranks.count }
        when :compare then 12.times { ranks.compare }
        when :climb then 12.times { ranks.climb }
        end
        total = ranks.total
      end
    end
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
      work = CopiedPassWork.new
      found = turn = 0
      game_loop do
        turn += 1
        board.stir(turn)
        work.work(turn)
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
      work = CopiedPassWork.new
      found = turn = 0
      game_loop do
        turn += 1
        board.stir(turn)
        work.work(turn)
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
      work = CopiedPassWork.new
      t = turn = 0
      game_loop do
        turn += 1
        board.stir(turn)
        work.work(turn)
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

  # The pass is long enough for a merge only if the loop is taken to go round often.
  def test_a_loop_that_catches_up_with_the_turn_is_no_reason_for_a_merge
    program = built_program(:compiled) do
      board = CopiedBoard.new
      work = CopiedCatchUp.new
      t = turn = 0
      game_loop do
        turn += 1
        work.catch_up(turn)
        2.times { |i| board.look_at(i) }
        t = board.total
      end
    end

    assert_equal 2, routines(program, "look_at").size
  end

  def test_copies_of_a_method_that_draws_a_number_are_one_routine
    program = built_program(:compiled, &walking)

    assert_equal 1, routines(program, "step", of: "CopiedWalkers").size
  end

  def test_the_one_routine_that_draws_a_number_draws_what_its_copies_drew
    off = VBlank::RubyCompiler::Shortcuts.without(:copied_routines_merged)
    merged = game_player.run(built_program(:compiled, &walking), frames: 6)
    apart = game_player.run(built_program(:compiled, shortcuts: off, &walking), frames: 6)

    assert_operator apart[:far], :>, 0
    assert_equal apart[:far], merged[:far]
  end

  private def walking
    proc do
      walkers = CopiedWalkers.new
      work = CopiedPassWork.new
      far = turn = 0
      game_loop do
        turn += 1
        work.work(turn)
        16.times { |walker| walkers.step(walker) }
        far = walkers.far
      end
    end
  end

  private

  def routines(program, method, of: "CopiedBoard")
    program.walk.select { |node| node.kind == :func && node.name.to_s.match?(/\A#{of}_#{method}(_|\z)/) }
  end

  def looking_at_each_square
    proc do
      board = CopiedBoard.new
      work = CopiedPassWork.new
      m = t = turn = 0
      game_loop do
        turn += 1
        board.stir(turn)
        work.work(turn)
        31.times { |i| board.look_at(i + 5) }
        m = board.moves
        t = board.total
      end
    end
  end
end
