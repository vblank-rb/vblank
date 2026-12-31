# frozen_string_literal: true

module VBlank
  class Builder
    #--
    # Save data: a group of the game's own state — variables and lists — kept in the
    # cartridge's save memory when the game asks for it, and put back when it asks for it.
    #
    #   files = save_data :file, copies: 3 do
    #     keep hearts, name, flags
    #   end
    #   files[slot].save      files[slot].load      files[slot].good?
    #
    # A `save_var` is written the moment it changes, which is right for a high score and wrong
    # for a game's progress: a player who turns the console off without saving must find the
    # game as it was when they last saved. So nothing here is written until the game asks.
    #
    # What is built is ordinary program: a routine per record for saving, loading, erasing,
    # copying and looking a copy over, each made of the three save-memory steps (see
    # IR::SaveLayout) and the arithmetic every backend already runs, so the interpreter and the
    # console cannot disagree about the rules that keep a save safe. Each is written once: two
    # halves per copy and the newer one wins (#save_data_scan), the order a half is written in
    # with its checksum last (SaveHalf), and where each kept thing sits in a body (Kept).
    #++
    module SaveRecords
      # One thing a record keeps, and where in its body it sits — the one place that sets how a
      # kept thing is laid out. A variable is a word at +at+. A list is its length, a word at
      # +at+, and then +count+ slots of +width+ each, the first right after the length.
      #
      # +base+ below is where the body starts, as the program works it out: a half in save
      # memory, or the snapshot a background save copies the kept things into first.
      Kept = Data.define(:kind, :name, :at, :width, :count) do  # :nodoc:
        def bytes = kind == :var ? WORD : WORD + (count * slot_bytes)
        def slot_bytes = SaveRecords::WIDTH_BYTES.fetch(width)

        # Where the variable, or the list's length, sits.
        def value_at(base) = IR::Build.binop(:+, base, IR::Build.int(at))

        # Where slot +index+ of the list sits.
        def slot_at(base, index)
          IR::Build.binop(:+, IR::Build.binop(:+, value_at(base), IR::Build.int(WORD)),
                          IR::Build.binop(:*, index, IR::Build.int(slot_bytes)))
        end
      end

      WORD = 4  # :nodoc:

      WIDTH_BYTES = { byte: 1, half: 2, word: 4 }.freeze  # :nodoc:

      # Declare a record of the game's state, kept in save memory in +copies+ numbered
      # copies. The block, if there is one, names what it keeps with `keep`; the handle's own
      # `keep` adds more later, from anywhere in the program. Returns a handle: `files[n]` is
      # one copy, and a copy saves, loads, erases and reports whether it is good.
      #
      # The record is usable at once and laid out at the end. A file-select screen comes first
      # in a game and has to save and peek at the record, while what the record keeps belongs
      # to the gameplay declared after it. So nothing here depends on what is kept: the handle
      # knows the record's name, its copies and its variables, which is all a save, a load or a
      # state test names where it is written. Where each kept thing sits, how big a copy is and
      # whether the records fit are worked out once the whole program is declared
      # (#lay_out_save_records), and every routine that reads them is built then.
      def declare(name, copies:, when_busy:, fast: nil, &block)
        name = name.to_sym
        check_save_data_name!(name, copies)
        check_save_data_when_busy!(name, when_busy)
        refuse_invalid_save_data_fast!(name, fast)
        record_layout = new_record_layout(name, copies: copies, when_busy: when_busy, fast: fast)
        @save_data[name] = record_layout
        @save_data_keeping[name] = []
        SaveDataKeeping.new(self, name).instance_eval(&block) if block
        DSL::SaveData.new(handle, self, record_layout)
      end

      # Add +things+ to what record +name+ keeps, after the ones already kept.
      def save_data_keep(name, things)
        if @save_data_settled
          raise ArgumentError, "save_data :#{name} is already laid out in save memory, so it cannot keep more. " \
                               "To fix this, call `keep` while the program is declared."
        end
        entries = kept_entries(name, things)
        plain = entries.grep(KeptPlace)
        keep_entries(name, entries)
        return if plain.empty? || @port.read_kept_places.call(plain)

        # A build may go on past the refusal, to find more (RubyCompiler::PerFrameVerbs#keeping_walk_error).
        @save_data_keeping.fetch(name).reject! { |each| plain.any? { |kept| kept.equal?(each) } }
        refuse_unplaced_keep!(name, plain.first.value)
      end

      # What +things+ handed to a `keep` stand for, in order: a value that is no handle of the
      # game's state as the KeptPlace that holds its place until the builder has read it. +record+
      # is the record's name, or the SaveList that holds them until it is given to a record.
      private def kept_entries(record, things)
        things.each_with_index.map do |thing, at|
          held = plain_value?(thing) || shared_number?(thing) || table_read_without_name?(thing)
          plain = held && !thing.is_a?(KeptPart) && !pool_part?(thing)
          next thing unless plain

          # A table read's line is noted now: a refusal comes after setup, past the line's stack.
          line = table_read_without_name?(thing) ? Messages::AuthorSource.at_author_line : nil
          KeptPlace.new(record: record, value: thing, at: at, count: things.size, line: line)
        end
      end

      # Is +thing+ a number that other places of setup hold too (Builder#handed_on_number?), so that
      # the one to keep is read from the line?
      private def shared_number?(thing) = DSL::Value === thing && !thing.name.nil? && @port.handed_on_number.call(thing.name)

      # Puts +entries+ (#kept_entries) in what record +name+ keeps, after the ones it keeps already.
      private def keep_entries(name, entries)
        keeping = @save_data_keeping.fetch(name)
        entries.each do |entry|
          case entry
          when KeptPlace then keeping << entry
          when KeptPart then keeping << entry.with(name: @port.kept_part_name.call(entry.name))
          else keeping << (pool_part?(entry) ? keep_pool_part(name, entry) : claim_kept_item!(name, entry))
          end
        end
      end

      # `list.keep(*things)` before +list+ (a DSL::SaveList) is given to a record: what is handed
      # over is held in +list+, and the place of each plain value is read from the line now, as a
      # record's `keep` reads it.
      def save_list_keep(list, things)
        entries = kept_entries(list, things)
        plain = entries.grep(KeptPlace)
        (@save_lists_kept ||= []) << list unless @save_lists_kept&.any? { |each| each.equal?(list) }
        list.hold(entries)
        return if plain.empty? || @port.read_kept_places.call(plain)

        list.release(plain)
        refuse_unplaced_keep!(nil, plain.first.value)
      end

      # Gives record +name+ what +list+ (a DSL::SaveList) holds, in the order it was kept, after
      # what the record keeps already.
      def save_list_give(list, name)
        if @save_data_settled
          raise ArgumentError, "save_data :#{name} is already laid out in save memory, so it cannot keep more. " \
                               "To fix this, give the list to it while the program is declared."
        end
        keep_entries(name, list.entries)
      end

      # A value `keep` was handed that is no handle of the game's state: a plain number, say, which
      # Ruby handed over as the number it holds. Where the builder can read from the line which
      # place it was read from (RubyCompiler::KeptPlaces), it stands in the record until then
      # (#replace_kept_place); +at+ is where it was among the +count+ things handed over.
      KeptPlace = Data.define(:record, :value, :at, :count, :line)  # :nodoc:

      # Is +thing+ a number read from a table that no variable holds, as a field setup started from
      # a table read is until a build has made it a variable? Where the place is read from the
      # line, it is kept as that place's.
      private def table_read_without_name?(thing)
        thing.is_a?(DSL::Value) && thing.name.nil? && thing.node.kind == :table_get
      end

      # A kept value the builder found no place for: refused in the words that fit what it is.
      private def refuse_unplaced_keep!(record, value, line: nil)
        if table_read_without_name?(value)
          words = worked_out_words(table_read: true)
          return refuse_non_state_keep!(record, words, table_read: true, line: line)
        end

        refuse_non_state_keep!(record, value.inspect)
      end

      # Is +thing+ none of what a record keeps: a variable's handle, a list or the random numbers?
      private def plain_value?(thing) = [DSL::RandomNumbers, DSL::List, DSL::Value].none? { |kind| thing.is_a?(kind) }

      # +kept+, a KeptPlace standing in its record, replaced by +handle+ (or by each of an Array of
      # handles), the variable of the place the builder read it from, or refused where +handle+ is
      # nil: the value was read from no place.
      def replace_kept_place(kept, handle, as: nil)
        record = kept.record.is_a?(DSL::SaveList) ? kept.record.record_name : kept.record
        refuse_unplaced_keep!(record, kept.value, line: kept.line) unless handle
        # A list never given to a record keeps nothing.
        return if record.nil?

        keeping = @save_data_keeping.fetch(record)
        at = keeping.index { |each| each.equal?(kept) }
        handles = handle.instance_of?(Array) ? handle : [handle]
        # A copy the compiler made is numbered in the order the game's lines ask for one.
        handles.each { |each| name_in_shape(each.name, as) if as && each.respond_to?(:name) && each.name.to_s.start_with?("__kept_") }
        keeping[at, 1] = handles.map { |each| pool_part?(each) ? keep_pool_part(record, each) : claim_kept_item!(record, each) }
      end

      # +claim+ is called once every routine is built, before the records are laid out, for a kept
      # Array whose items per-frame code gives a kind: until then an Array setup left empty is of no
      # kind.
      def claim_kept_array_later(&claim) = (@kept_array_claims ||= []) << claim

      # Must run before the records are laid out: a list that holds things and was never given to a
      # record, which would save nothing, and says so as a mistake of the game's.
      private def refuse_save_lists_given_to_no_record!
        list = (@save_lists_kept || []).find { |each| each.record_name.nil? && !each.entries.empty? } or return

        raise ArgumentError, "This save_list was given to no save_data record, so nothing in it is saved. " \
                             "To fix this, call keep_in with the record."
      end

      # Must run before the records are laid out: a plain value the builder never replaced.
      private def refuse_unreplaced_kept_places!
        kept = @save_data_keeping.values.flatten.grep(KeptPlace).first or return

        raise IR::InvariantError, "save_data :#{kept.record} holds #{kept.value.inspect}, which the builder never read a place for"
      end

      # A part kept whole (`keep part: :play`): every variable, list and pool the part declares, or a
      # scene's, as `start_over` puts back (Builder::Parts). Its members are only all known once every
      # routine is built, so it is held as it is until then, and #expand_kept_parts! puts its members
      # where it stands in the record, in the order the part declared them. A member added to the part
      # later is kept with no change to the record; it changes the record's shape, so a save made
      # before reads as empty, as a moved keep does.
      KeptPart = Data.define(:name)  # :nodoc:

      # Each part a record keeps, as its members, once every routine is built.
      #   - A member this record keeps already, by a `keep` of its own or an earlier part, is kept
      #     once, where it was kept first; a pool kept whole takes the place of any field of it the
      #     record keeps on its own. One ANOTHER record keeps is refused, as a keep of it would be.
      #   - A `game_variables` name marked `saved: false` is left out, as the mark says, and so is a
      #     member the part marks unsaved (Parts::Member#saved): an `each_pass` job's flag for the
      #     step under way, which a load must not put back half way through a step, and a sprite's
      #     shown flag on a painted screen, since a load puts back numbers and lists, not the picture.
      #   - The framework's own members (a timer's count, a job's running flag, a sprite's place) are
      #     named by the order the build made them, so their names are left out of the record's shape
      #     (#save_shape_name): a timer added elsewhere in the game renumbers them, and must not make
      #     every save read as empty. What they are, in what order, still is the shape.
      def expand_kept_parts!
        claims = @kept_array_claims || []
        @kept_array_claims = nil
        claims.each(&:call)
        refuse_save_lists_given_to_no_record!
        refuse_unreplaced_kept_places!
        @save_data_keeping.each do |record, keeping|
          next unless keeping.any?(KeptPart)

          whole = keeping.grep(DSL::Pool) + keeping.grep(KeptPart).flat_map { |part| part_pools(record, part) }
          settled = []
          keeping.each do |one|
            case one
            when KeptPart then add_part_kept(record, one, settled)
            when DSL::Pool::Column then settled << one unless whole.include?(one.pool)
            else settled << one unless settled.include?(one)
            end
          end
          keeping.replace(settled)
        end
      end

      private def part_members!(record, part)
        @port.handle.members_of_part(part.name) or
          raise ArgumentError, "save_data :#{record} keeps part: :#{part.name}, and the game has no part or scene " \
                               ":#{part.name}. #{@port.handle.known_parts_sentence} To fix this, use one of those names, " \
                               "or write `part :#{part.name}` above what it declares."
      end

      private def part_pools(record, part) = part_members!(record, part).select { |member| member.kind == :pool }.map(&:thing)

      # Add the members of +part+ that +settled+ does not hold yet to it, claimed for +record+.
      private def add_part_kept(record, part, settled)
        part_members!(record, part).each do |member|
          case member.kind
          when :pool
            next if settled.include?(member.thing)

            claim_part_pool!(record, member.thing)
            settled << member.thing
          when :var, :list
            name = member.thing
            next if !member.saved || @port.handle.unsaved_variable?(name) || @save_data_kept[name] == record

            settled << claim_kept!(record, part_member_item(member))
            next name_in_shape(name, member.drawn) if member.drawn

            @save_data_unnamed << name if member.framework
          end
        end
      end

      private def part_member_item(member)
        return kept_list(member.thing) if member.kind == :list

        Kept.new(kind: :var, name: member.thing, at: 0, width: :word, count: 1)
      end

      # +item+ (a Kept) as kept by +record+, refused where another record keeps it.
      private def claim_kept!(record, item)
        if (owner = @save_data_kept[item.name])
          raise ArgumentError, "save_data :#{record} keeps #{kept_words(item.name)}, and save_data :#{owner} " \
                               "keeps it too. To fix this, keep it in one of them."
        end
        @save_data_kept[item.name] = record
        item
      end

      # A pool a part keeps whole: each field claimed for +record+, refused only where another
      # record keeps one, since a field this record keeps on its own is replaced by the whole pool.
      private def claim_part_pool!(record, pool)
        pool.field_names.map { |field| pool.field_list(field) }.each do |name|
          owner = @save_data_kept[name]
          next @save_data_kept[name] = record if owner.nil? || owner == record

          raise ArgumentError, "save_data :#{record} keeps #{pool.inspect}, and save_data :#{owner} keeps it " \
                               "too. To fix this, keep it in one of them."
        end
      end

      # The name a kept thing has in its record's shape: its own, or nothing for one the framework named.
      private def save_shape_name(name) = @save_data_unnamed.include?(name) ? nil : (@save_data_shape_names&.[](name) || name)

      # The kept variable +name+, which the build named, goes by +as+ in its record's shape.
      private def name_in_shape(name, as) = (@save_data_shape_names ||= {})[name] = as

      # A pool, or one field of one, is kept as the lists and variables it is made of, which
      # are only all known once the program is built (see DSL::Pool#saved_lists_and_vars) — so it is
      # held as it is until the record is laid out. Kept twice is refused here, where the
      # game wrote it: a whole pool claims each of its fields, so a field kept elsewhere
      # clashes with it too.
      def pool_part?(thing) = thing.is_a?(DSL::Pool) || thing.is_a?(DSL::Pool::Column)

      def keep_pool_part(record, thing)
        pool = thing.is_a?(DSL::Pool) ? thing : thing.pool
        names = thing.is_a?(DSL::Pool) ? pool.field_names.map { |one| pool.field_list(one) } : [pool.field_list(thing.field)]
        names.each do |name|
          if (owner = @save_data_kept[name])
            raise ArgumentError, "save_data :#{record} keeps #{thing.inspect}, and save_data :#{owner} keeps it " \
                                 "too. To fix this, keep it in one of them."
          end
        end
        names.each { |name| @save_data_kept[name] = record }
        thing
      end

      # What a pool, or one field of one, is kept as, now that the program is built: each list
      # at the width and length it was made with, and each variable as a word.
      def pool_items(thing)
        lists, vars = thing.is_a?(DSL::Pool) ? thing.saved_lists_and_vars : [[thing.pool.field_list(thing.field)], []]
        lists.map { |name| kept_list(name) } +
          vars.map { |name| Kept.new(kind: :var, name: name, at: 0, width: :word, count: 1) }
      end

      def kept_list(name)
        made = list_new_node(name)
        Kept.new(kind: :list, name: name, at: 0, width: made.width || :word, count: made.capacity)
      end

      # Lay every record out, once the whole program is declared: where each kept thing sits,
      # how big a copy is, whether the records fit in save memory, and every routine that
      # reads or writes them — the table of places, the job queue, each record's own. The
      # Builder calls this after building every routine the game wrote, which is the last
      # place a `keep` can come from, and builds the routines declared here after it.
      def lay_out_save_records
        return if @save_data_settled

        @save_data_settled = true
        @save_data.transform_values! { |layout| layout_with_kept(layout) }
        lay_out_save_var_record(saved_vars, save_memory)
        return if @save_data.empty?

        refuse_records_over_save_memory!
        @save_memory_layout = save_memory
        @halves = SaveHalf.new(@port, memory: @save_memory_layout)
        SavePlaces.new(@port, memory: @save_memory_layout, records: @save_data,
                              table_record: lambda do |kept, place:, in_save_memory:|
                                declare_table_record(kept, place: place, in_save_memory: in_save_memory)
                              end,
                              halves: @halves).declare
        @jobs.lay_out(memory: @save_memory_layout, halves: @halves, fast: fast_for_queue)
        @save_data.each_value { |layout| declare_save_data_record(layout) }
        declare_save_var_saving
      end

      # What a routine of any record sets and reads before it calls another record's: where a half is,
      # whether it is good, and its sequence, for the scan, and the address a write or a load works at.
      SHARED_SCRATCH = %i[at at0 at1 v0 v1 s0 s1 started winner].freeze  # :nodoc:

      # Everything the routines need to know about one record, worked out once. +place+ is
      # where it starts in save memory: a number for the table of places, which never moves,
      # and for a record the name of a variable, set at power-on from that table. +number+
      # counts the records from 1 in the order they were declared, which is how a job marks
      # whose it is; the table of places, which is written without jobs, is 0.
      #
      # +pools+ is each pool, and each field of one, the record keeps (their lists and variables
      # are in +kept+ too), for the reset that has to put a pool back rather than empty it.
      #
      # +fast+ is what the game set about where the record's routines run from: true for the
      # console's quick memory, false for the cartridge, nil for nothing given.
      #
      # Until the program is fully declared a record's +kept+, +body+, +half+, +shape+ and
      # +pools+ are nil (see #declare), so anything that reads them too early fails where it
      # reads.
      Layout = Data.define(:name, :copies, :kept, :body, :half, :place, :shape, :key, :number, :when_busy,  # :nodoc:
                           :pools, :fast) do
        def routine(job) = Messages::MadeNames.make(:save_record, record: name, piece: job)
        # The variables a routine of a record works in. The ones SHARED_SCRATCH names are shared by every
        # record. That is safe while no shared variable is live across a call: a routine sets one and reads
        # it again before it calls anything that can set it (every record's routines set the same ones).
        # SaveJobs#save_job_snapshot_into_half is the case that depends on this: it sets `at` only after
        # the call to pick_slot, which finishes a job and so works in `at` itself, and reads it before
        # the next call. The rest (the copy a caller names, whether a save failed) hold a value between
        # one routine and the next, so each record has its own.
        def scratch(what)
          return Messages::MadeNames.make(:save_jobs, piece: :"scan_#{what}") if SHARED_SCRATCH.include?(what)

          Messages::MadeNames.make(:save_record, record: name, piece: what)
        end
        def directory(what) = Messages::MadeNames.make(:save_directory, record: name, kept: what)
        def place_node = place.is_a?(Integer) ? Build.int(place) : Build.var_ref(place)
        # What the game knows about copy +copy+ without reading save memory (see
        # SaveRecords#declare_save_data_lists), as a value node.
        def directory_at(what, copy) = Build.list_get(directory(what), copy)
        # Whether +copy+ is a copy this record has, as a value node: 1 or 0.
        def copy_in_range(copy)
          Build.binop(:&, Build.binop(:>=, copy, Build.int(0)), Build.binop(:<, copy, Build.int(copies)))
        end
      end

      private

      # A record's layout before what it keeps is known, counted against the records a game
      # can have, with the variables its routines work in declared.
      def new_record_layout(name, copies:, when_busy:, fast: nil)
        @jobs ||= SaveJobs.new(@port, records: @save_data)
        place = Messages::MadeNames.make(:save_record, record: name, piece: :place)
        layout = Layout.new(name: name, copies: copies, kept: nil, body: nil, half: nil, place: place,
                            shape: nil, key: IR::SaveLayout.record_key(name),
                            number: @save_data.size + 1, when_busy: when_busy, pools: nil, fast: fast)
        check_save_data_count!(layout)
        declare_save_data_vars(layout)
        layout
      end

      # What an error calls record +name+: the name the game declared it with, or, for the
      # record the framework keeps the save_vars in on flash, what that record is.
      def record_words(name)
        name == SaveVarRecord::SAVE_VAR_RECORD ? SaveVarRecord::SAVE_VAR_RECORD_WORDS : "save_data :#{name}"
      end

      # The same at the start of a sentence.
      def record_words_first(name) = record_words(name).sub(/\Athe/, "The")

      def check_save_data_name!(name, copies)
        unless Messages::MadeNames::RECORD_NAME.match?(name)
          raise ArgumentError, "save_data #{name.inspect}: this name cannot name a record. A record name is " \
                               "letters and digits, with one underscore between words (for example " \
                               ":file or :high_scores). Use a name of that form."
        end
        if @save_data.key?(name)
          raise ArgumentError, "save_data :#{name} is declared twice. To fix this, give each one its own name."
        end
        return if copies.is_a?(Integer) && copies >= 1

        raise ArgumentError, "save_data :#{name} was given `copies: #{copies.inspect}`. " \
                             "It must be a whole number, 1 or more."
      end

      # What a save, erase or copy of this record does when one of the record's is already in
      # hand. Waiting is the default because it is the one that loses nothing.
      WHEN_BUSY = %i[wait replace refuse].freeze  # :nodoc:

      def check_save_data_when_busy!(name, when_busy)
        return if WHEN_BUSY.include?(when_busy)

        raise ArgumentError, "save_data :#{name} was given `when_busy: #{when_busy.inspect}`. It must be " \
                             ":wait (the default: it waits its turn), :replace (it takes the place of the " \
                             "one not yet written) or :refuse (it does nothing and failed? holds)."
      end

      # Where the record's routines run from is `func`'s word, with `func`'s three answers.
      def refuse_invalid_save_data_fast!(name, fast)
        return if [true, false, nil].include?(fast)

        raise ArgumentError, "save_data :#{name} was given `fast: #{fast.inspect}`. It must be true or false. " \
                             "`fast: true` keeps the record's save routines in the console's quick memory. " \
                             "`fast: false` keeps them in the cartridge. To let the build decide, leave `fast:` out."
      end

      # The jobs that write to save memory, and so go through the queue and are written a
      # piece each pass.
      JOBS_THAT_WRITE = %i[save erase copy].freeze  # :nodoc:

      # Where one of a record's routines is kept, from what the game set for the record:
      # true for the quick memory, false for the cartridge, nil for the build to decide.
      #
      # `fast: false` applies to every routine the record has. `fast: true` applies to the two
      # routines every pass of a write runs — the one that writes a piece, and the one that
      # looks the copy over when the last piece is in — and only when the game asks for a job
      # that writes. That is what a save spends its frames in. The jobs themselves (save,
      # load, erase, copy, put back) each run once, on the pass that asks for them, and are a
      # small part of it; insisted on as well, they came to more than twice the room, and in a
      # big game that room is what the game loop and the music needed. So they are left to the
      # build like any routine.
      #
      # What the game asks for is known by now: every routine it wrote is built before the
      # records are laid out.
      def fast_for(layout, job)
        return layout.fast unless layout.fast
        return nil unless %i[step scan].include?(job)

        insists_on_writing?(layout) ? true : nil
      end

      # Did the game set `fast: true` on this record, and ask it for a job that writes?
      def insists_on_writing?(layout) = layout.fast && @save_jobs_asked[layout.name].intersect?(JOBS_THAT_WRITE)

      # Where the queue's own routines are kept, which no game sets for them: they are every
      # record's, and a write goes through them on its way to the record's own. So they go
      # where the game's records decide between them — the quick memory when a record that
      # insisted on it writes, since those writes pass through here; the cartridge when every
      # record the game declared was kept out; and wherever the build decides otherwise.
      #
      # The record the framework keeps the `save_var`s in has no word of its own, so it is
      # left out of the asking.
      def fast_for_queue
        declared = @save_data.each_value.reject { |layout| layout.name == SaveVarRecord::SAVE_VAR_RECORD }
        return true if declared.any? { |layout| insists_on_writing?(layout) }
        return false if declared.any? && declared.all? { |layout| layout.fast == false }

        nil
      end

      # Where each kept thing sits in the body, and what the record's shape and key are. Where
      # the record sits in save memory is not decided here: the table of places decides, at
      # power-on (see SavePlaces).
      def lay_out_save_data(name, copies, kept, place:, number: 0, when_busy: :wait, pools: [], fast: nil)
        at = 0
        placed = kept.map { |item| item.with(at: at).tap { |one| at += one.bytes } }
        shape = IR::SaveLayout.shape(placed.map { |item| [item.kind, save_shape_name(item.name), item.width, item.count] })
        Layout.new(name: name, copies: copies, kept: placed, body: at, half: IR::SaveLayout.half_bytes(at),
                   place: place, shape: shape, key: IR::SaveLayout.record_key(name), number: number,
                   when_busy: when_busy, pools: pools, fast: fast)
      end

      def check_save_data_count!(layout)
        records = [*@save_data.each_value, layout]
        rows = (named_save_memory || IR::SaveLayout::PACKED).table_rows
        if records.length > rows
          raise ArgumentError, "#{record_words_first(layout.name)} is record #{records.length}, and a game can have " \
                               "#{rows}. To fix this, keep more in fewer records."
        end
        return unless (same = @save_data.each_value.find { |other| other.key == layout.key })

        raise ArgumentError, "save_data :#{layout.name} and save_data :#{same.name} have names the save " \
                             "memory cannot tell apart. To fix this, rename one of them."
      end

      # The records must fit the cartridge's save memory: the size the game named with
      # `save_memory:`, or else the biggest there is. Asked once the records are laid out, since
      # what they keep is only known then.
      def refuse_records_over_save_memory!
        refuse_records_over_biggest_memory! unless needed_save_memory
        named = named_save_memory
        return if named.nil? || named.fits?(record_halves)

        records = "save_data records"
        records += ", with the record that keeps its save_var numbers," if save_vars_in_record?
        refuse_records_over_small_eeprom!(named, records) if named.small_eeprom?
        refuse_records_over_named_file!(named, records) if @port.console.save_memory_by_need
        smallest = named.eeprom? ? " #{named.kilobytes}K, the EEPROM, is the smallest save memory there is." : ""
        raise ArgumentError, "This game asks for `save_memory: #{named.kilobytes}`, and its #{records} need " \
                             "#{needed_save_memory.kilobytes}K.#{smallest} To fix this, ask for `save_memory: " \
                             "#{needed_save_memory.kilobytes}`, or keep less in each record, or use fewer copies."
      end

      # Where the save is a file, leaving the size out gives the records the size they need.
      def refuse_records_over_named_file!(named, records)
        raise ArgumentError, "This game asks for `save_memory: #{named.kilobytes}`, and its #{records} need " \
                             "#{needed_save_memory.kilobytes}K. To fix this, leave `save_memory:` out of the game, and " \
                             "the save file is as big as the records need. Or keep less in each record, or use fewer copies."
      end

      # The 512-byte EEPROM is the smallest chip, so the way out is a bigger one, or less to keep.
      def refuse_records_over_small_eeprom!(named, records)
        raise ArgumentError, "This game asks for `save_memory: #{named.kilobytes}`, the 512-byte EEPROM. Its #{records} " \
                             "need #{named.bytes_filled(record_halves)} bytes there, and the chip has #{named.size}. " \
                             "To fix this, ask for `save_memory: #{IR::SaveLayout::EEPROM}`, or keep less in each " \
                             "record, or use fewer copies."
      end

      # The records in the order they were declared, each with what it keeps laid out. The
      # first that does not fit beside the ones before it is the one named, with the bytes the
      # records need laid out in the biggest memory the console's cartridge can carry, and that
      # memory's bytes.
      def refuse_records_over_biggest_memory!
        records = @save_data.values
        biggest = IR::SaveLayout.pickable(@port.save_memories).last
        over = records.each_index.find { |i| !biggest.fits?(records[0..i].map { |one| [one.half, one.copies] }) }
        sizes = records.map { |one| "#{record_words(one.name).delete_prefix('save_data ')} #{biggest.record_room(one.half, one.copies)}" }
        raise ArgumentError, "#{record_words_first(records[over].name)} does not fit in save memory. A " \
                             "#{@port.console.title} cartridge keeps at most #{biggest.kilobytes}K of save memory " \
                             "(#{biggest.size} bytes), and the records need #{biggest.bytes_filled(record_halves)} " \
                             "bytes. The game keeps each copy two times, so that a save cut off half way cannot " \
                             "lose it. The records take: #{sizes.join(', ')} bytes. To fix this, keep less in " \
                             "each record, or use fewer copies.#{roomier_variant_words}"
      end

      # Where the console has a variant whose cartridge keeps the records, the words that name it:
      # a Super Nintendo with a Super FX chip, which keeps more than a plain cartridge.
      def roomier_variant_words
        console = @port.console
        kit = Console.for(console.name)
        variant = kit.variants.each_value.find do |one|
          memories = one.changes[:save_memories] or next false
          offered = memories.map { |kilobytes, chip| IR::SaveLayout.memory(kilobytes, chip) }
          memories != console.save_memories && IR::SaveLayout.smallest_fitting(record_halves, offered)
        end
        return "" unless variant

        kept = variant.changes[:save_memories].last.first
        " Or build the game for a #{kit.description.title} with #{variant.title} " \
          "(`variants: { #{console.name}: :#{variant.name} }`), which keeps #{kept}K of save memory."
      end

      # +layout+ with what it keeps laid out — or a friendly error for a record that keeps
      # nothing, which would save an empty copy and load nothing back.
      def layout_with_kept(layout)
        keeping = @save_data_keeping.fetch(layout.name)
        pools = keeping.select { |one| pool_part?(one) }
        kept = keeping.flat_map { |one| pool_part?(one) ? pool_items(one) : [one] }
        kept += kept_part_started(layout.name, keeping, kept)
        if kept.empty?
          raise ArgumentError, "save_data :#{layout.name} keeps nothing, so a save of it has nothing to save. " \
                               "To fix this, name what it keeps: `files.keep hearts`, or " \
                               "`save_data :#{layout.name} do keep hearts end`."
        end

        lay_out_save_data(layout.name, layout.copies, kept, place: layout.place, number: layout.number,
                                                            when_busy: layout.when_busy, pools: pools,
                                                            fast: layout.fast)
      end

      # The hidden numbers that keep the Arrays +record+ keeps to one filling by the part that made
      # them (Builder#part_started_for), each kept beside them, unnamed in the record's shape as the
      # framework's own are. Without it a game loaded on a fresh power-on would fill them again on
      # top of what it loaded.
      def kept_part_started(record, keeping, kept)
        arrays = keeping.map { |one| pool_part?(one) ? (one.is_a?(DSL::Pool) ? one : one.pool).name : one.name }
        flags = arrays.filter_map { |name| @port.handle.part_started_for(name) }.uniq
        flags.reject { |flag| kept.any? { |item| item.name == flag } }.map do |flag|
          @save_data_unnamed << flag
          claim_kept!(record, Kept.new(kind: :var, name: flag, at: 0, width: :word, count: 1))
        end
      end

      # One record's lists, buffer, power-on scans and routines, once it is laid out.
      def declare_save_data_record(layout)
        declare_save_data_lists(layout)
        @jobs.declare_snapshot_buffer(layout)
        layout.copies.times do |copy|
          at_boot(Build.set(layout.scratch(:copy), Build.int(copy)))
          at_boot(Build.call(layout.routine(:scan)))
        end
        declare_save_data_routines(layout, %i[scan load reset])
        { save: SaveJobs::SAVE, erase: SaveJobs::ERASE, copy: SaveJobs::COPY }.each do |job, kind|
          declare_func(layout.routine(job), fast: fast_for(layout, job)) { @jobs.emit_request(layout, kind) }
        end
        declare_func(layout.routine(:step), fast: fast_for(layout, :step)) { @jobs.emit_run_phase(layout) }
      end

      # The variables a record's routines work in, and the one its place in save memory is
      # kept in. Named where the record is declared, because the lines that save it or ask
      # about it name them before the record is laid out.
      def declare_save_data_vars(layout)
        %i[copy from at at0 at1 v0 v1 s0 s1 started winner failed].each { |what| ensure_var(layout.scratch(what)) }
        ensure_var(layout.place) unless layout.place.is_a?(Integer)
      end

      # What the game can ask about each copy without reading save memory: whether it is
      # good, which of its two halves is the newer, and that half's sequence number. Worked
      # out at power-on, and again after each job.
      def declare_save_data_lists(layout)
        %i[state half seq].each do |what|
          at_boot(Build.list_new(layout.directory(what), layout.copies, width: what == :seq ? :word : :byte, full_of: 0))
        end
      end

      # The table of places, laid out and declared the way a record is, with only the routines
      # it needs: it is found at power-on, read, and written back (see SavePlaces).
      def declare_table_record(kept, place:, in_save_memory:)
        table = lay_out_save_data(IR::SaveLayout::TABLE_RECORD, 1, kept, place: place)
        declare_save_data_vars(table)
        declare_save_data_lists(table)
        # Where the table is kept in save memory it is read and written there (SavePlaces), so it has no
        # lists to load into or save from.
        declare_save_data_routines(table, in_save_memory ? %i[scan] : %i[scan save load])
        table
      end

      # The routines +jobs+ names, each kept where the record's word puts it (see #fast_for). A record's
      # erase and copy are never among them: those are jobs run a piece a pass (SaveJobs).
      def declare_save_data_routines(layout, jobs)
        jobs.each { |job| declare_func(layout.routine(job), fast: fast_for(layout, job)) { emit_save_data_routine(job, layout) } }
      end

      # The body of +layout+'s routine for +job+.
      def emit_save_data_routine(job, layout)
        case job
        when :scan then save_data_scan(layout)
        when :save then save_data_save(layout)
        when :load then save_data_load(layout)
        when :reset then save_data_reset(layout)
        else raise ArgumentError, "a save_data record has no routine #{job.inspect}"
        end
      end

      # --- the routines' bodies, run while the routines are built ---

      # Look one copy over: which half is good and newer, and so what the copy is.
      #
      # A half is good when it has the marker, the record's shape, and a checksum that matches
      # its bytes. Of two good halves the one with the higher sequence number is the copy. With
      # neither good, a half that was started — marker and shape, but a checksum that does not
      # match — is a save cut off before it could finish: the copy is damaged. A half with no
      # marker, or another record's shape, was never this record's, and the copy is empty.
      #
      # The body is summed only for a half that has the marker and the shape, as a retail
      # cartridge checks a block's signature before its sum: a half never written costs one
      # read, not a pass over every byte of it. So setting up at power-on costs what the saves
      # on the chip hold, which on an empty chip is nothing, and on a slow console that was most
      # of the frames before the first pass.
      def save_data_scan(layout)
        copy = sd_var(layout.scratch(:copy))
        started = layout.scratch(:started)
        record(Build.set(started, sd_int(0)))
        2.times do |half|
          at = layout.scratch(:"at#{half}")
          record(Build.set(at, @halves.half_at(layout, copy, sd_int(half))))
          here = sd_var(at)
          # Good starts as marked, and is narrowed to summed only where it was marked. The shape
          # is read only behind a marker, so a half never written costs one read.
          good = layout.scratch(:"v#{half}")
          record(Build.set(good, sd_int(0)))
          sd_when(sd_eq(sd_read(sd_add(here, sd_int(IR::SaveLayout::MARKER_AT))), sd_int(IR::SaveLayout::MARKER))) do
            record(Build.set(good, sd_eq(sd_read(sd_add(here, sd_int(IR::SaveLayout::SHAPE_AT))), sd_int(layout.shape))))
          end
          record(Build.set(started, Build.binop(:|, sd_var(started), sd_var(good))))
          # The sequence number is read only here too: it is only ever compared for a half that
          # turns out good.
          sd_when(sd_eq(sd_var(good), sd_int(1))) do
            record(Build.set(good, sd_eq(sd_read(sd_add(here, sd_int(IR::SaveLayout::CHECKSUM_AT))),
                                         Build.save_sum(sd_add(here, sd_int(IR::SaveLayout::HEADER)), sd_int(layout.body)))))
            record(Build.set(layout.scratch(:"s#{half}"), sd_read(sd_add(here, sd_int(IR::SaveLayout::SEQUENCE_AT)))))
          end
        end
        winner = layout.scratch(:winner)
        record(Build.set(winner, sd_int(-1)))
        sd_when(sd_eq(sd_var(layout.scratch(:v0)), sd_int(1))) { record(Build.set(winner, sd_int(0))) }
        newer = Build.binop(:|, sd_eq(sd_var(winner), sd_int(-1)),
                            Build.binop(:>, sd_var(layout.scratch(:s1)), sd_var(layout.scratch(:s0))))
        sd_when(sd_and(sd_eq(sd_var(layout.scratch(:v1)), sd_int(1)), newer)) { record(Build.set(winner, sd_int(1))) }

        state = IR::SaveLayout::STATES
        record(Build.list_set(layout.directory(:half), copy, sd_var(winner)))
        sd_when(sd_eq(sd_var(winner), sd_int(-1))) do
          record(Build.list_set(layout.directory(:seq), copy, sd_int(0)))
          record(Build.list_set(layout.directory(:state), copy,
                                Build.binop(:*, sd_var(layout.scratch(:started)), sd_int(state.index(:damaged)))))
        end.else do
          at = @halves.half_at(layout, copy, sd_var(winner))
          record(Build.set(layout.scratch(:at), at))
          # The winner's sequence number, read above: s0, or s1 for the second half.
          s0 = sd_var(layout.scratch(:s0))
          record(Build.list_set(layout.directory(:seq), copy,
                                sd_add(s0, sd_op(:*, sd_var(winner), sd_op(:-, sd_var(layout.scratch(:s1)), s0)))))
          erased = sd_eq(sd_read(sd_add(sd_var(layout.scratch(:at)), sd_int(IR::SaveLayout::KIND_AT))),
                         sd_int(IR::SaveLayout::ERASED))
          sd_when(erased) { record(Build.list_set(layout.directory(:state), copy, sd_int(state.index(:erased)))) }
            .else { record(Build.list_set(layout.directory(:state), copy, sd_int(state.index(:good)))) }
        end
      end

      # Save the table of places in one go (see SavePlaces): its body into the older half, then
      # the header, the checksum last of all — until that is written the half cannot pass for
      # good, so a save cut off anywhere leaves the other half as the table. The game's own
      # records are written the same way, but a piece a pass (see SaveJobs); the table is written
      # only at power-on, before the game has anything to show, so it is written whole.
      #
      # The half is looked over again once it is in (SaveHalf#emit_half_commit) only where the
      # table read as good before it was written. A second write in the same power-on goes in the
      # half that read back names, and only a table the chip already held is written twice: one
      # the chip did not hold is written once (SavePlaces#save_places_fresh), and its state is
      # not asked for again before the next power-on.
      def save_data_save(layout)
        copy = sd_var(layout.scratch(:copy))
        held = sd_eq(layout.directory_at(:state, copy), sd_int(IR::SaveLayout::STATES.index(:good)))
        save_data_write(layout, IR::SaveLayout::SAVED, read_back: held) do |body|
          layout.kept.each { |item| emit_write_kept_item(item, body) }
        end
      end

      # A new game: each kept variable set to what it was declared with, each kept list emptied.
      # The random numbers roll on: a new game that started them where power-on does would
      # play the same rolls as every new game before it.
      #
      # A kept pool is put back as power-on leaves it — every slot there and free — rather than
      # emptied the way a kept list is, which would leave it with no slots at all. A field kept
      # on its own is nought in every slot.
      def save_data_reset(layout)
        pooled = layout.pools.flat_map { |part| pool_items(part).map(&:name) }
        layout.pools.each { |part| reset_pool_part(part, layout.pools) }
        layout.kept.each do |item|
          next if random_numbers?(item.name) || pooled.include?(item.name)
          # A list a build started in a chosen state gave items holds them again, as power-on made it.
          next @port.emit_list_start.call(item.name) if item.kind == :list && @port.chosen_list_start.call(item.name)
          # A list declared full of a value is made full again, as power-on made it.
          made = list_new_node(item.name) if item.kind == :list
          next record(Build.list_new_like(made)) if made&.full_of
          next repeat(DSL::Value.new(handle, Build.list_len(item.name))) { |_| record(Build.list_drop(item.name, from: :back)) } if item.kind == :list

          start = start_value(item.name)
          record(Build.set(item.name, start ? start.copy : sd_int(0)))
        end
      end

      def reset_pool_part(part, parts)
        return pool_refill(part).each { |node| record(node) } if part.is_a?(DSL::Pool)
        return if parts.include?(part.pool) # the whole pool's refill puts this field back too

        list = part.pool.field_list(part.field)
        repeat(part.pool.capacity) { |i| record(Build.list_set(list, i.node, sd_int(0))) }
      end

      # A whole half written in one go, in the safe order (see SaveHalf): opened, the body the
      # block writes, closed.
      def save_data_write(layout, kind, read_back: true)
        copy = sd_var(layout.scratch(:copy))
        sd_when(layout.copy_in_range(copy)) do
          record(Build.set(layout.scratch(:at), @halves.half_to_write(layout, copy)))
          here = sd_var(layout.scratch(:at))
          @halves.emit_half_header(layout, here)
          yield sd_add(here, sd_int(IR::SaveLayout::HEADER))
          @halves.emit_half_commit(layout, here, copy, kind, read_back: read_back)
        end
      end

      # One kept thing into the body: a variable as a word; a list as its length and then its
      # items, at the width the list keeps them.
      def emit_write_kept_item(item, body)
        return record(Build.save_write(item.value_at(body), sd_var(item.name))) if item.kind == :var

        record(Build.save_write(item.value_at(body), Build.list_len(item.name)))
        record(Build.save_store_list(item.name, at: item.slot_at(body, sd_int(0)), width: item.width, index: declare_loop_counter))
      end

      # Load a copy into the game's state, when it is good; otherwise nothing changes, so a
      # game can load its settings at power-on with no test around it.
      def save_data_load(layout)
        copy = sd_var(layout.scratch(:copy))
        good = sd_eq(layout.directory_at(:state, copy), sd_int(IR::SaveLayout::STATES.index(:good)))
        sd_when(layout.copy_in_range(copy)) do
          sd_when(good) do
            record(Build.set(layout.scratch(:at), @halves.newer_half_at(layout, copy)))
            body = sd_add(sd_var(layout.scratch(:at)), sd_int(IR::SaveLayout::HEADER))
            layout.kept.each { |item| emit_read_kept_item(item, body) }
            layout.pools.grep(DSL::Pool).each { |pool| pool.draw_order_stale_nodes.each { |node| record(node) } }
          end
        end
      end

      def emit_read_kept_item(item, body)
        return record(Build.set(item.name, sd_read(item.value_at(body)))) if item.kind == :var

        record(Build.save_load_list(item.name, at: item.slot_at(body, sd_int(0)), count: sd_read(item.value_at(body)),
                                               most: item.count, width: item.width, index: declare_loop_counter))
      end

      public

      # What one thing named in `keep` is, checked: a variable or a list the game declared,
      # kept by no other record, and not a `save_var`, which saves itself as it changes.
      def claim_kept_item!(record, thing)
        item = kept_item_for(record, thing)
        if (owner = @save_data_kept[item.name])
          them = random_numbers?(item.name) ? "them" : "it"
          raise ArgumentError, "save_data :#{record} keeps #{kept_words(item.name)}, and save_data :#{owner} " \
                               "keeps #{them} too. To fix this, keep #{them} in one of them."
        end
        if save_var?(item.name)
          raise ArgumentError, "save_data :#{record} keeps :#{item.name}, which is a `save_var`. A save_var " \
                               "saves itself each time it changes. To fix this, give it a number with no `save_var`, " \
                               "or leave it out of the record."
        end
        if @port.handle.unsaved_variable?(item.name)
          raise ArgumentError, "save_data :#{record} keeps :#{item.name}, and `game_variables` names it with " \
                               "`saved: false`. A save never keeps a variable with that mark. To fix this, " \
                               "remove it from the record, or move it to a `game_variables` line without `saved: false`."
        end
        @save_data_kept[item.name] = record
        item
      end

      def kept_item_for(record, thing)
        case thing
        when DSL::RandomNumbers
          Kept.new(kind: :var, name: thing.name, at: 0, width: :word, count: 1)
        when DSL::List
          made = list_new_node(thing.name)
          Kept.new(kind: :list, name: thing.name, at: 0, width: made.width || :word,
                   count: made.capacity)
        when DSL::Value
          return Kept.new(kind: :var, name: thing.name, at: 0, width: :word, count: 1) if thing.name

          table = thing.node.kind == :table_get
          refuse_non_state_keep!(record, worked_out_words(table_read: table), table_read: table)
        else
          refuse_non_state_keep!(record, thing.inspect)
        end
      end

      # A table read has a place to go back to, a table, but the record needs a number of its own
      # to write into the save and to restore, so the fix is a variable set from the table.
      def worked_out_words(table_read:)
        return "a number worked out from other things" unless table_read

        "a number read from a table as the game runs"
      end

      def refuse_non_state_keep!(record, what, table_read: false, line: nil)
        subject = record ? "save_data :#{record}" : "A save_list"
        fix = table_read ? "give a name the number from the table, then keep the name" : "give it one of those"
        raise ArgumentError, "#{subject} was asked to keep #{what}. A record keeps the game's " \
                             "own state: a number the game changes, an Array the game changes, or an Array " \
                             "of Structs. To fix this, #{fix}." \
                             "#{line || Messages::AuthorSource.at_author_line}"
      end

      # --- what the handles call ---

      # Run one of a record's routines for copy +copy+ (a node). A save, an erase or a copy only
      # asks for a job (see SaveJobs); a load reads save memory, so the record's jobs are
      # finished first.
      def emit_save_data_call(layout, job, copy)
        @save_jobs_asked[layout.name] << job
        @jobs.emit_finish_jobs_of(layout) if job == :load
        record(Build.set(layout.scratch(:copy), copy))
        record(Build.call(layout.routine(job)))
      end

      def emit_save_data_copy_call(layout, from, to)
        record(Build.set(layout.scratch(:from), from))
        emit_save_data_call(layout, :copy, to)
      end

      # What copy +copy+ is, as a number counting into IR::SaveLayout::STATES; a copy the record
      # does not have reads as empty. It is read from save memory, so the record's jobs are
      # finished first, just before the line that asks.
      def save_data_state_after_jobs(layout, copy)
        @jobs.emit_finish_jobs_of(layout)
        save_data_state_node(layout, copy)
      end

      def save_data_state_node(layout, copy)
        within = layout.copy_in_range(copy)
        index = Build.clamped(copy, sd_int(0), sd_int(layout.copies - 1))
        Build.binop(:*, within, layout.directory_at(:state, index))
      end

      # One peek at a COPY, written wherever the game reads it — which on a file-select screen
      # is before the record names what it keeps, so where the thing sits in a copy is not known
      # yet. The line gets a stand-in for the number, named after the record, and
      # #resolve_save_data_peeks puts the real reading in its place once every record is laid
      # out. What the reading does is fixed here: the record's jobs are finished first, just
      # before the line that asks, because the reading is of save memory.
      #
      # +shape+ is how the game read it: :number for a variable, :item (with +index+) for one
      # item of a list, :length for how many a list holds.
      PeekSite = Data.define(:record, :name, :copy, :shape, :index)  # :nodoc:

      def peek_stand_in(layout, copy, name, shape, index: nil)
        @jobs.emit_finish_jobs_of(layout)
        stand_in = Messages::MadeNames.make(:save_record, record: layout.name, piece: :"peek#{@save_data_peeks.size}")
        @save_data_peeks[stand_in] = PeekSite.new(record: layout.name, name: name, copy: copy, shape: shape,
                                                  index: index)
        Build.var_ref(stand_in)
      end

      # Every peek's stand-in replaced by its reading, wherever in +program+ it ended up — a
      # stand-in copied along with a condition is replaced where the copy went, too. Called
      # once the whole program is built. A peek at something its record never kept is a
      # friendly error whether or not the game used it; one read the wrong way for what is
      # kept (a list as one number, a variable item by item) is one where it is read.
      def resolve_save_data_peeks(program)
        return if @save_data_peeks.empty?

        @save_data_peeks.each_value { |site| kept_item!(@save_data.fetch(site.record), site.name) }
        holders = program.walk.select { |node| node.attrs.each_value.any? { |value| holds_peek?(value) } }
        holders.each do |node|
          node.attrs.each do |field, value|
            node.set_operand(field, replace_peek_stand_ins(value)) if holds_peek?(value)
          end
        end
      end

      # The thing a record keeps under +name+, or a friendly error saying what it does keep.
      def kept_item!(layout, name)
        item = layout.kept.find { |one| one.name == name }
        return item if item

        kept = layout.kept.map { |one| kept_words(one.name) }.join(", ")
        raise ArgumentError, "save_data :#{layout.name} does not keep :#{name}, so a copy cannot be read " \
                             "for it. It keeps #{kept}."
      end

      # A kept thing as a message names it: the random numbers in words, since their variable
      # is the framework's and not a name the game wrote; anything else by its name.
      def kept_words(name) = random_numbers?(name) ? "the random numbers" : ":#{name}"

      def random_numbers?(name) = name == Randomness::RNG_STATE

      # The stream of random numbers, for `keep` inside a record's block (see SaveDataKeeping).
      def random_numbers = handle.random_numbers

      private

      def holds_peek?(value)
        case value
        when IR::Node then value.kind == :var_ref && @save_data_peeks.key?(value.name)
        when Array then value.any? { |element| holds_peek?(element) }
        else false
        end
      end

      def replace_peek_stand_ins(value)
        case value
        when Array then value.map { |element| replace_peek_stand_ins(element) }
        when IR::Node then holds_peek?(value) ? peek_reading(@save_data_peeks.fetch(value.name)) : value
        else value
        end
      end

      # The reading one stand-in stands for, built fresh for each place it is used, since a
      # node belongs to one place in the tree.
      def peek_reading(site)
        layout = @save_data.fetch(site.record)
        item = kept_item!(layout, site.name)
        check_peek_shape!(layout, item, site.shape)
        save_data_peek(layout, site.copy.copy, item, index: site.index&.copy, length: site.shape == :length)
      end

      def check_peek_shape!(layout, item, shape)
        if item.kind == :list && shape == :number
          raise ArgumentError, "save_data :#{layout.name} keeps :#{item.name} as a list, so peek(:#{item.name}) " \
                               "is not one number. To read it, use peek(:#{item.name})[i] for one item, or " \
                               "peek(:#{item.name}).length for how many items it holds."
        end
        return unless item.kind == :var && shape != :number

        raise ArgumentError, "save_data :#{layout.name} keeps :#{item.name} as a variable, so " \
                             "peek(:#{item.name}) has no items and no length. To read it, use " \
                             "peek(:#{item.name}) as a number."
      end

      # A kept variable — or, with +index+, one item of a kept list, or with +length+ how many it
      # holds — read from copy +copy+ without loading it. 0 unless the copy is good, and 0 for an
      # item past the list's end.
      def save_data_peek(layout, copy, item, index: nil, length: false)
        which = Build.clamped(copy, sd_int(0), sd_int(layout.copies - 1))
        good = sd_eq(save_data_state_node(layout, copy), sd_int(IR::SaveLayout::STATES.index(:good)))
        body = sd_add(@halves.newer_half_at(layout, which), sd_int(IR::SaveLayout::HEADER))
        return Build.binop(:*, good, sd_read(item.value_at(body))) if item.kind == :var || length

        saved = Build.clamped(sd_read(item.value_at(body)), sd_int(0), sd_int(item.count))
        inside = sd_and(Build.binop(:>=, index, sd_int(0)), Build.binop(:<, index, saved))
        slot = Build.clamped(index, sd_int(0), sd_int(item.count - 1))
        Build.binop(:*, sd_and(good, inside), sd_read(item.slot_at(body, slot), item.width))
      end

      public

      # Whether the last job this record ran did not read back as it should have.
      def save_data_failed(layout) = sd_eq(sd_var(layout.scratch(:failed)), sd_int(1))

      # Whether one of this record's jobs was written on the pass that just ended.
      def save_data_finished(layout) = sd_eq(sd_var(layout.scratch(:finished)), sd_int(1))

      # Whether one of this record's jobs is still in hand — running, or waiting its turn.
      def save_data_saving(layout) = @jobs.saving(layout)

      private :kept_item_for, :worked_out_words, :refuse_non_state_keep!, :save_data_state_node
    end

    # What `keep` inside a `save_data` block means: the same as the handle's own `keep`.
    class SaveDataKeeping
      def initialize(saves, record)
        @saves = saves
        @record = record
      end

      def keep(*things, part: nil)
        things += [SaveRecords::KeptPart.new(name: part)] if part
        @saves.save_data_keep(@record, things)
      end

      # The one verb a block may need besides the game's own handles: the stream of random
      # numbers, which a game holds no handle to until it asks.
      def random_numbers = @saves.random_numbers
    end
  end
end
