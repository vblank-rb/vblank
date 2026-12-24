# frozen_string_literal: true

require "test_helper"

require "stringio"

# A scene's `screen` says which screen the scene draws on, and it is read off the top of the
# scene's block: the screen changes as the scene takes over, before its scenery goes up,
# since changing the kind of screen wipes what was up. A `screen` anywhere else — under a test,
# or in a routine — changes the screen part way through a frame, after the scenery went up, and
# the scene shows nothing.
class TestIRGuardrailScreenInsideScene < Minitest::Test
  Check = VBlank::IR::Guardrails::Checks::ScreenInsideScene

  private def program(&block)
    b = Builder.new
    b.instance_eval(&block)
    b.finalize_program
    b.program
  end

  def test_a_screen_under_a_test_in_a_scene_is_flagged
    findings = Check.new.detect(program do
      screen :tiled
      tick = 0
      scene(:title) { screen :bitmap if tick > 3 }
      state = 0
      game_loop do
        tick += 1 # a write, so that tick is a number the game keeps
        call({ 0 => :title }, number: state)
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
      end
    end)

    assert_equal 1, findings.length
    assert_equal :error, findings.first.severity
    assert_match(/:title/, findings.first.message)
  end

  def test_a_screen_in_a_routine_is_flagged
    findings = Check.new.detect(program do
      screen :tiled
      func(:switch) { screen :bitmap }
      scene(:title) { call :switch }
      state = 0
      game_loop do
        call({ 0 => :title }, number: state)
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
      end
    end)

    assert_equal 1, findings.length
    assert_match(/:switch/, findings.first.message)
  end

  def test_a_screen_at_the_top_of_a_scene_or_of_the_game_is_left_alone
    findings = Check.new.detect(program do
      screen :tiled
      scene(:title) { screen :bitmap }
      scene(:play) { nil }
      state = 0
      game_loop do
        call({ 0 => :title, 1 => :play }, number: state)
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
      end
    end)

    assert_empty findings
  end

  def test_the_build_stops_and_explains
    err = StringIO.new
    assert_raises(VBlank::ROMError) do
      VBlank.build("SCRN", console: :gba, out: StringIO.new, err: err) do
        screen :tiled
        tick = 0
        scene(:title) { screen :bitmap if tick > 3 }
        state = 0
        game_loop do
          tick += 1 # a write, so that tick is a number the game keeps
          call({ 0 => :title }, number: state)
          state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
        end
      end
    end

    assert_match(/top of/, err.string, "it says where the screen goes instead")
  end
end
