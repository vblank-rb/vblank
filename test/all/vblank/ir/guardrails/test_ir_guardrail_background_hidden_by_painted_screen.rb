# frozen_string_literal: true

require "test_helper"

# Which `background` lines a build warns of, for running while a painted screen is up. A Game Boy
# Color shows nothing of any of them over that screen. A Game Boy Advance shows a line a scene
# runs, and nothing of one the game loop runs.
class TestIRGuardrailBackgroundHiddenByPaintedScreen < Minitest::Test
  Guardrails = VBlank::IR::Guardrails

  private def validator = Guardrails::Validator.new(checks: [Guardrails::Checks::BackgroundHiddenByPaintedScreen.new])

  private def warnings(program) = validator.run(program, autofix: false).warnings.map(&:message)

  # A game of tiles with a painted menu scene, whose `background` line is in a routine that
  # +called_from+ calls: the game :loop, the painted :menu, the tiled :room or the :setup.
  private def menu_program(console, called_from:)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    b.instance_eval do
      screen :tiled
      image(:a, "#" => :red) { "########\n" * 8 }
      tiles :t, "#" => :a
      func(:raise_field) { background :field, tiles: :t, map: ["#" * 20] }
      call :raise_field if called_from == :setup
      state = 0
      scene(:room) do
        screen :tiled
        call :raise_field if called_from == :room
      end
      scene(:menu) do
        screen :bitmap
        call :raise_field if called_from == :menu
      end
      game_loop do
        state = 1 if pressed(:select)
        call({ 0 => :room, 1 => :menu }, number: state)
        call :raise_field if called_from == :loop
      end
    end
    b.finalize_program
    b.program
  end

  def test_the_advance_warns_of_a_line_the_game_loop_runs
    said = warnings(menu_program(:gba, called_from: :loop))

    assert_equal 1, said.size
    assert_match(/Game Boy Advance shows nothing of the background/, said.first)
    assert_match(/call the line from the scene of that screen/, said.first)
  end

  def test_the_advance_does_not_warn_of_a_line_a_scene_or_the_setting_up_runs
    %i[menu room setup].each { |from| assert_empty warnings(menu_program(:gba, called_from: from)), "from #{from}" }
  end

  def test_the_color_warns_of_a_line_the_painted_scene_runs_too
    %i[loop menu].each do |from|
      assert_match(/Game Boy Color shows nothing of the background/, warnings(menu_program(:gbc, called_from: from)).first)
    end
  end

  def test_a_console_that_shows_the_line_gives_no_warning
    assert_empty warnings(menu_program(:dos, called_from: :loop))
  end
end
