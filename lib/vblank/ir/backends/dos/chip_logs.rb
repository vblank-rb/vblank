# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        ### Holding the card's writes to the logs a game plays
        #
        # A song or effect a game gave as a log of AdLib writes (`adlib_song`, `adlib_effect`) shows in the interpreter's sound log
        # as `[:sample, name]`, once as it starts and once each time it reads back, like any recording. What the card must then be
        # sent is the log's own writes, in order, from the start each time (Runtime::ChipLogs). #difference holds the writes a run
        # logged to that.
        #
        # What it allows besides the log's writes: the keys let go where a log ends or is stopped (a write of 0 to a key register),
        # the writes that give channel 0 back to a song after an effect (the song's own settings, after channel 0's key is let go),
        # and a log that reads back before its last write was due, which starts its writes again. It does not require the whole of
        # a log to have been sent: how far a run got is the run's length, which a test of the card's timing counts by itself.
        module ChipLogs
          module_function

          # What is wrong with the writes a program made (+writes+, each [frame, register, value] as the emulator logged them) for
          # the sound-log +entries+ it logged, given +logs+ (each Audio::OPL2Log the program plays, by name), or nil.
          def difference(entries, writes, logs:, voicing: ChipWrites::NO_VOICING)
            segments = entries.filter_map { |entry| writes_of(entry, logs, voicing) }
            return beside_effects_difference(segments, writes) if logs.values.any?(&:takes_voice)

            at = 0
            sent = 0
            giving_back = false
            writes.each_with_index do |(_, register, value), index|
              write = [register, value]
              expected = segments.dig(at, sent)
              if write == expected
                sent += 1
                giving_back = false
              elsif at + 1 < segments.size && write == segments[at + 1].first
                at += 1
                sent = 1
                giving_back = false
              elsif key_let_go?(write)
                giving_back = register == 0xb0
              elsif !(giving_back && Runtime::ChipLogs::CHANNEL_REGISTERS.include?(register))
                return "write #{index + 1} to the AdLib was #{describe(write)}, but the log's was #{expected ? describe(expected) : 'none left'}"
              end
            end
            nil
          end

          # Where an effect plays over a song, each log is its own stream of writes that interleave with the others', and the
          # song's writes to channel 0 are held back while the effect has it. So each write must be the next of some log
          # at or after where that log has got to, and each log's writes keep their order; a held-back write is one that never
          # comes. A write that is no log's must be a key let go or the song's settings given back to channel 0.
          def beside_effects_difference(segments, writes)
            reached = Array.new(segments.size, 0)
            giving_back = false
            writes.each_with_index do |(_, register, value), index|
              write = [register, value]
              found = segments.each_index.find do |stream|
                from = reached[stream]
                at = segments[stream][from..].index(write)
                next false unless at

                reached[stream] = from + at + 1
                true
              end
              if found
                giving_back = false
              elsif key_let_go?(write)
                giving_back = register == 0xb0
              elsif !(giving_back && Runtime::ChipLogs::CHANNEL_REGISTERS.include?(register))
                return "write #{index + 1} to the AdLib was #{describe(write)}, which is no log's next write"
              end
            end
            nil
          end

          # The writes an entry of the sound log means: a log's own for the entry of a log, the chip's set-up for the one that
          # switches sound on, none (nil) for the rest.
          def writes_of(entry, logs, voicing)
            return logs.fetch(entry.last).writes.map { |register, value, _| [register, value] } if entry.first == :sample && logs.key?(entry.last)
            return unless entry.first == :enabled

            ChipWrites.for_entry(entry, voicing).map { |write| [write.register, write.value] }
          end

          # A write of 0 to a key register: a voice let go.
          def key_let_go?(write) = write[0].between?(0xb0, 0xb8) && write[1].zero?

          def describe(write) = format("%<register>02X=%<value>02X", register: write[0], value: write[1])
        end
      end
    end
  end
end
