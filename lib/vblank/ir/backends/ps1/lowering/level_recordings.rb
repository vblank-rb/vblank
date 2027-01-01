# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        class Lowering
          # The recordings that go with their level, in a program read by level whose recordings do
          # not all fit (SoundMemory#move_to_levels). Which can go is found from where the game
          # plays each; which of those do is the build's to pick (+levelled+).
          module LevelRecordings
            # A recording that can go with its levels: the name sound memory keeps its loop under,
            # the names it is declared under (+recordings+), its +bytes+, and the +entries+ of the
            # levels that play it.
            Levelled = Data.define(:loop_name, :recordings, :bytes, :entries)

            # A loop that is only ever played once through: the name sound memory keeps it under,
            # the names it is declared under, its bytes, and the routines that play it (+sites+).
            Played = Data.define(:loop_name, :recordings, :bytes, :sites)

            # A recording that stays in memory for where it is played from: its name, its +bytes+,
            # and the +cause+: :before_loop, :game_loop, :timer, :called_scene (a scene another
            # scene calls) or :every_scene (a routine that every scene calls).
            Held = Data.define(:recording, :bytes, :cause)

            # The recordings that can go with their level, as +split+ (Backends::LevelPieces) has
            # the code that plays them, in the order a build takes them. One can go where it is
            # played once through, only by levels' code, not by every level, and by no scene that
            # can run before the game loop: nothing can wait there for a sound to end. One played
            # looped, or by a song or a sound effect, stays: it can be sounding in any level.
            #
            # The biggest come first, but one that would have two levels in a row write over the
            # same bytes comes after those that would not.
            def recordings_by_level(split)
              return [] unless sound?

              levels_of = levels_of_sections(split)
              early = routines_before_loop
              found = once_through_played.filter_map do |played|
                next unless only_in_levels?(played, levels_of, early)

                entries = split.levels.keys & played.sites.flat_map { |site| levels_of.fetch(site) }
                next if entries.size == split.levels.size

                Levelled.new(loop_name: played.loop_name, recordings: played.recordings, bytes: played.bytes, entries: entries)
              end
              apart_first(found.each_with_index.sort_by { |recording, at| [-recording.bytes, at] }.map(&:first))
            end

            # The recordings that would go with their level but for where they are played from, as
            # Held.
            def recordings_held(split)
              return [] unless sound?

              levels_of = levels_of_sections(split)
              early = routines_before_loop
              once_through_played.reject { |played| only_in_levels?(played, levels_of, early) }.map do |played|
                sites = played.sites.reject { |site| levels_of.key?(site) && !early.include?(site) }
                Held.new(recording: played.recordings.first, bytes: played.bytes, cause: held_cause(played, sites, early))
              end
            end

            # The section of each level's recordings, by the level's entry, for each level with
            # some.
            def level_recordings = @level_recordings ||= {}

            # What the runtime sends a level's recordings to sound memory by, with the levels in the
            # order of +entries+; nil where none goes with a level.
            def level_recordings_plan(entries)
              return if @levelled.empty?

              Runtime::LevelRecordings::Plan.new(
                base: @sound_memory.level_base,
                sources: entries.map { |entry| level_recordings.fetch(entry, 0) },
                ends: @sound_memory.level_extents,
                places: Runtime.at(@memory, Runtime::Recordings::PLACES_STATE),
                started: Runtime.at(@memory, Runtime::SoundClock::STARTED)
              )
            end

            private

            # Notes that the routine being made plays recording +name+ once through.
            def note_recording_site(name) = ((@recording_sites[name] ||= {})[@routine] = true)

            # Each recording played once through that no song or effect plays and no line loops.
            def once_through_played
              held = looped_recordings | part_instruments
              @sound_memory.once_through_loops.filter_map do |loop_name, names, bytes|
                next if names.any? { |name| held.include?(name) }

                sites = names.flat_map { |name| @recording_sites.fetch(name, {}).keys }.uniq
                Played.new(loop_name: loop_name, recordings: names, bytes: bytes, sites: sites) unless sites.empty?
              end
            end

            # Whether +played+ is played by levels' code alone, +levels_of+ each routine of which is
            # known, and by none of the routines that can run before the game loop (+early+).
            def only_in_levels?(played, levels_of, early)
              played.sites.all? { |site| levels_of.key?(site) && !early.include?(site) }
            end

            # Why +played+ stays, played from +sites+ that no level can take it from: the first of
            # these that holds.
            def held_cause(played, sites, early)
              lines = @program.children.reject { |node| node.kind == :func }
              above = lines.take_while { |node| node.kind != :loop }
              below = lines.drop(above.size)
              if sites.intersect?(routines_of_timers) then :timer
              elsif sites.any? { |site| early.include?(site) } || plays_any?(above, played) then :before_loop
              elsif plays_any?(below, played) || sites.intersect?(routines_of_game_loop(below)) then :game_loop
              elsif sites.intersect?(@scenes.keys.map { |scene| self.class.routine_label(scene) }) then :called_scene
              else :every_scene
              end
            end

            def plays_any?(lines, played)
              lines.any? { |line| line.walk.any? { |node| node.kind == :play_sample && played.recordings.include?(node.name) } }
            end

            def routines_of_timers
              funcs = Reach.routines_called_from(@program, @tick_handlers.values)
              @timers.keys.map { |name| timer_label(name) } + funcs.map { |name| self.class.routine_label(name) }
            end

            # The routines the game loop's own lines call, not through a scene.
            def routines_of_game_loop(lines)
              Reach.routines_called_from(@program, lines, without: @scenes.keys).map { |name| self.class.routine_label(name) }
            end

            def levels_of_sections(split)
              split.levels.each_with_object({}) do |(entry, sections), found|
                sections.each { |section| (found[section.name] ||= []) << entry }
              end
            end

            # The routines that can run before the game loop starts: those the lines above it call,
            # however deep.
            def routines_before_loop
              funcs = @program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
              waiting = @program.children.take_while { |node| node.kind != :loop }
              reached = {}
              until waiting.empty?
                node = waiting.shift
                next if node.kind == :loop || node.kind == :func

                Reach.routines_named([node]).each do |name|
                  next if reached.key?(name) || !funcs.key?(name)

                  reached[name] = true
                  waiting.concat(funcs.fetch(name).children)
                end
                waiting.concat(node.children + node.operand_nodes)
              end
              reached.keys.to_set { |name| self.class.routine_label(name) }
            end

            def level_order = @level_order ||= LevelOrder.new(@program, level_entries.to_h { |entry| [entry, scene_of(entry)] })

            # +found+ in turn, each time the first that leaves no two levels in a row writing over
            # the same bytes, or the first of all where every one would.
            def apart_first(found)
              left = found.dup
              chosen = []
              until left.empty?
                recording = left.find { |candidate| !levels_overlap?([*chosen, candidate]) } || left.first
                chosen << left.delete(recording)
              end
              chosen
            end

            # Do two levels that follow each other write over the same bytes, where +moved+ go with
            # their levels? Two on the same side of the room do; two on opposite sides do where
            # they do not fit in it together.
            def levels_overlap?(moved)
              taken = moved.each_with_object(Hash.new(0)) do |recording, bytes|
                recording.entries.each { |entry| bytes[entry] += recording.bytes }
              end
              room = @sound_memory.room_for_levels(moved.sum(&:bytes))
              level_order.pairs.any? do |one, other|
                next false if taken[one].zero? || taken[other].zero?

                level_order.side(one) == level_order.side(other) || taken[one] + taken[other] > room
              end
            end

            def looped_recordings
              @program.walk.filter_map { |node| node.name if node.kind == :play_sample && node.loop }.uniq
            end

            # The recordings a song's or a sound effect's part plays, which its player, in memory,
            # starts in whatever level is up.
            def part_instruments
              parts = IR::Tunes.declared_songs(@program).flat_map(&:voices)
              parts.select { |part| IR::Tunes.part_kind(part) == :recorded }
                   .flat_map { |part| [part.instrument, *part.events.filter_map { |event| event[2] }] }.uniq
            end

            # Each level's section of its recordings, read with the level: where they are written
            # in sound memory (SoundMemory#level_span), how many of the table's rows start
            # somewhere of the level's, each such row's place in "recording_plays" and where it
            # starts, then how many bytes go into sound memory, and those bytes
            # (Runtime::LevelRecordings).
            def level_recording_sections
              return [] if @levelled.empty?

              by_entry = @levelled.each_with_object({}) do |recording, found|
                recording.entries.each { |entry| (found[entry] ||= []) << recording.loop_name }
              end
              @sound_memory.move_to_levels(by_entry, high: by_entry.keys.select { |entry| level_order.side(entry) == 1 })
              by_entry.keys.map { |entry| level_recording_section(entry) }
            end

            def level_recording_section(entry)
              starts = @plays.each_with_index.filter_map do |(row, _), number|
                name, back = row.first
                start = @sound_memory.level_start(entry, SoundMemory.recording(name, back))
                [number * Runtime::Recordings::ROW_BYTES, start] if start
              end
              bytes = @sound_memory.level_bytes(entry)
              label = level_recordings[entry] = "level recordings #{entry}"
              asm = R3000.new(label, holds: Sound::PLAYS)
              asm.label(label)
              asm.data_words(*@sound_memory.level_span(entry), starts.size, *starts.flatten, bytes.bytesize)
              asm.data_bytes(bytes.bytes)
              asm.align
              asm.section
            end
          end
        end
      end
    end
  end
end
