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

  # Every way a stream goes, held to the interpreter: a note past the pitch table's first rows, a
  # wait of more than a byte, a part with nothing after the loop frame, and a part going back to its
  # loop with the wait from the song's end folded in, twice round. The DSP is held to the log at the
  # end of every pass, which a sound unit that had not finished its wake would have left unchecked.
  def test_a_song_through_every_kind_of_event_agrees_with_the_interpreter
    program = long_song.program(console: :snes)
    run = SNES::CheckedRun.new.run(program, frames: 370)

    assert_operator SNES::CompactSongs.of(program).rows.size, :>, SNES::CompactSongs::ROW_LIMIT
    assert_operator run.audio.count { |entry| entry.first == :note }, :>=, 230
    assert_equal 371, run.dsp_reads.size # each pass and the end
  end

  # A stop, more than 256 frames with no song, and a sound the console logs in that silence: the
  # program's entries after it are told from the console's by their whole wake.
  def test_a_console_entry_in_a_long_silence_keeps_its_place
    run = SNES::CheckedRun.new.run(song_after_a_long_silence, frames: 310)

    enabled = run.audio.rindex { |entry| entry.first == :enabled }

    assert_equal 2, run.audio.count { |entry| entry.first == :enabled }
    assert_operator run.audio.rindex { |entry| entry.first == :note }, :>, enabled
  end

  # The program's counts are 16 bits, and read on past 65,535 as the whole counts they stand for.
  def test_a_sixteen_bit_count_reads_on_past_its_wrap
    count = SNES::HeadlessRun::SixteenBitCount

    assert_equal 65_538, count.forward(65_535, 2)
    assert_equal 65_535, count.forward(65_535, 0xFFFF)
    assert_equal 65_539, count.nearest(65_538, 3)
    assert_equal 65_534, count.nearest(65_538, 0xFFFE)
    assert_equal 131_071, count.nearest(131_074, 0xFFFF)
  end

  # A song setting left false is one not set: the game still plays on the sound program.
  def test_a_song_setting_left_false_keeps_the_sound_program
    song = VBlank::IR::Nodes.build(:song, name: :tune, voices: [VBlank::Audio::Music::Part.new(events: [[0, 440]], duty: :half, volume: 12)],
                                          total_frames: 8, keeps_voices: false, cuts_own_notes: false)

    assert SNES::Lowering::Sound.plain_square_song?(song)
  end

  private

  # Every kind of event a square part's stream has (CompactSongs, "The layout"). The held part's
  # first note waits 257 frames, and it has nothing after the loop frame. The running part plays
  # 230 pitches, more than the pitch table's short rows, a frame each, then two notes from the loop.
  def long_song
    VBlank.game("LONGSONG", consoles: %i[gba snes]) do
      enable_sound
      song :long do
        tempo 56 # a whole note of 257 frames, a quarter of 64
        voice(:held) do
          note :A4, :whole
          note :C5, :quarter
        end
        tempo 900 # a sixteenth a frame
        voice(:run) do
          duty :quarter
          230.times { |i| note 300 + i, :sixteenth }
          4.times { rest :whole }
          rest :quarter
          rest :eighth
          loop_from_here # frame 300
          note :E5, :quarter
          note :G5, :quarter
        end
      end
      game_loop { play_song :long }
    end
  end

  # A song stopped on pass 6 and started again after pass 300, and an entry the console logs itself
  # on pass 200. The tree is built by hand, since the DSL turns the sound on once and enable_sound is
  # the only entry the console logs itself in a game on the sound program today.
  def song_after_a_long_silence
    build = VBlank::IR::Build
    n = build.var_ref(:n)
    tune = build.song(:tune, voices: [VBlank::Audio::Music::Part.new(events: [[0, 440], [8, 523]], duty: :half, volume: 12)],
                             total_frames: 16)
    build.program(
      build.enable_sound, tune, build.set(:n, 0),
      build.loop_(
        build.add(:n, 1),
        build.if_(build.binop(:<, n, 6), build.play_song(:tune)),
        build.if_(build.binop(:==, n, 6), build.stop_music),
        build.if_(build.binop(:==, n, 200), build.enable_sound),
        build.if_(build.binop(:>, n, 300), build.play_song(:tune)),
        build.wait_vblank
      ),
      console: :snes
    )
  end
end
