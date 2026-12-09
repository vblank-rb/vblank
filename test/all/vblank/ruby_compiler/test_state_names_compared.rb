# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A foe that holds its state by name.
NamedFoe = Struct.new(:state, :hp)

# A state held by name, in a pool field or a variable the game keeps, compared with a Symbol on the plain Ruby
# compiler (RubyCompiler::Arithmetic), held to Ruby's own answers (RubyAnswers).
class TestStateNamesCompared < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "NamedFoe", "TestStateNamesCompared"]

  def test_a_pool_field_compared_with_its_name
    agrees("foe.state == :idle", reads: %i[m], passes: 6, on: COMPILER) do
      foes = [NamedFoe.new(:idle, 1), NamedFoe.new(:run, 2)]
      m = 0
      game_loop do
        m = (m * 3) % 10_007
        foes.each do |foe|
          m += 1 if foe.state == :idle
          m += 2 if foe.state != :run
          m += 4 if foe.state == :run
          foe.state = :run if foe.hp > 1
        end
        foes[0].state = :run if m.odd?
      end
    end
  end

  def test_a_pool_field_read_by_index
    agrees("foes[n].state == :idle", reads: %i[m], passes: 6, on: COMPILER) do
      foes = [NamedFoe.new(:idle, 1), NamedFoe.new(:run, 2)]
      m = 0
      n = 0
      game_loop do
        m = (m * 3) % 10_007
        n = (n + 1) % 2
        m += 1 if foes[n].state == :idle
        m += 2 if foes[n].state != :idle
        foes[n].state = foes[n].state == :idle ? :run : :idle
      end
    end
  end

  def test_a_pool_field_in_case_when
    agrees("case foe.state", reads: %i[m], passes: 6, on: COMPILER) do
      foes = [NamedFoe.new(:idle, 1), NamedFoe.new(:run, 2)]
      m = 0
      game_loop do
        m = (m * 3) % 10_007
        foes.each do |foe|
          m += case foe.state when :idle then 1 when :run then 20 else 300 end
          foe.state = :idle if m.even?
        end
        foes[1].state = :jump if m.odd?
      end
    end
  end

  def test_a_symbol_variable_compared_with_its_name
    agrees("s == :idle", reads: %i[m], passes: 6, on: COMPILER) do
      s = :idle
      m = 0
      game_loop do
        m = (m * 3) % 10_007
        m += 1 if s == :idle
        m += 2 if s != :idle
        m += case s when :idle then 4 else 8 end
        s = m.odd? ? :run : :idle
      end
    end
  end

  def test_a_var_line_holding_a_name
    agrees("var(:s, :idle) == :idle", reads: %i[m], passes: 6, on: COMPILER) do
      s = var(:s, :idle)
      m = 0
      game_loop do
        m = (m * 3) % 10_007
        m += 1 if s == :idle
        m += 2 if s != :idle
        m += case s when :idle then 4 else 8 end
      end
    end
  end

  # The old front end's answers, which the compiler's must equal, for a game that keeps its state in the game's own
  # places (a `pool`, a `var`), where plain Ruby has no answer to read back.
  private def same_as_old_front_end(passes, reads, &game)
    old = played_game(passes, :rewritten, &game)
    built = played_game(passes, :compiled, &game)
    reads.each { |read| assert_equal old[read], built[read], "#{read} after #{passes} passes" }
    old
  end

  def test_a_pool_field_of_names_compared_with_a_name
    old = same_as_old_front_end(4, %i[m]) do
      m = 0
      guards = pool :guard, state: :idle, capacity: 2
      guards.spawn(state: :idle)
      guards.spawn(state: :run)
      game_loop do
        guards.each do |g|
          m += 1 if g.state == :idle
          m += 10 if g.state != :idle
          case g.state
          when :idle then m += 100
          when :run then m += 1000
          else m += 10_000
          end
          if g.state == :idle
            g.state = :run
          else
            g.state = :idle
          end
        end
      end
    end

    assert_operator old[:m], :>, 0
  end

  def test_a_var_line_of_names_compared_with_a_name
    old = same_as_old_front_end(4, %i[m]) do
      m = 0
      s = var(:s, :idle)
      game_loop do
        m += 1 if s == :idle
        m += 10 if s != :idle
        m += 100 if :idle == s # rubocop:disable Style/YodaCondition -- the case
        case s
        when :idle then m += 1000
        else m += 10_000
        end
      end
    end

    assert_equal 4 * 1101, old[:m]
  end

  def test_a_pool_field_in_a_case_after_a_write
    old = same_as_old_front_end(4, %i[m]) do
      m = 0
      guards = pool :guard, state: :idle, capacity: 2
      guards.spawn(state: :idle)
      guards.spawn(state: :run)
      game_loop do
        guards.each do |g|
          case g.state
          when :idle then m += 1000
          when :run then m += 100
          end
        end
      end
    end

    assert_equal 4 * 1100, old[:m]
  end

  def test_two_named_places_compared_with_each_other
    old = same_as_old_front_end(3, %i[m]) do
      m = 0
      a = var(:a, :idle)
      b = var(:b, :idle)
      guards = pool :guard, state: :idle, capacity: 2
      guards.spawn(state: :idle)
      game_loop do
        m += 1 if a == b
        m += 10 if a != :run
        guards.each do |g|
          m += 100 if g.state == :idle
          m += 1000 if g.state != :run
        end
      end
    end

    assert_equal 3 * 1111, old[:m]
  end

  def test_a_pool_field_chooses_the_routine_called
    old = same_as_old_front_end(3, %i[m]) do
      m = 0
      guards = pool :guard, state: :idle, capacity: 2
      guards.spawn(state: :idle)
      guards.spawn(state: :run)
      func(:idle) { m += 1 }
      func(:run) { m += 10 }
      game_loop do
        guards.each do |g|
          call g.state
          m += 100 if g.state == :run
        end
      end
    end

    assert_equal 3 * 111, old[:m]
  end

  def test_a_symbol_on_the_left_of_a_pool_field
    old = same_as_old_front_end(3, %i[m]) do
      m = 0
      guards = pool :guard, state: :idle, capacity: 2
      guards.spawn(state: :idle)
      guards.spawn(state: :run)
      game_loop do
        guards.each do |g|
          m += 1 if :idle == g.state # rubocop:disable Style/YodaCondition -- the case
          m += 10 if :run != g.state # rubocop:disable Style/YodaCondition -- the case
        end
      end
    end

    assert_equal 3 * 11, old[:m]
  end

  # Ruby's answer is written out, on both front ends: the default one answered false for `include?` of a name.
  def test_a_pool_field_asked_of_an_array_of_names
    %i[rewritten compiled].each do |front_end|
      played = played_game(3, front_end) do
        m = 0
        guards = pool :guard, state: :idle, capacity: 2
        guards.spawn(state: :idle)
        guards.spawn(state: :run)
        game_loop do
          guards.each do |g|
            m += 1 if %i[idle jump].include?(g.state)
            m += 10 if [:run].include?(g.state)
            m += 100 if [:jump].include?(g.state)
          end
        end
      end

      assert_equal 3 * 11, played[:m], front_end.to_s
    end
  end

  def test_a_symbol_variable_asked_of_an_array_of_names
    agrees("[:idle, :jump].include?(s)", reads: %i[m], passes: 6, on: COMPILER) do
      s = :idle
      m = 0
      game_loop do
        m = (m * 3) % 10_007
        m += 1 if %i[idle jump].include?(s)
        m += 2 if [:run].include?(s)
        s = m.odd? ? :run : :idle
      end
    end
  end
end
