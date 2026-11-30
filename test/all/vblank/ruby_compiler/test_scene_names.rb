# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that keeps which scene the game is on.
class SceneNameKeeper
  def initialize(mode) = @mode = mode
  attr_accessor :mode
end

# A Symbol the game keeps picks the scene that runs: a `case` of Symbols, and `call mode`.
class TestSceneNames < Minitest::Test
  include RubyAnswers

  def test_a_case_of_symbols_picks_scenes
    agrees("case mode when :one then call :title", reads: %i[m], passes: 10, on: COMPILER) do
      mode = :one
      k = m = 0
      scene :title do
        m += 1
        mode = :two if k % 3 == 0
      end
      scene :play do
        m += 10
        mode = :one if k % 4 == 0
      end
      game_loop do
        k += 1
        case mode
        when :one then call :title
        when :two, :three then call :play
        end
      end
    end
  end

  def test_a_symbol_called_runs_the_scene_it_names
    agrees("mode ||= :title; call mode; call keeper.mode", reads: %i[m], passes: 10, on: COMPILER) do
      mode = nil
      keeper = SceneNameKeeper.new(:title)
      k = m = 0
      scene :title do
        m += 1
        mode = :play if k % 3 == 0
        keeper.mode = :play if k == 5
      end
      scene :play do
        m += 10
        mode = :title if k % 4 == 0
      end
      game_loop do
        k += 1
        mode ||= :title
        if k.even?
          call keeper.mode
        else
          call mode
        end
      end
    end
  end

  def test_a_symbol_that_names_no_scene_stops_the_game
    stops("call mode, mode :none", /`call` is given a name that is no scene/, passes: 6, on: COMPILER) do
      mode = :title
      k = m = 0
      scene(:title) { m += 1 }
      game_loop do
        k += 1
        mode = :none if k == 3
        call mode
      end
    end
    stops("call mode, mode nil", /`call` is given nil, and it needs a name/, passes: 6, on: COMPILER) do
      mode = :title
      k = m = 0
      scene(:title) { m += 1 }
      game_loop do
        k += 1
        mode = nil if k == 3
        call mode
      end
    end
  end

  def test_a_symbol_called_in_a_game_with_no_scene_is_refused
    refused("call mode", /in a game with no scene/, on: :compiled) do
      mode = :one
      k = 0
      func(:one) { k += 1 }
      game_loop do
        mode = :two if k == 5
        call mode
      end
    end
  end
end
