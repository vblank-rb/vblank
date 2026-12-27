# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        ### Holding the card's writes to the logs a game plays
        #
        # A song or effect a game gave as a log of AdLib writes (`chip_song`, `chip_effect`)
        # shows in the interpreter's sound log as `[:sample, name]`, once as it starts and once
        # each time it reads back, like any recording. What the card must then be sent is the
        # log's own writes, in order, each when its ticks have gone by since the log started
        # (Runtime::ChipLogs sends them from the timer's interrupt). #difference works out from
        # the log and the frame clock the frame each write is due in, and holds the writes the
        # emulator logged, with the frame each was made in, to that.
        #
        # ### What is allowed besides the log's writes
        #
        # * The writes that switch the sound on, first.
        # * A key let go (a write of 0 to a key register) where a log ends or is stopped.
        # * Where an effect plays over a song, the rule of Runtime::ChipLogs: the song's writes to channel 0 that fall due while
        #   the effect has the channel are held, and when the effect ends (a write of 0 to channel 0's key) the card is sent
        #   channel 0's registers as the song last wrote them, key last. A song that never wrote channel 0 gives nothing back.
        # * A log that reads back before its last write was due starts its writes again.
        #
        # It does not require the whole of a log to have been sent: how far a run got is the run's length.
        module ChipLogs
          # How many frames a write may be from the frame its ticks put it in: the timer's interrupt falls an eighth of a frame
          # apart, and the log may start anywhere in the frame the game asked for it.
          FRAMES_OFF = 2

          # One log being played: its writes as [register, value, tick due], how far the card has got, and the frame its first
          # write was made in.
          Stream = Struct.new(:name, :writes, :ticks_per_second, :takes_voice, :at, :started, keyword_init: true)

          module_function

          # What is wrong with the writes a program made (+writes+, each [frame, register, value] as the emulator logged them) for
          # the sound-log +entries+ it logged, given +logs+ (each Audio::OPL2Log the program plays, by name) and the +frames_a_second+
          # of the screen, or nil.
          def difference(entries, writes, logs:, frames_a_second:, voicing: ChipWrites::NO_VOICING)
            streams = entries.filter_map { |entry| stream_of(entry, logs, voicing) }
            effect = nil
            song_shadow = {}
            giving_back = []
            writes.each_with_index do |(frame, register, value), index|
              write = [register, value]
              unless giving_back.empty?
                expected = giving_back.shift
                return unexpected(index, write, expected) if write != expected

                next
              end
              hold_channel_zero(streams, effect, frame, frames_a_second, song_shadow)
              stream = next_stream(streams, write, writes[index + 1]&.last(2))
              if stream
                late = lateness(stream, frame, frames_a_second)
                return unexpected(index, write, stream.writes[stream.at], frame: frame, due: due_frame(stream, frames_a_second)) if late

                start(streams, stream, frame)
                effect = stream if stream.takes_voice
                song_shadow[register] = value if stream.takes_voice.nil? && stream.name != :setup && channel_zero?(register)
                stream.at += 1
              elsif key_let_go?(write)
                if register == 0xb0 && effect
                  giving_back, effect = restore_writes(song_shadow), nil
                elsif effect && !song_shadow.empty?
                  song_shadow[0xb0] = 0 # the song ended while the effect had channel 0: its key is let go there too
                end
              else
                return unexpected(index, write, nil)
              end
            end
            nil
          end

          # The stream of an entry of the sound log: a log's writes with the tick each is due, the chip's set-up for the entry that
          # switches sound on, none (nil) for the rest.
          def stream_of(entry, logs, voicing)
            if entry.first == :sample && logs.key?(entry.last)
              log = logs.fetch(entry.last)
              tick = 0
              due = log.writes.map { |register, value, wait| [register, value, tick].tap { tick += wait } }
              Stream.new(name: entry.last, writes: due, ticks_per_second: log.ticks_per_second, takes_voice: log.takes_voice, at: 0, started: nil)
            elsif entry.first == :enabled
              setup = ChipWrites.for_entry(entry, voicing).map { |write| [write.register, write.value, 0] }
              Stream.new(name: :setup, writes: setup, ticks_per_second: nil, takes_voice: nil, at: 0, started: nil)
            end
          end

          # The stream the write is the next of: the first whose next write it is, where a log that has not started only if no
          # earlier play of it is waiting to.
          # Where two streams would both write it (an effect's first writes can equal a song's), it is the one whose write after
          # this one is the card's next, +following+. Where an effect has the channel the song's write is held (#hold_channel_zero).
          def next_stream(streams, write, following)
            matching = streams.each_with_index.select do |stream, number|
              stream.writes[stream.at]&.first(2) == write &&
                (stream.at.positive? || streams.first(number).none? { |before| before.name == stream.name && before.started.nil? })
            end.map(&:first)
            matching.find { |stream| stream.writes[stream.at + 1]&.first(2) == following } || matching.first
          end

          # The first write of a stream is made now, and a play of the same log before it is over: it has read back.
          def start(streams, stream, frame)
            return unless stream.at.zero?

            stream.started = frame
            streams.each { |other| other.at = other.writes.size if !other.equal?(stream) && other.name == stream.name && other.started }
          end

          # How far past its due frame a write was made, or nil where it was in time (the first of a log sets the time).
          def lateness(stream, frame, frames_a_second)
            return if stream.at.zero? || stream.ticks_per_second.nil?

            (frame - due_frame(stream, frames_a_second)).abs > FRAMES_OFF ? true : nil
          end

          # The song's writes to channel 0 that were due while an effect has the channel are held: its stream moves past them.
          def hold_channel_zero(streams, effect, frame, frames_a_second, shadow)
            return unless effect

            streams.each do |stream|
              next if stream.takes_voice || stream.name == :setup
              next unless stream.started || stream.writes.first && channel_zero?(stream.writes.first[0])

              stream.started ||= effect.started # a song that begins in the pass the effect does, under it

              while (held = stream.writes[stream.at]) && channel_zero?(held[0]) && due_frame_of(stream, held, frames_a_second) <= frame + FRAMES_OFF
                shadow[held[0]] = held[1]
                stream.at += 1
              end
            end
          end

          def due_frame(stream, frames_a_second) = due_frame_of(stream, stream.writes[stream.at], frames_a_second)

          def due_frame_of(stream, write, frames_a_second)
            return stream.started.to_f unless stream.ticks_per_second

            stream.started + (write[2] * frames_a_second / stream.ticks_per_second)
          end

          # What the card is sent as an effect gives channel 0 back: the registers of the song's voice as it last wrote them, key
          # last. A song that never wrote any gives nothing.
          def restore_writes(shadow)
            return [] if shadow.empty?

            Runtime::ChipLogs::CHANNEL_REGISTERS.map { |register| [register, shadow.fetch(register, 0)] }
          end

          def channel_zero?(register) = Runtime::ChipLogs.channel_zero?(register)

          # A write of 0 to a key register: a voice let go.
          def key_let_go?(write) = write[0].between?(0xb0, 0xb8) && write[1].zero?

          def unexpected(index, write, expected, frame: nil, due: nil)
            where = due ? ", in frame #{frame} when it was due in frame #{due.round(1)}" : ""
            "write #{index + 1} to the AdLib was #{describe(write)}, but the log's was #{expected ? describe(expected) : 'none left'}#{where}"
          end

          def describe(write) = format("%<register>02X=%<value>02X", register: write[0], value: write[1])
        end
      end
    end
  end
end
