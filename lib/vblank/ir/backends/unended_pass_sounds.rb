# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # What a console's run finds in its sound log that the interpreter's never holds: what the
      # program logged as it moved the sound on through a pass the run then stopped or halted in.
      # The interpreter plays none of that pass's blanks or wakes, only the game's own sounds of
      # it (Reference::SoundProgram#finish_run), while a console's own program keeps a long pass's
      # music going.
      #
      # Those entries leave the log a test reads (+audio+) and stay in the log as the program made
      # it (#audio_as_logged), which a checked run holds the sound chips to, since their writes
      # were made. Nothing else leaves: the run that includes this says which entries they are, and
      # how often the sound was moved on as it logged them (#unended_pass), which a checked run
      # holds them to (UnendedPassCheck).
      module UnendedPassSounds
        # The pass a run stopped or halted in, as far as its sound goes: the +entries+ left out of
        # the log, in the console's words and in order; how many times the program began to move the
        # sound on (+steps_begun+) and finished doing so (+steps_done+, one less where the run is
        # read in the middle of one); and how many screen frames went by (+frames+).
        #
        # +level_writes_before+ is for steps that read the music's volume where the game keeps it:
        # for each step begun, how many times the program had written the volume by then, since
        # power-on. Nil where the steps use the volume the last pass to end left.
        #
        # +call_unheld+ is true where a sound the pass asked for `now: true`, if it asked for one,
        # leaves its entries compared with the sound chips alone (UnendedPassCheck).
        UnendedPass = Data.define(:entries, :steps_begun, :steps_done, :frames, :level_writes_before, :call_unheld)

        # Nil for a run with no such pass, or whose sound nothing moves on in one.
        attr_reader :unended_pass

        # Every entry the program logged, as it logged them.
        def audio_as_logged = (@chip_entries || @logged_entries).dup

        # How many of those were left out of the log a test reads.
        def unheard_entries_dropped = @unheard_entries_dropped || 0

        private

        # Leaves out the entries numbered +indices+ (in order), made in the pass after the
        # +passes_compared+ a check compares, and keeps what +arrivals+ say the program did in that
        # pass. +kept_at+ is the kind of arrival at which a pass's count of entries is kept, once a
        # pass: the steps of the sound are those from there on. +begins+, +ends+ and +blank+ are the
        # kinds that begin a step, end one, and mark a screen frame.
        #
        # +level_read_live+ says the steps read the music's volume where the game keeps it, and
        # each write of it is a :level_written arrival. +unheld_calls+ says which `now: true`
        # calls leave the pass unheld: :every one; :after_step, one made after a step began, where
        # each call is a :sound_called arrival; or :none, where the interpreter plays each at its
        # moment. Gives how many entries there were.
        def drop_unended_pass_entries(indices, arrivals, passes_compared, kept_at:, begins:, ends:, blank:,
                                      unheld_calls:, level_read_live: false)
          stepped = arrivals_past(arrivals, passes_compared, kept_at)
          @unended_pass = UnendedPass.new(entries: indices.map { |index| @logged_entries[index] },
                                          steps_begun: stepped.count { |arrival| begins.include?(arrival.kind) },
                                          steps_done: stepped.count { |arrival| ends.include?(arrival.kind) },
                                          frames: frames_past_last_pass(arrivals, passes_compared, blank),
                                          level_writes_before: (level_writes_before_steps(arrivals, passes_compared, kept_at, begins) if level_read_live),
                                          call_unheld: unheld_calls == :every ||
                                                       (unheld_calls == :after_step && call_after_step?(stepped, begins)))
          drop_unheard_entries(indices)
        end

        # For each step begun past pass +passes_compared+, how many of +arrivals+ before it wrote
        # the music's volume.
        def level_writes_before_steps(arrivals, passes_compared, kept_at, begins)
          stepped = arrivals_past(arrivals, passes_compared, kept_at)
          before_window = arrivals.size - arrivals_after(arrivals, passes_compared, kept_at).size
          written = arrivals.take(before_window).count { |arrival| arrival.kind == :level_written }
          stepped.each_with_object([]) do |arrival, counts|
            written += 1 if arrival.kind == :level_written
            counts << written if begins.include?(arrival.kind)
          end
        end

        def call_after_step?(stepped, begins)
          stepped.drop_while { |arrival| !begins.include?(arrival.kind) }.any? { |arrival| arrival.kind == :sound_called }
        end

        # How many screen frames went by after the one that ended pass +passes_compared+: the first
        # +blank+ after that pass reached its wait is the one that ended it.
        def frames_past_last_pass(arrivals, passes_compared, blank)
          blanks = arrivals_past(arrivals, passes_compared, :wait_begins).count { |arrival| arrival.kind == blank }
          passes_compared.positive? ? [blanks - 1, 0].max : blanks
        end

        # The arrivals after the +count+th of +kind+, up to the end of the run, or to where the game
        # stops itself. The pass under way can have reached its own wait by then, and the sound it
        # moved on there is in the log too.
        def arrivals_past(arrivals, count, kind)
          arrivals_after(arrivals, count, kind).take_while { |arrival| arrival.kind != :halt }
        end

        # The arrivals after the +count+th of +kind+.
        def arrivals_after(arrivals, count, kind)
          seen = 0
          arrivals.drop_while do |arrival|
            next false unless seen < count

            seen += 1 if arrival.kind == kind
            true
          end
        end

        def drop_unheard_entries(indices)
          return 0 if indices.empty?

          @chip_entries ||= @logged_entries.dup
          indices.reverse_each { |index| @logged_entries.delete_at(index) }
          @unheard_entries_dropped = unheard_entries_dropped + indices.size
          indices.size
        end

        # The numbers of the entries of the log made between an arrival of one of the kinds
        # +begins+ and the next of one of +ends+. +arrivals+ are the labels the program reached,
        # in order, an :entry one for each entry of the log from its first.
        def entry_numbers_made_between(arrivals, begins:, ends:)
          inside = false
          number = 0
          arrivals.each_with_object([]) do |arrival, made|
            if begins.include?(arrival.kind)
              inside = true
            elsif ends.include?(arrival.kind)
              inside = false
            elsif arrival.kind == :entry
              made << number if inside
              number += 1
            end
          end
        end
      end
    end
  end
end
