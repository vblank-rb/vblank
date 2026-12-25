# frozen_string_literal: true

require "test_helper"

# A sprite shown over a painted screen (`sprite ..., over_picture: true`) needs the console's sprite
# layer on there, so a game with one has painted screens only.
class TestIRGuardrailSpriteOverPictureBesideTiles < Minitest::Test
  Guardrails = VBlank::IR::Guardrails

  private def validator = Guardrails::Validator.new(checks: [Guardrails::Checks::SpriteOverPictureBesideTiles.new])

  # A painted game with a gun over its picture, in a scene of its own, and a second scene on a
  # screen of +map_screen+.
  private def gun_program(map_screen:)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: game_console))
    b.instance_eval do
      screen :bitmap
      image(:gun, "#" => :white) { "########\n" * 8 }
      state = 0
      scene(:play) do
        screen :bitmap
        sprite :gun, at: [100, 100], over_picture: true
        clear_screen :black
      end
      scene(:map) { screen map_screen }
      game_loop do
        call({ 0 => :play, 1 => :map }, number: state)
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
      end
    end
    b.finalize_program
    b.program
  end

  private def refusal(program) = validator.run(program, autofix: false).errors.first&.message

  def test_a_sprite_over_a_painted_screen_beside_another_painted_one_is_fine
    assert_nil refusal(gun_program(map_screen: :bitmap))
  end

  def test_a_sprite_over_a_painted_screen_beside_a_tiled_scene_is_refused
    program = gun_program(map_screen: :tiled)

    assert_match(/sprite :gun is shown over_picture: true.*also has a tiled screen/, refusal(program))
  end

  # Played on each run's own build, which refuses it as the interpreter does.
  def test_playing_it_is_refused_too
    program = gun_program(map_screen: :tiled)

    error = assert_raises(VBlank::IR::ProgramError, VBlank::BuildError) { game_player.run(program, frames: 2) }
    assert_match(/painted screens only/, error.message)
  end

  # A sprite over the picture on the title only: a routine the game loop calls is no screen of
  # tiles beside it.
  def test_a_routine_the_loop_calls_after_a_title_with_a_sprite_over_it_builds
    game = VBlank.game("OVERTITLE", consoles: %i[gba]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      screen :bitmap
      sprite :a, at: [8, 8], over_picture: true
      wait_vblank
      screen :tiled
      background :field, tiles: :t, map: ["aa"] * 2
      ticks = 0
      func(:count) { ticks += 1 }
      game_loop { call :count }
    end
    out = StringIO.new

    assert game.build_rom(console: :gba, out: out, err: out, profile: false)
  end
end
