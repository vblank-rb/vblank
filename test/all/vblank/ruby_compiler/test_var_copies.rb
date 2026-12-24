# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that holds a number in a field.
class VarCopyPart
  attr_accessor :x

  def initialize = @x = 0
end

# What keeps a part where no local of setup reaches it.
module VarCopyHolder
  class << self
    attr_accessor :part
  end
end

# The same, of a Hash.
module VarCopyHashHolder
  class << self
    attr_accessor :held
  end
end

VarCopyStruct = Struct.new(:n)

# A number a game gives a place that takes the number of a `var` line's variable, which to Ruby is
# another name for it (RubyCompiler::VarCopies). Ruby cannot write through the other name, so the
# games here read the variable or give a name a number of its own.
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or about
# its handle.
class TestVarCopies < Minitest::Test
  include RubyAnswers

  # `number += 1` in the method gives its parameter another number, which is no change of the
  # variable.
  def test_a_method_that_gives_its_parameter_another_number_leaves_the_variable
    player = played_game(2, :compiled) do
      def next_after(number)
        number += 1
        number
      end
      at = var :at, 4
      seen = 0
      game_loop { seen = next_after(at) }
    end

    assert_equal [4, 5], [player[:at], player[:seen]]
  end

  # A variable VBlank made for the state of one of its own routines (the pen of words drawn at a
  # column the game works out) is given a `var` line's number and then changed by the library. No
  # other name reaches it, so nothing is lost, and it is no refusal.
  def test_a_variable_a_library_routine_made_for_its_own_state_may_be_stored
    player = played_game(3, :compiled) do
      screen :bitmap
      left = var(:left, 5)
      game_loop do
        left = left + 1
        draw_text "HI", left, 20, :white
      end
    end

    assert_equal 8, player[:left]
  end

  # The local names the new number alone, as in Ruby, and the variable keeps its own.
  def test_a_local_given_a_new_number_leaves_the_variable
    player = played_game(2, :compiled) do
      h = var(:hp, 5)
      seen = 0
      game_loop do
        x = h
        x += 2
        seen = x
      end
    end

    assert_equal [5, 7], [player[:hp], player[:seen]]
  end

  # A `var` line's number made on the line that gives it to a part, and held by that field alone, is the field's own.
  def test_a_field_that_alone_holds_a_number_changes_it
    player = played_game(3, :compiled) do
      balls = [VarCopyStruct.new(var(:hp, 5))]
      game_loop { balls.each { |ball| ball.n += 2 } }
    end

    assert_equal 11, player[:hp]
  end

  # What a word's argument does to the variable first is Ruby's order.
  def test_a_word_whose_argument_changes_the_variable
    player = played_game(2, :compiled) do
      h = var(:hp, 5)
      bump = lambda do
        h = 1
        9
      end
      game_loop { h = bump.call }
    end

    assert_equal 9, player[:hp]
  end

  # Each gives `hp` a new number through one name and uses it through another, which keeps its number in Ruby.
  TWO_NAMES = {
    "two locals" => proc { h = var(:hp, 5); copy = h; m = 0; game_loop { copy += 1; m = h } },
    "the other is used first" => proc { h = var(:hp, 5); copy = h; m = 0; game_loop { m = copy; h = 9 } },
    "both are given numbers" => proc { h = var(:hp, 5); copy = h; game_loop { copy += 1; h += 10 } },
    "the name is used in a routine" => proc { h = var(:hp, 5); copy = h; m = 0; func(:a) { m = copy }; game_loop { h += 1; call :a } },
    "an item at a place" => proc { h = var(:hp, 5); hs = [h]; m = 0; game_loop { h += 1; m = hs[0] } },
    "an item fetched" => proc { h = var(:hp, 5); hs = [h]; m = 0; game_loop { h += 1; m = hs.fetch(0) } },
    "the first item" => proc { h = var(:hp, 5); hs = [h]; m = 0; game_loop { h += 1; m = hs.first } },
    "a walked item" => proc { h = var(:hp, 5); hs = [h]; m = 0; game_loop { h += 1; hs.each { |each_number| m = each_number } } },
    "a field" => proc { h = var(:hp, 5); part = VarCopyPart.new; part.x = h; m = 0; game_loop { h += 1; m = part.x } },
    "two names of an Array" => proc { h = var(:hp, 5); s = [1, h]; m = 0; game_loop { h += 1; a, b = s; m = a + b } },
    "a block of two names" => proc { h = var(:hp, 5); s = [[h, 2]]; m = 0; game_loop { h += 1; s.each { |x, y| m = x + y } } },
    "a splat" => proc { h = var(:hp, 5); s = [h]; m = 0; f = ->(x) { x }; game_loop { h += 1; m = f.call(*s) } },
    "a once" => proc { h = var(:hp, 5); g = h; m = 0; game_loop { h += 1; m = once { g } } },
    "a lambda" => proc { h = var(:hp, 5); g = h; m = 0; f = -> { g }; game_loop { h += 1; m = f.call } },
    "a Struct" => proc { h = var(:hp, 5); s = VarCopyStruct.new(h); m = 0; game_loop { h += 1; m = s.n } },
    "a sprite's number" => proc { screen :tiled; image(:dot, "#" => :red) { (["########"] * 8).join("\n") }; s = sprite(:dot, at: [8, 8]); a = s.x; b = s.x; game_loop { a += 1; b += 2 } },
    "a name nothing uses" => proc { h = var(:hp, 5); given = h; game_loop { h += 1 } }
  }.freeze

  TWO_NAMES.each do |name, game|
    define_method(:"test_one_number_by_two_names_#{name.tr(' ', '_')}_is_refused") do
      refused(name, /, given a new number where `.*` holds the same `var` line's number/, on: :compiled, &game)
    end
  end

  # The message names the other place by the way setup reaches it.
  def test_the_message_names_the_other_place
    refused("an item", /where `s\[0\]` holds the same/, on: :compiled) { h = var(:hp, 5); s = [h]; game_loop { h += 1 } }
    refused("a field", /where `part\.@x` holds the same/, on: :compiled) { h = var(:hp, 5); part = VarCopyPart.new; part.x = h; game_loop { h += 1 } }
  end

  # With several variables changed in the loop, the one with another name is the one refused,
  # whichever place it sits in and whatever order the variables were made in.
  def test_the_variable_with_another_name_is_refused_among_variables_with_none
    refused("the second of three", /where `s\[0\]` holds the same/, on: :compiled) do
      a = var(:ax, 1)
      b = var(:bx, 2)
      c = var(:cx, 3)
      s = [b]
      game_loop { a += 1; b += 1; c += 1 }
    end
    refused("the last of three", /where `part\.@x` holds the same/, on: :compiled) do
      a = var(:ax, 1)
      b = var(:bx, 2)
      c = var(:cx, 3)
      part = VarCopyPart.new
      part.x = c
      game_loop { a += 1; b += 1; c += 1 }
    end
  end

  # A local of the pass copies the number, is given another, and then the variable's own name is
  # given that number: the local no longer holds the variable's number, so nothing is kept
  # under two names.
  def test_a_pass_local_given_another_number_before_the_variable_is_assigned
    player = played_game(3, :compiled) do
      h = var(:hp, 5)
      game_loop do
        left = h
        left = left - 1
        h = left
      end
    end

    assert_equal 2, player[:hp]
  end

  # A local the pass makes after it assigned the variable holds the number the variable has by then,
  # so nothing is kept under two names: Ruby and the console agree.
  def test_a_pass_local_made_after_the_variable_was_assigned
    agrees("left = h, after h = 0", reads: %i[h m], passes: 8, on: COMPILER) do
      h = var(:h, 5)
      m = 0
      game_loop do
        h = 0 if m == 2
        left = h
        m += 1 if left == h
      end
    end
  end

  # The same where the local is made in a block of the pass, and the assignment is in a routine's
  # own body.
  def test_a_block_local_made_after_the_variable_was_assigned_in_a_routine
    agrees("left = h in an each, after h = 0 in a func", reads: %i[h m], passes: 8, on: COMPILER) do
      h = var(:h, 5)
      m = 0
      func(:tick) do
        h = 0 if m == 2
        [1, 2].each do |k|
          left = k == 1 ? h : 3
          m += 1 if left == h
        end
      end
      game_loop { call :tick }
    end
  end

  # The variable assigned again after the local was made leaves the local behind: refused, as when
  # it is assigned only once.
  def test_a_pass_local_made_after_one_assignment_and_left_behind_by_another_is_refused
    refused("a copy left behind by a second assignment", /, given a new number where `left` holds the same `var` line's number/, on: :compiled) do
      h = var(:hp, 5)
      m = 0
      game_loop do
        h = 1
        left = h
        h = 9
        m = left
      end
    end
  end

  # But a read of the copy after the variable was assigned still sees the variable's new number.
  def test_a_pass_local_read_after_the_variable_is_assigned_is_refused
    refused("a copy read late", /, given a new number where `left` holds the same `var` line's number/, on: :compiled) do
      h = var(:hp, 5)
      m = 0
      game_loop do
        left = h
        h = 9
        m = left
        left = 1
      end
    end
  end

  # A place given a plain number, a sum or a loop's number is a number of its own.
  def test_a_local_of_its_own_is_changed
    player = played_game(2, :compiled) do
      h = var(:hp, 5)
      n = 2
      m = 0
      game_loop do
        n += 1
        h = h.clamp(0, 9)
        x = h + 10
        before = x
        x = before
        x = x.clamp(0, 12)
        y = n
        y = y.clamp(0, 2)
        repeat(3) do |at|
          z = at
          z = z.clamp(0, 1)
          m += z
        end
        m += (x * 100) + (y * 10)
      end
    end

    assert_equal [5, 2444], %i[hp m].map { |name| player[name] }
  end
end

# A number kept in a part that a module holds, which no local of setup reaches, so its use is what tells.
class TestVarCopiesInAModule < Minitest::Test
  include RubyAnswers

  runs_on_the_main_ractor!

  # The holders are the whole process's, and each build runs setup again, so one test's setup must not set them
  # while another's game is built: on the main Ractor the tests run in threads.
  @holding = Mutex.new

  def self.holding(&) = @holding.synchronize(&)

  private def refused(...) = self.class.holding { super }

  def test_a_field
    refused("a field", /given a new number where `@x` holds/, on: :compiled) do
      h = var(:hp, 5)
      VarCopyHolder.part = VarCopyPart.new.tap { |part| part.x = h }
      m = 0
      game_loop { h += 1; m = VarCopyHolder.part.x }
    end
  end

  def test_an_item
    refused("an item", /given a new number where `an item of an Array` holds/, on: :compiled) do
      h = var(:hp, 5)
      VarCopyHolder.part = VarCopyPart.new.tap { |part| part.x = [h] }
      m = 0
      game_loop { h += 1; m = VarCopyHolder.part.x[0] }
    end
  end

  # Each way a Hash hands an item on.
  def test_an_item_of_a_hash
    words = /given a new number where `an item of (a Hash|an Array)` holds/
    refused("held[:a]", words, on: :compiled) do
      h = var(:hp, 5)
      VarCopyHashHolder.held = { a: h }
      m = 0
      game_loop { h += 1; m = VarCopyHashHolder.held[:a] }
    end
    refused("held.fetch(:a)", words, on: :compiled) do
      h = var(:hp, 5)
      VarCopyHashHolder.held = { a: h }
      m = 0
      game_loop { h += 1; m = VarCopyHashHolder.held.fetch(:a) }
    end
    refused("held.each { |_, number| }", words, on: :compiled) do
      h = var(:hp, 5)
      VarCopyHashHolder.held = { a: h }
      m = 0
      game_loop { h += 1; VarCopyHashHolder.held.each { |_key, number| m = number } }
    end
    refused("held.each_value", words, on: :compiled) do
      h = var(:hp, 5)
      VarCopyHashHolder.held = { a: h }
      m = 0
      game_loop { h += 1; VarCopyHashHolder.held.each_value { |number| m = number } }
    end
    refused("held.values[0]", words, on: :compiled) do
      h = var(:hp, 5)
      VarCopyHashHolder.held = { a: h }
      m = 0
      game_loop { h += 1; m = VarCopyHashHolder.held.values[0] }
    end
  end

  def test_a_walked_item
    refused("a walked item", /given a new number where `an item of an Array` holds/, on: :compiled) do
      h = var(:hp, 5)
      VarCopyHolder.part = VarCopyPart.new.tap { |part| part.x = [h] }
      m = 0
      game_loop { h += 1; VarCopyHolder.part.x.each { |each_number| m = each_number } }
    end
  end

  # A word asked of a field of a pool's thing (`m.x += ...`) is a place with no `var` line's
  # name, so it takes no variable's number and the build goes on.
  def test_a_word_asked_of_a_pool_fields_number_builds
    VBlank.build("FIELD", console: :gba, out: StringIO.new, err: StringIO.new) do
      movers = pool :mover, x: 0.0, capacity: 4
      game_loop do
        movers.spawn(x: 9.0)
        movers.each { |m| m.x += (10.0 - m.x).clamp(-0.25, 0.25) }
        halt
      end
    end
  end
end
