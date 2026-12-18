# frozen_string_literal: true

require "test_helper"

# A part whose event list has two events on one frame, played by the Z80 (Runtime::ClockPlayer).
#
# A Score never makes one (Audio::Score::Events keeps the later of two events that round onto one
# frame), but hand-built IR can. The interpreter plays one event of a part a frame and takes the
# next when its frame comes, so the second event of a frame is never due: the part plays nothing
# more until the song comes round (Reference::Player#play_song_frame). The Z80's table
# (Z80SongTable#part_stream) stops the part's events there too. Left to follow on with no wait,
# the second event's chip writes would come in the player's second turn through the parts
# (ClockPlayer :part_finishing) after the other parts' first writes, and the part would go on
# playing where the interpreter's is silent.
class TestGenesisZ80SongSameFrameEvents < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score

  WAKES = 50
  FRAMES = 240

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def score
    Score.new(tempo: 60, ticks_per_beat: 24, length: 10, loop_from: 2,
              parts: [Score::Part.new(notes: [note(0, :C4, 2), note(3, :E4, 2), note(6, :G4, 2, volume: 8)]),
                      Score::Part.new(notes: [note(1, :C5, 2), note(4, :E5, 1), note(7, :G5, 2)]),
                      Score::Part.new(plays: :noise, decay: :none, notes: [note(2, :A5), note(5, :A5, 1, volume: 9)])])
  end

  private def built_program
    song_score = score
    VBlank.game("Z80 SAME FRAME", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, [song_score]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        count += 1
        wait_vblank
      end
    end.program(console: :genesis)
  end

  # The program with a second event added to frame +frame+ of the first part, and of the last part
  # as well when +both+.
  private def program_with_same_frame_events(frame: 3, both: false)
    program = built_program
    voices = VBlank::IR::Tunes.declared_songs(program).first.voices
    ([voices.first] + (both ? [voices.last] : [])).each do |part|
      at = part.events.index { |event| event.first == frame } || part.events.index { |event| event.first > frame }
      part.events.insert(at + 1, [frame, 392, nil, nil, nil])
    end
    program
  end

  private def played(program)
    z80 = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: FRAMES) }.z80_log.entries
    [z80, Reference.new.run(program, frames: FRAMES).audio]
  end

  private def first_difference(one, other)
    [one.size, other.size].min.times.find { |number| one[number] != other[number] }
  end

  def test_a_part_with_two_events_on_one_frame_plays_as_the_interpreter_does
    z80, interpreter = played(program_with_same_frame_events)
    at = first_difference(z80, interpreter)

    assert_operator z80.size, :>=, 60
    assert_nil at, -> { "the Z80's entry #{at} is #{z80[at].inspect}, the interpreter's is #{interpreter[at].inspect}" }
  end

  def test_two_parts_with_two_events_on_one_frame_play_as_the_interpreter_does
    z80, interpreter = played(program_with_same_frame_events(both: true))

    assert_nil first_difference(z80, interpreter)
  end

  def test_the_checked_run_holds_a_part_with_two_events_on_one_frame_to_the_interpreter
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_with_same_frame_events, frames: 400) }

    assert_operator run.audio.size, :>=, 100
  end

  # The check can fail: the song without the second event is another song.
  def test_a_song_without_the_second_event_is_not_the_interpreters_song
    z80, = played(program_with_same_frame_events)
    _, unchanged = played(built_program)

    refute_nil first_difference(z80, unchanged), "the second event changes the song"
  end
end
