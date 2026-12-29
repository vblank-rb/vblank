# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What the places a helper keeps an object in held at one moment, which tells what a scene's
    # `initialize` made that something outside the scene still holds.
    #
    # Ruby makes a scene again with `start_over`, and a scene's `initialize` runs again. Most of
    # what it makes is new the second time. An object a helper keeps for itself is not:
    # `@shared ||= Thing.new` hands back the object it made the first time, so it is no part of the
    # scene, and putting it back as `initialize` left it would be wrong.
    #
    # ### The slots
    #
    # A slot is a place that outlives the scene:
    #
    # - a global;
    # - a class variable, an instance variable or a constant of a class or module the game wrote,
    #   nested ones too;
    # - a key of the thread's own storage (`Thread.current[:key]`).
    #
    # An object is reached from a slot when the slot holds it, or holds an Array or Hash that holds
    # it, or one that holds that: two containers down. Only a main Ractor can read a global or a
    # constant of a class another Ractor made, so another Ractor sees the thread's storage alone.
    # What a Ractor keeps in its own storage (`Ractor.current[:key]`) cannot be listed, so an
    # object kept there is not seen.
    #
    # ### What a snapshot costs
    #
    # A snapshot keeps what each slot holds (by identity) and how many entries an Array or Hash
    # slot has. It looks inside no container, so a table of a thousand rows a game keeps in a
    # constant costs one slot. Only the slots that changed between two snapshots (#reaching) are
    # looked into, and what an object that a slot holds directly keeps in its own Array fields
    # (`Roster#items`) is counted, which is a few fields for each slot.
    #
    # ### What a scene made that a slot holds
    #
    # #reaching tells, of the objects a scene's `initialize` made, which a slot now reaches, and
    # every slot that does. How the slot came to hold each is not told here: a line written one
    # way or another cannot be read completely, so each is unsure, and the build
    # refuses one whose fields the game changes.
    #
    # ### An Array a scene adds to
    #
    # An Array a slot holds, or that an object a slot holds directly keeps in a field, that grows
    # during `initialize` (`Enemy.all << self`) is listed (#appended_since). Ruby adds another
    # entry each time the scene is made, and the console does not, so the build refuses where a
    # part can start over.
    #
    # Method: our own. Nothing read restarts a program from a chosen point, as `start_over` does
    # (docs/research/ruby-compiler-prior-art.md, 9).
    class MemoSlots
      # One place: +holder+ is a class or module, :global or :thread, and +name+ is the variable or
      # constant's name, the global's, or the thread-storage key.
      Slot = Data.define(:holder, :name) do
        # How a person would name the place.
        def words
          return "`#{name}`" if holder == :global
          return "the thread's `#{name.inspect}`" if holder == :thread

          name.start_with?("@") ? "`#{holder.name}`'s `#{name}`" : "`#{holder.name}::#{name}`"
        end
      end

      # An object that slots reach, +words+ naming the first of them and +slots+ every one.
      Gain = Data.define(:words, :object, :slots)

      # An Array that gained elements, +words+ naming the slot it is reached from.
      Listed = Data.define(:words, :object)

      # What every slot holds now: those of +modules+ (the classes and modules of the game,
      # HeldBy.game_modules), the globals and the thread's storage.
      def self.now(modules)
        new.tap { |slots| slots.read(modules) }
      end

      def initialize
        @held = {}
        @sizes = {}
        @inner = {}
        @arrays = {}.compare_by_identity
      end

      # How many slots were read.
      def size = @held.size

      # Reads the slots of +modules+ and the places that are not in one, the size of each Array or
      # Hash they hold and the length of each Array a slot holds, or holds in a field or a Hash.
      def read(modules)
        read_globals
        read_thread_storage
        modules.each { |kind| read_module(kind) }
        @held.each { |slot, value| note_size_and_arrays(slot, value) }
      end

      # The objects in +made+ (an identity Hash keyed by object) that a slot reaches, each once,
      # with every slot that does. Only the slots that differ from +earlier+ (a MemoSlots) are
      # looked into: a slot that holds the same object, with as many entries, cannot have gained
      # one.
      def reaching(made, earlier)
        found = {}.compare_by_identity
        @held.each do |slot, value|
          next unless changed_since?(earlier, slot, value)

          reachable_from(value).each do |object|
            next unless made.key?(object)

            slots = (found[object] ||= [])
            slots << slot unless slots.include?(slot)
          end
        end
        found.map { |object, slots| Gain.new(words: slots.first.words, object: object, slots: slots) }
      end

      # The Arrays that have more elements now than in +earlier+ (a MemoSlots) and were there then.
      def appended_since(earlier)
        @arrays.filter_map do |array, (words, _)|
          before = earlier.length_of(array)
          next unless before && Array.instance_method(:size).bind_call(array) > before

          Listed.new(words: words, object: array)
        end
      end

      # How many elements +array+ had when read, nil where it was not found.
      def length_of(array) = @arrays[array]&.last

      # What the slots held.
      def values = @held.values

      # What +slot+ held, nil where it held nothing.
      def held_in(slot) = @held[slot]

      # How many entries the Array or Hash in +slot+ had, nil where it held neither.
      def entries_in(slot) = @sizes[slot]

      # Which Arrays and Hashes the container in +slot+ held, and how many entries each had: a pair
      # of an identity and a size for each, nil where the slot held no container.
      def containers_in(slot) = @inner[slot]

      private

      def changed_since?(earlier, slot, value)
        (!value.nil? && !earlier.held_in(slot).equal?(value)) ||
          earlier.entries_in(slot) != @sizes[slot] || earlier.containers_in(slot) != @inner[slot]
      end

      # Remembers how many entries +value+ has, and the Arrays it is or holds: for a Hash its
      # values, and for an object its fields.
      def note_size_and_arrays(slot, value)
        return if immediate?(value)

        if array?(value)
          @sizes[slot] = Array.instance_method(:size).bind_call(value)
          remember_array(slot, value)
          note_containers_in(slot, value)
        elsif hash?(value)
          @sizes[slot] = Hash.instance_method(:size).bind_call(value)
          # A Hash that cannot change has no Array of its own to grow.
          members(value).each { |member| remember_array(slot, member) if array?(member) } unless value.frozen?
          note_containers_in(slot, value)
        else
          fields_of(value).each { |field| remember_array(slot, field) if array?(field) }
        end
      end

      # Remembers each Array and Hash +container+ holds (one level down, the containers and never
      # a row's fields) by identity and size, so a memo filled inside one is seen where the slot
      # itself holds the same object. A container that cannot change is not opened: the table a
      # game keeps frozen costs nothing, however many rows it has.
      def note_containers_in(slot, container)
        return if container.frozen?

        inner = members(container).filter_map do |member|
          next unless array?(member) || hash?(member)

          [looked_at(member).__id__, entries_of(member)]
        end
        @inner[slot] = inner
      end

      def entries_of(container)
        (array?(container) ? Array : Hash).instance_method(:size).bind_call(container)
      end

      def remember_array(slot, array)
        looked_at(array)
        @arrays[array] ||= [slot.words, Array.instance_method(:size).bind_call(array)]
      end

      # +value+ and what it holds, two containers down.
      def reachable_from(value)
        found = [value]
        members(value).each do |inner|
          found << inner
          members(inner).each { |each| found << looked_at(each) }
        end
        found
      end

      def members(value)
        return Array.instance_method(:to_a).bind_call(value) if array?(value)
        return Hash.instance_method(:values).bind_call(value) if hash?(value)

        []
      end

      # Called with each object a snapshot looks at inside a slot's value, which the cost tests
      # count.
      def looked_at(object) = object

      # What the fields of +object+ hold, nothing where Ruby does not let this Ractor read them.
      def fields_of(object)
        Kernel.instance_method(:instance_variables).bind_call(object).map do |name|
          looked_at(Kernel.instance_method(:instance_variable_get).bind_call(object, name))
        end
      rescue Ractor::IsolationError, NameError
        []
      end

      def array?(value) = Array === value # rubocop:disable Style/CaseEquality -- any object, a BasicObject too

      def hash?(value) = Hash === value # rubocop:disable Style/CaseEquality -- as above

      def read_globals
        return unless Ractor.main?

        HeldBy.global_names.each { |name| store(Slot.new(holder: :global, name: name)) { HeldBy.global_value(name) } }
      end

      def read_thread_storage
        thread = Thread.current
        Thread.instance_method(:keys).bind_call(thread).each do |key|
          store(Slot.new(holder: :thread, name: key)) { Thread.instance_method(:[]).bind_call(thread, key) }
        end
      end

      # Kernel's and Module's own methods do the reading, never the module's: a module may answer
      # `constants` with a table of its own.
      def read_module(kind)
        Kernel.instance_method(:instance_variables).bind_call(kind).each do |name|
          store(Slot.new(holder: kind, name: name)) { Kernel.instance_method(:instance_variable_get).bind_call(kind, name) }
        end
        Module.instance_method(:class_variables).bind_call(kind, false).each { |name| store_class_variable(kind, name) }
        Module.instance_method(:constants).bind_call(kind, false).each do |name|
          next if Module.instance_method(:autoload?).bind_call(kind, name, false)

          store(Slot.new(holder: kind, name: name)) { Module.instance_method(:const_get).bind_call(kind, name, false) }
        end
      end

      # Keeps what the class variable +name+ of +kind+ holds. One Ruby raises on, taken over by a
      # superclass's of the same name, is not seen.
      def store_class_variable(kind, name)
        store(Slot.new(holder: kind, name: name)) { Module.instance_method(:class_variable_get).bind_call(kind, name) }
      rescue RuntimeError
        nil
      end

      # Keeps what the block reads for +slot+. A Ractor may not read what another Ractor's class
      # holds, and then the slot is not seen.
      def store(slot)
        @held[slot] = yield
      rescue Ractor::IsolationError, NameError
        nil
      end

      # A value that is nothing to share: a number, a flag, a name, a class.
      NOTHING_TO_SHARE = [NilClass, TrueClass, FalseClass, Numeric, Symbol, Module].freeze
      private_constant :NOTHING_TO_SHARE

      def immediate?(value) = NOTHING_TO_SHARE.any? { |kind| kind === value } # rubocop:disable Style/CaseEquality -- any object, a BasicObject too
    end
  end
end
