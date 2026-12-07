# frozen_string_literal: true

require "test_helper"

# What a snapshot of a console that played a script as its lead-in is kept under
# (Playthrough#snapshot_fingerprint): the same script the same, another script another, and nil where
# nothing can be said of a step.
class TestPlaythroughSnapshotFingerprint < Minitest::Test
  private def waiting(frames) = VBlank.playthrough("wait") { wait frames: frames }

  def test_the_same_steps_have_the_same_fingerprint
    assert_equal waiting(30).snapshot_fingerprint, waiting(30).snapshot_fingerprint
  end

  def test_other_steps_have_another_fingerprint
    refute_equal waiting(30).snapshot_fingerprint, waiting(31).snapshot_fingerprint
    refute_equal waiting(30).snapshot_fingerprint, VBlank.playthrough("hold") { hold :a, frames: 30 }.snapshot_fingerprint
  end

  def test_a_step_that_watches_the_game_is_kept_under_the_file_its_block_is_written_in
    watching = VBlank.playthrough("watch") { wait_until("the title is up") { |game| game.frames_played > 3 } }

    refute_nil watching.snapshot_fingerprint
    assert_equal watching.snapshot_fingerprint, watching.snapshot_fingerprint
  end

  def test_a_block_with_no_file_to_read_has_no_fingerprint
    watching = eval('VBlank.playthrough("watch") { wait_until("a frame") { |game| game.frames_played > 3 } }', binding, "(no file)", 1) # rubocop:disable Security/Eval

    assert_nil watching.snapshot_fingerprint
  end
end
