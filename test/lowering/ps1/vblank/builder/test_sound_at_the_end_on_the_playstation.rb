# frozen_string_literal: true

require "test_helper"
require "sound_at_the_end_tests"
require "sound_at_the_end_checker_tests"

# The PlayStation's program of a game that asks for a sound and is over.
class TestSoundAtTheEndOnThePlayStation < Minitest::Test
  include SoundAtTheEnd
  include SoundAtTheEndChecker

  # The most frames the picture takes to come on.
  SETTING_UP_AT_MOST = 30

  PS1 = VBlank::IR::Backends::PS1

  def test_a_beep_left_in_the_queue_at_the_end_is_refused = assert_dropped_sound_refused(driver: false)

  def test_a_beep_left_in_the_drivers_queue_at_the_end_is_refused = assert_dropped_sound_refused(driver: true)

  def test_a_beep_logged_and_not_written_to_the_chip_is_refused = assert_unwritten_register_refused(driver: false)

  private def console = :ps1

  private def checked_run = PS1::CheckedRun

  # The last chip reads the run holds the program to, told wrong.
  private def cartridge_misreading_at_the_end
    Class.new(PS1::CheckedRun) do
      define_method(:spu_reads) do
        *earlier, (logged, registers) = super()
        earlier + [[logged, registers.transform_values { |value| value ^ 1 }]]
      end

      define_method(:end_chip_read) do
        read = super()
        read&.with(registers: read.registers.transform_values { |value| value ^ 1 })
      end
    end
  end

  # Forgets what waits in the queue of requests as soon as the game is over.
  private def cartridge_dropping_queue
    Class.new(PS1::CheckedRun) do
      private

      define_method(:play_frame) do
        write32(runtime_place(PS1::Runtime::SoundClock::QUEUED), 0) if state == PS1::Runtime::Frame::HALTED
        super()
      end
    end
  end

  private def cartridge_missing_writes
    Class.new(PS1::CheckedRun) do
      define_method(:end_chip_read) do
        read = super()
        read&.with(registers: read.registers.transform_values { |value| value ^ 1 })
      end
    end
  end

  # The game's first frame is the one the picture comes on in. What comes before it is setting up,
  # whose length changes by a frame when the program is a few instructions longer or shorter, and
  # then the picture and the sound come on a frame later together.
  private def frames_before_the_game(program)
    place = program.built.runtime.fetch(VBlank::IR::Backends::PS1::Runtime::Frame::DISPLAY_ON)
    VBlank::Diagnostics::Emulator.with_cartridge(program, file_name: "game.exe") do |core, _|
      SETTING_UP_AT_MOST.times.find do
        core.run_frame
        VBlank::Diagnostics::PS1Memory.read32(core, place) == 1
      end
    end
  end
end
