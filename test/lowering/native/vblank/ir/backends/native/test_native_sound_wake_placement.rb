# frozen_string_literal: true

require "test_helper"
require "native_comparison"
require "sound_moments_game"

# A sound effect the sound program starts on a timer wake sounds in the desktop build at the line
# of the frame that wake falls on, as the interpreter's moment for it says (IR::SoundTimeline), and
# not at the frame's start. The cartridge's sound is held to the same moments by the emulator
# tests; here the answer key is the interpreter's own timeline.
#
# Where a note starts inside the frame is read from the recording: the first sample that is not
# silent after a quiet stretch. The desktop build plays a wake's sound a whole frame later than the
# interpreter's moment (it makes a frame's sound before the wakes that follow it have run), so only
# the line within the frame is compared.
class TestNativeSoundWakePlacement < Minitest::Test
  include NativeComparison

  Score = VBlank::Audio::Score
  BLIP = Score.new(tempo: 120, priority: 20, parts: [Score::Part.new(volume: 15, notes: [Score::Note.new(at: 0, key: :A4, length: 4)])])

  # One effect asked for every twentieth pass, on the first square voice, with the sound timer
  # waking 100 times a second: wakes fall at a different line of each frame.
  HUNDRED_A_SECOND = VBlank.game("WAKES100", consoles: %i[gba]) do
    screen :bitmap
    sound_driver interrupts_per_second: 100
    sfx = sound_effects :sfx, { blip: BLIP }
    count = 0
    game_loop do
      count += 1
      if count == 20
        sfx.play :blip
        count = 0
      end
    end
  end

  # The same game on the console's own timer, which wakes twice a frame.
  OWN_TIMER = VBlank.game("WAKESOWN", consoles: %i[gba]) do
    screen :bitmap
    sound_driver
    sfx = sound_effects :sfx, { blip: BLIP }
    count = 0
    game_loop do
      count += 1
      if count == 20
        sfx.play :blip
        count = 0
      end
    end
  end

  FRAMES = 90
  MOST_LINES_APART = 2 # the recording's sample is a third of a line; a line to spare for rounding

  def test_effects_start_at_the_line_of_the_wake_that_takes_them_up_at_100_wakes_a_second
    assert_notes_start_at_their_wakes HUNDRED_A_SECOND
  end

  def test_effects_start_at_the_line_of_the_wake_that_takes_them_up_on_the_consoles_own_timer
    assert_notes_start_at_their_wakes OWN_TIMER
  end

  # The consoles whose desktop voices are the Game Boy's own four, which the Color, the Super
  # Nintendo and the Genesis play too: a hit the sound program starts on the noise voice, each at
  # a different line since 100 wakes a second do not divide a frame.
  def test_hits_start_at_the_line_of_their_wake_on_the_color
    assert_hits_start_at_their_wakes :gbc
  end

  def test_hits_start_at_the_line_of_their_wake_on_the_super_nintendo
    assert_hits_start_at_their_wakes :snes
  end

  def test_hits_start_at_the_line_of_their_wake_on_the_genesis
    assert_hits_start_at_their_wakes :genesis
  end

  private

  def assert_hits_start_at_their_wakes(console_name)
    program = SoundMomentsGame.program(console: console_name, driver: { interrupts_per_second: 100 },
                                       chime_on: { 5 => nil, 12 => nil, 19 => nil, 26 => nil })
    # A hit is heard one step of its hiss after the wake that starts it (the noise channel's first
    # state reaches the speaker a step after the trigger), and the hits here are A5's.
    step_seconds = VBlank::Audio::Sound.noise_note_step_ticks(880.0).to_f / VBlank::Audio::Sound::NOISE_CLOCK_HZ
    assert_notes_start_at_their_wakes program, voice: :noise, first_step_seconds: step_seconds
  end

  def assert_notes_start_at_their_wakes(game, voice: :square1, first_step_seconds: 0.0)
    program = game.is_a?(VBlank::IR::Nodes::Program) ? game : Native.new.checked_program(game, err: nil)
    console = program.described_console
    wanted = wake_lines_of_notes(program, console)
    heard = note_start_lines(program, console, voice).map do |line|
      lines_a_frame = console.cycles_a_frame / console.cycles_a_line
      (line - (first_step_seconds * console.cycles_a_second / console.cycles_a_line)) % lines_a_frame
    end

    assert_operator wanted.length, :>=, 3, "the interpreter starts too few notes to compare"
    assert_equal wanted.length, heard.length, "the desktop build starts #{heard.length} notes and the interpreter #{wanted.length}"
    wanted.zip(heard).each_with_index do |(want, got), n|
      apart = (want - got).abs
      apart = (console.cycles_a_frame / console.cycles_a_line) - apart if apart > (console.cycles_a_frame / console.cycles_a_line) / 2
      assert_operator apart, :<=, MOST_LINES_APART,
                      "note #{n + 1} starts at line #{got.round(1)} of its frame on the desktop build, and the wake that starts it is at line #{want.round(1)}"
    end
  end

  # The line of its frame each note's wake falls on, in the interpreter, for notes that sound.
  def wake_lines_of_notes(program, console)
    run = Reference.new
    run.run(program, frames: FRAMES)
    run.timed_audio.select { |timed| timed.entry.first == :voice && timed.entry[3].positive? }.map do |timed|
      Rational(timed.moment % console.cycles_a_frame, console.cycles_a_line).to_f
    end
  end

  # The levels a voice stood at, from what its speaker played: a console whose speakers are heard
  # through a capacitor goes on sinking to nought after a note, so the capacitor is undone. This
  # replays the runtime's own whole-number charge from the run's first sample
  # (through_the_capacitor in rg_sound.c): the speaker's sample is the level less the charge,
  # rounded to a whole step, and only one level rounds to it. So each level comes back exactly, and
  # a voice standing even one unit above nought between two notes is not quiet.
  def levels_before_the_capacitor(recording, speaker)
    return recording.samples unless speaker.capacitor?

    kept = speaker.charge_kept_at(recording.rate)
    charge = 0
    recording.samples.map do |sample|
      level = ((sample * 65_536) + charge + 32_767) >> 16
      from = level * 65_536
      charge = from - (((from - charge) * kept) >> 16)
      level
    end
  end

  # The line of its frame each note starts at in the desktop build's +voice+.
  def note_start_lines(program, console, voice)
    recording = VBlank::Diagnostics::SoundRecording.of(program, on: :native, frames: FRAMES, only: voice)
    samples = levels_before_the_capacitor(recording, console.speaker_output)
    per_frame = recording.rate * Rational(console.cycles_a_frame, console.cycles_a_second)
    # The desktop build's voice stands at exactly nought until a note starts, so a note starts at
    # the first sample that is not, after a stretch of nought longer than half a frame.
    quiet = 0
    starts = []
    samples.each_with_index do |sample, at|
      if sample.zero?
        quiet += 1
      else
        starts << at if quiet > per_frame / 2
        quiet = 0
      end
    end
    starts.map { |at| ((at % per_frame) / per_frame * (console.cycles_a_frame / console.cycles_a_line)).to_f }
  end
end
