# frozen_string_literal: true

require "test_helper"
require "stringio"

# A measured build builds the game twice, once to play each scene in the emulator and once knowing
# what that showed. Reading a big game takes minutes, and it gives the same tree both times, so
# the second build lowers the tree the first one read.
class TestMeasuredBuildReadsGameOnce < Minitest::Test
  include EmulatorSupport

  # A progress that keeps the phases a build named, in order.
  class PhaseList < VBlank::Messages::Progress
    attr_reader :phases

    def initialize
      super
      @phases = []
    end

    def step(name) = @phases << name

    # The first build is a line of the real one; its phases are kept too.
    def as_one_line(name)
      step(name)
      self
    end
  end

  def setup
    require_emulator!
  end

  private def phases_of_a_measured_build
    progress = PhaseList.new
    game = VBlank.game("READONCE", consoles: %i[gba]) do
      screen :bitmap
      x = 0
      game_loop { x += 1 }
    end
    game.build_rom(out: StringIO.new, err: StringIO.new, profile: true, progress: progress)
    progress.phases
  end

  def test_the_game_is_read_once_for_both_builds
    phases = phases_of_a_measured_build

    assert_equal 1, phases.count("Reading game"), "the game was read #{phases.count('Reading game')} times"
  end

  def test_the_second_build_still_places_and_assembles
    phases = phases_of_a_measured_build

    assert_equal 2, phases.count("Assembling cartridge"), "each build assembles its cartridge"
  end
end
