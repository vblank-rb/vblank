# frozen_string_literal: true

require "test_helper"

# The same bend as a scene of the game's: the console is told where each band starts from
# `initialize`, and `update` moves the lower band.
class SNESRowBandsTitle < VBlank::Scene
  def initialize(split)
    @upper = 0
    @lower = 0
    layer = background :logo, tiles: :set, map: "####"
    layer.scroll_each_row { |row| row >= split ? @lower - @upper : 0 }
  end

  def update
    @lower += 1
  end
end

# A background split into bands of rows costs a game little, in a scene or out of one: the console
# is told where each band starts, and not every line. This pass nearly fills its frame with no bend
# at all, and it keeps its frame with one.
class TestSNESRowBands < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  STEPS = 320
  ART = (["#.#.#.#."] * 8).join("\n").freeze

  private def game(inside_scene:)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :snes))
    steps = STEPS
    b.instance_eval do
      screen :tiled
      image(:dot, "#" => :white, "." => :blue) { ART }
      tiles :set, "#" => :dot
      split = 100
      work = 0
      if inside_scene
        title = scene SNESRowBandsTitle, split
        game_loop do
          title.update
          repeat(steps) { work += 1 }
        end
      else
        # `var`: a plain number is settled when the game is built, and the bend would not read it as
        # the screen is drawn.
        upper = var :upper, 0
        lower = 0
        layer = background :logo, tiles: :set, map: "####"
        layer.scroll_each_row { |row| row >= split ? lower - upper : 0 }
        game_loop do
          repeat(steps) { work += 1 }
          lower += 1
        end
      end
    end
    b.finalize_program
    b.program
  end

  private def long_passes(program)
    run = SNES::HeadlessRun.new.run(program, frames: 100)
    (40...100).select { |pass| run.frames_took(pass) > 1 }
  end

  def test_a_two_band_scroll_keeps_a_busy_pass_on_its_frame
    assert_empty long_passes(game(inside_scene: false))
  end

  def test_a_two_band_scroll_in_a_scene_keeps_a_busy_pass_on_its_frame
    assert_empty long_passes(game(inside_scene: true))
  end
end
