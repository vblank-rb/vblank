# frozen_string_literal: true

# A held note with a vibrato or a list of duties sounds the same while the game moves the music
# volume. A move strikes the note again, and on a timer that wakes more than once a frame no
# frame of the shapes need be due on that wake, so the strike itself has to carry the pitch and
# the duty the note is on. The sound log tells nothing of this, so the recorded sound is measured:
# a runtime's wave is high and low at the same samples with the volume moving or still, and a
# console's chip, whose wave starts again at a strike, spends the same share of its time at each.
#
# Each player's test includes this and says which it is (+player+, a SoundRecording's +on:+), and
# +console+ where it is not the Advance, +wakes+ where its timer cannot make these rates, and
# +only+ where its reader cannot hear one voice alone (the game plays one).
module ShapesUnderAMovingVolume
  def test_a_vibrato_stays_off_its_own_pitch_while_the_volume_moves
    wakes.each do |rate|
      still, moving = [false, true].map { |moves| samples_of(rate, moves, vibrato: { depth: 15, speed: 8 }) }
      next assert_same_wave(still, moving, rate) unless player == :cartridge

      assert_operator share_at_own_pitch(moving), :<=, share_at_own_pitch(still) + 1.0, "#{rate} wakes a second: percent of the time at the note's own pitch"
    end
  end

  def test_a_list_of_duties_keeps_its_shapes_while_the_volume_moves
    wakes.each do |rate|
      still, moving = [false, true].map { |moves| samples_of(rate, moves, duty: %i[eighth half half half]) }
      next assert_same_wave(still, moving, rate) unless player == :cartridge

      assert_in_delta share_high(still), share_high(moving), 1.0, "#{rate} wakes a second: percent of the wave that is high"
    end
  end

  private def console = :gba
  private def wakes = [120, 250]
  private def only = :square1

  private def assert_same_wave((still, _), (moving, _), rate)
    differing = high(still).zip(high(moving)).count { |one, other| one != other }

    assert_equal 0, differing, "#{rate} wakes a second: samples high in one run and low in the other"
  end

  private def game_of(rate, moves, **part)
    notes = [VBlank::Audio::Score::Note.new(at: 0, key: :C5, length: 4000)]
    tune = VBlank::Audio::Score.new(tempo: 150, parts: [VBlank::Audio::Score::Part.new(notes: notes, **part)])
    proc do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: rate
      music = songs :music, [tune]
      count = var :count, 0
      music_volume 100
      music.play 0
      game_loop do
        count += 1
        if moves
          music_volume 100 if count % 2 == 0
          music_volume 80 if count % 2 == 1
        end
      end
    end
  end

  private def samples_of(rate, moves, **part)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    b.instance_eval(&game_of(rate, moves, **part))
    b.finalize_program
    recording = VBlank::Diagnostics::SoundRecording.of(b.program, on: player, frames: 180, only: only)
    recording.samples.drop(recording.rate) # the first second: the note starting
             .then { |samples| [samples, recording.rate] }
  end

  # The samples above the middle of the wave.
  private def high(samples)
    middle = (samples.max + samples.min) / 2.0
    samples.map { |sample| sample > middle }
  end

  # The percent of the time spent in waves as long as the unmoved note's (C5, 523 Hz).
  private def share_at_own_pitch((samples, rate))
    rises = high(samples).each_cons(2).with_index.filter_map { |(was, now), at| at if !was && now }
    waves = rises.each_cons(2).map { |from, to| to - from }
    own = rate / 523.25
    100.0 * waves.select { |wave| (wave - own).abs < own * 0.022 }.sum / waves.sum
  end

  private def share_high((samples, _rate)) = 100.0 * high(samples).count(true) / samples.size
end
