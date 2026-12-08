# frozen_string_literal: true

require "test_helper"

# SONGS AND EFFECTS KEPT AS ADLIB LOGS, played on the card in DOSBox (`adlib_song`, `adlib_effect`,
# Runtime::ChipLogs). DOS::CheckedRun holds the program's sound log to the interpreter's pass for pass, and the card's
# writes to the logs (DOS::ChipLogs); these tests also read WHEN each write reached the card and LISTEN to the pitch the card
# sounded, since a log and a count of writes can share a mistake. The logs are made up here: a held tone on channel 0.
class TestDOSAdlibLogs < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  # Channel 0 set to a plain sine at about 440 Hz: block 4, fnum 0x241. It holds for 300 ticks (30 frames at 70 a second
  # on 700 ticks a second, ten a frame), lets go, and the log ends 50 ticks after.
  SONG = [
    [0x20, 0x21, 0], [0x23, 0x21, 0], [0x40, 0x3f, 0], [0x43, 0x00, 0], [0x60, 0xf0, 0], [0x63, 0xf0, 0],
    [0x80, 0x0f, 0], [0x83, 0x0f, 0], [0xa0, 0x41, 0], [0xb0, 0x32, 300], [0xb0, 0x12, 50]
  ].freeze

  private def program_of(&game) = VBlank.game("DOSGAME", consoles: %i[dos], &game).program(console: :dos)

  private def played(program, frames)
    run = DOS::CheckedRun.new
    run.run(program, frames: frames)
    run
  end

  # A game that plays the song on its third pass.
  private def singing(loop: false)
    program_of do
      screen :bitmap
      enable_sound
      tune = adlib_song :tune, writes: SONG, ticks_per_second: 700
      pass = var :pass, 0
      game_loop do
        pass += 1
        tune.play(loop: loop) if pass == 3
      end
    end
  end

  # What the card was sent from the song's first write on: the chip's own set-up, which switching the sound on writes, comes first.
  private def card_writes(run)
    writes = run.opl_writes.map { |_, register, value| [register, value] }
    writes.drop(writes.index([0x20, 0x21]))
  end

  def test_a_song_sends_its_writes_to_the_card_in_order
    run = played(singing, 60)

    assert_equal SONG.map { |register, value, _| [register, value] }, card_writes(run).first(SONG.size)
  end

  def test_a_song_holds_its_wait_in_ticks_not_frames
    program = singing
    run = played(program, 60)
    screen = DOS::Screen.of(program)
    frames_a_second = screen.cycles_a_second.fdiv(screen.cycles_a_frame)
    start = run.opl_writes.find { |_, register, value| register == 0xb0 && value == 0x32 }.first
    let_go = run.opl_writes.find { |_, register, value| register == 0xb0 && value == 0x12 }.first

    # 300 ticks at 700 a second is 30 frames at 70 a second (25 at 60), give or take the frame it starts in.
    assert_in_delta 300.0 / 700 * frames_a_second, let_go - start, 2
  end

  # A pass of busy work that spans several frames: the card is still sent each write when its tick falls due, from the timer's
  # interrupt, and not together at the pass end (which would put writes more frames from their ticks than the checker allows).
  def test_a_slow_pass_does_not_delay_the_writes
    program = program_of do
      screen :bitmap
      enable_sound
      tune = adlib_song :tune, writes: SONG, ticks_per_second: 700
      pass = var :pass, 0
      work = var :work, 0
      game_loop do
        pass += 1
        tune.play if pass == 2
        repeat(200_000) { work += 1 }
      end
    end
    run = played(program, 10)
    frames = run.opl_writes.select { |_, register, _| register == 0xb0 }.map(&:first).uniq

    assert_operator frames.size, :>, 1, "the song writes were sent in more than one frame"
  end

  def test_the_card_sounds_the_pitch_the_log_names
    run = played(singing, 40)
    hertz = 0x241 * 49_716 * (2.0**(4 - 20))

    assert_in_delta hertz, run.pitch_each_frame[12..30].compact.sum / run.pitch_each_frame[12..30].compact.size.to_f, 8
  end

  def test_a_song_that_loops_starts_its_writes_again
    run = played(singing(loop: true), 100)

    assert_operator card_writes(run).each_cons(2).count { |pair| pair == [[0xa0, 0x41], [0xb0, 0x32]] }, :>=, 2
    assert_operator run.audio.count { |entry| entry == [:sample, :tune] }, :>=, 2
  end

  def test_a_song_that_is_stopped_lets_go
    program = program_of do
      screen :bitmap
      enable_sound
      tune = adlib_song :tune, writes: SONG, ticks_per_second: 700
      pass = var :pass, 0
      game_loop do
        pass += 1
        tune.play(loop: true) if pass == 3
        tune.stop if pass == 10
      end
    end
    run = played(program, 30)

    assert_equal((0xb0..0xb8).map { |register| [register, 0] }, card_writes(run).last(9))
    assert_empty run.active_samples
  end

  # The effect: one voice, set up once, then a pitch for each tick at 140 a second (two a frame at 70), and a 0 to let go.
  INSTRUMENT = {
    modulator: { character: 0x21, level: 0x3f, attack: 0xf0, sustain: 0x0f, wave: 0 },
    carrier: { character: 0x21, level: 0x00, attack: 0xf0, sustain: 0x0f, wave: 0 }
  }.freeze
  PITCHES = ([0x41] * 100 + [0]).freeze

  # A song that holds a note on channel 0 and moves its pitch 400 ticks in, and a game that plays it on pass 3 and a long
  # effect on pass 8.
  private def effect_over_song
    song = [*SONG.first(8), [0xa0, 0x41, 0], [0xb0, 0x32, 400], [0xa0, 0x80, 0], [0xb0, 0x32, 100]]
    program_of do
      screen :bitmap
      enable_sound
      tune = adlib_song :tune, writes: song, ticks_per_second: 700
      ping = adlib_effect :ping, instrument: INSTRUMENT, block: 5, pitches: PITCHES, ticks_per_second: 140
      pass = var :pass, 0
      game_loop do
        pass += 1
        tune.play if pass == 3
        ping.play if pass == 8
      end
    end
  end

  def test_an_effect_sends_its_instrument_then_a_pitch_a_tick
    program = program_of do
      screen :bitmap
      enable_sound
      ping = adlib_effect :ping, instrument: INSTRUMENT, block: 5, pitches: [0x41, 0x44, 0x48, 0], ticks_per_second: 140
      pass = var :pass, 0
      game_loop do
        pass += 1
        ping.play if pass == 3
      end
    end
    run = played(program, 10)
    writes = card_writes(run)
    pitches = writes.each_cons(2).select { |_, key| key == [0xb0, 0x34] }.map { |pitch, _| pitch }

    assert_equal [0x20, 0x21], writes.first
    assert_equal [[0xa0, 0x41], [0xa0, 0x44], [0xa0, 0x48]], pitches
  end

  def test_an_effect_over_a_song_takes_channel_0_and_gives_it_back
    run = played(effect_over_song, 90)
    writes = card_writes(run)
    effect_from = writes.index([0xb0, 0x34])
    effect_to = writes.each_index.find { |at| at > effect_from && writes[at] == [0xb0, 0x00] }
    moved = writes.each_index.select { |at| writes[at] == [0xa0, 0x80] }

    assert_equal 1, moved.size, "the song's pitch move reaches the card once, and not while the effect has the channel"
    assert_operator moved.first, :>, effect_to
    assert_operator moved.first, :<=, effect_to + 13, "as channel 0 is given back"
    assert_includes writes[effect_to..], [0x20, 0x21], "with the song's own settings of the voice"
    assert_empty run.active_samples
  end

  # A beep or a note song also uses the card's channel 0, so the two would take it from each other in turn.
  def test_a_log_beside_a_beep_is_refused_in_plain_words
    program = program_of do
      screen :bitmap
      enable_sound
      tune = adlib_song :tune, writes: SONG, ticks_per_second: 700
      game_loop do
        tune.play if pressed(:a)
        beep 440 if pressed(:b)
      end
    end

    error = assert_raises(DOS::Lowering::NotMadeYet) { DOS::CheckedRun.new.run(program, frames: 5) }
    assert_match(/beep/, error.message)
  end
end
