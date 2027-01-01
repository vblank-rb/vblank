# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # Which scenes of a program read a level at a time are levels, and what follows from that for
      # any console that reads them: which sprites can be read with their level, what memory names
      # but reads only while one level is up, and which levels stay in memory.
      #
      # How the program's bytes are split into levels is LevelPieces, and which level follows
      # which is LevelOrder.
      class LevelScenes
        # The most bytes of scenes that stay in memory for being small, so that going to a pause
        # screen or a menu and back reads nothing. What stays is read before the game's first
        # picture, whether its scene is ever played or not, and takes memory from then on, so only
        # what is small is worth that.
        MOST_KEPT_SCENE_BYTES = 128 * 1024

        # +scenes+ is every scene's routine name, +kept+ those that stay in memory, and +handover+
        # the program's (IR::SceneHandover).
        def initialize(scenes:, kept:, handover:)
          @levels = scenes - kept.to_a
          @handover = handover
        end

        # The scenes read from storage as they start, in the order of the scenes.
        attr_reader :levels

        def level?(scene) = @levels.include?(scene)

        # Whether the tables naming each scene's sprites, and so their pictures, are read with the
        # scene's level. Not where the game waits part way through a pass: such a wait can come
        # before the pass places the sprites of the level it just read, and draws those of the
        # level before, as the interpreter shows them. Their pictures must still be there.
        def sprites_with_level?
          return @sprites_with_level if defined?(@sprites_with_level)

          @sprites_with_level = !@handover.first_wait_within_pass # a walk of the program, asked for each sprite
        end

        # The level that holds everything a run of sprites reads, where +scenes+, each sprite's,
        # are all one level and sprites are read with their level; nil otherwise. A sprite of no
        # scene is nil among them.
        def level_of_sprites(scenes)
          scene = only_one(scenes.uniq)
          scene if sprites_with_level? && level?(scene)
        end

        # Whether the background +bg+ is its level's alone: its scene is a level and puts it up as
        # it takes over, and it is never up while another scene's lines run.
        def own_background?(bg)
          level?(bg.scene) && @handover.arrival(bg.scene).scenery.any? { |own| own.equal?(bg) } &&
            !@handover.picked_from_other_scenes?(bg.scene)
        end

        # Of +table_scenes+, the scenes of the sprites each table serves as {scene => true} by the
        # table's label, the tables one scene's sprites alone read, as [label, scene]. None where
        # sprites are not read with their level.
        def own_sprite_tables(table_scenes)
          return [] unless sprites_with_level?

          table_scenes.filter_map do |label, scenes|
            scene = only_one(scenes.keys)
            [label, scene] if scene
          end
        end

        # What code in memory names but reads only while one level is up (LevelPieces.split's
        # claims), as the level's scene by label: of +named+, [label, scene] pairs, those whose
        # scene is a level.
        def claims(named) = named.to_h.select { |_label, scene| level?(scene) }

        # A build with levels kept in memory: the block builds with as many of +staying+, from the
        # front, as it can, and answers nil where that many do not build. Nil where none does.
        def self.build_keeping_most(staying)
          staying.length.downto(1) do |count|
            built = yield(staying.first(count))
            return built if built
          end
          nil
        end

        private

        # The one thing +items+ holds, or nil where it holds none or more than one: a nil among two
        # is still one of the two.
        def only_one(items) = (items.first if items.size == 1)
      end
    end
  end
end
