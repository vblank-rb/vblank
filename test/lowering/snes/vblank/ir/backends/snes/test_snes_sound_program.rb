# frozen_string_literal: true

require "test_helper"

# Songs played by the program on the Super Nintendo's sound unit (SNES::Runtime::SoundProgram), as
# the console's own games played theirs: the console's processor keeps the pass's requests and sends
# them with a mark at every vertical blank, and the SPC700 walks the songs from its own memory and
# writes the DSP itself (fullsnes, "SNES APU Main CPU Communication Port"). While that program is
# built up, a game plays on it only where it covers every sound the game makes
# (Lowering::Sound.sound_program?); any other keeps the console's player.
class TestSNESSoundProgram < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  KEY_ON = 0x4C

  # Two square parts, then a stop, a start again, and the song asked for every pass in between.
  TUNE = VBlank.game("TUNE", consoles: %i[gba snes]) do
    enable_sound
    song :tune do
      tempo 450
      voice(:lead) do
        note :A4, :quarter
        rest :quarter
        note :C5, :eighth
        note :E5, :eighth
      end
      voice(:bass) do
        duty :quarter
        volume 8
        note :A3, :half
        note :E3, :half
      end
    end
    n = 0
    game_loop do
      n += 1
      play_song :tune if n < 20
      stop_music if n == 20
      play_song :tune if n == 24
    end
  end

  # The log, and the DSP's registers after every pass, held to the interpreter's through the song,
  # its stop and its start again.
  def test_a_song_on_the_sound_program_agrees_with_the_interpreter
    run = SNES::CheckedRun.new.run(TUNE.program(console: :snes), frames: 50)

    assert_includes run.audio, [:stop_music]
    assert_operator run.audio.count { |entry| entry.first == :note }, :>=, 10
  end

  # The cartridge carries the sound program and no player of the console's own.
  def test_a_plain_song_game_is_built_on_the_sound_program
    runtime = SNES.new.build(TUNE.program(console: :snes)).built.runtime

    assert runtime.key?(SNES::Runtime::SoundProgram::MARKS)
    refute runtime.key?(SNES::Runtime::Music::PLAYING)
  end

  # A game with a beep is one the sound program does not cover yet: it keeps the console's player.
  def test_a_game_with_a_sound_it_does_not_cover_keeps_the_console_player
    beeping = VBlank.game("BEEPS", consoles: %i[gba snes]) do
      enable_sound
      song(:tune) { voice(:lead) { note :A4, :quarter } }
      game_loop do
        play_song :tune
        beep :high
      end
    end
    runtime = SNES.new.build(beeping.program(console: :snes)).built.runtime

    refute runtime.key?(SNES::Runtime::SoundProgram::MARKS)
    assert runtime.key?(SNES::Runtime::Music::PLAYING)
  end

  # The key-ons are the sound unit's own: the first note's, on voice 0, heard on the first pass's blank.
  def test_the_first_note_keys_its_voice_on
    run = SNES::HeadlessRun.new.run(TUNE.program(console: :snes), frames: 3)

    assert_equal 0b10, run.dsp_registers.getbyte(KEY_ON) # the bass, after the lead, as the log orders them
  end
end
