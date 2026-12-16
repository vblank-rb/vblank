# frozen_string_literal: true

require "test_helper"
require "console/gba/vblank/ir/backends/reference/test_sound_program_on_the_advance"

# The interpreter's sound program through passes that take several frames (`frames_each_pass`), which
# only the interpreter is told: each sound event with the moment of the wake that made it.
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
