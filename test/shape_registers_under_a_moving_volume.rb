# frozen_string_literal: true

require "shapes_under_a_moving_volume"

# The first square voice's pitch and duty registers, read as they were last written, while the
# game moves the music volume: what the recorded sound's shares of time can miss.
#
# For a console whose writes the emulator lists. A test includes this beside
# ShapesUnderAMovingVolume and says how a write changes [pitch, duty] (+voice_after+).
module ShapeRegistersUnderAMovingVolume
  def test_the_chips_pitch_and_duty_are_the_same_while_the_volume_moves
    part = { vibrato: { depth: 15, speed: 8 }, duty: %i[eighth quarter half three_quarter] }
    wakes.each do |rate|
      still, moving = [false, true].map { |moves| registers_by_frame(rate, moves, **part).drop(60) }

      assert_equal still, moving, "#{rate} wakes a second: [pitch, duty] at the end of each frame"
    end
  end

  # The pitches the chip holds once a note sounds, in turn, are the note's own moved by each of
  # the steps the interpreter's log gives, with the volume moving.
  def test_the_chips_pitches_are_the_interpreters_steps_while_the_volume_moves
    vibrato = { depth: 15, speed: 8 }
    sound = VBlank::Audio::Sound
    base = sound::SQUARE_LONGEST_WAVE - sound.square_wave_ticks(VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(:C5))

    wakes.each do |rate|
      program = build_of(rate, true, vibrato: vibrato).source_program
      log = VBlank::IR::Backends::Reference.new.run(program, frames: 180).audio
      expected = log.filter_map { |kind, voice, steps| base + steps if kind == :wobble && voice == 1 }
      pitches = registers_by_frame(rate, true, vibrato: vibrato).map(&:first)
      chip = pitches.compact.reject(&:zero?).chunk_while(&:==).map(&:first)

      assert_operator chip.size, :>=, 10
      assert_equal expected.first(chip.size), chip, "#{rate} wakes a second: the first voice's pitch, each time it changes"
    end
  end

  private def build_of(rate, moves, **part) = VBlank.build("SHAPES", console: console, out: nil, err: nil, &game_of(rate, moves, **part))

  # [pitch, duty] at the end of each frame.
  private def registers_by_frame(rate, moves, **part)
    reader = VBlank::Diagnostics::Verifier.new(build_of(rate, moves, **part), frames: 0)
    reader.watch_sound
    voice = [nil, nil]
    Array.new(180) do
      reader.step(1)
      voice = reader.sound_writes.inject(voice) { |held, write| voice_after(held, write) }
    end
  ensure
    reader&.close
  end
end
