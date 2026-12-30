# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # Holds each sound of a game's own to what the sound unit wrote for it in a played
        # cartridge (CheckedRun).
        #
        # The console logs such a sound where the game asks for it, and the sound unit makes it at
        # the blank that ends the pass (Runtime::SoundProgram, "The game's own sounds"). So the log
        # agrees with the interpreter's whether or not the sound is ever made, and the registers
        # read as the game waits come before that blank. This reads the writes themselves instead.
        # Each pass's sounds go as turns at the blank that ends it. From the first turn taken, the
        # sound unit's writes are those sounds' registers in turn and then one key-on of their
        # voices, with none between, and it writes nothing for two samples after that (fullsnes,
        # "SNES APU DSP Control Registers", KON).
        #
        # ### What this does not see
        #
        # Past those two samples the writes are the songs', the effects' and the blank's, in an
        # order the log does not give, and none of them is judged. So a sound that is keyed on or
        # made a second time there is not seen, in any pass. A sound keyed off or turned down there
        # is seen by the registers read at the pass's end, and not in the pass a run ends in, whose
        # registers are not read.
        class OwnSoundWrites
          # How many of the S-DSP's clocks may pass from the sound unit taking a pass's last turn of
          # a sound of its own to the last write of those sounds, 32 to a sample. The sounds are
          # written as their turns are taken, so this is one sound's writes and the key-on, with
          # room for a tick of the timer found between them.
          WRITTEN_WITHIN_CLOCKS = 1_024

          # How long after the key-on the sound unit writes nothing: two samples of 32 of the
          # S-DSP's clocks, which its program waits out so that no key-on follows too soon
          # (Runtime::SoundProgram::KEY_ON_WAIT_TURNS).
          KEY_ON_HELD_CLOCKS = 64

          # +asked+ is each pass's sounds (HeadlessRun::OwnSoundsAsked), +writes+ every write to the
          # S-DSP (SoundStamps::DSPWrite), and +turns+ answers a blank's number with the turns it
          # sent for a sound of the game's own (SoundStamps#own_sound_turns). +write_sets+ is how
          # each of the sounds the program knows writes its voice, by its number, +voicing+ the
          # game's DSPWrites::Voicing and +last_blank+ the blank that ended the last pass the
          # interpreter's log is compared to.
          def initialize(asked:, writes:, turns:, write_sets:, voicing:, last_blank:)
            @asked = asked
            @writes = writes
            @turns = turns
            @write_sets = write_sets
            @voicing = voicing
            @last_blank = last_blank
          end

          # The first way the writes differ from what the passes asked, in words, or nil.
          def difference = held.difference

          # The S-DSP's clock at each write to KON that keys on the voices of the game's own sounds.
          def key_on_clocks = held.key_on_clocks

          Held = Data.define(:difference, :key_on_clocks)

          private

          def held
            @held ||= begin
              clocks = []
              difference = nil
              @asked.each { |sounds| break if (difference = pass_difference(sounds, clocks)) }
              Held.new(difference: difference || unasked_difference, key_on_clocks: clocks)
            end
          end

          # A turn for a sound of the game's own at a blank up to the last one compared that no pass
          # asked for, in words, or nil.
          def unasked_difference
            claimed = @asked.map(&:blank)
            unasked = (1..@last_blank).find { !claimed.include?(it) && !@turns.call(it).empty? }
            "the console sent a sound of the game's own at blank #{unasked}, which no pass asked for there" if unasked
          end

          def pass_difference(sounds, key_on_clocks)
            return if sounds.entries.empty?

            name = sounds.pass ? "pass #{sounds.pass}" : "the pass the run ended in"
            turns = @turns.call(sounds.blank)
            last_of = sounds.entries.to_h { [DSPWrites.own_sound_write_set(it), it] }
            sent = turns.map { @write_sets.fetch(it.bits & 0xFF) }
            unless sent.sort_by(&:to_s) == last_of.keys.sort_by(&:to_s)
              return "#{name} asked for sounds of its own (#{last_of.keys.join(', ')}), and the console " \
                     "sent #{sent.empty? ? 'none' : sent.join(', ')} at blank #{sounds.blank}, which ends it"
            end
            return "the sound unit never took the sounds #{name} asked for" unless turns.all?(&:seen)

            writes_difference(name, sent.map { last_of.fetch(it) }, turns: turns, key_on_clocks: key_on_clocks)
          end

          # The writes from the clock the first of +turns+ was taken at held to those the entries
          # +made+ stand for: each in turn with none between, the key-on of their voices after them,
          # and nothing for KEY_ON_HELD_CLOCKS after that.
          def writes_difference(name, made, turns:, key_on_clocks:)
            upto = turns.last.seen + WRITTEN_WITHIN_CLOCKS
            at = @writes.bsearch_index { it.clocks > turns.first.seen } || @writes.size
            made.flat_map { register_writes(it) }.each do |write|
              found = @writes[at]
              return missing_message(name, write, found) unless found && found.clocks <= upto && written?(found, write)

              at += 1
            end
            keys = DSPWrites.key_on_together(made, @voicing)
            return if keys.zero?

            key_on = @writes[at]
            unless key_on && key_on.clocks <= upto && key_on.register == DSPWrites::KEY_ON && key_on.value == keys
              return format("the sound unit did not key on the voices $%<keys>02X for the sounds %<name>s asked for%<wrote>s",
                            keys: keys, name: name, wrote: it_wrote(key_on))
            end

            key_on_clocks << key_on.clocks
            after_message(name, key_on, @writes[at + 1])
          end

          # The writes of +entry+'s sound that come as its turn is taken, its key-on left to the
          # end.
          def register_writes(entry) = DSPWrites.for_entry(entry, @voicing).reject { it.first == DSPWrites::KEY_ON }

          def written?(write, expected)
            register, *values = expected
            return write.register == register && write.value == values.first unless register == DSPWrites::SET_BITS

            target, mask, bits = values
            write.register == target && (write.value & mask) == (bits & mask)
          end

          def missing_message(name, write, found)
            register, *values = write
            register, value = register == DSPWrites::SET_BITS ? [values[0], values[2]] : [register, values[0]]
            format("the sound unit did not write $%<value>02X to $%<register>02X next for the sounds %<name>s asked for%<wrote>s",
                   value: value, register: register, name: name, wrote: it_wrote(found))
          end

          # What the sound unit wrote where another write was due, for a message.
          def it_wrote(write)
            write ? format(" (it wrote $%<value>02X to $%<register>02X)", value: write.value, register: write.register) : ""
          end

          # What +write+, the first after +key_on+ for the sounds +name+ asked for, has wrong where
          # it comes too soon, in words, or nil.
          def after_message(name, key_on, write)
            return unless write && write.clocks - key_on.clocks < KEY_ON_HELD_CLOCKS
            return "the sound unit keyed on the sounds #{name} asked for a second time" if write.register == DSPWrites::KEY_ON

            format("straight after keying on the sounds %<name>s asked for, the sound unit wrote $%<value>02X to $%<register>02X",
                   name: name, value: write.value, register: write.register)
          end
        end
      end
    end
  end
end
