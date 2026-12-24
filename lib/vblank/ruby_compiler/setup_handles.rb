# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The methods of a handle of the library written as game code, walked where a game calls them
    # above its loop, as a builder's verbs are (PerFrameVerbs#walk_library_verbs_called_in_setup).
    # Run as Ruby there, a test on one of the game's variables (`if @running == 0`) would be taken
    # as true, and a write to one would change a field and not the variable.
    module SetupHandles
      module_function

      # Methods that hand their block to the builder's own code and run no game code of their
      # own, so a game never calls them and the wrapper would only hide that they take a block
      # (BlockTakers::HANDLES_TAKING_NONE).
      YIELDING = %i[with_step_being_built].freeze

      # Methods Ruby calls on a handle, which run no game code: what names it in a message or a
      # string, and what answers a name it has not got (the walker writes a `method_missing` of
      # its own over that one, #walk_in_setup).
      UNWALKED = %i[inspect to_s coerce method_missing].freeze

      # Puts the walk in front of each public method of +handle_class+, a class or a module of a
      # handle's methods, that is written as game code.
      # A call given a block, or made while no game is being built or while a library method is
      # already walked, runs as Ruby.
      #
      # The methods are written out as source because a block given to `define_method` is made in
      # the Ractor that loads the library and cannot be called from another.
      def walk_in_setup(handle_class)
        walked = PerFrameVerbs::SetupVerbs.new
        handle_class.public_instance_methods(false).each do |name|
          next unless Calls.walked_library_method?(handle_class.instance_method(name))
          next unless Source.written_with_def?(Calls.behind_setup_walker(handle_class.instance_method(name)))
          next if YIELDING.include?(name) || UNWALKED.include?(name)

          walked.module_eval(<<~RUBY, __FILE__, __LINE__ + 1)
            def #{name}(*arguments, **keywords)
              return super if block_given? || !RubyCompiler::SetupHandles.walks_in_setup?(caller_locations(1, 1).first)
              RubyCompiler::SetupHandles.walk(self, :#{name}, arguments, keywords)
            end
          RUBY
        end
        walked.module_eval(<<~RUBY, __FILE__, __LINE__ + 1)
          def method_missing(name, *arguments, &block)
            return super unless RubyCompiler::SetupHandles.reader_written?(self, name, arguments)

            RubyCompiler::SetupHandles.write_through_reader(self, name, arguments.first)
          end

          # Left to answer false: the writer is only reached through method_missing, and the walk
          # asks respond_to? to tell a handle with no writer from one with it.
          def respond_to_missing?(name, include_private = false) = super
        RUBY
        handle_class.prepend(walked)
      end

      # Is `self.size = n` run as Ruby on a handle that has a reader `size` answering a variable of
      # the game, which needs no arguments (#asks_nothing?), and no writer? The library writes such
      # a line where the game's own code would change the variable; run as Ruby, as in a scene's
      # `initialize`, it is a line that changes a number there, and is refused as one is.
      def reader_written?(handle, name, arguments)
        return false unless arguments.size == 1 && name.end_with?("=")

        reader = name.to_s.delete_suffix("=").to_sym
        handle.respond_to?(reader) && asks_nothing?(Calls.behind_setup_walker(handle.method(reader)))
      end

      # Does +reader+ answer when given no arguments (`scale` of a background has an optional size)?
      def asks_nothing?(reader)
        reader.parameters.all? { |kind, _name| %i[opt rest key keyrest block].include?(kind) }
      end

      # Stores +given+ in the variable the reader of +name+ answers.
      def write_through_reader(handle, name, given)
        held = handle.public_send(name.to_s.delete_suffix("=").to_sym) # rubocop:disable VBlank/ReachAround -- the reader a library line writes through
        raise NoMethodError, "undefined method '#{name}' for #{handle.class}" unless held.is_a?(DSL::Value) && held.handle?

        held.write_value(given)
        given
      end

      # The same for a helper of the library a builder's verb makes and calls while the game is
      # read (`draw_text` of a list makes a DSL::ListText and calls its `draw`), wherever in the
      # game that is. The verb runs as Ruby; what it calls here is game code and is walked,
      # unless a library method is being walked already.
      #
      # Given +only+, just those methods are walked. A helper's other methods build nodes from the
      # values they are given, which Ruby does well, and a walk would take them for the game's own
      # arithmetic.
      def walk_under_verbs(helper_class, only: nil)
        walked = PerFrameVerbs::SetupVerbs.new
        helper_class.public_instance_methods(false).each do |name|
          next if only && !only.include?(name)
          next unless Calls.walked_library_method?(helper_class.instance_method(name))
          next unless Source.written_with_def?(Calls.behind_setup_walker(helper_class.instance_method(name)))

          walked.module_eval(<<~RUBY, __FILE__, __LINE__ + 1)
            def #{name}(*arguments, **keywords)
              return super if block_given? || !RubyCompiler::SetupHandles.walks_under_verbs?(caller_locations(1, 1).first)
              RubyCompiler::SetupHandles.walk(self, :#{name}, arguments, keywords)
            end
          RUBY
        end
        helper_class.prepend(walked)
      end

      # Is a game on the compiler being read, with no library method walked already? Called from
      # a verb that runs as Ruby, it is walked even then: a walked verb that calls such a verb
      # (`iris_out` calling `spotlight`) does not walk what the verb calls, since Ruby runs it.
      def walks_under_verbs?(called_from = nil)
        builder = Builder::Session.builder
        RubyCompiler.compiling?(builder) && (!builder.walking_library_method? || called_by_library_code?(called_from))
      end

      # Is a game on the compiler being read above its loop, with no library method walked there
      # already?
      def walks_in_setup?(called_from = nil)
        return false if called_by_library_code?(called_from)

        builder = Builder::Session.builder
        RubyCompiler.compiling?(builder) && builder.walks_handle_methods_in_setup?
      end

      # Was a handle's method called from a line of VBlank's own that is not written as game code?
      # A verb that makes the handle and records its trees (`sprite` calling `draw_initial`) runs
      # as Ruby, and so does what it calls.
      def called_by_library_code?(location)
        return false if location.nil?

        path = location.absolute_path.to_s
        path.start_with?(VBlank::LIBRARY_FOLDER) && !RubyCompiler.library_game_line?(path, location.lineno)
      end

      # Walks +name+ of +receiver+, a handle, as the game's code above the loop. The line of the
      # game that calls it is the one a refusal in it names, and the one its statements are stamped
      # with, as for a call inside the loop.
      def walk(receiver, name, arguments, keywords)
        builder = Builder::Session.builder
        method = receiver.method(name).super_method
        written_at = Messages::AuthorSource.author_source
        refuse_unfit_arguments!(method, arguments, keywords, written_at)
        builder.at_source(written_at) do
          builder.walk_library_method_in_setup(receiver, method, arguments, keywords, written_at: written_at)
        end
      end

      # Refuses a call of +method+ with a name it does not take, or with more or fewer +arguments+
      # than it takes, naming +written_at+: the walk would name the library's own `def`.
      def refuse_unfit_arguments!(method, arguments, keywords, written_at)
        return unless written_at

        refuse_unknown_names!(method, keywords, written_at)
        refuse_unfit_count!(method, arguments, written_at)
      end

      private def refuse_unknown_names!(method, keywords, written_at)
        parameters = method.parameters
        return if keywords.empty? || parameters.any? { |kind, _name| kind == :keyrest }

        unknown = keywords.keys - parameters.filter_map { |kind, name| name if %i[key keyreq].include?(kind) }
        return if unknown.empty?

        written = unknown.map { |name| "`#{name}:`" }.join(" and ")
        refuse_call!(method, written_at, "does not take #{written}. To fix this, write the value alone, " \
                                         "or leave it out if `#{method.name}` takes none.")
      end

      private def refuse_unfit_count!(method, arguments, written_at)
        kinds = method.parameters.map(&:first)
        least = kinds.count(:req)
        most = least + kinds.count(:opt) unless kinds.include?(:rest)
        return if arguments.size >= least && (most.nil? || arguments.size <= most)

        taken = most == least ? count_words(least) : "#{least} or more arguments"
        taken = "#{least} to #{most} arguments" if most && most != least
        refuse_call!(method, written_at, "takes #{taken}, and it was given #{count_words(arguments.size)}. " \
                                         "To fix this, give it what it takes.")
      end

      private def count_words(count)
        return "no argument" if count.zero?

        count == 1 ? "1 argument" : "#{count} arguments"
      end

      private def refuse_call!(method, written_at, problem)
        raise Refused.new("#{Messages::AuthorSource.file_and_line(written_at)}: `#{method.name}` #{problem}")
      end
    end
  end
end
