# frozen_string_literal: true

require "test_helper"

# What `fade` refuses of `by:` and `back_by:`, and what a console that does not make them yet says.
class TestFadeByStepsRefusals < Minitest::Test
  private def built(console = :gbc, &block)
    VBlank.game("FADE", consoles: [console]) do
      screen :tiled
      image :brick, width: 8, height: 8, data: Array.new(64, :red)
      tiles :ground, "#" => :brick
      background :field, tiles: :ground, map: ["#" * 32] * 32
      level = 0
      game_loop do
        level += 1 if pressed(:a) # a write, so that level is a number the game keeps
        instance_exec(level, &block)
      end
    end.build_rom(console: console, profile: false, err: nil)
  end

  private def assert_refused(phrase, &block)
    error = assert_raises(ArgumentError) { built(&block) }
    assert_includes error.message, phrase
  end

  def test_a_written_amount_outside_0_to_31_is_refused
    assert_refused("from 0 to 31") { |_| fade :white, by: 32 }
    assert_refused("from 0 to 31") { |_| fade :white, back_by: -1 }
  end

  def test_a_fraction_is_refused
    assert_refused("whole number") { |_| fade :white, by: 2.5 }
    assert_refused("whole number") do |level|
      part = 1.5
      part += 1.0 if pressed(:a) # a write, so that part is a number the game keeps
      fade :white, back_by: part
    end
  end

  def test_two_amounts_are_refused
    assert_refused("not both") { |_| fade :white, by: 1, back_by: 2 }
    assert_refused("not both") { |_| fade :white, 50, by: 1 }
  end

  def test_a_place_to_hold_the_fade_to_is_refused
    assert_refused("under:") { |_| fade :white, by: 1, under: :ui }
    assert_refused("inside:") { |_| fade :white, by: 1, inside: [0, 0, 8, 8] }
    assert_refused("outside:") { |_| fade :white, back_by: 1, outside: [0, 0, 8, 8] }
  end

  # The Advance's plain painted screen keeps a colour in every pixel, so it has no list of
  # colours to move, and says how to get one.
  def test_a_plain_painted_screen_on_the_advance_is_refused_with_the_way_out
    program = VBlank.game("FADE", consoles: %i[gba]) do
      screen :bitmap
      pass = 0
      game_loop do
        pass += 1
        fade :white, by: pass
      end
    end.program(console: :gba)
    error = assert_raises(VBlank::IR::Guardrails::ValidationError) do
      VBlank::IR::ProgramChecks.findings_for!(program).raise_on_error!
    end

    assert_includes error.message, "tear_free: true"
    assert_includes error.message, "by:"
  end

  # A fade of part of the screen is refused in words about that alone, and says nothing of `by:`.
  def test_a_fade_of_part_of_the_screen_is_refused_without_a_word_about_by
    %i[gbc snes genesis].each do |console|
      %i[under inside outside].each do |place|
        held = place == :under ? :ui : [0, 0, 8, 8]
        message = part_fade_refusal(console, place => held)
        at = "#{console} #{place}:"

        assert_includes message, "fades part of the screen", at
        assert_includes message, "screen", at
        refute_includes message, "by:", at
        refute_includes message, "back_by", at
      end
    end
  end

  def test_nil_is_refused_for_by_and_back_by
    assert_refused("nil") { |_| fade :white, by: nil }
    assert_refused("nil") { |_| fade :white, back_by: nil }
    assert_refused("not both") { |_| fade :white, by: 1, back_by: nil }
  end

  def test_a_game_for_more_consoles_can_choose_by_the_console
    program = VBlank.game("FADE", consoles: %i[gba gbc]) do
      screen :tiled
      image :brick, width: 8, height: 8, data: Array.new(64, :red)
      tiles :ground, "#" => :brick
      background :field, tiles: :ground, map: ["#" * 32] * 32
      level = 0
      game_loop do
        level += 1 if pressed(:a) # a write, so that level is a number the game keeps
        if built_for?(:gbc)
          fade :white, by: level
        else
          fade :white, level * 100 / 31
        end
      end
    end.program(console: :gba)

    VBlank::IR::ProgramChecks.findings_for!(program).raise_on_error!
  end

  def test_a_full_fade_written_alone_is_never_lifted
    assert_includes warnings_of { |_| fade :white, by: 31 }, "never fades back"
    assert_includes warnings_of { |_| fade :white, back_by: 0 }, "back_by: 31"
    assert_includes warnings_of { |_| fade :black, back_by: 0 }, "never fades back"
    out_and_out = warnings_of { |_| fade :white, by: 31; fade :white, back_by: 0 }
    assert_includes out_and_out, "never fades back"
  end

  def test_a_fade_that_something_lifts_or_the_game_works_out_is_not_warned_about
    out_and_back = warnings_of { |_| fade :white, by: 31; fade :white, back_by: 31 }
    refute_includes out_and_back, "never fades back"
    refute_includes warnings_of { |_| fade :white, back_by: 31 }, "never fades back"
    refute_includes warnings_of { |level| fade :white, by: level }, "never fades back"
    refute_includes warnings_of { |level| fade :white, back_by: level }, "never fades back"
    refute_includes warnings_of { |_| fade :white, by: 30 }, "never fades back"
  end

  private def part_fade_refusal(console, held)
    program = VBlank.game("FADE", consoles: [console]) do
      screen :tiled
      image :brick, width: 8, height: 8, data: Array.new(64, :red)
      tiles :ground, "#" => :brick
      background :field, tiles: :ground, map: ["#" * 32] * 32
      layers :field, :ui
      game_loop { fade :white, 50, **held }
    end.program(console: console)
    error = assert_raises(VBlank::IR::Guardrails::ValidationError, "#{console} #{held}") do
      VBlank::IR::ProgramChecks.findings_for!(program).raise_on_error!
    end
    error.message
  end

  private def warnings_of(&block)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      screen :tiled
      level = 0
      game_loop do
        level += 1 if pressed(:a) # a write, so that level is a number the game keeps
        instance_exec(level, &block)
      end
    end
    builder.finalize_program
    VBlank::IR::Guardrails::Checks::FadeNeverLifted.new.detect(builder.program).map(&:message).join("\n")
  end
end
