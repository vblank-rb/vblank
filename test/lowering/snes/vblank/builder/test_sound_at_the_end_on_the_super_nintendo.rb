# frozen_string_literal: true

require "test_helper"
require "sound_at_the_end_tests"

# The Super Nintendo's cartridge of a game that asks for a sound and is over.
class TestSoundAtTheEndOnTheSuperNintendo < Minitest::Test
  include SoundAtTheEnd

  # The sound program plays no beep beside a sound driver's timer.
  remove_method :test_a_beep_beside_a_song_at_the_end_is_heard_with_sound_driver

  private def console = :snes

  # A beep and a song's note key on a few samples closer or further apart in the two builds, as
  # the sound unit takes each from the console at its own moment (each voice alone is the same
  # sound). The sum of the two waves then differs in tone by that much alone, so here each voice
  # is held to itself.
  private def assert_sounds_alike(programs, readers, asks)
    return super unless asks == :song_and_beep

    listen = VBlank.playthrough("listen") { wait frames: SoundAtTheEnd::FRAMES_HEARD }
    sounded = readers.first.channels.count do |voice|
      compared = VBlank::Playthroughs::HeardComparison.play(listen, *programs, hearing: [[voice], [voice]])
      next false if compared.difference&.found&.kind == :never_heard

      assert compared.alike?, (compared.alike? ? nil : VBlank::Testing::HeardAlike.difference_message(compared))
      true
    end

    assert_equal 2, sounded, "the song's voice and the beep's"
  end
end
