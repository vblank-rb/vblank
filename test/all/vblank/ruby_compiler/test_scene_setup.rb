# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
VBlank.require_game_file "../../../scene_setup_parts"

# A part of a game's that counts what is made, and keeps what it is given.
class AnswerSceneSetupPart
  @made = 0
  class << self
    attr_accessor :made
  end

  def initialize(list = [], other = nil)
    @list = list
    @other = other
    @steps = 0
    other&.note
    self.class.made += 1
    @number = self.class.made
  end

  attr_reader :list, :number, :steps

  def note = @steps += 10

  def step
    @steps += 1
    @other&.note if @steps == 3
    @steps + @number
  end

  def restart = @steps = 0
end

# The blocks of in_scene are setup, in Ruby's order: what a part made in one is, and what it changes, is what Ruby says, pass by pass.
class TestSceneSetup < Minitest::Test
  include RubyAnswers

  def test_parts_made_in_order_change_the_ones_before_them
    { compiled: AnswerSceneSetupPart, rewritten: AnswerSceneSetupRead }.each { |front_end, part| parts_made_in_order(front_end, part) }
  end

  private def parts_made_in_order(front_end, part)
    agrees("a part's initialize changes an earlier part", reads: %i[m n], passes: 8, on: [front_end]) do
      part.made = 0
      mode = 0
      k = m = n = 0
      first = in_scene(:one) { part.new }
      second = in_scene(:two) { part.new([1, 2], first) }
      scene(:one) do
        m += first.step
        mode = 1 if k == 3
      end
      scene(:two) do
        n += second.step + first.steps
        first.restart if k == 6
      end
      game_loop do
        k += 1
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  def test_a_block_changes_a_local_a_global_and_an_array_of_setup_once
    agrees("total += 1, $counted, Array <<, an iterator", reads: %i[m], passes: 6, on: COMPILER) do
      total = 0
      names = []
      numbers = [4, 5, 6].each
      mode = 0
      k = m = 0
      in_scene(:one) { total += 1; names << :one; total += numbers.next }
      in_scene(:two) { total += 2; names << :two; total += numbers.next }
      in_scene(:one) { total += names.size * 100 }
      scene(:one) do
        m += total
        mode = 1 if k == 3
      end
      scene(:two) { m -= total }
      game_loop do
        k += 1
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  # A number a pass changes is setup's in the part, and the pass's where the part is read.
  def test_a_part_keeps_the_number_setup_had
    agrees("in_scene { Part.new(list) } with a number game code changes", reads: %i[m k], passes: 6, on: COMPILER) do
      AnswerSceneSetupPart.made = 0
      mode = 0
      k = 2
      m = 0
      part = in_scene(:two) { k += 5; AnswerSceneSetupPart.new([k]) }
      scene(:one) { mode = 1 if k == 9 }
      scene(:two) { m += (part.list[0] * 10) + k }
      game_loop do
        k += 1
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  # The block's own answer, nil and a value left early with `next`.
  def test_the_blocks_answer
    agrees("nil, next 7, break 8 from in_scene", reads: %i[m], passes: 3, on: COMPILER) do
      mode = 0
      k = m = 0
      none = in_scene(:one) { nil }
      early = in_scene(:one) do
        next 7 if k.zero?

        9
      end
      left = in_scene(:one) { break 8 }
      scene(:one) do
        m += early + left
        m += 100 if none.nil?
        mode = 1 if k == 9
      end
      scene(:two) { m += 1 }
      game_loop do
        k += 1
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  # Made above game code's use of it, by a part's own method.
  def test_a_part_makes_its_scenes_parts
    agrees("builder.in_scene in a method of the game's", reads: %i[m], passes: 5, on: COMPILER) do
      AnswerSceneSetupPart.made = 0
      mode = 0
      k = m = 0
      make = ->(game, name) { game.in_scene(name) { AnswerSceneSetupPart.new } }
      one = make.call(self, :one)
      two = make.call(self, :two)
      scene(:one) do
        m += one.step
        mode = 1 if k == 2
      end
      scene(:two) { m += two.step * 100 }
      game_loop do
        k += 1
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  def test_game_code_is_no_place_for_it
    refused("in_scene in a scene", /`in_scene` in code that runs as the game plays cannot run on the console\..*setup, and runs one time.*To fix this, write it above `game_loop`/m, on: :compiled) do
      mode = k = 0
      scene(:one) do
        in_scene(:one) { 1 }
        k += 1
      end
      game_loop do
        case mode
        when 0, 1 then call :one
        end
        mode = k % 2
      end
    end
  end

  # The first build of a game knows no number a `case` picks scenes by, so no scene of it is picked.
  def test_a_scene_no_case_picks_is_refused_once_the_build_is_settled
    refused("in_scene(:two)", /`in_scene\(:two\)` at .* is for a scene that the game loop never picks/, on: :compiled) do
      mode = k = 0
      in_scene(:two) { 1 }
      scene(:one) { k += 1 }
      scene(:two) { k += 2 }
      game_loop do
        case mode
        when 0, 1 then call :one
        end
        mode = k % 2
      end
    end
  end
end
