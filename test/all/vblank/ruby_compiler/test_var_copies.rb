# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that changes the number it is given.
class VarCopyPart
  attr_accessor :x

  def initialize = @x = 0
  def set(number) = number.store!(9)
end

# A changing word (`store!`) asked of a place that takes the number of a `var` line's variable, which to Ruby is another
# name for it (RubyCompiler::VarCopies). Changing the place alone would lose the change.
class TestVarCopies < Minitest::Test
  include RubyAnswers

  # Each changes `hp` or `mp` to Ruby, through another name for it.
  REFUSED = {
    "a local" => proc { h = var(:hp, 5); game_loop { x = h; x.store!(7) } },
    "an item" => proc { hs = [var(:hp, 5)]; game_loop { x = hs[0]; x.store!(7) } },
    "a method's" => proc { h = var(:hp, 5); part = VarCopyPart.new; game_loop { part.set(h) } },
    "a lambda's" => proc { h = var(:hp, 5); set = ->(v) { v.store!(7) }; game_loop { set.call(h) } },
    "given after another number" => proc { h = var(:hp, 5); m = 0; game_loop { m += 1; x = 1 + m; x = h; x.store!(7) } },
    "a local of setup" => proc { h = var(:hp, 5); x = 0; game_loop { x = h; x.store!(7) } },
    "a copy of a copy" => proc { h = var(:hp, 5); game_loop { x = h; y = x; y.store!(7) } },
    "one of two" => proc { h = var(:hp, 5); g = var(:mp, 5); m = 0; game_loop { m += 1; x = g; x = h if m > 2; x.store!(7) } },
    "a test's" => proc { h = var(:hp, 5); g = var(:mp, 5); m = 0; game_loop { m += 1; x = m > 2 ? h : g; x.store!(7) } },
    "another number on some passes" => proc { h = var(:hp, 5); m = 0; game_loop { m += 1; x = h; x = 7 if m > 2; x.store!(7) } },
    "a field" => proc { h = var(:hp, 5); part = VarCopyPart.new; game_loop { part.x = h; part.x.store!(7) } },
    "two routines" => proc { h = var(:hp, 5); x = 0; func(:a) { x = h }; func(:b) { x.store!(7) }; game_loop { call :b; call :a } },
    "an Array's item" => proc { h = var(:hp, 5); xs = [1, 2]; game_loop { xs[0] = h; xs.each { |each_number| each_number.store!(7) } } },
    "the bigger" => proc { h = var(:hp, 5); m = 0; game_loop { m += 1; x = [h, m].max; x.store!(7) } },
    "one that may be nil" => proc { h = var(:hp, 5); m = 0; game_loop { m += 1; x = nil; x = h if m > 2; x&.store!(7) } }
  }.freeze

  REFUSED.each do |name, game|
    define_method(:"test_#{name.tr(" '", '__')}_is_refused") do
      refused(name, /`store!` on a place that takes the number of `[hm]p`/, on: :compiled, &game)
    end
  end

  def test_the_variable_itself_is_changed
    player = played_game(2, :compiled) do
      h = var(:hp, 5)
      others = [var(:mp, 5), var(:sp, 5)]
      game_loop do
        h.store!(7)
        others.each { |each_number| each_number.store!(8) }
        others[1].store!(9)
      end
    end

    assert_equal [7, 8, 9], %i[hp mp sp].map { |name| player[name] }
  end

  # What a word's argument does to the variable first is Ruby's order.
  def test_a_word_whose_argument_changes_the_variable
    player = played_game(2, :compiled) do
      h = var(:hp, 5)
      bump = lambda do
        h.store!(1)
        9
      end
      game_loop { h.store!(bump.call) }
    end

    assert_equal 9, player[:hp]
  end

  # A place given a plain number, a sum or a loop's number is a number of its own.
  def test_a_local_of_its_own_is_changed
    player = played_game(2, :compiled) do
      h = var(:hp, 5)
      n = 2
      m = 0
      game_loop do
        n += 1
        h.clamp!(0, 9)
        x = h + 10
        before = x
        x = before
        x.clamp!(0, 12)
        y = n
        y.clamp!(0, 2)
        repeat(3) do |at|
          z = at
          z.clamp!(0, 1)
          m += z
        end
        m += (x * 100) + (y * 10)
      end
    end

    assert_equal [5, 2444], %i[hp m].map { |name| player[name] }
  end
end
