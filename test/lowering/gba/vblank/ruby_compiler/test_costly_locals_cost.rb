# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"

# A local whose number takes a division to work out, read on each round of a walk, on the Advance. The division runs
# once where the local is set, and the walk reads the answer: a longer walk costs more reads, never more divisions.
# (IR::UnneededCopies leaves a copy out only where working it out again costs about what reading it does.)
class TestCostlyLocalsCost < Minitest::Test
  private def whole_game(steps)
    VBlank.game "COSTLYLOCAL", consoles: %i[gba], plain_ruby: :compiled do
      screen :bitmap
      across = 7
      down = 40
      reached = 0
      game_loop do
        across = (across % 9) + 1
        slope = ((down * 256) / across).abs
        turned = 0
        steps.each { |start| turned += 1 if slope >= start }
        reached = turned
      end
    end
  end

  # A fraction divided by a fraction, the dearest division there is.
  private def fraction_game(steps)
    VBlank.game "COSTLYFRACTION", consoles: %i[gba], plain_ruby: :compiled do
      screen :bitmap
      height = 40.0
      distance = 3.0
      reached = 0
      game_loop do
        distance += 0.5
        distance = 1.0 if distance > 9.0
        slope = height / distance
        turned = 0
        steps.each { |start| turned += 1 if slope >= start }
        reached = turned
      end
    end
  end

  # How many times the pass calls the division routine, for a walk of +walk_length+ steps.
  private def divisions_in_a_pass(walk_length, fraction: false)
    require_emulator!
    steps = (1..walk_length).map { |at| at * 4 }.freeze
    game = fraction ? fraction_game(steps) : whole_game(steps)
    rom = game.build_rom(out: StringIO.new, err: StringIO.new, profile: false)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "costly.gba")
      rom.write(path)
      divide = rom.built.routines.find { |name, _| %i[__divide_routine __divide_fix_routine].include?(name) }.last.begin
      probe = RubyGBAEmulator::Probe.new(path)
      probe.step(3)
      probe.profile(frames: 1).pc.fetch(divide, 0)
    end
  end

  def test_a_longer_walk_reading_a_divided_local_runs_no_more_divisions
    assert_equal divisions_in_a_pass(4), divisions_in_a_pass(16)
  end

  def test_a_longer_walk_reading_a_divided_fraction_local_runs_no_more_divisions
    assert_equal divisions_in_a_pass(4, fraction: true), divisions_in_a_pass(16, fraction: true)
  end
end
