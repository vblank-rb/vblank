# frozen_string_literal: true

require "vblank/diagnostics/verifier"

# A game that goes wrong in the middle of a song, heard in a console's emulator: the song is heard,
# and then the stopped game is silent. The host test says its `console`.
module SoundAfterGoingWrong
  # A song that goes on well past the end of the run, so silence there is the game's doing.
  TUNE = Ractor.make_shareable(
    VBlank::Audio::Score.new(tempo: 125, length: 120, plays_once: true, parts: [
                               VBlank::Audio::Score::Part.new(notes: (0..11).map do |n|
                                 VBlank::Audio::Score::Note.new(at: n * 10, key: :A4, length: 8)
                               end)
                             ])
  )
  FRAMES_HEARD = 90
  # The pass that pushes past the end of a list.
  PASS_THAT_GOES_WRONG = 20
  # The last frames of the run, from the earliest frame every console has gone wrong by: the
  # Super Nintendo starts its sound unit over its first frames.
  QUIET_FRAMES = 50
  # The loudest sample a frame may have and still be quiet: an emulator's speaker hums a little.
  HEARD_ABOVE = 400

  # How each game sets its sound up: with no line about it, with the player that needs no driver,
  # and with a driver.
  SOUNDS = %i[no_sound_line legacy_sound sound_driver].freeze

  def self.included(test)
    %i[beep noise].each do |held|
      test.define_method(:"test_a_game_that_goes_wrong_while_a_#{held}_holds_is_silent") do
        assert_silent_after_going_wrong(:no_sound_line, makes: held)
      end
    end
    SOUNDS.each do |sound|
      test.define_method(:"test_a_game_that_goes_wrong_is_silent_with_#{sound}") { assert_silent_after_going_wrong(sound) }
    end
  end

  private def assert_silent_after_going_wrong(sound, makes: :song)
    frames = VBlank::Diagnostics::Verifier.new(program_going_wrong(sound, makes), frames: FRAMES_HEARD).loudest_by_frame

    assert_operator frames.first(PASS_THAT_GOES_WRONG).max, :>, HEARD_ABOVE, "it is heard before the game goes wrong"
    assert_operator frames.last(QUIET_FRAMES).max, :<=, HEARD_ABOVE, "the stopped game is silent"
  end

  # The sound is a song, or a beep or a noise that holds until something stops it.
  private def program_going_wrong(sound, makes)
    VBlank.build("GOESWRONG", console: console, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      case sound
      when :sound_driver then sound_driver
      when :legacy_sound then legacy_sound
      end
      define_sound :ping, frequency: 1500, decay: :none if makes == :beep
      asked = songs(:music, [SoundAfterGoingWrong::TUNE]) if makes == :song
      full = list(:full, capacity: 1)
      passes = 0
      game_loop do
        passes += 1
        if makes == :song
          asked.play 0 if passes == 1
        elsif passes == SoundAfterGoingWrong::PASS_THAT_GOES_WRONG / 2
          makes == :beep ? beep(:ping) : noise(:hit, decay: :none)
        end
        repeat(2) { full.push 1 } if passes == SoundAfterGoingWrong::PASS_THAT_GOES_WRONG
      end
    end
  end
end
