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
        # Each effect's record is in the sound unit's memory, laid out after the songs (CompactSongs,
        # "The layout"): its state and frame (SoundProgram::EFFECT_HEAD bytes), then a place for each
        # part, laid out as a song part's first SoundProgram::EFFECT_PART_BYTES bytes.
        class EffectPlan
          # One effect: its +name+, its number in the order declared (+declared+), its song's number
          # (from 1, IR::Tunes.declared_songs), its rank's +place+, its +group+ (from 1, nought for
          # none), its priority's place (+priority+), how long it lasts (+total_frames+), the channel
          # of each part (Reference::Player#console_channel), and where its record is, counted from the
          # first effect's; whether it is +quiet+, nothing left to walk after its first frame
          # (CompactSongs, "Starts"); and how many frames after its first it is +idle+, no part with an
          # event due, up to its last.
          Effect = Data.define(:name, :declared, :song_number, :place, :group, :priority, :total_frames, :channels,
                               :record_at, :quiet, :idle)

          # +effects+ in rank order, highest first; +song_places+ each declared song's rank place, in
          # the songs' order; and +lists+ each effect list's first effect (in the order declared) and
          # how many it holds, by the list's name.
          attr_reader :effects, :song_places, :lists

          # Each of +program+'s effect lists by its name: its first effect, in the order declared, and
          # how many it holds.
          def self.list_spans(program) = spans_of(program.walk.select { |node| node.kind == :sound_effect_list }.uniq(&:name))

          def self.spans_of(lists)
            first = 0
            lists.to_h { |list| [list.name, [first, list.effects.size]].tap { first += list.effects.size } }
          end

          # +songs+ are every declared song (IR::Tunes.declared_songs) and +lists+ the game's
          # sound_effect_list nodes, once each; +channels_of+ gives the channels of song number n's
          # parts (CompactSongs#channels), +quiet_of+ whether it is quiet, and +idle_of+ how many frames
          # it is idle after its first.
          def initialize(songs, lists, channels_of: nil, quiet_of: nil, idle_of: nil)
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
            @lists = EffectPlan.spans_of(lists)
            program = Runtime::SoundProgram
            record = 0
            @most_parts = effect_songs.map { |song| song.voices.size }.max || 0
            @effects = IR::Tunes.effects_by_rank(effect_songs).map do |name, rank|
              declared = names.index(name)
              song = effect_songs.fetch(declared)
              channels = channels_of ? channels_of.call(number.fetch(name)) : []
              Effect.new(name: name, declared: declared, song_number: number.fetch(name), place: ranks.index(rank),
                         group: song.group ? groups.index(song.group) + 1 : 0, priority: priorities.index(song.priority || 0),
                         total_frames: song.total_frames, channels: channels, record_at: record,
                         quiet: quiet_of ? quiet_of.call(number.fetch(name)) : false,
                         idle: idle_of ? idle_of.call(number.fetch(name)) : [song.total_frames - 1, 0].max).tap do
                record += program::EFFECT_HEAD + (song.voices.size * program::EFFECT_PART_BYTES)
              end
            end
            @store_bytes = record
          end

          # How many bytes the effects' records take.
          attr_reader :store_bytes

          # Whether the program can keep every effect: numbered in a byte, their groups in its direct
          # page, their ranks' places in a byte, and each effect's parts in its work place.
          def fits?
            program = Runtime::SoundProgram
            @effects.size <= program::MOST_EFFECTS && @group_count <= program::GROUPS && @rank_count <= 0x100 &&
              @most_parts <= program::SONG_PARTS
          end
        end
      end
    end
  end
end
