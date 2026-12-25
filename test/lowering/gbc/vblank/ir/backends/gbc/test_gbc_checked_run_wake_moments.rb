# frozen_string_literal: true

require "test_helper"
require "ractor_workers"
require "sound_moments_game"
require "many_tiles"

# The Color's checked run holds each entry a sound wake made to that wake's moment, not only the
# count of entries at the end of a pass (RunComparison#wake_moments_difference). The cartridge's
# moments are real (its entries are stamped with the processor's clock as the routine that makes
# them is reached); the nearest-wrong cartridges are the same entries moved the way a lowering
# that played its wakes wrongly would move them.
class TestGBCCheckedRunWakeMoments < Minitest::Test
  include RactorWorkers
  runs_on_the_main_ractor! # a nearest-wrong cartridge is built with the blank's interrupt made to lose one

  GBC = VBlank::IR::Backends::GBC
  MadeEntry = VBlank::IR::Backends::RunComparison::MadeEntry
  Game = SoundMomentsGame

  FRAMES = 60
  FRAME = VBlank::Console::COLOR.cycles_a_frame
  # What the comparison is told it may allow after a wake: each check that calls it says its own,
  # and the Color's timer wakes allow none (TimerWakeOrder holds them to the timer's raises).
  # Here it is only a number for the comparison's own cases to be late or early beside.
  LATEST = 12_768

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
    kinds = run.sound_arrivals.map(&:kind)

    assert_operator run.sound_entries_made.size, :>, 8
    assert_includes kinds, :wake, "the order the wakes are held to is read from real arrivals"
    assert_includes kinds, :copies_done
    assert_includes kinds, :interrupt_done
  end

  Arrival = GBC::SoundLog::Arrival
  BlankWakeOrder = GBC::BlankWakeOrder

  # Arrivals of the kinds given, a hundred cycles apart: the order the cartridge's routines were
  # reached in, which is what a blank clock's wakes are held to.
  private def order_of(*kinds) = BlankWakeOrder.new(kinds.each_with_index.map { |kind, at| Arrival.new(kind, 1_000 + (at * 100)) })

  # A wake the interrupt plays comes before any code of the game's pass has run since its blank;
  # interrupt routines nested inside it (a recording's tick, a bent row's interrupt) may come first.
  def test_a_wake_entered_from_the_interrupt_after_only_interrupt_routines_is_in_order
    assert_nil order_of(:blank, :interrupt, :other, :wake, :made, :interrupt_done).wake_order_difference
  end

  def test_a_wake_entered_from_the_interrupt_after_the_games_own_code_is_out_of_order
    %i[wait_over call_now clip_call words_written wait_begins].each do |kind|
      assert_match(/game's own code \(#{kind}\)/, order_of(:blank, kind, :wake, :made, :interrupt_done).wake_order_difference)
    end
  end

  # A blank whose interrupt skipped the music is not played by the next blank's interrupt: a
  # mid-pass blank plays its own wake, and a blank the wait owes is played before another comes.
  def test_a_wake_batched_into_the_next_blanks_interrupt_is_out_of_order
    batched = order_of(:blank, :blank, :wake, :made, :wake, :made, :interrupt_done)

    assert_match(/wake of blank 1/, batched.wake_order_difference)
  end

  # The wait plays a wake after the blank's copies; a wake played before them, or a frame on once
  # the game's next pass has begun, is out of order. The first blank's wake follows no copies: the
  # screen is off then and everything is uploaded at once.
  def test_a_wake_the_wait_plays_after_the_copies_is_in_order
    assert_nil order_of(:blank, :interrupt_done, :copies_done, :owed_next, :wake, :made, :owed_next).wake_order_difference
  end

  def test_a_wake_the_wait_plays_before_the_copies_is_out_of_order_after_the_first_blank
    first = %i[blank wake made interrupt_done]
    early = order_of(*first, :blank, :interrupt_done, :owed_next, :wake, :made, :owed_next)

    assert_match(/before the wait made the blank's copies/, early.wake_order_difference)
    assert_nil order_of(:blank, :interrupt_done, :owed_next, :wake, :made, :owed_next).wake_order_difference
  end

  # A blank that comes after the wait's copies, before its last look at what is owed, is played
  # from there: the copies of that wait are made, though none follows the blank.
  def test_a_blank_after_the_copies_played_by_the_waits_last_look_is_in_order
    settled = order_of(:blank, :wake, :made, :interrupt_done, :wait_begins, :blank, :interrupt_done, :copies_done,
                       :owed_next, :wake, :made, :owed_next, :blank, :interrupt_done, :owed_next, :wake, :made,
                       :owed_next, :wait_over)

    assert_nil settled.wake_order_difference
  end

  # ...but not where the wait began after its blank and made no copies.
  def test_a_waited_wake_of_a_wait_that_made_no_copies_is_out_of_order
    none = order_of(:blank, :wake, :made, :interrupt_done, :wait_begins, :blank, :interrupt_done, :owed_next, :wake,
                    :made, :owed_next, :wait_over)

    assert_match(/before the wait made the blank's copies/, none.wake_order_difference)
  end

  def test_a_wake_the_wait_plays_a_pass_late_is_out_of_order
    late = order_of(:blank, :interrupt_done, :copies_done, :wait_over, :wait_begins, :owed_next, :wake, :made, :owed_next)

    assert_match(/game's own code \(wait_over\)/, late.wake_order_difference)
  end

  # Two blanks owed at one wait are both played after its copies, the second from where the first
  # one's code returned.
  def test_a_second_wake_owed_at_one_wait_is_in_order_and_a_pass_late_is_not
    two = %i[blank interrupt_done blank interrupt_done copies_done owed_next wake made owed_next wake made owed_next]
    late = %i[blank interrupt_done blank interrupt_done copies_done owed_next wake made owed_next wait_over wake made owed_next]

    assert_nil order_of(*two).wake_order_difference
    assert_match(/wake of blank 2/, order_of(*late).wake_order_difference)
  end

  # A wake's entries come inside it: after its arrival, before the code after its return.
  def test_an_entry_made_after_its_wake_returned_is_outside_every_wake
    assert_nil order_of(:blank, :wake, :made, :interrupt_done).entries_outside_wakes_difference
    assert_match(/outside every wake/, order_of(:blank, :wake, :made, :interrupt_done, :made).entries_outside_wakes_difference)
    assert_match(/outside every wake/, order_of(:blank, :made, :wake, :interrupt_done).entries_outside_wakes_difference)
  end

  # A run that stops inside a wake has no return to hold the wake's entries to: they come before
  # the run's last arrival, and that is where the wake ends.
  def test_a_wake_the_run_stopped_inside_ends_where_the_run_does
    order = order_of(:blank, :wake, :made, :made)
    wake = order.wakes.first

    assert_nil wake.ended
    assert_equal 1_300, order.wake_end_cycle(wake)
    assert_nil order.entries_outside_wakes_difference
    returned = order_of(:blank, :wake, :made, :interrupt_done, :made)

    assert_equal 1_300, returned.wake_end_cycle(returned.wakes.first)
  end

  # What the cartridge's wakes are held to, with the interpreter's own: the first entry of a wake
  # may not come after the code that follows the wake's return, which a few lines on, or a frame
  # on as a build batching them at the pass's end would make it, is. Each wake's arrivals are put
  # where the interpreter's wake is.
  def test_entries_made_after_the_wake_returned_are_late
    interpreted = VBlank::IR::Backends::Reference.new.run(two_frame_pass_song_program, frames: 30)
    entries = interpreted.timed_audio.select(&:wake)
    arrivals = entries.map(&:moment).uniq.flat_map do |moment|
      [Arrival.new(:blank, moment), Arrival.new(:wake, moment + 500), Arrival.new(:made, moment + 1_000), Arrival.new(:interrupt_done, moment + 3_000)]
    end
    order = BlankWakeOrder.new(arrivals.sort_by(&:cycle))
    latest = ->(moment) { order.wake_end_cycle(order.wakes.compact.find { |wake| order.blank_cycle(wake.blank) == moment }) - moment }
    made = ->(after) { entries.map { |t| MadeEntry.new(entry: t.entry, moment: t.moment + after) } }
    check = ->(after) { GBC::CheckedRun.wake_moments_difference(interpreted.timed_audio, made.(after), latest: latest, ran_to: 30 * FRAME) }

    assert_nil check.(3_000)
    assert_match(/first entry/, check.(3_000 + (5 * 456)))
    assert_match(/first entry/, check.(FRAME))
  end

  # A `now: true` song plays its first frame inside its routine, before the next code of
  # the pass or the next blank. Played at the pass's wait in the same frame, or a blank on, it is
  # past that limit.
  def test_a_song_asked_now_is_held_to_before_the_code_after_its_routine
    played_inside = BlankWakeOrder.new([Arrival.new(:call_now, 100), Arrival.new(:made, 150), Arrival.new(:wait_begins, 900)])
    batched = BlankWakeOrder.new([Arrival.new(:call_now, 100), Arrival.new(:wait_begins, 900), Arrival.new(:wake, 950), Arrival.new(:made, 1_000)])
    next_blank = BlankWakeOrder.new([Arrival.new(:call_now, 100), Arrival.new(:blank, 800), Arrival.new(:wake, 850), Arrival.new(:made, 900), Arrival.new(:wait_begins, 2_000)])

    assert_equal [[100, 900]], played_inside.call_limits
    assert_equal [[100, 900]], batched.call_limits
    assert_equal [[100, 800]], next_blank.call_limits
    assert_operator 150, :<=, played_inside.call_limits.first.last
    assert_operator 1_000, :>, batched.call_limits.first.last
    assert_operator 900, :>, next_blank.call_limits.first.last
  end

  # A recording's play starts its clip before the code that follows its routine, whose first
  # arrival is the entry the game logs for it. A blank after the routine's EI plays its wake
  # meanwhile, which is no later; a clip started after other code of the pass ran is.
  def test_a_recording_started_after_its_play_routine_returned_is_late
    in_time = BlankWakeOrder.new([Arrival.new(:clip_call, 100), Arrival.new(:blank, 120), Arrival.new(:wake, 130), Arrival.new(:made, 140), Arrival.new(:interrupt_done, 150), Arrival.new(:words_written, 160)])
    late = BlankWakeOrder.new([Arrival.new(:clip_call, 100), Arrival.new(:wait_begins, 500), Arrival.new(:words_written, 900)])

    assert_equal [[100, 160]], in_time.call_limits
    assert_equal [[100, 500]], late.call_limits
    assert_operator 900, :>, late.call_limits.first.last
  end

  # What the interpreter's wakes of +frames+ frames say the cartridge's arrivals would be if each of
  # its blanks played its wake at once and returned: a blank every frame, its wake making the
  # entries the interpreter's wake did, and each call at +calls+ (the moments of the
  # interpreter's entries between two blanks), with the routine making its entries at once.
  private def arrivals_like(interpreted, frames, calls = [])
    timed = interpreted.timed_audio.select(&:wake)
    arrivals = (1..frames).flat_map do |frame|
      moment = frame * FRAME
      made = timed.select { |t| t.moment == moment }.map { Arrival.new(:made, moment + 1_000) }
      [Arrival.new(:blank, moment), Arrival.new(:wake, moment + 500), *made, Arrival.new(:interrupt_done, moment + 3_000)]
    end
    calls.each { |moment| arrivals.push(Arrival.new(:call_now, moment), Arrival.new(:made, moment + 100)) }
    BlankWakeOrder.new(arrivals.sort_by(&:cycle))
  end

  # The comparison with the interpreter's own timed entries, as the checked run makes it: each
  # wake's first entry may come until the code after its return, and a call's until the code
  # after its routine (or the next blank).
  private def compared(interpreted, order, frames, &after)
    limits = order.call_limits.to_h { |from, limit| [from, limit - from] }
    latest = lambda do |moment|
      limits.fetch(moment) do
        wake = order.wakes.compact.find { |w| order.blank_cycle(w.blank) == moment }
        order.wake_end_cycle(wake) - moment
      end
    end
    # The game's own entries (a wake of nil) are made where the game made them, and taken off first.
    made = interpreted.timed_audio.map { |t| MadeEntry.new(entry: t.entry, moment: t.moment + (t.wake ? after.call(t) : 0)) }
    GBC::CheckedRun.wake_moments_difference(interpreted.timed_audio, made, latest: latest, ran_to: frames * FRAME)
  end

  # A recording brought round a frame late, as a build that counted laps a blank behind would, in a
  # game with no song: the lap's entry comes after the code that follows its blank's wake.
  def test_a_recording_lap_a_frame_late_in_a_game_with_no_song_is_late
    interpreted = VBlank::IR::Backends::Reference.new.frames_each_pass { 2 }.run(two_frame_pass_recording_program(with_song: false), frames: 60)
    order = arrivals_like(interpreted, 120)

    assert_operator interpreted.timed_audio.count { |t| t.wake && t.entry == [:sample, :loop] }, :>, 2
    assert_nil compared(interpreted, order, 120) { 1_000 }
    assert_match(/first entry/, compared(interpreted, order, 120) { FRAME })
  end

  # A `now: true` song made a blank after its call, as one put on the request list for the
  # next wake would be: its first frame comes after the call's routine and the next blank.
  def test_a_song_asked_now_a_blank_late_is_late
    program = late_call_song_program
    call = notes_by_moment(program, nil).first
    called_at = ((call / FRAME) + Rational(7, 5)) * FRAME
    interpreted = VBlank::IR::Backends::Reference.new.frames_each_pass { 2 }.move_sound_calls([(call / FRAME) + Rational(7, 5)]).run(program, frames: 12)
    order = arrivals_like(interpreted, 24, [called_at])
    plays_at_call = ->(t) { t.moment == called_at }

    assert_nil compared(interpreted, order, 24) { |t| plays_at_call.(t) ? 50 : 1_000 }
    assert_match(/first entry/, compared(interpreted, order, 24) { |t| plays_at_call.(t) ? FRAME : 1_000 })
  end

  # A song named `now: true` at the end of a pass that takes two frames is called after the
  # blank in the middle of it, and the cartridge plays its first frame there. The interpreter is
  # told where the call was made (Reference#move_sound_calls), so the blank in the middle does not
  # hear it.
  def test_a_song_asked_now_called_late_in_a_two_frame_pass_plays_where_the_cartridge_called_it
    run = GBC::CheckedRun.new.run(late_call_song_program, frames: 40)

    assert_operator run.sound_entries_made.size, :>, 8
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

  # A change of scene that turns the display off puts the next blank late, and it is still the next
  # frame: a recording brought round after one is at the blank the interpreter brings it round at.
  def test_a_recording_is_brought_round_at_its_blank_across_changes_of_scene_that_turn_the_display_off
    run = GBC::CheckedRun.new.run(scene_swapping_program, frames: 120)
    gaps = run.blank_cycles.each_cons(2).map { |from, to| to - from }

    assert_operator gaps.max, :>, gaps.min + 10_000, "no change of scene turned the display off"
    assert_operator run.sound_entries_made.count { |entry, _| entry == [:sample, :hum] }, :>, 4
  end

  # A cartridge that loses a whole blank counts one frame too few, and its sound and its count of
  # blanks go one low with it, so only the display's own count shows it.
  def test_a_cartridge_that_loses_a_blank_with_the_display_on_is_refused
    error = losing_a_blank do
      assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
        GBC::CheckedRun.new.run(scene_swapping_program(swaps: false), frames: 60)
      end
    end

    assert_match(/the display asked for 2 blank interrupts/, error.message)
  end

  # ...and one in a game whose display goes off at changes of scene, where blanks are not evenly
  # apart.
  def test_a_cartridge_that_loses_a_blank_between_changes_of_scene_is_refused
    error = losing_a_blank do
      assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
        GBC::CheckedRun.new.run(scene_swapping_program, frames: 60)
      end
    end

    assert_match(/the display asked for 2 blank interrupts/, error.message)
  end

  # A blank taken twice counts one frame too many.
  def test_a_cartridge_that_takes_a_blank_twice_is_refused
    error = doubling_a_blank do
      assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
        GBC::CheckedRun.new.run(scene_swapping_program(swaps: false), frames: 60)
      end
    end

    assert_match(/took two blank interrupts for one/, error.message)
  end

  # The blanks are counted from a write that turned the display on, so a run with none cannot be
  # held to its count.
  def test_blanks_with_no_switch_on_before_them_are_not_passed
    assert_match(/no write turned the display on/, GBC::CheckedRun.blank_count_difference([140_000, 280_448], []))
  end

  # Switches of the display as a run records them, [clock, on], with 912 cycles a line: a switch
  # off at a line the screen draws, and a second one before the frame the first switch on began
  # has come to its blank.
  def test_a_display_switched_off_while_it_draws_is_refused
    assert_match(/on line 60 of the screen/, GBC::CheckedRun.display_off_difference([[1_000, true], [1_000 + (60 * 912), false]]))
  end

  def test_a_display_switched_off_twice_between_two_blanks_is_refused
    off = 1_000 + (146 * 912)
    switches = [[1_000, true], [off, false], [off + 500, true], [off + 500 + (40 * 912), false]]

    assert_match(/on line 40 of the screen/, GBC::CheckedRun.display_off_difference(switches))
  end

  def test_a_display_switched_off_in_the_blank_of_a_later_frame_is_in_order
    off = 1_000 + (2 * 154 * 912) + (153 * 912)

    assert_nil GBC::CheckedRun.display_off_difference([[1_000, true], [off, false], [off + 500, true]])
  end

  def test_a_cartridge_that_switches_the_display_off_while_it_draws_is_refused
    error = switching_off_on_line(60) do
      assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
        GBC::CheckedRun.new.run(scene_swapping_program, frames: 60)
      end
    end

    assert_match(/on line 60 of the screen/, error.message)
  end

  # Builds a cartridge whose screens bring their tiles in with the display switched off on +line+.
  private def switching_off_on_line(line, &block)
    hardware = VBlank::Console::GBCHardware
    while_swapped(GBC::Runtime::Picture, :emit_display_off_in_blank, lambda do |asm, _memory|
      asm.label("rt_test_off_line")
      asm.load_high(:a, hardware::LY)
      asm.cp_a(line)
      asm.jump_relative(:nz, "rt_test_off_line")
      asm.load_high(:a, hardware::LCDC)
      asm.res(7, :a)
      asm.load_high(hardware::LCDC, :a)
    end, &block)
  end

  # Builds a cartridge whose changes of tiles first wait for line 4, past the blank, so the display
  # waits for the next one to go off.
  private def waiting_a_blank_to_switch_off(&block)
    hardware = VBlank::Console::GBCHardware
    stall = lambda do |asm|
      asm.label("rt_test_stall")
      asm.load_high(:a, hardware::LY)
      asm.cp_a(4)
      asm.jump_relative(:nz, "rt_test_stall")
    end
    while_swapped(GBC::SM83, :new, lambda do |*arguments, **options|
      asm = __real_new(*arguments, **options)
      asm.define_singleton_method(:label) do |name|
        stall.call(self) if name == "rt_tiles_look"
        super(name)
      end
      asm
    end, &block)
  end

  # Builds a cartridge whose blank interrupt, at the blank counted +at+, waits past the next
  # frame's line 144 and then takes back the request the display made there.
  private def losing_a_blank(at: 30, &block)
    hardware = VBlank::Console::GBCHardware
    breaking_a_blank(at, lambda do |asm|
      asm.label("rt_test_blank_drawing") # first into the next frame's drawn lines
      asm.load_high(:a, hardware::LY)
      asm.cp_a(hardware::SCREEN_HEIGHT)
      asm.jump_relative(:nc, "rt_test_blank_drawing")
      asm.label("rt_test_blank_next")
      asm.load_high(:a, hardware::LY)
      asm.cp_a(hardware::SCREEN_HEIGHT + 1)
      asm.jump_relative(:nz, "rt_test_blank_next")
      asm.load_high(:a, hardware::IF)
      asm.and_a(0xFF ^ hardware::INT_VBLANK)
      asm.load_high(hardware::IF, :a)
    end, &block)
  end

  # ...and one whose blank interrupt asks for itself again, so it is taken a second time.
  private def doubling_a_blank(at: 30, &block)
    hardware = VBlank::Console::GBCHardware
    breaking_a_blank(at, lambda do |asm|
      asm.load_high(:a, hardware::IF)
      asm.or_a(hardware::INT_VBLANK)
      asm.load_high(hardware::IF, :a)
    end, &block)
  end

  private def breaking_a_blank(at, breaks)
    frame = GBC::Runtime::Frame
    while_swapped(frame, :emit, lambda do |asm, memory, **options|
      counted = memory[frame::FRAMES]
      asm.define_singleton_method(:label) do |name|
        super(name)
        next unless name == "rt_vblank_interrupt"

        push(:af)
        load(:a, [counted])
        cp_a(at)
        jump_relative(:nz, "rt_test_blank_kept")
        breaks.call(self)
        label("rt_test_blank_kept")
        pop(:af)
      end
      __real_emit(asm, memory, **options)
    end) { yield }
  end

  # Each blank is the next whole frame, however long after the one before it came, and a moment just
  # before a blank or just after it is on that side of it: a recording brought round a blank late is
  # a frame late, after a long gap as before one.
  def test_a_moment_is_on_its_own_side_of_each_blank_where_the_blanks_are_not_evenly_apart
    blanks = [1_000, 141_448, 301_448, 441_896, 582_344]
    blanks.each_with_index do |cycle, at|
      assert_equal at + 1, GBC::CheckedRun.frames_at(cycle, blanks)
      assert_operator GBC::CheckedRun.frames_at(cycle - 4, blanks), :<, at + 1
      assert_operator GBC::CheckedRun.frames_at(cycle + 4, blanks), :>, at + 1
    end
  end

  # A sound driver beside a recording takes its wakes from the screen's lines (Runtime::LineWakes),
  # which a change of scene stops and starts again. The wakes, the calls and the blanks are held
  # to the screen as the switches of the display put it.
  # The display waits a blank to go off where its tiles are asked for after the blank they were
  # named for. The wait then runs past that blank, the wakes waiting for the next pass are counted
  # with the held ones, and a wake that comes due meanwhile is held behind them.
  def test_a_driver_beside_a_recording_is_followed_where_the_display_waits_a_blank_to_go_off
    program = scene_swapping_program(driver: true, effects: true, rate: 115, every: 13)

    run = waiting_a_blank_to_switch_off { GBC::CheckedRun.new.run(program, frames: 60) }

    assert_operator run.display_switches.count { |_, on| !on }, :>, 3
  end

  def test_a_driver_beside_a_recording_is_followed_over_changes_of_scene
    run = GBC::CheckedRun.new.run(scene_swapping_program(driver: true), frames: 80)

    assert_operator run.display_switches.size, :>, 8, "no change of scene turned the display off"
    assert_operator run.sound_entries_made.count { |entry, _| entry.first == :note }, :>, 20
  end

  # With no recording the timer finds the wakes: the runtime sets it again as the display comes
  # back, so a wake keeps its place in the frame.
  def test_a_driver_on_the_sound_timer_keeps_its_place_over_changes_of_scene
    run = GBC::CheckedRun.new.run(scene_swapping_program(driver: true, recording: false), frames: 200)

    assert_operator run.display_switches.size, :>, 20
  end

  # Cycles to a count of the sound timer at double speed, and more than the little the runtime
  # and the interrupt take from the screen's place to the raise.
  TIMER_COUNT = 1024
  TIMER_LATENCY = 128

  # A wake that falls in the lines the restarted frame skips comes at once: this driver wakes
  # often enough for some to. The checked run lets a timer's wake be late by up to a wake, so
  # each raise is held to the place of its wake here, to a count of the timer.
  def test_a_quick_driver_keeps_its_place_to_a_count_over_changes_of_scene
    program = scene_swapping_program(driver: true, recording: false, rate: 240)
    run = GBC::CheckedRun.new.run(program, frames: 120)
    switched_on = run.display_switches.filter_map { |cycle, on| cycle if on }

    assert_operator switched_on.size, :>, 5
    late = raises_past_their_places(run, program, since: switched_on[2])
    assert_operator late.size, :>, 300
    assert_operator late.min, :>=, 0
    assert_operator late.max, :<=, TIMER_COUNT + TIMER_LATENCY
  end

  # A change of clock puts wakes on the blank itself, where the display is switched off before the
  # timer's count for one can be up.
  def test_a_driver_that_changes_its_clock_keeps_its_place_over_changes_of_scene
    program = scene_swapping_program(driver: true, recording: false, clock_changes: true)
    run = GBC::CheckedRun.new.run(program, frames: 120)

    assert_operator run.display_switches.size, :>, 10
  end

  # A view jumped about a map bigger than the console's grid is copied in whole, as a map put up
  # is, and the display goes off for it.
  def test_a_driver_on_the_sound_timer_keeps_its_place_over_jumps_of_a_big_maps_view
    [60, 90, 150].product([3, 5]).each do |rate, every|
      run = GBC::CheckedRun.new.run(jumping_view_program(rate: rate, every: every), frames: 120)

      assert_operator run.display_switches.size, :>, 20, "#{rate} wakes a second, a jump every #{every} passes"
    end
  end

  def test_a_cartridge_that_does_not_set_its_timer_again_at_a_change_of_scene_is_refused
    hardware = VBlank::Console::GBCHardware
    plain = {
      emit_screen_off: ->(asm, _memory, _label) { asm.load_high(hardware::LCDC, :a) },
      emit_screen_on: lambda do |asm, _memory|
        asm.load_high(:a, hardware::LCDC)
        asm.set(7, :a)
        asm.load_high(hardware::LCDC, :a)
      end
    }
    error = without_timer_correction(plain) do
      assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
        GBC::CheckedRun.new.run(scene_swapping_program(driver: true, recording: false), frames: 200)
      end
    end

    assert_match(/disagree/, error.message)
  end

  def test_a_driver_beside_a_recording_is_followed_over_the_load_of_its_one_scene
    run = GBC::CheckedRun.new.run(scene_swapping_program(driver: true, swaps: false), frames: 80)

    assert_operator run.sound_entries_made.count { |entry, _| entry.first == :note }, :>, 20
  end

  # A wake a frame late, before the first change of scene and after it.
  def test_a_cartridge_whose_wake_is_a_frame_late_before_a_change_of_scene_is_refused
    assert_refused_with_a_wake_moved(at: 8, by: :a_frame_later)
  end

  def test_a_cartridge_whose_wake_is_a_frame_late_after_a_change_of_scene_is_refused
    assert_refused_with_a_wake_moved(at: 16, by: :a_frame_later)
  end

  # ...and a wake twenty lines early after one, which only the screen's lines after the restart
  # show: a frame is still the same pass's.
  def test_a_cartridge_whose_wake_is_early_after_a_change_of_scene_is_refused
    error = assert_refused_with_a_wake_moved(at: 16, by: :lines_earlier)

    assert_match(/before its line/, error.message)
  end

  def test_a_cartridge_that_loses_a_blank_beside_a_driver_is_refused
    error = losing_a_blank do
      assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
        GBC::CheckedRun.new.run(scene_swapping_program(driver: true), frames: 60)
      end
    end

    assert_match(/the display asked for 2 blank interrupts/, error.message)
  end

  def test_a_cartridge_that_takes_a_blank_twice_beside_a_driver_is_refused
    error = doubling_a_blank do
      assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
        GBC::CheckedRun.new.run(scene_swapping_program(driver: true), frames: 60)
      end
    end

    assert_match(/took two blank interrupts for one/, error.message)
  end

  # How far past its wake's place on the screen each raise of the timer since +since+ came, in
  # cycles: raise number n is wake number n's.
  private def raises_past_their_places(run, program, since:)
    line_cycles = 2 * VBlank::Console::COLOR.cycles_a_line
    first_on = run.display_switches.rindex { |cycle, on| on && cycle <= run.blank_cycles.first }
    switches = run.display_switches.drop(first_on)
    requests = GBC::CheckedRun.blank_requests(switches, run.blank_cycles.last)
    requests = requests.drop(requests.rindex { |request| request <= run.blank_cycles.first })
    screen = GBC::ScreenClock.new(requests.first, line_cycles: line_cycles, requests: requests, switches: switches)
    timeline = VBlank::IR::SoundTimeline.of(program)
    run.sound_raises.each_with_index.filter_map do |raised, index|
      next if raised < since

      raised - screen.cycle_at(Rational(timeline.timer_wake(index + 1), VBlank::Console::COLOR.cycles_a_frame))
    end
  end

  # +block+ with the runtime's methods in +plain+ in place of those that set the timer again
  # round a switch of the display.
  private def without_timer_correction(plain, &block)
    driver = GBC::Runtime::DriverTimer
    name, body = plain.first
    return yield if plain.empty?

    while_swapped(driver, name, body) { without_timer_correction(plain.drop(1).to_h, &block) }
  end

  EARLY_LINES = 20

  # Builds a cartridge whose alarm, stepped on as the count of blanks reads +at+, puts the next
  # wake a frame later, or EARLY_LINES lines earlier where its line has that many, and holds the
  # run to it.
  private def assert_refused_with_a_wake_moved(at:, by:)
    wakes = GBC::Runtime::LineWakes
    frames = GBC::Runtime::Frame::FRAMES
    later = by == :a_frame_later
    while_swapped(wakes, :emit_step, lambda do |asm, memory, plan|
      counted = memory[frames]
      moved = memory[later ? wakes::FRAME : wakes::LINE]
      asm.define_singleton_method(:label) do |name|
        super(name)
        next unless name == "rt_wake_step"

        load(:a, [counted])
        cp_a(at)
        jump_relative(:nz, "rt_test_wake_kept")
        load(:a, [moved])
        if later
          inc(:a)
        else
          cp_a(EARLY_LINES)
          jump_relative(:c, "rt_test_wake_kept")
          sub_a(EARLY_LINES)
        end
        load([moved], :a)
        label("rt_test_wake_kept")
      end
      __real_emit_step(asm, memory, plan)
    end) do
      assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
        GBC::CheckedRun.new.run(scene_swapping_program(driver: true), frames: 60)
      end
    end
  end

  # A screen switched off and on starts its frame again (Pan Docs, "LCD Control"), and both the
  # wakes' places and the lines a recording is played on follow that. A checked run that took the
  # blanks to be a frame apart, or the screen to draw through the time it was off, would find these
  # entries moved.
  def test_a_game_that_changes_scenes_beside_a_recording_played_over_and_over_passes
    run = GBC::CheckedRun.new.run(scene_swapping_program(driver: true, replays: true), frames: 80)

    assert_operator run.display_switches.count { |_, on| !on }, :>, 5
  end

  # A recording that loops over two scenes whose maps each need more tiles than one bank of them
  # holds, so each change of scene loads them with the display off. With +driver+, a sound driver
  # on a timer plays a song beside it. With +replays+, the recording is played again on each pass
  # after its first and the scenes change every third pass, so a call of it is stamped on many
  # lines of the screen, the lines after the display came back included.
  private def scene_swapping_program(swaps: true, driver: false, recording: true, rate: SoundMomentsGame::WAKES,
                                     clock_changes: false, replays: false, effects: false, every: 11)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    tune = SoundMomentsGame.tune
    builder.instance_eval do
      screen :tiled
      first_map = ManyTiles.declare(self, :first_tiles, 280, :red)
      second_map = ManyTiles.declare(self, :second_tiles, 280, :blue, from: 280)
      scene :first do
        background :first_ground, tiles: :first_tiles, map: first_map
      end
      scene :second do
        background :second_ground, tiles: :second_tiles, map: second_map
      end
      sound_driver interrupts_per_second: rate if driver
      music = songs :music, [tune] if driver
      hum = sample :hum, pcm: Array.new(2048) { |i| (i / 16).even? ? 60 : -60 } if recording
      hit = SoundMomentsGame.chime
      chimes = sound_effects :sfx, { one: hit, two: hit, three: hit } if effects
      passes = 0
      which = 0
      game_loop do
        passes += 1
        music.play 0 if driver && passes == 1
        %i[one two three].each { |name| chimes.play name } if effects
        sound_driver_clock :timer if clock_changes && passes % 50 == 3
        sound_driver_clock :frames if clock_changes && passes % 50 == 28
        hum.play(loop: true) if recording && (passes == 3 || (replays && passes > 3))
        which ^= 1 if swaps && passes % (replays ? 3 : every) == 0
        case which
        when 0 then call :first
        when 1 then call :second
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  private def jumping_view_program(rate:, every:)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    tune = SoundMomentsGame.tune
    builder.instance_eval do
      screen :tiled
      image(:red_block, "#" => :red) { (["########"] * 8).join("\n") }
      image(:blue_block, "#" => :blue) { (["########"] * 8).join("\n") }
      tiles :blocks, "x" => :red_block, "o" => :blue_block
      cells = Array.new(64) { |y| Array.new(64) { |x| ((x + y) % 3).zero? ? "x" : "o" }.join }
      world = background :world, tiles: :blocks, map: cells
      sound_driver interrupts_per_second: rate
      music = songs :music, [tune]
      passes = 0
      spot = 0
      game_loop do
        passes += 1
        music.play 0 if passes == 1
        spot = (spot + 1) % 4 if (passes % every) == 0
        world.scroll_to spot * 96, spot * 64
      end
    end
    builder.finalize_program
    builder.program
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
      song(:tune) do
        tempo 600
        8.times { note :C4, :eighth }
      end
      x = 1
      passes = 0
      game_loop do
        repeat(60) { x = (x * 1103) + 12_345 }
        play_song :tune, now: true if passes == 1
        passes += 1
      end
    end
    builder.finalize_program
    builder.program
  end

  private def two_frame_pass_song_program
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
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
