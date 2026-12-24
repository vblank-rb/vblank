# frozen_string_literal: true

require "stringio"

# What a cartridge of examples/piano.rb sounds, heard in the emulator: how much of each note is in
# the waves it makes. A test that includes this gives the console and the samples a second its
# emulator records.
module PianoHearing
  NOTES = { c3: 130.81, g3: 196.00, d4: 293.66, e4: 329.63 }.freeze # in waves a second
  STARTS_AFTER = 0.03    # seconds into a note, past its strike
  LISTENED = 0.3         # seconds listened to
  SECOND_NOTE = 24 / 60.0 # the melody's second note, seconds after its first

  # The first note is E over the chord of C and G, and the second is D, with the chord still held.
  # A note that is not playing is what each one that is playing is measured against.
  def assert_piano_sounds_three_notes_and_cuts_none_short(console, rate:)
    heard = piano_waves(console)
    onset = heard.index { |sample| sample.abs > heard.map(&:abs).max / 4 }

    refute_nil onset, "the piano makes no sound"
    first = note_strengths(heard, onset, rate)
    second = note_strengths(heard, onset + (SECOND_NOTE * rate).to_i, rate)

    %i[e4 c3 g3].each { |note| assert_operator first[note], :>, 8 * first[:d4], "#{note} with the first note: #{first}" }
    %i[d4 c3].each { |note| assert_operator second[note], :>, 8 * second[:e4], "#{note} with the second note: #{second}" }
  end

  # The left speaker's samples over the first 80 frames.
  private def piano_waves(console)
    rom = Piano::GAME.build_rom(console: console, out: StringIO.new, err: StringIO.new, profile: false)
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 0)
    reader.step(80)
    reader.audio_samples.each_slice(2).map(&:first)
  end

  # How strong each note's wave is in the samples from +onset+ (a Goertzel sum, under a window that
  # fades its ends in and out).
  private def note_strengths(samples, onset, rate)
    part = samples[onset + (STARTS_AFTER * rate).to_i, (LISTENED * rate).to_i]
    NOTES.transform_values do |waves|
      step = 2 * Math.cos(2 * Math::PI * waves / rate)
      before = last = 0.0
      part.each_with_index do |sample, at|
        faded = sample * (0.5 - (0.5 * Math.cos(2 * Math::PI * at / part.size)))
        before, last = faded + (step * before) - last, before
      end
      Math.sqrt((before**2) + (last**2) - (step * before * last)).round
    end
  end
end
