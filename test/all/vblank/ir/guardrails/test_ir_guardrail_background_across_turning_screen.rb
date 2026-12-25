# frozen_string_literal: true

require "test_helper"

require "stringio"

# A setting up that puts up a background and then changes between the tiled screen and the
# turning one: the Advance loses the background there, so its build refuses the game.
class TestIRGuardrailBackgroundAcrossTurningScreen < Minitest::Test
  def test_a_background_put_up_before_the_screen_starts_or_stops_turning_is_refused
    { tiled: :rotozoom, rotozoom: :tiled }.each do |first, second|
      said = refusal([first, :background, second])

      assert_includes said, "This `screen :#{second}` line comes after a `background` line", first.to_s
    end
  end

  def test_a_painted_screen_between_the_two_is_refused_too
    assert_includes refusal(%i[tiled background bitmap rotozoom]), "comes after a `background` line"
  end

  def test_a_routine_that_puts_up_the_background_is_followed
    assert_includes refusal(%i[tiled routine rotozoom]), "comes after a `background` line"
  end

  def test_a_background_put_up_after_the_change_builds
    assert_nil refusal(%i[rotozoom tiled background])
    assert_nil refusal(%i[tiled rotozoom background])
  end

  def test_a_background_after_the_change_makes_it_a_warning
    [%i[tiled background rotozoom second], %i[rotozoom background tiled second]].each do |steps|
      out = StringIO.new

      assert turning_game(steps).build_rom(console: :gba, out: out, err: out, profile: false), steps.first.to_s
      assert_includes out.string.gsub(/\s+/, " "), "the backdrop shows", steps.first.to_s
    end
  end

  # The last change carries the background the middle one put up, with nothing after it.
  def test_a_change_back_with_no_background_after_it_is_refused
    assert_includes refusal(%i[tiled background rotozoom second tiled]), "This `screen :tiled` line"
    assert_includes refusal(%i[rotozoom background tiled second rotozoom]), "This `screen :rotozoom` line"
  end

  def test_a_screen_line_that_names_the_screen_already_up_is_not_a_change
    assert_nil refusal(%i[tiled background rotozoom second rotozoom])
  end

  private def refusal(steps)
    out = StringIO.new
    turning_game(steps).build_rom(console: :gba, out: out, err: out, profile: false)
    nil
  rescue VBlank::StoppedByChecks
    out.string.gsub(/\s+/, " ")
  end

  private def turning_game(steps)
    VBlank.game("TURNINGSETUP", consoles: %i[gba]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      map = ["a" * 16] * 16
      func(:raise_field) { background :field, tiles: :t, map: map } if steps.include?(:routine)
      steps.each do |step|
        case step
        when :background then background :field, tiles: :t, map: map
        when :routine then call :raise_field
        when :second then background :turned, tiles: :t, map: map
        else screen step
        end
      end
      game_loop {}
    end
  end
end
