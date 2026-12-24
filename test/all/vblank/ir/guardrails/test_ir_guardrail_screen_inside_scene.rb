# frozen_string_literal: true

require "test_helper"

require "stringio"

# A scene's `screen` says which screen the scene draws on, and it is read off the top of the
# scene's block: the screen changes as the scene takes over, before its scenery goes up,
# since changing the kind of screen wipes what was up. A `screen` anywhere else — under a test,
# or in a routine — changes the screen part way through a frame, after the scenery went up, and
# the scene shows nothing. A `screen` in the game loop is refused too where it gives another kind
# of screen than the game or one of its scenes shows.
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

  def test_a_screen_of_another_kind_in_the_game_loop_is_flagged
    findings = Check.new.detect(program do
      clear_screen :red
      tick = 0
      game_loop do
        screen :tiled if tick > 3
        tick += 1 # a write, so that tick is a number the game keeps
      end
    end)

    assert_equal 1, findings.length
    assert_equal :error, findings.first.severity
    assert_match(/The game loop has `screen :tiled`/, findings.first.message)
    assert_match(/scene of its own/, findings.first.message)
    assert_includes findings.first.source.to_s, File.basename(__FILE__), "it names the line"
  end

  def test_a_screen_in_the_game_loop_is_held_to_the_screen_of_each_scene
    findings = Check.new.detect(program do
      screen :tiled
      scene(:title) { screen :bitmap }
      state = 0
      game_loop do
        screen :tiled
        call({ 0 => :title }, number: state)
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
      end
    end)

    assert_equal 1, findings.length
    assert_match(/the scene :title has `screen :bitmap`/, findings.first.message)
  end

  def test_a_screen_of_the_same_kind_in_the_game_loop_is_left_alone
    tiled = program do
      screen :tiled
      game_loop { screen :tiled, backdrop: :blue }
    end
    painted = program do
      game_loop { screen :bitmap }
    end
    tear_free = program do
      screen :bitmap, tear_free: true
      game_loop { screen :bitmap, tear_free: true }
    end

    [tiled, painted, tear_free].each { |built| assert_empty Check.new.detect(built) }
  end

  # With no `screen` line above the loop, and each scene naming its own, nothing is shown on the
  # screen a game starts on, so a line in the loop is held to the scenes' screens alone.
  def test_a_line_of_the_screen_every_scene_names_is_left_alone_with_none_above_the_loop
    findings = Check.new.detect(program do
      scene(:title) { screen :tiled }
      scene(:play) { screen :tiled }
      state = 0
      game_loop do
        screen :tiled
        call({ 0 => :title, 1 => :play }, number: state)
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
      end
    end)

    assert_empty findings
  end

  def test_the_screen_a_game_starts_on_counts_where_a_scene_names_none
    findings = Check.new.detect(program do
      scene(:title) { screen :tiled }
      scene(:play) { nil }
      state = 0
      game_loop do
        screen :tiled
        call({ 0 => :title, 1 => :play }, number: state)
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
      end
    end)

    assert_equal 1, findings.length
    assert_match(/the game is on `screen :bitmap`/, findings.first.message)
  end

  def test_the_screen_a_game_starts_on_counts_where_it_is_painted_outside_the_scenes
    above = program do
      clear_screen :red
      scene(:title) { screen :tiled }
      state = 0
      game_loop do
        screen :tiled
        call({ 0 => :title }, number: state)
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
      end
    end
    in_a_routine = program do
      scene(:title) { screen :tiled }
      func(:wipe) { clear_screen :red }
      state = 0
      game_loop do
        screen :tiled
        call :wipe
        call({ 0 => :title }, number: state)
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
      end
    end

    [above, in_a_routine].each { |built| assert_equal 1, Check.new.detect(built).length }
  end

  # The other checks of the screen do not take the loop's line as the screen the game is on.
  def test_painting_then_a_tiled_screen_in_the_game_loop_stops_the_build_with_this_message_alone
    err = StringIO.new
    assert_raises(VBlank::ROMError) do
      VBlank.build("SCRN", console: :gba, out: StringIO.new, err: err) do
        clear_screen :red
        game_loop { screen :tiled }
      end
    end

    assert_match(/1 problem about this game/, err.string)
    assert_match(/The game loop has `screen :tiled`/, err.string)
    refute_match(/This game draws with/, err.string)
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
