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

      # Runs the block, saying where the calling thread is every +seconds+ it runs.
      # A test shortens +seconds+ with #every.
      def watching(seconds: Ractor.current[:vblank_setup_notice_seconds] || SECONDS)
        building = Thread.current
        watcher = Thread.new do
          waited = 0
          loop do
            sleep seconds
            waited += seconds
            say(building, waited)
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

      # The notice for the line of the game +thread+ is on after +waited+ seconds.
      def say(thread, waited)
        frame = thread.backtrace_locations&.find { |each| game_frame?(each.path) }
        return unless frame

        line = File.readlines(frame.path)[frame.lineno - 1].to_s.strip
        words = "Still building after #{waited.round} s, at #{File.basename(frame.path)}:#{frame.lineno} (#{line})"
        words += ". #{TEACHING}" if loops_over_bare_name?(line)
        VBlank.logger.warn("setup") { words }
      end

      TEACHING = "In Ruby, every number is true, 0 too, so a loop whose test is a number never stops. " \
                 "To fix this, compare the number: write `n != 0` or `n > 0`."

      def game_frame?(path) = !path.start_with?("(") && LIBRARY_FOLDERS.none? { |folder| path.start_with?(folder) }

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
