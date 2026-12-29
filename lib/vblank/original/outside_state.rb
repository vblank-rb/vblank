# frozen_string_literal: true

require "objspace" # What a module reaches, its private constants among it

module VBlank
  module Original
    # What a routine run as plain Ruby (PlainUnpacking) can reach that it did not make, as it was
    # before the run. The compiled way refuses a routine that changes what was made outside it, and
    # the plain way's change would be lost with its child process, so a run that changes any of it
    # is given up.
    #
    #   outside = OutsideState.new(blocks)   # before the run
    #   run_the_routine
    #   outside.first_change                 # nil, or where the changed object was reached from
    #
    # ### What is reached
    #
    # The constants (private ones too), instance variables and class variables of the game's own
    # modules, the global variables, what the routine's blocks see as locals, and everything those
    # hold, through Arrays, Hashes, Structs, Sets, objects' instance variables, what a proc sees and
    # the object it or a Method was made on. VBlank's own objects are not looked into, nor anything
    # frozen all the way down. A thread's locals are not held here: the watch gives a run up that
    # asks for its thread (NumberWatch).
    #
    # An Array or a Hash that a block's local holds, and one inside another, is the routine's to
    # change: the compiled way takes that change too, and the game sees it in neither.
    #
    # ### What is not reached
    #
    # A local closed over by a method made with `define_method`, and state only a C extension keeps,
    # such as how far an open file or a StringIO has been read.
    #
    # Method: our own. A shallow copy of each object reached, compared by identity after the run.
    class OutsideState
      # One thing that must not change: the words for where it was reached from, what reads it as it
      # is now, and what that read before the run.
      Held = Data.define(:reached_from, :read, :items)

      # Globals Ruby sets for itself, which change as a program runs.
      RUBY_GLOBALS = %i[$stdin $stdout $stderr $DEBUG $FILENAME $LOAD_PATH $LOADED_FEATURES $PROGRAM_NAME $VERBOSE].freeze
      GLOBAL_NAME = /\A\$[A-Za-z_]\w+\z/

      # +blocks+ are the routine's (Procs).
      def initialize(blocks)
        @held = []
        @seen = {}.compare_by_identity
        @waiting = []
        reach_globals
        reach_game_constants
        reach_private_top_level
        walk
        # Last, so what a module also holds is held to account as a module's.
        blocks.each { |block| reach_locals(block) }
        walk
      end

      # Where the first thing that is no longer as it was was reached from, or nil.
      def first_change = @held.find { |held| !same_items?(held.items, held.read.call) }&.reached_from

      private

      def same_items?(before, now)
        before.size == now.size && before.each_index.all? { |at| BasicObject.instance_method(:equal?).bind_call(before[at], now[at]) }
      end

      # +object+ waits to be looked into. +own+ is true for what a block's local holds.
      def reach(object, reached_from, own: false) = @waiting << [object, reached_from, own]

      def walk
        until @waiting.empty?
          object, reached_from, own = @waiting.pop
          next if @seen.key?(object) || deeply_frozen?(object)

          @seen[object] = true
          look_into(object, reached_from, own)
        end
      end

      # A module is shareable and can still change.
      def deeply_frozen?(object) = !(Module === object) && Ractor.shareable?(object) # rubocop:disable Style/CaseEquality -- a BasicObject may be held

      def look_into(object, reached_from, own)
        case object
        when Module then hold_module(object, reached_from) if game_module?(object)
        when Array, Hash then look_into_collection(object, reached_from, own)
        when Proc then look_into_proc(object, reached_from, own)
        # The object a Method was taken from is not the routine's to change, wherever it is held.
        when Method then reach(Method.instance_method(:receiver).bind_call(object), reached_from)
        else hold_object(object, reached_from) unless vblank_own?(object)
        end
      end

      # A lambda's locals are the routine's where the lambda is; the object it was made on never is.
      def look_into_proc(block, reached_from, own)
        own ? local_values(block).each { |value| reach(value, reached_from, own: true) } : hold_object(block, reached_from)
        reach(block.binding.receiver, reached_from)
      rescue ArgumentError
        # A proc made in C has no object to read.
      end

      def look_into_collection(collection, reached_from, own)
        read = -> { collection_items(collection) }
        items = read.call
        @held << Held.new(reached_from: reached_from, read: read, items: items) unless own
        items.each { |item| reach(item, reached_from, own: own) }
      end

      # Ruby's own methods, called round a game's subclass that has others of the same names.
      def collection_items(collection)
        return [].concat(collection) if Array === collection # rubocop:disable Style/CaseEquality -- as above

        Hash.instance_method(:keys).bind_call(collection) + Hash.instance_method(:values).bind_call(collection)
      end

      def hold_object(object, reached_from)
        read = -> { object_items(object) }
        hold(reached_from, read)
      end

      def hold(reached_from, read)
        items = read.call
        @held << Held.new(reached_from: reached_from, read: read, items: items)
        items.each { |item| reach(item, reached_from) }
      end

      def object_items(object)
        case object
        when String then [String.instance_method(:hash).bind_call(object)]
        when Struct then Struct.instance_method(:to_a).bind_call(object)
        when Data then Data.instance_method(:to_h).bind_call(object).values
        when Set then Set.instance_method(:to_a).bind_call(object)
        when Proc then local_values(object)
        else instance_variable_items(object)
        end
      end

      # The names and then the values, so a variable first set in the run is a change too.
      def instance_variable_items(object)
        names = Kernel.instance_method(:instance_variables).bind_call(object)
        get = Kernel.instance_method(:instance_variable_get)
        # Reading what another object holds is what this is for.
        names + names.map { |name| get.bind_call(object, name) } # rubocop:disable VBlank/ReachAround
      end

      def local_values(block)
        binding = block.binding
        binding.local_variables.map { |name| binding.local_variable_get(name) }
      rescue ArgumentError
        # A proc made in C has no locals to read.
        []
      end

      # The locals a block can see are the routine's to set again, so only what they hold is held.
      def reach_locals(block)
        binding = block.binding
        binding.local_variables.each do |name|
          reach(binding.local_variable_get(name), "the local `#{name}`", own: true)
        end
      rescue ArgumentError
        nil
      end

      def vblank_own?(object)
        kind = Kernel.instance_method(:class).bind_call(object)
        Module.instance_method(:name).bind_call(kind)&.start_with?("VBlank::")
      end

      def game_module?(mod)
        return false if Class === mod && Class.instance_method(:singleton_class?).bind_call(mod) # rubocop:disable Style/CaseEquality -- as above

        name = Module.instance_method(:name).bind_call(mod)
        return true unless name

        game_constant?(Object, name)
      end

      def game_constant?(owner, name)
        file = owner.const_source_location(name)&.first
        !file.nil? && RoutineFiles.game_file?(file)
      rescue NameError
        false
      end

      def hold_module(mod, reached_from)
        read = -> { module_items(mod) }
        hold(Module.instance_method(:name).bind_call(mod)&.then { |name| "`#{name}`" } || reached_from, read)
      end

      def module_items(mod)
        constants = Module.instance_method(:constants).bind_call(mod, false)
        variables = Module.instance_method(:class_variables).bind_call(mod, false)
        values = constants.map { |name| constant_value(mod, name) }
        instance_variable_items(mod) +
          variables + variables.map { |name| class_variable_value(mod, name) } +
          constants + values + unlisted_values(mod, values)
      end

      # nil for a class variable a superclass's took over, which Ruby raises on every read of, so
      # no routine can read what it holds.
      def class_variable_value(mod, name)
        Module.instance_method(:class_variable_get).bind_call(mod, name)
      rescue RuntimeError
        nil
      end

      # What +mod+ refers to beyond its public constants' +values+, the values of its private
      # constants among it, which `constants` leaves out. In one order each time it is asked.
      def unlisted_values(mod, values)
        public_values = {}.compare_by_identity
        values.each { |value| public_values[value] = true }
        identity = BasicObject.instance_method(:__id__)
        ObjectSpace.reachable_objects_from(mod)
                   .reject { |object| ObjectSpace::InternalObjectWrapper === object || public_values.key?(object) } # rubocop:disable Style/CaseEquality -- a BasicObject may be held
                   .sort_by { |object| identity.bind_call(object) }
      end

      # A private constant of no module's own is one of Object's. Nothing gives its name, so what it
      # holds is reached without one. The strings Object refers to are the paths of loaded files.
      def reach_private_top_level
        read = lambda do
          values = Object.constants.map { |name| constant_value(Object, name) }
          unlisted_values(Object, values).reject { |object| Module === object || String === object } # rubocop:disable Style/CaseEquality -- as above
        end
        items = read.call
        @held << Held.new(reached_from: "a private constant", read: read, items: items)
        items.each { |item| reach(item, "a private constant") }
      end

      # nil for a constant still to be autoloaded, which looking at must not load.
      def constant_value(mod, name)
        return if mod.autoload?(name, false)

        mod.const_get(name, false)
      rescue StandardError, ScriptError
        nil
      end

      def reach_game_constants
        Object.constants.each do |name|
          next if Object.autoload?(name) || !game_constant?(Object, name)

          reach(constant_value(Object, name), "the constant `#{name}`")
        end
      end

      def reach_globals
        names = global_variables.grep(GLOBAL_NAME) - RUBY_GLOBALS
        # A global is read by its name, and eval is the one way to read a name not written out.
        read = -> { names.map { |name| Kernel.eval(name.name) } } # rubocop:disable Security/Eval
        items = read.call
        @held << Held.new(reached_from: "a global variable", read: read, items: items)
        names.zip(items).each { |name, value| reach(value, "the global `#{name}`") }
      end
    end
  end
end
