# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fm_part_tests"

# A recording plays for as long as its rate says, however busy the game is. The busy game here is two
# scrolling planes, a plane written every second frame, thirty sprites moving, and a song of five FM
# parts striking a note every two frames (a scene like a story's, with its music).
#
# The sound processor writes every FM register of a song itself, one entry of a queue between two
# samples (docs/genesis/dma-and-the-sound-processor.md, "A song's notes"). An entry takes longer than
# the time between two samples, so the sample after it comes a tick late and the tick it ran over is one
# the processor must pass over, or the recording runs slow: a recording given 11800 samples a second took
# a twentieth longer than that under this song.
#
# The sound is the FM chip's sixth voice alone (`hearing(only:)`), which is where the recording plays, so
# the song does not mix into what is measured. The recording is a long square wave: what is measured is
# how long it sounds from its first loud sample to its last, which a recording that runs slow makes longer.
class TestGenesisRecordingRateInABusyScene < Minitest::Test
  include FMPartTests

  SAMPLE_RATE = 44_100
  WAVES = 800
  # Fifteen samples up and fifteen down: a wave is thirty samples of the recording.
  WAVE = (([100] * 15) + ([-100] * 15)).freeze
  RECORDED_SAMPLES = WAVES * WAVE.size
  LOUD = 1000
  # How far the length may be from the rate's, as a share of it. A quiet game keeps well inside this, and a
  # song of five parts took 2 to 3 percent more before the entry's tick was paid.
  HELD_SHARE = 0.006

  # Rates from the lowest a story plays to the highest the processor's tick allows.
  RATES = [9_500, 11_800, 13_000].freeze

  private def busy_game(rate:, song_parts:)
    bell = bell_instrument
    clip = WAVE * WAVES
    VBlank.build("BUSYREC", console: :genesis, out: nil, err: nil) do
      screen :tiled
      enable_sound
      image(:cell, "#" => :red) { Array.new(8, "########").join("\n") }
      image(:other, "#" => :blue) { Array.new(8, "########").join("\n") }
      tiles :set, "#" => :cell, "." => :other
      map = Array.new(32) { |row| Array.new(64) { |col| (col + row).even? ? "#" : "." }.join }
      far = background :far, tiles: :set, map: map
      near = background :near, tiles: :set, map: map
      things = Array.new(30) { |i| sprite :cell, at: [8 + ((i % 10) * 20), 8 + ((i / 10) * 24)] }
      recording = sample(:clip, pcm: clip, rate: rate)
      if song_parts.positive?
        song(:tune) do
          tempo 450
          song_parts.times { |n| voice(:"f#{n}", plays: bell) { |v| 40.times { v.note :C4, :sixteenth } } }
        end
        play_song :tune
      end
      t = var :t, 0
      game_loop do
        t += 1
        far.scroll_by 1, 0
        near.scroll_by 2, 1
        near.set_tile t % 32, 4, "." if t.even?
        if t.odd?
          8.times { |k| far.set_tile k, 20, "#" }
        else
          8.times { |k| far.set_tile k, 20, "." }
        end
        things.each_with_index { |thing, i| thing.move_to 8 + ((i % 10) * 20) + (t & 7), 8 + ((i / 10) * 24) }
        recording.play if t == 10
      end
    end
  end

  # How long the recording sounds, as samples a second it was played at: its length over the time between
  # its first loud sample and its last.
  private def rate_heard(rate:, song_parts:)
    Dir.mktmpdir("busy") do |folder|
      path = File.join(folder, "busy.md").tap { |file| busy_game(rate: rate, song_parts: song_parts).write(file) }
      reader = VBlank::Diagnostics::Verifier.new(VBlank::Diagnostics::CartridgeFile.new(path), frames: 0)
      begin
        reader.hearing(only: [:fm6]).step(((RECORDED_SAMPLES / rate.to_f) * 60).ceil + 40)
        left = reader.audio_samples.each_slice(2).map(&:first)
        loud = left.each_index.select { |i| left[i].abs > LOUD }
        RECORDED_SAMPLES * SAMPLE_RATE / (loud.last - loud.first).to_f
      ensure
        reader.close
      end
    end
  end

  RATES.each do |rate|
    define_method(:"test_a_recording_at_#{rate}_keeps_its_rate_under_a_song_in_a_busy_game") do
      quiet = rate_heard(rate: rate, song_parts: 0)

      assert_in_delta rate, quiet, rate * HELD_SHARE, "the game with no song plays the rate given"
      assert_in_delta rate, rate_heard(rate: rate, song_parts: 5), rate * HELD_SHARE
    end
  end
end
