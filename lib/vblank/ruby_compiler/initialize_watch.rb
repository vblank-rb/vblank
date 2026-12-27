# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Tells PerFrameVerbs#recording_initialized which objects a scene or the game block made, by a
    # wrapper on each `initialize` written in Ruby.
    #
    # ### The wrapper
    #
    # A module (Wrapper) is prepended once to each class that writes an `initialize`, and stays. Its
    # `initialize` tells the watch of the Ractor that is running which object it was called on, then
    # calls the method it wraps. It reports only while a recording is open, so a build outside one
    # pays a call and a check. A subclass that inherits the `initialize`, an `alias` of it and a
    # class with no Kernel (a BasicObject) are all reached, since they all call a class's
    # `initialize` through its ancestors. A method written in C (a Struct's) is not wrapped: the
    # Structs there are before a recording are noted instead (#note_structs_made_since).
    #
    # The wrapper shows in a class's ancestors, and `instance_method(:initialize)` finds it first.
    # Code that reads a class's own `initialize` asks for it with written_initialize, which looks
    # past it.
    #
    # ### Where a wrapper cannot go
    #
    # A frozen class takes no prepend, and one made by another Ractor cannot be changed from this
    # one (Ractor::IsolationError). For those a trace is set on the method, as a build did for every
    # method before. A trace costs a build far more than the calls it then sees, and YJIT
    # runs slower while many are set. So a method is traced once, the first time a build meets it,
    # and the trace stays. One trace block serves every recording open at the time, so a scene made
    # inside setup adds its object to the scene's recording and to setup's.
    #
    # A class a game makes while it builds is traced for that build only. A trace holds its class,
    # so one kept would keep every class of every build for the life of the process. The first
    # recording of a build (#settle) says which classes there already are, and the traces of the
    # others end with the build (#end_build). A class an earlier build made that is not collected
    # yet is no older than that build:
    # #end_build notes every class it finds new, weakly, so the next build does not take it for one that
    # was always there. A wrapper holds no class, so it is never taken off.
    #
    # There is one per Ractor, as a trace set in one Ractor sees only that Ractor's calls, and the
    # recordings are the Ractor's own.
    class InitializeWatch
      WATCH = :vblank_ruby_compiler_initialize_watch

      def self.current = Ractor.current[WATCH] ||= new

      # The module put on a class that writes an `initialize`. Public because every wrapped class
      # calls it; a game's code does not.
      module Wrapper
        def initialize(...)
          InitializeWatch.note_made(self)
          super
        end
      end

      # Tells the watch of this Ractor, if it has one, that +object+'s `initialize` was called. It
      # makes none: this class has an `initialize` too, so making the watch would call this again.
      def self.note_made(object) = Ractor.current[WATCH]&.note(object)

      def initialize
        @traces = {}
        @wrapped = ObjectSpace::WeakMap.new
        @recordings = []
        @open_structs = [] # Each open recording with the Structs there were before it
        @settled = nil
        @made_in_builds = ObjectSpace::WeakMap.new
      end

      # Has a trace been set on an `initialize` of +kind+? One is where a wrapper cannot go (see the
      # top of this class). Asked by tests.
      def traced?(kind) = @traces.key?(kind)

      # Watches each of +watched+ (see initializes_in_ruby) not watched yet: a wrapper on its
      # holder, or where none can go, a trace on the method.
      def trace_all(watched)
        watched.each do |each|
          holder = each.holder
          next if @wrapped.key?(holder) || @traces.key?(holder) || covered_from_above?(each)

          if wrap(holder)
            @wrapped[holder] = true
          else
            set_trace(holder, each.method)
          end
        end
      end

      # The first call in a build says which classes there are before it, except those an earlier
      # build made.
      def settle
        @settled ||= self.class.initializes_in_ruby.map(&:holder).reject { |holder| @made_in_builds.key?(holder) }
                         .to_h { |holder| [holder, true] }.compare_by_identity
      end

      # The build is over: ends the traces of classes that were not there when it began, and notes
      # those classes, traced or not.
      def end_build
        return unless @settled

        self.class.initializes_in_ruby.each { |each| @made_in_builds[each.holder] = true unless @settled.key?(each.holder) }
        @traces.keys.reject { |holder| @settled.key?(holder) }.each { |holder| @traces.delete(holder).disable }
        @settled = nil
      end

      # Runs the block with +initialized+ added to by each object whose traced `initialize` runs
      # meanwhile.
      def recording(initialized)
        @recordings.push(initialized)
        older_structs = structs_now
        @open_structs.push([initialized, older_structs])
        yield
      ensure
        note_structs_made_since(initialized, older_structs) if older_structs
        @open_structs.reject! { |open, _older| open.equal?(initialized) }
        @recordings.delete_at(@recordings.rindex { |each| each.equal?(initialized) })
        # Outside a build nothing else ends the traces, so the last recording does.
        end_build if @recordings.empty? && Ractor.current[Source::BUILD_MEMO].nil?
      end

      # A class to put a wrapper on, and the `initialize` it runs.
      Watched = Data.define(:holder, :method)

      # What to watch, once for each class that makes a game's objects: where a game's own class
      # writes an `initialize` (or a game module it includes does), that class or module is the
      # holder. A game's class that writes none but inherits one from VBlank, Ruby or a gem is the
      # holder of that one (see covered_from_above?). VBlank's, Ruby's and
      # gems' own classes are never holders, so a wrapper is never put on a class the game did not
      # write.
      def self.initializes_in_ruby
        found = {}.compare_by_identity
        classes = [BasicObject]
        until classes.empty?
          kind = classes.pop
          classes.concat(kind.subclasses)
          method = initialize_of(kind) or next

          file, = method.source_location
          next unless file

          holder = game_code_path?(file) ? method.owner : inherited_holder(kind)
          found[holder] ||= Watched.new(holder:, method:) if holder
        end
        found.values
      end

      # +kind+ where it is a game's own class and runs an `initialize` written elsewhere, nil
      # where it is not.
      def self.inherited_holder(kind)
        kind if kind.is_a?(Class) && defined_in_game?(kind)
      end

      # Is +kind+ a class the game's own files define?
      def self.defined_in_game?(kind)
        name = kind.name
        place = Object.const_source_location(name) if name
        return game_code_path?(place.first) if place && !place.empty?

        (kind.instance_methods(false) + kind.private_instance_methods(false)).any? do |each|
          file, = kind.instance_method(each).source_location
          file && game_code_path?(file)
        end
      rescue NameError, RuntimeError
        false
      end

      def self.game_code_path?(file) = RubyCompiler.game_code_path?(file)

      # The `initialize` +kind+ has, or nil where it has none. A method another Ractor defined from
      # a block it did not share cannot be read from here, and is left unwatched.
      def self.initialize_of(kind)
        written_initialize(kind) if kind.private_method_defined?(:initialize)
      rescue RuntimeError
        nil
      end

      # The `initialize` +kind+ has, as its class wrote it: a wrapper (Wrapper) is looked past.
      def self.written_initialize(kind) = unwrapped(kind.instance_method(:initialize))

      # +method+, or the method it wraps where it is a Wrapper's, or the `new` or `[]` that a
      # `drawn_as` Struct's hook wraps (DSL::StructSettings::MadeThing).
      def self.unwrapped(method)
        method = method.super_method while method && WRAPPER_MODULES.include?(method.owner)
        method
      end

      # The modules whose methods only note a call and pass it on.
      WRAPPER_MODULES = [Wrapper, DSL::StructSettings::MadeThing, DSL::StructSettings::MadeCopy].freeze

      # Adds +object+ to each recording open, unless it is a class or module. Public for
      # InitializeWatch.note_made.
      def note(object)
        return if Module === object

        @recordings.each { |each| each << object }
      end

      # Notes now the Structs made in each recording still open, for a line of an `initialize` that
      # asks whose a Struct is before its recording ends.
      def note_open_structs
        now = structs_now
        @open_structs.each { |initialized, older| note_structs_made_since(initialized, older, now) }
      end

      private

      # Puts the Wrapper on +owner+, a class, unless it has it already. False where it cannot be put
      # there.
      def wrap(owner)
        return true if owner.ancestors.take_while { |each| !each.equal?(owner) }.include?(Wrapper)

        owner.prepend(Wrapper)
        true
      rescue FrozenError, TypeError, Ractor::IsolationError
        false
      end

      # Does a class above the holder hold a wrapper that runs for it? Only where the holder writes
      # no `initialize` of its own: one that does must hold its own, as it may not call `super`.
      def covered_from_above?(watched)
        !watched.method.owner.equal?(watched.holder) && watched.holder.ancestors.include?(Wrapper)
      end

      def set_trace(holder, method)
        @traces[holder] = TracePoint.new(:call) { |point| note(point.self) }.tap { |trace| trace.enable(target: method) }
      end

      # A Struct's `initialize` is Ruby's own, written in C, so the traces on `initialize` written
      # in Ruby never see it run, and a trace on every C call would cost in step with the calls
      # (see this class's own comment). The Structs there are before a recording are noted instead,
      # and those there are after it, that were not before, were made while it ran.
      def note_structs_made_since(initialized, older, now = structs_now)
        now.each_key do |each|
          next if older.key?(each)

          initialized << each
          older[each] = true
        end
      end

      def structs_now
        found = {}.compare_by_identity
        ObjectSpace.each_object(Struct) { |each| found[each] = true }
        found
      end
    end
  end
end
