# frozen_string_literal: true

require "test_helper"
require "made_up_original"
require "tmpdir"

# VBLANK_LOG=info on a build: one line for each phase with its time, and one for each cache that
# serves the build or does not.
class TestPhaseLog < Minitest::Test
  include MadeUpOriginal

  PHASES = ["data pack: read the copy", "data pack: pack", "setup", "per-frame walk", "Checking program",
            "Checking for mistakes", "Checking the build for mistakes", "Assembling cartridge"].freeze

  def test_a_build_logs_one_timed_line_for_each_phase_and_each_cache
    first, second = lines_logged_building_twice

    PHASES.each do |phase|
      assert_equal 1, first.grep(/\[build\] #{phase} \d+\.\d s/).size, "#{phase} in:\n#{first.join}"
    end
    assert_equal 1, first.grep(/\[data pack cache\] miss/).size, first.join
    assert_equal 1, first.grep(/\[known seed\] miss/).size, first.join
    assert_equal 1, second.grep(/\[data pack cache\] hit/).size, second.join
    assert_equal 1, second.grep(/\[known seed\] used/).size, second.join
  end

  def test_a_build_logs_nothing_of_its_phases_at_the_level_it_has_by_itself
    Dir.mktmpdir do |folder|
      assert_empty lines_logged_building(folder, level: :warn).grep(/\[build\]/)
    end
  end

  # A build can build another part way through a phase, as it does to measure or to try a smaller
  # one, and the outer phase is logged all the same.
  def test_a_build_inside_a_phase_leaves_the_outer_phase_to_be_logged
    said = StringIO.new
    saved = VBlank.logger
    VBlank.logger = VBlank::Logger.new(said, level: :info)
    outer = VBlank::Messages::PhaseLog.around(VBlank::Messages::Progress.silent)
    inner = VBlank::Messages::PhaseLog.around(VBlank::Messages::Progress.silent)

    outer.step("Checking for mistakes")
    inner.step("Reading game")
    inner.done
    VBlank::Messages::PhaseLog.timed("data pack: pack") { nil }
    outer.done

    assert_match(/Checking for mistakes \d.*\n\z/, said.string)
    assert_match(/data pack: pack/, said.string)
  ensure
    VBlank.logger = saved
  end

  # A routine walked while the pack is made is part of the time the pack's line gives, and is not
  # given a second time as per-frame walk.
  def test_a_walk_inside_another_part_is_not_counted_twice
    said = StringIO.new
    saved = VBlank.logger
    VBlank.logger = VBlank::Logger.new(said, level: :info)
    log = VBlank::Messages::PhaseLog.around(VBlank::Messages::Progress.silent)

    log.step("Reading game")
    VBlank::Messages::PhaseLog.timed("data pack: pack") { VBlank::Messages::PhaseLog.timed(VBlank::Messages::PhaseLog::WALK) { nil } }
    log.done

    assert_match(/data pack: pack/, said.string)
    refute_match(/per-frame walk/, said.string)
  ensure
    VBlank.logger = saved
  end

  # The lines of two builds of the made-up port, one after the other with the same caches. A build
  # after a change to VBlank's own files is right to miss both, so the two count only where the
  # files stood still: another session in this checkout can change one while a test runs.
  private def lines_logged_building_twice
    3.times do
      Dir.mktmpdir do |folder|
        before = VBlank::RubyCompiler::KnownSeed.files_state(VBlank.root.join("lib").to_s)
        built = [lines_logged_building(folder), lines_logged_building(folder)]
        return built if VBlank::RubyCompiler::KnownSeed.files_state(VBlank.root.join("lib").to_s) == before
      end
    end
    flunk "VBlank's own files changed during each of three tries"
  end

  # The lines the log was told while the made-up port was built, its caches kept under +folder+.
  private def lines_logged_building(folder, level: :info)
    said = StringIO.new
    saved = VBlank.logger
    VBlank.logger = VBlank::Logger.new(said, level: level)
    made = original(folder)
    packs = File.join(folder, "packs")
    build = lambda do |*|
      VBlank.build("PACKED", console: :gba, out: StringIO.new, err: StringIO.new) do
        screen :bitmap
        pack = data_pack(from: made, version: "1", cache: packs) do |slots|
          slots.numbers :speeds, count: 8, width: :byte, signed: false
          slots.fill_from_copy { |copy, into| copy.copy_bytes at: MadeUpOriginal::SPEEDS_AT, count: 8, into: into[:speeds] }
        end
        speeds = table(:speeds, pack[:speeds])
        step = 0
        game_loop do
          clear_screen :black
          draw_rect_at speeds[step], 40, 4, 4, :white
          step = (step + 1) & 7
        end
      end
    end
    # As `vblank run` builds, which may start from what the build before kept.
    VBlank::RubyCompiler::KnownSeed.with(folder: File.join(folder, "known")) do
      VBlank::RubyCompiler::KnownSeed.starting_from_kept_places(err: StringIO.new, &build)
    end
    said.string.lines
  ensure
    VBlank.logger = saved
  end
end
