# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A name the game picks as it plays, handed to what the Color lacks: a recording's and an
# instrument's `play`. Each sounds what the same game sounds with an `if` that writes each name
# out.
class TestRecordingPickedByANameOnTheAdvance < Minitest::Test
  include RubyAnswers

  PASSES = 16

  private def assert_sounds_alike(picked, written)
    heard = sounds_of(written)

    assert_operator heard.uniq.size, :>, 1, "the written game makes more than one sound"
    assert_equal heard, sounds_of(picked)
  end

  private def sounds_of(game)
    player = game_player
    player.run(built_program(:compiled, &game), frames: PASSES)
    player.audio.dup
  end

  # A game with a recording and an instrument of it, running +line+ each pass. `up` is true two
  # passes in four.
  private def playing(line)
    proc do
      screen :bitmap
      enable_sound
      boom = sample :boom, pcm: [40, -40] * 400, rate: 8000
      piano = instrument :piano, pcm: [30, -30] * 400, rate: 8000
      n = 0
      game_loop do
        n += 1
        up = n % 4 < 2
        instance_exec(boom, piano, up, &line)
      end
    end
  end

  def test_the_volume_and_the_pitch_of_a_recording_picked_by_name
    assert_sounds_alike(playing(proc { |boom, _piano, up| boom.play(volume: up ? :half : :quarter, pitch: up ? :E4 : :G4) }),
                        playing(proc { |boom, _piano, up| if up then boom.play(volume: :half, pitch: :E4) else boom.play(volume: :quarter, pitch: :G4) end }))
  end

  def test_the_notes_of_an_instrument_picked_by_name
    assert_sounds_alike(playing(proc { |_boom, piano, up| piano.play(:C4, up ? :E4 : :G4) }),
                        playing(proc { |_boom, piano, up| if up then piano.play(:C4, :E4) else piano.play(:C4, :G4) end }))
  end

  def test_a_note_that_is_no_note_stops_the_game
    game = playing(proc do |_boom, piano, up|
      key = :H9
      key = :C4 if up
      piano.play(key) if up || !up
    end)

    error = assert_raises(VBlank::IR::ProgramError) { sounds_of(game) }
    assert_match(/:H9, which is no note/, error.message)
  end
end
