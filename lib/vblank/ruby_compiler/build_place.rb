# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Where a build is in the game's own code, for somebody who waits on it: the file and method,
    # and which time through the game it is on.
    #
    #     At set_up in parts/table.rb
    #     2nd time, at search in parts/computer.rb
    #
    # A big game is read for minutes, and two kinds of code are running then. Setup is real Ruby, so
    # its place is on the building thread's stack. Per-frame code is walked from its parsed tree, so
    # no method of the game is on the stack: the walk marks the code it reads (.walking). .words
    # takes the walk's mark first, and the stack where there is none. Only files under the game's
    # folder are named, as in SetupNotice.
    #
    # .reporting runs a thread that tells the build's progress these words as they change.
    module BuildPlace
      SECONDS = 0.5 # How often the reporting thread looks

      # Thread variables of the thread that builds.
      WALKED = :vblank_walked_code   # What the walk is reading: [Source::Found, the one around it], or nil
      READING = :vblank_game_reading # How many times the game has been read, this time included

      module_function

      # Runs the block, marking that this thread reads +found+'s code (a Source::Found). The time
      # the outermost reading takes is the walk's (Messages::PhaseLog).
      def walking(found, &)
        around = Thread.current.thread_variable_get(WALKED)
        Thread.current.thread_variable_set(WALKED, [found, around].freeze)
        around ? yield : Messages::PhaseLog.timed(Messages::PhaseLog::WALK, &)
      ensure
        Thread.current.thread_variable_set(WALKED, around)
      end

      # Notes that this thread begins to read the game for the +number+th time.
      def note_reading(number)
        Thread.current.thread_variable_set(READING, number)
        Messages::PhaseLog.add_note("game read", "#{number} times") if number && number > 1
      end

      # Runs the block, telling +progress+ every +seconds+ where the calling thread is in the game
      # whose files are under +game_folder+, when that has changed, and telling it nothing is there
      # at the end. A progress that says nothing is told nothing, with no thread, and so is a build
      # with no +game_folder+. The readings are counted from the start of the block.
      def reporting(progress, game_folder, seconds: SECONDS)
        return yield if game_folder.nil? || progress.equal?(Messages::Progress.silent)

        begin
          building = Thread.current
          note_reading(nil) # an earlier build on this thread counted its own
          finished = Thread::Queue.new
          watcher = Thread.new { report(progress, building, game_folder, finished, seconds) }
          yield
        ensure
          finished&.close
          progress.show_detail(nil) if watcher&.value
        end
      end

      # The words for where +thread+ is in the game whose files are under +game_folder+, or nil
      # where there is nothing to say.
      def words(thread, game_folder)
        place = walked_place(thread, game_folder) || stack_place(thread, game_folder)
        reading = thread.thread_variable_get(READING).to_i
        return place && "At #{place}" if reading < 2

        ["#{ordinal(reading)} time", place && "at #{place}"].compact.join(", ")
      end

      # The reporting thread: tells +progress+ until +finished+ is closed, and gives whether it
      # told it anything.
      def report(progress, building, game_folder, finished, seconds)
        return tell_places(progress, building, game_folder, finished, seconds) unless defined?(Live::BuildInputs)

        # Naming a place reads the game's files, which is no read of the build's.
        Live::BuildInputs.unrecorded { tell_places(progress, building, game_folder, finished, seconds) }
      end

      def tell_places(progress, building, game_folder, finished, seconds)
        told = nil
        until finished.closed?
          finished.pop(timeout: seconds)
          break if finished.closed?

          words = words(building, game_folder)
          next if words.nil? || words == told

          progress.show_detail(words)
          told = words
        end
        !told.nil?
      end

      # The game code +thread+'s walk is in, the innermost that is the game's own, or nil.
      def walked_place(thread, game_folder)
        found, around = thread.thread_variable_get(WALKED)
        while found
          if SetupNotice.game_frame?(found.file, game_folder)
            name = found.node.name if found.node.is_a?(Prism::DefNode)
            return place_words(found.file, name, game_folder)
          end
          found, around = around
        end
        nil
      end

      # The line of the game nearest on +thread+'s stack, as its method and file, or nil. The method
      # is the `def` around that line in the file: a frame of one of Ruby's own methods, such as
      # `each` or `sleep`, takes the line of the game that called it, and would give its own name.
      def stack_place(thread, game_folder)
        frame = thread.backtrace_locations&.find { |each| SetupNotice.game_frame?(each.absolute_path, game_folder) }
        return unless frame

        place_words(frame.absolute_path, method_around(Prism.parse_file(frame.absolute_path).value, frame.lineno), game_folder)
      end

      # The name of the innermost method of the tree +node+ whose `def` holds +line+, or nil.
      def method_around(node, line)
        location = node.location
        return unless (location.start_line..location.end_line).cover?(line)

        node.compact_child_nodes.each do |child|
          name = method_around(child, line)
          return name if name
        end
        node.name if node.is_a?(Prism::DefNode)
      end

      # "search in parts/computer.rb", or the file alone for code in no method.
      def place_words(file, method_name, game_folder)
        shown = File.realpath(file).delete_prefix(File.join(File.realpath(game_folder), ""))
        method_name ? "#{method_name} in #{shown}" : shown
      end

      def ordinal(number)
        ending = (11..13).cover?(number % 100) ? "th" : { 1 => "st", 2 => "nd", 3 => "rd" }.fetch(number % 10, "th")
        "#{number}#{ending}"
      end
    end
  end
end
