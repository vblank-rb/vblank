# frozen_string_literal: true

require "test_helper"
require "all/vblank/console/answer_cases"

# The verbs of the reference's drawing page (.claude/dsl/drawing.md) that a console answers on its
# own, one case each (AnswerCases says what a case is held to).
class TestDrawingAnswers < Minitest::Test
  include AnswerCases

  # What a build says, with its refusal lifted, of a light it does not make, and of an iris, which
  # is the light closing.
  NO_LIGHT = { gbc: "no writer here for :shade_outside",
               snes: "no writer here for :shade_outside",
               genesis: "no writer here for :shade_outside",
               ps1: "part of fades, lights" }.freeze
  VBlank::Testing::InRactors.share_constants(self)

  # A red field, a light in the middle of it, and the screen's backdrop everywhere else.
  def test_spotlight
    assert_answer :spotlight, shows: { [120, 80] => :red, [4, 4] => :blue }, stops: NO_LIGHT, without: red_field do
      screen :tiled, backdrop: :blue
      image :wall, width: 8, height: 8, data: Array.new(64, :red)
      tiles :ground, "#" => :wall
      background :field, tiles: :ground, map: Array.new(32, "#" * 32)
      game_loop do
        spotlight at: [120, 80], radius: 20, outside: :nothing
      end
    end
  end

  # A light three quarters dark: the field outside it shows at a quarter of its colour.
  def test_spotlight_partly_dark
    dimmed = VBlank::Graphics::Color.rgb(8, 0, 0)
    words = "make a partly dark light yet"
    assert_answer :spotlight, limit: :partly_dark_light, says: { dos: words },
                              shows: { [120, 80] => :red, [4, 4] => dimmed },
                              stops: NO_LIGHT.merge(dos: words), without: red_field do
      screen :tiled, backdrop: :blue
      image :wall, width: 8, height: 8, data: Array.new(64, :red)
      tiles :ground, "#" => :wall
      background :field, tiles: :ground, map: Array.new(32, "#" * 32)
      game_loop do
        spotlight at: [120, 80], radius: 20, dark: 75
      end
    end
  end

  private def red_field
    proc do
      screen :tiled, backdrop: :blue
      image :wall, width: 8, height: 8, data: Array.new(64, :red)
      tiles :ground, "#" => :wall
      background :field, tiles: :ground, map: Array.new(32, "#" * 32)
      game_loop {}
    end
  end

  # Partly closed: the corner is dark and the middle is not yet.
  def test_iris_out
    assert_answer :iris_out, shows: { [120, 80] => :red, [4, 4] => :black }, frames: 16, stops: NO_LIGHT,
                             without: red_field do
      screen :tiled, backdrop: :blue
      image :wall, width: 8, height: 8, data: Array.new(64, :red)
      tiles :ground, "#" => :wall
      background :field, tiles: :ground, map: Array.new(32, "#" * 32)
      started = 0
      game_loop do
        iris_out at: [120, 80], from: 100, frames: 30 if started == 0
        started = 1
      end
    end
  end

  # Partly open: the middle shows and the corner does not yet.
  def test_iris_in
    assert_answer :iris_in, shows: { [120, 80] => :red, [4, 4] => :black }, frames: 16, stops: NO_LIGHT,
                            without: red_field do
      screen :tiled, backdrop: :blue
      image :wall, width: 8, height: 8, data: Array.new(64, :red)
      tiles :ground, "#" => :wall
      background :field, tiles: :ground, map: Array.new(32, "#" * 32)
      started = 0
      game_loop do
        iris_in if started == 0
        started = 1
      end
    end
  end

  # With no circle closed, the mark stands at 100.
  def test_iris_shut
    assert_answer :iris_shut?, shows: { [101, 44] => :red }, stops: NO_LIGHT, without: mark_at(40) do
      screen :tiled, backdrop: :blue
      image :mark, width: 8, height: 8, data: Array.new(64, :red)
      mark = sprite :mark, at: [0, 40]
      game_loop do
        mark.x = iris_shut? ? 40 : 100
      end
    end
  end

  private def mark_at(x)
    proc do
      screen :tiled, backdrop: :blue
      image :mark, width: 8, height: 8, data: Array.new(64, :red)
      sprite :mark, at: [x, 40]
      game_loop {}
    end
  end

  # An eight by eight mark grows to twice its size about its middle, so it reaches past its box.
  def test_pulse
    assert_answer :pulse, shows: { [38, 44] => :red }, frames: 9, without: mark_at(40),
                          says: { ps1: "a sprite that turns or resizes", gbc: "cannot resize a sprite",
                                  snes: "cannot resize a sprite", genesis: "cannot resize a sprite" },
                          stops: { ps1: "turns or resizes a sprite" } do
      screen :tiled, backdrop: :blue
      image :mark, width: 8, height: 8, data: Array.new(64, :red)
      mark = sprite :mark, at: [40, 40]
      pulse mark, to: 2, over: 0.25
      game_loop {}
    end
  end
end
