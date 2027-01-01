# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        class Lowering
          # What a program that reads its levels from the disc (PS1::LevelOverlays) lowers its own
          # way: each scene's arrival is a routine of its own, which is read with the level, and the
          # tables and pictures only one level draws are said to be that level's
          # (Backends::LevelPieces). A program whole in memory is lowered as it always was.
          module Levels
            # The sections of the scenes' routines, where a level starts: every scene's but those
            # kept in memory.
            def level_entries = (@scenes.keys - @kept_scenes.to_a).map { |scene| self.class.routine_label(scene) }

            # The scene whose routine is the section +entry+.
            def scene_of(entry) = @scenes.keys.find { |scene| self.class.routine_label(scene) == entry }

            # The sections of +entry+'s level that the rest of the program calls.
            def level_doors(entry) = [entry, arrival_label(scene_of(entry))]

            # The sections a level can keep to itself (Backends::LevelPieces): the game's routines,
            # its tables and its art. Every other section holds what the runtime keeps pointing at,
            # or writes, after the code that named it has run.
            def ownable_sections
              @section_routines.keys - interrupting_routines - shared_routines +
                @plan.tables_read.map { |table| table_label(table.name) } + @art_sections
            end

            # The routines that can run in the middle of a level's code: the timers' at a frame
            # boundary, and the sprites placed over the picture at a wait.
            def interrupting_routines = [@frame_begins, (Picture::SPRITES_OVER_PICTURE if @over_picture)].compact

            # The routines in memory that work for whichever scene is up (LevelPieces.split).
            def shared_routines = [MAIN, *@placing_routines.values.map(&:first)]

            # The scenes whose sprites the placing asks the level of (#emit_level_needed), by entry.
            def needed_entries = level_entries

            # Each section that code in memory names but reads only while one level is up, with that
            # level's entry (LevelPieces.split): the arrivals, the tables the placing of a scene's
            # sprites reads, and the lists of a level's textures to copy into video memory.
            def level_claims
              claims = @arrivals.to_h { |scene| [arrival_label(scene), self.class.routine_label(scene)] }
              @table_scenes.each do |label, scenes|
                scene, another = scenes.keys
                claims[label] = self.class.routine_label(scene) if another.nil? && @scenes.key?(scene)
              end
              claims.merge(level_uploads.invert).select { |_, entry| level_entries.include?(entry) }
            end

            # The list of each level's textures to copy into video memory as it is read, by the
            # level's entry, for each level with pictures of its own.
            def level_uploads = @level_uploads ||= {}

            private

            def by_level? = !@kept_scenes.nil?

            def need_label(entry) = "need level #{entry}"

            # Before +scene+'s tables are read by code in memory, its level read into the room if
            # another is there: a pass places a scene's sprites by the number that picks the scene,
            # which can name one whose routine has not been called yet. Where another level's code
            # is running, which the read would write over, the block's sprite is not placed.
            def emit_level_needed(scene, skip)
              return unless by_level? && scene && level_entries.include?(self.class.routine_label(scene))

              call_routine(need_label(self.class.routine_label(scene)))
              @asm.beq(:v0, :zero, skip)
            end

            # The placing of the frame's sprites in a program read by level is a routine in memory,
            # since a level's code can wait, and a wait places them.
            # Every wait's placing lists the same sprites, so they share the routine.
            def emit_placing_call(node)
              list = [node.names, node.orders]
              call_routine((@placing_routines[list] ||= ["game sprites placed #{@placing_routines.size}", node]).first)
            end

            def placing_sections
              @placing_routines.values.map do |label, node|
                routine_section(label, [], routine: "the sprites") { emit_placing(node) }
              end
            end

            # +scene+ taking over (#emit_scene_arrival): written where it is asked for, or, in a
            # program read by level, a call to a routine of its own, read with the level.
            def emit_arrival(scene)
              return emit_scene_arrival(scene) unless by_level?

              @arrivals |= [scene]
              call_routine(arrival_label(scene))
            end

            def arrival_label(scene) = "arrive #{self.class.routine_label(scene)}"

            def arrival_sections
              @arrivals.map do |scene|
                words = "the arrival of the scene :#{Modes.strip_scene_prefix(scene)}"
                routine_section(arrival_label(scene), [], routine: words) { emit_scene_arrival(scene) }
              end
            end

            # Notes that the placing of a sprite of +scene+ reads the table +label+; nil is a
            # sprite of no scene.
            def note_table_scene(label, scene) = ((@table_scenes[label] ||= {})[scene] = true)

            # Gives each texture drawn by one level's pictures alone to that level
            # (TextureMemory), and notes the list that level's textures are copied from. +sections+
            # are the ones made so far, which name every picture drawn, and +art+ those of them that
            # are pictures' tables. A picture's record names no section, so one with nothing in it
            # stands for each while the levels are worked out.
            def assign_texture_levels(sections, art:)
              records = [*painted_art.pictures.map { |picture| [picture.label, [], picture.pieces.map(&:texture)] },
                         *picture_list_labels.map { |labels, list| [list, labels, []] },
                         *column_pictures.values.map { |picture| [picture.label, [], picture.textures] }]
              stubs = records.map { |label, named, _| stand_in_section(label, named) }
              split = split_for_textures(sections + stubs, art + stubs)
              give_textures_to_levels(records, split)
            end

            def split_for_textures(sections, art)
              pinned = sections.map(&:name) - ownable_sections - art.map(&:name) + [MAIN]
              LevelPieces.split(sections, entries: level_entries, shared: shared_routines,
                                          pinned: pinned + interrupting_routines, claims: level_claims,
                                          interrupting: interrupting_routines)
            end

            def stand_in_section(label, named)
              fixups = named.map { |name| Sections::Fixup.new(offset: 0, kind: :abs32, label: name, plus: 0) }
              Sections::Section.new(name: label, bytes: "".b, labels: { label => 0 }, fixups: fixups, home: :any, holds: nil)
            end

            def give_textures_to_levels(records, split)
              level_of = split.levels.flat_map { |entry, sections| sections.map { |section| [section.name, entry] } }.to_h
              drawn_by = {}.compare_by_identity
              records.each { |label, _, textures| textures.each { |texture| (drawn_by[texture] ||= []) << level_of[label] } }
              drawn_by.each { |texture, levels| texture.level = levels.first if levels.uniq.length == 1 }
              drawn_by.keys.filter_map(&:level).uniq.each { |entry| level_uploads[entry] = "level uploads #{entry}" }
            end
          end
        end
      end
    end
  end
end
