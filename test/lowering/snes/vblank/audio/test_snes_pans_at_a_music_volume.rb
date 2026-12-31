# frozen_string_literal: true

require "test_helper"

# Parts and notes heard from one speaker in a game that sets its music volume, on a sound driver's
# timer, where the sound unit's program plays them: the voice's other speaker is at nought as the
# note is written, at each new music volume, and as a swelling note is held under it. The checked
# run holds what the program logs and writes to the interpreter's on every frame.
class TestSNESPansAtAMusicVolume < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score
  RATE = Rational(8000, 133) # the driver's wakes, about one a frame

  # Each voice's VOL (L), its VOL (R) the register after.
  VOLUMES = [0x00, 0x10, 0x20, 0x30].freeze

  # A panned lead, a wave pad on the right with a note on the left, and a drum on the left with a
  # hit on the right, their notes held across the music volume's changes and a time round; then a
  # second song whose square notes swell from one side.
  private def band
    score = Score
    zap = score.new(tempo: 150, priority: 10, plays_once: true,
                    parts: [score::Part.new(pan: :right, notes: [score::Note.new(at: 0, key: :B5, length: 3),
                                                                 score::Note.new(at: 4, key: :G5, length: 3, pan: :left)])])
    proc do
      song :band do
        tempo 450 # an eighth of four frames
        voice :lead do |v|
          v.pan :left
          v.note :C5, :half
          v.note :E5, :half, pan: :right
          v.note :G5, :half, pan: :center
        end
        voice :pad, plays: :sine do |v|
          v.pan :right
          v.note :A3, :half
          v.note :C4, :half, pan: :left
          v.note :E3, :half
        end
        voice :drum, plays: :noise do |v|
          v.pan(-0.7)
          v.note :C2, :half
          v.note :A5, :half, pan: :right
          v.note :C6, :half
        end
      end
      song :rise do
        tempo 450
        voice :lead do |v|
          v.volume 8
          v.pan :left
          v.note :A4, :whole, swell: :slow
          v.note :C5, :whole, swell: :slow, pan: :right
        end
      end
      sfx = sound_effects :sfx, { zap: zap }
      play_song :band
      n = 0
      game_loop do
        n += 1
        music_volume 50 if n == 8
        music_volume 100 if n == 20
        music_volume 25 if n == 34
        sfx.play :zap if n == 42
        music_volume 90 if n == 46
        play_song :rise if n == 60
        music_volume 30 if n == 70
        music_volume 100 if n == 82
        music_volume 45 if n == 104
        wait_vblank
      end
    end
  end

  private def timer_program(game)
    VBlank.game("PANS", consoles: %i[snes]) do
      sound_driver interrupts_per_second: RATE
      instance_eval(&game)
    end.program(console: :snes)
  end

  # Which speakers each voice is heard from, :left, :right or :both, nil for a voice at nought.
  private def sides(registers)
    VOLUMES.map do |at|
      left = registers.getbyte(at).positive?
      right = registers.getbyte(at + 1).positive?
      next :both if left && right

      left ? :left : (right ? :right : nil)
    end
  end

  def test_the_far_speaker_stays_at_nought_at_every_music_volume
    program = timer_program(band)
    assert SNES::Lowering::Sound.sound_program?(program)
    heard = [6, 12, 24, 38, 56].to_h { |frames| [frames, sides(run_of(program, frames: frames).dsp_registers)] }

    heard.each do |frames, (lead, _, pad, drum)|
      said = { lead: lead, pad: pad, drum: drum }
      assert said.values.none?(&:nil?), "a voice at nought at frame #{frames}: #{said}"
    end
    # A half note is sixteen frames: each voice's first note, its second, then its third.
    assert_equal %i[left right left], heard.fetch(6).values_at(0, 2, 3)
    assert_equal %i[left right left], heard.fetch(12).values_at(0, 2, 3)
    assert_equal %i[right left right], heard.fetch(24).values_at(0, 2, 3)
    assert_equal %i[both right left], heard.fetch(38).values_at(0, 2, 3)
  end

  def test_a_swelling_note_held_under_the_music_volume_stays_on_its_side
    program = timer_program(band)
    [68, 76, 90, 112].each do |frames|
      registers = run_of(program, frames: frames).dsp_registers
      assert_includes %i[left right], sides(registers).fetch(0), "at frame #{frames}"
    end
  end

  # Without a sound driver's timer the console's own player plays these, as it did before the sound
  # unit's program could.
  def test_a_game_that_names_no_timer_keeps_the_consoles_player
    game = band
    program = VBlank.game("PANS", consoles: %i[snes]) { instance_eval(&game) }.program(console: :snes)

    refute SNES::Lowering::Sound.sound_program?(program)
  end

  private def run_of(program, frames:) = SNES::CheckedRun.new.run(program, frames: frames)
end
