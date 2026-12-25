# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `i = @n % 4` and `@way = (@way + 1) % 4` are places inside an Array of four wherever they are
# read, since every line that sets them shows it. So the build warns of no nil there. A variable
# that any line writes some other way, or that starts past the end, keeps the warning.
class TestArrayReadsAtBoundedVariables < Minitest::Test
  include RubyAnswers

  # A builder reduced to what works the bounds out, given the program's lines and the names a build
  # asked about. It counts the values it is asked a bound of, and gives up past +most_visits+.
  class BoundsAsked
    include VBlank::RubyCompiler::PerFrameVerbs
    include VBlank::RubyCompiler::BoundedNames

    attr_reader :visits, :found

    def initialize(lines, asked, most_visits: 1_000, known_as: {})
      @program = VBlank::IR::Build.program(*lines)
      @boot_inits = []
      @ruby_compiler_places = self
      @ruby_compiler_places_below = {}
      @ruby_compiler_built_writes = {}
      @ruby_compiler_bounds_asked = asked
      @ruby_compiler_hidden_sites = known_as
      @most_visits = most_visits
      @visits = 0
      @found = []
    end

    def number_below(node)
      @visits += 1
      raise "more than #{@most_visits} values asked for a bound" if @visits > @most_visits

      super
    end

    def bounded_names = {}
    def known?(_fact) = false
    def note_found(fact) = @found << fact

    # Each name found to be below a number, with the number.
    def bounds
      complete_bounded_names
      @found.to_h { |fact| [fact.name, fact.below] }
    end
  end

  # A part whose methods each keep one local across a line that writes what it was worked out from.
  class LocalsOfTwoMethods
    attr_reader :sum, :turn

    def initialize
      @items = [3, 1, 4, 1]
      @turn = @sum = 0
    end

    def read_an_item
      at = @turn % 4
      @turn += 1
      @items[at] = @turn & 7
      @sum = (@sum + @items[at]) & 0xFFF
    end

    def add_a_large_number
      large = @turn * 300
      @turn += 1
      @sum = (@sum + large) & 0xFFF
    end
  end

  # A part that asks of one button of four, at a place it works out in several ways.
  class Buttons
    def initialize(game, way = 0)
      @game = game
      @way = way
      @turns = 0
    end

    # Buttons every console has that can all be held at once: a Game Boy reads left and right
    # together as neither, and a Genesis pad has no Select.
    def ask_at_a_remainder
      @turns += 1
      at = @turns % 4
      @game.draw_rect_at at, 8, 1, 1, :white if @game.held(%i[a b start up][at])
    end

    def ask_at_a_field_that_wraps
      @way = (@way + 1) % 4
      at = @way
      @game.draw_rect_at at, 16, 1, 1, :white if @game.held(%i[a b start up][at])
    end

    def ask_at_a_number_of_five
      @turns += 1
      @game.draw_rect_at 0, 24, 1, 1, :white if @game.held(%i[a b right left][@turns % 5])
      at = @turns % 5
      @game.draw_rect_at 1, 24, 1, 1, :white if @game.held(%i[a b right left][at])
    end

    def ask_at_a_field_a_step_also_moves
      @way = (@way + 1) % 4
      @way += 1 if @game.held(:start)
      @game.draw_rect_at 0, 32, 1, 1, :white if @game.held(%i[a b right left][@way])
    end

    # A count with nothing to hold it.
    def ask_at_a_count
      @turns += 1
      @game.draw_rect_at 0, 56, 1, 1, :white if @game.held(%i[a b right left][@turns])
    end

    # Read before the first line that wraps it.
    def ask_before_the_wrap
      @game.draw_rect_at 0, 40, 1, 1, :white if @game.held(%i[a b right left][@way])
      @way = (@way + 1) % 4
    end
  end

  private def warnings_of(&game)
    evaluated = VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game))
    findings = VBlank::IR::ProgramChecks.findings_for!(evaluated.program, checks: evaluated.checks)
    assert_empty findings.errors.map(&:message)
    findings.warnings.map(&:message)
  end

  private def asking(method, way = 0)
    proc do
      screen :bitmap
      buttons = Buttons.new(self, way)
      game_loop do
        clear_screen :black
        case method
        when :remainder then buttons.ask_at_a_remainder
        when :wrapped then buttons.ask_at_a_field_that_wraps
        when :five then buttons.ask_at_a_number_of_five
        when :stepped then buttons.ask_at_a_field_a_step_also_moves
        when :before then buttons.ask_before_the_wrap
        when :count then buttons.ask_at_a_count
        end
      end
    end
  end

  # Counts the pieces that can jump, on a board where no place is a nil.
  class Board
    NEXT = Array.new(36) { |n| (n % 5).zero? ? 8 : (n * 3) % 8 }.freeze
    GOES = [0, 0, 1, 1, 1, 1, 0, 0, 1, 1, 1, 1].freeze
    SIDE = [0, 1, 2, 3].freeze

    def initialize
      @board = Array.new(8, 0) << 3
      @turns = 0
    end

    def turn
      @turns += 1
      @board[@turns & 7] = @turns % 3
    end

    def jump?(square, way)
      piece = @board[square]
      return false if GOES[(piece * 4) + way] == 0 # rubocop:disable Style/NumericPredicate

      over = NEXT[(square * 4) + way]
      return false if SIDE[@board[over]] != 3 - SIDE[piece]

      @board[NEXT[(over * 4) + way]] == 0 # rubocop:disable Style/NumericPredicate
    end

    def jump_from?(square) = jump?(square, 0) || jump?(square, 1) || jump?(square, 2) || jump?(square, 3)
  end

  # A bound leaves a check out of the next build, with the variables the check used. The bounds of
  # the variables after it are still known by then, so they are not found again one build at a time.
  def test_a_check_left_out_keeps_the_bounds_of_the_variables_after_it
    Thread.current[:builds] = 0
    warnings_of do
      Thread.current[:builds] += 1
      screen :bitmap
      board = Board.new
      game_loop do
        clear_screen :black
        board.turn
        8.times { |square| draw_rect_at square, 8, 1, 1, :white if board.jump_from?(square) }
      end
    end

    assert_operator Thread.current[:builds], :<=, 3
  end

  # Asks two ways from a square, in a test whose right side is walked once where the build knows the
  # places it reads and twice where it does not. The line that moves @late is met a build after the
  # rest, so there is a build that knows every bound and still has something to find.
  class Steps
    NEXT = Array.new(33 * 4) { |i| (i * 7) % 33 }.freeze
    SIDE = [0, 1, 2, 1, 2].freeze

    attr_reader :found

    def initialize
      @cells = Array.new(33) { |i| i % 5 }
      @found = 0
      @late = 0
    end

    def clear?(square, way)
      over = NEXT[(square * 4) + way]
      return false if @cells[over] == 2
      return false if SIDE[@cells[over]] != 3 - SIDE[@cells[square]]

      @cells[NEXT[(over * 4) + way]] == 0 # rubocop:disable Style/NumericPredicate
    end

    def look(square)
      @late += 1 if @found > 3
      @found += 1 if clear?(square, 1) || clear?(square, 3)
    end
  end

  # What the build knows of `over` in the second call is about the `over` of the walk that stays,
  # not the one of the walk that was taken back, in every build.
  def test_a_walk_taken_back_does_not_give_its_bounds_to_other_variables
    Thread.current[:builds] = 0
    warnings_of do
      Thread.current[:builds] += 1
      screen :bitmap
      steps = Steps.new
      turn = 0
      game_loop do
        steps.look(turn)
        turn = (turn + 1) % 32
        clear_screen :black
        draw_rect_at steps.found % 200, 8, 1, 1, :white
      end
    end

    assert_operator Thread.current[:builds], :<=, 4
  end

  # Reads a table at a sum of two numbers the method is handed, neither known to have a bound yet.
  class Pair
    ROWS = Array.new(32) { |n| n % 8 }.freeze

    attr_reader :total

    def initialize
      @total = 0
    end

    def add(square, way)
      @total += ROWS[(square * 4) + way]
    end
  end

  # Each method's local has a variable that no other local is kept in, so what bounds one is not
  # lost to the other, and its reads test nothing.
  def test_a_local_keeps_its_bound_beside_another_methods_local
    game = proc do
      part = LocalsOfTwoMethods.new
      sum = 0
      game_loop do
        part.add_a_large_number
        part.read_an_item
        part.add_a_large_number
        part.read_an_item
        sum = part.sum
      end
    end

    assert_empty(built_program(:compiled, &game).walk.select { |node| node.kind == :stop })
    agrees("an item read between sums of a large number", reads: %i[sum], passes: 8, on: COMPILER, &game)
  end

  # The bound of the second is asked for in the same build as the first's.
  def test_both_numbers_of_a_sum_have_their_bounds_found_in_one_build
    Thread.current[:builds] = 0
    warnings_of do
      Thread.current[:builds] += 1
      screen :bitmap
      pair = Pair.new
      turn = 0
      game_loop do
        turn += 1
        pair.add(turn % 8, turn % 3)
        pair.add(turn % 7, turn % 4)
        pair.add(turn % 5, turn % 2)
        clear_screen :black
        draw_rect_at pair.total % 200, 8, 1, 1, :white
      end
    end

    assert_operator Thread.current[:builds], :<=, 2
  end

  def test_a_remainder_and_a_field_that_wraps_are_inside_their_array
    game = proc do
      screen :bitmap
      buttons = Buttons.new(self)
      game_loop do
        clear_screen :black
        buttons.ask_at_a_remainder
        buttons.ask_at_a_field_that_wraps
      end
    end

    assert_empty warnings_of(&game)

    player = game_player.input_each_frame { %i[a b start up] }
    player.run(built_program(:compiled, &game), frames: 6)
    assert_equal 1, (0..3).count { |x| player.screen.pixel(x, 8) != 0 }
    assert_equal 1, (0..3).count { |x| player.screen.pixel(x, 16) != 0 }
  end

  # Eight variables that trade places pair by pair, as a sort by swaps does, so each is set from
  # every other and none has a bound of its own: a mask of one still has. The work is the number
  # of lines, not of the ways from one name to the next.
  def test_variables_that_swap_are_bounded_in_work_that_grows_with_their_lines
    build = VBlank::IR::Build
    names = (0..7).map { |at| :"v#{at}" }
    lines = names.map { |name| build.set(name, build.int(5)) }
    names.combination(2).each do |one, other|
      kept = :"kept_#{one}_#{other}"
      lines.push(build.set(kept, build.var_ref(one)), build.set(one, build.var_ref(other)), build.set(other, build.var_ref(kept)))
    end
    lines.push(build.set(:masked, build.binop(:&, build.var_ref(:v6), build.int(3))))
    asked = BoundsAsked.new(lines, [:masked, *names])

    assert_equal({ masked: 4 }, asked.bounds)
    assert_operator asked.visits, :<=, lines.size * 10
  end

  # `x` is `y & 99`, which by itself is below 100, and `y` is below 4: the bound asked before
  # `y` has one is asked again.
  def test_a_bound_reached_before_one_it_reads_is_worked_out_again
    build = VBlank::IR::Build
    lines = [build.set(:x, build.binop(:&, build.var_ref(:y), build.int(99))), build.set(:y, build.int(3)),
             build.set(:y, build.binop(:%, build.var_ref(:x), build.int(4)))]

    assert_equal({ x: 4, y: 4 }, BoundsAsked.new(lines, %i[x y]).bounds)
  end

  def test_a_remainder_past_the_end_is_still_warned_of
    assert_match(/`held` can be given nil/, warnings_of(&asking(:five)).join)
  end

  def test_a_variable_another_line_moves_is_still_warned_of
    assert_match(/`held` can be given nil/, warnings_of(&asking(:stepped)).join)
  end

  def test_a_count_is_still_warned_of
    assert_match(/`held` can be given nil/, warnings_of(&asking(:count)).join)
  end

  def test_a_variable_that_starts_past_the_end_is_still_warned_of
    assert_match(/`held` can be given nil/, warnings_of(&asking(:before, 4)).join)
  end

  def test_a_variable_that_starts_inside_is_not
    assert_empty warnings_of(&asking(:before, 3))
  end

  def test_a_saved_variable_is_still_warned_of
    game = proc do
      screen :bitmap
      way = save_var :way, 0
      game_loop do
        way = (way + 1) % 4
        draw_rect_at 0, 48, 1, 1, :white if held(%i[a b right left][way])
      end
    end

    assert_match(/`held` can be given nil/, warnings_of(&game).join)
  end

  # Two variables made where the same line is walked twice can be known by one name from build to
  # build. The name has a bound only where both have, and the higher of the two.
  def test_a_name_that_two_variables_share_has_a_bound_that_holds_for_both
    build = VBlank::IR::Build
    of_four = build.set(:one, build.int(3))
    of_six = build.set(:other, build.int(5))
    of_any = build.set(:other, build.var_ref(:unbounded))
    known_as = { one: [:copy, 1], other: [:copy, 1] }

    assert_equal({ [:copy, 1] => 6 }, BoundsAsked.new([of_four, of_six], [:one], known_as: known_as).bounds)
    assert_equal({ [:copy, 1] => 6 }, BoundsAsked.new([of_six, of_four], [:other], known_as: known_as).bounds)
    assert_empty BoundsAsked.new([of_four, of_any], [:one], known_as: known_as).bounds
    assert_empty BoundsAsked.new([of_four, of_any], [:one], known_as: known_as.to_a.reverse.to_h).bounds
  end

  # The build's first round reads the divisor as the 4 setup left, and finds `at` below 4. A round
  # that knows the line below changes it does not, so the bound is asked again and given up.
  def test_a_bound_a_later_round_of_the_build_does_not_find_again_is_given_up
    game = proc do
      screen :bitmap
      n = 0
      of = 4
      at = 0
      game_loop do
        n += 1
        at = n % of
        draw_rect_at 0, 48, 1, 1, :white if held(%i[a b right left][at])
        of = 8 if pressed(:start)
      end
    end

    assert_match(/`held` can be given nil/, warnings_of(&game).join)
  end

  # As above, and the later round does find a bound, a higher one: a mask of a variable that
  # reaches 7 is below 8, where the 3 setup left kept it below 4.
  def test_a_bound_a_later_round_finds_higher_is_given_up
    game = proc do
      screen :bitmap
      n = 0
      mask = 3
      at = 0
      game_loop do
        n += 1
        at = n & mask
        draw_rect_at 0, 48, 1, 1, :white if held(%i[a b right left][at])
        mask = 7 if pressed(:start)
      end
    end

    assert_match(/`held` can be given nil/, warnings_of(&game).join)
  end

  # A scene's or a routine's name read at a proved place is in no variable until `call` keeps it.
  def test_a_call_of_a_name_at_a_proved_place
    [false, true].each do |changed|
      game = proc do
        screen :bitmap
        total = 0
        steps = [func(:one) { total += 1 }, func(:two) { total += 10 }]
        at = 0
        game_loop do
          at = (at + 1) % 2
          steps[0] = steps[1] if changed && total > 100
          call steps[at] if total < 30
        end
      end

      assert_equal 32, game_player.run(built_program(:compiled, &game), frames: 8)[:total], "changed: #{changed}"
    end
  end
  # Each name the `call` can be given is a routine, so no line of it stops the game. A list with a
  # name of no routine in it is still warned of.
  def test_a_call_of_names_that_are_all_routines_is_not_warned_of
    calling = lambda do |names, at|
      proc do
        screen :bitmap
        total = 0
        scene(:one) { total += 1 }
        scene(:two) { total += 10 }
        func(:three) { total += 100 }
        steps = names
        n = 0
        game_loop do
          n += 1
          if at == :line
            call steps[n % 2]
          else
            of = n % 2
            call steps[of]
          end
        end
      end
    end

    [%i[one two], %i[one three]].product(%i[line kept]).each do |names, at|
      refute_match(/names no routine/, warnings_of(&calling.(names, at)).join, "#{names} #{at}")
    end
    assert_match(/names no routine/, warnings_of(&calling.(%i[one four], :line)).join)
  end

  def test_a_blit_of_a_name_at_a_proved_place
    game = proc do
      screen :bitmap
      image :a, width: 8, height: 8, data: [:red] * 64
      image :b, width: 8, height: 8, data: [:green] * 64
      steps = [:a, :b]
      at = 0
      game_loop do
        at = (at + 1) % 2
        blit steps[at], 0, 0
      end
    end

    assert_equal VBlank::Graphics::Color.resolve(:green), game_player.run(built_program(:compiled, &game), frames: 3).screen.pixel(1, 1)
  end
end
