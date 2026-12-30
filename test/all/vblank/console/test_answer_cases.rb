# frozen_string_literal: true

require "test_helper"
require "all/vblank/console/answer_cases"

# A case must not pass for the wrong reason (AnswerCases). Each test here gives the helper a case
# that proves nothing, and holds it to failing. The answers are made up, so that a case can be of
# any verdict on any run, and a build or a player can be stood in for.
class TestAnswerCases < Minitest::Test
  include AnswerCases

  RED_EVERYWHERE = Ractor.make_shareable({ [80, 72] => :red })
  DOT = Ractor.make_shareable({ [80, 72] => :red })
  NO_LIGHTS = "the made-up console has no lights. To fix this, take the light out."
  NO_GLIDES = "the made-up console glides no notes. To fix this, take the glide out."

  # A verb the made-up console gets wrong, one it refuses for hardware it lacks, one whose words
  # only point at that one's, and one with two parts refused that another verb's parts need.
  module MadeUp
    extend VBlank::Console::Answers

    PLAIN = "as on the Advance."
    NEEDS = Ractor.make_shareable({
      %i[draw_text subtract] => [%i[pixel see_through]],
      %i[draw_text written_now] => [%i[pixel see_through], %i[pixel glides]]
    })

    ANSWERS = Ractor.make_shareable({
      clear_screen: wrong("it comes out another colour."),
      draw_text: works,
      iris_in: refused(NO_LIGHTS, because: :hardware),
      iris_out: refused("see `iris_in`.", because: :hardware),
      pixel: works(limits: [refused_part(:see_through, NO_LIGHTS, because: :hardware, source: "made up"),
                            refused_part(:glides, NO_GLIDES, because: :not_made)])
    })

    def self.part_needs(verb, key) = NEEDS.fetch([verb, key], [])
  end

  # A second made-up console, one that refuses the verb the first one has.
  module NoText
    extend VBlank::Console::Answers

    ANSWERS = Ractor.make_shareable({ draw_text: refused(NO_LIGHTS, because: :not_made), iris_in: MadeUp::ANSWERS[:iris_in] })
  end

  # The verbs of the made-up console that do nothing without another.
  MADE_UP_NEEDS = Ractor.make_shareable({ draw_text: :iris_in, iris_in: :draw_text, pixel: :draw_text })

  # A phrase of what the made-up console's lifted build says.
  STOPS = "No lights are made."

  # A square of red at (80, 72) on a blue screen, and the same screen without it.
  private def square
    proc do
      screen :bitmap
      image :dot, width: 8, height: 8, data: Array.new(64, :red)
      clear_screen :blue
      game_loop { blit :dot, 80, 72 }
    end
  end

  private def bare
    proc do
      screen :bitmap
      clear_screen :blue
      game_loop {}
    end
  end

  # A game that draws with the verb, but not where the case looks, shows the same without it.
  def test_a_verb_that_draws_nothing_the_case_names_proves_nothing
    drawn_off_screen = proc do
      screen :bitmap
      image :dot, width: 8, height: 8, data: Array.new(64, :red)
      clear_screen :blue
      game_loop { blit :dot, 1000, 72 }
    end

    error = assert_raises(Minitest::Assertion) do
      assert_answer(:blit, shows: { [80, 72] => :blue }, without: bare, &drawn_off_screen)
    end

    assert_includes error.message, "shows the same"
  end

  # The picture a verb makes and nothing shows proves nothing of the verb.
  def test_a_verb_whose_result_is_not_used_proves_nothing
    unused = proc do
      screen :tiled, backdrop: :blue
      image :half, width: 8, height: 8, data: Array.new(64, :red)
      mirror(:half)
      sprite :plain, image: :half, at: [60, 40]
      game_loop {}
    end
    plain = proc do
      screen :tiled, backdrop: :blue
      image :half, width: 8, height: 8, data: Array.new(64, :red)
      sprite :plain, image: :half, at: [60, 40]
      game_loop {}
    end

    error = assert_raises(Minitest::Assertion) do
      assert_answer(:mirror, shows: { [61, 44] => :red }, without: plain, &unused)
    end

    assert_includes error.message, "shows the same"
  end

  # The lifted build stops, but on something else than the part the case names.
  def test_a_lifted_build_that_stops_on_another_wall_proves_nothing
    @table = MadeUp
    @stops = [stop_at_check("`iris_in` is here, and a made-up console cannot: #{NO_LIGHTS}"),
              VBlank::BuildError.new("The game has no room for its song.")]
    a_case = -> { assert_answer(:iris_in, shows: DOT, without: bare, stops: STOPS, &square) }
    return a_case.call if computer_run?

    error = assert_raises(Minitest::Assertion) { a_case.call }

    assert_includes error.message, "something else"
  end

  def test_a_lifted_build_that_stops_needs_a_phrase_of_the_stop
    @table = MadeUp
    @stops = [stop_at_check("`iris_in` is here, and a made-up console cannot: #{NO_LIGHTS}"),
              VBlank::BuildError.new(STOPS)]
    a_case = -> { assert_answer(:iris_in, shows: DOT, without: bare, &square) }
    return a_case.call if computer_run?

    error = assert_raises(Minitest::Assertion) { a_case.call }

    assert_includes error.message, "stops:"
  end

  # The lifted build stops as the case says, and the game without the part does not build either:
  # another wall that both games meet may be what stops it.
  def test_a_lifted_build_that_stops_needs_the_game_without_the_part_to_build
    @table = MadeUp
    @stops = [stop_at_check("`iris_in` is here, and a made-up console cannot: #{NO_LIGHTS}"),
              VBlank::BuildError.new(STOPS)]
    @player_stops = true
    a_case = -> { assert_answer(:iris_in, shows: DOT, without: bare, stops: STOPS, &square) }
    return a_case.call if computer_run?

    error = assert_raises(Minitest::Assertion) { a_case.call }

    assert_includes error.message, "does not build either"
  end

  # The lifted build draws the part wrong, and something else wrong too.
  def test_a_lifted_build_wrong_outside_the_part_proves_nothing
    @table = MadeUp
    @stops = [stop_at_check("`iris_in` is here, and a made-up console cannot: #{NO_LIGHTS}"), nil]
    @damaged = [[80, 72], [3, 3]]
    a_case = -> { assert_answer(:iris_in, shows: DOT, without: bare, &square) }
    return a_case.call if computer_run?

    error = assert_raises(Minitest::Assertion) { a_case.call }

    assert_includes error.message, "outside"
  end

  # A part with no limit of its own, one of whose needs is refused, is refused in the words of the
  # part it needs.
  def test_a_part_that_needs_a_refused_part_is_held_to_that_parts_words
    @table = MadeUp
    @stops = [stop_at_check("`see_through` is here, and a made-up console cannot: #{NO_LIGHTS}"),
              VBlank::BuildError.new(STOPS)]

    assert_answer(:draw_text, limit: :subtract, shows: DOT, without: bare, stops: STOPS, &square)
  end

  # The need is mended in the build and the table still refuses it.
  def test_a_part_whose_need_the_build_makes_fails
    @table = MadeUp
    @stops = [nil]

    error = assert_raises(Minitest::Assertion) do
      assert_answer(:draw_text, limit: :subtract, shows: DOT, without: bare, stops: STOPS, &square)
    end

    assert_includes error.message, "answered refused"
    assert_includes error.message, "`pixel` (see_through)"
  end

  # With two needs refused, each must stop the build where the other is lifted, so a need that is
  # not one fails.
  def test_each_refused_need_of_a_part_is_held_to_the_build
    @table = MadeUp
    a_case = -> { assert_answer(:draw_text, limit: :written_now, shows: DOT, without: bare, stops: STOPS, &square) }
    lights = stop_at_check("`see_through` is here, and a made-up console cannot: #{NO_LIGHTS}")
    glides = stop_at_check("`glides` is here. On a made-up console, #{NO_GLIDES}")
    @stops = [lights, VBlank::BuildError.new(STOPS), glides]
    a_case.call
    return if computer_run?

    @stops = [lights, VBlank::BuildError.new(STOPS), lights]
    error = assert_raises(Minitest::Assertion) { a_case.call }

    assert_includes error.message, "`pixel` (glides)"
  end

  def test_a_lifted_build_wrong_where_the_part_shows_is_proved
    @table = MadeUp
    @stops = [stop_at_check("`iris_in` is here, and a made-up console cannot: #{NO_LIGHTS}"), nil]
    @damaged = [[80, 72]]

    assert_answer(:iris_in, shows: DOT, without: bare, &square)
  end

  def test_a_phrase_of_a_build_must_be_long_enough_and_in_the_answers_words
    @table = MadeUp
    short = assert_raises(Minitest::Assertion) do
      assert_answer(:iris_in, shows: DOT, without: bare, says: "no lights", &square)
    end
    elsewhere = assert_raises(Minitest::Assertion) do
      assert_answer(:iris_in, shows: DOT, without: bare, says: "has no song at all", &square)
    end

    assert_includes short.message, "three words"
    assert_includes elsewhere.message, "answer's words"
  end

  def test_a_missing_answer_says_to_add_a_row
    @table = MadeUp

    error = assert_raises(Minitest::Assertion) { assert_answer(:blit, shows: DOT, without: bare, &square) }

    assert_includes error.message, "Add a row"
  end

  def test_a_works_answer_that_the_build_stops_on_says_what_to_change
    @table = MadeUp
    @player_stops = true
    a_case = -> { assert_answer(:draw_text, shows: DOT, without: bare, &square) }

    error = assert_raises(Minitest::Assertion) { a_case.call }

    assert_includes error.message, "answered works"
    assert_includes error.message, "Change the answer"
  end

  def test_a_refused_answer_that_the_build_makes_says_what_to_change
    @table = MadeUp

    error = assert_raises(Minitest::Assertion) { assert_answer(:iris_in, shows: DOT, without: bare, &square) }

    assert_includes error.message, "answered refused"
    assert_includes error.message, "works"
  end

  def test_a_wrong_answer_is_asked_of_a_consoles_build_alone
    @table = MadeUp
    a_case = -> { assert_answer(:clear_screen, shows: RED_EVERYWHERE, without: bare, &red_screen) }
    # A computer's build is not the console's, so what it shows says nothing of the answer.
    return a_case.call if computer_run?

    error = assert_raises(Minitest::Assertion) { a_case.call }

    assert_includes error.message, "comes out right"
  end

  def test_a_picture_the_interpreter_does_not_show_proves_nothing
    @table = MadeUp

    error = assert_raises(Minitest::Assertion) do
      assert_answer(:clear_screen, shows: { [80, 72] => :green }, without: bare, &red_screen)
    end

    assert_includes error.message, "interpreter"
  end

  def test_a_fault_while_playing_is_not_a_wrong_picture
    @table = MadeUp
    @player_breaks = true
    a_case = -> { assert_answer(:clear_screen, shows: RED_EVERYWHERE, without: bare, &red_screen) }
    return a_case.call if computer_run?

    assert_raises(IOError) { a_case.call }
  end

  def test_a_case_that_shows_only_the_empty_screen_proves_nothing
    error = assert_raises(Minitest::Assertion) do
      assert_answer(:hide_sprites, shows: { [80, 72] => :black }, without: bare) do
        screen :bitmap
        game_loop {}
      end
    end

    assert_includes error.message, "empty screen"
  end

  # A check that still stops the build with the refusal lifted leaves nothing proved.
  def test_a_refusal_that_is_not_lifted_fails
    @table = MadeUp
    stopped = stop_at_check("`iris_in` is here, and a made-up console cannot: #{NO_LIGHTS}")
    @stops = [stopped, stopped]
    a_case = -> { assert_answer(:iris_in, shows: RED_EVERYWHERE, without: bare, &red_screen) }
    return a_case.call if computer_run?

    error = assert_raises(Minitest::Assertion) { a_case.call }

    assert_includes error.message, "was not lifted"
  end

  def test_a_refusal_for_hardware_fails_where_only_the_build_lacks_it
    @table = MadeUp
    not_made = VBlank::IR::Backends::GBC::Lowering::NotMadeYet.new(STOPS, part: "lights")
    @stops = [stop_at_check("`iris_in` is here, and a made-up console cannot: #{NO_LIGHTS}"), not_made]
    a_case = -> { assert_answer(:iris_in, shows: RED_EVERYWHERE, without: bare, stops: STOPS, &red_screen) }
    return a_case.call if computer_run?

    error = assert_raises(Minitest::Assertion) { a_case.call }

    assert_includes error.message, ":not_made"
  end

  # A build says the words pointed at, never "see" something an author cannot look up.
  def test_a_refusal_that_points_at_another_verb_is_held_to_its_words
    @table = MadeUp
    @stops = [stop_at_check("`iris_out` is here, and a made-up console cannot: #{NO_LIGHTS}"),
              VBlank::BuildError.new(STOPS)]

    assert_answer(:iris_out, shows: RED_EVERYWHERE, without: bare, stops: STOPS, &red_screen)
  end

  # The Advance's case is played by its cartridge, and each frame of it is compared, so a build a
  # frame late does not pass. A checked run compares every frame of its own.
  def test_every_frame_is_compared
    @wrong_frame = 2
    a_case = -> { assert_answer(:clear_screen, shows: RED_EVERYWHERE, without: bare, &red_screen) }
    return a_case.call if VBlank::Testing.checked?

    error = assert_raises(Minitest::Assertion) { a_case.call }

    assert_includes error.message, "frame 2"
  end

  # A refusal of the build's own, of a listing, which a build asks and a program does not hold.
  def test_a_listing_is_asked_of_the_whole_build
    assert_answer(:dump_func, shows: RED_EVERYWHERE, without: bare, stops: "has no listing of a routine's code") do
      screen :bitmap
      func(:paint) { clear_screen :red }
      dump_func :paint
      game_loop { call :paint }
    end
  end

  # A case whose whole verb needs another is held to the console's refusal of that one, and the
  # game without the verb is refused the same way, so the stop is the needed verb's.
  def test_a_console_that_refuses_the_needed_verb_is_held_to_that_refusal
    @table = MadeUp
    stopped = stop_at_check("`iris_in` is here, and a made-up console cannot: #{NO_LIGHTS}")
    @stops = [stopped, stopped]

    assert_answer(:draw_text, needs: :iris_in, shows: DOT, without: bare, &square)
  end

  # A part of such a verb does nothing without the needed one either.
  def test_a_part_of_a_verb_with_a_need_is_held_to_that_refusal_too
    @table = MadeUp
    stopped = stop_at_check("`iris_in` is here, and a made-up console cannot: #{NO_LIGHTS}")
    @stops = [stopped, stopped]

    assert_answer(:draw_text, limit: :glides, needs: :iris_in, shows: DOT, without: bare, &square)
  end

  def test_a_need_the_build_makes_fails
    @table = MadeUp
    @stops = [nil]

    error = assert_raises(Minitest::Assertion) { assert_answer(:draw_text, needs: :iris_in, shows: DOT, without: bare, &square) }

    assert_includes error.message, "`iris_in` is answered refused"
  end

  def test_a_build_that_stops_on_something_else_than_the_need_fails
    @table = MadeUp
    @stops = [stop_at_check("The game has no room for its song.")]

    assert_raises(Minitest::Assertion) { assert_answer(:draw_text, needs: :iris_in, shows: DOT, without: bare, &square) }
  end

  # The verb itself stopped the build: without it the game builds, so the need did not.
  def test_a_stop_the_game_without_the_verb_does_not_meet_fails
    @table = MadeUp
    @stops = [stop_at_check("`iris_in` is here, and a made-up console cannot: #{NO_LIGHTS}"), nil]

    assert_raises(Minitest::Assertion) { assert_answer(:draw_text, needs: :iris_in, shows: DOT, without: bare, &square) }
  end

  # Where the console has the needed verb, the case is played as any other: a build that stops
  # fails it.
  def test_a_console_that_has_the_needed_verb_plays_the_case
    @table = MadeUp
    @consoles = [MadeUp, NoText]
    @player_stops = true

    error = assert_raises(Minitest::Assertion) { assert_answer(:iris_in, needs: :draw_text, shows: DOT, without: bare, &square) }
    assert_includes error.message, "answered refused"

    error = assert_raises(Minitest::Assertion) { assert_answer(:pixel, needs: :draw_text, shows: DOT, without: bare, &square) }
    assert_includes error.message, "answered works"
  end

  def test_a_need_no_console_refuses_fails
    @table = MadeUp

    error = assert_raises(Minitest::Assertion) { assert_answer(:pixel, needs: :draw_text, shows: DOT, without: bare, &square) }

    assert_includes error.message, "no console refuses `draw_text`"
  end

  def test_a_need_that_is_no_verb_fails
    @table = MadeUp

    @verb_needs = { draw_text: :iris }

    error = assert_raises(Minitest::Assertion) { assert_answer(:draw_text, needs: :iris, shows: DOT, without: bare, &square) }

    assert_includes error.message, "names no verb"
  end

  # A case cannot choose what its verb needs: the pairs are written in one table.
  def test_a_need_the_table_does_not_give_the_verb_fails
    @table = MadeUp

    error = assert_raises(Minitest::Assertion) { assert_answer(:pixel, needs: :iris_in, shows: DOT, without: bare, &square) }

    assert_includes error.message, "VERB_NEEDS"
  end

  # A part names what it needs in the table, where the console's page reads it too.
  def test_a_part_cannot_name_its_need_in_the_case
    @table = MadeUp

    error = assert_raises(Minitest::Assertion) do
      assert_answer(:pixel, limit: :glides, needs: :iris_in, shows: DOT, without: bare, &square)
    end

    assert_includes error.message, "PART_NEEDS"
  end

  private def red_screen
    proc do
      screen :bitmap
      clear_screen :red
      game_loop {}
    end
  end

  private def stop_at_check(message) = VBlank::IR::Guardrails::ValidationError.new(message)

  private def console_answers = @table || super

  private def every_console_answers = @consoles || (@table ? [@table] : super)

  private def verb_needs = @verb_needs || (@table ? MADE_UP_NEEDS : super)

  # The build stood in for: what stops it each time it is asked, in turn.
  private def build_for_console(game)
    return super unless @stops

    stopped = @stops.shift
    raise stopped if stopped
  end

  private def console_pixels(program, frames)
    raise VBlank::BuildError, "No room for the song." if @player_stops

    super
  end

  # The build of a lifted or wrong game stood in for: the interpreter's own picture, but for the
  # pixels in +@damaged+, which are green.
  private def build_pictures(program, frames)
    raise IOError, "the player broke" if @player_breaks
    return super unless @damaged

    interpreted = interpreter_picture(program, frames)
    built = interpreted.dup
    @damaged.each { |x, y| built[(y * picture_width(built)) + x] = VBlank::Graphics::Color.resolve(:green) }
    [interpreted, built]
  end

  # The console's picture stood in for: all blue after +@wrong_frame+ frames.
  private def backend_pictures(program, frames: 4, **settings)
    oracle, picture, ran = super
    picture = picture.map { VBlank::Graphics::Color.resolve(:blue) } if frames == @wrong_frame
    [oracle, picture, ran]
  end
end
