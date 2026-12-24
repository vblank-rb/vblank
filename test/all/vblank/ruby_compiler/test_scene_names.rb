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

  FIRST_SCENE = :title

  # No line changes what picks here yet. The scene still runs on every pass, as in Ruby.
  def test_a_name_no_line_changes_picks_its_scene
    agrees("call mode, never set again", reads: %i[m], passes: 4, on: COMPILER) do
      mode = :title
      m = 0
      scene(:title) { m += 1 }
      scene(:play) { m += 10 }
      game_loop { call mode }
    end
  end

  def test_a_number_no_line_changes_picks_its_scene
    agrees("case state, never set again", reads: %i[m], passes: 4, on: COMPILER) do
      state = 1
      m = 0
      scene(:title) { m += 1 }
      scene(:play) { m += 10 }
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :play
        end
      end
    end
  end

  def test_a_constant_name_picks_its_scene
    agrees("call FIRST_SCENE", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      scene(:title) { m += 1 }
      game_loop { call TestSceneNames::FIRST_SCENE }
    end
  end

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
    stops("call mode, mode :none", /`call` names no routine of the game/, passes: 6, on: COMPILER) do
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

  # A scene below the loop is one of the game's, and one a Symbol never holds runs on no pass.
  def test_a_symbol_may_name_a_scene_declared_below_the_loop
    played = played_game(4, :compiled) do
      mode = :play
      k = m = 0
      game_loop do
        k += 1
        call mode
        mode = :title if k == 2
      end
      scene(:play) { m += 10 }
      scene(:title) { m += 1 }
    end

    assert_equal 22, played[:m]
  end

  def test_what_call_of_a_symbol_is_refused_for
    agrees("a func's name", reads: %i[m], passes: 6, on: COMPILER) do
      mode = :title
      k = m = 0
      func(:jump) { m += 1 }
      scene(:title) { m += 10 }
      game_loop do
        k += 1
        mode = :jump if k == 3
        call mode
      end
    end
    refused("its answer used", /The answer of `call`/, on: :compiled) do
      mode = :title
      k = m = 0
      scene(:title) { m += 1 }
      game_loop do
        k += 1
        mode = :none if k == 9
        m += 1 if call(mode)
      end
    end
    refused("a number among the Symbols", /`when 1` is not a Symbol/, on: :compiled) do
      mode = :title
      k = m = 0
      scene(:title) { m += 1 }
      game_loop do
        k += 1
        mode = :none if k == 9
        case mode
        when 1 then call :title
        when :title then call :title
        end
      end
    end
  end

  # A func that shares its name with a Symbol some other place holds is none of the call's.
  def test_a_func_named_as_another_place_s_symbol
    agrees("call mode, beside move = :jump", reads: %i[m], passes: 8, on: COMPILER) do
      mode = :title
      move = :stand
      k = m = 0
      func(:jump) { m += 100 }
      scene(:title) { m += 1 }
      scene(:play) { m += 10 }
      game_loop do
        k += 1
        move = :jump if k == 2
        mode = k.odd? ? :play : :title
        call mode
        call :jump if move == :jump
      end
    end
  end

  # A Symbol read from an Array the game never changes is one of that Array's.
  def test_a_scene_s_name_read_from_an_array
    agrees("mode = order[k % 2]", reads: %i[m], passes: 8, on: COMPILER) do
      order = %i[title play]
      mode = :title
      move = :stand
      k = m = 0
      func(:jump) { m += 100 }
      scene(:title) { m += 1 }
      scene(:play) { m += 10 }
      game_loop do
        k += 1
        move = :jump if k == 2
        mode = order[k % 2]
        mode = order[k - 3] || :play if k > 4
        call mode
        call :jump if move == :jump
      end
    end
    agrees("order holds :jump", reads: %i[m], passes: 6, on: COMPILER) do
      order = %i[title jump]
      mode = :title
      k = m = 0
      func(:jump) { m += 100 }
      scene(:title) { m += 1 }
      game_loop do
        k += 1
        mode = order[k % 2]
        call mode
      end
    end
  end

  def test_a_symbol_called_in_a_game_with_no_scene_runs_the_func
    agrees("call mode", reads: %i[k], passes: 8, on: COMPILER) do
      mode = :one
      k = 0
      func(:one) { k += 1 }
      func(:two) { k += 2 }
      game_loop do
        mode = :two if k == 5
        call mode
      end
    end
  end
end
