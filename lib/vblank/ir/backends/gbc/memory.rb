# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        # Where everything the game keeps lives while it runs.
        #
        # A Game Boy Color has 32K of work memory, but only 8K of it is in view at once: 4K always
        # (0xC000), and one of seven more banks of 4K beside it (0xD000). The game's variables, its
        # lists and the runtime's own state go in those 8K, the always-there half first. The stack —
        # where the processor keeps where to come back to from each call — takes the top of the
        # always-there half, so no bank switch can ever take it out of view. The other six banks are
        # for big things the runtime switches in when it works on them (a painted screen's tiles,
        # and the sound program's request list and effect states, Runtime::SoundBank).
        #
        # The processor's own quick memory, 127 bytes at 0xFF80, is quicker to reach than any other
        # (LDH, one byte shorter): the copy routine that fills the sprite table lives there, since
        # nothing else can run while that copy runs, and so does the scratch the arithmetic uses.
        #
        # Nothing here is placed by the cartridge's linker: work memory is the same addresses on
        # every console, so every place is known as soon as it is asked for.
        class Memory
          # The sprite table's copy in work memory, which the console's sprite-table DMA copies in
          # whole every frame. That copy reads from a whole page (an address ending 00), so it is
          # first in work memory.
          SHADOW_OAM = 0xC000
          FIRST = 0xC0A0

          # The stack: the top of the always-there half, growing down.
          STACK_TOP = 0xD000
          STACK_BYTES = 0x200
          LOW_END = STACK_TOP - STACK_BYTES

          # The most stack one call of a routine takes: the routine's return address, and for one in
          # another bank the far call's own and the caller's bank (Runtime::Calls::FAR_ARGS_AT).
          CALL_STACK_BYTES = 6

          # The stack left for the rest of a game, a quarter of it: the calls that lead to a routine
          # that calls itself, what that one calls, and an interrupt at the deepest point. The most
          # that any game in examples/ used in all was 79 bytes (400 frames of each, no button
          # pressed). Nothing stops a game that uses more than this beside its deepest calls: its
          # stack would run into the numbers kept below it.
          OTHER_STACK_BYTES = STACK_BYTES / 4

          # How deep routines that call themselves can go (IR::SelfCalls::MOST_CALLS).
          DEEPEST_CALLS = (STACK_BYTES - OTHER_STACK_BYTES) / CALL_STACK_BYTES

          # The banked half, as bank 1 leaves it in view.
          HIGH_START = 0xD000
          HIGH_END = 0xE000

          # The bank the sound program's big state is kept in (Runtime::SoundBank), which nothing
          # else uses: a painted screen has banks 2 to 4, and Runtime::Picture 5 and 6.
          SOUND_BANK = 7
          SOUND_BANK_BYTES = HIGH_END - HIGH_START

          # The quick memory: the sprite table's copy routine, the bank in view, and the scratch.
          OAM_DMA = 0xFF80
          OAM_DMA_BYTES = 10
          CURRENT_BANK = 0xFF8A
          QUICK_FIRST = 0xFF8B
          QUICK_END = 0xFFFE

          # Where the arithmetic keeps what it is working on (see Runtime::Int32).
          Scratch = Data.define(:cmp_top, :mul_by, :product, :div_n, :div_d, :div_r, :div_r_top,
                                :sign_n, :sign_d, :fraction_bits, :wide, :wide_by)

          # Raised when the game keeps more than there is room for. It is the game's to fix, so it
          # is a refusal like the lowering's others, said to the author in the same way.
          class Full < LoweringError
            include WorkMemoryFull

            # +memory+ is the memory as it was when it ran out, so a listing of what was in it can be made;
            # +short_by+ is how many bytes the place it asked for was larger than the most room left in one place.
            attr_reader :memory, :short_by

            def initialize(message, memory: nil, short_by: 0)
              super(message)
              @memory = memory
              @short_by = short_by
            end
          end

          attr_reader :scratch

          # Where a runtime routine copies the numbers it was handed (see Runtime::Calls).
          attr_reader :args

          # The most numbers a runtime routine is handed.
          MOST_ARGS = 8

          # +array_names+ is IR::Program#array_names, for a refusal that names an Array.
          def initialize(array_names: {})
            @array_names = array_names
            @next = FIRST
            @next_high = HIGH_START
            @next_quick = QUICK_FIRST
            @next_sound = HIGH_START
            @sound_names = Set.new
            @narrow_lists = Set.new
            @sound_view = false
            @switches_banks = false
            @restarts_screen_timer = false
            @in_view_only = false
            @places = {}
            @claims = []
            @scratch = Scratch.new(cmp_top: quick(1), mul_by: quick(4), product: quick(4), div_n: quick(4),
                                   div_d: quick(4), div_r: quick(4), div_r_top: quick(1), sign_n: quick(1),
                                   sign_d: quick(1), fraction_bits: quick(1), wide: quick(8), wide_by: quick(8))
            @args = quick(4 * MOST_ARGS)
          end

          # +bytes+ of work memory for +name+, and its address. The same name asked again is the same
          # place.
          #
          # Each half is filled from its start, the always-there half first. A place too big for
          # what is left of that half goes in the banked half, and a smaller place asked for later
          # still goes in the always-there half if it fits (first fit). So nothing that would have
          # gone in the always-there half goes in the banked one instead, and room left at the end
          # of the always-there half is not lost.
          #
          # With +always_in_view+, or inside #always_in_view, the place must be in the half that
          # is always in view: it is read while another bank is in view, by an interrupt or by
          # the routine that switched the bank. The build stops rather than put it in bank 1.
          # +narrow+ says a list's items are a byte wide already, for the refusal's advice.
          def reserve(name, bytes, kind: :framework, subject: nil, always_in_view: false, narrow: false)
            @narrow_lists << subject if narrow
            must = (always_in_view || @in_view_only) && @switches_banks
            address = @places.fetch(name) { @places[name] = place(name, bytes, kind: kind, subject: subject, must_be_in_view: must) }
            return address unless must && address >= LOW_END

            raise ArgumentError, "#{name} was given a place in the banked half before it was asked to stay in view"
          end

          # The game's cartridge puts other banks in view while it runs (a painted screen, the
          # far cells, the shadow map, the sound program's bank), so a place that has to be in view
          # is held to the always-there half.
          def switches_banks! = @switches_banks = true

          def switches_banks? = @switches_banks

          # Notes a game whose sound timer is stopped and set again round each switch of the
          # display (Runtime::DriverTimer#emit_screen_restart).
          def restarts_screen_timer! = @restarts_screen_timer = true

          def restarts_screen_timer? = @restarts_screen_timer

          # Every place +block+ asks for must be in the half always in view (#reserve).
          def always_in_view
            found = @in_view_only
            @in_view_only = true
            yield
          ensure
            @in_view_only = found
          end

          # +bytes+ of work memory for +name+ that all share one page (one high byte of the address), for a
          # table read by putting its page in one register and its index in another. Asked first, it
          # lands at FIRST with nothing lost; asked later, a place that would cross a page moves up
          # to the next one.
          def reserve_in_page(name, bytes)
            raise ArgumentError, "#{bytes} bytes do not fit in one page" if bytes > 0x100

            @places.fetch(name) { @places[name] = place(name, bytes, in_page: true, must_be_in_view: @in_view_only && @switches_banks) }
          end

          # +bytes+ of the sound program's own bank for +name+, and its address. It is at the same
          # addresses as bank 1, so only code that has put the bank in view may name it
          # (Runtime::SoundBank).
          def reserve_in_sound_bank(name, bytes)
            @places.fetch(name) do
              if @next_sound + bytes > HIGH_END
                raise Full.new("This game has more sound effects than a Game Boy Color can keep track of at once. " \
                               "To fix this, give the game fewer sound effects.", memory: self, short_by: @next_sound + bytes - HIGH_END)
              end

              @claims << Claim.new(name, bytes, :framework, nil, :sound)
              @sound_names << name
              @places[name] = @next_sound.tap { @next_sound += bytes }
            end
          end

          def sound_bank_used? = !@sound_names.empty?

          # Whether the sound program's bank has +bytes+ more.
          def sound_bank_room?(bytes) = @next_sound + bytes <= HIGH_END

          # The sound bank and bank 1 share their addresses, so a name read with the wrong one in
          # view reads the other's byte. Each routine of the runtime is emitted in the view it runs
          # in, and asking for a name it cannot see there is a fault in the runtime, raised here
          # rather than left to be read wrong:
          #
          # - in the game's side's view, bank 1 is in view, and a place of the sound bank raises.
          #   This is the view outside every block, so a routine says nothing to be checked so.
          # - #in_sound_view is for what runs with the sound bank in view: a wake, and what
          #   Runtime::SoundBank.around wraps. A place of bank 1 raises.
          # - #in_either_view is for a routine entered both ways, or by an interrupt that finds
          #   whatever bank was in view. Both raise.
          #
          # It sees only a name asked for by #[] (and a call said with #refuse_in_game_view!). The
          # motor's tick and the bar's sprites put back run with the sound bank in view and are
          # emitted as the game's side's; their places are held in the half always in view as they
          # are reserved (#reserve).
          def in_sound_view(&block) = with_view(:sound, &block)

          def in_game_view(&block) = with_view(:game, &block)

          def in_either_view(&block) = with_view(:either, &block)

          # Said before a call of a routine that reads +name+, where the code calling looks up no
          # name of its own for #[] to see.
          def refuse_in_game_view!(name)
            self[name]
            nil
          end

          private def with_view(view)
            found = @view
            @view = view
            yield
          ensure
            @view = found
          end

          # +bytes+ of quick memory, and its address.
          def quick(bytes, name = QUICK_UNNAMED)
            if @next_quick + bytes > QUICK_END
              raise Full.new("the processor's quick memory is full", memory: self, short_by: @next_quick + bytes - QUICK_END)
            end

            @claims << Claim.new(name, bytes, :framework, nil, :quick)
            @next_quick.tap { @next_quick += bytes }
          end

          # +bytes+ of quick memory for +name+, kept among the names as work memory's places are: for
          # what an interrupt reads thousands of times a second, where the shorter reach counts.
          def reserve_quick(name, bytes) = @places.fetch(name) { @places[name] = quick(bytes, name) }

          # The address +name+ was given.
          def [](name)
            address = @places.fetch(name)
            refuse_unseen_bank!(name, address) if sound_bank_used? && address >= HIGH_START && address < HIGH_END
            address
          end

          private def refuse_unseen_bank!(name, address)
            if @sound_names.include?(name)
              return if @view == :sound

              raise LoweringError, "#{name} is in the sound program's bank of work memory, and code that runs without it in view names it"
            end
            return unless @view == :sound || @view == :either

            raise LoweringError, "#{name} is in work memory's bank 1, and code with the sound program's bank in view names it"
          end

          def reserved?(name) = @places.key?(name)

          # Whether anything was given a place in the banked half.
          def banked_half_used? = @next_high > HIGH_START

          # What each place took, in the order they were asked for: its name, and the bytes it
          # holds, with any bytes skipped to start a place on a page of its own (a claim of
          # PAGE_SKIP). The bytes add up to #used, so a listing of the memory equals its own figure.
          #
          # +kind+ is what the claim holds, given by whoever reserved it: :variable or :list (with
          # +subject+ the game's name for it) or :framework. +memory+ is :work, :quick (the
          # processor's own) or :sound (the sound program's own bank, which is not part of #total).
          Claim = Data.define(:name, :bytes, :kind, :subject, :memory)
          NAMED_USERS = 3 # How many of the biggest users a full memory's refusal names
          QUICK_UNNAMED = "what the runtime keeps here for its routines"
          PAGE_SKIP = "bytes left unused to start a table on a page of its own"
          attr_reader :claims

          # Every work-memory byte there is for a game: both halves, less the stack.
          def total = (LOW_END - FIRST) + (HIGH_END - HIGH_START)

          # Every name and where it went, for reading a running game back.
          def places = @places.dup

          # How many bytes of work memory are in use, in both halves.
          def used = (@next - FIRST) + (@next_high - HIGH_START)

          # How many bytes of the sound program's own bank are in use.
          def sound_used = @next_sound - HIGH_START

          # The processor's own quick memory: what there is, and how many bytes are in use.
          def quick_total = QUICK_END - QUICK_FIRST

          def quick_used = @next_quick - QUICK_FIRST

          private

          # The first of the two halves +bytes+ fit in, moving that half's next place on.
          def place(name, bytes, in_page: false, kind: :framework, subject: nil, must_be_in_view: false)
            low = start_in(@next, bytes, in_page)
            if low + bytes <= LOW_END
              claim_with_skip(name, bytes, low - @next, kind, subject)
              return low.tap { @next = low + bytes }
            end

            asked = Claim.new(name, bytes, kind, subject, :work)
            if must_be_in_view
              raise Full.new(full_message(asked, left: LOW_END - @next, short_by: low + bytes - LOW_END), memory: self,
                                                                                     short_by: low + bytes - LOW_END)
            end

            high = start_in(@next_high, bytes, in_page)
            if high + bytes > HIGH_END
              left = [LOW_END - @next, HIGH_END - @next_high].max
              raise Full.new(full_message(asked, left: left, short_by: high + bytes - HIGH_END), memory: self, short_by: high + bytes - HIGH_END)
            end

            claim_with_skip(name, bytes, high - @next_high, kind, subject)
            high.tap { @next_high = high + bytes }
          end

          def claim_with_skip(name, bytes, skipped, kind, subject)
            @claims << Claim.new(PAGE_SKIP, skipped, :framework, nil, :work) if skipped.positive?
            @claims << Claim.new(name, bytes, kind, subject, :work)
          end

          # Where +bytes+ start from +at+: there, or at the next page where they would cross one.
          def start_in(at, bytes, in_page) = in_page && (at & 0xFF) + bytes > 0x100 ? (at | 0xFF) + 1 : at

          # What did not fit, what took the memory, and what to change. The biggest users are named
          # as the check before the build names them (Guardrails::Checks::IwramBudget): a list or a
          # pool by its name, the variables as one, and VBlank's own parts as one. What did not fit
          # is counted with the rest.
          def full_message(asked, left:, short_by:)
            users = users_of_memory(asked)
            named = users.first(NAMED_USERS).map { |user| "#{user.label} (#{size_of(user)})" }.join(", ")
            "This game keeps more than a Game Boy Color's work memory holds. " \
              "#{asked_label(asked)} needs #{asked.bytes} bytes, and the most room left in one place is " \
              "#{Messages::SizeWords.human_size(left)}. The biggest users are #{named}. #{fix_advice(users, short_by, asked)}"
          end

          def size_of(user) = Messages::SizeWords.human_size(user.bytes)

          def asked_label(asked)
            case asked.kind
            when :variable then "A variable"
            when :list
              words = collection_words(asked.subject)
              words.start_with?("the ") ? words.sub(/\At/, "T") : "The #{words}"
            else "A part of VBlank"
            end
          end

          private def collection_words(name) = Messages::MadeNames.collection_words(name, @array_names)

          # A user of work memory as the refusal names it: +kind+ (:list, :saved for a save_data
          # record, :variable or :framework) and +label+, and its +bytes+.
          User = Data.define(:kind, :label, :bytes)

          def users_of_memory(asked)
            claimed = @claims.select { |claim| claim.memory == :work } + [asked]
            users = claimed.group_by { |claim| user_of(claim) }.map do |(kind, label), claims|
              label = claims.size == 1 ? "1 variable" : "#{claims.size} variables" if kind == :variable
              User.new(kind: kind, label: label, bytes: claims.sum(&:bytes))
            end
            users.sort_by { |user| -user.bytes }
          end

          # Who a claim is counted under: one list, pool or record, all the variables, or VBlank.
          # A variable whose name starts with two underscores is one VBlank made.
          def user_of(claim)
            case claim.kind
            when :variable
              claim.subject.to_s.start_with?("__") ? [:framework, "VBlank's own parts"] : [:variable, "variables"]
            when :list
              owner = ClaimOwner.of_list(claim.subject)
              return [:list, Messages::MadeNames.array_words(owner.subject, @array_names) || "pool :#{owner.subject}"] if owner.kind == :pool

              [Messages::MadeNames.save_list?(owner.subject) ? :saved : :list, collection_words(owner.subject)]
            else [:framework, "VBlank's own parts"]
            end
          end

          # What to change: the game's biggest user where a change to it can free what is short,
          # and else VBlank's own parts, when they are most of what is used.
          def fix_advice(users, short_by, asked)
            own = users.find { |user| user.kind != :framework }
            return own_advice(own) if own && own.bytes >= short_by

            framework = users.sum { |user| user.kind == :framework ? user.bytes : 0 }
            return parts_advice(asked) if framework * 2 > users.sum(&:bytes)

            kept = @array_names.empty? ? "list" : "Array"
            "No one #{kept} or variable takes enough to make room. To fix this, give your #{kept}s smaller capacities, " \
              "or use fewer variables."
          end

          def own_advice(user)
            case user.kind
            when :saved then Guardrails::Checks::IwramBudget.save_record_sentence(user.label)
            when :list then list_advice(user.label)
            else "To fix this, use fewer variables."
            end
          end

          # A room of a class's objects has no capacity of its own to change: the Arrays that keep
          # those objects size it.
          def list_advice(label)
            return "To fix this, give the Arrays that keep those objects a smaller capacity." if label.start_with?("the room for ")

            "To fix this, give #{label} a smaller capacity.#{narrower_items_sentence(label)}"
          end

          def narrower_items_sentence(label)
            return "" if @narrow_lists.any? { |name| collection_words(name) == label }

            " Or use narrower items (`width: :byte`)."
          end

          # VBlank's parts in words an author knows, with what makes each smaller.
          VBLANK_PARTS = {
            sounds: ["The sounds take", "use fewer sound effects and songs", /\Art (sfx|timer|music|clip|sound|wake)/],
            big_map: ["The big scrolling map takes", "use a map no bigger than the screen's 32 by 32 cells",
                      /\A(rt big map|the (copy of a big map|cells for the blank|changed map))/],
            painted: ["The painted screen takes", "use a tiled screen", /\A(rt paint|the (painted|patch))/],
            colours: ["The fades and tints take", "use fewer fades and tints", /\Athe colours drawn/],
            bends: ["The bent backgrounds take", "bend fewer backgrounds", /\Athe bend /],
            sprites: ["The sprites take", "use fewer sprites", /\A(rt (sprite|kept sprites)|the sprite )/]
          }.freeze

          # Each part's size counts what it has and what it asked for and did not get.
          def parts_advice(asked)
            sizes = VBLANK_PARTS.values.filter_map do |words, fix, names|
              bytes = [*@claims, asked].sum { |claim| claim.memory == :work && claim.kind == :framework && claim.name.match?(names) ? claim.bytes : 0 }
              [bytes, "#{words} #{Messages::SizeWords.human_size(bytes)}: #{fix}."] if bytes.positive?
            end
            return "Most of this memory is VBlank's own. To fix this, give the game less to keep." if sizes.empty?

            "Most of this memory is VBlank's own. #{sizes.sort_by { |bytes, _words| -bytes }.first(2).map(&:last).join(' ')}"
          end
        end
      end
    end
  end
end
