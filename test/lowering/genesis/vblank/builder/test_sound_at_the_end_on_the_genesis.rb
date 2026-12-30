# frozen_string_literal: true

require "test_helper"
require "sound_at_the_end_tests"
require "sound_at_the_end_checker_tests"

# The Genesis's cartridge of a game that asks for a sound and is over.
class TestSoundAtTheEndOnTheGenesis < Minitest::Test
  include SoundAtTheEnd
  include SoundAtTheEndChecker

  Genesis = VBlank::IR::Backends::Genesis

  def test_a_beep_left_in_the_drivers_queue_at_the_end_is_refused = assert_dropped_sound_refused(driver: true)

  def test_a_beep_logged_and_not_written_to_the_chip_is_refused = assert_unwritten_register_refused(driver: true)

  private def console = :genesis

  private def checked_run = Genesis::CheckedRun

  # Every chip read the run holds the cartridge to, told wrong where the game is over.
  private def cartridge_misreading_at_the_end
    Class.new(Genesis::CheckedRun) do
      private

      define_method(:chips_now) do
        psg, fm = super()
        state == Genesis::Runtime::Frame::HALTED ? [psg.map { |value| value ^ 1 }, fm] : [psg, fm]
      end
    end
  end

  # Forgets what waits in the queue of requests as soon as the game is over.
  private def cartridge_dropping_queue
    Class.new(Genesis::CheckedRun) do
      private

      define_method(:play_frame) do
        queued = Genesis::Runtime::Wakes::QUEUED
        write32(runtime_place(queued), half(runtime_place(queued) + 2)) if state == Genesis::Runtime::Frame::HALTED
        super()
      end
    end
  end

  private def cartridge_missing_writes
    Class.new(Genesis::CheckedRun) do
      define_method(:end_chip_read) do
        read = super()
        psg, fm = read&.chips
        read&.with(chips: [psg.map { |value| value ^ 1 }, fm])
      end
    end
  end
end
