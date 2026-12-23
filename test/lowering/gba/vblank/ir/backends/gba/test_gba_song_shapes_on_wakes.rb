# frozen_string_literal: true

require "test_helper"

# An Advance cartridge on its sound driver's timer moves a note's vibrato and list of duties on by
# time, not by wake (Audio::ShapeClock): read off the running cartridge, frame by frame, and held to
# the settings. A vibrato's swing lasts +speed+ frames and each duty of a list one frame, at 60
# frames a second.
class TestGBASongShapesOnWakes < Minitest::Test
  Score = VBlank::Audio::Score

  RATES = [30, 120, 250].freeze
  FRAMES = 200

  # What the cartridge's frames are a second, against the 60 the settings count in.
  PICTURES_A_SECOND = Rational(VBlank::Console::ADVANCE.cycles_a_second, VBlank::Console::ADVANCE.cycles_a_frame)

  private def game(rate, level: nil, **part)
    tune = Score.new(tempo: 150, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C5, length: 400)], **part)])
    VBlank.build("GBASHAPES", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: rate
      music = songs :music, [tune]
      music_volume level if level
      music.play 0
      game_loop { wait_vblank }
    end
  end

  # The variable +name+ after each of the cartridge's frames.
  private def read_by_frame(built, name)
    reader = VBlank::Diagnostics::Verifier.new(built, frames: 0)
    Array.new(FRAMES) do
      reader.step(1)
      reader.var(name)
    end
  ensure
    reader&.close
  end

  def test_a_vibrato_turns_in_time
    RATES.each do |rate|
      steps = read_by_frame(game(rate, vibrato: { depth: 2, speed: 6 }), :__wobble_steps_1)
      turns = steps.each_cons(2).with_index.select { |(was, now), _| was != now && !was.zero? }.map(&:last)

      assert_operator turns.size, :>=, 20, "#{rate} wakes a second"
      wanted = 20 * 6 * PICTURES_A_SECOND / 60

      assert_in_delta wanted, turns[20 - 1] - turns[0] + (6 * PICTURES_A_SECOND / 60), 2, "#{rate} wakes a second"
    end
  end

  def test_a_list_of_duties_moves_a_frame_at_a_time
    RATES.each do |rate|
      frames = read_by_frame(game(rate, duty: %i[eighth half]), :__shapes_frame_1)
      moved = frames[160] - frames[40]

      assert_in_delta 120 * 60 / PICTURES_A_SECOND, moved, 2, "#{rate} wakes a second"
    end
  end

  # A note written at 4 under half music volume is struck at 2 and held at 7: five steps of a swell
  # of 7, each 7 64ths of a second.
  def test_a_swell_reaches_the_music_volume_in_time
    RATES.each do |rate|
      volumes = read_by_frame(game(rate, level: 50, volume: 4, swell: 7), :__swell_volume_1)
      struck = volumes.index(2)
      held = volumes.index(7)

      assert_in_delta 5 * 7 * PICTURES_A_SECOND / 64, held - struck, 3, "#{rate} wakes a second"
    end
  end
end
