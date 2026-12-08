# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The traces on every `initialize` written in Ruby, which tell PerFrameVerbs#recording_initialized which objects
    # a scene or the game block made.
    #
    # A trace set on a method costs a build far more than the calls the trace then sees: about ten milliseconds
    # a method in a large program. A build sets them again for every scene it makes and every run of setup, so
    # a game with many scenes spent most of its build setting traces. Here a method is traced once, the first
    # time a build meets it, and the trace stays. One trace block serves every recording open at the time, so
    # a scene made inside setup adds its object to the scene's recording and to setup's.
    #
    # There is one per Ractor, as a trace set in one Ractor sees only that Ractor's calls.
    class InitializeWatch
      def self.current = Ractor.current[:vblank_ruby_compiler_initialize_watch] ||= new

      def initialize
        @traces = {}
        @recordings = []
      end

      # Sets a trace on each of +methods+ (UnboundMethods) not traced yet.
      def trace_all(methods)
        methods.each do |method|
          @traces[method] ||= TracePoint.new(:call) { |point| note(point.self) }.tap { |trace| trace.enable(target: method) }
        end
      end

      # Runs the block with +initialized+ added to by each object whose traced `initialize` runs meanwhile.
      def recording(initialized)
        @recordings.push(initialized)
        yield
      ensure
        @recordings.delete_at(@recordings.rindex { |each| each.equal?(initialized) })
      end

      private

      def note(object)
        return if Module === object

        @recordings.each { |each| each << object }
      end
    end
  end
end
