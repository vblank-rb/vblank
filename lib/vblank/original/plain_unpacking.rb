# frozen_string_literal: true

module VBlank
  module Original
    # Runs a data pack's unpacking routine as the plain Ruby it is, over stand-ins for the builder,
    # the copy and the pack (plain_handles.rb), where a build holds its data. Compiling and playing
    # a big port's routine takes minutes; as Ruby it takes seconds. A shell's routine is a program
    # the player's machine runs, so it is compiled all the same, and `rake shell:check` holds the
    # two packs alike.
    #
    # This is a quicker way to the compiled way's bytes, never another answer: it gives the run
    # up at anything the two could differ on, and the build then compiles the routine as it would
    # have had nothing run. So a fault is found, and worded, by the compiled way alone.
    # `VBLANK_UNPACK=compiled` turns the plain way off.
    #
    # ### In a child process
    #
    # Watching the run (NumberWatch) takes a trace, and a trace with no one target stops Ruby's JIT
    # helping the whole process from then on (docs/plain-ruby-compiler/watching-setup.md, "What a
    # trace does to Ruby"). So the run is made in a forked child (ForkedRun), whose trace goes with
    # it, and so does anything the routine changed in the game's objects. Where no child can be
    # forked (Windows, or a Ractor other than the main one), the routine is compiled.
    #
    # Method: our own, a fast path that checks as it goes and falls back. Nothing found for running
    # a compiled routine's source on the host instead.
    class PlainUnpacking
      # Stops a run. Not a StandardError, so a `rescue` in the routine does not take it.
      class GiveUp < Exception # rubocop:disable Lint/InheritException
      end

      # The numbers a game holds. A Range answers for both ends in one call, which counts where
      # every call is watched.
      WHOLE_NUMBERS = (IR::Int32::MIN..IR::Int32::MAX)
      SETTING = "VBLANK_UNPACK"
      # Where the thread running a routine keeps why a stand-in stopped it.
      STOPPED_FOR = :vblank_plain_stopped_for
      OFF = :vblank_plain_unpacking_off
      ANY_BUILDER = :vblank_plain_unpacking_on_any_builder
      # The most processor time a run may take before the routine is compiled instead. It bounds
      # what a run that ends in giving up can waste, and is a good way below what compiling a
      # routine that big costs: every call of a run is watched, so a big port's takes tens of
      # seconds here and minutes compiled.
      MOST_SECONDS = 90
      # The child is killed after this long by the clock: a run that shows the watch nothing (an
      # empty loop), or waits for a lock no thread of the child will give back.
      STUCK_SECONDS = 180

      # What a run gives: each slot's bytes by name, or why it was given up, and the files the
      # routine was built from (RoutineFiles). +files+ is nil where nothing of the run is to be
      # kept: a child that gave no answer, or a run that ran out of time.
      Result = Data.define(:slot_bytes, :given_up, :files)

      # Whether the game +builder+ builds tries the plain way: a game on the compiler, unless it is
      # turned off.
      def self.taken_by?(builder, env: ENV)
        return false if Ractor.current[OFF] == true || env[SETTING] == "compiled"

        Ractor.current[ANY_BUILDER] == true || RubyCompiler.compiling?(builder)
      end

      # How the game +builder+ builds rounds `/` and `%` (RubyCompiler::Settings#division).
      def self.division_of(builder) = RubyCompiler.compiling?(builder) ? builder.compiler_settings.division : :floor

      # Runs the block with the plain way off in this Ractor, as `VBLANK_UNPACK=compiled` turns it
      # off for a process.
      def self.turned_off(&) = with_switch(OFF, &)

      # Runs the block with the plain way taken by a builder that is not on the compiler too, so a
      # test holds it to every routine declared on one (the pack games' registry).
      def self.on_any_builder(&) = with_switch(ANY_BUILDER, &)

      def self.with_switch(switch)
        saved = Ractor.current[switch]
        Ractor.current[switch] = true
        yield
      ensure
        Ractor.current[switch] = saved
      end
      private_class_method :with_switch

      # Stops a run for +reason+. The reason is kept as well as raised, so a `rescue` or an
      # `ensure` of the routine's that stops the exception on its way out does not lose it.
      def self.give_up(reason)
        Thread.current[STOPPED_FOR] ||= reason
        raise GiveUp, reason
      end

      # Gives the run up unless +value+ is a number a game can hold.
      def self.check_number(value)
        return if Integer === value && WHOLE_NUMBERS === value # rubocop:disable Style/CaseEquality -- a value may be a BasicObject

        give_up(Integer === value ? "a verb is given a number past 32 bits" : "a verb is given what is no whole number") # rubocop:disable Style/CaseEquality -- as above
      end

      # +declaration+ is the routine (a RoutineDeclaration), +game+ the Builder declaring the pack,
      # +copy_bytes+ the player's copy and +copied+ the bytes of each slot copied as it is, by name.
      def initialize(declaration, game:, copy_bytes:, copied:)
        @declaration = declaration
        @game = game
        @copy_bytes = copy_bytes
        @copied = copied
      end

      # Runs the routine in a child process (a Result). Must be called where ForkedRun.possible?.
      def run_in_child
        answer = ForkedRun.call(seconds: STUCK_SECONDS) { run_recording_files }
        return answer unless answer.is_a?(ForkedRun::Failed)

        Result.new(slot_bytes: nil, given_up: answer.reason, files: nil)
      end

      private

      def run_recording_files
        read, result = FilesRead.recording { run_here }
        # Another build, on a machine less busy, may finish: it must try again.
        return result if @watch&.out_of_time?

        result.with(files: RoutineFiles.recorded(read: read, blocks: @declaration.blocks))
      end

      def run_here
        return given_up("a slot or a part has pieces:") if pieces?

        run_routines
      rescue GiveUp => e
        given_up(e.message)
      rescue StandardError, ScriptError, SystemStackError, SystemExit => e
        given_up("it raises #{e.class}: #{e.message.lines.first&.strip}")
      end

      def pieces? = @declaration.slots.any?(&:pieced?) || @declaration.routines.any?(&:pieced?)

      def given_up(reason) = Result.new(slot_bytes: nil, given_up: reason, files: nil)

      def run_routines
        slots = @declaration.slots
        places = Unpacking.places_of(slots)
        list = PlainByteList.new(slots.sum(&:byte_size))
        @copied.each { |name, bytes| list.splice(places.fetch(name), bytes) }
        building = UnpackingPartBuilding.new(@declaration.routines)
        state = PlainCopyState.new(@copy_bytes, release: @declaration.release, building: building,
                                                bytes_done: @copied.values.sum(&:bytesize),
                                                counts_each_slot: slots.any?(&:costly?))
        writers = slots.each_with_index.to_h { |slot, number| [slot.name, PlainSlotBytes.new(list, slot, places.fetch(slot.name), number: number)] }
        @watch = NumberWatch.new(seconds: MOST_SECONDS, division: PlainUnpacking.division_of(@game))
        outside = OutsideState.new(@declaration.blocks)
        Thread.current[STOPPED_FOR] = nil
        run_watched(building, PlainCopyReader.new(state), PlainPack.new(writers))
        reason = @watch.reason || Thread.current[STOPPED_FOR] || change_outside(outside)
        return given_up(reason) if reason

        Result.new(slot_bytes: slots.to_h { |slot| [slot.name, list.bytes.byteslice(places.fetch(slot.name), slot.byte_size)] },
                   given_up: nil, files: nil)
      end

      def change_outside(outside)
        changed = outside.first_change
        changed && "it changes what #{changed} holds, which was made outside it"
      end

      # The parts, one after another, each run on the builder's stand-in as the compiled way runs it
      # on the builder.
      def run_watched(building, copy, pack)
        builder = PlainRoutineBuilder.new(@game)
        release = @declaration.release.name
        @watch.watching do
          @declaration.routines.each do |routine|
            building.enter(routine)
            builder.instance_exec(copy, pack, release, &routine.block)
          end
        end
      end
    end

    # One plain run of a routine as the build takes it: the Pack it made, or why it was given up,
    # and the files the routine was built from (RoutineFiles).
    PlainRun = Data.define(:pack, :given_up, :files)
  end
end
