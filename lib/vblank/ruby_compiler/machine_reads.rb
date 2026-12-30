# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Watches a call of an unpacking routine that the build works out by running it in Ruby
    # (Methods#kept_answer, Methods#worked_out_on_made). Where that run reads an environment
    # variable or what a Ractor keeps, or asks whether the build is a shell's, its answer is this
    # machine's or this build's, so it must not become part of the game: the run is stopped before
    # the read, and the walk then meets the line and refuses it.
    #
    # ### Why methods in front, and not a trace
    #
    # A trace of every call marks every method Ruby holds, and YJIT, Ruby's compiler of hot
    # methods, compiles the marked ones badly for the rest of the process
    # (docs/plain-ruby-compiler/watching-setup.md). The question is about three things only. So an
    # empty module is prepended to `ENV` and to `Ractor` as this file loads, and while a call is
    # watched it holds a method for each name `ENV`'s singleton class defines then (a game's own
    # `def ENV.x` among them) and for each of a Ractor's own store. Original.copies_hidden? asks
    # for itself.
    #
    # The names `ENV` takes from elsewhere get none. Enumerable's read through `each`, which is in
    # front. Object's and Kernel's read no variable, and a method that hides one of them, even for
    # a moment, makes YJIT compile again much of what it had compiled.
    #
    # The methods stand there only while a call is watched: an `alias_method` of a method that
    # calls `super` from a prepended module, which minitest's `stub` makes, finds the new method
    # and calls itself for ever. An empty module has no method to alias, no line in a backtrace and
    # no cost.
    #
    # ### When the trace is used still
    #
    # - In a Ractor other than the main one, where no state is shared. A trace set there slows the
    #   main Ractor too: the mark is on every method the process holds, so a loop of the main Ractor
    #   ran several times slower after one.
    # - Where `ENV` has other modules before Object than it had as VBlank loaded (a later
    #   `prepend`, or `ENV.extend`): a method of theirs may answer without reaching those behind it.
    #   VBlank's own two that note a read call `super`, and do not count.
    # - Where something was prepended to `Ractor` after this file.
    # - Where a Method or an UnboundMethod of `ENV`'s or of `Ractor`'s is held: it runs Ruby's
    #   method, not the one in front. A walk of the heap finds them.
    # - Where the constant `ENV` names another object than it did.
    #
    # Each reason is logged once (`VBLANK_LOG=info`).
    #
    # ### Not seen
    #
    # - A stub over Original.copies_hidden?: its answer is the stub's own.
    # - A stub or an alias of an `ENV` method made while the methods are in front, on another thread
    #   or inside a watched call. It keeps the method in front, which calls `super`, finds the stub
    #   again and calls itself for ever.
    # - A Fiber dropped in the middle of a watched call: the methods stay in front.
    # - A method added to Object, or one of a module put into `ENV` before VBlank loaded, that
    #   answers from what it holds and calls no method of `ENV`'s.
    module MachineReads
      # Stops the run. An Exception, so a `rescue` in the game's method does not take it.
      class Read < Exception # rubocop:disable Lint/InheritException
      end

      # The thread variable set while the methods in front must stop this thread's calls. A thread
      # variable is seen by every Fiber of the thread, as `Thread.current[]` is not.
      WATCHING = :vblank_watches_machine_reads

      RACTOR_STORE = %i[[] []= store_if_absent].freeze

      # The empty modules in front, and what they were put in front of.
      ENV_FRONT = Module.new
      RACTOR_FRONT = Module.new
      FRONTED_ENV = ENV
      ENV_OWNER = ENV.singleton_class
      RACTOR_OWNER = Ractor.singleton_class
      ENV_OWNER.prepend(ENV_FRONT)
      RACTOR_OWNER.prepend(RACTOR_FRONT)

      # The modules a call of `ENV`'s meets before Object's, VBlank's own two that note a read and
      # call `super` apart: `vblank build` puts them there before it builds.
      def self.env_modules
        noting = defined?(Live::BuildInputs) ? Live::BuildInputs::ENV_NOTING : []
        ENV_OWNER.ancestors.take_while { |each| !each.equal?(Object) } - noting
      end

      # What #env_modules gave as this file loaded.
      ENV_MODULES = env_modules.freeze

      # The watched calls of the main Ractor's threads that have the methods in front now.
      @watches_in_front = 0
      @fronting = Mutex.new

      # What the block gives, or +otherwise+ where it came to a read of the machine.
      def self.answer_unless_read(otherwise, &)
        # A call inside a watched one finds the methods in front already, and must not ask `ENV`
        # anything, which they would stop.
        why = reason_to_trace unless Thread.current.thread_variable_get(WATCHING)
        return answer_behind_front(otherwise, &) unless why

        log_trace(why)
        answer_under_trace(otherwise, &)
      end

      # Stops the watched call of this thread, if one runs.
      #
      # Public because every method in front calls it, and Original.copies_hidden?; a game's code
      # does not.
      def self.stop_watched_run
        raise Read if Thread.current.thread_variable_get(WATCHING)
      end

      # Why methods in front would not see every read a call makes now, or nil where they would.
      def self.reason_to_trace
        if !Ractor.current.equal?(Ractor.main) then "it runs in a Ractor other than the main one"
        elsif !ENV.equal?(FRONTED_ENV) then "the constant ENV names another object than it did"
        elsif env_modules != ENV_MODULES then "ENV has other modules than it had as VBlank loaded"
        elsif !RACTOR_OWNER.ancestors.first.equal?(RACTOR_FRONT) then "a module was put in front of Ractor"
        elsif method_object_held? then "a Method of ENV or of Ractor is held"
        elsif unbound_method_held? then "an UnboundMethod of ENV or of Ractor is held"
        end
      end

      # Is a Method of `ENV`'s or of `Ractor`'s held anywhere?
      def self.method_object_held?
        ObjectSpace.each_object(Method).any? do |held|
          receiver = held.receiver
          FRONTED_ENV.equal?(receiver) || (Ractor.equal?(receiver) && RACTOR_STORE.include?(held.name))
        end
      end

      # Is an UnboundMethod of `ENV`'s own class, or of `Ractor`'s store, held anywhere?
      def self.unbound_method_held?
        ObjectSpace.each_object(UnboundMethod).any? do |held|
          owner = held.owner
          ENV_OWNER.equal?(owner) || (RACTOR_OWNER.equal?(owner) && RACTOR_STORE.include?(held.name))
        end
      end

      # Says that a call is watched by the trace, and why: once for each reason in a Ractor.
      def self.log_trace(why)
        logged = (Ractor.current[:vblank_machine_reads_logged] ||= {})
        return if logged[why]

        logged[why] = true
        Messages::BuildStats.report_outcome(:machine_reads_traced) do
          "A call of an unpacking routine is watched by a trace, which slows what runs after it, because #{why}."
        end
      end

      # A `Thread#kill` or `Thread#raise` waits until the methods are all in front, or all taken
      # away again: one that landed part way would leave some there for good. It lands as usual
      # while the block runs.
      def self.answer_behind_front(otherwise)
        thread = Thread.current
        before = thread.thread_variable_get(WATCHING)
        Thread.handle_interrupt(Object => :never) do
          put_methods_in_front
          begin
            thread.thread_variable_set(WATCHING, true)
            Thread.handle_interrupt(Object => :immediate) { yield }
          rescue Read
            otherwise
          ensure
            thread.thread_variable_set(WATCHING, before)
            take_methods_from_front
          end
        end
      end

      def self.put_methods_in_front
        @fronting.synchronize do
          if @watches_in_front.zero?
            define_stopping(ENV_FRONT, ENV_OWNER.instance_methods(false))
            define_stopping(RACTOR_FRONT, RACTOR_STORE)
          end
          @watches_in_front += 1
        end
      end

      def self.take_methods_from_front
        @fronting.synchronize do
          @watches_in_front -= 1
          next unless @watches_in_front.zero?

          [ENV_FRONT, RACTOR_FRONT].each { |front| front.instance_methods(false).each { |name| front.remove_method(name) } }
        end
      end

      # Gives +front+ a method for each of +names+ that stops a watched call and else calls on. The
      # methods are written out as text: `...` passes on a block, a keyword or a splat as it came,
      # and a method made from a block cannot be called from another Ractor.
      def self.define_stopping(front, names)
        methods = names.map do |name|
          "def #{name}(...)\n::VBlank::RubyCompiler::MachineReads.stop_watched_run\nsuper\nend\n"
        end
        front.module_eval(methods.join, __FILE__, __LINE__)
      end

      def self.answer_under_trace(otherwise, &)
        watch = TracePoint.new(:call, :c_call) { |point| raise Read if read?(point) }
        watch.enable(target_thread: Thread.current, &)
      rescue Read
        otherwise
      end

      # Is +point+, a call the trace met, a read of the machine?
      def self.read?(point)
        receiver = point.self
        return true if ENV.equal?(receiver)
        return RACTOR_STORE.include?(point.method_id) if Ractor.equal?(receiver)
        point.method_id == :copies_hidden? && Original.equal?(receiver)
      end
    end
  end
end
