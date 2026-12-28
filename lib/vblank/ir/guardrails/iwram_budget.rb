# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error about a game that keeps more numbers and Arrays than the console has
        # memory for. The build stops, says how much the game needs and how much there is, and
        # names the biggest users, so it is clear what to make smaller. There are three ways to
        # run out.
        #
        # ### Everything together does not fit
        #
        # > This program reserves about <size> of memory for its data. But <what the console
        # > has.> The biggest users are <the Array `name` (size), ...>. To fix this, use a smaller
        # > capacity for an Array. Or use fewer fields. Or use narrower items
        # > (`width: :byte`). <Or use fewer variables.> Then it all fits.
        #
        # The advice to use fewer variables is left out where variables cannot be what
        # crowds the memory. What the console has reads "the console has only <size> of quick memory and <size>
        # of roomier memory, and both are full." on a console with two memories, or "the
        # <console> has only <size> of work memory, and about <size> of that is free for your
        # data. The rest holds the call stack and the framework's own state." on one with one.
        #
        # ### The variables do not fit in the quick memory
        #
        # > This program reserves about <size> of the console's quick memory for things that
        # > can only live there. But the console has only <size> of it, and about <size> of
        # > that is free for your data — the rest holds the call stack and the framework's own
        # > state. An Array can move to the roomier memory; a variable cannot, because
        # > a variable is reached by its distance from the start of the quick one. The biggest
        # > users are <the variables>. To fix this, use fewer variables. Or keep the same numbers
        # > in an Array, which can move.
        #
        # ### The Arrays kept out of the quick memory do not fit
        #
        # > This program keeps about <size> of Arrays out of the quick memory. These
        # > are the Arrays with `fast: false`, and the Arrays of things that are bigger than
        # > <size>. They can only go in the roomier memory. The console has only <size> of
        # > roomier memory.
        #
        # It goes on to name the biggest of them and ends "If an Array is small,
        # remove `fast: false` from it. Then the build can put it in the quick memory."
        #
        # ### One Array does not fit in one part of the memory
        #
        # On a console that keeps all of an Array in one part of its work memory (the Color), the
        # whole can fit while one Array does not. The error is at that Array's line:
        #
        # > The Array `<name>` needs about <size>. A <console> keeps all of an Array in one part
        # > of its work memory. The largest part holds <size>. To fix this, give the Array a
        # > smaller capacity. Or use narrower items (`width: :byte`).
        #
        # Where the Array fits in a part but the Arrays made before it left no part room enough,
        # it reads:
        #
        # > The Array `<name>` needs about <size>. A <console> keeps all of an Array in one part
        # > of its work memory. The Arrays before it fill the parts, and the most room left in one
        # > part is about <size>. To fix this, give this Array or an earlier one a smaller
        # > capacity. Or use narrower items (`width: :byte`).
        #
        # ### What else the message can say
        #
        # Where the build keeps part of the roomier memory for itself (for sound or saves), the
        # message adds "The build keeps about <size> of the roomier memory for its own use:
        # <list>." Where it keeps part of the one work memory for a feature the game uses (the
        # Color's color tables for fades), it adds the same sentence about the work memory. Where a `save_data` record is among the biggest users, it adds "A save_data
        # record holds a copy of everything it keeps". Where the game made variables, it adds
        # "These names are variables: <names>." and can say how many are copies, with the advice:
        #
        # > To need no copy, read the name before the line that changes the number. Or, after
        # > the call that changes it, read the number again.
        #
        #--
        # What a program reserves, against the memory there really is.
        #
        # The console has two work memories: 32K of quick on-chip RAM and 256K of roomier
        # RAM on a chip of its own. A collection can live in either — the framework puts
        # what a frame touches in the quick one and lets the rest fall into the roomy one
        # — so a program with a lot of state is no longer a build failure just because it
        # will not all fit near to hand.
        #
        # What cannot move is a variable. Every variable is reached by naming the base of
        # the quick memory and riding a distance inside the load instruction, which is what
        # makes a variable read two instructions instead of four; a variable in the roomy
        # memory would be neither quick nor near. Nor can a sprite's save-under buffer,
        # which the copying engine streams to and from every frame.
        #
        # That is the Advance's rule, not every console's. The Super Nintendo reaches any byte
        # of its work RAM with a long address, a byte and a cycle dearer than a near one, so
        # its lowering keeps the variables a game names most in the first 8K and lets the rest
        # go further on (Console::Description#variables_go_far). There a variable can move as
        # a list can, and only the whole is counted.
        #
        # So this checks three things, and all are real ceilings rather than budgets anybody
        # chose. What must be in the quick memory has to fit in it. What is kept out of it —
        # a collection marked cold, where the console's build keeps such a one in the roomier
        # memory whatever room the quick one has (Console::Kit#cold_collections_kept_roomier?)
        # — has to fit the roomier one alone. And everything the program declares, together,
        # has to fit in the two memories added up. Past any of them the build stops with a
        # plain-language error: how much is needed, how much there is, and the biggest users
        # so the fix is obvious.
        #
        # The roomier memory is not all the game's. The build keeps buffers of its own there
        # (the sound mixer's, the sound effects table, the save chip's), and the console's kit
        # says which, read off the program before it is lowered (Console::Kit#roomier_memory_reserved).
        # Both of the last two checks count against what is left. What the kit cannot read off
        # the program (the sprite drawing's records, which only laying out the sprites can size)
        # is not counted, and the lowering still refuses a game that runs out over those.
        #
        # The numbers are the console's (Console::Description#work_memory_bytes and the two
        # beside it), since a game for the Color is checked against the Color. That console has
        # one 8K work memory and nothing roomier beside it, so there everything the game keeps
        # is counted against the one memory and the second check has nothing to add. The
        # Color's build refuses a game that runs out where it lays it out too
        # (Backends::GBC::Memory::Full); this says it sooner, and names the biggest users.
        #++
        class IwramBudget
          NAME = :iwram_budget
          PLAIN_NAME = "the #{Messages::PlainWords::QUICK_MEMORY} budget".freeze
          TOPIC = :speed

          # A variable or a list slot is a word: 4 bytes.
          WORD = 4

          # How many top users to name in the error — enough to point at the fix,
          # not so many the message becomes a memory dump.
          TOP_USERS = 3

          # How many names of the game's variables to give.
          NAMES_SHOWN = 6

          # How many lines of the game's that keep a copy of a name's number to give, most first.
          COPY_LINES_SHOWN = 5

          # How to write the Ruby so a name needs no copy, here and in the profile
          # (Diagnostics::HiddenVariables).
          COPY_ADVICE = "To need no copy, read the name before the line that changes the number. Or, after the " \
                        "call that changes it, read the number again."

          # +made_names+ are the variables that came from no line of the author's, names normal
          # Ruby made variables of, and +hidden_notes+ the hidden ones (Builder#hidden_variable_notes,
          # #told_of), each with the game's line that made it.
          # +arrays+ is Builder#collections_from_arrays: a list or pool a plain Ruby Array made is
          # named as that Array.
          def initialize(made_names: [], hidden_notes: [], arrays: {})
            @made_names = made_names
            @hidden_notes = hidden_notes
            @arrays = arrays
          end

          # The same check, knowing which variables came from no line of the author's. A game can
          # fill the memory with variables it never declared, and "2205 variables" would not help
          # it look. The class is named rather than asked of self (`self.class`), which crashed
          # Ruby once with several Ractors building at once (Validator#plain_name says why).
          def told_of(facts)
            IwramBudget.new(made_names: facts.variables_with_no_var_line, hidden_notes: facts.hidden_variable_notes,
                            arrays: facts.collections_from_arrays)
          end

          # One thing the program keeps in memory, as the messages name it: its +label+ ("the Array
          # `enemies`", "120 variables"), its +bytes+, and the +node+ of the line that declared it
          # (nil for a sum over the whole program). +movable+ marks one that can go in the roomier
          # memory; +saved+ a save_data record's lists, whose fix is different (#save_record_advice);
          # +cold_bytes+ how much of it is in lists set `fast: false` (#cold_overflow_findings).
          MemoryUser = Data.define(:label, :bytes, :node, :movable, :saved, :cold_bytes) do
            def initialize(node: nil, saved: false, cold_bytes: 0, **rest) = super
          end

          # What the check counts, for a listing of a game it refuses (Diagnostics::MemoryListing.refused_by): each user
          # of the memory, where a console keeps its numbers narrower as that console does, and +available+, the bytes
          # free for the game's data once what the build keeps for a feature the game uses is taken off.
          Counted = Data.define(:users, :available)

          def count(program)
            console = program.described_console
            kit = Console.for(console.name)
            users = contributors(program, console, kit, narrowed: kit.narrows_variables?)
            reserved = console.roomier_memory? ? [] : kit.work_memory_reserved(program)
            kept = reserved.map { |item| MemoryUser.new(label: item.label, bytes: item.bytes, movable: false) }
            Counted.new(users: users + kept, available: console.free_work_memory_bytes + (console.roomier_memory? ? console.roomier_memory_bytes : 0))
          end

          def detect(program)            console = program.described_console
                                         kit = Console.for(console.name)
                                         users = contributors(program, console, kit)
                                         narrowed = false
                                         pinned = users.reject(&:movable).sum(&:bytes)
                                         total = users.sum(&:bytes)
                                         if console.roomier_memory? && pinned > console.free_work_memory_bytes
                                           return pinned_overflow_findings(users, pinned, console)
                                         end

                                         reserved = kit.roomier_memory_reserved(program)
                                         roomier = console.roomier_memory_bytes - reserved.sum(&:bytes)
                                         if kit.cold_collections_kept_roomier?
                                           cold = users.select { |user| user.cold_bytes.positive? }.sort_by { |user| -user.cold_bytes }
                                           cold_bytes = cold.sum(&:cold_bytes)
                                           return cold_overflow_findings(cold, cold_bytes, roomier, reserved, console) if cold_bytes > roomier
                                         end
                                         work_reserved = console.roomier_memory? ? [] : kit.work_memory_reserved(program)
                                         free = console.free_work_memory_bytes - work_reserved.sum(&:bytes)
                                         if total > free + roomier && kit.narrows_variables?
                                           # The whole words are too many, and this console
                                           # keeps some numbers narrower: count them as it
                                           # does.
                                           users = contributors(program, console, kit, narrowed: true)
                                           narrowed = true
                                           pinned = users.reject(&:movable).sum(&:bytes)
                                           total = users.sum(&:bytes)
                                         end
                                         return list_placement_findings(program, console, kit, pinned, free, narrowed: narrowed) if total <= free + roomier

            # Blame the biggest user, which is the capacity to shrink. The plain
            # variable count and the sprites' save-buffers are sums over the whole
            # program with no one declaration behind them, so a program whose biggest
            # user is one of those blames the program itself.
                                         copy_bytes = ->(names) { narrowed ? kit.variable_bytes(program, names) : names.size * WORD }
                                         [Finding.new(check: NAME, severity: :error, message: message(total, users, reserved, console, work_reserved, copy_bytes),
                                                      node: users.first.node || :program)]
          end

          # The things that can only be in the quick memory are over it on their own, and
          # no other memory can take them.
          def pinned_overflow_findings(users, pinned, console)
            worst = users.reject(&:movable).first
            [Finding.new(check: NAME, severity: :error, node: worst&.node || :program,
                         message: pinned_message(pinned, users, console))]
          end

          # What to do about a save_data record that is among the biggest users of memory.
          def self.save_record_sentence(label, arrays: false)
            "A save_data record holds a copy of everything it keeps, so for #{label}, " \
              "keep fewer variables and #{arrays ? 'Arrays' : 'lists'} in it, or make its " \
              "#{arrays ? 'Arrays' : 'lists'} narrower."
          end

          private

          include Messages::SizeWords

          # Whether the game wrote Arrays, so the advice speaks of Arrays and not of `list` and
          # `pool` lines it does not have.
          def arrays_written? = !@arrays.empty?

          # A console that keeps each list whole in one part of its work memory (the Color, whose
          # parts are its two halves: Console::Description#largest_list_bytes is the larger) can
          # have room enough in all while one list fits in neither part. So the lists are placed as
          # its build places them: the variables first, then each list in the order the game
          # declares them, in the first part with room for it (Backends::GBC::Memory#reserve). Each
          # list that fits in no part is blamed at its own line, after the total has been checked.
          #
          # Counted as wide as the game declares each, and again as narrow as the console's build
          # keeps each where one fits nowhere so.
          def list_placement_findings(program, console, kit, fixed_bytes, free, narrowed:)
            found = lists_in_no_part(program, console, kit, fixed_bytes, free, narrowed: narrowed)
            return found if found.empty? || narrowed || !kit.narrows_variables?

            lists_in_no_part(program, console, kit, fixed_bytes, free, narrowed: true)
          end

          def lists_in_no_part(program, console, kit, fixed_bytes, free, narrowed:)
            most = console.largest_list_bytes or return []

            rooms = [free - most - fixed_bytes, most]
            rooms = [0, rooms.sum] if rooms.first.negative?
            list_declarations(program, kit, narrowed: narrowed).filter_map do |name, (bytes, node)|
              label = Messages::MadeNames.collection_words(name, @arrays)
              next list_finding(node, list_too_big_message(label, bytes, most, console)) if bytes > most

              part = rooms.index { |room| room >= bytes }
              next list_finding(node, list_unplaced_message(label, bytes, rooms.max, console)) unless part

              rooms[part] -= bytes
              nil
            end
          end

          def list_finding(node, message) = Finding.new(check: NAME, severity: :error, node: node, message: message)

          def list_too_big_message(label, bytes, most, console)
            array = label.start_with?("the Array")
            "#{label.sub(/\Athe /, 'The ')} needs about #{human_size(bytes)}. A #{console.title} keeps all of " \
              "#{array ? 'an Array' : 'a list'} in one part of its work memory. The largest part holds " \
              "#{human_size(most)}. To fix this, give the #{array ? 'Array' : 'list'} a smaller capacity. Or use " \
              "narrower items (`width: :byte`)."
          end

          def list_unplaced_message(label, bytes, left, console)
            array = label.start_with?("the Array")
            "#{label.sub(/\Athe /, 'The ')} needs about #{human_size(bytes)}. A #{console.title} keeps all of " \
              "#{array ? 'an Array' : 'a list'} in one part of its work memory. The #{array ? 'Arrays' : 'lists'} " \
              "before it fill the parts, and the most room left in one part is about #{human_size(left)}. To fix " \
              "this, give this #{array ? 'Array or an earlier one' : 'list or an earlier list'} a smaller capacity. " \
              "Or use narrower items (`width: :byte`)."
          end

          # The cold collections are over the roomier memory on their own. A collection marked
          # cold (`fast: false`, or a pool too big to share the quick memory, which the builder
          # marks so: Builder::Composition#pool) goes in the roomier memory whatever room the quick
          # one has, so the two memories added up are not what it has to fit: the roomier one is,
          # less what the build reserves there for itself. The biggest is blamed, at its own line.
          def cold_overflow_findings(cold, cold_bytes, roomier, reserved, console)
            [Finding.new(check: NAME, severity: :error, node: cold.first.node || :program,
                         message: cold_message(cold, cold_bytes, roomier, reserved, console))]
          end

          # Everything the program reserves IWRAM for, each a MemoryUser, largest first — so the
          # message can name the total and point at the biggest users, and the finding can send
          # the author to the biggest one's line.
          def contributors(program, console, kit, narrowed: false)
            items = list_and_pool_items(program, kit, narrowed: narrowed)

            var_count = variable_names(program).size
            if var_count.positive?
              bytes = narrowed ? kit.variable_bytes(program, variable_names(program)) : var_count * WORD
              items << MemoryUser.new(label: pluralize(var_count, "variable"), bytes: bytes,
                                      movable: console.variables_go_far)
            end

            buffers = backing_bytes(program)
            items << MemoryUser.new(label: "sprite save-buffers", bytes: buffers, movable: false) if buffers.positive?

            items.sort_by { |item| -item.bytes }
          end

          # Lists as contributors — but the lists the build made up for one thing the author
          # declared collapse into that thing ("pool :name", "save_data :name": the author
          # declared one pool, not five lists), while a standalone list stays "list :name". The
          # node kept under a label is its first declaration, which is the line the author wrote.
          def list_and_pool_items(program, kit, narrowed:)
            grouped = {}
            list_declarations(program, kit, narrowed: narrowed).each do |name, (bytes, node)|
              label = Messages::MadeNames.collection_words(name, @arrays)
              item = grouped[label] || MemoryUser.new(label: label, bytes: 0, node: node, movable: true,
                                                      saved: Messages::MadeNames.save_list?(name))
              grouped[label] = item.with(bytes: item.bytes + bytes,
                                         cold_bytes: item.cold_bytes + (node.fast == false ? bytes : 0))
            end
            grouped.values
          end

          # name => [bytes, node] for every list the program creates (deduped by name — a
          # list re-declared to reset it reserves its storage once). A list is its slots, at
          # its own element width, and its hidden bookkeeping words, as the console's build
          # lays it out (Console::Kit#list_bytes): a list the game shifts from can take more.
          # +narrowed+ counts a slot as narrow as the console's build keeps it (Kit#list_widths).
          def list_declarations(program, kit, narrowed:)
            widths = narrowed ? kit.list_widths(program) : {}
            rings = kit.ring_lists(program)
            not_made = kit.lists_not_laid_out(program)
            declarations = {}
            program.walk do |node|
              next unless node.kind == :list_new && !not_made.include?(node.name)

              bytes = kit.list_bytes(node.capacity, widths[node.name] || node.width || :word, ring: rings.include?(node.name))
              declarations[node.name] = [bytes, node]
            end
            declarations
          end

          # The distinct variable names the program uses — each is one word of IWRAM. Which of
          # its operands name a variable each kind says (IR::Accesses).
          def variable_names(program) = program.walk.flat_map(&:own_variables_named).uniq

          # Total bytes for the save-under buffers moving sprites keep (a width x height
          # patch of 16-bit pixels, padded to a whole word), deduped by name.
          def backing_bytes(program)
            sizes = {}
            program.walk do |node|
              next unless node.kind == :backing_buffer

              sizes[node.name] = round_up_word(node.width * node.height * 2)
            end
            sizes.values.sum
          end

          def round_up_word(bytes) = (bytes + 3) & ~3

          def message(total, users, reserved, console, work_reserved, copy_bytes)
            "This program reserves about #{human_size(total)} of memory for its data. But " \
              "#{memory_message(console)}#{reserved_message(reserved)}#{work_reserved_message(work_reserved)} The biggest users are #{top_users(users)}. To fix this, use a " \
              "smaller capacity for #{arrays_written? ? 'an Array' : 'a pool or a list'}. Or use fewer fields. Or use narrower items " \
              "(`width: :byte`).#{variables_advice(console)}#{save_record_advice(users)}#{place_advice(users)} Then it all " \
              "fits.#{made_variables_message(copy_bytes)}"
          end

          # A place's memory is its points', so capacities and widths do nothing for it. Each place
          # has its own, however many times it is drawn.
          def place_advice(users)
            return "" unless users.first.label.start_with?("place ")

            " For a place, use fewer points. Give a disc or a ball fewer `sides:`. If one shape repeats, make " \
              "a place of it alone, and draw that place each time with `at:`."
          end

          # What the author can look for in their own lines.
          def made_variables_message(copy_bytes)
            names = @made_names.to_a
            hidden = @hidden_notes.length
            return "" if names.empty? && hidden.zero?

            shown = names.first(NAMES_SHOWN).map { |name| "`#{name}`" }.join(", ")
            more = names.length > NAMES_SHOWN ? " and #{names.length - NAMES_SHOWN} more" : ""
            made = names.empty? ? "" : " These names are variables: #{shown}#{more}."
            kept = hidden.zero? ? "" : " The build also made #{pluralize(hidden, 'hidden variable')}."
            "#{made}#{kept}#{copies_message(copy_bytes)}"
          end

          # The copies plain Ruby takes: a local given a game value
          # keeps the number of its line, as Ruby's does, in a hidden variable of its own wherever
          # the game can change that number before the local is read. Named by the game's own file
          # and line, with what each costs, and the change to the Ruby that needs none.
          def copies_message(copy_bytes)
            lines = @hidden_notes.select { |note| note.why == :copy }.group_by(&:source)
            return "" if lines.empty?

            count = lines.values.sum(&:length)
            shown = lines.sort_by { |_, copies| -copies.length }.first(COPY_LINES_SHOWN)
                         .map { |source, copies| "#{copy_line_name(source)} (#{human_size(copy_bytes.call(copies.map(&:name)))})" }
            more = lines.length > COPY_LINES_SHOWN ? ", and #{lines.length - COPY_LINES_SHOWN} more lines" : ""
            " Of these, #{count} are copies (#{human_size(copy_bytes.call(lines.values.flatten.map(&:name)))}): a name keeps the number it got on its line, " \
              "as in Ruby. #{shown.join(', ')}#{more}. The game can change that number before it reads the name. " \
              "#{COPY_ADVICE}"
          end

          def copy_line_name(source) = source ? Messages::AuthorSource.file_and_line(source) : "the library"

          # What memory the console has, said the way that console has it: two memories, or one.
          def memory_message(console)
            if console.roomier_memory?
              return "the console has only #{human_size(console.work_memory_bytes)} of " \
                     "#{Messages::PlainWords::QUICK_MEMORY} and #{human_size(console.roomier_memory_bytes)} of " \
                     "roomier memory, and both are full."
            end

            "the #{console.title} has only #{human_size(console.work_memory_bytes)} of work memory, and " \
              "about #{human_size(console.free_work_memory_bytes)} of that is free for your data. The rest " \
              "holds the call stack and the framework's own state."
          end

          # Where the variables share a memory with everything else, fewer of them makes room too.
          # (Where they are kept apart in the quick memory, too many has a message of its own.)
          def variables_advice(console)
            console.roomier_memory? && !console.variables_go_far ? "" : " Or use fewer variables."
          end

          # A save_data record has no capacity of its own: its buffers are as big as what it
          # keeps, so the fix for one among the biggest users is to keep less.
          def save_record_advice(users)
            record = top(users).find { |user| user.saved } or return ""

            " #{IwramBudget.save_record_sentence(record.label, arrays: arrays_written?)}"
          end

          def top(users) = users.first(TOP_USERS)

          # The variables and the sprites' save-buffers can only be in the quick memory, so
          # a program whose variables alone are over it cannot be helped by the other one.
          def pinned_message(pinned, users, console)
            "This program reserves about #{human_size(pinned)} of the console's #{Messages::PlainWords::QUICK_MEMORY} for " \
              "things that can only live there. But the console has only #{human_size(console.work_memory_bytes)} of it, " \
              "and about #{human_size(console.free_work_memory_bytes)} of that is free for your data — the rest holds the call stack " \
              "and the framework's own state. #{arrays_written? ? 'An Array' : 'A list or a pool'} can move to " \
              "the roomier memory; a variable " \
              "cannot, because a variable is reached by its distance from the start of the quick one. The " \
              "biggest users are #{top_users(users.reject { |u| u.movable })}. To fix this, use fewer " \
              "variables. Or keep the same numbers in #{arrays_written? ? 'an Array' : 'a list'}, which can move." \
              "#{made_variables_message(->(names) { names.size * WORD })}"
          end

          # What is kept out of the quick memory, against the roomier memory alone.
          def cold_message(cold, cold_bytes, roomier, reserved, console)
            quick = Messages::PlainWords::QUICK_MEMORY
            biggest = top(cold).map { |user| "#{user.label} (#{human_size(user.cold_bytes)})" }.join(", ")
            all, one, big = if arrays_written?
                              ["Arrays", "an Array", "the Arrays of things"]
                            else
                              ["lists and pools", "a list or a pool", "the pools"]
                            end
            "This program keeps about #{human_size(cold_bytes)} of #{all} out of the #{quick}. These are " \
              "the #{all} with `fast: false`, and #{big} that are bigger than " \
              "#{human_size(VBlank::Builder::Composition::POOL_MAX_QUICK_BYTES)}. They can only go in the roomier memory. The " \
              "console has only #{human_size(console.roomier_memory_bytes)} of roomier memory.#{reserved_message(reserved)}" \
              "#{reserved.empty? ? '' : " So about #{human_size(roomier)} is free for these #{all}."} " \
              "#{cold.one? ? 'It is' : 'The biggest of them are'} #{biggest}. " \
              "To fix this, use a smaller capacity for #{arrays_written? ? 'an Array' : 'a pool or a list'}. Or use " \
              "fewer fields. Or use narrower items (`width: :byte`). If #{one} is small, remove `fast: false` " \
              "from it. Then the build can put it in the #{quick}.#{run_advice(cold)}"
          end

          # The faces of a run of shapes have no capacity a game gives, so the fix for them is to
          # keep shapes out of the run.
          def run_advice(cold)
            return "" unless cold.any? { |user| user.node&.kind == :list_new && Messages::MadeNames.run_list?(user.node.name) }

            " The faces draw_place keeps are those of the shapes drawn one after another at a spot. To make " \
              "them fewer, give a shape `sorted: false` if nothing needs to be drawn over it or under it, such as " \
              "a floor."
          end

          # What the build reserves in the roomier memory for itself, where it reserves anything there.
          def reserved_message(reserved)
            return "" if reserved.empty?

            parts = reserved.map { |item| "#{item.label} (#{human_size(item.bytes)})" }.join(", ")
            " The build keeps about #{human_size(reserved.sum(&:bytes))} of the roomier memory for its own use: #{parts}."
          end

          # What the build keeps in the one work memory for itself, for what this game uses.
          def work_reserved_message(reserved)
            return "" if reserved.empty?

            parts = reserved.map { |item| "#{item.label} (#{human_size(item.bytes)})" }.join(", ")
            " The build keeps about #{human_size(reserved.sum(&:bytes))} of the work memory for its own use: #{parts}."
          end

          def top_users(users)
            top(users).map { |user| "#{user.label} (#{human_size(user.bytes)})" }.join(", ")
          end

          # Bytes as a short human size: whole KB where it's exact, one decimal otherwise,
          # and plain bytes under 1KB (so tiny contributors don't all read "0KB").
          def pluralize(count, noun) = "#{count} #{noun}#{'s' unless count == 1}"
        end
      end
    end
  end
end
