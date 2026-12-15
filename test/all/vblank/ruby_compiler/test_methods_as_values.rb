# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# rubocop:disable VBlank/ReachAround -- a Method of a game's object is what these cases are about

# A part whose methods a game hands on as values: `part.method(:add)`, a block made of it.
class MethodValuePart
  attr_reader :total

  def initialize
    @total = 0
  end

  def add(by) = @total += by

  def twice(number) = number * 2

  def reach_hidden(number) = number + hidden_step

  private def hidden_step = 7
end

# Methods of each kind a Proc can be made of, and a lambda that is made of none.
class MethodValueLines
  attr_reader :shown

  def one(x) = x + 1; def other(x) = x + 100
  %i[first second].each { |name| define_method(name) { |x| name == :first ? x + 3 : x + 300 } }
  def single(x) = x + 7
  alias_method :alias_of_single, :single
  def two_items(item, extra = 5) = item + extra
  define_method(:solo) { |x| x + 9 }

  def adder = ->(x) { x + 2 }

  def initialize
    @shown = 1
  end
end

# A box that moves the holder on to the other box when it is called.
class MethodValueBox
  attr_reader :total

  def initialize(holder)
    @holder = holder
    @total = 0
  end

  def bump(by)
    @total += by
    @holder.swap
  end
end

# A holder that hands the Method of its current box to a walk, and swaps boxes as the walk goes on.
class MethodValueHolder
  attr_reader :first_box, :second_box

  def initialize
    @first_box = MethodValueBox.new(self)
    @second_box = MethodValueBox.new(self)
    @current = @first_box
  end

  def swap = @current = @current.equal?(@first_box) ? @second_box : @first_box

  def go = [1, 2].each(&@current.method(:bump))
end

# A Method of a game's object is Ruby's own, so calling it is the call of the method it names, and
# so is the Proc made of it, and a block made of either.
class TestMethodsAsValues < Minitest::Test
  include RubyAnswers

  def test_a_method_called
    agrees("part.method(:twice).call(m)", reads: %i[m n], passes: 3) do
      part = MethodValuePart.new
      twice = part.method(:twice)
      m = n = 0
      game_loop do
        m += 1
        n = twice.call(m) + twice.(m) + twice[m]
      end
    end
  end

  def test_a_method_that_changes_its_object
    agrees("part.method(:add).call(m)", reads: %i[m n], passes: 3) do
      part = MethodValuePart.new
      add = part.method(:add)
      m = n = 0
      game_loop do
        m += 1
        add.call(m)
        n = part.total
      end
    end
  end

  def test_a_private_method_called_through_a_method_it_is_reached_by
    agrees("a method that reaches a private one", reads: %i[n], passes: 3) do
      part = MethodValuePart.new
      reach = part.method(:reach_hidden)
      n = 0
      game_loop { n = reach.call(n) }
    end
  end

  def test_a_private_method_itself_made_a_method
    agrees("part.method(:hidden_step).call", reads: %i[n], passes: 3) do
      part = MethodValuePart.new
      hidden = part.method(:hidden_step)
      n = 0
      game_loop { n += hidden.call }
    end
  end

  def test_a_method_handed_on_as_a_block_by_its_local
    agrees("each(&add)", reads: %i[n], passes: 3) do
      part = MethodValuePart.new
      add = part.method(:add)
      m = n = 0
      game_loop do
        m += 1
        [m, 2].each(&add)
        n = part.total
      end
    end
  end

  def test_a_method_handed_on_as_a_block_where_it_is_made
    agrees("each(&part.method(:add))", reads: %i[n], passes: 3) do
      part = MethodValuePart.new
      m = n = 0
      game_loop do
        m += 1
        [m, 2].each(&part.method(:add))
        n = part.total
      end
    end
  end

  # Ruby's Method keeps the object it was made of, so a field that changes while the walk goes on
  # does not move it.
  def test_a_method_made_of_a_field_keeps_its_object_while_the_walk_goes_on
    agrees("each(&@current.method(:bump))", reads: %i[x y], passes: 2) do
      holder = MethodValueHolder.new
      x = y = 0
      game_loop do
        holder.go
        x = holder.first_box.total
        y = holder.second_box.total
      end
    end
  end

  # A Proc made of a method is refused whatever the method is: a `def`, an alias, one of two on a
  # line, one `define_method` made, a reader, or one of Ruby's own.
  PROC_MADE_FROM_METHOD =
    /A Proc made from a method, or by `curry` or `>>`, is not built yet.*block that calls the method: `\{ \|v\| part\.add\(v\) \}`/m

  %i[single alias_of_single other second solo shown].each do |name|
    define_method(:"test_a_proc_made_from_#{name}_is_refused") do
      refused("part.method(:#{name}).to_proc", PROC_MADE_FROM_METHOD, on: :compiled) do
        part = MethodValueLines.new
        made = part.method(name).to_proc
        n = 0
        game_loop { n = made.call(n) }
      end
    end
  end

  def test_a_proc_made_from_a_method_handed_on_as_a_block_is_refused
    refused("each(&add)", PROC_MADE_FROM_METHOD, on: :compiled) do
      part = MethodValuePart.new
      add = part.method(:add).to_proc
      n = 0
      game_loop { [n, 3].each(&add) }
    end
  end

  def test_a_proc_made_of_two_lambdas_is_refused
    refused("add >> add", PROC_MADE_FROM_METHOD, on: :compiled) do
      add = ->(v) { v + 1 }
      twice = add >> add
      n = 0
      game_loop { n = twice.call(n) }
    end
  end

  def test_a_proc_made_from_one_of_rubys_own_methods_is_refused
    refused("1.method(:+).to_proc", PROC_MADE_FROM_METHOD, on: :compiled) do
      plus = 1.method(:+).to_proc
      n = 0
      game_loop { n = plus.call(n) }
    end
  end

  # A lambda the game wrote is no method's Proc, even with no local around it where it was written
  # and a `self` whose methods `define_method` made.
  def test_a_lambda_held_by_a_local_still_builds
    agrees("add = MethodValueLines.new.adder", reads: %i[n], passes: 3) do
      add = MethodValueLines.new.adder
      n = 0
      game_loop { n = add.call(n) }
    end
  end

  def test_a_method_handed_to_a_walk_that_hands_two_items_is_refused
    refused("each_with_index(&part.method(:two_items))", /`&part.method\(:two_items\)` given to `each_with_index`.*write a block/m, on: :compiled) do
      part = MethodValueLines.new
      n = 0
      game_loop { [3, 4].each_with_index(&part.method(:two_items)); n += 1 }
    end
  end
end
# rubocop:enable VBlank/ReachAround
