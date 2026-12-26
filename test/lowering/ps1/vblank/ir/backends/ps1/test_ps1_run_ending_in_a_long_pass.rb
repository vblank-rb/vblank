# frozen_string_literal: true

require "delegate"
require "test_helper"
require "ractor_workers"

# A checked run that stops, or halts, in a pass longer than a frame, where the program's sound has
# moved on through that pass and the interpreter's has not: with `legacy_sound` at each blank of
# it, and in a game that halts, on the sound driver's timer too. The interpreter plays no blank or
# wake of the pass a run halts in, nor, with no timer, of the one it stops in
# (Reference::SoundProgram#finish_run). Those entries are left out of the end of the run and
# nothing else is, so a program whose sound is wrong near the end still fails.
class TestPS1RunEndingInALongPass < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1
  Score = VBlank::Audio::Score
  Disagreement = PS1::CheckedRun::Disagreement

  include RactorWorkers

  runs_on_the_main_ractor! # the faults are put into the runtime's emitter

  # Turns of the busy loop that make a pass take three frames or four.
  LONG = 120_000

  # The passes compared, where one length is enough.
  PASSES = 12
  # A note of the tune is four frames long, so four run lengths in a row end at each frame of a
  # note, and twelve at each three times over.
  NOTE_PHASES = (PASSES...(PASSES + 4))
  EVERY_LENGTH = (6...18)

  NOTES = (0...4).map { |at| Score::Note.new(at: at, key: at.even? ? :C4 : :E4, length: 1) }
  LOOPING = Score.new(tempo: 15 * 60 / 24, ticks_per_beat: 24, length: 4, parts: [Score::Part.new(notes: NOTES)])
  PLAYED_ONCE = Score.new(tempo: 15 * 60 / 24, ticks_per_beat: 24, length: 4, plays_once: true, parts: [Score::Part.new(notes: NOTES)])

  # The tune with its last note wrong, and with no last note: that note first sounds in the pass the
  # run stops in.
  WRONG_PITCH = Score.new(tempo: 15 * 60 / 24, ticks_per_beat: 24, length: 4,
                          parts: [Score::Part.new(notes: NOTES.take(3) + [Score::Note.new(at: 3, key: :G4, length: 1)])])
  NOTE_MISSING = Score.new(tempo: 15 * 60 / 24, ticks_per_beat: 24, length: 4, parts: [Score::Part.new(notes: NOTES.take(3))])
  # A second song, whose first note is like none of the tune's.
  OTHER = Score.new(tempo: 15 * 60 / 24, ticks_per_beat: 24, length: 1,
                    parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :A4, length: 1)])])

  # An effect of one short note.
  CHIME = Score.new(tempo: 15 * 60 / 24, ticks_per_beat: 24, length: 1, plays_once: true,
                    parts: [Score::Part.new(plays: :noise, notes: [Score::Note.new(at: 0, key: :A5, length: 1)])])

  # A tune that starts a note on every frame, so each frame of the sound says what volume it
  # played at.
  QUICK = Score.new(tempo: 15 * 60 / 6, ticks_per_beat: 24, length: 4, parts: [Score::Part.new(notes: NOTES)])

  # What a game asks of its sound, each at a pass's number (nought for never), and which of its
  # passes are long.
  Asks = Data.define(:tune, :play_at, :again_at, :other_at, :stop_at, :beep_at, :fade_at, :halt_at, :long_at, :long_also_at,
                     :legacy,
                     # A number for the volume, set before the long part of a pass, between its
                     # two long parts (the second asked for by +twice_long_at+) or after them:
                     # +level+ the first two, +final_level+ the last. The same places for a fade.
                     :volume_before_at, :volume_between_at, :volume_after_at, :level, :final_level,
                     :fade_before_at, :fade_between_at, :fade_after_at, :twice_long_at,
                     # Another song asked for `now: true`, before the long part or after it, and
                     # an effect number naming no effect asked for so, which logs nothing.
                     :now_at, :late_now_at, :nothing_now_at,
                     # A stop asked after those calls and before the long part.
                     :stop_after_at,
                     # The first song asked for after those calls and before the long part, another
                     # song asked for `now: true` between the two long parts, and the call that
                     # logs nothing after them.
                     :play_after_call_at, :between_now_at, :late_nothing_now_at) do
    def initialize(tune: LOOPING, play_at: 1, again_at: 0, other_at: 0, stop_at: 0, beep_at: 0, fade_at: 0, halt_at: 0,
                   long_at: 0, long_also_at: 0, legacy: true,
                   volume_before_at: 0, volume_between_at: 0, volume_after_at: 0, level: 25, final_level: 25,
                   fade_before_at: 0, fade_between_at: 0, fade_after_at: 0, twice_long_at: 0,
                   now_at: 0, late_now_at: 0, nothing_now_at: 0, stop_after_at: 0,
                   play_after_call_at: 0, between_now_at: 0, late_nothing_now_at: 0)
      super
    end
  end

  # A program built from another game than the one the interpreter plays: its sound wrong in one
  # way, its variables the same.
  class OtherProgram < PS1::CheckedRun
    def initialize(built_program, fault: nil)
      super()
      @built_program = built_program
      @fault = fault
    end

    def build(program)
      Thread.current[:blank_wake_fault] = @fault
      super(@built_program)
      @built_for = program
      @rom
    ensure
      Thread.current[:blank_wake_fault] = nil
    end
  end

  # The blank interrupt's wake written wrong, in a build that asks for it: :takes_up_requests
  # applies what the pass has asked so far, which only its end does, and :moves_twice wakes the
  # sound twice.
  class FaultyWake < SimpleDelegator
    def initialize(asm, fault)
      super(asm)
      @fault = fault
    end

    def jal(target, &slot)
      __getobj__.jal("rt_sound_apply") if @fault == :takes_up_requests && target == "rt_sound_wake"
      __getobj__.jal(target, &slot)
      __getobj__.jal(target) if @fault == :moves_twice && target == "rt_sound_wake"
    end
  end

  module PlantedWakeFaults
    def emit_blank(asm, at)
      fault = Thread.current[:blank_wake_fault]
      super(fault ? FaultyWake.new(asm, fault) : asm, at)
    end
  end
  PS1::Runtime::SoundClock.singleton_class.prepend(PlantedWakeFaults)

  # ...and the timer's wake, for a game on a driver's timer: :takes_up_requests applies every
  # request waiting before the wake picks up those that are due.
  class FaultyTimerWake < SimpleDelegator
    def jal(target, &slot)
      __getobj__.jal("rt_sound_apply") if target == "rt_timer_pick_up"
      __getobj__.jal(target, &slot)
    end
  end

  # Runs the block with that wake in place of the timer's, for a build of this thread that asks
  # for the fault. Swapped in only for the block, since another file's tests swap the same method.
  private def with_faulty_timer_wake(&)
    wake = lambda do |asm, *rest, **how|
      takes_up = Thread.current[:blank_wake_fault] == :takes_up_requests
      __real_emit_wake(takes_up ? FaultyTimerWake.new(asm) : asm, *rest, **how)
    end
    while_swapped(PS1::Runtime::DriverTimer, :emit_wake, wake, &)
  end

  private def program(asks)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    builder.instance_eval(&game(asks))
    builder.finalize_program
    builder.program
  end

  private def game(asks)
    tune = asks.tune
    play_at, stop_at, beep_at, fade_at, halt_at = asks.play_at, asks.stop_at, asks.beep_at, asks.fade_at, asks.halt_at
    long_at, long_also_at = asks.long_at, asks.long_also_at
    again_at, other_at = asks.again_at, asks.other_at
    other = OTHER
    chime = CHIME
    now_at, nothing_now_at, volume_before_at = asks.now_at, asks.nothing_now_at, asks.volume_before_at
    volume_between_at, volume_after_at, level = asks.volume_between_at, asks.volume_after_at, asks.level
    final_level, fade_before_at, fade_between_at = asks.final_level, asks.fade_before_at, asks.fade_between_at
    fade_after_at, twice_long_at, late_now_at = asks.fade_after_at, asks.twice_long_at, asks.late_now_at
    stop_after_at, play_after_call_at = asks.stop_after_at, asks.play_after_call_at
    between_now_at, late_nothing_now_at = asks.between_now_at, asks.late_nothing_now_at
    legacy = asks.legacy
    turns = LONG
    proc do
      legacy_sound if legacy
      music = songs :music, [tune, other]
      sfx = sound_effects :sfx, { chime: chime } if nothing_now_at.positive? || late_nothing_now_at.positive?
      passes = 0
      work = 0
      game_loop do
        passes += 1
        music.play 0 if passes == play_at
        music.play 0 if passes == again_at
        music.play 1 if passes == other_at
        music.stop if passes == stop_at
        music.play 1, now: true if passes == now_at
        sfx.play passes, now: true if passes == nothing_now_at
        music.play 0 if passes == play_after_call_at
        music.stop if passes == stop_after_at
        music_volume level if passes == volume_before_at
        fade_music_out(duration: 0.1) if passes == fade_before_at
        beep(:high) if passes == beep_at
        fade_music_out(duration: 0.1) if passes == fade_at
        repeat(turns) { work += 3 } if passes == long_at || passes == long_also_at
        music.play 1, now: true if passes == between_now_at
        music_volume level if passes == volume_between_at
        fade_music_out(duration: 0.1) if passes == fade_between_at
        repeat(turns) { work += 3 } if passes == twice_long_at
        music_volume final_level if passes == volume_after_at
        fade_music_out(duration: 0.1) if passes == fade_after_at
        music.play 1, now: true if passes == late_now_at
        sfx.play passes, now: true if passes == late_nothing_now_at
        halt if passes == halt_at
      end
    end
  end

  # A run of +frames+ passes agrees, stopping in a long pass: the one in which the game counts its
  # +frames+th, which the run plays no blank of.
  private def agrees(frames, **asks)
    run = PS1::CheckedRun.new.run(program(Asks.new(long_at: frames, **asks)), frames: frames)

    assert_equal frames, run[:passes], "the run stops in the long pass"
  end

  private def halting_agrees(halt_at, **asks)
    run = PS1::CheckedRun.new.run(program(Asks.new(long_at: halt_at, halt_at: halt_at, **asks)), frames: halt_at + 5)

    assert_equal halt_at, run[:passes]
  end

  # A program asked for +built+ where the interpreter's game asks for +interpreter+ fails.
  private def disagrees(interpreter:, built:, frames: PASSES)
    run = OtherProgram.new(program(Asks.new(**built)))

    error = assert_raises(PS1::CheckedRun::Disagreement, "asked #{built} of the program, #{interpreter} of the interpreter") do
      run.run(program(Asks.new(**interpreter)), frames: frames)
    end
    assert_match(/sound log/, error.message)
  end

  def test_a_run_ending_in_a_long_pass_agrees_at_every_length
    EVERY_LENGTH.each { |frames| agrees(frames) }
  end

  def test_one_with_a_long_pass_before_the_end_agrees
    NOTE_PHASES.each { |frames| agrees(frames, long_also_at: frames - 3) }
  end

  def test_one_whose_last_pass_beeps_agrees
    NOTE_PHASES.each { |frames| agrees(frames, beep_at: frames) }
  end

  def test_one_whose_last_pass_stops_the_song_agrees
    NOTE_PHASES.each { |frames| agrees(frames, stop_at: frames) }
  end

  # The tune played once is sixteen frames long, so it ends in the long pass.
  def test_one_whose_song_played_once_ends_in_the_last_pass_agrees
    NOTE_PHASES.each { |frames| agrees(frames, tune: PLAYED_ONCE) }
  end

  def test_one_fading_its_song_agrees
    NOTE_PHASES.each { |frames| agrees(frames, fade_at: frames - 2) }
  end

  def test_one_fading_its_song_on_its_sound_drivers_timer_and_halting_agrees
    NOTE_PHASES.each { |frames| halting_agrees(frames, legacy: false, fade_at: frames - 2) }
  end

  def test_a_game_halting_after_a_long_pass_agrees_at_every_note_of_it
    NOTE_PHASES.each { |halt_at| halting_agrees(halt_at) }
  end

  def test_so_does_one_on_its_sound_drivers_timer
    EVERY_LENGTH.each { |halt_at| halting_agrees(halt_at, legacy: false) }
  end

  def test_a_song_asked_for_a_pass_late_near_the_end_is_refused
    last = { long_at: PASSES }

    disagrees(interpreter: { play_at: PASSES - 2, **last }, built: { play_at: PASSES - 1, **last })
  end

  def test_a_song_asked_for_a_pass_early_near_the_end_is_refused
    last = { long_at: PASSES }

    disagrees(interpreter: { play_at: PASSES - 1, **last }, built: { play_at: PASSES - 2, **last })
  end

  def test_a_note_missing_in_the_last_compared_pass_is_refused
    last = { long_at: PASSES }

    disagrees(interpreter: { beep_at: PASSES - 1, **last }, built: last)
  end

  def test_a_note_too_many_in_the_last_compared_pass_is_refused
    last = { long_at: PASSES }

    disagrees(interpreter: last, built: { beep_at: PASSES - 1, **last })
  end

  # The game's own sounds of the pass the run stops in are the interpreter's too: the entries the
  # blanks made beside them are all that is left out.
  def test_a_note_missing_in_the_pass_the_run_stops_in_is_refused
    last = { long_at: PASSES }

    disagrees(interpreter: { beep_at: PASSES, **last }, built: last)
  end

  def test_a_note_too_many_in_the_pass_the_run_stops_in_is_refused
    last = { long_at: PASSES }

    disagrees(interpreter: last, built: { beep_at: PASSES, **last })
  end

  def test_a_note_too_many_in_the_pass_a_game_halts_in_is_refused
    [true, false].each do |legacy|
      halting = { long_at: PASSES, halt_at: PASSES, legacy: legacy }

      disagrees(interpreter: halting, built: { beep_at: PASSES, **halting }, frames: PASSES + 5)
    end
  end

  # ### What the program logs in the pass the run stops in
  #
  # Those entries are left out of the end of the run, and held to what the interpreter logs as it
  # is moved on as many times.

  # The program takes up what a pass asks before the pass has ended, so a song starts, or stops, a
  # pass early.
  def test_a_first_song_started_a_pass_early_is_refused
    refuses_fault(:takes_up_requests, play_at: PASSES, long_at: PASSES)
  end

  def test_so_is_one_in_a_game_that_halts
    refuses_fault(:takes_up_requests, frames: PASSES + 5, play_at: PASSES, long_at: PASSES, halt_at: PASSES)
  end

  def test_a_stopped_song_asked_for_again_and_started_a_pass_early_is_refused
    refuses_fault(:takes_up_requests, stop_at: PASSES - 4, again_at: PASSES, long_at: PASSES)
  end

  def test_another_song_started_a_pass_early_is_refused
    refuses_fault(:takes_up_requests, other_at: PASSES, long_at: PASSES)
  end

  def test_a_song_stopped_a_pass_early_is_refused
    NOTE_PHASES.each { |frames| refuses_fault(:takes_up_requests, frames: frames, stop_at: frames, long_at: frames) }
  end

  def test_a_sound_moved_on_twice_in_a_blank_is_refused
    NOTE_PHASES.each { |frames| refuses_fault(:moves_twice, frames: frames, long_at: frames) }
  end

  def test_a_wrong_pitch_in_the_pass_the_run_stops_in_is_refused
    refuses_unended(interpreter: { long_at: PASSES }, built: { tune: WRONG_PITCH, long_at: PASSES })
  end

  def test_a_note_missing_from_the_pass_the_run_stops_in_is_refused
    refuses_unended(interpreter: { long_at: PASSES }, built: { tune: NOTE_MISSING, long_at: PASSES })
  end

  def test_so_are_both_in_a_game_that_halts
    [WRONG_PITCH, NOTE_MISSING].each do |tune|
      halting = { long_at: PASSES, halt_at: PASSES }
      refuses_unended(interpreter: halting, built: { tune: tune, **halting }, frames: PASSES + 5)
    end
  end

  # The timer's wakes fall elsewhere among the passes than the blanks do: here the tune's last
  # note first sounds in the pass a game halts in four passes later.
  def test_and_on_its_sound_drivers_timer
    halt_at = PASSES + 4
    [WRONG_PITCH, NOTE_MISSING].each do |tune|
      halting = { long_at: halt_at, halt_at: halt_at, legacy: false }
      refuses_unended(interpreter: halting, built: { tune: tune, **halting }, frames: halt_at + 5)
    end
  end

  # ### The volume, set in the pass the run stops in
  #
  # The blank's wake plays the music at the volume the last pass to end left, so a volume set in
  # the pass the run stops in is not heard in it.

  # Where in the pass a volume is set, or a fade asked for.
  PLACES = %i[before between after].freeze

  private def asked_at(what, place, pass)
    asks = { tune: QUICK, "#{what}_#{place}_at": pass }
    asks[:twice_long_at] = pass if place == :between
    asks
  end

  def test_one_whose_last_pass_sets_the_volume_agrees
    PLACES.each do |place|
      NOTE_PHASES.each { |frames| agrees(frames, **asked_at(:volume, place, frames)) }
    end
  end

  def test_so_does_one_that_halts_there
    PLACES.each do |place|
      NOTE_PHASES.each { |halt_at| halting_agrees(halt_at, **asked_at(:volume, place, halt_at)) }
    end
  end

  def test_one_whose_last_pass_asks_for_a_fade_agrees
    PLACES.each do |place|
      NOTE_PHASES.each do |frames|
        agrees(frames, **asked_at(:fade, place, frames))
        halting_agrees(frames, **asked_at(:fade, place, frames))
      end
    end
  end

  # ### A sound asked for `now: true` in the pass the run stops in

  def test_one_whose_last_pass_calls_early_or_late_agrees
    NOTE_PHASES.each do |frames|
      agrees(frames, now_at: frames)
      agrees(frames, late_now_at: frames)
      agrees(frames, nothing_now_at: frames)
    end
  end

  def test_so_does_one_that_runs_a_pass_past_its_call
    [PASSES, PASSES + 1].each do |frames|
      run = PS1::CheckedRun.new.run(program(Asks.new(long_at: PASSES, now_at: PASSES)), frames: frames)

      assert_equal frames, run[:passes]
    end
  end

  def test_a_sound_moved_on_twice_in_a_blank_around_a_call_is_refused
    refuses_fault(:moves_twice, long_at: PASSES, now_at: PASSES)
    refuses_fault(:moves_twice, long_at: PASSES, nothing_now_at: PASSES)
  end

  # The long pass is one of those compared, and every entry of it is held.
  def test_so_it_is_where_the_run_goes_on_past_the_long_pass
    refuses_fault(:moves_twice, frames: PASSES + 4, where: /disagree/, long_at: PASSES, now_at: PASSES)
  end

  def test_so_is_one_moved_on_twice_after_a_late_call
    refuses_fault(:moves_twice, long_at: PASSES, late_now_at: PASSES)
  end

  def test_so_does_one_that_stops_its_song_before_a_call
    NOTE_PHASES.each do |frames|
      agrees(frames, stop_at: frames, now_at: frames)
      agrees(frames, stop_at: frames, nothing_now_at: frames)
    end
  end

  # A call that comes first in its pass leaves the pass held, whether or not it logs anything.
  def test_a_song_stopped_after_a_call_and_taken_up_early_is_refused
    refuses_fault(:takes_up_requests, long_at: PASSES, now_at: PASSES, stop_after_at: PASSES)
  end

  def test_so_is_one_stopped_after_a_call_that_logs_nothing
    refuses_fault(:takes_up_requests, long_at: PASSES, nothing_now_at: PASSES, stop_after_at: PASSES)
  end

  # ### A sound driver's timer, and a game that halts in a pass with a call
  #
  # A call there carries its own moment, so the interpreter plays it at that moment and drops only
  # what the pass asked without one: the pass is held, call or none. The last pass has two long
  # parts, so enough wakes fall in it for a song to log its notes.

  TIMER_HALT = { legacy: false, long_at: PASSES, twice_long_at: PASSES, halt_at: PASSES }.freeze

  def test_a_game_on_a_timer_halting_in_a_pass_with_calls_agrees
    NOTE_PHASES.each do |halt_at|
      asks = { legacy: false, twice_long_at: halt_at }
      halting_agrees(halt_at, **asks, now_at: halt_at)
      halting_agrees(halt_at, **asks, late_now_at: halt_at)
      halting_agrees(halt_at, **asks, between_now_at: halt_at)
      halting_agrees(halt_at, **asks, nothing_now_at: halt_at, play_after_call_at: halt_at)
      halting_agrees(halt_at, **asks, late_nothing_now_at: halt_at)
      halting_agrees(halt_at, **asks, now_at: halt_at, stop_after_at: halt_at)
    end
  end

  # The program's wake takes up what the pass has asked, so the song starts a pass early: with the
  # call that logs nothing before the request, or after the long parts.
  def test_a_song_started_a_pass_early_after_a_call_on_a_timer_is_refused
    refuses_fault(:takes_up_requests, frames: PASSES + 5, play_at: 0, nothing_now_at: PASSES,
                                      play_after_call_at: PASSES, **TIMER_HALT)
  end

  def test_so_is_one_with_the_call_after_the_long_parts
    refuses_fault(:takes_up_requests, frames: PASSES + 5, play_at: PASSES, late_nothing_now_at: PASSES, **TIMER_HALT)
  end

  def test_a_song_stopped_a_pass_early_after_a_call_on_a_timer_is_refused
    refuses_fault(:takes_up_requests, frames: PASSES + 5, now_at: PASSES, stop_after_at: PASSES, **TIMER_HALT)
  end

  def test_a_wrong_pitch_beside_a_call_on_a_timer_is_refused
    halt_at = PASSES + 4
    [:now_at, :late_now_at].each do |call|
      halting = { legacy: false, long_at: halt_at, halt_at: halt_at, nothing_now_at: 0, call => 0 }
      halting[call == :now_at ? :nothing_now_at : :late_nothing_now_at] = halt_at
      refuses_unended(interpreter: halting, built: { tune: WRONG_PITCH, **halting }, frames: halt_at + 5)
    end
  end

  private def refuses_fault(fault, frames: PASSES, where: /in the pass the run stopped in/, **asks)
    run = OtherProgram.new(program(Asks.new(**asks)), fault: fault)

    error = assert_raises(Disagreement, "with #{fault} in the build of #{asks}") do
      with_faulty_timer_wake { run.run(program(Asks.new(**asks)), frames: frames) }
    end
    assert_match(where, error.message)
  end

  private def refuses_unended(interpreter:, built:, frames: PASSES)
    run = OtherProgram.new(program(Asks.new(**built)))

    error = assert_raises(Disagreement, "asked #{built} of the built, #{interpreter} of the interpreter") do
      run.run(program(Asks.new(**interpreter)), frames: frames)
    end
    assert_match(/in the pass the run stopped in/, error.message)
  end
end
