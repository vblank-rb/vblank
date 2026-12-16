# frozen_string_literal: true

require "test_helper"

# An Advance game whose sound driver names a timer, and which holds every hardware timer for
# itself and its recordings, takes the driver's wakes from the display's line match instead
# (IR::Backends::GBA::DriverLineClock). Each effect's first write to the sound chip is timed on
# the running cartridge and held to the moment of the wake that starts it on the interpreter.
class TestGBASoundDriverLineMatch < Minitest::Test
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note
  Console = VBlank::Console::ADVANCE
  FRAME = Console.cycles_a_frame
  LINE = Console.cycles_a_line

  ASKED_ON = Array.new(60) { |at| 20 + (at * 13) }.freeze
  FRAMES = 810

  private def game(timers:, wakes: 90, recording: false, bends: false, sprite: false)
    hit = Score.new(tempo: 75, ticks_per_beat: 48, length: 4, plays_once: true,
                    parts: [Part.new(notes: [Note.new(at: 0, key: :A5, length: 2)])])
    asked_on = ASKED_ON
    VBlank.build("GBALINE", console: :gba, out: nil, err: nil) do
      screen bends || sprite ? :tiled : :bitmap
      enable_sound
      sound_driver interrupts_per_second: wakes
      sfx = sound_effects :sfx, { hit: hit }
      timers.times { |at| timer :"clock#{at}", per_second: 10 + at }
      hum = sample :hum, pcm: [90, -90] * 2000, rate: 8000 if recording
      image(:wall, "#" => :red) { "########\n" * 8 } if bends || sprite
      ship = sprite(:wall, at: [40, 40]) if sprite
      if bends
        tiles :stone, "#" => :wall
        sea = background :sea, tiles: :stone, map: Array.new(4) { "#" * 8 }
        sea.scroll_each_row { |row| row & 7 }
      end
      count = var(:count, 0)
      game_loop do
        hum.play(loop: true) if recording && count == 1
        asked_on.each { |pass| sfx.play :hit if count == pass }
        ship.x = count & 127 if sprite
        count.store! count + 1
      end
    end
  end

  # The moment of the wake that starts each effect, in cycles from the start of pass 0.
  private def wakes_due(built)
    player = VBlank::IR::Backends::Reference.new.run(built.source_program, frames: FRAMES)
    player.timed_audio.select { |timed| timed.entry[0] == :sound_effect }.map(&:moment)
  end

  # The cycle each effect first sets its voice on the cartridge, counted from a blank.
  private def voice_set_at(built)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "line.gba")
      built.write(path)
      set = ->(core) { (core.bus_read16(VBlank::Console::Hardware::REG_SOUND1CNT_H) >> 12).positive? }
      frames = frames_voice_is_set_in(path, set)
      core = RubyGBAEmulator::Core.new(path)
      done = 0
      core.run_frame
      blank = core.global_time % FRAME
      done += 1
      frames.map do |frame|
        (frame - 1 - done).times { core.run_frame }
        core.step until set.call(core)
        at = core.global_time - blank
        core.run_frame
        done = frame
        at
      end
    ensure
      core&.destroy
    end
  end

  private def frames_voice_is_set_in(path, set)
    core = RubyGBAEmulator::Core.new(path)
    was = false
    (1..FRAMES).select do
      core.run_frame
      now = set.call(core)
      started = now && !was
      was = now
      started
    end
  ensure
    core&.destroy
  end

  # How many cycles after its wake's moment each effect reached the chip. The cartridge and the
  # interpreter count frames from different places, so the whole frames between them are taken
  # from the first effect, and must be the same for every other.
  private def latencies(built)
    due = wakes_due(built)
    heard = voice_set_at(built)

    assert_equal ASKED_ON.size, due.size
    assert_equal ASKED_ON.size, heard.size, "each ask starts the effect once"
    offset = ((heard.first - due.first) / FRAME).floor * FRAME
    heard.zip(due).map { |at, moment| (at - offset - moment).to_f }
  end

  # A wake is taken at the first line that starts at or after its moment, so it waits under a
  # line for that, and then the interrupt is answered and the wake picks up and plays the effect,
  # which is under three lines more.
  def test_with_every_timer_the_games_each_wake_plays_on_the_line_after_its_moment
    late = latencies(game(timers: 4))

    assert_operator late.min, :>=, 0, "no note before its wake: #{late.map(&:round)}"
    assert_operator late.max, :<=, 4 * LINE, "none past its line and its work: #{late.map(&:round)}"
  end

  def test_the_wakes_keep_their_lines_beside_a_background_bent_row_by_row
    late = latencies(game(timers: 4, bends: true))

    assert_operator late.min, :>=, 0, "no note before its wake: #{late.map(&:round)}"
    assert_operator late.max, :<=, 4 * LINE, "none past its line and its work: #{late.map(&:round)}"
  end

  # The mix of a recording is built from the same line match, at the top of the picture, and an
  # interrupt holds the others off: a wake that comes due while it runs is played as it ends. One
  # recording at this rate mixes in under three lines.
  def test_a_wake_shares_the_line_match_with_the_mix_of_a_recording
    late = latencies(game(timers: 2, recording: true))

    assert_operator late.min, :>=, 0, "no note before its wake: #{late.map(&:round)}"
    assert_operator late.max, :<=, 6 * LINE, "none past its line, a mix and its work: #{late.map(&:round)}"
  end

  # With sprites the mix also waits for the game's writes from the blank to end.
  def test_a_wake_shares_the_line_match_with_a_mix_that_waits_for_the_sprites
    late = latencies(game(timers: 2, recording: true, sprite: true))

    assert_operator late.min, :>=, 0, "no note before its wake: #{late.map(&:round)}"
    assert_operator late.max, :<=, 6 * LINE, "none past its line, a mix and its work: #{late.map(&:round)}"
  end

  def test_the_recording_is_mixed_every_frame_beside_the_wakes
    built = game(timers: 2, recording: true)
    console = VBlank::Diagnostics::Verifier.new(built, frames: 120)
    quiet = console.audio_energy_by_frame[10..].count { |energy| energy < 1_000_000 }

    assert_equal 0, quiet, "a looping recording sounds on every frame"
  ensure
    console&.close
  end
end
