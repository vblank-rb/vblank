# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # Where the sound unit's program (Runtime::SoundProgram) keeps each of a game's sound effects,
        # and what it knows of each, worked out once from the program for the build and for the reader
        # of the program's log (HeadlessRun).
        #
        # The effects are walked highest rank first, as the interpreter walks them
        # (IR::Tunes.effects_by_rank), so they are kept in that order and numbered by it. A rank is kept
        # as its place among every rank the game has (IR::Tunes.ranks_in_order), a byte where it would
        # be four, and places compare as ranks do; a priority, which decides inside a group
        # (IR::Tunes.priority_of), the same way among the effects' priorities.
        #
        # What each effect plays is its script, laid out after the songs (CompactSongs, "Scripts");
        # what it is doing is kept in the program's own tables, a byte or two an effect.
        class EffectPlan
          # One effect: its +name+, its number in the order declared (+declared+), its song's number
          # (from 1, IR::Tunes.declared_songs), its rank's +place+, its +group+ (from 1, nought for
          # none), its priority's place (+priority+), how long it lasts (+total_frames+), the channel
          # of each part (Reference::Player#console_channel), nil for a recorded part.
          Effect = Data.define(:name, :declared, :song_number, :place, :group, :priority, :total_frames, :channels)

          # +effects+ in rank order, highest first; +song_places+ each declared song's rank place, in
          # the songs' order; and +lists+ each effect list's first effect (in the order declared) and
          # how many it holds, by the list's name.
          attr_reader :effects, :song_places, :lists

          # Each of +program+'s effect lists by its name: its first effect, in the order declared, and
          # how many it holds.
          def self.list_spans(program) = spans_of(program.walk.select { |node| node.kind == :sound_effect_list }.uniq(&:name))

          # The numbers, in the order declared, of the effects of +program+ that are in no group.
          def self.ungrouped_declared(program)
            lists = program.walk.select { |node| node.kind == :sound_effect_list }.uniq(&:name)
            songs = IR::Tunes.declared_songs(program)
            lists.flat_map(&:effects).each_with_index.filter_map do |name, declared|
              declared if songs.find { |song| song.name == name }.group.nil?
            end
          end

          def self.spans_of(lists)
            first = 0
            lists.to_h { |list| [list.name, [first, list.effects.size]].tap { first += list.effects.size } }
          end

          # +songs+ are every declared song (IR::Tunes.declared_songs) and +lists+ the game's
          # sound_effect_list nodes, once each; +channels_of+ gives the channels of song number n's
          # parts, nil for a recorded one (CompactSongs).
          def initialize(songs, lists, channels_of: nil)
            names = lists.flat_map(&:effects)
            number = songs.each_with_index.to_h { |song, index| [song.name, index + 1] }
            effect_songs = names.map { |name| songs.fetch(number.fetch(name) - 1) }
            ranks = ([0] + songs.map { |song| IR::Tunes.song_rank(song) } +
                     effect_songs.each_with_index.map { |song, order| IR::Tunes.effect_rank(song, order) }).uniq.sort
            priorities = effect_songs.map { |song| song.priority || 0 }.uniq.sort
            groups = effect_songs.filter_map(&:group).uniq
            @song_places = songs.map { |song| ranks.index(IR::Tunes.song_rank(song)) }
            @rank_count = ranks.size
            @group_count = groups.size
            @songs_end = songs.any? { |song| !names.include?(song.name) && IR::Tunes.plays_once?(song) } # (Runtime::SoundProgram::SONG_ENDED)
            @lists = EffectPlan.spans_of(lists)
            @most_parts = effect_songs.map { |song| song.voices.size - IR::Tunes.recorded_parts(song) }.max || 0
            @most_parts_numbered = effect_songs.map { |song| song.voices.size }.max || 0
            @effects = IR::Tunes.effects_by_rank(effect_songs).map do |name, rank|
              declared = names.index(name)
              song = effect_songs.fetch(declared)
              channels = channels_of ? channels_of.call(number.fetch(name)) : []
              Effect.new(name: name, declared: declared, song_number: number.fetch(name), place: ranks.index(rank),
                         group: song.group ? groups.index(song.group) + 1 : 0, priority: priorities.index(song.priority || 0),
                         total_frames: song.total_frames, channels: channels)
            end
          end

          # Whether the program can keep every effect: numbered in a byte, their groups in its direct
          # page (a group fewer beside a song that plays once), their ranks' places in a byte, each
          # effect's voice parts in its work place, and each part numbered in the log below LANE_LOGGED.
          def fits?
            program = Runtime::SoundProgram
            groups = @songs_end ? program::MOST_GROUPS_BESIDE_ENDS : program::MOST_GROUPS
            @effects.size <= program::MOST_EFFECTS && @group_count <= groups && @rank_count <= 0x100 &&
              @most_parts <= program::SONG_PARTS && @most_parts_numbered <= program::LANE_LOGGED
          end
        end
      end
    end
  end
end
