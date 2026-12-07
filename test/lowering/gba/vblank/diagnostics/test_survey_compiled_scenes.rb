# frozen_string_literal: true

require "test_helper"

require "stringio"

# A screen written as a class, run by `update`, that adds to what the game holds.
class SurveyScreen < VBlank::Scene
  def initialize(total, by)
    @total = total
    @by = by
  end

  def update = 20.times { @total.n += @by }
end

# What the screens add to.
class SurveyTotal
  attr_accessor :n

  def initialize = @n = 0
end

# A game on the plain Ruby compiler picks its screen with an ordinary `case` in its game loop. Measuring a
# build plays each screen on its own, so the work each does is known where the routines are placed: a game
# measured at only one of its screens puts the others' code by the shape of the program, not by what it costs.
class TestSurveyCompiledScenes < Minitest::Test
  Profiler = VBlank::Diagnostics::Profiler

  private def rom
    game = VBlank.game "CSURVEY", consoles: %i[gba], plain_ruby: :compiled do
      screen :bitmap
      mode = 0
      k = 0
      m = 0
      scene(:title) { m += 1 }
      scene(:play) { 20.times { m += 3 } }
      scene(:over) { m += 5 }
      game_loop do
        k += 1
        mode = 1 if k == 3
        mode = 2 if k == 6
        case mode
        when 0 then call :title
        when 1 then call :play
        when 2 then call :over
        end
      end
    end
    game.build_rom(out: StringIO.new, err: StringIO.new, profile: false)
  end

  def test_every_screen_of_a_compiled_game_is_measured
    require_emulator!
    survey = Profiler.survey_scenes(rom, frames: 8)

    assert_equal %i[over play title], survey.scenes.keys.compact.sort, "each screen is played on its own"
  end

  # The screens are classes the game loop runs with `update` where a variable of the game says which is up: the
  # compiled game holds no `case` of its own on that variable.
  private def rom_of_screen_classes(number_first: false)
    game = VBlank.game "CSURVEYB", consoles: %i[gba], plain_ruby: :compiled do
      screen :bitmap
      total = SurveyTotal.new
      screens = { 0 => scene(SurveyScreen, total, 1), 1 => scene(SurveyScreen, total, 2), 2 => scene(SurveyScreen, total, 3) }
      now = 0
      k = 0
      game_loop do
        k += 1
        now = 1 if k == 3
        now = 2 if k == 6
        showing = now
        if number_first
          screens.each { |number, shown| shown.update if number == showing }
        else
          screens.each { |number, shown| shown.update if showing == number }
        end
      end
    end
    game.build_rom(out: StringIO.new, err: StringIO.new, profile: false)
  end

  def test_every_screen_class_of_a_compiled_game_is_measured
    require_emulator!
    survey = Profiler.survey_scenes(rom_of_screen_classes, frames: 8)

    assert_equal 3, survey.scenes.keys.compact.size, "each screen is played on its own: #{survey.scenes.keys.inspect}"
  end

  def test_a_screen_picked_by_the_number_written_first_is_measured_too
    require_emulator!
    survey = Profiler.survey_scenes(rom_of_screen_classes(number_first: true), frames: 8)

    assert_equal 3, survey.scenes.keys.compact.size, "each screen is played on its own: #{survey.scenes.keys.inspect}"
  end

  # A screen run by `update` is held by the tests above it, so `scene:` names it as it names a `case`'s.
  def test_a_profile_can_hold_a_screen_class_of_a_compiled_game
    require_emulator!
    built = rom_of_screen_classes
    names = Profiler.survey_scenes(built, frames: 8).scenes.keys.compact

    measured = built.profile(format: :json, out: StringIO.new, scene: names.last, frames: 8)

    assert_operator measured.fps, :>, 0
  end

  def test_each_screen_counts_the_variables_it_touched
    require_emulator!
    survey = Profiler.survey_scenes(rom, frames: 8)

    assert_operator survey.scenes.fetch(:play).variable_touches.size, :>, 0, "the play screen reads and writes the game's numbers"
    assert survey.scenes.fetch(:play).variable_touches.values.all?(&:positive?), "only variables that were touched are named"
  end
end
