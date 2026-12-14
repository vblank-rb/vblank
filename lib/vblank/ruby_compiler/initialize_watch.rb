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
    # A class a game makes while it builds is traced for that build only. A trace holds its class,
    # so one kept would keep every class of every build for the life of the process. The first
    # recording of a build (#settle) says which classes there already are, and the traces of the
    # others end with the build (#end_build). A class an earlier build made that is not collected
    # yet is no older than that build:
    # #end_build notes every class it finds new, weakly, so the next build does not take it for one that
    # was always there.
    #
    # There is one per Ractor, as a trace set in one Ractor sees only that Ractor's calls.
    class InitializeWatch
      def self.current = Ractor.current[:vblank_ruby_compiler_initialize_watch] ||= new

      def initialize
        @traces = {}
        @recordings = []
        @settled = nil
        @made_in_builds = ObjectSpace::WeakMap.new
      end

      # Sets a trace on each of +methods+ (UnboundMethods) not traced yet.
      def trace_all(methods)
        methods.each do |method|
          @traces[method] ||= TracePoint.new(:call) { |point| note(point.self) }.tap { |trace| trace.enable(target: method) }
        end
      end

      # The first call in a build says which classes there are before it, except those an earlier
      # build made.
      def settle
        @settled ||= self.class.initializes_in_ruby.map(&:owner).reject { |owner| @made_in_builds.key?(owner) }
                         .to_h { |owner| [owner, true] }.compare_by_identity
      end

      # The build is over: ends the traces of classes that were not there when it began, and notes
      # those classes, traced or not.
      def end_build
        return unless @settled

        self.class.initializes_in_ruby.each { |method| @made_in_builds[method.owner] = true unless @settled.key?(method.owner) }
        @traces.keys.reject { |method| @settled.key?(method.owner) }.each { |method| @traces.delete(method).disable }
        @settled = nil
      end

      # Runs the block with +initialized+ added to by each object whose traced `initialize` runs meanwhile.
      def recording(initialized)
        @recordings.push(initialized)
        older_structs = structs_now
        yield
      ensure
        note_structs_made_since(initialized, older_structs) if older_structs
        @recordings.delete_at(@recordings.rindex { |each| each.equal?(initialized) })
        # Outside a build nothing else ends the traces, so the last recording does.
        end_build if @recordings.empty? && Ractor.current[Source::THIS_BUILD].nil?
      end

      # Each `initialize` written in Ruby that a class has, once: a class that inherits one shares
      # it with the class that wrote it.
      def self.initializes_in_ruby
        found = {}.compare_by_identity
        classes = [BasicObject]
        until classes.empty?
          kind = classes.pop
          classes.concat(kind.subclasses)
          method = initialize_of(kind) or next

          file, = method.source_location
          found[method.owner] ||= method unless file.nil? || file.start_with?("<internal:")
        end
        found.values
      end

      # The `initialize` +kind+ has, or nil where it has none. A method another Ractor defined from
      # a block it did not share cannot be read from here, and is left unwatched.
      def self.initialize_of(kind)
        kind.instance_method(:initialize) if kind.private_method_defined?(:initialize)
      rescue RuntimeError
        nil
      end

      private

      # A Struct's `initialize` is Ruby's own, written in C, so the traces on `initialize` written
      # in Ruby never see it run, and a trace on every C call would cost in step with the calls
      # (see this class's own comment). The Structs there are before a recording are noted instead,
      # and those there are after it, that were not before, were made while it ran.
      def note_structs_made_since(initialized, older)
        structs_now.each_key { |each| initialized << each unless older.key?(each) }
      end

      def structs_now
        found = {}.compare_by_identity
        ObjectSpace.each_object(Struct) { |each| found[each] = true }
        found
      end

      def note(object)
        return if Module === object

        @recordings.each { |each| each << object }
      end
    end
  end
end
