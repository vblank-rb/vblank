# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The traces a build sets on the game's block and on the methods of its scenes, each set once a
    # build.
    #
    # A build runs the game's block again until it finds nothing new, and watches each run. Ruby
    # throws away everything its compiler of hot methods (YJIT) has made each time a trace is set on
    # a method or block, and nothing when one ends. So a trace is set the first time a build asks
    # for it and stays until the build ends; between two runs of the block it does nothing, and each
    # run gives it the block to call.
    #
    # What a trace costs a build is measured in `docs/plain-ruby-compiler/watching-setup.md`. There
    # is one of these per Ractor, as builds in two Ractors have nothing to do with each other.
    class KeptTraces
      TRACES = :vblank_ruby_compiler_kept_traces

      def self.current = Ractor.current[TRACES] ||= new

      # A trace that stays on until the build ends, and the block it calls now, nil between two
      # uses.
      Slot = Struct.new(:trace, :handler)

      # One use of a trace, from #watch until #disable.
      class Use
        def initialize(slot) = @slot = slot

        def disable
          @slot&.handler = nil
          @slot = nil
        end
      end

      def initialize
        @slots = {}
      end

      # Calls the block at each of +events+ in +code+, a Proc or a Method, and in the blocks written
      # in it, or on +line+ of it alone, until what is given back is told to `disable`. Raises
      # ArgumentError where +line+ has no such event, as TracePoint#enable does.
      def watch(code, *events, line: nil, &handler)
        return TracePoint.new(*events, &handler).tap { |trace| trace.enable(target: code, target_line: line) } unless Source.build_open?

        # A Method is a new object each time it is asked for; what it is without its receiver
        # compares as the method.
        slots = @slots[[code.is_a?(Method) ? code.unbind : code, events, line]] ||= []
        slot = slots.find { |each| each.handler.nil? } || traced_slot(code, events, line).tap { |made| slots << made }
        slot.handler = handler
        Use.new(slot)
      end

      # The same for the frame at +location+ (Thread::Backtrace::Location), which waits for a call
      # it made to come back. The trace is on the frame's method, or on +setup+, the game's block,
      # where the frame is that. Where neither is known (CallerCode) it is on every line of this
      # thread, which costs the rest of the process its speed. So the handler is told of other
      # frames too, and picks out its own.
      def watch_frame(location, setup, *events, &handler)
        code = CallerCode.at(location, setup)
        return watch(code, *events, &handler) if code

        TracePoint.new(*events, &handler).tap { |trace| trace.enable(target_thread: Thread.current) }
      end

      # Ends every trace, as the build that set them does.
      def end_build
        @slots.each_value { |slots| slots.each { |slot| slot.trace.disable } }
        @slots.clear
      end

      private

      def traced_slot(code, events, line)
        slot = Slot.new
        slot.trace = TracePoint.new(*events) { |point| slot.handler&.call(point) }
        slot.trace.enable(target: code, target_line: line)
        slot
      end
    end
  end
end
