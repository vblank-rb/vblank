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

  # More variables than the base register reaches, and a routine using the last: the real build
  # measures its routines again with those variables moved nearer.
  private def phases_of_a_game_that_measures_again
    progress = PhaseList.new
    game = VBlank.game("AGAINMEASURE", consoles: %i[gba]) do
      screen :bitmap
      # `var`: the test is about how many variables there are, and an Array of numbers is one list.
      vars = Array.new(1200) { |n| var :"v#{n}", 0 }
      func(:count) { 200.times { vars[-1] += 1 } }
      game_loop { call :count }
    end
    game.build_rom(out: StringIO.new, err: StringIO.new, profile: true, progress: progress)
    progress.phases
  end

  # The first build is only played to see where the frames go, so it chooses what goes in the quick
  # memory once and does not refine the choice: that is for the cartridge the author gets.
  def test_the_build_that_is_only_played_does_not_measure_again_for_variables
    phases = phases_of_a_game_that_measures_again
    surveyed = phases[phases.index("Building once to measure")...phases.index("Measuring each scene")]
    real = phases.drop(phases.index("Measuring each scene"))

    assert_empty surveyed.grep(/variables moved nearer|cut into pieces/), "the first build refined: #{surveyed.inspect}"
    assert_includes real, "Measuring again, variables moved nearer"
  end

  # Lists that do not fit beside the variables are what the choosing moves to the roomy memory; the
  # cartridge that is only played has to have them there too, or it would not build at all.
  def test_the_build_that_is_only_played_fits_a_game_whose_lists_fill_the_quick_memory
    game = VBlank.game("BIGLISTS", consoles: %i[gba]) do
      screen :bitmap
      first = Array.new(5000, 0)
      second = Array.new(5000, 0)
      i = 0
      game_loop do
        i = (i + 1) % 5000
        first[i] = second[i] + 1
        second[i] = first[i]
      end
    end
    rom = game.build_rom(out: StringIO.new, err: StringIO.new, profile: true)

    assert rom.built.routines.key?(:__frame), "the cartridge was built"
  end

  def test_the_real_build_measures_and_places_its_routines
    phases = phases_of_a_measured_build
    real = phases.drop(phases.index("Measuring each scene"))

    assert_includes real, "Measuring routines"
    assert_includes real, "Placing routines in quick memory"
  end
end
