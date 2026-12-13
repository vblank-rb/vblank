# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"

# Dropping the fraction of a worked-out fraction (`(a / b).to_i`, Ruby's truncation toward zero) on
# the Advance. Truncating a fixed-point number is a shift and a fix-up for negatives, a handful of
# instructions; the number is worked out once, so a division in it runs once.
class TestFractionTruncateCost < Minitest::Test
  # A pass of the game, as how many instructions it runs and how many times it calls the fraction
  # divide routine.
  Pass = Data.define(:instructions, :divisions)

  private def pass_of(&body)
    require_emulator!
    rom = VBlank.game("TRUNCATE COST", consoles: %i[gba], plain_ruby: :compiled, &body)
                .build_rom(out: StringIO.new, err: StringIO.new, profile: false)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "truncate.gba")
      rom.write(path)
      divide = rom.built.routines.find { |name, _| %i[__divide_routine __divide_fix_routine].include?(name) }&.last&.begin
      probe = RubyGBAEmulator::Probe.new(path)
      probe.step(3)
      counts = probe.profile(frames: 1).pc
      Pass.new(instructions: counts.values.sum, divisions: divide ? counts.fetch(divide, 0) : 0)
    end
  end

  private def divided
    pass_of do
      screen :bitmap
      reached = 0.0
      height = 40.0
      distance = 3.0
      game_loop do
        height += 0.25
        distance += 0.125
        reached = height / distance
      end
    end
  end

  private def divided_and_truncated
    pass_of do
      screen :bitmap
      reached = 0
      height = 40.0
      distance = 3.0
      game_loop do
        height += 0.25
        distance += 0.125
        reached = (height / distance).to_i
      end
    end
  end

  def test_a_truncated_division_divides_once
    assert_equal divided.divisions, divided_and_truncated.divisions
  end

  def test_truncating_costs_a_handful_of_instructions_beyond_the_division
    extra = divided_and_truncated.instructions - divided.instructions

    assert_operator extra, :<, 30, "truncating took #{extra} more instructions than the division alone"
  end
end
