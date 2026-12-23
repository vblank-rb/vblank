# frozen_string_literal: true

# A note's slide is given in 128ths of a second, so it reaches each pitch in that time whatever
# rate the game's sound timer wakes at. The times here come from the settings, never from what the
# player does.
#
# A console with no circuit of its own to slide a voice plays the steps itself, and each such
# console's test includes this and says which it is (+console+) and how its chip's pitch of the
# sliding voice is read, a number for each frame shown (+pitch_by_frame+). The number is whatever
# the chip keeps: only when it changes is read here.
module SongSlidesOnWakes
  # The wakes a second played. A console whose timer cannot make them all names its own.
  private def rates = [30, 60, 120, 250]

  # A step every 7 128ths of a second, each a 32nd of the pitch count: far enough apart that each
  # is read by itself.
  STEP_SECONDS = 7 / 128.0
  STEPS = 12

  private def sliding_game(rate)
    note = VBlank::Audio::Score::Note.new(at: 0, key: :C5, length: 30)
    part = VBlank::Audio::Score::Part.new(notes: [note], slide_down: :slow)
    tune = VBlank::Audio::Score.new(tempo: 150, ticks_per_beat: 4, parts: [part])
    on = console
    game = VBlank.game("SLIDE ON WAKES", consoles: [on]) do
      enable_sound
      sound_driver interrupts_per_second: rate
      music = songs :music, [tune]
      music.play 0
      game_loop { wait_vblank }
    end
    game.program(console: on)
  end

  # How long a frame the console shows lasts, in seconds.
  private def shown_frame
    described = VBlank::Console.described(console)
    described.cycles_a_frame.to_f / described.cycles_a_second
  end

  # The frames at which the pitch was found moved, counted from the one the note was struck in.
  private def frames_of_steps(pitches)
    struck = pitches.index { |pitch| pitch&.positive? }
    moved = (struck + 1...pitches.size).select { |frame| pitches[frame] != pitches[frame - 1] }
    moved.map { |frame| frame - struck }
  end

  def test_a_slide_reaches_its_pitch_in_the_same_time_at_any_wake_rate
    rates.each do |rate|
      steps = frames_of_steps(pitch_by_frame(sliding_game(rate), frames: 100))

      assert_operator steps.size, :>=, STEPS, "#{rate} wakes a second: the pitch moved #{steps.size} times"
      # Off by up to the frame the step is found in, the frame the count starts in, and a wake.
      assert_in_delta STEPS * STEP_SECONDS, steps[STEPS - 1] * shown_frame, (2 * shown_frame) + (1.0 / rate),
                      "#{rate} wakes a second: #{STEPS} steps"
    end
  end
end
