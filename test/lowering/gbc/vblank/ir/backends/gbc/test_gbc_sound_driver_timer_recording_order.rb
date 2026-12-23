# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A game with rows bent by scroll_each_row, a tune on the sound driver's timer, a recording and a
# chime asked for again and again. The recording's timer is taken by its samples, so the driver's
# wakes come on the display's interrupt (Runtime::LineWakes), and a pass can span several frames.
# Each pass is held to the interpreter's picture and each entry of the sound log to its place
# (GBC::CheckedRun).
class TestGBCSoundDriverTimerRecordingOrder < Minitest::Test
  Game = SoundMomentsGame

  # The chime is asked for every +every+ passes. +driver+ is the sound driver's settings. +work+
  # loops of counting make a pass take several frames. With +stop_every+ the recording is played
  # and stopped again every that many passes, and otherwise played once, in pass 3.
  private def recording_game(every:, driver: {}, loop_it: true, work: 0, stop_every: nil)
    tune = Game.tune
    chime = Game.chime
    pcm = ([80] * 16 + [-80] * 16) * 40
    VBlank.game("RECORDING ORDER", consoles: %i[gbc]) do
      screen :tiled
      image :stripe, "." => :transparent, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      tiles :stripes, "#" => :stripe
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      sound_driver(**driver)
      enable_sound
      effects = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      hum = sample :hum, pcm: pcm
      water.scroll_each_row { |row| row & 7 }
      count = var(:count, 0)
      spin = var(:spin, 0)
      game_loop do
        music.play 0 if count == 1
        repeat(work) { spin += 1 }
        if stop_every
          hum.play(loop: loop_it) if count % stop_every == 2
          hum.stop if count % stop_every == stop_every - 1
        elsif count == 3
          hum.play(loop: loop_it)
        end
        effects.play :chime if count % every == 5 % every
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  private def played(program, frames:)
    run = VBlank::IR::Backends::GBC::CheckedRun.new
    run.run(program, frames: frames) # raises where the two part
    run
  end

  # One arrival as the emulator records it: +back+ is what is on top of the stack.
  private def arrival(place, sp:, cycle:, back: 0) = [place, 0, 0, 0, 0, sp, back, nil, cycle]

  # An interrupt taken just as the processor reaches an instruction has the emulator record that
  # instruction twice. Interrupts nest, so a second place can wait to be come back to before the
  # first is, and the call to play must still count once.
  def test_a_play_reached_twice_over_nested_interrupts_is_one_play
    rom = VBlank::IR::Backends::GBC::CheckedRun.new.build(recording_game(every: 37))
    log = VBlank::IR::Backends::GBC::SoundLog.new(rom.built)
    play = rom.built.code.fetch("rt_clip_play").address
    check = rom.built.code.fetch("rt_wake_check").address
    hardware = VBlank::Console::GBCHardware

    log.read([arrival(play, sp: 100, cycle: 1),
              arrival(hardware::TIMER_VECTOR, sp: 98, back: play, cycle: 2),
              arrival(check, sp: 80, cycle: 3),
              arrival(hardware::STAT_VECTOR, sp: 78, back: check, cycle: 4),
              arrival(check, sp: 80, cycle: 5),
              arrival(play, sp: 100, cycle: 6),
              arrival(play, sp: 100, cycle: 7)]) # a second call

    assert_equal [1, 7], log.recording_cycles
  end

  # The instruction an interrupt comes back to is the one it broke into, so their stacks match.
  # One that broke in at another depth is not waiting on the last arrival, and the next run of
  # that place at the last arrival's depth is a run of its own.
  def test_an_interrupt_at_another_depth_does_not_swallow_the_next_play
    rom = VBlank::IR::Backends::GBC::CheckedRun.new.build(recording_game(every: 37))
    log = VBlank::IR::Backends::GBC::SoundLog.new(rom.built)
    play = rom.built.code.fetch("rt_clip_play").address

    log.read([arrival(play, sp: 100, cycle: 1),
              arrival(VBlank::Console::GBCHardware::TIMER_VECTOR, sp: 60, back: play, cycle: 2),
              arrival(play, sp: 100, cycle: 3)])

    assert_equal [1, 3], log.recording_cycles
  end

  # An interrupt's own code can reach the place that was interrupted, deeper in the stack, and
  # that is a second run of it.
  def test_a_play_made_by_the_interrupt_that_broke_into_a_play_is_its_own
    rom = VBlank::IR::Backends::GBC::CheckedRun.new.build(recording_game(every: 37))
    log = VBlank::IR::Backends::GBC::SoundLog.new(rom.built)
    play = rom.built.code.fetch("rt_clip_play").address

    log.read([arrival(play, sp: 100, cycle: 1),
              arrival(VBlank::Console::GBCHardware::TIMER_VECTOR, sp: 98, back: play, cycle: 2),
              arrival(play, sp: 60, cycle: 3),
              arrival(play, sp: 100, cycle: 4)])

    assert_equal [1, 3], log.recording_cycles
  end
end
