# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Parts written in plain Ruby, loaded as Ruby loads them: what the compiler reads. (A file loaded
# with VBlank.require_game_file holds methods today's front end made, which it refuses.)
class CompiledLamp
  def initialize
    @lit = 0
  end

  def switch = @lit = 1 - @lit

  attr_reader :lit
end

CompiledPoint = Struct.new(:x, :y)

CompiledMover = Struct.new(:x, :y) do
  def step = self.x += speed
  def speed = x > 5 ? 3 : 1
end

# The methods of the game's own objects on the plain Ruby compiler, held to Ruby's own answers
# (RubyAnswers): a method written with `def` is walked with `self` the real object, attr methods
# and a Struct's members are its fields, and a field per-frame code writes is a place the game
# plays on that object alone.
class TestMethods < Minitest::Test
  include RubyAnswers

  def test_a_method_that_changes_an_instance_variable
    agrees("lamp.switch", reads: %i[m], passes: 3, on: COMPILER) do
      lamp = CompiledLamp.new
      m = 0
      game_loop do
        lamp.switch
        m += lamp.lit
      end
    end
  end

  def test_two_objects_of_one_class_are_two_places
    agrees("two lamps, one switched", reads: %i[m n], passes: 3, on: COMPILER) do
      one = CompiledLamp.new
      other = CompiledLamp.new
      m = n = 0
      game_loop do
        one.switch
        m += one.lit
        n += other.lit
      end
    end
  end

  def test_a_struct_field_changed_through_its_writer
    agrees("point.x += 1 and point.y = point.x * 2", reads: %i[m], passes: 3, on: COMPILER) do
      point = CompiledPoint.new(1, 2)
      m = 0
      game_loop do
        point.x += 1
        point.y = point.x * 2
        m += point.y
      end
    end
  end

  def test_a_struct_method_that_calls_another
    agrees("mover.step, its speed a test on x", reads: %i[m], passes: 5, on: COMPILER) do
      mover = CompiledMover.new(0, 0)
      m = 0
      game_loop do
        mover.step
        m = mover.x
      end
    end
  end

  def test_a_method_given_arguments_with_a_default_and_a_return
    agrees("a method of the game's own with a default and return", reads: %i[m], passes: 3, on: COMPILER) do
      helper = Object.new
      def helper.bigger(a, b = 10)
        return 0 if b.zero?

        b + 1
      end
      n = 8
      m = 0
      game_loop do
        n += 2
        m += helper.bigger(n)
      end
    end
  end

  def test_a_method_that_calls_itself_is_refused_for_now
    game = VBlank.game("ITSELF", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      looper = Object.new
      def looper.down(n) = n.zero? ? 0 : down(n - 1)
      k = 0
      game_loop do
        k += 1
        looper.down(k)
      end
    end

    error = assert_raises(VBlank::RubyCompiler::Refused) { game.program }
    assert_match(/A method that calls itself/, error.message)
  end
end
