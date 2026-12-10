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

      # Puts the walk in front of each public method of +handle_class+ that is written as game code.
      # A call given a block, or made while no game is being built or while a library method is
      # already walked, runs as Ruby.
      #
      # The methods are written out as source because a block given to `define_method` is made in
      # the Ractor that loads the library and cannot be called from another.
      def walk_in_setup(handle_class)
        walked = PerFrameVerbs::SetupVerbs.new
        handle_class.public_instance_methods(false).each do |name|
          next unless Calls.walked_library_method?(handle_class.instance_method(name))
          next if YIELDING.include?(name)

          walked.module_eval(<<~RUBY, __FILE__, __LINE__ + 1)
            def #{name}(*arguments, **keywords)
              return super if block_given? || !RubyCompiler::SetupHandles.walks_in_setup?
              RubyCompiler::SetupHandles.walk(self, :#{name}, arguments, keywords)
              self
            end
          RUBY
        end
        handle_class.prepend(walked)
      end

      # Is a game on the compiler being read above its loop, with no library method walked there
      # already?
      def walks_in_setup?
        builder = Builder::Session.builder
        RubyCompiler.compiling?(builder) && builder.walks_handle_methods_in_setup?
      end

      # Walks +name+ of +receiver+, a handle, as the game's code above the loop.
      def walk(receiver, name, arguments, keywords)
        Builder::Session.builder.walk_library_method_in_setup(receiver, receiver.method(name).super_method, arguments, keywords)
      end
    end
  end
end
