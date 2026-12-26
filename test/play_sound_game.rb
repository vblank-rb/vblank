# frozen_string_literal: true

require "vblank"

# Small games for the tests of `assert_played` and `refute_played` (VBlank::Testing::Play): every
# kind of sound a game can name, and each way a sound asked for is not heard.
module PlaySoundGame
  # A long note on the square voice, which +priority+ decides who keeps.
  def self.effect(priority)
    score = VBlank::Audio::Score
    score.new(priority: priority,
              parts: [score::Part.new(volume: 12, notes: [score::Note.new(at: 0, key: :C5, length: 40)])])
  end

  CROWN = Ractor.make_shareable(effect(60))
  PUT = Ractor.make_shareable(effect(20))

  # A: a named beep. B: a beep by its pitch. L: the crown effect. R: a quieter effect the crown
  # keeps the voice from. Up: a recording. Down: two beeps at once. Start: the tune. Select: another
  # list's sound of the same key.
  BOARD = VBlank.game("BOARD", consoles: %i[gba]) do
    define_sound :pick, frequency: 660
    song(:tune) { note :C4, :whole }
    sfx = sound_effects :sfx, { crown: PlaySoundGame::CROWN, put: PlaySoundGame::PUT }
    menu_sounds = sound_effects :menu_sounds, { put: PlaySoundGame::PUT }
    clack = sample :clack, pcm: [100] * 400, rate: 8000
    game_loop do
      beep :pick if pressed(:a)
      beep 880 if pressed(:b)
      sfx.play :crown if pressed(:l)
      sfx.play :put if pressed(:r)
      clack.play if pressed(:up)
      if pressed(:down)
        beep :pick
        beep 300
      end
      play_song :tune if pressed(:start)
      menu_sounds.play :put if pressed(:select)
    end
  end

  # Left: a hiss by name. Right: every voice of the mixer taken, then one more recording. Down: a
  # tone on the wave voice.
  VOICES = VBlank.game("VOICES", consoles: %i[gba]) do
    hum = sample :hum, pcm: [100] * 4000, rate: 8000
    door = sample :door, pcm: [50] * 400, rate: 8000
    game_loop do
      noise :explosion if pressed(:left)
      if pressed(:right)
        32.times { hum.play(loop: true) }
        door.play
      end
      wave :triangle, 440 if pressed(:down)
    end
  end

  # The same sounds on the sound driver's own timer.
  DRIVEN = VBlank.game("DRIVEN", consoles: %i[gba]) do
    sound_driver
    define_sound :pick, frequency: 660
    song(:tune) { note :C4, :whole }
    sfx = sound_effects :sfx, { crown: PlaySoundGame::CROWN, put: PlaySoundGame::PUT }
    game_loop do
      beep :pick if pressed(:a)
      play_song :tune if pressed(:start)
      sfx.play :crown if pressed(:l)
      sfx.play :put if pressed(:r)
    end
  end

  # A: a tune started with the music turned all the way down. B: the same tune started aloud.
  MUTED = VBlank.game("MUTED", consoles: %i[gba]) do
    song(:tune) { note :C4, :whole }
    game_loop do
      if pressed(:a)
        music_volume 0
        play_song :tune
      end
      if pressed(:b)
        music_volume 100
        stop_music
        play_song :tune
      end
    end
  end

  # A square voice for each of two parts, the second on the voice a `beep` plays on.
  def self.chord
    score = VBlank::Audio::Score
    notes = [score::Note.new(at: 0, key: :C5, length: 40)]
    score.new(priority: 40, parts: [score::Part.new(volume: 12, notes: notes), score::Part.new(volume: 12, notes: notes)])
  end

  CHORD = Ractor.make_shareable(chord)

  # Each way a sound is stopped at once. A: a recording played and stopped in one pass. B: played,
  # and Right stops it on a later pass. Up: a beep, and an effect that takes its voice in the same
  # moment. Down: a tone on the wave voice stopped in the same pass.
  CUT = VBlank.game("CUT", consoles: %i[gba]) do
    define_sound :pick, frequency: 660
    sfx = sound_effects :sfx, { chord: PlaySoundGame::CHORD }
    clack = sample :clack, pcm: [100] * 400, rate: 8000
    game_loop do
      if pressed(:a)
        clack.play
        clack.stop
      end
      clack.play if pressed(:b)
      clack.stop if pressed(:right)
      if pressed(:up)
        beep :pick
        sfx.play :chord
      end
      if pressed(:down)
        wave :triangle, 440
        stop_wave
      end
    end
  end

    # Sounds at no volume. A: a beep. B: a hiss. Up: a tone on the wave voice. Down: the same beep
    # aloud. Start: a tune that rests before its first note.
  HUSH = VBlank.game("HUSH", consoles: %i[gba]) do
    define_sound :pick, frequency: 660
    song(:late) do
      rest :whole
      note :C4, :whole
    end
    game_loop do
      beep :pick, volume: 0 if pressed(:a)
      noise :explosion, volume: 0 if pressed(:b)
      wave :triangle, 440, volume: :mute if pressed(:up)
      beep :pick if pressed(:down)
      play_song :late if pressed(:start)
    end
  end

  # Sound effects of one group, which plays one at a time: the more important one keeps it.
  def self.grouped(priority)
    score = VBlank::Audio::Score
    part = score::Part.new(volume: 12, notes: [score::Note.new(at: 0, key: :C5, length: 40)])
    score.new(priority: priority, group: :voice, parts: [part])
  end

  SHOUT = Ractor.make_shareable(grouped(60))
  CHAT = Ractor.make_shareable(grouped(20))

  # A: the shout. B: the chat. Up: the chat and the shout in one pass.
  GROUPS = VBlank.game("GROUPS", consoles: %i[gba]) do
    sfx = sound_effects :sfx, { shout: PlaySoundGame::SHOUT, chat: PlaySoundGame::CHAT }
    game_loop do
      sfx.play :shout if pressed(:a)
      sfx.play :chat if pressed(:b)
      if pressed(:up)
        sfx.play :chat
        sfx.play :shout
      end
    end
  end

  def self.knock
    score = VBlank::Audio::Score
    note = score::Note.new(at: 0, key: :C4, length: 4)
    score.new(priority: 40, parts: [score::Part.new(plays: :tap, volume: 12, notes: [note])])
  end

  KNOCK = Ractor.make_shareable(knock)

  # Up: every voice of the mixer but one is taken by a sound that loops. Down: an effect, and on
  # the next pass a recording, in the frame the effect's recorded note strikes: the note takes the
  # recording's voice before it sounds. Left: the recording alone, and Right: the effect on a
  # later pass, which cuts it off.
  TAKEN = VBlank.game("TAKEN", consoles: %i[gba]) do
    hum = sample :hum, pcm: [100] * 40_000, rate: 8000
    door = sample :door, pcm: [50] * 40_000, rate: 8000
    sample :tap, pcm: [100] * 400, rate: 8000
    sfx = sound_effects :sfx, { knock: PlaySoundGame::KNOCK }
    door_next = 0
    game_loop do
      15.times { hum.play(loop: true) } if pressed(:up)
      door.play if door_next == 1
      door_next = 0
      if pressed(:down)
        sfx.play :knock
        door_next = 1
      end
      door.play if pressed(:left)
      sfx.play :knock if pressed(:right)
    end
  end

  # No sound at all.
  QUIET = VBlank.game("QUIET", consoles: %i[gba]) do
    game_loop {}
  end
end
