# frozen_string_literal: true

module VBlank
  module DSL
    # The settings a Struct's block gives an Array of it kept as a pool (DSL::StructArray), read
    # as Ruby class macros:
    #
    #     Spark = Struct.new(:x, :y, :vy) do
    #       drawn_as :spark       # each thing is a sprite at its x and y
    #       narrow :x, :y         # each kept in a half word
    #     end
    #
    # Each is a private method of every Struct and Data class (Macros, extended into both at the
    # foot of this file), and the class keeps what it was given in a constant, as
    # `game_variables` names are kept (InstanceVariables.name_in_module), so any Ractor that
    # builds a game can read it.
    module StructSettings # :nodoc:
      # The constant a class keeps its look in, as the keywords `pool` takes.
      DRAWING_CONSTANT = :VBLANK_DRAWN_AS

      # The constant a class keeps its narrow fields in, as `pool`'s `widths:`.
      WIDTHS_CONSTANT = :VBLANK_NARROW_FIELDS

      # The constant a class a game block made keeps the name it was given in.
      NAME_CONSTANT = :VBLANK_NAME

      # What `drawn_as` takes besides a picture's name: `pool`'s settings for a thing's look,
      # and the layer each thing stands in.
      DRAWING_SETTINGS = %i[facing frames rate layer].freeze

      # The widths `narrow` takes for a field.
      WIDTHS = %i[byte half unsigned_half].freeze

      # On a Struct `drawn_as` a picture: tells a build that is setting up each thing made, so an
      # Array of them is drawn where it was made (RubyCompiler::PerFrameVerbs#note_thing_made).
      # It is on `new` and `[]`, not on `initialize`, which the compiler reads as the game wrote it.
      module MadeThing
        def new(...) = StructSettings.note_made(super)

        def [](...) = StructSettings.note_made(super)
      end

      # On the things themselves. `dup` and `clone` make one without `new`, and both call
      # `initialize_copy`, so a copy is noted where the game made it.
      module MadeCopy
        private def initialize_copy(source)
          super
          StructSettings.note_made(self)
        end
      end

      # Is +thing+ one of a Struct `drawn_as` a picture?
      def self.drawn_thing?(thing) = Struct === thing && !drawing_of(thing.class).empty?

      def self.note_made(thing)
        building = Builder::Session.builder
        building.note_thing_made(thing) if building.respond_to?(:note_thing_made)
        thing
      end

      # `drawn_as` and `narrow`, the class macros of a Struct's block. They only keep settings,
      # which needs no rewrite, so they work in any file: one a game brings in with
      # `require_relative` too.
      module Macros
        private

        # `drawn_as :spark`, or `drawn_as facing: { left: [...], right: [...] }, rate: 8`: each
        # thing is a sprite at its x and y, showing that picture. `layer: :swimmers` stands each
        # in that layer of the stack.
        def drawn_as(image = nil, **settings)
          keep_setting(DRAWING_CONSTANT, StructSettings.drawing(self, image, settings))
          singleton_class.prepend(MadeThing)
          prepend(MadeCopy)
          # A Struct a game's setup makes as it builds is known to that build by its name (RubyCompiler::PerFrameVerbs#class_named).
          building = Builder::Session.builder
          building.note_drawn_class(self) if building.respond_to?(:note_drawn_class)
          nil
        end

        # `narrow :x, :y` keeps each in a half word; `narrow x: :byte` names the width.
        def narrow(*fields, **widths)
          keep_setting(WIDTHS_CONSTANT, StructSettings.widths_of(self).merge(StructSettings.widths(fields, widths)))
        end

        # Must replace the constant, never change what it holds: it is frozen so that every
        # Ractor may read it.
        def keep_setting(constant, settings)
          remove_const(constant) if const_defined?(constant, false)
          const_set(constant, Ractor.make_shareable(settings))
          nil
        end
      end

      module_function

      # What `drawn_as` keeps on +owner+, as `pool`'s keywords.
      def drawing(owner, image, settings)
        refuse_drawn_data!(owner)
        refuse_unknown_drawing!(settings)
        refuse_non_hash_facing!(settings[:facing])
        refuse_no_place!(owner) unless (%i[x y] - owner.members).empty?
        settings.merge(image.nil? ? {} : { image: image })
      end

      # What `narrow` keeps, as `pool`'s `widths:`.
      def widths(fields, widths)
        chosen = fields.to_h { |field| [field.to_sym, :half] }.merge(widths)
        chosen.each_value { |width| refuse_unknown_width!(width) }
        chosen
      end

      # +kind+, made in a game block and given to the constant +name+ there, which the block
      # keeps as a local of its own: it keeps the name for messages.
      def own_class(name, kind)
        kind.const_set(NAME_CONSTANT, name.to_s.freeze) if kind.is_a?(Module) && !kind.const_defined?(NAME_CONSTANT, false)
        kind
      end

      # The name a game gave +kind+, as it wrote it: `Spark` for `Sparks::Spark`.
      def name_of(kind)
        return kind.const_get(NAME_CONSTANT) if kind.const_defined?(NAME_CONSTANT)

        kind.name&.split("::")&.last || "Struct"
      end

      # The look +kind+ and the classes it is made from set, as `pool`'s keywords.
      def drawing_of(kind, constant: DRAWING_CONSTANT)
        kind.ancestors.reverse.each_with_object({}) do |each_module, set|
          set.merge!(each_module.const_get(constant, false)) if each_module.const_defined?(constant, false)
        end
      end

      # The narrow fields +kind+ sets, as `pool`'s `widths:`.
      def widths_of(kind) = drawing_of(kind, constant: WIDTHS_CONSTANT)

      # The directions a thing faces and the pictures for each, those `drawn_as` leaves out made by
      # turning their opposite's: facing left is facing right mirrored, facing down is facing up
      # turned upside down, and the other way round. The build turns each picture, so a direction
      # left out costs no art.
      def turned_facing(builder, facing)
        turns = { left: [:right, :mirror], right: [:left, :mirror], down: [:up, :upside_down], up: [:down, :upside_down] }
        turned = turns.filter_map do |direction, (opposite, turn)|
          next if facing.key?(direction) || !facing.key?(opposite)

          [direction, turned_pictures(builder, facing[opposite], turn)]
        end
        facing.merge(turned.to_h)
      end

      # +pictures+, a picture's name or a list of them, each turned by +turn+, Builder#mirror or
      # Builder#upside_down.
      def turned_pictures(builder, pictures, turn)
        return pictures.map { |picture| turned_pictures(builder, picture, turn) } if pictures.is_a?(Array)

        turn == :mirror ? builder.mirror(pictures) : builder.upside_down(pictures)
      end

      # Stop the build with +message+ and the line of the game that asked.
      def refuse_game_code!(message)
        Refused.refuse_at_author_line!(message)
      end

      def refuse_unknown_drawing!(settings)
        unknown = settings.keys - DRAWING_SETTINGS
        return if unknown.empty?

        refuse_game_code!("`drawn_as` does not take `#{unknown.first}:`. It takes a picture's name, and " \
                                "`facing:`, `frames:`, `rate:` and `layer:`.")
      end

      # A drawn thing's `x` and `y` change as the game plays, and a Data's never do: taken, it was
      # never shown.
      def refuse_drawn_data!(owner)
        return unless owner <= Data

        refuse_game_code!("`drawn_as` does not take a Data. A drawn thing moves and changes as the game " \
                                "plays, and a Data never changes. To fix this, write `Struct.new` in place of " \
                                "`Data.define`.")
      end

      def refuse_non_hash_facing!(facing)
        return if facing.nil? || facing.is_a?(Hash)

        refuse_game_code!("`drawn_as`'s `facing:` takes each direction and its picture, such as " \
                                "`facing: { left: :fish_left }`, and it was given #{facing.inspect}.")
      end

      def refuse_no_place!(owner)
        missing = (%i[x y] - owner.members).map { |field| "`#{field}`" }.join(" or ")
        refuse_game_code!("`drawn_as` shows each thing as a sprite at its `x` and `y`, and " \
                                "#{name_of(owner)} has no #{missing}. To fix this, add the fields `:x` and `:y` " \
                                "to `Struct.new`.")
      end

      def refuse_unknown_width!(width)
        return if WIDTHS.include?(width)

        refuse_game_code!("`narrow` takes `:byte`, `:half` or `:unsigned_half` for a field, and it was given #{width.inspect}.")
      end
    end
  end
end

Struct.extend(VBlank::DSL::StructSettings::Macros)
Data.extend(VBlank::DSL::StructSettings::Macros)
