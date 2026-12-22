# frozen_string_literal: true

# A sound driver that wakes once a frame wakes on the vertical blank, the same moment a pass ends.
# The wake on that blank hears what the pass ending there asked for, as a driver run from the
# blank's interrupt does (GBATEK, "LCD I/O Interrupts and Status"). So a sound asked for on the
# first pass is heard in the frame the once-a-frame path, with no sound driver, hears it in.
#
# Not played by the Super Nintendo: its sound unit's timers run off a clock of their own, and no
# rate they can make wakes on the blank (Console::Description#sound_clock_ratio).
module WakeOnTheBlankTests
  private def probe_program(driver:)
    note = VBlank::Audio::Score::Note.new(at: 0, key: :C4, length: 6)
    score = VBlank::Audio::Score.new(tempo: 90, parts: [VBlank::Audio::Score::Part.new(notes: [note])],
                                     plays_once: true)
    console = VBlank::Console.described(VBlank::Testing.console)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: VBlank::Testing.console))
    builder.instance_eval do
      screen :bitmap
      sound_driver interrupts_per_second: Rational(console.cycles_a_second, console.cycles_a_frame) if driver
      enable_sound
      effects = sound_effects :sfx, { chime: score }
      asked = var(:asked, 0)
      game_loop do
        effects.play :chime if asked == 0
        asked = 1
      end
    end
    builder.finalize_program
    builder.program
  end

  # The frame the note of #probe_program is first heard on.
  private def probe_frame(driver:)
    player = game_player
    heard = nil
    logged = 0
    player.each_vblank do |frame|
      noted = player.audio.drop(logged).any? { |entry| entry[0] == :note }
      logged = player.audio.size
      heard ||= frame if noted
    end
    player.run(probe_program(driver: driver), frames: 12)
    heard or raise "the note of the probe was never heard"
  end

  def test_the_wake_on_the_blank_hears_what_the_pass_ending_there_asked_for
    assert_equal probe_frame(driver: false), probe_frame(driver: true)
  end
end
