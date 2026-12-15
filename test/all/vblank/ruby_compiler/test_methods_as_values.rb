# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# rubocop:disable VBlank/ReachAround -- a Method of a game's object is what these cases are about

# A part whose methods a game hands on as values: `part.method(:add)`, its Proc, a block made of it.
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

# Methods that a Proc made of one cannot be told apart by their line, an alias of one, and a reader.
class MethodValueLines
  attr_reader :shown

  def one(x) = x + 1; def other(x) = x + 100
  %i[first second].each { |name| define_method(name) { |x| name == :first ? x + 3 : x + 300 } }
  def single(x) = x + 7
  alias_method :alias_of_single, :single
  def two_items(item, extra = 5) = item + extra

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

  def test_a_proc_made_from_a_method
    agrees("part.method(:twice).to_proc", reads: %i[n], passes: 3) do
      part = MethodValuePart.new
      twice = part.method(:twice).to_proc
      m = n = 0
      game_loop do
        m += 1
        n = twice.call(m) + twice.(m)
      end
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

  def test_a_proc_from_a_method_handed_on_as_a_block
    agrees("each(&add)", reads: %i[n], passes: 3) do
      part = MethodValuePart.new
      add = part.method(:add).to_proc
      m = n = 0
      game_loop do
        m += 1
        [m, 3].each(&add)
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

  def test_a_proc_made_from_an_alias_of_a_method
    agrees("part.method(:alias_of_single).to_proc", reads: %i[n], passes: 3) do
      part = MethodValueLines.new
      plus = part.method(:alias_of_single).to_proc
      n = 0
      game_loop { n = plus.call(n) }
    end
  end

  def test_methods_written_on_one_line_are_refused_as_a_proc
    refused("part.method(:other).to_proc", /A Proc made from one of several methods written on one line.*To fix this/m, on: :compiled) do
      part = MethodValueLines.new
      plus = part.method(:other).to_proc
      n = 0
      game_loop { n = plus.call(n) }
    end
  end

  def test_made_methods_written_on_one_line_are_refused_as_a_proc
    refused("part.method(:second).to_proc", /A Proc made from one of several methods written on one line/, on: :compiled) do
      part = MethodValueLines.new
      plus = part.method(:second).to_proc
      n = 0
      game_loop { n = plus.call(n) }
    end
  end

  def test_a_proc_made_from_a_reader_is_refused
    refused("part.method(:shown).to_proc", /A Proc made from a reader, a writer or one of Ruby's own methods.*call `part.method\(:add\)`/m, on: :compiled) do
      part = MethodValueLines.new
      read = part.method(:shown).to_proc
      n = 0
      game_loop { n += read.call }
    end
  end

  def test_a_method_handed_to_a_walk_that_hands_two_items_is_refused
    refused("each_with_index(&part.method(:two_items))", /`&part.method\(:two_items\)` given to `each_with_index`.*write a block/m, on: :compiled) do
      part = MethodValueLines.new
      n = 0
      game_loop { [3, 4].each_with_index(&part.method(:two_items)); n += 1 }
    end
  end

  # A Proc made of one of Ruby's own methods holds no object of the game's to call.
  def test_a_proc_made_from_one_of_rubys_own_methods_is_refused
    refused("1.method(:+).to_proc", /A Proc made from a reader, a writer or one of Ruby's own methods.*To fix this/m, on: :compiled) do
      plus = 1.method(:+).to_proc
      n = 0
      game_loop { n = plus.call(n) }
    end
  end
end
# rubocop:enable VBlank/ReachAround
