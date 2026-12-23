# frozen_string_literal: true

require "test_helper"
require "this_frame_on_the_timer_game"

# A call with `this_frame: true` on a driver's timer first plays the wakes due by the line the beam
# is on, those the line interrupt has not come to and those of the blank, which raises none. It
# plays each of them, and none before its moment.
class TestGenesisThisFrameWakesDue < Minitest::Test
  include ThisFrameOnTheTimerGame

  Genesis = VBlank::IR::Backends::Genesis
  Score = VBlank::Audio::Score

  # Turns of work after which the call, at more than four wakes a frame, finds a wake due.
  TURNS_WITH_A_WAKE_DUE = [100, 230, 1_270, 2_180, 2_310].freeze

  private def timer_console = :genesis

  def test_a_call_plays_the_wakes_due_before_it
    TURNS_WITH_A_WAKE_DUE.each do |turns|
      run = checked(this_frame_game(wakes: FASTER, turns: turns, song: false), frames: 30)

      assert_operator wakes_inside_calls(run), :>=, 1, "#{turns} turns"
    end
  end

  # A call that runs over a frame's start holds off the blank's interrupt, which then plays the
  # wakes due by the frame's start and no others.
  def test_a_call_over_the_frames_start_is_heard_as_the_interpreter_hears_it
    checked(this_frame_game(wakes: FASTER, turns: 4_000, song: false), frames: 30)
  end

  # The video chip's line counter jumps back part way down the blank, so six of its values each name
  # two lines. A call on the earlier of a pair must not take it for the later one, which would play
  # a wake not yet due and move every note after it a wake on. This game's call is on such a line.
  def test_a_call_on_a_line_the_counter_names_twice_plays_no_wake_early
    run = checked(late_call_game(pass: 738, turns: 24), frames: 752)

    assert_includes 5..10, line_of_the_call(run).floor, "the line of the blank the call was on"
  end

  # Turns of work after which the call is made on the frame's last line, where the next frame can
  # begin, its blank held off, between the call's look for that and its read of the line.
  TURNS_TO_THE_LAST_LINE = [4_224, 4_226, 4_228].freeze

  # The blank plays its wakes before the sound starts, as the interpreter has it.
  def test_a_call_on_the_frames_last_line_waits_for_the_blank
    TURNS_TO_THE_LAST_LINE.each do |turns|
      run = checked(late_call_game(pass: 8, turns: turns, rate: Rational(53_693_175, 448_020)), frames: 30)

      assert_equal 261, line_of_the_call(run).floor, "#{turns} turns: the line of the frame the call was entered on"
    end
  end

  private

  # +program+ played on the cartridge and held to the interpreter, which raises where they differ.
  def checked(program, frames:)
    Genesis::CheckedRun.new.tap { |run| run.run(program, frames: frames) }
  end

  # The line of the frame, counted from the blank, the first call was entered on.
  def line_of_the_call(run)
    call = run.sound_clock.arrivals.find { |arrival| arrival.kind == :calling }.cycle
    since = (call - run.sound_clock.blank_cycles.first) % VBlank::Console::GENESIS.cycles_a_frame
    since.fdiv(VBlank::Console::GENESIS.cycles_a_line)
  end

  def wakes_inside_calls(run)
    inside = false
    run.sound_clock.arrivals.count do |arrival|
      inside = true if arrival.kind == :calling
      inside = false if arrival.kind == :call_returns
      inside && arrival.kind == :wake
    end
  end

  # A game on a timer of +rate+ wakes a second (by default a little more than the screen's frames)
  # that starts its song at the call in pass +pass+ after +turns+ turns of work.
  def late_call_game(pass:, turns:, rate: 60)
    notes = (0...40).map { |at| Score::Note.new(at: at * 4, key: %i[C4 E4 G4][at % 3], length: 3) }
    tune = Score.new(tempo: 150, length: 160, parts: [Score::Part.new(notes: notes)])
    VBlank.game("LATE", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: rate
      music = songs :music, [tune]
      count = var(:count, 0)
      work = var(:work, 0)
      game_loop do
        count += 1
        if count == pass
          repeat(turns) { work += 1 }
          music.play 0, this_frame: true
        end
        wait_vblank
      end
    end.program(console: :genesis)
  end
end
