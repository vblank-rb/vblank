# frozen_string_literal: true

require "test_helper"
require "open3"
require "rbconfig"

# A machine made in one place and used in another: a Ractor, a thread, a Ruby fiber, the end of the
# process. A machine runs on a stack of its own, so a place that gets this wrong ends the whole process
# rather than raising. Each case therefore plays in a process of its own, and the process is asked how it
# ended.
class TestCoreThreads < Minitest::Test
  include HandMadeProgram

  COLOUR = 5

  # Nothing has asked which system this is when the Ractor starts, so a part of the gem that asks while
  # it plays raises there.
  def test_a_machine_is_made_and_played_inside_a_ractor
    assert_plays <<~RUBY
      played = Ractor.new(PROGRAM) do |program|
        core = RubyDOSEmulator::Core.new(program)
        20.times { core.run_frame }
        colour = core.chained_pixels.getbyte(0)
        core.destroy
        RubyDOSEmulator::DriveCache.clear
        colour
      end
      puts played.value
    RUBY
  end

  def test_a_machine_made_on_the_main_thread_is_played_and_shut_on_another
    assert_plays <<~RUBY
      core = RubyDOSEmulator::Core.new(PROGRAM)
      Thread.new do
        20.times { core.run_frame }
        puts core.chained_pixels.getbyte(0)
        core.destroy
      end.join
    RUBY
  end

  def test_a_machine_made_on_a_thread_is_played_on_the_main_one
    assert_plays <<~RUBY
      core = Thread.new { RubyDOSEmulator::Core.new(PROGRAM) }.value
      20.times { core.run_frame }
      puts core.chained_pixels.getbyte(0)
      core.destroy
    RUBY
  end

  # Ruby frees a machine nobody shut as the process ends, on its main thread.
  def test_a_machine_made_on_a_thread_and_never_shut_is_freed_as_the_process_ends
    assert_plays <<~RUBY
      core = Thread.new do
        made = RubyDOSEmulator::Core.new(PROGRAM)
        20.times { made.run_frame }
        made
      end.value
      puts core.chained_pixels.getbyte(0)
    RUBY
  end

  def test_a_machine_is_played_from_a_ruby_fiber_and_ruby_raises_there_and_after
    assert_plays <<~RUBY
      core = RubyDOSEmulator::Core.new(PROGRAM)
      raises = -> { begin; raise "after a frame"; rescue RuntimeError; end }
      fiber = Fiber.new do
        20.times { core.run_frame }
        raises.call
        Fiber.yield
        core.run_frame
        raises.call
      end
      fiber.resume
      core.run_frame
      raises.call
      fiber.resume
      puts core.chained_pixels.getbyte(0)
      core.destroy
    RUBY
  end

  private

  # Runs +script+ in a Ruby of its own, with the gem loaded and PROGRAM a program that fills the screen
  # with COLOUR; the process must end well and have written that colour.
  def assert_plays(script)
    written(fill_screen(COLOUR)) do |program|
      lib = File.expand_path("../lib", __dir__)
      source = "require 'ruby_dos_emulator'\nPROGRAM = ARGV.fetch(0).freeze\n#{script}"
      output, status = Open3.capture2e(RbConfig.ruby, "-I", lib, "-e", source, program)

      assert status.success?, "the process ended with #{status}:\n#{output.lines.last(20).join}"
      assert_equal COLOUR.to_s, output.lines.last.to_s.strip, output
    end
  end
end
