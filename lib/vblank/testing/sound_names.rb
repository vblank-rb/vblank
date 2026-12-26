# frozen_string_literal: true

module VBlank
  module Testing
    # The names a test can ask for a game's sounds and songs by (PlaySounds): the names the game
    # gave them. A sound of a list made with `songs` or `sound_effects` answers to its key, :coin,
    # to its full name, :"sfx.coin", and the list's name, :sfx, asks for any sound of it.
    #
    # +asks+ is each name a test can ask for => the sounds it means, by the program's names.
    # +ambiguous+ is each name two sounds have => those two or more. +shown+ is the program's name
    # of a sound => the name a failure calls it by.
    SoundNames = Data.define(:asks, :ambiguous, :shown)

    class SoundNames
      # The names of the sounds of +program+.
      def self.of(program)
        nodes = program.walk.to_a
        lists = nodes.select { |node| %i[song_list sound_effect_list].include?(node.kind) }
        lists = lists.to_h { |node| [node.name, node.kind == :song_list ? node.songs : node.effects] }
        plain = plain_names(nodes, lists.values.flatten)

        asks = plain.to_h { |name| [name, [name]] }
        lists.each do |list, members|
          asks[list] ||= members
          members.each { |member| asks[member] = [member] }
        end
        ambiguous = add_keys!(asks, lists, plain)
        new(asks: asks, ambiguous: ambiguous, shown: shown_names(asks, lists, plain))
      end

      # The sounds with a name of their own. A recording that a song plays its notes with is not
      # one, unless the game plays it by itself too.
      def self.plain_names(nodes, members)
        instruments = nodes.select { |node| node.kind == :song }.flat_map { |node| node.voices.filter_map(&:instrument) }
        played = nodes.select { |node| node.kind == :play_sample }.map(&:name)
        nodes.filter_map do |node|
          case node.kind
          when :song then node.name unless members.include?(node.name)
          when :define_sound then node.name
          when :sample then node.name unless instruments.include?(node.name) && !played.include?(node.name)
          when :beep then node.tone if node.tone.is_a?(Symbol)
          when :noise then node.preset
          end
        end.uniq
      end

      # Adds to +asks+ the key of each sound of a list that only one sound has, and gives back the
      # keys two sounds have. An Array's keys are numbers, which name nothing.
      def self.add_keys!(asks, lists, plain)
        keyed = Hash.new { |hash, key| hash[key] = [] }
        lists.each do |list, members|
          members.each do |member|
            key = member.to_s.delete_prefix("#{list}.")
            keyed[key.to_sym] << member unless key.match?(/\A\d+\z/)
          end
        end

        keyed.each_with_object({}) do |(key, members), ambiguous|
          meant = plain.include?(key) ? [key, *members] : members
          if meant.size == 1
            asks[key] = meant
          else
            asks.delete(key)
            ambiguous[key] = meant
          end
        end
      end

      def self.shown_names(asks, lists, plain)
        shown = plain.to_h { |name| [name, name] }
        lists.each do |list, members|
          members.each do |member|
            key = member.to_s.delete_prefix("#{list}.").to_sym
            shown[member] = asks[key] == [member] ? key : member
          end
        end
        shown
      end
      private_class_method :plain_names, :add_keys!, :shown_names

      # The name a failure calls the sound +name+ of the program by.
      def show(name) = shown.fetch(name, name).inspect

      def listed = shown.values.map(&:inspect).join(", ")
    end
  end
end
