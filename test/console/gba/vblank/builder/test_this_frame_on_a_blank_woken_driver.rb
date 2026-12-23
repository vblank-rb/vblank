# frozen_string_literal: true

require "test_helper"
require "this_frame_on_the_timer_game"

# `this_frame: true` on the Advance with a sound driver that wakes once a frame, on the screen's
# blank: songs and effects asked so are taken, at the start of a pass and across passes several
# frames long. The cartridge's writes are checked in test/lowering/gba.
class TestThisFrameOnABlankWokenDriver < Minitest::Test
  include ThisFrameOnTheTimerGame

  private def timer_console = :gba

  private def long_turns = 80_000

  def test_calls_are_heard_as_the_interpreter_hears_them
    [0, long_turns].each { |turns| assert game_player.run(this_frame_game(wakes: 1, turns: turns), frames: 30) }
  end

  def test_requests_around_a_call_are_heard_as_the_interpreter_hears_them
    [%i[stop now_song], %i[plain_song stop now], %i[now_song stop], %i[bell now], %i[now bell],
     %i[quieter now_song]].each do |asks|
      assert game_player.run(mixed_game(asks, wakes: 1), frames: 30), asks.inspect
    end
  end

  # The pass goes on for frames after the call, and its wakes play at the volume the call was
  # made with.
  def test_a_call_takes_the_volume_set_by_then
    [%i[mute now_song], %i[now_song mute], %i[mute now], %i[quieter now_song]].each do |asks|
      assert game_player.run(mixed_game(asks, wakes: 1, after: long_turns), frames: 30), asks.inspect
    end
  end

  # A song at exactly a tick a wake is counted one short (IR::Tunes.count_step), so where it
  # starts at the call the next wake must still play its second tick.
  def test_a_song_of_a_tick_a_wake_is_heard_as_the_interpreter_hears_it
    console = VBlank::Console.described(timer_console)
    rate = Rational(console.cycles_a_second, console.cycles_a_frame)
    notes = %i[C4 D4 E4 F4].each_with_index.map { |key, at| Score::Note.new(at: at * 3, key: key, length: 2) }
    tune = Score.new(tempo: rate * 60 / 24, length: 12, plays_once: true, parts: [Score::Part.new(notes: notes)])
    target = timer_console
    program = VBlank.game("A TICK A WAKE", consoles: [target]) do
      enable_sound
      sound_driver interrupts_per_second: rate
      music = songs :music, [tune]
      count = var(:count, 0)
      game_loop do
        count += 1
        music.play 0, this_frame: true if count == 6
        wait_vblank
      end
    end.program(console: target)
    assert game_player.run(program, frames: 30)
  end

  # A song and effects at tempos between the ticks of a frame, asked before the game loop and in
  # it, one song after another.
  private def slow_game(**settings)
    console = VBlank::Console.described(timer_console)
    rate = Rational(console.cycles_a_second, console.cycles_a_frame)
    score = lambda do |*keys|
      notes = keys.each_with_index.map { |key, at| Score::Note.new(at: at * 3, key: key, length: 2) }
      Score.new(tempo: rate * 60 / 24 * 2 / 3, length: keys.size * 3, plays_once: true,
                parts: [Score::Part.new(notes: notes)])
    end
    tune = score.(:C4, :D4, :E4, :F4)
    hit = score.(:A5, :B5, :C6)
    target = timer_console
    VBlank.game("BETWEEN", consoles: [target]) do
      enable_sound
      sound_driver interrupts_per_second: rate, **settings
      music = songs :music, [tune]
      sfx = sound_effects :sfx, { hit: hit }
      count = var(:count, 0)
      music.play 0, this_frame: true
      sfx.play :hit, this_frame: true
      game_loop do
        count += 1
        stop_music if count == 30
        music.play 0, this_frame: true if count == 33
        sfx.play :hit, this_frame: true if count == 36
        wait_vblank
      end
    end.program(console: target)
  end

  def test_slower_tempos_and_calls_before_the_loop_are_heard_as_the_interpreter_hears_them
    [{}, { tick_count_at_song_start: 255 / 256r }, { effects_tempo: :song, tick_count_at_song_start: 255 / 256r }].each do |settings|
      assert game_player.run(slow_game(**settings), frames: 60), settings.inspect
    end
  end

  def test_a_driver_of_that_rate_is_built
    program = this_frame_game(wakes: 1)
    assert_nil VBlank::IR::Guardrails.program_checks_for_build(cartridge: true).then { |checks|
      VBlank::IR::ProgramChecks.findings_for!(program, checks: checks).raise_on_error!
      nil
    }
  end

  def test_a_driver_of_another_rate_is_refused_in_the_same_words
    error = assert_raises(ArgumentError, VBlank::BuildError) { this_frame_game(wakes: Rational(30, 7)) }
    assert_match(/cannot start a sound effect that way yet|does not make that yet/, error.message)
  end
end
