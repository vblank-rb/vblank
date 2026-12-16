# frozen_string_literal: true

require "test_helper"

# A song on all four sound-chip voices, and a sound effect of two one-tick notes on the first square voice
# asked for every four frames, a hundred times or more, under a sound driver that names its wake rate
# (`interrupts_per_second:`) and not `effects_take_voices_from_song:`. Each time the effect ends, the song
# takes the voice back, and the effect's notes are struck inside the frame by the line interrupt
# (Runtime::Strikes). The game must go on running, its picture the interpreter's on every pass.
#
# The interpreter is the answer key; the Genesis cartridge is checked against it after every pass
# (game_player), so a cartridge whose picture goes wrong, or that stops answering, fails here.
class TestSongTakingAVoiceBackFromAShortEffectOnTheGenesis < Minitest::Test
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note

  WAKES_PER_SECOND = 54_577 / 1000r
  # The effects tick at one rate below the driver's wakes
  # (Builder::Music#refuse_effect_faster_than_timer!), so the blip ticks one a second slower than
  # the driver wakes: still about one tick a wake.
  EFFECT_TICKS_PER_SECOND = WAKES_PER_SECOND - 1
  PLAYS = 110
  ASKED_EVERY = 4
  FRAMES = (PLAYS * ASKED_EVERY) + 20
  # The song's notes are one tick long, with three ticks of rest after each.
  NOTE_EVERY = 4
  SONG_TICKS = (FRAMES / 2) + 40

  # Four parts, one on each voice (two squares, the wave voice and the noise voice).
  private def song
    notes = lambda do |keys|
      (0...(SONG_TICKS / NOTE_EVERY)).map { |n| Note.new(at: n * NOTE_EVERY, key: keys[n % keys.size], length: 1) }
    end
    Score.new(tempo: WAKES_PER_SECOND * 60, ticks_per_beat: 1, length: SONG_TICKS, parts: [
                Part.new(notes: notes.call(%i[C4 E4 G4])),
                Part.new(notes: notes.call(%i[C3 E3 G3])),
                Part.new(plays: :wave, notes: notes.call(%i[C5 E5 G5])),
                Part.new(plays: :noise, notes: notes.call(%i[C4 C4 C4]))
              ])
  end

  private def blip
    Score.new(tempo: EFFECT_TICKS_PER_SECOND * 60, ticks_per_beat: 1, length: 2, plays_once: true,
              parts: [Part.new(notes: [Note.new(at: 0, key: :B3, length: 1), Note.new(at: 1, key: :B4, length: 1)])])
  end

  # A mark that moves along the top of the screen a pass at a time, so the picture changes every pass.
  private def game
    tunes = [song]
    effects = { blip: blip }
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    b.instance_eval do
      sound_driver interrupts_per_second: WAKES_PER_SECOND
      screen :bitmap
      clear_screen :black
      enable_sound
      music = songs :music, tunes
      list = sound_effects :sfx, effects
      count = var(:count, 0)
      game_loop do
        music.play 0 if count.zero?
        list.play :blip if (count % ASKED_EVERY).zero? && count.positive?
        fill_rect (count * 2) % 240, 0, 2, 4, :white
        count += 1
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  def test_the_game_goes_on_running_with_the_interpreters_picture_while_the_effect_plays_often
    player = game_player
    player.run(game, frames: FRAMES)

    assert_operator player[:count], :>=, FRAMES - 1
  end
end
