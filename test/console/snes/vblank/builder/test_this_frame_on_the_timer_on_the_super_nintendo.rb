# frozen_string_literal: true

require "test_helper"
require "this_frame_on_the_timer_game"

# `this_frame: true` on the Super Nintendo with a sound driver on its timer: the request goes to
# the sound unit at the call, and the driver's next wake hears it. The interpreter stamps it at
# its call.
class TestThisFrameOnTheTimerOnTheSuperNintendo < Minitest::Test
  include ThisFrameOnTheTimerGame

  # A wake a frame, the driver's own two, and more than four.
  WAKES = [1, 2, FASTER].freeze

  private def timer_console = :snes

  private def long_turns = 6_000

  # The sound unit's timer counts 8000 a second, and a wake is a whole number of counts.
  private def timer_rate(console, wakes)
    frame = Rational(8000 * console.cycles_a_frame, console.cycles_a_second)
    Rational(8000, (frame / wakes).round)
  end

  def test_calls_are_heard_as_the_interpreter_hears_them
    WAKES.each do |wakes|
      [0, long_turns].each { |turns| assert game_player.run(this_frame_game(wakes: wakes, turns: turns), frames: 30), "#{wakes} #{turns}" }
    end
  end

  # What the pass sent before the call goes with it, and what it sends after waits for its end.
  def test_requests_around_a_call_are_heard_as_the_interpreter_hears_them
    [%i[stop now_song], %i[plain_song stop now], %i[now_song stop], %i[bell now], %i[now bell],
     %i[quieter now_song]].each do |asks|
      [1, 2].each do |wakes|
        [0, long_turns].each { |turns| assert game_player.run(mixed_game(asks, wakes: wakes, turns: turns), frames: 30), "#{asks} #{wakes}" }
      end
    end
  end

  # The pass goes on for frames after the call, and its wakes play at the volume the call was
  # made with.
  def test_a_call_takes_the_volume_set_by_then
    [%i[mute now_song], %i[now_song mute], %i[mute now], %i[quieter now_song]].each do |asks|
      [1, 2].each do |wakes|
        assert game_player.run(mixed_game(asks, wakes: wakes, after: long_turns), frames: 30), "#{asks} #{wakes}"
      end
    end
  end

  def test_a_call_and_a_request_at_a_row_are_heard_as_the_interpreter_hears_them
    [%i[now bell_at_row], %i[bell_at_row now]].each do |asks|
      [1, FASTER].each do |wakes|
        assert game_player.run(mixed_game(asks, wakes: wakes, row: 100), frames: 30), "#{asks} #{wakes}"
      end
    end
  end

  def test_calls_before_the_game_loop_are_heard_as_the_interpreter_hears_them
    [%i[now_song], %i[now], %i[quieter now_song]].each do |setup|
      WAKES.each { |wakes| assert game_player.run(mixed_game([], wakes: wakes, setup: setup), frames: 20), "#{setup} #{wakes}" }
    end
  end

  # Two effects of one group around a call, both ways round and at one priority or two: a later
  # ask cuts an earlier one off or is refused, however the sends fall among the wakes.
  def test_effects_of_one_group_around_a_call_are_heard_as_the_interpreter_hears_them
    [[0, 0], [2, 1]].each do |priorities|
      [[[:a, true], [:b, false]], [[:b, true], [:a, false]], [[:a, true], [:b, true]], [[:b, true], [:a, true]]].each do |asks|
        [1, FASTER].each { |wakes| assert game_player.run(grouped_game(asks, priorities, wakes: wakes), frames: 50), "#{priorities} #{asks} #{wakes}" }
      end
    end
  end

  # A game that, every sixteenth pass, asks the effects +asks+ names, each with whether at its call.
  private def grouped_game(asks, priorities, wakes:)
    lists = %i[a b].zip(%i[A5 C5], priorities).to_h do |name, key, priority|
      [name, Score.new(tempo: 150, ticks_per_beat: 24, length: 6, plays_once: true, priority: priority, group: :voice,
                       parts: [Score::Part.new(plays: :noise, notes: [Score::Note.new(at: 0, key: key, length: 4)])])]
    end
    rate = timer_rate(VBlank::Console.described(:snes), wakes)
    VBlank.game("GROUPS", consoles: %i[snes]) do
      enable_sound
      sound_driver interrupts_per_second: rate
      sfx = sound_effects :sfx, lists
      count = var(:count, 0)
      game_loop do
        asks.each { |name, at_call| at_call ? sfx.play(name, this_frame: true) : sfx.play(name) } if count & 15 == 5
        count += 1
        wait_vblank
      end
    end.program(console: :snes)
  end

  def test_the_build_takes_it
    report = VBlank::IR::ProgramChecks.findings_for!(
      this_frame_game(wakes: 2), checks: VBlank::IR::Guardrails.program_checks_for_build(cartridge: true)
    )

    assert report.raise_on_error!
  end
end
