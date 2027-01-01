# frozen_string_literal: true

require "test_helper"

# A blank that comes just as a pass's wait begins (Runtime::Frame's rt_sleep_until_vblank), on the
# Super Nintendo in bsnes: after the wait has looked for a read of the controllers still due and
# before it waits. The blank's interrupt marks the read due, and a sleep there would last until the
# next blank, whose read writes over the one still due, so a press made on that frame is lost.
class TestSNESBlankAtWait < Minitest::Test
  FRAME_CLOCKS = 262 * 1364
  LINE_CLOCKS = 1364
  SWEPT_TURNS = 1300 # where #turns_ending_about_a_blank starts from: passes of about two frames
  PROBE_TURNS = 8 # ...and how many turns more it measures what a turn takes
  SNES = VBlank::IR::Backends::SNES

  # Passes that end in a band of time about a blank, each on the cartridge counting the presses the
  # interpreter counts.
  [1, 4].each do |players|
    define_method(:"test_a_blank_as_a_wait_begins_loses_no_press_of_#{players}_players") do
      program = swept_pass_program(players, turns_ending_about_a_blank(players))

      nearest = leads(program, frames: 600).min
      assert_operator nearest, :<, LINE_CLOCKS / 4, "no wait began just before a blank"
      presses = ->(frame) { (1..players).filter_map { |player| player == 1 ? :a : :"p#{player}_a" if ((frame * 7) + player) % 5 < 2 } }
      run = SNES::HeadlessRun.new.input_each_frame(&presses)
      run.run(program, frames: 256)
      interpreter = VBlank::IR::Backends::Reference.new.input_each_frame(&presses).frames_each_pass { |pass| run.frames_took(pass) }
      interpreter.run(program, frames: 256)
      (1..players).each { |player| assert_equal interpreter[:"taps#{player}"], run[:"taps#{player}"], "player #{player}'s presses" }
    end
  end

  private

  # Passes of about two frames whose work steps over a band of lengths a little at a time: `b`
  # turns of each pass take the dearer body, and a few turns more are added besides.
  def swept_pass_program(players, turns)
    VBlank.game("SWEPT PASS #{players}", consoles: %i[snes], players: players) do
      taps = (1..players).map { |player| var(:"taps#{player}", 0) }
      n = 0
      work = 0
      game_loop do
        b = n % 64
        repeat(turns - b + (n * 7 % 11)) { |i| work = work + i }
        repeat(b) { |i| work = (work ^ i) + 3 }
        taps.each_index { |at| taps[at] += 1 if pressed(:a, player: at + 1) }
        n += 1
      end
    end.program(console: :snes)
  end

  # The turns that put the middle of #swept_pass_program's band about a blank, measured in the
  # emulator, so a quicker or slower build of the loop moves with it: how long before a blank the
  # waits of a whole round of lengths begin, on average, and how much a turn more takes off that.
  def turns_ending_about_a_blank(players)
    average = lambda do |turns|
      signed = leads(swept_pass_program(players, turns), frames: 200).first(64).map { |lead| lead > FRAME_CLOCKS / 2 ? lead - FRAME_CLOCKS : lead }
      signed.sum.fdiv(signed.size)
    end
    first = average.call(SWEPT_TURNS)
    SWEPT_TURNS + (first * PROBE_TURNS / (first - average.call(SWEPT_TURNS + PROBE_TURNS))).round
  end

  # The master clocks from each pass's wait beginning to the next blank's interrupt, a few frames
  # in.
  def leads(program, frames:)
    rom = SNES.new.build(program)
    places = %w[rt_sleep_until_vblank rt_vblank_interrupt].map { |name| rom.built.code.fetch(name) }
    arrivals = VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "swept.sfc") do |core|
      10.times { core.run_frame }
      core.log_arrivals_at(*places)
      core.take_arrivals
      Array.new(frames) do
        core.run_frame
        core.take_arrivals.last
      end.flatten
    end
    arrivals.each_cons(2).filter_map { |wait, blank| blank.master_clocks - wait.master_clocks if wait.which.zero? && blank.which == 1 }
  end
end
