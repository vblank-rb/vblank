# frozen_string_literal: true

require "test_helper"
require "console/gba/vblank/ir/backends/reference/test_sound_program_on_the_advance"

# The interpreter's sound program through passes that take several frames (`frames_each_pass`),
# which only the interpreter is told: each sound event with the moment of the wake that made it.
class TestSlowPassSound < Minitest::Test
  include BlankClockSoundGames

  # Every pass set as 30 frames long, so the loop's first spans blanks 30 to 60. On a console
  # whose build hands a pass's plain requests over at the first blank after the pass starts
  # (Console::Description#sound_requests_wait_for_pass_end is false), the song it names starts at
  # blank 31 and its notes at ticks 10 and 20 fall on blanks 41 and 51, still inside the pass,
  # each at its own blank. The chime the next pass asks for starts at blank 61.
  def test_a_slow_passs_song_plays_on_at_each_blank_from_its_first
    program = game
    takes_at_once = program.described_console.with(sound_requests_wait_for_pass_end: false)
    program.define_singleton_method(:described_console) { takes_at_once }
    player = Reference.new.frames_each_pass { 30 }.run(program, frames: 4)
    song = notes_of(player, :"music.0")
    effect = player.timed_audio.find { |timed| timed.entry == [:sound_effect, :"sfx.chime"] }

    assert_equal [31, 41, 51].map { |k| [k * FRAME, Wake.blank(k)] }, song.map { |t| [t.moment, t.wake] }
    assert_equal [61 * FRAME, Wake.blank(61)], [effect.moment, effect.wake]
  end

  # A song named `this_frame: true` in a pass of 30 frames, which the console called at blank 30 and
  # a half frame ten blanks in (moment 40.5) (Reference#move_sound_calls): the blanks the pass spans
  # before that moment hear nothing of it, its first note is at that moment, and the second, ten
  # ticks on, at blank 50: the first frame is played at 40.5, and blank 41 plays the next.
  def test_a_this_frame_call_moved_into_a_slow_pass_plays_where_it_was_made
    program = game(this_frame: true)
    moved = Reference.new.frames_each_pass { 30 }.move_sound_calls([Rational(81, 2)]).run(program, frames: 4)
    song = notes_of(moved, :"music.0")

    assert_equal Rational(81, 2) * FRAME, song.first.moment
    assert_equal [Wake.blank(30)], song.first(1).map(&:wake)
    assert_equal [50, 60].map { |k| k * FRAME }, song.drop(1).map(&:moment)
  end

  # With no move, the same call is at the blank its pass starts at, as it always was.
  def test_a_this_frame_call_with_no_move_is_at_the_blank_its_pass_starts_at
    player = Reference.new.frames_each_pass { 30 }.run(game(this_frame: true), frames: 4)

    assert_equal [30, 40, 50].map { |k| k * FRAME }, notes_of(player, :"music.0").map(&:moment)
  end

  # On a console whose build waits for the pass's end, as the Advance's does, the song starts at
  # that end, blank 60, and its notes fall on blanks 70 and 80, inside the next pass. The chime
  # that pass asks for starts at its end, blank 90.
  def test_a_slow_passs_request_waits_for_its_end_where_the_console_waits
    program = game
    waits = program.described_console.with(sound_requests_wait_for_pass_end: true)
    program.define_singleton_method(:described_console) { waits }
    player = Reference.new.frames_each_pass { 30 }.run(program, frames: 4)
    song = notes_of(player, :"music.0")
    effect = player.timed_audio.find { |timed| timed.entry == [:sound_effect, :"sfx.chime"] }

    assert_equal [60, 70, 80].map { |k| [k * FRAME, Wake.blank(k)] }, song.map { |t| [t.moment, t.wake] }
    assert_equal [90 * FRAME, Wake.blank(90)], [effect.moment, effect.wake]
  end
end
