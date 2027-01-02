# frozen_string_literal: true

require "test_helper"
require "sound_comparison"

# A Color game played by a computer's build against its own cartridge in the emulator: as loud, and
# centred alike, the whole tune and each of the chip's voices alone. The three builds are held to
# each other sample for sample (test/runtime_sounds.rb), so one of them is enough to hold to the
# cartridge, and every build is held to the others here on the Color.
class TestColorLoudness < Minitest::Test
  include SoundComparison

  FRAMES = 150
  # The stretch compared, from each run's first loud sample: two seconds, which is the tune once.
  SECONDS = 2.0
  # The pass the sound starts on, a third of a second in, and how long before it the cartridge's
  # speaker is left to settle from power-on, which is the emulator's start and no note.
  STARTS_ON = 20
  SETTLED_SECONDS = 0.25
  LOUD = 500

  # How far apart the two may be. A step of a voice's loudness at its top, 15 to 14, is 0.6 dB, so a
  # build within half a decibel is nearer the cartridge than the smallest change a note can make.
  LOUDNESS_APART_DB = 0.5
  # The middle each is heard about, as a share of the cartridge's loudness: a capacitor holds no
  # steady level, so what is left is the tail of the last note at the end of the stretch.
  CENTRE_APART_SHARE = 0.02

  # No two voices here play one pitch or its octave: how two such waves add up is where each stood
  # as it began, which the cartridge's start-up decides, and can be a decibel either way.
  private def tune
    VBlank.game("LOUDNESS", consoles: %i[gbc]) do
      song :tune do
        tempo 120
        voice(:melody) { duty :half; volume 12; note :A4, :quarter; note :C5, :quarter; rest :quarter; note :E5, :quarter }
        voice(:bass) { duty :quarter; volume 10; note :D3, :half; note :F3, :half }
        voice(:pad, plays: :wave) { volume 12; note :B3, :half; note :G3, :half }
        voice(:drums, plays: :noise) { decay :medium; 4.times { note :C4, :quarter } }
      end
      pass = 0
      game_loop do
        pass += 1
        play_song :tune if pass == STARTS_ON
      end
    end.program(console: :gbc)
  end

  # A recording the Color can play as it is: each sample at one end or the other.
  private def recording(volume = :full)
    VBlank.game("CLAP", consoles: %i[gbc]) do
      clap = sample :clap, pcm: Array.new(20_000) { |i| (i / 20).odd? ? 127 : -128 }, rate: 8192
      pass = 0
      game_loop do
        pass += 1
        clap.play(volume: volume) if pass == STARTS_ON
      end
    end.program(console: :gbc)
  end

  # The compared stretch of +program+ heard on +on+: its mean, and its loudness (rms). The
  # emulator's resampler has a filter of its own after the chip's, which no console has, so a
  # build's loudness is read through that one too (SoundComparison). Its mean is read as the build
  # plays it.
  private def mean_and_loudness(program, on:, only: nil)
    played = Recording.of(program, on: on, frames: FRAMES, only: only)
    from = (SETTLED_SECONDS * played.rate).round
    from += 1 until played.samples[from].abs > LOUD
    samples = on == :cartridge ? played.samples : as_the_emulator_hands_over(played)
    stretch, heard = [played.samples, samples].map { |all| all[from, (SECONDS * played.rate).round] }
    [stretch.sum.fdiv(stretch.size), Math.sqrt(heard.sum { |sample| sample * sample }.fdiv(heard.size))]
  end

  private def as_the_emulator_hands_over(played)
    through_the_high_pass(Heard.new(kind: :square, samples: played.samples, rate: played.rate, full_jump: 1)).samples
  end

  private def assert_heard_as_the_cartridge(program, only: nil)
    (console_mean, console_loudness), (mean, loudness) = %i[cartridge ruby].map { |on| mean_and_loudness(program, on: on, only: only) }
    apart = 20 * Math.log10(loudness / console_loudness)

    assert_in_delta 0, apart, LOUDNESS_APART_DB, "how much louder than the cartridge, in decibels"
    assert_in_delta console_mean, mean, CENTRE_APART_SHARE * console_loudness, "the middle the sound is heard about"
  end

  def test_a_tune_is_as_loud_as_the_cartridge_and_centred_alike
    assert_heard_as_the_cartridge tune
  end

  Recording::VOICES.each_key do |voice|
    define_method(:"test_the_#{voice}_voice_alone_is_as_loud_as_the_cartridges_and_centred_alike") do
      assert_heard_as_the_cartridge tune, only: voice
    end
  end

  # A recording plays on the wave voice on a Color, so it goes through the same capacitor, at that
  # voice's own loudness: three quarters plays at full, and half and a quarter drop the remainder of
  # its fifteen levels.
  %i[full three_quarter half quarter].each do |volume|
    define_method(:"test_a_recording_at_#{volume}_is_as_loud_as_the_cartridges_and_centred_alike") do
      assert_heard_as_the_cartridge recording(volume)
    end
  end

  def test_the_three_builds_play_the_same_samples
    [tune, recording, recording(:half)].each do |program|
      %i[left right].each do |side|
        native, *others = %i[native js ruby].map { |on| Recording.of(program, on: on, frames: 60, side: side) }

        others.each { |other| assert_nil native.first_difference(other), "the #{side} speaker differs" }
      end
    end
  end
end
