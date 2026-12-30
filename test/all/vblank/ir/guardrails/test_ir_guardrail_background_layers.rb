# frozen_string_literal: true

require "test_helper"

# More background layers than the console can stack.
#
# The console arranges its tile layers one of two ways: four that scroll and none that
# turn, or two that scroll plus one that turns and resizes. A game that declares more
# than the arrangement holds has a layer with nowhere to go, and a layer with nowhere
# to go is simply not drawn — which looks like a bug in the art rather than a budget.
#
# Until this check existed the refusal came out of the ROM lowering, so it reached only
# a game that built a cartridge. A game's own tests run on the headless interpreter,
# where the same program drew as many layers as it liked and said nothing — a green
# suite and a build that fails, over a fact about the console that was knowable the
# whole time.
class TestIRGuardrailBackgroundLayers < Minitest::Test
  Guardrails = VBlank::IR::Guardrails

  private def validator
    Guardrails::Validator.new(checks: [Guardrails::Checks::TooManyBackgroundLayers.new])
  end

  private def filled_map(cols, rows) = Array.new(rows) { "#" * cols }

  # Five scrolling layers where the console stacks four.
  private def five_scrolling_layers
    b = Builder.new
    map = filled_map(30, 20)
    b.instance_eval do
      screen :tiled
      image(:i_blue, "#" => :blue) { "########\n" * 8 }
      tiles :t, "#" => :i_blue
      %i[one two three four five].each { |name| background name, tiles: :t, map: map }
      halt
    end
    b.finalize_program
    b.program
  end

  # The mixed arrangement, where the room is smaller: +scrolling+ plain layers beside
  # one that resizes.
  private def scrolling_layers_beside_a_turning_one(scrolling)
    b = Builder.new
    map = filled_map(30, 20)
    square = filled_map(32, 32)
    b.instance_eval do
      screen :tiled
      image(:i_blue, "#" => :blue) { "########\n" * 8 }
      tiles :t, "#" => :i_blue
      scrolling.each { |name| background name, tiles: :t, map: map }
      background(:spin, tiles: :t, map: square).scale(1.0)
      halt
    end
    b.finalize_program
    b.program
  end

  def test_more_scrolling_layers_than_the_console_stacks_is_refused
    report = validator.run(five_scrolling_layers, autofix: false)

    refute report.ok?, "five scrolling backgrounds fit no arrangement the console has"
    message = report.errors.first.message
    assert_match(/shows 5 scrolling backgrounds at one time/, message, "it says how many are on screen at once")
    assert_match(/:five/, message, "...and names them")
    assert_match(/4 scrolling backgrounds/, message, "...and how many the console stacks")
  end

  # The smaller count. Once a layer turns there are two scrolling ones rather than
  # four, so a third has nowhere to go — and the message has to say which background
  # cost it the other two, or the count looks arbitrary.
  def test_a_third_scrolling_layer_beside_a_turning_one_is_refused
    report = validator.run(scrolling_layers_beside_a_turning_one(%i[one two three]), autofix: false)

    refute report.ok?
    message = report.errors.first.message
    assert_match(/shows 3 scrolling backgrounds at one time/, message, "it says how many are on screen at once")
    assert_match(/shows 2 scrolling backgrounds at one time/, message, "...and how many fit beside a turning one")
    assert_match(/:spin/, message, "...and which background costs the other two")
  end

  # No false alarm: two scrolling layers and one that turns is an arrangement the
  # console has.
  def test_two_scrolling_layers_beside_a_turning_one_are_left_alone
    report = validator.run(scrolling_layers_beside_a_turning_one(%i[one two]), autofix: false)
    assert report.ok?
    assert_empty report.findings
  end

  # No false alarm: four scrolling layers and nothing turning is the other one.
  def test_four_scrolling_layers_are_left_alone
    b = Builder.new
    map = filled_map(30, 20)
    b.instance_eval do
      screen :tiled
      image(:i_blue, "#" => :blue) { "########\n" * 8 }
      tiles :t, "#" => :i_blue
      %i[one two three four].each { |name| background name, tiles: :t, map: map }
      halt
    end
    b.finalize_program

    report = validator.run(b.program, autofix: false)
    assert report.ok?
    assert_empty report.findings
  end

  # Two screens that take turns each hold their own layers. A title that zooms, handing
  # over to a game with four scrolling layers, is two arrangements one after the other —
  # the console is never in both at once. Counting them together would refuse a program
  # that has always built.
  def test_a_turning_title_screen_does_not_cost_a_tiled_scene_its_layers
    b = Builder.new
    map = filled_map(30, 20)
    square = filled_map(32, 32)
    b.instance_eval do
      image(:i_blue, "#" => :blue) { "########\n" * 8 }
      state = 0
      tiles :t, "#" => :i_blue
      scene(:title) do
        screen :rotozoom
        background(:turner, tiles: :t, map: square).scale(1.0)
      end
      scene(:play) do
        screen :tiled
        %i[one two three four].each { |name| background name, tiles: :t, map: map }
      end
      game_loop do
        wait_vblank
        call({ 0 => :title, 1 => :play }, number: state)
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
      end
    end
    b.finalize_program

    report = validator.run(b.program, autofix: false)
    assert report.ok?, "the title's turning layer is on a screen of its own"
  end

  # ...AND so does a title that turns on the tiled screen, which is the arrangement a real
  # game wants: two scrolling layers with something flying at the player over them, handing
  # over to a game played with four scrolling layers and nothing turning. Both are the tiled
  # screen, so the test above does not cover it — that title is a screen of another kind.
  #
  # The console is told which arrangement it is in as each screen is set up, so what has to
  # fit is one screen's worth. Counted for the whole program, one turning background
  # anywhere capped every screen in the game at two scrolling layers.
  def test_a_tiled_title_that_turns_does_not_cost_the_play_scene_its_layers
    b = Builder.new
    map = filled_map(30, 20)
    square = filled_map(32, 32)
    b.instance_eval do
      image(:i_blue, "#" => :blue) { "########\n" * 8 }
      screen :tiled
      state = 0
      tiles :t, "#" => :i_blue
      scene(:title) do
        background :rays, tiles: :t, map: map
        background :name, tiles: :t, map: map
        background(:sword, tiles: :t, map: square).scale(1.0)
      end
      scene(:play) do
        %i[ground scenery panel letters].each { |name| background name, tiles: :t, map: map }
      end
      game_loop do
        wait_vblank
        call({ 0 => :title, 1 => :play }, number: state)
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
      end
    end
    b.finalize_program

    report = validator.run(b.program, autofix: false)

    assert report.ok?, "the title's turning layer cost the play scene its four: #{messages(report)}"
  end

  # ...and the screen that does turn one is still held to what fits beside it. Said here
  # because the change above loosens the count, and a loosened count that stopped refusing
  # anything at all would be worse than the one it replaced.
  def test_a_scene_that_turns_one_still_cannot_stack_three_beside_it
    b = Builder.new
    map = filled_map(30, 20)
    square = filled_map(32, 32)
    b.instance_eval do
      image(:i_blue, "#" => :blue) { "########\n" * 8 }
      screen :tiled
      state = 0
      tiles :t, "#" => :i_blue
      scene(:title) do
        %i[one two three].each { |name| background name, tiles: :t, map: map }
        background(:sword, tiles: :t, map: square).scale(1.0)
      end
      game_loop do
        wait_vblank
        call({ 0 => :title }, number: state)
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
      end
    end
    b.finalize_program

    report = validator.run(b.program, autofix: false)

    refute report.ok?, "three scrolling layers were allowed beside a turning one"
    assert_match(/:title/, messages(report), "the refusal does not say which scene ran out")
  end

  # Two scenes can each turn a background of their own. The console turns one at a time, and
  # these two are never up at the same time — a title that zooms, handing over to a map
  # screen that spins. Counted across the program they read as two turners and the game was
  # refused outright.
  def test_two_scenes_can_each_turn_a_background_of_their_own
    b = Builder.new
    map = filled_map(30, 20)
    square = filled_map(32, 32)
    b.instance_eval do
      image(:i_blue, "#" => :blue) { "########\n" * 8 }
      screen :tiled
      state = 0
      tiles :t, "#" => :i_blue
      scene(:title) do
        background :backdrop, tiles: :t, map: map
        background(:sword, tiles: :t, map: square).scale(1.0)
      end
      scene(:map_screen) do
        background :paper, tiles: :t, map: map
        background(:world, tiles: :t, map: square).scale(1.0)
      end
      game_loop do
        wait_vblank
        call({ 0 => :title, 1 => :map_screen }, number: state)
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
      end
    end
    b.finalize_program

    report = validator.run(b.program, autofix: false)

    assert report.ok?, "two scenes that never share a screen were counted together: #{messages(report)}"
  end

  # ...and ONE screen still cannot turn two, which is the fact about the console that the
  # count above must not lose. The message names the scene and points at the turning
  # background, not at a scrolling one — advice that pointed at the wrong layer could not be
  # followed.
  def test_one_scene_still_cannot_turn_two_backgrounds
    b = Builder.new
    square = filled_map(32, 32)
    b.instance_eval do
      image(:i_blue, "#" => :blue) { "########\n" * 8 }
      screen :tiled
      state = 0
      tiles :t, "#" => :i_blue
      scene(:title) do
        background(:sword, tiles: :t, map: square).scale(1.0)
        background(:shield, tiles: :t, map: square).scale(1.0)
      end
      game_loop do
        wait_vblank
        call({ 0 => :title }, number: state)
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
      end
    end
    b.finalize_program

    report = validator.run(b.program, autofix: false)

    refute report.ok?, "one screen was allowed to turn two backgrounds"
    assert_match(/:title/, messages(report), "the refusal does not say which scene ran out")
    assert_match(/turns or resizes 2/, messages(report))
  end

  # `screen :rotozoom` has one layer, and every background on it takes that layer. One declared
  # outside the scenes is put up one time, so it does not come back after a scene puts up its own.
  # +screens+ adds a second scene: :turning, on the same kind of screen, or :painted. +put_up+ is
  # where the first background is declared: :outside every scene, by a :routine that :town calls,
  # or in each :scene that shows it.
  private def turning_screen_game(put_up: :outside, screens: [])
    b = Builder.new
    square = filled_map(32, 32)
    b.instance_eval do
      screen :rotozoom
      image(:i_blue, "#" => :blue) { "########\n" * 8 }
      tiles :t, "#" => :i_blue
      state = 0
      background :sky, tiles: :t, map: square if put_up == :outside
      func(:put_up) { background :sky, tiles: :t, map: square } if put_up == :routine
      scene(:town) do
        call :put_up if put_up == :routine
        background :sky, tiles: :t, map: square if put_up == :scene
      end
      scene(:cave) { background :rocks, tiles: :t, map: square }
      scene(:title) { screen :bitmap } if screens.include?(:painted)
      game_loop do
        calls = { 0 => :town, 1 => :cave }
        calls[2] = :title if screens.include?(:painted)
        call(calls, number: state)
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
      end
    end
    b.finalize_program
    b.program
  end

  # A warning and no error: a game that never goes back to :town plays right.
  def test_a_background_outside_the_scenes_that_would_not_come_back_is_warned_about
    [[], [:painted]].each do |screens|
      report = validator.run(turning_screen_game(screens: screens), autofix: false)

      assert report.ok?, "screens #{screens}: the game still builds"
      assert_equal 1, report.warnings.size
      message = report.warnings.first.message
      assert_match(/:sky is declared outside the scenes/, message)
      assert_match(/the scene :cave declares background :rocks/, message)
      assert_match(/show :sky again, declare it in each scene/, message)
      assert_equal :sky, report.warnings.first.node.name
    end
  end

  def test_backgrounds_that_each_scene_declares_on_the_turning_screen_fit
    assert_empty hidden_warnings(turning_screen_game(put_up: :scene))
  end

  # A routine puts its background up again each time it is called.
  def test_a_background_a_routine_puts_up_on_the_turning_screen_fits
    assert_empty hidden_warnings(turning_screen_game(put_up: :routine))
  end

  # The one scene on the turning screen is left only for a screen of another kind, and the way
  # back puts the background outside the scenes up again.
  def test_a_background_outside_the_scenes_that_a_change_of_screen_puts_back_fits
    b = Builder.new
    square = filled_map(32, 32)
    b.instance_eval do
      image(:i_blue, "#" => :blue) { "########\n" * 8 }
      screen :tiled
      tiles :t, "#" => :i_blue
      state = 0
      background :sky, tiles: :t, map: square
      scene(:town) { screen :tiled }
      scene(:cave) do
        screen :rotozoom
        background :rocks, tiles: :t, map: square
      end
      game_loop do
        call({ 0 => :town, 1 => :cave }, number: state)
        state = 1 - state
      end
    end
    b.finalize_program

    assert_empty hidden_warnings(b.program)
  end

  private def hidden_warnings(program)
    validator.run(program, autofix: false).findings.select { |found| found.message.include?("does not come back") }
  end

  private def messages(report) = report.findings.map(&:message).join(" | ")

  # No false alarm: a program drawn entirely on a bitmap screen stamps each background
  # into its one picture where it is declared, so it has no layers to run out of. A
  # program that also has a tiled scene is a different case, and its bitmap backgrounds
  # are counted — see the note on which side of the count is per screen.
  def test_a_program_drawn_only_on_a_bitmap_screen_has_no_layers_to_run_out_of
    b = Builder.new
    map = filled_map(30, 20)
    b.instance_eval do
      screen :bitmap
      image(:i_blue, "#" => :blue) { "########\n" * 8 }
      tiles :t, "#" => :i_blue
      %i[one two three four five six].each { |name| background name, tiles: :t, map: map }
      halt
    end
    b.finalize_program

    report = validator.run(b.program, autofix: false)
    assert report.ok?
    assert_empty report.findings
  end

  # Where the author is sent. A finding blames a node, and the node it blames is the
  # first layer with nowhere to go — not the first layer in the stack, which fits.
  def test_the_finding_blames_a_layer_that_has_nowhere_to_go
    report = validator.run(five_scrolling_layers, autofix: false)
    assert_equal :five, report.errors.first.node.name
  end

  # A second background that turns is the other refusal, and it is reported first when a
  # program has both problems: cutting a scrolling layer would not save it, and the
  # arrangement the scrolling ones were counted against is not one the console has.
  def test_a_second_turning_background_is_reported_before_the_count
    b = Builder.new
    map = filled_map(30, 20)
    square = filled_map(32, 32)
    b.instance_eval do
      screen :tiled
      image(:i_blue, "#" => :blue) { "########\n" * 8 }
      tiles :t, "#" => :i_blue
      %i[one two three].each { |name| background name, tiles: :t, map: map }
      background(:spin, tiles: :t, map: square).scale(1.0)
      background(:whirl, tiles: :t, map: square).scale(1.0)
      halt
    end
    b.finalize_program

    message = validator.run(b.program, autofix: false).errors.first.message
    assert_match(/turns or resizes 2 backgrounds/, message, "it says how many turn")
    assert_match(/can turn 1 background/, message, "...and how many the console turns")
    refute_match(/scrolling/, message, "and does not send the author to cut a scrolling layer")
  end

  # The gap this closes. The interpreter is the answer key a game's own tests run
  # against, and it has no layers of its own — only a picture — so it drew five happily
  # while the cartridge refused them. Now it refuses in the same sentence. (The interpreter
  # by name: a run that plays the program as another console's refuses it in that console's
  # numbers, which the Color tests below say.)
  def test_the_interpreter_refuses_what_the_console_could_not_show
    error = assert_raises(Reference::ProgramError) { Reference.new.run(five_scrolling_layers) }
    assert_equal validator.run(five_scrolling_layers, autofix: false).errors.first.message,
                 error.message
  end

  # One rule, one wording. The lowering keeps a refusal of its own, so a program that
  # skipped the guardrails still cannot build a cartridge that drops a layer — and it
  # comes here for the words, so the three can never say different things.
  def test_the_lowering_refuses_in_exactly_the_same_words
    error = assert_raises(GBA::LoweringError) { GBA.new.lower(five_scrolling_layers) }
    assert_equal validator.run(five_scrolling_layers, autofix: false).errors.first.message,
                 error.message
  end

  # At build time this stops the build, with the explanation on the err stream.
  def test_build_stops_on_more_layers_than_the_console_stacks
    err = StringIO.new
    assert_raises(VBlank::ROMError) do
      VBlank.build("LAYERS", console: :gba, out: StringIO.new, err: err) do
        screen :tiled
        image(:i_blue, "#" => :blue) { "########\n" * 8 }
        tiles :t, "#" => :i_blue
        %i[one two three four five].each { |name| background name, tiles: :t, map: Array.new(20) { "#" * 30 } }
        game_loop { wait_vblank }
      end
    end
    assert_match(/shows 5 scrolling backgrounds at one time/, err.string)
    assert_match(/4 scrolling backgrounds/, err.string, "and says how many the console stacks")
  end

  # The Color stacks one background, so the second showing at once — the sky every screen
  # shows, and the town in the scene that runs — is refused at the town's line, in the
  # Color's numbers.
  TWO_UP = VBlank.game("TWOUP", consoles: %i[gba gbc]) do
    screen :tiled
    image(:dark, "#" => :black) { "########\n" * 8 }
    tiles :floor, "#" => :dark
    background :sky, tiles: :floor, map: ["#" * 4] * 4
    state = 0
    scene(:town) { background :town, tiles: :floor, map: ["#" * 4] * 4 }
    game_loop do
      call({ 0 => :town }, number: state)
      state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
    end
  end

  # A second scene with a background of its own takes turns with the first, and is not refused.
  TURNS = VBlank.game("TURNS", consoles: %i[gba gbc]) do
    screen :tiled
    image(:dark, "#" => :black) { "########\n" * 8 }
    tiles :floor, "#" => :dark
    state = 0
    scene(:town) { background :town, tiles: :floor, map: ["#" * 4] * 4 }
    scene(:cave) { background :cave, tiles: :floor, map: ["#" * 4] * 4 }
    game_loop do
      call({ 0 => :town, 1 => :cave }, number: state)
      state = 1 - state
    end
  end

  def test_a_second_background_showing_at_once_on_the_color_is_refused_at_its_line
    found = validator.run(TWO_UP.program(console: :gbc), autofix: false).errors

    assert_equal 1, found.size
    assert_match(/Game Boy Color shows 1 background at one time/, found.first.message)
    assert_equal :town, found.first.node.name
  end

  def test_backgrounds_that_take_turns_scene_by_scene_fit_on_the_color
    assert validator.run(TURNS.program(console: :gbc), autofix: false).ok?
    assert validator.run(TWO_UP.program(console: :gba), autofix: false).ok?
  end

  # The Super Nintendo's third layer is for a background shown on some rows only: a status bar,
  # or a background kept above a row (Console::Description#layer_for_held_rows). So it shows two
  # backgrounds, and one of those beside them; a third plain one is refused here, before any
  # build, in words that name the bar, rather than by the build later as not made yet.
  # +extra+ is what the screen shows beside an arena and clouds: :plain, :bar, :held or
  # :plain_and_bar.
  private def snes_arena_and(extra)
    VBlank.game("THIRD", consoles: %i[snes]) do
      screen :tiled
      image(:dark, "#" => :black) { "########\n" * 8 }
      tiles :floor, "#" => :dark
      background :arena, tiles: :floor, map: ["#" * 4] * 4
      background :clouds, tiles: :floor, map: ["#" * 4] * 4
      background :hills, tiles: :floor, map: ["#" * 4] * 4 if %i[plain plain_and_bar].include?(extra)
      status_bar :score, tiles: :floor, map: ["#" * 32] * 2, top: 208 if %i[bar plain_and_bar].include?(extra)
      background :top, tiles: :floor, map: ["#" * 32] * 4, above_row: 32 if extra == :held
      game_loop { wait_vblank }
    end.program(console: :snes)
  end

  def test_three_plain_backgrounds_on_the_super_nintendo_are_refused_naming_the_bar
    found = validator.run(snes_arena_and(:plain), autofix: false).errors

    assert_equal 1, found.size
    assert_match(/Super Nintendo shows 2 backgrounds at one time/, found.first.message)
    assert_match(/status bar/, found.first.message, "it says what the third can be")
    assert_equal :hills, found.first.node.name
  end

  def test_two_backgrounds_and_a_status_bar_fit_on_the_super_nintendo
    assert validator.run(snes_arena_and(:bar), autofix: false).ok?
  end

  def test_two_backgrounds_and_one_kept_above_a_row_fit_on_the_super_nintendo
    assert validator.run(snes_arena_and(:held), autofix: false).ok?
  end

  def test_three_backgrounds_beside_a_status_bar_on_the_super_nintendo_are_refused
    found = validator.run(snes_arena_and(:plain_and_bar), autofix: false).errors

    assert_equal 1, found.size
    assert_match(/shows 3 backgrounds at one time \(:arena, :clouds, :hills\)/, found.first.message)
    assert_match(/beside the status bar :score/, found.first.message)
  end
end
