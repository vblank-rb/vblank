# frozen_string_literal: true

require "test_helper"
require "sound_at_call_on_the_timer_game"

# A `now: true` request on the Super Nintendo's sound timer is heard where the game asks, so the
# checked run holds the cartridge's send to the call (SNES::CheckedRun#call_send_difference) and
# takes the call's moment from the 65816 reaching the send, not from what the send then wrote.
#
# Each wrong cartridge here is the right one with its send changed: one that leaves the request for
# the next blank, and one that writes it later by less than a wake. A call whose send is not made
# at the call, or is late, must fail even where the sound logs agree.
class TestSNESCallSendHeldToTheCall < Minitest::Test
  include SoundAtCallOnTheTimerGame

  # A wrong build stands in for a method of the lowering while it builds.
  runs_on_the_main_ractor!

  SNES = VBlank::IR::Backends::SNES

  # The turns of an empty loop in the wrong build that is late. That is a few screen rows of time,
  # enough to put each send here over its limit and far less than a wake of the fastest timer.
  LATE_TURNS = 200

  FAST = Rational(30, 7)
  WAKES = [1, 2, FAST].freeze

  # What the wrong builds change while a cartridge is made, switched on per thread so every other
  # build in the process is left as it is.
  module WrongSend
    # The send of the ring of turns taken out of rt_spc_send_now.
    module Unsent
      def jsr(target) = target == abs("rt_spc_rest") && Thread.current[:snes_call_send] == :unsent ? nil : super
    end

    # A busy loop put in front of the publishing.
    module Late
      def jsl(target)
        if target == long("rt_spc_publish") && Thread.current[:snes_call_send] == :late
          ldx(LATE_TURNS)
          label("test_late_send")
          dex
          bne("test_late_send")
        end
        super
      end
    end

    def emit_call_sent(asm, memory, closes_groups)
      asm.singleton_class.prepend(Unsent, Late) if Thread.current[:snes_call_send]
      super
    end
  end
  SNES::Runtime::SoundProgram.singleton_class.prepend(WrongSend)

  private def timer_console = :snes

  private def long_turns = 6_000

  private def timer_rate(console, wakes)
    Rational(8000, (Rational(8000 * console.cycles_a_frame, console.cycles_a_second) / wakes).round)
  end

  # Games of the shared tests whose calls come after the first blank, among them two whose sound
  # logs a send left for the blank does not change.
  private def games
    [*WAKES.product([0, long_turns]).map { |wakes, turns| at_call_game(wakes: wakes, turns: turns) },
     *[%i[bell now], %i[now bell]].product(WAKES, [0, long_turns]).map { |asks, wakes, turns| mixed_game(asks, wakes: wakes, turns: turns) }]
  end

  private def assert_wrong_build_fails(wrong)
    games.each_with_index do |game, at|
      Thread.current[:snes_call_send] = wrong
      assert_raises(VBlank::IR::Backends::RunComparison::Disagreement, "game #{at}") { SNES::CheckedRun.new.run(game, frames: 30) }
    ensure
      Thread.current[:snes_call_send] = nil
    end
  end

  def test_a_request_left_for_the_next_blank_fails_every_game
    assert_wrong_build_fails(:unsent)
  end

  def test_a_request_written_late_fails_every_game
    assert_wrong_build_fails(:late)
  end

  def test_the_failure_says_what_the_send_did
    program = mixed_game(%i[now bell], wakes: 1, turns: long_turns)
    said = { unsent: /did not send `now: true` request 1 before its call returned/, late: /wrote `now: true` request \d+ \d+ clocks after/ }

    said.each do |wrong, message|
      Thread.current[:snes_call_send] = wrong
      error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) { SNES::CheckedRun.new.run(program, frames: 30) }
      assert_match(message, error.message)
    ensure
      Thread.current[:snes_call_send] = nil
    end
  end

  # A send takes longer the more the pass has asked, so the limit does too.
  def test_a_call_after_effects_of_many_groups_passes
    assert SNES::CheckedRun.new.run(many_groups_game, frames: 40)
  end

  # A call after a tick was found, its word taken by the program before that tick's wake: the
  # wake hears it, though the call came after the tick.
  def test_a_request_the_program_took_with_the_turns_before_a_wake_is_heard_by_that_wake
    assert SNES::CheckedRun.new.run(taken_before_the_wake_game, frames: 45)
  end

  # The same song asked twice at its call in one pass is sent once, and each ask has its own moment.
  def test_the_same_song_asked_twice_in_a_pass_is_heard_from_the_first_ask
    assert SNES::CheckedRun.new.run(twice_game, frames: 30)
  end

  # A timer tick can fall between the 65816 reaching a send and the sound unit reading the words,
  # and then the program, not the order of the two moments, says which wake heard them. Each game
  # asks for an effect on eight passes after a different amount of work; some calls land there.
  def test_calls_beside_a_tick_are_heard_as_the_program_took_them
    TICK_BESIDE_CALL_WORK.each do |work|
      assert SNES::CheckedRun.new.run(beside_tick_game(work), frames: 48), work.inspect
    end
  end

  # A plain stop can fall the same way: a tick between the blank and the blank's write leaves it to
  # the next wake, where a song the wake before started is still playing until then.
  def test_a_stop_the_cartridge_heard_a_wake_late_beside_a_tick_passes
    assert SNES::CheckedRun.new.run(stop_game, frames: 30)
  end

  private def once(tempo:, length:, keys:, step:, plays_once: true, **more)
    notes = (0...length).step(step).map { |at| VBlank::Audio::Score::Note.new(at: at, key: keys[(at / step) % keys.size], length: 1) }
    plays = more.delete(:plays)
    part = VBlank::Audio::Score::Part.new(**(plays ? { plays: plays } : {}), notes: notes)
    VBlank::Audio::Score.new(tempo: tempo, ticks_per_beat: 24, length: length, plays_once: plays_once, parts: [part], **more)
  end

  private def stop_game
    tunes = [[150, 9, 3], [100, 6, 2]].map do |tempo, length, step|
      once(tempo: tempo, length: length, keys: %i[C4], step: step, priority: 5)
    end
    effects = { a: once(tempo: 125, length: 9, keys: %i[A5 B5], step: 2, plays: :noise),
                b: once(tempo: 125, length: 14, keys: %i[A5 B5], step: 2) }
    VBlank.game("STOPTIE", consoles: %i[snes]) do
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 133)
      sfx = sound_effects :sfx, effects
      music = songs :music, tunes
      count = var(:count, 0)
      game_loop do
        count += 1
        if count == 1
          sfx.play :a, now: true
          sfx.play :b
        end
        if count == 2
          music.play 1, now: true
          music.play 0, now: true
        end
        stop_music if count == 3
        wait_vblank
      end
    end.program(console: :snes)
  end

  # The work of each of the eight passes, from two games found to have a call beside a tick.
  TICK_BESIDE_CALL_WORK = [27, 53].map do |seed|
    random = Random.new(seed)
    Array.new(8) { random.rand(1..900) }.freeze
  end.freeze

  private def effect
    VBlank::Audio::Score.new(tempo: 125, ticks_per_beat: 24, length: 2, plays_once: true,
                             parts: [VBlank::Audio::Score::Part.new(plays: :noise,
                                                                    notes: [VBlank::Audio::Score::Note.new(at: 0, key: :A5, length: 1)])])
  end

  private def beside_tick_game(works)
    chime = effect
    VBlank.game("TIE", consoles: %i[snes]) do
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 67)
      sfx = sound_effects :sfx, { a: chime }
      count = var(:count, 0)
      busy = var(:busy, 0)
      game_loop do
        works.each_with_index do |turns, at|
          if count == 5 + (at * 5)
            repeat(turns) { busy += 1 }
            sfx.play :a, now: true
          end
        end
        count += 1
        wait_vblank
      end
    end.program(console: :snes)
  end

  private def many_groups_game
    effects = (0...24).to_h { |at| [:"e#{at}", once(tempo: 125, length: 2, keys: %i[A5], step: 2, plays: :noise, group: :"g#{at}", priority: 1)] }
    VBlank.game("GROUPS", consoles: %i[snes]) do
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 255)
      sfx = sound_effects :sfx, effects
      count = var(:count, 0)
      busy = var(:busy, 0)
      game_loop do
        if count % 9 == 5
          repeat(1) { busy += 1 }
          effects.each_key { |name| sfx.play name }
          sfx.play :e0, now: true
        end
        count += 1
        wait_vblank
      end
    end.program(console: :snes)
  end

  private def taken_before_the_wake_game
    effects = { a: once(tempo: 125, length: 9, keys: %i[A5 B5], step: 2, plays: :noise),
                b: once(tempo: 125, length: 14, keys: %i[A5 B5], step: 2, plays: :noise) }
    tunes = [[60, 40, false, 3, %i[C4 E4 G4]], [150, 9, true, 3, %i[C4 E4 G4]], [100, 6, true, 2, %i[C4 E4 G4]],
             [140, 30, false, 3, %i[C5 D5 F5]]].map do |tempo, length, plays_once, step, keys|
      once(tempo: tempo, length: length, keys: keys, step: step, plays_once: plays_once, priority: 5)
    end
    VBlank.game("TAKEN", consoles: %i[snes]) do
      enable_sound
      sound_driver interrupts_per_second: Rational(800, 7)
      sfx = sound_effects :sfx, effects
      music = songs :music, tunes
      count = var(:count, 0)
      game_loop do
        count += 1
        if count == 20
          music.play 1
          music.play 2
          music.play 0, now: true
        end
        if count == 25
          sfx.play :b
          music.play 2
        end
        if count == 33
          3.times { sfx.play :b, now: true }
          stop_music
        end
        wait_vblank
      end
    end.program(console: :snes)
  end

  private def twice_game
    VBlank.game("TWICE", consoles: %i[snes]) do
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 40)
      song(:tune) { |s| s.voice(:lead) { |v| 16.times { v.note :C5, :quarter } } }
      count = var(:count, 0)
      busy = var(:busy, 0)
      game_loop do
        if count == 5
          repeat(6_000) { busy += 1 }
          play_song :tune, now: true
          play_song :tune, now: true
        end
        count += 1
        wait_vblank
      end
    end.program(console: :snes)
  end
end
