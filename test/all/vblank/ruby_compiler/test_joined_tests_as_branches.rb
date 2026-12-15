# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `||`, `&&` and `!` whose answer is only tested, in an `if`, `unless`, `while` or ternary, are
# one test the game makes, as the DSL built them. They are not an answer kept in a variable of the
# game's (1 or 0) and tested again. Held to Ruby's answers, and to what they cost.
JoinedProbeThing = Struct.new(:x, :y)

class TestJoinedTestsAsBranches < Minitest::Test
  include RubyAnswers

  def test_or_in_an_if
    agrees("if a == 0 || a == 2", reads: %i[seen], passes: 6, on: COMPILER) do
      a = 0
      seen = 0
      game_loop do
        a = (a + 1) % 4
        seen += 1 if a == 0 || a == 2
      end
    end
  end

  def test_and_in_an_if
    agrees("if a > 0 && a < 3", reads: %i[seen], passes: 6, on: COMPILER) do
      a = 0
      seen = 0
      game_loop do
        a = (a + 1) % 4
        seen += 1 if a > 0 && a < 3
      end
    end
  end

  def test_not_in_an_if
    agrees("if !(a == 1 || a == 2)", reads: %i[seen], passes: 6, on: COMPILER) do
      a = 0
      seen = 0
      game_loop do
        a = (a + 1) % 4
        seen += 1 if !(a == 1 || a == 2)
      end
    end
  end

  def test_unless_and_else
    agrees("unless a == 0 || a == 3 else", reads: %i[seen other], passes: 6, on: COMPILER) do
      a = 0
      seen = 0
      other = 0
      game_loop do
        a = (a + 1) % 4
        if a == 0 || a == 3
          other += 1
        else
          seen += 10
        end
        seen += 1 unless a == 0 || a == 3
      end
    end
  end

  def test_ternary
    agrees("(a == 0 || a == 2) ? 1 : 2", reads: %i[seen], passes: 6, on: COMPILER) do
      a = 0
      seen = 0
      game_loop do
        a = (a + 1) % 4
        seen += (a == 0 || a == 2) ? 1 : 2
      end
    end
  end

  def test_while
    agrees("while i < 3 || i == 5", reads: %i[i total], passes: 3, on: COMPILER) do
      i = 0
      total = 0
      game_loop do
        i = 0
        while i < 3 || i == 5
          total += i
          i += 1
        end
      end
    end
  end

  def test_until
    agrees("until i >= 3 && j > 1", reads: %i[i], passes: 3, on: COMPILER) do
      i = 0
      j = 2
      game_loop do
        i = 0
        i += 1 until i >= 3 && j > 1
      end
    end
  end

  def test_nested_mixes
    agrees("a && (b || !c) || d", reads: %i[seen], passes: 8, on: COMPILER) do
      k = 0
      seen = 0
      game_loop do
        k += 1
        a = k % 2 == 0
        b = k % 3 == 0
        c = k % 4 == 0
        d = k % 5 == 0
        seen += 1 if (a && (b || !c)) || d
        seen += 100 if !(a || b) && (c || d)
      end
    end
  end

  # A number is true whatever it is, 0 too, as Ruby has it.
  def test_numbers_are_true
    agrees("if n || m with numbers", reads: %i[seen], passes: 3, on: COMPILER) do
      n = 0
      m = 3
      seen = 0
      game_loop do
        seen += 1 if n || m
        seen += 10 if n && m
        seen += 100 unless n && m
      end
    end
  end

  # The right side does not run where the left has decided.
  def test_the_right_side_of_or_with_an_effect_is_skipped_where_the_left_holds
    agrees("k < 3 || (hits += 1) > 5", reads: %i[hits seen], passes: 5, on: COMPILER) do
      k = 0
      hits = 0
      seen = 0
      game_loop do
        k += 1
        seen += 1 if k < 3 || (hits += 1) > 5
      end
    end
  end

  def test_the_right_side_of_and_with_an_effect_is_skipped_where_the_left_fails
    agrees("k < 3 && (hits += 1) > 0", reads: %i[hits seen], passes: 5, on: COMPILER) do
      k = 0
      hits = 0
      seen = 0
      game_loop do
        k += 1
        seen += 1 if k < 3 && (hits += 1) > 0
      end
    end
  end

  # Walks of an Array of objects, whose fields are read at a copy of the walk's place: the test is
  # still one condition. Played against Ruby, and the built game holds the joined test.
  def test_reject_bang_by_a_joined_or
    game = proc do
      things = Array.new(capacity: 6)
      started = left = 0
      game_loop do
        if started == 0
          [[0, 1], [1, 2], [2, 0], [3, 2], [4, 1]].each { |x, y| things << JoinedProbeThing.new(x, y) }
          started = 1
        end
        things.reject! { |t| t.x == 4 || t.y == 2 }
        left = things.size
      end
    end
    agrees("reject! of x == 4 || y == 2", reads: %i[left], passes: 4, on: COMPILER, &game)
    assert_joined_without_a_kept_answer built_program(:compiled, &game), :or
  end

  def test_walk_after_delete_at_by_a_joined_or
    game = proc do
      things = Array.new(capacity: 6)
      started = seen = 0
      game_loop do
        if started == 0
          [[0, 1], [1, 2], [2, 0], [3, 2]].each { |x, y| things << JoinedProbeThing.new(x, y) }
          started = 1
        end
        things.each { |t| seen += 1 if t.x == 1 || t.y == 2 }
        things.delete_at(0) unless things.empty?
      end
    end
    agrees("walk after delete_at(0) of x == 1 || y == 2", reads: %i[seen], passes: 4, on: COMPILER, &game)
    assert_joined_without_a_kept_answer built_program(:compiled, &game), :or
  end

  def test_walk_after_delete_at_by_a_joined_and
    game = proc do
      things = Array.new(capacity: 6)
      started = seen = 0
      game_loop do
        if started == 0
          [[0, 1], [1, 2], [2, 2], [3, 2]].each { |x, y| things << JoinedProbeThing.new(x, y) }
          started = 1
        end
        things.each { |t| seen += 1 if t.x > 0 && t.y == 2 }
        things.delete_at(0) unless things.empty?
      end
    end
    agrees("walk after delete_at(0) of x > 0 && y == 2", reads: %i[seen], passes: 4, on: COMPILER, &game)
    assert_joined_without_a_kept_answer built_program(:compiled, &game), :and
  end

  # The walk removes items of the Array it is on before it reads the fields of the thing it holds:
  # the thing's slot is still one of its room's, so the joined test reads inside the field lists
  # and answers as Ruby does.
  def test_a_joined_or_read_after_the_walk_removed_items
    game = proc do
      things = Array.new(capacity: 6)
      started = seen = 0
      game_loop do
        if started == 0
          [[0, 1], [1, 2], [2, 0], [3, 2], [4, 1]].each { |x, y| things << JoinedProbeThing.new(x, y) }
          started = 1
        end
        things.each do |t|
          things.delete_at(0) unless things.empty?
          seen += 1 if t.x == 1 || t.y == 2
        end
        things << JoinedProbeThing.new(1, 0) if things.size < 2
      end
    end
    agrees("fields read after delete_at in the walk", reads: %i[seen], passes: 5, on: COMPILER, &game)
    assert_joined_without_a_kept_answer built_program(:compiled, &game), :or
  end

  # The cost: no answer kept in a variable, and no more nodes than the two tests written as an `if`
  # and an `elsif`.
  def test_a_local_or_is_one_test_with_no_variable_kept_for_it
    joined = loop_nodes { |game| game.call_local_or }
    refute_includes joined.variables_set, "joined_test"
    assert_equal 1, joined.count(:binop_or)
    assert_operator joined.total, :<=, loop_nodes { |game| game.call_local_elsif }.total
  end

  def test_a_pool_field_or_is_one_test_with_no_variable_kept_for_it
    joined = nodes_of(step_routine(Cases.new.pool_or))
    elsif_form = nodes_of(step_routine(Cases.new.pool_elsif))
    refute_includes joined.variables_set, "joined_test"
    assert_equal 1, joined.count(:binop_or)
    assert_operator joined.total, :<, elsif_form.total
  end

  def test_a_pool_field_and_in_a_while_has_no_variable_kept_for_it
    joined = nodes_of(step_routine(Cases.new.pool_and_while))
    refute_includes joined.variables_set, "joined_test"
  end

  # What a game's loop reads and writes, built from the plain Ruby of a case.
  class Cases
    def pool_or
      VBlank.game("JOINED POOL", consoles: %i[gba]) do
        enemies = pool :enemy, dir: 0, x: 0, capacity: 4
        enemies.spawn(dir: 0, x: 1)
        enemies.func(:step) do |e|
          e.x += 1 if e.dir == 0 || e.dir == 2
        end
        game_loop { enemies.each { |_e| call :step } }
      end.program(console: :gba)
    end

    def pool_elsif
      VBlank.game("JOINED POOL ELSIF", consoles: %i[gba]) do
        enemies = pool :enemy, dir: 0, x: 0, capacity: 4
        enemies.spawn(dir: 0, x: 1)
        enemies.func(:step) do |e|
          if e.dir == 0
            e.x += 1
          elsif e.dir == 2
            e.x += 1
          end
        end
        game_loop { enemies.each { |_e| call :step } }
      end.program(console: :gba)
    end

    def pool_and_while
      VBlank.game("JOINED POOL WHILE", consoles: %i[gba]) do
        enemies = pool :enemy, dir: 0, x: 0, capacity: 4
        enemies.spawn(dir: 0, x: 1)
        enemies.func(:step) do |e|
          e.x += 1 while e.dir == 0 && e.x < 3
        end
        game_loop { enemies.each { |_e| call :step } }
      end.program(console: :gba)
    end

    def call_local_or
      VBlank.game("JOINED LOCAL", consoles: %i[gba]) do
        a = 0
        hit = 0
        game_loop do
          a = (a + 1) % 4
          hit += 1 if a == 0 || a == 2
        end
      end.program(console: :gba)
    end

    def call_local_elsif
      VBlank.game("JOINED ELSIF", consoles: %i[gba]) do
        a = 0
        hit = 0
        game_loop do
          a = (a + 1) % 4
          if a == 0
            hit += 1
          elsif a == 2
            hit += 1
          end
        end
      end.program(console: :gba)
    end
  end

  Nodes = Data.define(:total, :variables_set, :counts) do
    def count(name) = counts.fetch(name, 0)
  end

  private

  # The program joins two tests as one +operator+ (`:or` or `:and`) and keeps no answer for it.
  def assert_joined_without_a_kept_answer(program, operator)
    parts = program.walk.to_a
    refute(parts.any? { |part| part.kind == :set && part.var.to_s.include?("joined_test") })
    joins = parts.select { |part| part.kind == :binop && part.op == operator }
    assert(joins.any? { |join| join.walk.any? { |part| part.kind == :list_get && part.name.to_s.end_with?("_x", "_y") } })
  end

  def step_routine(program) = program.walk.to_a.find { |node| node.kind == :func && node.name == :step }

  def loop_nodes
    program = yield(Cases.new)
    nodes_of(program.walk.to_a.find { |node| node.kind == :loop })
  end

  def nodes_of(root)
    parts = root.walk.to_a
    counts = parts.each_with_object(Hash.new(0)) do |part, all|
      all[part.kind] += 1
      all[:binop_or] += 1 if part.kind == :binop && part.op == :or
    end
    set = parts.select { |part| part.kind == :set }.map { |part| part.var.to_s }
    Nodes.new(total: parts.size, variables_set: set, counts: counts)
  end
end
