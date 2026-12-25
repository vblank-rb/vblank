# frozen_string_literal: true

require "test_helper"

# A game with more than one fault is refused for the same one on every console: every cartridge
# lowering makes the shared refusals in the plan's one order (LoweringPlan#refuse_unbuildable!)
# before any of its own. Each console's build is asked here directly, since no run's player plays a
# refused game.
class TestLoweringPlan < Minitest::Test
  Backends = VBlank::IR::Backends
  BUILD = VBlank::IR::Build
  BACKENDS = { gbc: Backends::GBC, snes: Backends::SNES, genesis: Backends::Genesis, ps1: Backends::PS1 }.freeze

  # A step each console refuses (Console::Answers) and the verb that writes it: the Color reads a
  # clock and draws no light, the others read no clock.
  LACKED_STEP_BY_CONSOLE = { gbc: [-> { BUILD.shade_outside(row: 0, left: 0, right: 10, amount: 4) }, :spotlight] }.freeze
  CLOCK_STEP = [-> { BUILD.set(:hour, BUILD.clock(:hour)) }, :clock].freeze

  private def lacked_step(console) = LACKED_STEP_BY_CONSOLE.fetch(console, CLOCK_STEP).first.call

  # What a refusal of the lacked step says: the start of the answer's own words.
  private def lacked_words(console)
    verb = LACKED_STEP_BY_CONSOLE.fetch(console, CLOCK_STEP).last
    Regexp.new(Regexp.escape(VBlank::Console.for(console).answers.words_of(verb)[0, 40]))
  end

  private def calls_itself = [BUILD.func(:again, BUILD.call(:again)), BUILD.call(:again)]

  private def refusal(console, *statements)
    program = BUILD.program(*statements, BUILD.halt)
    program.console = console
    assert_raises(BACKENDS.fetch(console)::LoweringError) { BACKENDS.fetch(console).new.build(program) }
  end

  def test_what_the_console_lacks_is_refused_before_a_routine_that_calls_itself
    BACKENDS.each_key do |console|
      error = refusal(console, *calls_itself, lacked_step(console))

      assert_match(lacked_words(console), error.message, "#{console}: what the console lacks comes first")
    end
  end

  def test_a_step_only_the_advance_has_is_refused_before_what_the_console_lacks
    BACKENDS.each_key do |console|
      error = refusal(console, *calls_itself, lacked_step(console), BUILD.set(:line, BUILD.read_scanline))

      assert_match(/only means something on the Game Boy Advance/, error.message, console.to_s)
    end
  end

  # A crowd of sprites one more than +console+ keeps places for: a pool of all but one, and two
  # sprites ordered with it, one of them moving, so the order is worked out on every pass.
  private def crowded_game(console)
    crowd = VBlank::Console.described(console).sprite_places - 1
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    b.instance_eval do
      screen :tiled
      image(:speck, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      image(:hero, "#" => :green) { (["#" * 16] * 16).join("\n") }
      specks = pool :crowd, x: 0, y: 0, capacity: crowd, image: :speck
      enemy = sprite :hero, at: [60, 60]
      hero = sprite :hero, at: [68, 54]
      draw_in_order(specks, enemy, hero)
      game_loop { hero.move(0, 1) }
    end
    b.finalize_program
    b.program
  end

  # The interpreter refuses a game with more sprites than its console keeps places for
  # (Reference#refuse_too_many_sprites!), so each console's build refuses it in the same words
  # before it lowers anything.
  def test_more_sprites_than_the_console_keeps_are_refused_in_the_interpreters_words
    BACKENDS.each do |console, backend|
      program = crowded_game(console)
      interpreter_message = assert_raises(VBlank::IR::ProgramError) { Backends::Reference.new.run(program, frames: 1) }.message
      error = assert_raises(backend::LoweringError, console.to_s) { backend.new.build(program) }

      assert_match(/A game can keep places for #{VBlank::Console.described(console).sprite_places} sprites/,
                   error.message, console.to_s)
      assert_equal interpreter_message, error.message, "#{console}: the interpreter's words"
    end
  end

  # A sprite that shows a picture the game paints from a list beside another picture, which no
  # console's build lays out (Checks::PaintedPictureWithOtherPoses).
  private def painted_beside_other_pose(console)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    b.instance_eval do
      screen :tiled
      colors :ink, %i[transparent white]
      canvas = list :canvas, capacity: 32, width: :byte
      image :tag, from: canvas, width: 8, height: 8, colors: :ink
      image :plain, width: 8, height: 8, colors: :ink, places: Array.new(64, 1)
      sprite :speaker, at: [40, 20], frames: %i[plain tag], rate: 3
      game_loop { nil }
    end
    b.finalize_program
    b.program
  end

  # The PlayStation's build does not paint a picture from a list yet, which it says first, in the
  # plan's order.
  def test_a_painted_picture_beside_other_poses_is_refused_in_the_interpreters_words
    BACKENDS.except(:ps1).each do |console, backend|
      program = painted_beside_other_pose(console)
      interpreter_message = assert_raises(VBlank::IR::ProgramError) { Backends::Reference.new.run(program, frames: 1) }.message
      error = assert_raises(backend::LoweringError, console.to_s) { backend.new.build(program) }

      assert_match(/must be the only picture of its sprite/, error.message, console.to_s)
      assert_equal interpreter_message, error.message, "#{console}: the interpreter's words"
    end
  end

  # The whole order on the plan, every console alike: each fault is refused only once every fault
  # before it in the order is gone. The first is a file handed to the game as it starts, which no
  # cartridge is; the rest are steps.
  def test_the_plan_refuses_faults_in_one_order_on_every_console
    BACKENDS.each do |console, backend|
      faults = [[[], /cartridge holds/],
                [BUILD.set(:line, BUILD.read_scanline), /only means something on the Game Boy Advance/],
                [BUILD.wait_vblank, /does not make that yet/],
                [lacked_step(console), lacked_words(console)],
                [calls_itself, /can call itself again/]]
      faults.each_index do |first|
        program = BUILD.program(*faults.drop(first).flat_map { |step, _| Array(step) }, BUILD.halt)
        program.console = console
        program.start_file = VBlank::IR::StartFile.new(called: "data pack", size: 64, checks: []) if first.zero?
        plan = Backends::LoweringPlan.new(program, console: VBlank::Console.described(console), error: backend::LoweringError)
        error = assert_raises(backend::LoweringError) do
          plan.refuse_unbuildable!(not_lowered_yet: { "the wait" => %i[wait_vblank] }, not_made_yet: backend::Lowering::NotMadeYet)
        end

        assert_match faults[first].last, error.message, "#{console}, fault #{first + 1} of #{faults.length}"
      end
    end
  end

  # --- which lists are made before anything can read or write them ---

  private def lists_made_first(*statements)
    program = BUILD.program(*statements)
    Backends::LoweringPlan.new(program, console: VBlank::Console::ADVANCE, error: ArgumentError).lists_made_before_use
  end

  private def read_of(list) = BUILD.set(:got, BUILD.list_get(list, BUILD.int(0)))

  # A list made first keeps its place though a timer's tick reads it and the game loop waits after.
  def test_a_list_made_first_is_made_first_though_a_tick_reads_it
    made = lists_made_first(BUILD.list_new(:rows, 4, full_of: 0), BUILD.timer_start(:clock, 60),
                            BUILD.on_timer(:clock, read_of(:rows)), BUILD.loop_(BUILD.wait_vblank))

    assert_includes made, :rows
  end

  # ...and a tick that can run before it is made, after a wait, reads it before then.
  def test_a_list_made_after_a_wait_is_not_made_first_when_a_tick_reads_it
    made = lists_made_first(BUILD.timer_start(:clock, 60), BUILD.on_timer(:clock, read_of(:rows)), BUILD.wait_vblank,
                            BUILD.list_new(:rows, 4, full_of: 0), BUILD.loop_(BUILD.wait_vblank))

    refute_includes made, :rows
  end

  # A routine called before the list is made reads it there.
  def test_a_list_read_by_a_routine_called_before_it_is_made_is_not_made_first
    made = lists_made_first(BUILD.func(:peek, read_of(:rows)), BUILD.call(:peek), BUILD.list_new(:rows, 4, full_of: 0),
                            BUILD.list_new(:cols, 4, full_of: 0), BUILD.loop_(BUILD.call(:peek)))

    refute_includes made, :rows
    assert_includes made, :cols, "a list nothing before it names is made first"
  end

  # A list made in a routine is made each time the routine runs, and is never made first.
  def test_a_list_made_in_a_routine_is_not_made_first
    made = lists_made_first(BUILD.func(:start, BUILD.list_new(:rows, 4, full_of: 0)), BUILD.call(:start),
                            BUILD.loop_(read_of(:rows), BUILD.wait_vblank))

    refute_includes made, :rows
  end
  # Every pass of a build asks for the plan of the program it lowers, and the plan is the same each time.
  def test_the_plan_of_a_written_program_is_made_once_for_each_console_and_error
    program = VBlank::IR::Build.program(VBlank::IR::Build.halt).mark_written!
    advance = Backends::LoweringPlan.of(program, console: VBlank::Console::ADVANCE, error: ArgumentError)

    assert_same advance, Backends::LoweringPlan.of(program, console: VBlank::Console::ADVANCE, error: ArgumentError)
    refute_same advance, Backends::LoweringPlan.of(program, console: VBlank::Console::ADVANCE, error: RuntimeError)
    refute_same advance, Backends::LoweringPlan.of(program, console: VBlank::Console.described(:gbc), error: ArgumentError)
  end
end
