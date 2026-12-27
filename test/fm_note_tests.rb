# frozen_string_literal: true

# Notes of an `fm:` instrument on a console that sounds one recording at a time, read off what
# its cartridge puts out of the speaker: several notes one after another, each at its own pitch
# and time.
#
# The interpreter logs a play nobody hears on these consoles (a chord's second note), so do not
# trust its log for the cut. What is heard is read off the cartridge.
module FMNoteTests
  # The frames a note starts on: the second and third while the one before still rings.
  STARTS = { 2 => :E5, 32 => :C6, 62 => :A4 }.freeze

  # The notes a game could be wrong by and still sound near: each note and its two neighbours.
  NEAR = %i[Gs4 A4 As4 Ds5 E5 F5 B5 C6 Cs6].freeze

  # The one of them past the highest note a game can name, in hertz.
  ABOVE_HIGHEST_NOTE = { Cs6: 1108.73 }.freeze

  def test_each_note_is_heard_at_its_own_pitch_and_takes_over_from_the_one_still_ringing
    heard = recording(220)

    STARTS.each do |frame, note|
      assert_equal note, strongest_of(heard.call(frame + 4, 20), NEAR), "the note asked for on frame #{frame}"
    end
  end

  def test_each_note_starts_on_the_frame_the_interpreter_plays_it
    heard = recording(220)
    before = nil

    interpreted_frames.zip(STARTS.values).each do |frame, note|
      assert_in_delta frame, start_of(heard, note, after: before, near: frame), 2, "where #{note} starts"
      before = note
    end
  end

  def test_a_struck_note_ends
    heard = recording(220)

    assert_operator level_of(heard.call(66, 20)), :>, 1000
    assert_operator level_of(heard.call(180, 30)), :<, 100, "the last note still sounds"
  end

  # Whether +entry+ of the sound log is a note of the bell starting.
  private def bell_play?(entry) = entry == [:sample, :bell]

  # The frame the interpreter plays each note on, counted as a recording of the cartridge is.
  private def interpreted_frames
    run = VBlank::IR::Backends::Reference.new
    frame = 0
    seen = 0
    frames = []
    run.each_vblank do
      frame += 1
      plays = run.audio.count { |entry| bell_play?(entry) }
      frames << frame if plays > seen
      seen = plays
    end
    run.run(notes_program, frames: 80)
    assert_equal STARTS.size, frames.size, "the interpreter's notes"
    frames
  end

  # The frame +note+ takes over from +after+ (nil for silence): the middle of the first two frames
  # in which it is the stronger of the two and near the strength it then has.
  private def start_of(heard, note, after:, near:)
    full = strength_of(heard.call(near + 6, 2), note)
    found = (near - 10..near + 14).step(0.25).find do |from|
      (0..3).all? do |half|
        part = heard.call(from + (half / 2.0), 2)
        strength = strength_of(part, note)
        strength > 0.4 * full && (after.nil? || strength > strength_of(part, after))
      end
    end
    found ? found + 1 : Float::INFINITY
  end

  private def notes_program
    VBlank.game("NOTES", consoles: %i[gba gbc genesis]) do
      screen :tiled
      bell = instrument :bell, fm: :bell
      frame = 0
      game_loop do
        frame += 1
        bell.play :E5 if frame == 2
        bell.play :C6 if frame == 32
        bell.play :A4 if frame == 62
      end
    end.program(console: game_console)
  end

  private def recording(frames)
    program = notes_program
    heard = VBlank::Diagnostics::SoundRecording.of(program, on: :cartridge, frames: frames)
    a_frame = heard.rate * program.described_console.frame_seconds
    ->(from, count) { heard.samples[(from * a_frame).to_i, (count * a_frame).to_i] }
  end

  # The spread of +part+ about its own middle.
  private def level_of(part)
    middle = part.sum.fdiv(part.size)
    Math.sqrt(part.sum { |v| (v - middle)**2 } / part.size)
  end

  private def strongest_of(part, notes)
    notes.max_by { |note| strength_of(part, note) }
  end

  # How much of +note+ is in +part+.
  private def strength_of(part, note)
    turn = 2 * Math::PI * ABOVE_HIGHEST_NOTE.fetch(note) { VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(note) } / 44_100
    middle = part.sum.fdiv(part.size)
    re = im = 0.0
    part.each_with_index do |v, i|
      re += (v - middle) * Math.cos(turn * i)
      im += (v - middle) * Math.sin(turn * i)
    end
    Math.hypot(re, im) / part.size
  end
end
