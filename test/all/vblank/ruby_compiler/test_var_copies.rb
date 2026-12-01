# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that changes the number it is given.
class VarCopyPart
  def set(number) = number.store!(9)
end

# A changing word (`store!`) asked of a local that took the number of a `var` line's variable, which to Ruby is another
# name for it (RubyCompiler::VarCopies). Changing the local alone would lose the change.
class TestVarCopies < Minitest::Test
  include RubyAnswers

  REFUSED = {
    "a local" => proc { h = var(:hp, 5); game_loop { x = h; x.store!(7) } },
    "an item" => proc { hs = [var(:hp, 5)]; game_loop { x = hs[0]; x.store!(7) } },
    "a method's" => proc { h = var(:hp, 5); part = VarCopyPart.new; game_loop { part.set(h) } },
    "a lambda's" => proc { h = var(:hp, 5); set = ->(v) { v.store!(7) }; game_loop { set.call(h) } }
  }.freeze

  REFUSED.each do |name, game|
    define_method(:"test_#{name.tr(" '", '__')}_is_refused") do
      refused(name, /`store!` on a local that took the number of `hp`/, on: :compiled, &game)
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

  # A local given another number since is a number of its own, and so is one given a plain number or a loop's.
  def test_a_local_of_its_own_is_changed
    player = played_game(2, :compiled) do
      h = var(:hp, 5)
      n = 2
      m = 0
      game_loop do
        n += 1
        x = h
        x += 10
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
