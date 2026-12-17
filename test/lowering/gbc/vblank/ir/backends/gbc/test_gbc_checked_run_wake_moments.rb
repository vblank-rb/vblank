# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# The Color's checked run holds each entry a sound wake made to that wake's moment, not only the
# count of entries at the end of a pass (RunComparison#wake_moments_difference). The cartridge's
# moments are real (its entries are stamped with the processor's clock as the routine that makes
# them is reached); the nearest-wrong cartridges are the same entries moved the way a lowering
# that played its wakes wrongly would move them.
class TestGBCCheckedRunWakeMoments < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  MadeEntry = VBlank::IR::Backends::RunComparison::MadeEntry
  Game = SoundMomentsGame

  FRAMES = 60
  FRAME = VBlank::Console::COLOR.cycles_a_frame
  LATEST = GBC::CheckedRun::MOST_DOTS_AFTER_TIMER_WAKE

  # The interpreter's run of a song and a chime on the timer.
  private def interpreter
    program = Game.program(console: :gbc, song_on: { 1 => nil }, chime_on: { 12 => nil, 30 => nil })
    VBlank::IR::Backends::Reference.new.run(program, frames: FRAMES)
  end

  private def difference(made) = GBC::CheckedRun.wake_moments_difference(interpreter.timed_audio, made, latest: LATEST, ran_to: FRAMES * FRAME)

  # What a cartridge making each wake's entries +after+ dots after the wake does, +after+ called
  # with the timed entry.
  private def made_by(&after)
    interpreter.timed_audio.filter_map { |t| MadeEntry.new(entry: t.entry, moment: t.moment + after.call(t)) if t.wake }
  end

  def test_a_cartridge_making_each_entry_just_after_its_wake_matches
    assert_nil difference(made_by { 2000 })
  end

  def test_a_cartridge_making_the_entries_of_a_wake_in_turn_after_the_first_matches
    assert_nil difference(made_by { |t| t.entry.first == :note ? 2000 : 3 * LATEST })
  end

  def test_wakes_batched_at_the_end_of_their_frame_are_late
    batched = made_by { |t| (((t.moment / FRAME).floor + 1) * FRAME) - t.moment }

    assert_match(/wake \d+ \(timer\).*first entry \d+ after it/, difference(batched))
  end

  def test_one_wake_late_is_late
    period = interpreter.sound_timeline.wake_period

    assert_match(/first entry/, difference(made_by { period }))
  end

  # A wake that decided ten effects asked for in one pass is allowed more for each one after the
  # first (CheckedRun::MOST_DOTS_AFTER_TIMER_WAKE_PER_EFFECT_DECIDED), and no more than that.
  def test_a_wake_that_decided_ten_effects_is_allowed_for_ten_but_not_a_wake_late
    per_effect = GBC::CheckedRun::MOST_DOTS_AFTER_TIMER_WAKE_PER_EFFECT_DECIDED
    ten = ->(_moment) { LATEST + (9 * per_effect) }
    period = interpreter.sound_timeline.wake_period
    check = ->(after) { GBC::CheckedRun.wake_moments_difference(interpreter.timed_audio, made_by { after }, latest: ten, ran_to: FRAMES * FRAME) }

    assert_nil check.(18_063)
    assert_match(/first entry/, check.(period))
    assert_match(/first entry/, GBC::CheckedRun.wake_moments_difference(interpreter.timed_audio, made_by { 18_063 }, latest: LATEST, ran_to: FRAMES * FRAME))
  end

  def test_an_entry_before_its_wake_is_early
    assert_match(/before it/, difference(made_by { -1 }))
  end

  def test_an_entry_never_made_is_missing
    made = made_by { 2000 }
    made.pop

    assert_match(/never made/, difference(made))
  end

  def test_the_cartridge_plays_the_game_as_the_interpreter_does_wake_by_wake
    program = Game.program(console: :gbc, song_on: { 1 => nil }, chime_on: { 12 => nil, 30 => nil })
    run = GBC::CheckedRun.new.run(program, frames: FRAMES)

    assert_operator run.sound_entries_made.size, :>, 20
  end

  # A game on the blank clock whose passes take two frames: each blank's frame of music is played
  # at its own blank (entered within the code before the wake, and its entries before the wake
  # returns, which the checked run holds it to), with the
  # volume, the stop and the tune named in a pass heard from the blank that ends it, as the
  # interpreter hears them. The run fails at the first entry made at the wrong blank.
  def test_a_blank_clock_game_with_two_frame_passes_plays_each_blank_where_the_interpreter_does
    run = GBC::CheckedRun.new.run(two_frame_pass_song_program, frames: 40)

    assert_operator run.sound_entries_made.size, :>, 8
  end

  # What a blank wake's entries are held to, in these tests with synthetic entries: the wake's own
  # work, to where the cartridge's code after its return is reached. The checked run reads that
  # from the cartridge's arrivals; here it is some lines.
  WAKE_SPAN = 8 * 456

  # A wake the interrupt plays comes within the code between its blank and the call (a count in
  # machine cycles, Runtime::Frame's interrupt); the same wake a few lines on, or a frame on,
  # does not.
  def test_a_wake_entered_from_the_interrupt_is_held_to_the_interrupts_own_code
    blanks = [1_000, 1_000 + FRAME, 1_000 + (2 * FRAME)]
    within = GBC::CheckedRun::INTERRUPT_TO_WAKE_MACHINE_CYCLES * GBC::CheckedRun::DOTS_PER_MACHINE_CYCLE
    check = ->(after) { GBC::CheckedRun.blank_wake_late_difference(blanks, GBC::CheckedRun.blank_wakes(blanks, [blanks[0] + after], [], []), 1) }

    assert_nil check.(within)
    assert_match(/wake of blank 1 was entered/, check.(within + (5 * 456)))
    assert_match(/wake of blank 1 was entered/, check.(FRAME))
  end

  # A wake the wait plays after the blank's copies comes within the wait's own code from where the
  # copies ended; a few lines on, or a frame on, does not, though it is after the blank.
  def test_a_wake_entered_after_the_copies_is_held_to_the_waits_own_code
    blanks = [1_000, 1_000 + FRAME]
    copies = 1_000 + 3_000
    within = GBC::CheckedRun::COPIES_TO_WAKE_MACHINE_CYCLES * GBC::CheckedRun::DOTS_PER_MACHINE_CYCLE
    check = ->(after) { GBC::CheckedRun.blank_wake_late_difference(blanks, GBC::CheckedRun.blank_wakes(blanks, [copies + after], [], [copies]), 1) }

    assert_nil check.(within)
    assert_match(/after the blank's copies were done/, check.(within + (5 * 456)))
    assert_match(/after the blank's copies were done/, check.(FRAME))
  end

  # A second wake owed at one wait is entered from where the first one's code returned.
  def test_a_second_owed_wake_is_held_to_the_wait_from_the_first_ones_return
    blanks = [1_000, 1_000 + FRAME]
    copies = FRAME + 3_000
    within = GBC::CheckedRun::COPIES_TO_WAKE_MACHINE_CYCLES * GBC::CheckedRun::DOTS_PER_MACHINE_CYCLE
    first = copies + within
    first_over = first + 5_000
    wakes = GBC::CheckedRun.blank_wakes(blanks, [first, first_over + within], [first_over], [copies])

    assert_nil GBC::CheckedRun.blank_wake_late_difference(blanks, wakes, 1)
    late = GBC::CheckedRun.blank_wakes(blanks, [first, first_over + within + (5 * 456)], [first_over], [copies])

    assert_match(/wake of blank 2 was entered/, GBC::CheckedRun.blank_wake_late_difference(blanks, late, 1))
  end

  # An entry of a wake comes before its wake's code returns. The same entries made a few lines
  # after that, or a frame later as a build batching them at the pass's end would make them, do not
  # match.
  def test_entries_made_after_the_wake_returned_are_late
    interpreted = VBlank::IR::Backends::Reference.new.run(two_frame_pass_song_program, frames: 30)
    entries = interpreted.timed_audio.select(&:wake)
    made = ->(after) { entries.map { |t| MadeEntry.new(entry: t.entry, moment: t.moment + after) } }
    check = ->(after) { GBC::CheckedRun.wake_moments_difference(interpreted.timed_audio, made.(after), latest: WAKE_SPAN, ran_to: 30 * FRAME) }

    assert_nil check.(WAKE_SPAN)
    assert_match(/first entry/, check.(WAKE_SPAN + (5 * 456)))
    assert_match(/first entry/, check.(FRAME))
  end

  # A song named `this_frame: true` at the end of a pass that takes two frames is called after the
  # blank in the middle of it, and the cartridge plays its first frame there. The interpreter is
  # told where the call was made (Reference#move_sound_calls), so the blank in the middle does not
  # hear it.
  def test_a_this_frame_song_called_late_in_a_two_frame_pass_plays_where_the_cartridge_called_it
    run = GBC::CheckedRun.new.run(late_call_song_program, frames: 40)

    assert_operator run.sound_entries_made.size, :>, 8
  end

  # The nearest wrong cartridge makes the first frame a blank after the call, as a lowering that put
  # the call on the request list for the next wake would: the interpreter's entries made at the call
  # are a frame late.
  def test_a_this_frame_song_played_a_blank_after_its_call_is_late
    program = late_call_song_program
    started = notes_by_moment(program, nil).first
    interpreted = VBlank::IR::Backends::Reference.new.frames_each_pass { 2 }.move_sound_calls([(started / FRAME) + Rational(7, 5)]).run(program, frames: 12)
    latest = WAKE_SPAN
    entries = interpreted.timed_audio.select(&:wake)
    made = ->(late) { entries.map { |t| MadeEntry.new(entry: t.entry, moment: t.moment + ((t.moment % FRAME).zero? ? 2000 : late)) } }
    check = ->(late) { GBC::CheckedRun.wake_moments_difference(interpreted.timed_audio, made.(late), latest: latest, ran_to: 12 * 2 * FRAME) }

    assert_nil check.(2000)
    assert_match(/first entry/, check.(FRAME))
  end

  # A sound effect asked for in a pass that takes two frames is heard from the blank that ends it,
  # as the interpreter's blank wake hears it, so the blank in the middle of the pass does not
  # start it. The cartridge decides the ask at that wake, from the request list.
  def test_a_blank_clock_effect_asked_in_a_two_frame_pass_starts_at_the_blank_that_ends_it
    run = GBC::CheckedRun.new.run(two_frame_pass_effect_program, frames: 40)

    assert_operator run.sound_entries_made.size, :>, 8
  end

  # The same with so many effects that they are played from banks (Runtime::EffectTable): the
  # ask goes on the request list too, and the wake ranks what was asked.
  def test_a_banks_mode_effect_asked_in_a_two_frame_pass_starts_at_the_blank_that_ends_it
    run = GBC::CheckedRun.new.run(two_frame_pass_effect_program(extra_effects: 80), frames: 40)

    assert_operator run.sound_entries_made.size, :>, 8
  end

  # A game on the blank clock whose passes take two frames plays a recording that loops, and a
  # stop of it. Each lap of the loop is held to the blank wake the interpreter logs it at, like
  # the song's notes.
  def test_a_blank_clock_game_with_two_frame_passes_brings_a_recording_round_at_its_blank
    run = GBC::CheckedRun.new.run(two_frame_pass_recording_program, frames: 60)

    assert_operator run.sound_entries_made.count { |entry, _| entry == [:sample, :loop] }, :>, 2
  end

  # The nearest wrong cartridge brings the loop round a frame late, as a build that counted laps
  # a blank behind would. The same entries a frame later fail the check.
  def test_a_recording_brought_round_a_frame_late_is_late
    interpreted = VBlank::IR::Backends::Reference.new.frames_each_pass { 2 }.run(two_frame_pass_recording_program, frames: 60)
    latest = WAKE_SPAN
    laps = interpreted.timed_audio.count { |t| t.wake && t.entry == [:sample, :loop] }
    made = lambda do |late|
      interpreted.timed_audio.map { |t| MadeEntry.new(entry: t.entry, moment: t.moment + (t.wake.nil? ? 0 : (t.entry.first == :sample ? late : 2000))) }
    end
    check = ->(late) { GBC::CheckedRun.wake_moments_difference(interpreted.timed_audio, made.(late), latest: latest, ran_to: 60 * 2 * FRAME) }

    assert_operator laps, :>, 2
    assert_nil check.(2000)
    assert_match(/first entry/, check.(FRAME))
  end

  # A recording's play is held to its routine's work from where the routine was reached
  # (rt_clip_play), which is the call's moment. The nearest wrong cartridge logs the play at the
  # call and starts the clip a blank later: the call's moment is then a blank after its entry.
  def test_a_recording_logged_a_blank_before_its_clip_started_is_early
    program = two_frame_pass_recording_program(with_song: false, play_after_work: true)
    interpreted = VBlank::IR::Backends::Reference.new.frames_each_pass { 2 }.move_recording_calls([Rational(27, 5)]).run(program, frames: 12)
    latest = GBC::CheckedRun::CLIP_ROUTINE_MACHINE_CYCLES * GBC::CheckedRun::DOTS_PER_MACHINE_CYCLE
    started = interpreted.timed_audio.select { |t| t.wake && t.entry == [:sample, :loop] }.first(1)
    made = ->(after) { started.map { |t| MadeEntry.new(entry: t.entry, moment: t.moment + after) } }
    check = ->(after) { GBC::CheckedRun.wake_moments_difference(started, made.(after), latest: latest, ran_to: 12 * FRAME) }

    refute_empty started
    assert_nil check.(latest)
    assert_match(/first entry/, check.(latest + (5 * 456)))
    assert_match(/before it/, check.(-FRAME))
  end

  # The same with no song, so the game has no sound driver of its own to hear the blank with: a
  # recording's laps are still counted at their blanks, not all at the pass's wait.
  def test_a_game_with_a_recording_and_no_song_brings_it_round_at_its_blank
    run = GBC::CheckedRun.new.run(two_frame_pass_recording_program(with_song: false), frames: 60)

    assert_operator run.sound_entries_made.count { |entry, _| entry == [:sample, :loop] }, :>, 2
  end

  # ...and a recording played after the work of a two-frame pass, past the blank in its middle.
  def test_a_recording_played_late_in_a_two_frame_pass_is_brought_round_at_its_blank
    run = GBC::CheckedRun.new.run(two_frame_pass_recording_program(with_song: false, play_after_work: true), frames: 60)

    assert_operator run.sound_entries_made.count { |entry, _| entry == [:sample, :loop] }, :>, 2
  end

  # A song named, then a recording played, in the same two-frame pass. The cartridge's
  # rt_clip_play touches only the recording; the song waits on the request list for the blank that
  # ends the pass. So the interpreter, told when the recording started, does not play the song
  # then: its notes come where they come with no moves at all.
  def test_a_recording_played_in_a_pass_does_not_pull_the_passs_song_forward
    program = two_frame_pass_recording_program(play_after_work: false, song_with_recording: true)
    plain = VBlank::IR::Backends::Reference.new.frames_each_pass { 2 }.run(program, frames: 12)
    moved = VBlank::IR::Backends::Reference.new.frames_each_pass { 2 }.move_recording_calls([Rational(5, 2)]).run(program, frames: 12)
    notes = ->(run) { run.timed_audio.select { |t| t.entry[0] == :note }.map(&:moment) }

    refute_empty notes.(plain)
    assert_equal notes.(plain), notes.(moved)
  end

  private def two_frame_pass_recording_program(with_song: true, play_after_work: false, song_with_recording: false)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      enable_sound
      if with_song
        song(:tune) do
          tempo 600
          8.times { note :C4, :eighth }
        end
      end
      looping = sample :loop, pcm: (0...600).map { |i| (Math.sin(i * i / 9000.0) * 100).round }, rate: 8000
      x = 1
      passes = 0
      game_loop do
        play_song :tune if with_song && passes == 1
        looping.play(loop: true) if song_with_recording && passes == 1
        looping.play(loop: true) if !song_with_recording && !play_after_work && passes == 2
        repeat(60) { x = (x * 1103) + 12_345 }
        looping.play(loop: true) if play_after_work && passes == 2
        looping.stop if passes == 20
        passes += 1
      end
    end
    builder.finalize_program
    builder.program
  end

  private def two_frame_pass_effect_program(extra_effects: 0)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      enable_sound
      chime = VBlank::Audio::Score.new(tempo: 600, ticks_per_beat: 24, length: 24, plays_once: true,
                                       parts: [VBlank::Audio::Score::Part.new(notes: (0...4).map do |k|
                                         VBlank::Audio::Score::Note.new(at: k * 6, key: :A5, length: 3)
                                       end)])
      scores = { chime: chime }
      extra_effects.times { |n| scores[:"extra#{n}"] = chime }
      effects = sound_effects :sfx, scores
      x = 1
      passes = 0
      game_loop do
        effects.play :chime if passes == 1 || passes == 5
        passes += 1
        repeat(60) { x = (x * 1103) + 12_345 }
      end
    end
    builder.finalize_program
    builder.program
  end

  # The moments of the song's first note, from the interpreter played with passes of two frames.
  private def notes_by_moment(program, moves)
    player = VBlank::IR::Backends::Reference.new.frames_each_pass { 2 }
    player.move_sound_calls(moves) if moves
    player.run(program, frames: 12).timed_audio.select { |t| t.entry[0] == :note }.map(&:moment)
  end

  private def late_call_song_program
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      enable_sound
      song(:tune) do
        tempo 600
        8.times { note :C4, :eighth }
      end
      x = 1
      passes = 0
      game_loop do
        repeat(60) { x = (x * 1103) + 12_345 }
        play_song :tune, this_frame: true if passes == 1
        passes += 1
      end
    end
    builder.finalize_program
    builder.program
  end

  private def two_frame_pass_song_program
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      enable_sound
      song(:tune) do
        tempo 600
        8.times { note :C4, :eighth }
      end
      x = 1
      passes = 0
      game_loop do
        play_song :tune if passes == 1
        music_volume 8 if passes == 4
        stop_music if passes == 7
        passes += 1
        repeat(60) { x = (x * 1103) + 12_345 }
      end
    end
    builder.finalize_program
    builder.program
  end
end
