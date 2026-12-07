# frozen_string_literal: true

require "test_helper"
ShareableConstants.require_file(VBlank.root.join("examples/pong").to_s)

# examples/pong.rb on DOS, played through its title and difficulty screens into a rally that the CPU wins, so its music
# fades out as the last point is scored and the song stops (`fade_music_out`, `music_volume`, `stop_music`). The
# cartridge is held to the interpreter's sound log pass for pass and the AdLib's writes to what each entry means
# (DOS::CheckedRun), and the fade is heard: the loudest sample of each frame falls to silence.
class TestPongOnDOS < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  # A pressed through the title and the difficulty screen, a few frames each.
  START_FRAMES = Ractor.make_shareable([3..8, 20..25])

  # Frames to the end of a game when the paddle is left alone: the CPU scores five points, and the song
  # fades out and stops (the interpreter says it by 1800 frames). About a minute of DOSBox.
  FRAMES = 1900

  def test_the_music_fades_out_when_the_last_point_is_scored_and_the_song_stops
    run = DOS::CheckedRun.new
    run.input_each_frame { |frame| START_FRAMES.any? { |presses| presses.cover?(frame) } ? [:a] : [] }
    run.run(PongGame::GAME.program(console: :dos), frames: FRAMES)
    loud = run.loudest_each_frame
    levels = run.audio.select { |entry| entry.first == :loudness }.map(&:last).uniq

    assert_includes run.audio, [:stop_music], "the song stopped once the fade was over"
    assert_operator levels.size, :>, 4, "the volume walked down in steps"
    assert_operator loud.first(400).max, :>, 1000, "the song is heard in the rally"
    assert_operator loud.last(30).max, :<, 100, "and is silent at the end"
  end
end
