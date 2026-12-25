# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Says where a game's setup is when it has run for a long time.
    #
    # Setup is real Ruby, so a setup loop that never ends hangs the build, as it would in any Ruby
    # program. A thread that wakes every ten seconds while the build runs reads the build thread's
    # backtrace and says which line of the game it is on:
    #
    #     Still building after 10 s, at game.rb:12 (n -= 1 while n)
    #
    # The line is the nearest one on the stack in a file of the game's folder. Where the build is
    # busy in the library, with no line of the game under it, the notice is the first five words
    # alone.
    #
    # Where that line is a `while` or an `until` whose test is one bare name, it adds the teaching line:
    # every number is true in Ruby, 0 too, so the loop only ends where the test is a comparison. It is
    # a notice and never a stop, since heavy setup (unpacking a game's data) can rightly take longer.
    # The thread sleeps between notices, so it costs nothing while setup runs.
    module SetupNotice
      SECONDS = 10

      # The folders whose frames are no game's: VBlank's own library, Ruby's library, the emulator
      # gems and the installed gems.
      LIBRARY_FOLDERS = Ractor.make_shareable([File.expand_path("..", __dir__), Source::RUBY_LIBRARY, *VBlank::EMULATOR_LIBRARIES, Gem.dir])

      module_function

      # Runs the block, saying where the calling thread is every +seconds+ it runs, in the game
      # whose files are under +game_folder+. A test shortens +seconds+ with #every.
      def watching(game_folder, seconds: Ractor.current[:vblank_setup_notice_seconds] || SECONDS)
        building = Thread.current
        watcher = Thread.new do
          waited = 0
          loop do
            sleep seconds
            waited += seconds
            say(building, waited, game_folder)
          end
        end
        yield
      ensure
        watcher&.kill
      end

      # Whether this Ractor's notices come at a time set for a block (#every).
      def interval_given? = !Ractor.current[:vblank_setup_notice_seconds].nil?

      # Makes the notices of the builds this Ractor starts come every +seconds+, while the block runs.
      def every(seconds)
        before = Ractor.current[:vblank_setup_notice_seconds]
        Ractor.current[:vblank_setup_notice_seconds] = seconds
        yield
      ensure
        Ractor.current[:vblank_setup_notice_seconds] = before
      end

      # The notice after +waited+ seconds, naming the line of the game +thread+ is on, if any.
      def say(thread, waited, game_folder)
        words = "Still building after #{waited.round} s"
        frame = thread.backtrace_locations&.find { |each| game_frame?(each.absolute_path, game_folder) }
        if frame
          line = File.readlines(frame.absolute_path)[frame.lineno - 1].to_s.strip
          words += ", at #{File.basename(frame.absolute_path)}:#{frame.lineno} (#{line})"
          words += ". #{TEACHING}" if loops_over_bare_name?(line)
        end
        VBlank.logger.warn("setup") { words }
      end

      TEACHING = "In Ruby, every number is true, 0 too, so a loop whose test is a number never stops. " \
                 "To fix this, compare the number: write `n != 0` or `n > 0`."

      # Is +path+, a frame's file, one of the game's: a file under +game_folder+ that is no
      # library's?
      # A frame of `eval` has no file and one of `ruby -e` names none, and the program that runs
      # the build is outside the folder. The paths are compared with their links followed, as a
      # frame gives them.
      def game_frame?(path, game_folder)
        return false unless path && File.file?(path) && LIBRARY_FOLDERS.none? { |folder| path.start_with?(folder) }

        File.realpath(path).start_with?(File.join(File.realpath(game_folder), ""))
      end

      # Is +line+ a `while` or `until` whose test is one local or instance variable?
      def loops_over_bare_name?(line)
        [line, "#{line}\nend"].any? do |source|
          result = Prism.parse(source)
          next false unless result.success?

          loops = [result.value.statements.body.first].grep(Prism::WhileNode) + [result.value.statements.body.first].grep(Prism::UntilNode)
          loops.any? { |node| node.predicate.is_a?(Prism::LocalVariableReadNode) || node.predicate.is_a?(Prism::InstanceVariableReadNode) }
        end
      end
    end
  end
end
