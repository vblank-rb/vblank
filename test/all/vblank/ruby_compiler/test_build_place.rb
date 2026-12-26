# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"
require "vblank/live"

# Where a build is in the game's own code (RubyCompiler::BuildPlace), for a window or a terminal
# that waits on it: the file and method of setup's Ruby, or of the per-frame code the build is
# reading, and which time through the game it is on. Only files under the game's folder are named.
class TestBuildPlace < Minitest::Test
  # A game file is loaded from disk, and `load` only works on the main Ractor.
  runs_on_the_main_ractor!

  BuildPlace = VBlank::RubyCompiler::BuildPlace

  # A progress that keeps each detail it is told.
  class HeardDetails < VBlank::Messages::Progress
    attr_reader :details

    def initialize
      super
      @details = []
    end

    def show_detail(text)
      @details << text.to_s
      nil
    end
  end

  GAME = <<~RUBY
    require_relative "parts/table"
    require_relative "parts/computer"

    VBlank.game "PLACES", consoles: %i[gba] do
      screen :bitmap
      Table.new.set_up(self)
      computer = Computer.new(self)
      game_loop { computer.search }
    end
  RUBY

  TABLE = <<~RUBY
    class Table
      def set_up(game) = game.pixel(1, 1, :red)
    end
  RUBY

  # The count it keeps is read before the line that writes it, so the game is read a second time.
  COMPUTER = <<~RUBY
    class Computer
      def initialize(game)
        @game = game
        @count = 0
      end

      def search
        @game.pixel(@count, 0, :white)
        @count += 1
      end
    end
  RUBY

  def test_it_names_the_file_and_method_of_setup_and_of_the_code_being_read
    places = places_noted_by(GAME, "parts/table.rb" => TABLE, "parts/computer.rb" => COMPUTER)

    assert_equal "At set_up in parts/table.rb", places.first
    assert_includes places, "At search in parts/computer.rb"
    assert_includes places, "2nd time, at search in parts/computer.rb"
  end

  # The reporting thread tells the progress where the calling thread is, and clears it at the end.
  # What an earlier build on the thread had counted is not this one's.
  def test_reporting_tells_the_progress_where_the_build_is
    Dir.mktmpdir do |folder|
      File.write(File.join(folder, "waiting.rb"), <<~RUBY)
        module BuildPlaceWaiting
          def self.wait_here(progress)
            give_up = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30 # only catches a hang
            sleep 0.01 while progress.details.empty? && Process.clock_gettime(Process::CLOCK_MONOTONIC) < give_up
          end
        end
      RUBY
      load File.join(folder, "waiting.rb"), loaded = Module.new # its constant goes with this test
      progress = HeardDetails.new
      BuildPlace.note_reading(3) # left by an earlier build

      BuildPlace.reporting(progress, folder, seconds: 0.01) { loaded::BuildPlaceWaiting.wait_here(progress) }

      assert_equal "At wait_here in waiting.rb", progress.details.first
      assert_equal "", progress.details.last
    end
  end

  # What the reporting thread reads to name a place is no input of the build, nor is anything read
  # by the progress it tells.
  def test_reporting_records_nothing_as_read_by_the_build
    Dir.mktmpdir do |folder|
      File.write(File.join(folder, "waiting.rb"), <<~RUBY)
        module BuildPlaceWaiting
          def self.wait_here(progress)
            give_up = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30 # only catches a hang
            sleep 0.01 while progress.details.empty? && Process.clock_gettime(Process::CLOCK_MONOTONIC) < give_up
          end
        end
      RUBY
      load File.join(folder, "waiting.rb"), loaded = Module.new # its constant goes with this test
      progress = HeardDetails.new

      inputs = VBlank::Live::BuildInputs.recording do
        BuildPlace.reporting(progress, folder, seconds: 0.01) { loaded::BuildPlaceWaiting.wait_here(progress) }
      end

      refute_empty progress.details
      assert_empty inputs.paths
    end
  end

  # The build of a game reports it: here its setup waits until the progress has heard a place.
  def test_a_build_tells_its_progress_where_it_is
    progress = HeardDetails.new
    Ractor.current[:build_place_progress] = progress
    Dir.mktmpdir do |folder|
      file = File.join(folder, "slow.rb")
      File.write(file, <<~RUBY)
        VBlank.game "SLOW", consoles: %i[gba] do
          screen :bitmap
          heard = Ractor.current[:build_place_progress]
          give_up = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30 # only catches a hang
          sleep 0.01 while heard.details.empty? && Process.clock_gettime(Process::CLOCK_MONOTONIC) < give_up
          game_loop { clear_screen :blue }
        end
      RUBY
      VBlank::Live::BuildHelper.load_game(file).checked_program(err: StringIO.new, progress: progress, console: :gba)
    end

    assert_equal "At slow.rb", progress.details.first
  ensure
    Ractor.current[:build_place_progress] = nil
  end

  # Where the build is each time the game paints a pixel, as setup runs and as the code of each
  # pass is read. The pixel is watched with a TracePoint, which changes no method.
  private def places_noted_by(game, parts)
    Dir.mktmpdir do |folder|
      Dir.mkdir(File.join(folder, "parts"))
      parts.each { |name, source| File.write(File.join(folder, name), source) }
      File.write(File.join(folder, "places.rb"), game)
      handle = VBlank::Live::BuildHelper.load_game(File.join(folder, "places.rb"))
      places = []
      painting = TracePoint.new(:call) do |call|
        places << BuildPlace.words(Thread.current, folder) if call.method_id == :pixel && call.self.is_a?(Builder)
      end
      painting.enable(target_thread: Thread.current) { handle.program(console: :gba) }
      places
    end
  end
end
