# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that works a field out and then clamps it in place, as a status bar does for a face.
class FacePicker
  BANDS = 5
  attr_reader :face

  def initialize = @face = 0

  def known_pick
    @face = 7
    @face.clamp! 0, BANDS - 1
  end

  def pick(health)
    @face = (health * BANDS) / 101
    @face = BANDS - 1 - @face
    @face.clamp! 0, BANDS - 1
  end
end

# `clamp!` on a number the game works out. Ruby's Integer has none, so the answer is the game's own.
class TestClampBangOfANumberTheGameWorksOut < Minitest::Test
  include RubyAnswers

  def test_a_field_set_from_arithmetic_then_clamped_in_place
    program = built_program(:compiled) do
      face = 0
      picker = FacePicker.new
      game_loop do
        face += 7
        picker.pick(face - 10)
        draw_number picker.face, 10, 10, :white
      end
    end
    assert game_player.run(program, frames: 4)
  end

  def test_a_field_the_build_knows_clamped_in_place
    program = built_program(:compiled) do
      picker = FacePicker.new
      got = 0
      game_loop do
        picker.known_pick
        got = picker.face
      end
    end
    assert_equal 4, VBlank::IR::Backends::Reference.new.run(program, frames: 2)[:got]
  end
end
