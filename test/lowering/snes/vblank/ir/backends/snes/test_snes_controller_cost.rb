# frozen_string_literal: true

require "test_helper"
require "stringio"

# Reading one or two controllers on the Super Nintendo, measured in bsnes, and the buttons a game
# sees from them still the interpreter's.
#
# The console reads both ports by itself as each vertical blank begins, when NMITIMEN's bit 0 is
# set: it clocks the sixteen bits of each controller into JOY1L to JOY2H ($4218-$421B) in about
# three lines, while the processor gets on with other work, and clears HVBJOY's bit 0 ($4212) when
# they are there (fullsnes, "SNES Controllers I/O Ports, Automatic Reading"; SNESdev wiki,
# "Controller reading"). The console's own games set that bit and take each controller with one
# load once the bit clears: Nintendo's MULTI5 routine reads the first controllers that way, and
# clocks a port by hand only for a Super Multitap's last two. So reading a controller costs a few
# instructions, and the budget here is that read with what this runtime adds to it: the buttons
# turned into IR::Buttons's order and what went down since the frame before kept.
class TestSNESControllerCost < Minitest::Test
  # A frame's master clocks: 262 lines of 1364.
  FRAME_CLOCKS = 262 * 1364
  LINE_CLOCKS = 1364

  # The console's own read is one load a controller. What this runtime adds to it is, once a
  # frame, the interrupt marking the read due and a look at HVBJOY and the line before it is taken
  # (Runtime::Frame#emit_unless_read_settled), about twenty instructions: half a line. Then for
  # each controller, the buttons turned into IR::Buttons's order through three tables of sixteen
  # and what went down kept, about thirty more: two thirds of a line. Clocking sixteen bits out of
  # a port by hand and testing each button took several lines a controller.
  BUDGET_A_FRAME = LINE_CLOCKS / 2
  BUDGET_A_CONTROLLER = LINE_CLOCKS * 2 / 3

  # The game loop's turns of work that make a pass of several frames.
  LONG_PASS_TURNS = 4000

  def self.game(players)
    VBlank.game("PADS #{players}", consoles: %i[snes], players: players) do
      # `var`: a number of its own for each player, by a made-up name; an Array would be a list,
      # stepped by other code than the test measures.
      steps = (1..players).map { |player| var(:"steps#{player}", 0) }
      game_loop do
        steps.each_index { |at| steps[at] += 1 if held(:right, player: at + 1) }
      end
    end
  end

  # The master clocks a frame spent in the runtime's routines that read or keep the buttons
  # (SNESProfiler, each label's share of the frames measured).
  private def button_clocks(players)
    rom = self.class.game(players).build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    rows = rom.profile(out: StringIO.new, settle: 10, frames: 20).runtime
    rows.select { |row| row.routine.to_s.match?(/pad|buttons_now|buttons_remapped/) }.sum { |row| row.share * FRAME_CLOCKS }
  end

  [1, 2].each do |players|
    define_method(:"test_#{players}_controllers_cost_what_the_automatic_read_costs") do
      cost = button_clocks(players)

      assert_operator cost, :<, BUDGET_A_FRAME + (players * BUDGET_A_CONTROLLER),
                      "reading #{players} controllers costs #{cost.round} master clocks a frame"
    end
  end

  # A frame a pass runs over, where the console's read has only just begun as the blank's interrupt
  # comes. The interrupt leaves the read to another, timed for the line after the read ends
  # (Runtime::Frame#emit_pad_interrupt_request), so its own part is about twenty instructions,
  # however many controllers there are: is a pass running, can the timed interrupt come, is the read
  # there already, and if not the read marked due and the timed interrupt asked for. That is the
  # half line BUDGET_A_FRAME gives. Waiting for the read took three lines and more.
  [1, 2, 4].each do |players|
    define_method(:"test_a_blank_inside_a_long_pass_does_not_wait_for_#{players}_controllers") do
      spent = spans(long_pass_rom(players), "rt_pad_read", "rt_vblank_buttons_kept")

      assert_operator spent.max, :<, BUDGET_A_FRAME, "the blank's interrupt spends #{spent.max} master clocks on the controllers"
    end
  end

  # The same on a Super FX cartridge while the chip runs, where the interrupt is the copy in work
  # RAM: from where the processor goes for it to the waiting loop's next turn. Twenty instructions
  # more than an interrupt that only saves the registers and counts the frame, which is another
  # twenty, all read at the slow speed from work RAM: a line.
  def test_a_blank_while_the_chip_runs_does_not_wait_for_the_controllers
    rom = SNES.new.build(chip_game(2))
    loop_at = rom.built.runtime.fetch(SNES::Runtime::Chip::WAIT) + SNES::Runtime::Chip.wait_code.loop_at
    spent = spans(rom, SNES::Runtime::Chip::NMI_LANDING, loop_at)

    assert_operator spent.size, :>, 10, "blanks that came while the chip ran"
    assert_operator spent.max, :<, LINE_CLOCKS, "the blank's interrupt takes #{spent.max} master clocks"
  end

  # A press held for one frame counts whichever frame of a long pass it falls in, for each
  # controller: the presses come eleven frames apart, a prime number, and the passes take fewer, so
  # they walk through the places in a pass, and none shares a pass with another.
  [1, 2, 4].each do |players|
    define_method(:"test_a_press_of_one_frame_anywhere_in_a_long_pass_counts_once_for_#{players}_players") do
      assert_every_press_counted(long_pass_program(players), players)
    end

    define_method(:"test_a_press_of_one_frame_while_the_chip_runs_counts_once_for_#{players}_players") do
      assert_every_press_counted(chip_game(players), players)
    end
  end

  # The same button going down in two frames of one pass is one press for the pass, as it is on the
  # interpreter, and the two in two passes are two.
  def test_a_button_pressed_twice_in_one_long_pass_agrees_with_the_interpreter
    presses = ->(frame) { [(:a if [0, 2].include?(frame % 7)), (:p2_a if [1, 3].include?(frame % 7))].compact }
    run, interpreter = played_beside_the_interpreter(long_pass_program(2), &presses)
    twice = frames_by_pass(run).count { |frames| frames.count { |frame| presses.call(frame).include?(:a) } == 2 }

    assert_operator twice, :>, 2, "passes that took both presses"
    (1..2).each { |player| assert_equal interpreter[:"taps#{player}"], run[:"taps#{player}"], "player #{player}'s presses" }
  end

  # Passes that end anywhere about a blank: before it, while the console reads the controllers, as
  # the timed interrupt comes and after. Each pass is a little longer than the one before, and the
  # presses fall on most frames, so a read taken twice or not at all shows in the counts.
  [1, 2, 4].each do |players|
    define_method(:"test_passes_that_end_about_a_blank_count_#{players}_players_presses") do
      assert_busy_presses_agree(long_pass_program(players, turns: 850, growth: 3), players, passes: 150)
    end
  end

  # The same where the chip's routine ends about a blank, so the blank and the timed interrupt can
  # land one in work RAM and the other in the cartridge.
  def test_chip_routines_that_end_about_a_blank_count_every_press
    (64..70).each { |turns| assert_busy_presses_agree(chip_game(2, turns: turns, inner: 50), 2, passes: 30) }
  end

  # A game that stops copies its last picture to the console outside any wait for a pass's end, and
  # the copy counts on the lines the blank has left: the timed interrupt must not take some of them.
  def test_the_timed_interrupt_stays_out_of_a_stopped_games_last_copy
    rom = SNES.new.build(stopping_program)
    code = rom.built.code
    arrived = arrivals_at(rom, [code.fetch("rt_pad_interrupt"), code.fetch("rt_halt")], frames: 40).map(&:which)

    assert_includes arrived, 1, "the game stopped"
    assert_operator arrived.index(1), :>, 2, "the timed interrupt came in the passes before"
    assert_empty arrived.drop(arrived.index(1) + 1), "the timed interrupt came after the game stopped"
  end

  # Held and pressed, for both players, on passes of one frame.
  def test_two_players_held_and_pressed_agree_with_the_interpreter
    run = game_player.input_each_frame { |frame| two_player_presses(frame) }.run(two_player_game, frames: 24)

    assert_operator run[:held1], :>, 0
    assert_operator run[:held2], :>, 0
    assert_operator run[:taps1], :>, 1
    assert_operator run[:taps2], :>, 1
  end

  # A pass that takes several frames answers for a tap in any of them: the interrupt keeps the
  # buttons of every frame while the pass is still running.
  def test_a_tap_inside_a_long_pass_is_pressed
    run = game_player.input_each_frame { |frame| two_player_presses(frame) }.run(two_player_game(busy: true), frames: 24)

    assert_operator run[:taps1], :>, 0
    assert_operator run[:taps2], :>, 0
  end

  # Held from power-on: down on the first pass, as the interpreter's `hold` is.
  def test_a_button_held_from_power_on_is_held_on_the_first_pass
    run = game_player.hold(:right, :p2_right).run(two_player_game, frames: 4)

    assert_equal 4, run[:held1]
    assert_equal 4, run[:held2]
  end

  SNES = VBlank::IR::Backends::SNES

  FRAMES_BETWEEN_PRESSES = 11
  LONG_PASSES = 24

  private

  # Each player's A button, as a press names it.
  def a_button(player) = player == 1 ? :a : :"p#{player}_a"

  # Passes of +turns+ turns of work, each +growth+ turns longer than the one before.
  def long_pass_program(players, turns: LONG_PASS_TURNS, growth: 0)
    VBlank.game("LONG PASS #{players}", consoles: %i[snes], players: players) do
      taps = (1..players).map { |player| var(:"taps#{player}", 0) }
      length = turns
      work = 0
      game_loop do
        repeat(length) { |i| work = work + i }
        length = length + growth if growth > 0
        taps.each_index { |at| taps[at] += 1 if pressed(:a, player: at + 1) }
      end
    end.program(console: :snes)
  end

  # Three long passes, and the game stops in the one after.
  def stopping_program
    turns = LONG_PASS_TURNS
    VBlank.game("STOPPING", consoles: %i[snes]) do
      taps = 0
      passes = 0
      work = 0
      game_loop do
        repeat(turns) { |i| work = work + i }
        taps = taps + 1 if pressed(:a)
        passes = passes + 1
        halt if passes > 3
      end
    end.program(console: :snes)
  end

  def long_pass_rom(players) = SNES.new.build(long_pass_program(players))

  # A game whose every pass is a few frames of a routine on the Super FX.
  def chip_game(players, turns: 12, inner: 1000)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :snes, variant: :superfx))
    b.instance_eval do
      taps = (1..players).map { |player| var(:"taps#{player}", 0) }
      total = 0
      func(:heavy, on_chip: true) { repeat(turns) { repeat(inner) { |i| total = total + (i * 3) - (total >> 2) } } }
      game_loop do
        call :heavy
        taps.each_index { |at| taps[at] += 1 if pressed(:a, player: at + 1) }
      end
    end
    b.finalize_program
    b.program
  end

  # The master clocks from each arrival at +from+ to the next at +to+ (labels or addresses), a few
  # frames in.
  def spans(rom, from, to, frames: 40, settle: 10)
    places = [from, to].map { |place| place.is_a?(String) ? rom.built.code.fetch(place) : place }
    started = nil
    arrivals_at(rom, places, frames: frames, settle: settle).filter_map do |arrival|
      if arrival.which.zero?
        started = arrival.master_clocks
        nil
      elsif started
        span = arrival.master_clocks - started
        started = nil
        span
      end
    end
  end

  # Every time the processor came to one of +places+ in +frames+ frames, after +settle+ of them.
  def arrivals_at(rom, places, frames:, settle: 0)
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "long_pass.sfc") do |core|
      settle.times { core.run_frame }
      core.log_arrivals_at(*places)
      core.take_arrivals
      Array.new(frames) do
        core.run_frame
        core.take_arrivals.last
      end.flatten
    end
  end

  # The cartridge's run of +program+ and the interpreter's, told how many frames each pass took.
  def played_beside_the_interpreter(program, passes: LONG_PASSES, &presses)
    run = SNES::HeadlessRun.new.input_each_frame(&presses)
    run.run(program, frames: passes)
    interpreter = VBlank::IR::Backends::Reference.new.input_each_frame(&presses).frames_each_pass { |pass| run.frames_took(pass) }
    interpreter.run(program, frames: passes)
    [run, interpreter]
  end

  # Each player's A down on two frames in five, no two players' alike.
  def assert_busy_presses_agree(program, players, passes:)
    presses = ->(frame) { (1..players).filter_map { |player| a_button(player) if ((frame * 7) + player) % 5 < 2 } }
    run, interpreter = played_beside_the_interpreter(program, passes: passes, &presses)
    (1..players).each do |player|
      assert_operator run[:"taps#{player}"], :>, passes / 4, "player #{player}'s presses"
      assert_equal interpreter[:"taps#{player}"], run[:"taps#{player}"], "player #{player}'s presses"
    end
    assert((1..passes).any? { |pass| run.frames_took(pass) > 1 }, "passes that ran over a frame")
  end

  # The frames each pass of +run+ took, by number from 1.
  def frames_by_pass(run, passes: LONG_PASSES)
    first = 1
    (1..passes).map { |pass| (first...(first += run.frames_took(pass))).to_a }
  end

  def assert_every_press_counted(program, players)
    presses = ->(frame) { (1..players).filter_map { |player| a_button(player) if frame % FRAMES_BETWEEN_PRESSES == player } }
    run, interpreter = played_beside_the_interpreter(program, &presses)
    passes = frames_by_pass(run)
    (1..players).each do |player|
      pressed = passes.flat_map { |frames| frames.each_index.select { |at| frames[at] % FRAMES_BETWEEN_PRESSES == player }.map { |at| [at, frames.size] } }

      assert(pressed.any? { |at, size| at.zero? && size > 2 }, "player #{player} pressed in a pass's first frame")
      assert(pressed.any? { |at, size| at.positive? && at < size - 1 }, "player #{player} pressed in a middle frame")
      assert(pressed.any? { |at, size| size > 2 && at == size - 1 }, "player #{player} pressed in a pass's last frame")
      assert_equal interpreter[:"taps#{player}"], run[:"taps#{player}"], "player #{player}'s presses"
    end
  end

  # A tap of A on one frame in three for the first player, and of B on one in four for the
  # second; right held on every other frame by the first, and from the sixth by the second.
  def two_player_presses(frame)
    [(:a if (frame % 3).zero?), (:right if frame.even?), (:p2_b if (frame % 4) == 1), (:p2_right if frame > 5)].compact
  end

  def two_player_game(busy: false)
    VBlank.game("TWO PADS", consoles: %i[snes], players: 2) do
      held1 = 0
      held2 = 0
      taps1 = 0
      taps2 = 0
      work = 0
      game_loop do
        repeat(4000) { |i| work = work + i } if busy
        held1 = held1 + 1 if held(:right)
        held2 = held2 + 1 if held(:right, player: 2)
        taps1 = taps1 + 1 if pressed(:a)
        taps2 = taps2 + 1 if pressed(:b, player: 2)
      end
    end.program(console: :snes)
  end
end
