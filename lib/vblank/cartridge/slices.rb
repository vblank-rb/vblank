# frozen_string_literal: true

module VBlank
  module Cartridge
    # Named smaller builds of a game, for working on one part of it, as the game names them:
    #
    #   VBlank.game "CAVE", consoles: %i[gba], features: { hero: %i[lamp], lamp: [], bat: [] },
    #                       slices: { hero_room: { features: %i[hero], settings: { room: 2 },
    #                                              starts: { hero_x: 40 } } } do
    #
    # A slice is nothing the build does not already do. `game.slice(:hero_room)` is the same game as
    # `game.with_features(:hero).with_settings(room: 2).starting_with(hero_x: 40)`
    # (Game#with_features, #with_settings, #starting_with), given a name, so the commands can
    # take it (`vblank run game.rb --slice hero_room`) and a person can list it
    # (`vblank slices game.rb`). Game code never asks which slice it is in: it asks `feature?` and
    # `setting` as it always did.
    #
    # A slice is for development. Past its edge the game may stop or show a black screen, and
    # nothing softens that, so a slice is never the game a person ships.
    module Slices
      # What a slice holds: the features it builds alone, the settings it tells the game, and where
      # it starts variables and lists. Each is empty where the slice names none. A slice with no
      # features takes no position on them: alone it builds every feature, and joined with a slice
      # that names features it builds those.
      Slice = Data.define(:features, :settings, :starts)

      KEYS = %i[features settings starts].freeze # The only keys a slice can have

      # Names VBlank keeps for slices of its own, which a game may not use.
      RESERVED = %i[silent].freeze

      # +declared+, the game's `slices:` (or Slices already checked, as a handle passes its own on), checked against the game's +features+ and held shareable:
      # a Hash of Slice by name, in the order the game wrote them.
      def self.refuse_unusable!(declared, features:)
        unless declared.is_a?(Hash)
          raise ArgumentError, "slices: names each slice and what it builds, like " \
                               "`slices: { hero_room: { features: %i[hero] } }`. It was given #{declared.inspect}."
        end

        held = declared.to_h do |name, entry|
          refuse_unusable_name!(name)
          [name, entry.is_a?(Slice) ? entry : refuse_unusable_entry!(name, entry, features)]
        end
        Ractor.make_shareable(held, copy: true)
      end

      # The one Slice that building +names+ together asks for, out of +declared+. Features are
      # joined, and settings and starts are merged. A setting or a start that two slices give with
      # different values is refused, and so is one that +held_settings+ or +held_starts+ (what the
      # handle has already) give with another value.
      def self.join(declared, names, held_settings:, held_starts:)
        features = []
        settings = held_settings.dup
        starts = held_starts.dup
        given_by = {}
        names.each do |name|
          slice = declared.fetch(name) { refuse_unknown!(declared, name) }
          features |= slice.features
          merge_refusing_clash!(settings, slice.settings, name, given_by, "setting", "with_settings")
          merge_refusing_clash!(starts, slice.starts, name, given_by, "start", "starting_with")
        end
        Slice.new(features: features, settings: settings.except(*held_settings.keys), starts: starts.except(*held_starts.keys))
      end

      # The words for one slice, as `vblank slices` lists it: what it builds, then what it tells the
      # game, then where it starts. +features+ is the game's own, to say what each feature brings.
      def self.describe(name, slice, features:)
        parts = []
        unless slice.features.empty?
          built = Features.brought_by(features, slice.features)
          brought = built - slice.features
          words = slice.features.join(", ")
          words += " (+ #{brought.join(', ')})" unless brought.empty?
          parts << "features: #{words}"
        end
        parts << "settings: #{slice.settings.map { |key, value| "#{key}=#{value}" }.join(', ')}" unless slice.settings.empty?
        parts << "starts: #{slice.starts.map { |key, value| "#{key}=#{value.inspect}" }.join(', ')}" unless slice.starts.empty?
        parts << "the whole game" if parts.empty?
        "#{name}  #{parts.join('; ')}"
      end

      def self.refuse_unusable_name!(name)
        unless name.is_a?(Symbol)
          raise ArgumentError, "A slice is named by a Symbol, like `hero_room:`. It was named #{name.inspect}."
        end
        return unless RESERVED.include?(name)

        raise ArgumentError, "The slice name :#{name} is VBlank's own. To fix this, give your slice another name."
      end
      private_class_method :refuse_unusable_name!

      def self.refuse_unusable_entry!(name, entry, features)
        unless entry.is_a?(Hash)
          raise ArgumentError, "The slice :#{name} must say what it builds, like `#{name}: { features: %i[hero] }`. " \
                               "It was given #{entry.inspect}."
        end
        unknown = entry.keys - KEYS
        unless unknown.empty?
          raise ArgumentError, "The slice :#{name} has the key :#{unknown.first}. A slice can have only features:, " \
                               "settings: and starts:. To fix this, remove :#{unknown.first}."
        end
        listed = entry.fetch(:features, [])
        unless listed.is_a?(Array) && listed.all?(Symbol)
          raise ArgumentError, "In the slice :#{name}, features: must be a list of feature names, like `%i[hero bat]`. " \
                               "It was given #{listed.inspect}."
        end
        listed.each { |feature| Features.refuse_undeclared!(features, feature, "The slice :#{name} builds the feature :#{feature}") }
        Slice.new(features: listed.dup, settings: hash_of_names!(name, entry, :settings), starts: hash_of_names!(name, entry, :starts))
      end
      private_class_method :refuse_unusable_entry!

      def self.hash_of_names!(name, entry, key)
        given = entry.fetch(key, {})
        unless given.is_a?(Hash) && given.keys.all? { |each| each.is_a?(Symbol) || each.is_a?(String) }
          raise ArgumentError, "In the slice :#{name}, #{key}: must be a Hash of names and values, like " \
                               "`#{key}: { room: 2 }`. It was given #{given.inspect}."
        end
        given.to_h { |each, value| [each.to_sym, value] }
      end
      private_class_method :hash_of_names!

      def self.refuse_unknown!(declared, name)
        if RESERVED.include?(name)
          raise ArgumentError, "The slice :#{name} is VBlank's own, and this version of VBlank does not build it " \
                               "yet. To fix this, remove :#{name} from --slice."
        end
        if declared.empty?
          raise ArgumentError, "The game declares no slices, and the build asks for :#{name}. To fix this, name them where " \
                               "the game is named: `VBlank.game \"NAME\", consoles: ..., slices: { #{name}: { features: [] } }`."
        end
        raise ArgumentError, "The game declares no slice :#{name}. It declares #{declared.keys.map { |known| ":#{known}" }.join(', ')}. " \
                             "To fix this, use one of those names, or add `#{name}: { ... }` to slices:."
      end
      private_class_method :refuse_unknown!

      # Adds +given+ to +into+. Raises where a name is in both with another value, naming who gave
      # each: +given_by+ remembers the slice that gave each name.
      def self.merge_refusing_clash!(into, given, slice_name, given_by, kind, handle_call)
        given.each do |key, value|
          if into.key?(key) && into[key] != value
            before = given_by[[kind, key]]
            who = before ? "The slices :#{before} and :#{slice_name} give" : "The slice :#{slice_name} and #{handle_call} give"
            raise ArgumentError, "#{who} the #{kind} :#{key} two different values (#{into[key].inspect} and " \
                                 "#{value.inspect}). To fix this, name only one of them."
          end
          into[key] = value
          given_by[[kind, key]] ||= slice_name
        end
      end
      private_class_method :merge_refusing_clash!
    end
  end
end
