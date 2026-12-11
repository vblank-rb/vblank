# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `Graphics::Color.rgb(1, 9, 3)` and `Color.resolve(:red)` given numbers and names written out are
# one number, whether the line is in setup or in a scene's own lines. Held to Ruby's answer.
class TestColorOfKnownNumbers < Minitest::Test
  include RubyAnswers

  def test_rgb_of_written_numbers_in_a_scene
    agrees("Color.rgb(3, 5, 7) in a scene", reads: %i[a], passes: 4, on: COMPILER) do
      a = 0
      mode = :one
      scene :one do
        a = VBlank::Graphics::Color.rgb(3, 5, 7)
        mode = :two
      end
      scene :two do
        mode = :one
      end
      game_loop do
        case mode
        when :one then call :one
        when :two then call :two
        end
      end
    end
  end

  def test_rgb_of_a_loop_s_numbers_in_a_scene
    agrees("Color.rgb(n, 9, 31 - n) in a scene", reads: %i[a], passes: 4, on: COMPILER) do
      a = 0
      mode = :one
      scene :one do
        3.times { |n| a += VBlank::Graphics::Color.rgb(n, 9, 31 - n) }
        mode = :two
      end
      scene :two do
        mode = :one
      end
      game_loop do
        case mode
        when :one then call :one
        when :two then call :two
        end
      end
    end
  end

  def test_a_color_name_resolved_in_a_scene
    agrees("Color.resolve(:red) in a scene", reads: %i[a], passes: 4, on: COMPILER) do
      a = 0
      mode = :one
      scene :one do
        a = VBlank::Graphics::Color.resolve(:red)
        mode = :two
      end
      scene :two do
        mode = :one
      end
      game_loop do
        case mode
        when :one then call :one
        when :two then call :two
        end
      end
    end
  end
end
