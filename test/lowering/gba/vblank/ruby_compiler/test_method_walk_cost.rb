# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# What walking a library method that a game calls many times costs the build (RubyCompiler::Exits).
# A method is walked at each call, and what is worked out from its tree alone is worked out once for
# a build.
class TestMethodWalkCost < Minitest::Test
  include RubyAnswers

  def test_the_places_in_expressions_of_a_method_are_worked_out_once_for_a_build
    few = places_worked_out_for { recoloured(2) }
    many = places_worked_out_for { recoloured(8) }

    assert_operator few, :>, 0
    assert_equal few, many, "four times the calls of a recolouring walked the places of each method #{many} times against #{few}"
  end

  private

  # The nodes whose places in expressions are worked out while +build+ builds the game it returns.
  def places_worked_out_for(&build)
    Ractor.current[:method_walk_places] = 0
    trace = TracePoint.new(:call) { |point| Ractor.current[:method_walk_places] += 1 if point.method_id == :expression_places }
    trace.enable(target_thread: Thread.current, &build)
    Ractor.current[:method_walk_places]
  end

  # A game that draws a background with another list of colours as many times as +calls+ says, 2 or
  # 8.
  def recoloured(calls)
    built_program(:compiled) do
      screen :tiled
      colors :city, [:transparent, :gray]
      image(:city_art, colors: :city, width: 8, height: 8, places: Array.new(64, 1))
      tiles :city_tiles, "#" => :city_art
      city = background :city_layer, tiles: :city_tiles, map: Array.new(4) { "#" * 32 }
      walk = color_walk(:city, from: :black, steps: 20)
      step = 0
      game_loop do
        city.draw_with walk, showing: step
        city.draw_with walk, showing: step + 1
        if calls == 8
          city.draw_with walk, showing: step + 2
          city.draw_with walk, showing: step + 3
          city.draw_with walk, showing: step + 4
          city.draw_with walk, showing: step + 5
          city.draw_with walk, showing: step + 6
          city.draw_with walk, showing: step + 7
        end
        step += 1
      end
    end
  end
end
