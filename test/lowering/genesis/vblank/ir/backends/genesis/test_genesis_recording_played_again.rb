# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# The Genesis sounds one recording at a time, and a play while one sounds is dropped. A game that
# wants the recording from its start again stops it first. Heard here in the cartridge's own sound,
# in each way the console plays a recording: alone or under a song, and from the frame's blank or
# from a sound driver's timer.
class TestGenesisRecordingPlayedAgain < Minitest::Test
  RATE = 9800
  # One second of a loud wave.
  CLIP = Array.new(RATE) { |at| (Math.sin(at * 0.3) * 100).round }.freeze
  FIRST_PLAY = 30
  SECOND_PLAY = 60
  FRAMES_A_SECOND = 60
  # A play is heard a few frames after the pass that asks for it.
  LATE_BY = 1..5
  # Above the console's own noise and the quiet song, in the emulator's samples.
  LOUD = 1500

  # The last frame of the recording in a game that plays it on two passes, stopping it before the
  # second where +stops+.
  private def last_loud_frame(stops:, with_song:, with_driver:)
    clip = CLIP
    game = VBlank.game("AGAIN", consoles: %i[genesis]) do
      sound_driver interrupts_per_second: 50 if with_driver
      if with_song
        song :tune do
          tempo 120
          voice(:square) { volume 2; 8.times { note :C4, :quarter; note :E4, :quarter } }
        end
        play_song :tune
      end
      crack = sample :crack, pcm: clip, rate: RATE
      count = 0
      game_loop do
        count += 1
        crack.play if count == FIRST_PLAY
        if count == SECOND_PLAY
          crack.stop if stops
          crack.play
        end
      end
    end
    Dir.mktmpdir do |folder|
      path = File.join(folder, "again.md")
      game.build_rom(console: :genesis, out: nil, err: nil).write(path)
      core = VBlank::Diagnostics::Emulator.open_genesis(path)
      (1..160).select { core.run_frame.take_audio.map(&:abs).max.to_i > LOUD }.last
    end
  end

  [false, true].product([false, true]).each do |with_song, with_driver|
    ways = "#{with_song ? 'under_a_song' : 'alone'}_#{with_driver ? 'with_a_sound_driver' : 'with_no_sound_driver'}"

    define_method(:"test_a_recording_stopped_and_played_again_#{ways}_sounds_for_its_whole_length") do
      late_by = last_loud_frame(stops: true, with_song: with_song, with_driver: with_driver) - (SECOND_PLAY + FRAMES_A_SECOND)

      assert_includes LATE_BY, late_by
    end

    define_method(:"test_a_recording_only_played_again_#{ways}_ends_with_its_first_play") do
      late_by = last_loud_frame(stops: false, with_song: with_song, with_driver: with_driver) - (FIRST_PLAY + FRAMES_A_SECOND)

      assert_includes LATE_BY, late_by
    end
  end
end
