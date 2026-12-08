# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A number the parts below add to.
class StartOverTotal
  attr_accessor :n

  def initialize = @n = 0
end

# A part made of a class: its initialize takes a part of another name than the game block's, and a routine it
# declares reads it.
class StartOverBall
  def initialize(game, score)
    @bounces = 0
    game.func(:bump) do
      @bounces += 1
      score.n += 1
    end
  end
end

# A part that keeps a second name for the part it is given, as a constructor does.
class StartOverBackup
  def initialize(game, backup)
    game.func(:copy) { backup.n += 1 }
  end
end



# A part that is given an Array of the game block under another name, and adds to it from a routine.
class StartOverPiles
  def initialize(game, items)
    game.func(:drop) { items[0] += 1 }
  end
end

# A part whose method makes an Array of numbers each pass and only reads it.
class StartOverBonus
  def initialize(total) = @total = total

  def add_up
    [1, 2, @total.n].each_with_index { |value, at| @total.n += value * at }
  end
end

# A part whose method changes an Array it makes each pass, and one it keeps.
class StartOverChanger
  def initialize(total) = @total = total

  def first_pile
    pile = [1]
    pile << @total.n
    @total.n += pile.size
  end

  def second_pile
    pile = [2]
    pile << @total.n
    @total.n += pile.size
  end
end

# `start_over` puts back the objects of a game built of classes, where an object is made on a line of the game block and
# passed around under other names: what matters is the object made on that line, never what a local is called.
class TestStartOverClassParts < Minitest::Test
  include RubyAnswers

  private def numbers(passes, reads, on, &game)
    player = played_game(passes, on, &game)
    reads.map { |read| player[read] }
  end

  private def puts_back(name, expected, reads, passes: 5, on: COMPILER, &game)
    on.each { |front_end| assert_equal expected, numbers(passes, reads, front_end, &game), "#{name}, built #{front_end}" }
  end

  def test_a_constructor_parameter_named_like_a_game_block_local_is_another_local
    puts_back("score param", [2, 2], %i[m s]) do
      part :play
      score = StartOverTotal.new
      side = StartOverTotal.new
      ball = StartOverBall.new(self, side)
      k = 0
      m = 0
      s = 0
      game_loop do
        k += 1
        score.n += 1
        call :bump
        m = score.n
        s = side.n
        start_over :play if k == 3
      end
    end
  end

  def test_an_object_passed_to_a_constructor_under_another_name_goes_back
    puts_back("backup param", [2], %i[m]) do
      part :play
      total = StartOverTotal.new
      StartOverBackup.new(self, total)
      k = 0
      m = 0
      game_loop do
        k += 1
        call :copy
        m = total.n
        start_over :play if k == 3
      end
    end
  end

  def test_an_object_held_by_two_locals_of_the_game_block_goes_back
    puts_back("two names", [2], %i[m]) do
      part :play
      total = StartOverTotal.new
      twin = total
      k = 0
      m = 0
      game_loop do
        k += 1
        twin.n += 1
        m = total.n
        start_over :play if k == 3
      end
    end
  end

  def test_an_array_passed_to_a_constructor_under_another_name_goes_back
    puts_back("items param", [2], %i[m]) do
      part :play
      xs = [0, 0]
      StartOverPiles.new(self, xs)
      k = 0
      m = 0
      game_loop do
        k += 1
        call :drop
        m = xs[0]
        start_over :play if k == 3
      end
    end
  end

  def test_an_array_held_by_two_locals_of_the_game_block_goes_back
    puts_back("array two names", [2], %i[m]) do
      part :play
      xs = [0, 0]
      ys = xs
      k = 0
      m = 0
      game_loop do
        k += 1
        ys[0] += 1
        m = xs[0]
        start_over :play if k == 3
      end
    end
  end

  def test_an_array_a_method_makes_and_only_reads_needs_no_putting_back
    puts_back("read only literal", [1], %i[m], passes: 3) do
      part :play
      total = StartOverTotal.new
      bonus = StartOverBonus.new(total)
      k = 0
      m = 0
      game_loop do
        k += 1
        bonus.add_up
        m = k
        start_over :play if k == 2
      end
    end
  end

  def test_a_refusal_for_arrays_the_game_changes_names_every_one
    refused("two piles", /these Arrays \(`\[1\]` made at .*`\[2\]` made at/, on: :compiled) do
      part :play
      total = StartOverTotal.new
      changer = StartOverChanger.new(total)
      k = 0
      game_loop do
        k += 1
        changer.first_pile
        changer.second_pile
        start_over :play if k == 3
      end
    end
  end
end
