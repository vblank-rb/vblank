# frozen_string_literal: true

require "test_helper"
require "stringio"

# How long after its wake's Timer B overflow the Z80's song player makes each write that starts a
# note or sets a PSG voice's loudness (Z80WakeOrder#key_write_lateness), on the emulator's clock.
class TestGenesisZ80KeyWriteLateness < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score

  # The latest any such write of the song below was made after its overflow, measured in Genesis
  # Plus GX on this build (the song's 127 key writes over 120 frames): the player's own cost, held
  # so a change that makes a write later than it is today fails, even while it is under what the
  # retail driver takes. A write made before the timer's reload and the log entries is what keeps
  # it this low: the song's writes are the first thing a wake does after taking its requests.
  OUR_LATEST_PSG_VOLUME_CYCLES = 114_894

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def three_part_song
    Score.new(tempo: [[0, 60], [4, 120]], ticks_per_beat: 24, length: 8, loop_from: 2,
              parts: [Score::Part.new(notes: [note(0, :C4, 2), note(4, :E4, 1, volume: 7)]),
                      Score::Part.new(notes: [note(1, :G4, 3), note(5, :G4, 1, volume: 7), note(6, :A4, 1)]),
                      Score::Part.new(plays: :noise, decay: :none, notes: [note(1, :A5), note(3, :A5, 1, volume: 9)])])
  end

  # The key writes of the song played for 120 frames, as Z80WakeOrder::KeyWrite.
  private def key_writes
    score = three_part_song
    game = VBlank.game("Z80 LATE", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: 50
      tunes = songs :music, [score]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        count += 1
        wait_vblank
      end
    end
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(game.program(console: :genesis), frames: 120) }
    log = run.z80_log
    order = Genesis::Z80WakeOrder.new(moments: [], overflows: log.overflows, arrivals: [], blanks: [])
    order.key_write_lateness(run.sound_clock.sound_writes, starts: log.arrivals.first.cycle)
  end

  def test_the_songs_key_writes_are_no_later_after_their_overflow_than_today
    writes = key_writes

    assert_operator writes.size, :>=, 100
    assert_equal [:psg_volume], writes.map(&:kind).uniq
    assert_operator writes.map(&:late_by).max, :<=, OUR_LATEST_PSG_VOLUME_CYCLES
  end

  # No slack: the latest write is at the bound, so a bound one cycle lower would refuse it.
  def test_the_bound_is_the_latest_write_with_no_slack
    assert_equal OUR_LATEST_PSG_VOLUME_CYCLES, key_writes.map(&:late_by).max
  end
end
