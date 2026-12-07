# frozen_string_literal: true

require "tmpdir"
require "slow_pass_games"

# A comparison lined up by the game's own passes (`by_passes:`) started after a frame of its tape
# (`starting_after:`), from a snapshot of each console kept on disk. Each including test says
# +console+, one the comparison lines up by passes and whose emulator saves its whole state.
#
# The games are SlowPassGames's stepping box: the quick build does a pass a frame, and the slow build
# takes two frames over every fourth pass, so the two are different passes on the same frame. The
# comparison starts after FRAMES_BEFORE frames, well into both counts, and the slow build moves its
# box a pixel too far on pass JUMP_PASS, which comes after the start on both. That a start finds
# the difference on pass JUMP_PASS, and not on JUMP_PASS less the passes before the start, is the
# count of passes carried from power-on. The box moves by passes, not by presses: the second is
# played to the start on the tape frame by frame, so a game whose state followed the presses would
# be in another state there than one played pass by pass from power-on, and that is no fault of the start.
module SnapshotPassStartTests
  include SlowPassGames

  TAPE_FRAMES = 140
  FRAMES_BEFORE = 40
  JUMP_PASS = 60

  private def tape
    lines = ["vblank tape 1", "recorded on: STEPPING 0x00000000", "starts from: power-on", ""]
    (TAPE_FRAMES / 20).times { |turn| lines << "20 #{turn.even? ? 'right' : 'left'}" }
    VBlank::Playthroughs::Tape.parse("#{lines.join("\n")}\n")
  end

  private def with_snapshots(env: {})
    Dir.mktmpdir("vblank-pass-snapshots") { |folder| yield VBlank::Playthroughs::SnapshotCache.new(folder, env: env), folder }
  end

  private def by_passes_at_their_ends = { by_passes: :passes, passes_compared_at: :end, readings: { x: :x } }

  private def drift_words(result) = result.drift && [result.drift.pass, result.drift.differed]

  private def quick_and_slow_with_a_jump
    [stepping_box(console: console),
     stepping_box(console: console, slow: true, jump_on: JUMP_PASS)]
  end

  def test_a_start_from_a_snapshot_finds_the_difference_on_the_pass_power_on_finds_it
    quick, slow = quick_and_slow_with_a_jump
    from_power_on = tape.compare(quick, slow, **by_passes_at_their_ends)
    with_snapshots do |snapshots, _folder|
      cold = tape.compare(quick, slow, starting_after: FRAMES_BEFORE, snapshots: snapshots, **by_passes_at_their_ends)
      warm = tape.compare(quick, slow, starting_after: FRAMES_BEFORE, snapshots: snapshots, **by_passes_at_their_ends)

      assert_equal JUMP_PASS, from_power_on.drift.pass
      assert_equal drift_words(from_power_on), drift_words(cold)
      assert_equal drift_words(from_power_on), drift_words(warm)
      assert_operator warm.frames_stepped.first, :<, cold.frames_stepped.first, "the warm start played fewer frames"
    end
  end

  # Counted by the console itself (`by_passes: true`, the game loop's own count) and not by a variable
  # of the game: on the Advance that count is the emulator watching the loop, which a loaded snapshot
  # knows nothing of, so the snapshot keeps the count beside it.
  def test_the_consoles_own_count_of_passes_carries_through_a_snapshot
    quick, slow = quick_and_slow_with_a_jump
    settings = { by_passes: true, passes_compared_at: :end, readings: { x: :x } }
    from_power_on = tape.compare(quick, slow, **settings)
    with_snapshots do |snapshots, _folder|
      cold = tape.compare(quick, slow, starting_after: FRAMES_BEFORE, snapshots: snapshots, **settings)
      warm = tape.compare(quick, slow, starting_after: FRAMES_BEFORE, snapshots: snapshots, **settings)

      refute_nil from_power_on.drift
      assert_equal drift_words(from_power_on), drift_words(cold)
      assert_equal drift_words(from_power_on), drift_words(warm)
    end
  end

  # A snapshot made by a run that did not count passes has no count beside it, and a run that
  # counts them plays to the start again and writes it.
  def test_a_snapshot_made_without_the_count_is_made_again_for_a_run_that_counts
    quick, slow = quick_and_slow_with_a_jump
    settings = { by_passes: true, passes_compared_at: :end, readings: { x: :x } }
    with_snapshots do |snapshots, _folder|
      tape.compare(quick, slow, starting_after: FRAMES_BEFORE, snapshots: snapshots, **by_passes_at_their_ends)
      first = tape.compare(quick, slow, starting_after: FRAMES_BEFORE, snapshots: snapshots, **settings)
      again = tape.compare(quick, slow, starting_after: FRAMES_BEFORE, snapshots: snapshots, **settings)

      assert_equal drift_words(first), drift_words(again)
      assert_equal tape.compare(quick, slow, **settings).drift.pass, again.drift.pass
    end
  end

  def test_a_run_with_snapshots_turned_off_gives_the_same_result
    quick, slow = quick_and_slow_with_a_jump
    with_snapshots(env: { "NO_SNAPSHOT_CACHE" => "1" }) do |snapshots, _folder|
      twice = Array.new(2) { tape.compare(quick, slow, starting_after: FRAMES_BEFORE, snapshots: snapshots, **by_passes_at_their_ends) }
      from_power_on = tape.compare(quick, slow, **by_passes_at_their_ends)

      assert_equal [drift_words(from_power_on)] * 2, twice.map { |result| drift_words(result) }
      assert_equal [twice.first.frames_stepped] * 2, twice.map(&:frames_stepped), "each run played from power-on"
      assert_operator twice.first.frames_stepped.first, :>=, FRAMES_BEFORE
    end
  end

  def test_a_start_without_snapshots_plays_to_the_start_and_agrees
    quick, slow = quick_and_slow_with_a_jump

    result = tape.compare(quick, slow, starting_after: FRAMES_BEFORE, **by_passes_at_their_ends)

    assert_equal JUMP_PASS, result.drift.pass
  end

  def test_two_alike_cartridges_stay_alike_from_a_snapshot
    quick = stepping_box(console: console)
    slow = stepping_box(console: console, slow: true)
    with_snapshots do |snapshots, _folder|
      2.times do
        refute tape.compare(quick, slow, starting_after: FRAMES_BEFORE, snapshots: snapshots, **by_passes_at_their_ends).drift?
      end
    end
  end

  # The slow cartridge has played fewer passes by the start. As the first, it is behind the quick
  # one. The quick one as the second is then ahead, and its passes before the first's cannot be compared.
  def test_a_second_ahead_at_the_start_is_refused
    quick = stepping_box(console: console)
    slow = stepping_box(console: console, slow: true)

    error = assert_raises(VBlank::Playthroughs::Comparison::SecondAheadAfterLeadIns) do
      tape.compare(slow, quick, starting_after: FRAMES_BEFORE, **by_passes_at_their_ends)
    end
    assert_match(/ahead/, error.message)
    assert_match(/starting_after|start of the comparison/, error.message)
    refute_match(/lead-in/, error.message)
  end

# Passes compared on the first frame each shows (the default): a slow pass is seen half done there,
# so the first slow pass after the start differs, and its frame is counted from power-on on both
# cartridges, as on a run that played from the start.
def test_passes_compared_at_their_starts_and_frames_counted_from_power_on
  quick = stepping_box(console: console)
  slow = stepping_box(console: console, slow: true)

  drift = tape.compare(quick, slow, starting_after: FRAMES_BEFORE, by_passes: :passes, readings: { x: :x }).drift

  assert_equal 0, drift.pass % 4, "a slow pass is every fourth"
  assert_operator drift.pass, :>, FRAMES_BEFORE - 10
  assert_operator drift.frame, :>, FRAMES_BEFORE
  assert_operator drift.second_frame, :>, FRAMES_BEFORE
end

  def test_lead_ins_with_a_start_are_still_refused
    lead_in = VBlank.playthrough("wait") { wait frames: 2 }
    quick = stepping_box(console: console)

    error = assert_raises(ArgumentError) do
      tape.compare(quick, quick, starting_after: FRAMES_BEFORE, lead_ins: [lead_in, lead_in], **by_passes_at_their_ends)
    end
    assert_match "lead_ins", error.message
  end
end
