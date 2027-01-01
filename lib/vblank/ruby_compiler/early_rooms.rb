# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The rooms of many slots a game will need, found from what setup made, so that a chain of
    # objects that hold each other costs one reading and not one for each class.
    #
    # An object in a room holds another object as the number of its slot, so once a class needs a
    # room, each class its objects hold needs one too, and a reading finds only the next one. So
    # where a reading finds that a class needs a room, the objects setup made of it are followed
    # through their instance variables and Struct members, and the next reading gives each class met
    # a room.
    #
    # A field that setup shows holding objects of two classes holds one of several objects, which a
    # room of neither class gives, so no room is guessed through it.
    #
    # The settled build checks each room found this way: a field of a room, of a class the build
    # needed a room for, must hold that class and no other. A room it does not bear out is dropped,
    # with those reached only through it, and not looked for again: the game is read on from where
    # it stood before the first early room, with the others. Where a reading with early rooms stops,
    # which of them is why is not known, and they are all dropped.
    #
    # Method: our own. It decides from the objects setup made, never from a name.
    class EarlyRooms
      # The most classes it gives rooms to.
      CLASS_LIMIT = 32

      # The field +field+ of an object of the class named +holder+ held, in setup, an object of the
      # class named +held+.
      Link = Data.define(:holder, :field, :held)

      # What the next reading would have started with, had no room been found early.
      Plain = Data.define(:known, :played_onces, :changing_sites, :room_classes, :watched_locals)

      # The names of the classes given rooms early, the Links they were found by, and the Plain
      # state before the first, or nil where there is none.
      attr_reader :classes, :links, :plain

      def initialize(classes: Set.new.freeze, links: [].freeze, plain: nil, looking: true, dropped: Set.new.freeze)
        @classes = classes
        @links = links
        @plain = plain
        @looking = looking
        @dropped = dropped
      end

      NONE = Ractor.make_shareable(new)                 # None found yet
      OFF = Ractor.make_shareable(new(looking: false))  # None is looked for

      def any? = !classes.empty?

      def looking? = @looking

      # These and what is found from the objects setup made, as +places+ holds them, of the classes
      # named in +roots+, which the next reading gives rooms to for the first time. +plain+ is what
      # that reading would start with, its rooms included.
      def widened(places, roots, plain:)
        return self if !looking? || roots.empty?

        found = walk(places, roots, roomed: plain.room_classes)
        return self if found.empty?

        EarlyRooms.new(classes: (classes | found.map(&:held)).freeze, links: (links | found).freeze, plain: @plain || plain,
                       dropped: @dropped)
      end

      # The names of the classes given rooms early that the settled build on +builder+ does not bear
      # out, with those reached only through them.
      def unconfirmed(builder)
        return Set.new unless any?

        rooms = builder.object_rooms.to_h { |room| [RubyCompiler.class_name(room.kind), room] }
        confirmed = rooms.keys.to_set - classes
        links.size.times do
          links.each { |link| confirmed << link.held if confirmed.include?(link.holder) && rooms[link.holder]&.holds_only?(link.field, link.held) }
        end
        classes - confirmed
      end

      # These without the rooms of the classes named in +gone+, which are not looked for again.
      def without(gone)
        left = links.reject { |link| gone.include?(link.holder) || gone.include?(link.held) }
        EarlyRooms.new(classes: (classes - gone).freeze, links: left.freeze, plain: @plain, dropped: (@dropped | gone).freeze)
      end

      private

      # A Link for each field met that holds an object of a class with no room in +roomed+ and none
      # here, following the fields of the setup-made objects of the classes named in +roots+.
      private def walk(places, roots, roomed:)
        objects = setup_objects(places.local_objects).group_by { |object| RubyCompiler.class_name(object.class) }
        queue = roots.to_a
        met = Set.new
        links = Set.new
        until queue.empty?
          holder = queue.shift
          fields_of_one_class(objects.fetch(holder, [])).each do |field, value|
            next unless held_in_a_room?(value)

            name = RubyCompiler.class_name(value.class)
            next if roomed.include?(name) || classes.include?(name) || @dropped.include?(name)
            next if !met.include?(name) && met.size >= CLASS_LIMIT

            queue << name if met.add?(name)
            links << Link.new(holder: holder, field: field, held: name)
          end
        end
        links.to_a
      end

      # Each field and value of +objects+, without the fields that hold objects of two classes.
      private def fields_of_one_class(objects)
        pairs = objects.flat_map { |object| Kinds::MadeVariable.fields_of(object).to_a }
        several = pairs.group_by(&:first).select { |_, held| held.filter_map { |_, value| value && RubyCompiler.class_name(value.class) }.uniq.size > 1 }
        pairs.reject { |field, _| several.key?(field) }
      end

      # The objects of the game's classes reached from +roots+ through Arrays, Hashes, Struct
      # members and instance variables, each once.
      private def setup_objects(roots)
        seen = {}.compare_by_identity
        queue = roots.dup
        found = []
        until queue.empty?
          object = queue.shift
          next if seen.key?(object)

          seen[object] = true
          case object
          when Array then queue.concat(object.grep_v(Numeric))
          when Hash then queue.concat(object.values)
          else
            next unless games_own?(object)

            found << object
            queue.concat(Kinds::MadeVariable.fields_of(object).map { |_, value| value })
          end
        end
        found
      end

      # Is +object+ of a class the game's own code defines? Ruby cannot say where a class with no
      # constant name, or one inside a module with none (`#<Module>::Thing`), was written.
      private def games_own?(object)
        name = RubyCompiler.class_name(object.class) if Kernel === object # rubocop:disable Style/CaseEquality -- a BasicObject answers no `class`
        return false if name.nil? || name.start_with?("#")

        file, = Object.const_source_location(name)
        !file.nil? && RubyCompiler.game_code_path?(file)
      end

      # Is +value+ an object that a field of a room's object holds by the number of a slot: one of a
      # class of the game's own, that is no record, is not drawn as a sprite, and keeps no Array or
      # Hash of its own, which a room's object cannot?
      private def held_in_a_room?(value)
        return false unless Kernel === value # rubocop:disable Style/CaseEquality -- a BasicObject answers no `is_a?`
        return false unless Kinds::MadeVariable.keepable?(value) && !value.is_a?(Data) && !Kinds::MadeVariable.record_value?(value)

        games_own?(value) && DSL::StructSettings.drawing_of(value.class).empty? && !holds_collection?(value)
      end

      private def holds_collection?(object)
        Kinds::MadeVariable.fields_of(object).any? { |_, value| value.is_a?(Array) || value.is_a?(Hash) }
      end
    end
  end
end
