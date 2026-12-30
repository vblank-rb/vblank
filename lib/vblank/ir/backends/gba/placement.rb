# frozen_string_literal: true

require VBlank.root.join("lib/vblank/console/hardware").to_s # the register addresses this reads, a leaf both sides sit on

require_relative "../routine_names"

module VBlank
  module IR
    module Backends
      class GBA
        # Which routines run from the console's quick memory, and how they get there.
        #
        # The hardware, briefly. Code lives in the cartridge, which the console reads over a
        # narrow, slow connection. It also has 32KB of memory of its own that runs at full
        # speed with nothing to wait for. Nothing decides which one a routine runs from
        # except where its bytes happen to be — so a routine can be made faster by copying it
        # into the quick memory at boot and jumping there instead.
        #
        # How much faster, since that is the number everything here turns on: about two and a
        # half times, comparing the same instructions in the two places they can live. Not an
        # algorithm being improved — identical code, in identical order, fetched over the
        # cartridge connection or out of the console's own memory. It is measured rather than
        # reasoned about, on a body of plain arithmetic steps so that nothing but the fetching
        # differs (tools/calibration/calibrator.rb#fast_memory), and it is the weight the cost
        # model calls fast_code_speedup.
        #
        # It is not free. There is only 32KB and it is already home to every variable,
        # every list, the sound mixer's working memory and the stack. So this is a
        # choosing problem, and what it chooses has to be visible and overridable — which
        # is what the rest of this file is about.
        #
        # How the choosing works. The cost model already knows what a frame spends where,
        # so the ranking is simply: the routine a frame spends most time in goes first,
        # then the next, until the room runs out. Sizes are not known until the code is
        # emitted, so the build lowers the program once with nothing moved, reads off how
        # big each routine came out and how much memory the variables took, and then
        # lowers it for real. The throwaway pass is why this can be an informed choice
        # rather than a guess.
        #
        # An author can always overrule it — `func :name, fast: true` or `fast: false`,
        # and `fast_code: false` on the build turns the choosing off entirely without
        # taking the per-routine switch away.
        #
        # What moving a routine costs at the call site. A jump straight to a label reaches
        # 32MB; the quick memory is 80MB away from the cartridge. So a call that crosses
        # between the two has to get the address into a register and jump through it —
        # six instructions instead of one from the cartridge, where the address is built,
        # and three and a word of data from the quick memory, where a routine reads its big
        # numbers from a table at its own end (see {NumberTable}). A call that stays on one
        # side is untouched,
        # and since the moved routines are copied as one block their distances from each
        # other are preserved, so they call each other exactly as they did before.
        module Placement
          # For each of +ranges+ (a Hash of name to Range of positions), the +items+ whose
          # position (what the block returns for one) is in it, in the order +items+ are given.
          # The items are sorted by position once and each range reads its run off by binary
          # search, where selecting from every item for every range costs routines times items.
          # Public because test_placement_ranges.rb holds it to the selecting it replaced.
          def self.within_each_range(items, ranges)
            by_position = items.each_with_index.sort_by { |item, at| [yield(item), at] }
            positions = by_position.map { |item, _| yield(item) }
            ranges.transform_values do |range|
              first = positions.bsearch_index { |pos| pos >= range.begin } || positions.size
              last = first
              last += 1 while last < positions.size && range.cover?(positions[last])
              by_position[first...last].sort_by(&:last).map(&:first)
            end
          end

          include Console::Hardware

          # The block of moved routines sits between these two labels in the cartridge,
          # which is where boot copies it from.
          HOT_START = :__hot_code
          HOT_END = :__hot_code_end
          # What the claim for the block of routines kept in quick memory is called; the memory listing finds the block by it.
          KEPT_ROUTINES_CLAIM_NAME = "the routines kept in quick memory"

          # The game loop's body, treated as a routine so it can be placed like one. It
          # is not a routine the author wrote — a game loop's body is just statements —
          # but it is where nearly all of a frame's time is spent, so it is the single
          # most valuable thing to move, and pretending it is a routine is what lets the
          # same choosing and the same report cover it. Measured on examples/raycaster.rb,
          # which has no routines at all: 191 scanlines a frame down to 69.
          FRAME_ROUTINE = RoutineNames::FRAME

          # The +fast_code+ of a build whose cartridge is only played to be measured. It chooses what
          # goes in the quick memory once, and does not refine that choice (see #choose_fast_funcs).
          SURVEY = :survey

          # Everything the console runs from power-on to the top of the game loop. Not a routine
          # and never placed — it runs once, from the cartridge — but named like one so a profile
          # of the first frames can say whose time it was (see GBA#setting_up_addresses).
          SETUP_ROUTINE = :__setting_up

          # The routine the console jumps into when the display or a timer announces
          # something. Like the game loop's body it is not a routine the author wrote, but
          # it is a routine in every way that matters here, so it is placed like one.
          #
          # It earns its place the same way anything else does — by what a frame spends in
          # it. That is usually nothing: a program that only sleeps until the next frame
          # enters it once a frame and leaves again immediately. But a background bending
          # row by row with no copying engine left to feed it is entered after every single
          # line the display draws, 228 times a frame, and then it is the busiest routine in
          # the program by a wide margin. (Where an engine does the feeding this lands here
          # not at all — see {BendForm} — and then the routine is worth nothing again and
          # the room goes to the frame's own body, which is where that bend's table is
          # filled.)
          #
          # It buys less than the 2.6x the rest of this file talks about — 1.9x, measured —
          # because a fair share of an interrupt is the console's own doing, and that part
          # runs wherever the console keeps it however fast our memory is.
          IRQ_ROUTINE = RoutineNames::INTERRUPT

          # A routine has to earn its place: below this many scanlines a frame, moving it
          # saves less than the four instructions each of its call sites now costs. It
          # also stops a program with no hot loop at all from filling the quick memory
          # with routines that run once.
          WORTH_MOVING = 0.05

          # The framework keeps nothing back when it is choosing on its own, and the reason
          # is worth writing down because there used to be a kilobyte held here and its
          # comment said it was for tidiness.
          #
          # It was not for tidiness. It was quietly covering an under-estimate in
          # #moved_sizes, which counted the crossing calls an author wrote and missed the
          # ones the lowering invents for run-time digits. With that fixed the size a
          # routine is charged is a true upper bound, so a kilobyte held back is a
          # kilobyte of pure loss — and it was landing on exactly the routine that could
          # least afford it. Measured on the Wolfenstein port, whose game loop wanted 21.6K of a
          # 21.6K space and was offered 20.6K: it missed by the width of the margin, and
          # the whole frame ran from the cartridge at about a third of the speed.
          #
          # If the bound is ever wrong again the build stops with the message in
          # #check_fast_code_fits!, which names the overrun and what to do about it. A loud
          # failure that points at the real fault beats a silent margin that pays for it
          # for ever.

          # A call from a moved routine to one still in the cartridge grows, so a routine
          # can come out bigger than it measured. This is the most any one call can add.
          #
          # Count it off the emitter rather than off the sentence "one instruction to
          # four", which is what this used to say and what made it wrong. A plain call is
          # a four-byte branch. A crossing one is #emit_call_func's other arm: the target
          # address built by a FIXED-SIZE immediate (four instructions, always, because a
          # two-pass fixup has to patch a slot it cannot resize), then a move and a jump
          # through it — sixteen plus four plus four. So it grows by twenty.
          #
          # Being short here does not fail loudly at the call. It fails at the very end,
          # in #check_fast_code_fits!, on a game that fits: the chooser adds up sizes that
          # are each a little under, takes one routine more than there is room for, and
          # the build stops with advice about a routine the author would have to guess at.
          # Twelve was under by eight a call, which was worth 224 bytes on one routine of
          # the Wolfenstein port alone.
          CROSS_CALL_GROWTH = 20

          # ...and the most one can add in a routine that keeps a number table and can reach
          # it: the address is one read and one word of the table, then the same move and
          # jump. Four each, less the four-byte branch it replaces.
          CROSS_CALL_GROWTH_WITH_TABLE = 12

          # Saving the return address on the way in and returning at the end. The game
          # loop's body measures without these, because inline it needs neither — and it is
          # the only routine that does. Every other one, the routine the console interrupts
          # into among them, is measured as the routine it already is with both instructions
          # counted, so charging them again was eight bytes of room lost for each one kept.
          ROUTINE_WRAPPER = 8

          # Names of the routines that will run from the quick memory. Valid after #lower.
          def fast_funcs = @fast_funcs.dup

          # Where the moved block ended up and how big it is, for the report. nil when
          # nothing moved.
          attr_reader :hot_base, :hot_bytes

          # How much of the quick memory this build used, and what is left — the numbers
          # `rom.profile` prints. The field names are ours, fixed when this is written, so it
          # is a value object: a reader asking for a field that is not here says so instead of
          # answering nil and printing a blank number.
          # +sizes+ is how many bytes each routine came to, whether it moved or not, and
          # +passed_over+ is the routines the chooser wanted and could not fit, each with what
          # it would have taken and what was left. That second one is the actionable half: a
          # routine that just missed is where a program lost the whole factor above, and
          # nothing else in the build can say so afterwards.
          # +chosen_from+ names which of the two answers decided the list: :measurement when a
          # profile of a real run was handed to the build, :shape when there was none and the
          # order came from what the frame can reach. It is on the report because the
          # difference is the difference between a tuned game and an untuned one, and an
          # author cannot tell by looking at the numbers.
          # +scenes+ is each scene's own set, by the scene's name, for a game whose room was split
          # between the whole game and its scenes (see {SceneQuickMemory}); empty otherwise, when
          # +funcs+ is everything kept.
          # +emitted_sizes+ is how many bytes each routine really came out at in the finished code, whether
          # or not the chooser ran; +sizes+ is the build's estimate made before the code, which is all a
          # build with `fast_code: false` has none of.
          # +insisted+ is the routines the author marked `fast: true`, which went in before
          # anything the build chose — what to name when one of those left out something the
          # build would have kept first.
          Report = Data.define(:funcs, :code_bytes, :used_bytes, :free_bytes, :total_bytes,
                               :sizes, :passed_over, :chosen_from, :scenes, :insisted, :claims, :emitted_sizes) do
            def initialize(chosen_from: :shape, scenes: {}, insisted: [], claims: [], emitted_sizes: {}, **rest) = super
          end

          # A routine the chooser skipped, and by how much. +measured+ is what the routine was
          # measured to be of the busiest scene's work (a Diagnostics::RoutineProfile::Share) —
          # what is lost by leaving it out — and nil where that was not measured, and nobody
          # knows. +scene+ is the name of the scene whose share it missed, for a game whose room
          # was split (see {SceneQuickMemory}); nil for the room kept for the whole game.
          PassedOver = Data.define(:name, :bytes, :room, :measured, :scene) do
            def initialize(measured: nil, scene: nil, **rest) = super
          end

          # Valid after #lower.
          def iwram_report
            Report.new(funcs: @fast_funcs.to_a,
                       code_bytes: @hot_bytes.to_i,
                       used_bytes: @memory.used,
                       free_bytes: @memory.free,
                       total_bytes: IWRAM_SIZE,
                       sizes: @routine_sizes || {},
                       passed_over: @passed_over || [],
                       chosen_from: @routine_profile ? :measurement : :shape,
                       scenes: scene_sets_by_name,
                       insisted: (@insisted || []).to_a,
                       claims: @memory.claims,
                       emitted_sizes: @functions.func_ranges.transform_values(&:size))
          end

          # Decide what moves. Runs before anything is emitted, and answers a set of func
          # names — empty when there is nothing worth moving or the author turned it off.
          def choose_fast_funcs(program)
            insisted = @insisted = funcs_marked(program, true)
            # With the choosing off nothing is measured. The measuring pass is a whole lowering, and
            # its sizes are only there to choose by; the routines the author insisted on go in
            # without them, as they come out, and #check_fast_code_fits! still stops a build they
            # do not fit. So such a build lowers the program once.
            return insisted unless @fast_code

            # The program whole is weighed with each piece a measured build cut counted in its
            # routine (RoutineProfile#with_pieces_counted_in_routines); the pieces, by their own.
            measured = @routine_profile
            uncut_profile = @routine_profile = measured&.with_pieces_counted_in_routines
            probe, chosen = measure_and_choose(program, insisted)
            # A cartridge that is only played keeps the first choice: the refinements below are for
            # the one the author gets, and each is a whole lowering.
            if @fast_code == SURVEY
              allocate_variables_where_measured(probe)
              return chosen
            end
            if @fast_code && (pieces = cut_into_pieces(program, probe))
              # A routine the room could not hold is cut, and the rest of the build lowers the
              # program with its pieces (see RoutinePieces), measured and chosen again: the pieces
              # are routines of their own. Should that plan not hold what the author insisted on,
              # the one before did, so the program is lowered whole.
              #
              # The screen is planned again for the program cut, which is a copy: the plan knows a
              # scene's own `screen` and the rest by the very nodes it was planned from
              # (IR::SceneHandover), and the copy's are other nodes.
              #
              # The collections that attempt moves to the roomy memory are its own, so the program
              # lowered whole keeps the ones the plan before kept, and builds as it would uncut.
              uncut_screen = @planned_screen
              uncut_roomy = @lists_to_roomy
              @planned_screen = nil
              @routine_profile = measured
              @measuring_after = :pieces
              begin
                probe, chosen = measure_and_choose(pieces, insisted)
                @program_with_pieces = program = pieces
              rescue QuickMemoryFull
                @planned_screen = uncut_screen
                @lists_to_roomy = uncut_roomy
                @routine_profile = uncut_profile
                @measuring_after = :uncut
                probe, chosen = measure_and_choose(program, insisted)
              end
            end
            # Measured again with the game loop's work for each scene as that scene's routine, once
            # the plan has split the room by scene (see SceneQuickMemory#prepare_scene_loop_work).
            # Only then: in one set for the whole game the routines would buy nothing and cost a
            # call every frame. Should the new layout not hold what the author insisted on, the
            # one before did, so it is kept.
            if swaps_quick_memory?
              @scene_blocks = true
              @measuring_after = :scene_blocks
              without_blocks_roomy = @lists_to_roomy
              begin
                probe, chosen = measure_and_choose(program, insisted)
              rescue QuickMemoryFull
                @scene_blocks = false
                @lists_to_roomy = without_blocks_roomy
                probe, chosen = measure_and_choose(program, insisted)
              end
            end
            first = probe
            nearer = variables_kept_routines_want_nearer(probe, chosen + routines_in_sets)
            unless nearer.empty?
              # Measured again, with those variables where they are going to be. Moving a
              # variable changes the size of every routine that names it, and the choice
              # just made was made from the sizes of the other layout. A second measurement
              # is the only charge that is of the program really built; a game pays for it
              # only when it has more variables than the base register reaches AND keeps a
              # routine that uses one past the line.
              @measuring_after = :variables # the second time is said as such (see #measuring_phase_name)
              probe = measure_routines(program, variables_first: nearer)
              # Which variables moved nearer followed what the build picked, and that follows what
              # the measuring run found — so a build that stopped here and not on the measurement
              # before would stop on a measurement, which only what the author insisted on may do
              # (see {QuickMemoryPlan}). And a plan here that gave away the room of one more
              # collection would be of a layout no pass measured. Either way the layout before
              # fitted, so it is kept.
              begin
                chosen = choose_from_measurement(program, probe, insisted)
                kept_layout = (@lists_left_out - @lists_to_roomy).empty?
              rescue QuickMemoryFull
                kept_layout = false
              end
              unless kept_layout
                probe = first
                chosen = choose_from_measurement(program, probe, insisted)
              end
            end
            allocate_variables_where_measured(probe)
            chosen
          end

          # A scene insisted on takes the routines the build made for it, with the choosing off too.
          # With it on, the measuring pass names them (#insisted_routines); with it off there is
          # none, so they are added here, once this lowering has made them and before anything
          # calls one. A build with the choosing on has chosen them already.
          def keep_routines_of_insisted_scenes
            return if @fast_code || @insisted.nil? || @insisted.empty?

            @fast_funcs |= routines_for_scenes.filter_map { |routine, scene| routine if @insisted.include?(scene) }
          end

          # The program this build lowers: the one it was handed, or that program with its routines
          # too big for the quick memory cut into pieces (see RoutinePieces). Valid after
          # #choose_fast_funcs.
          def lowered_program(program) = @program_with_pieces || program

          # +program+ with the routines the plan just passed over cut into pieces, measured by
          # +probe+, or nil when none of them is cut.
          def cut_into_pieces(program, probe)
            missed = @passed_over.map(&:name).to_set
            return nil if missed.empty?

            room = probe.iwram_free + probe.movable_quick_lists.values.sum
            RoutinePieces.cut(program, routines: missed, room: room) { |node| probe.attribution.statement_bytes(node) }
          end

          # Measure the program and choose from what was measured, and answer both.
          #
          # Measured again for each collection the plan gave the room away from. A collection in
          # the roomy memory is reached by another address, which can change the size of every
          # routine that touches it, so the sizes the plan chose by are of the other layout. The
          # moved ones stay moved, and only those left in the quick memory are weighed again,
          # so this ends: each time round moves more, or stops.
          def measure_and_choose(program, insisted)
            probe = measure_routines(program)
            chosen = choose_from_measurement(program, probe, insisted)
            probe, chosen = move_collections_out(program, probe, chosen, insisted)
            freed = cold_variables_freeing(probe)
            return [probe, chosen] if freed.empty?

            # The variables moved are named by routines nothing measured running, so the room they
            # gave is the only thing that changes, and it is the code that was passed over that
            # takes it.
            lacking_before = worthy_passed_over_names
            roomy_before = @lists_to_roomy
            @variables_to_roomy.merge(freed)
            @measuring_after = :cold_variables
            moved_probe = measure_routines(program)
            moved_chosen = choose_from_measurement(program, moved_probe, insisted)
            moved_probe, moved_chosen = move_collections_out(program, moved_probe, moved_chosen, insisted)
            return [moved_probe, moved_chosen] if (worthy_passed_over_names - lacking_before).empty? &&
                                                  worthy_passed_over_names.size < lacking_before.size

            # Nothing more fits for the move, and a variable moved for no gain only reads slower.
            @variables_to_roomy.subtract(freed)
            @lists_to_roomy = roomy_before
            [probe, choose_from_measurement(program, probe, insisted)]
          end

          # Measure and choose again for each collection the plan left out that is not yet in the
          # roomy memory, until there is none.
          def move_collections_out(program, probe, chosen, insisted)
            until (more = @lists_left_out - @lists_to_roomy).empty?
              @lists_to_roomy |= more
              @measuring_after = :lists
              probe = measure_routines(program)
              chosen = choose_from_measurement(program, probe, insisted)
            end
            [probe, chosen]
          end

          # The passed-over routines measured worth the quick memory (RoutineProfile#worth_quick_memory?),
          # by name. A cold one going without is no loss, so it never asks for room.
          def worthy_passed_over_names
            @passed_over.to_a.select { |passed| @routine_profile.worth_quick_memory?(passed.name) }.map(&:name)
          end

          # The variables to give the roomy memory so that the code the plan passed over has room,
          # coldest last (the ones named latest go first, as in #lists_freeing), and no more than
          # that code lacks. Only a routine measured worth the quick memory asks for room, the game
          # loop or any other, and what it lacks is its size less the most room that was left over
          # when the plan gave up on it.
          #
          # A variable is cold only when every routine that names it was measured doing next to
          # nothing (RoutineProfile#cold?), and nothing else names it: the game loop, the code that
          # runs once at boot and a routine no scene ran all leave it where it is. A routine
          # the profile never saw is not cold, so its variables stay. The routine the console
          # interrupts into, measured under the same floor, can make its variables cold; they then
          # read slower and are never wrong.
          #
          # None where nothing was measured, where nothing worth keeping was passed over, or where
          # the roomy memory has no room for them.
          def cold_variables_freeing(probe)
            return [] unless @routine_profile

            asking = @passed_over.to_a.select { |passed| @routine_profile.worth_quick_memory?(passed.name) }
            return [] if asking.empty?

            cold_routines = probe.routine_names.select { |name| @routine_profile.cold?(name) }
            cold = probe.variables_named_only_by(cold_routines).to_set
            movable = probe.var_addresses.select { |name, address| cold.include?(name) && quick_memory?(address) }
                           .keys.reject { |name| @variables_to_roomy.include?(name) }
            lacking = asking.sum(&:bytes) - asking.map(&:room).min
            roomy_left = probe.roomy_free_bytes
            freed = []
            movable.reverse_each do |name|
              break if lacking <= 0 || roomy_left < Memory::WORD

              freed << name
              lacking -= Memory::WORD
              roomy_left -= Memory::WORD
            end
            freed
          end

          # Lower the program once with no routine moved, to learn how big each routine comes out
          # and how much memory is left. +variables_first+ are given their addresses before
          # anything else names a variable; the collections the plan moved so far are in the
          # roomy memory.
          def measure_routines(program, variables_first: [], named: false)
            # The probe reports through the same object this one does, so the measuring pass
            # shows its own progress rather than going quiet for as long as a lowering takes.
            # +named+ says its phase is already open, where it lowers the program again.
            @progress.step(measuring_phase_name) unless named
            probe = self.class.new(fast_cartridge: @fast_cartridge, progress: @progress, stack_room: @stack_room,
                                   checked: @checked)
            probe.lower(program, fast_funcs: Set.new, variables_first: variables_first, lists_to_roomy: @lists_to_roomy,
                                 variables_to_roomy: @variables_to_roomy,
                                 scene_blocks: @scene_blocks, screen: @planned_screen)
            @planned_screen ||= probe.screen_layout
            probe
          rescue QuickMemoryOverrun => e
            freed = lists_freeing(probe, e.bytes)
            raise if freed.empty?

            @lists_to_roomy |= freed
            named = true
            retry
          end

          # The variables ran into the collections. The collections are placed before the variables
          # are named, the ones a frame touches first, so the quick memory can be full before the
          # last variable has a place. The ones placed last are the coldest, so they go to the roomy
          # memory, as few as give back +bytes+; none when nothing the author left alone is there.
          def lists_freeing(probe, bytes)
            freed = []
            probe.movable_quick_lists.to_a.reverse_each do |name, want|
              break if bytes <= 0

              freed << name
              bytes -= want
            end
            bytes.positive? ? [] : freed
          end

          # The variables the kept routines use, when any of them sits where the base register
          # cannot reach — every one of them, nearest first in the order they were named,
          # ready to be claimed before the rest. Empty when nothing needs to move, which is
          # every game with fewer variables than the register reaches.
          #
          # A variable within reach is read in one instruction; one past it needs its whole
          # address first. Left to the order a program names them in, the ones past the line
          # are whichever came last, and nothing steered them away from the code that can
          # least afford them. The routines left in the cartridge take the far places
          # instead, where a longer read costs cartridge bytes, of which there are millions.
          def variables_kept_routines_want_nearer(probe, chosen)
            places = probe.var_addresses
            far = places.select { |_, address| address - IWRAM_START > Primitives::FURTHEST_FROM_BASE }
            return [] if far.empty?

            # One in the roomy memory is there with its collection, and is no nearer for being
            # claimed first.
            used = chosen.flat_map { |name| probe.variables_named_by(name) }.uniq
                         .select { |name| quick_memory?(places.fetch(name)) }
            used.any? { |name| far.key?(name) } ? used : []
          end

          # What the measuring phases are called, the first time and the times after. A later one is
          # a different measurement — of the program with some collections moved out, or some
          # variables moved nearer — so a build that says the same words twice looks as if it ran
          # a phase twice by mistake.
          MEASURING_AFTER = { lists: "Measuring again, collections moved out",
                              scene_blocks: "Measuring again, scene loops split out",
                              pieces: "Measuring again, big routines cut into pieces",
                              uncut: "Measuring again, big routines whole",
                              variables: "Measuring again, variables moved nearer",
                              cold_variables: "Measuring again, variables nothing runs moved out" }.freeze

          def measuring_phase_name = MEASURING_AFTER.fetch(@measuring_after, "Measuring routines")

          def choosing_phase_name
            @measuring_after ? "Placing routines again" : "Placing routines in #{Messages::PlainWords::QUICK_MEMORY}"
          end

          # The variables the routine +name+ names, read off this pass.
          def variables_named_by(name)
            span = @functions.func_ranges[name]
            span ? @primitives.variables_named_in(span) : []
          end

          # Pick the routines to keep from what +probe+ measured. Leaves the sizes, the charges
          # and the routines turned away where the rest of the build and the report read them.
          def choose_from_measurement(program, probe, insisted)
            # The routines the build makes for its scenes (their moving sprites, a see-through
            # layer's amounts) are nowhere in the program, so the probe is the one that knows
            # them.
            @scene_routines = probe.routines_for_scenes
            @routines_placed_with_frame = probe.frame_helper_routines
            @crossing_targets = crossing_call_targets(program, probe.generated_calls_by_routine, probe.scene_loop_blocks)
            crossings = @crossing_targets.transform_values(&:size).tap { |counts| counts.default = 0 }
            loads = probe.number_loads_by_routine
            # What each routine could come to with every number built, and what a table then
            # does to it.
            built = moved_sizes(probe.func_sizes, crossings)
            effects = table_effects(built, loads, crossings)
            sizes = built.to_h { |name, size| [name, size - effects.fetch(name).saved] }
            # Kept, because the emitter needs the line each routine's reads were drawn at.
            @table_effects = effects
            @call_charges = effects.transform_values(&:call_charge)
            dispatch = quick_memory_dispatch(program)
            scenes = dispatch ? dispatch.clauses.map(&:last).uniq : []
            owners = dispatch ? scene_owners(program, scenes, dispatch) : {}
            sizes = with_far_where_words(sizes, probe, owners) if dispatch
            lists = probe.movable_quick_lists
            room = probe.iwram_free + lists.values.sum
            ranked = @fast_code ? ranked_by_frame_cost(program, sizes, room) : []
            wanted = wanted_by_frame_cost(program, ranked, sizes)
            collections = lists.keys.group_by { |name| collection_of(name) }
            widths = probe.list_widths
            worth = measured_worth_of_collections(collections, widths)
            claims = quick_memory_claims(program, wanted, insisted, sizes, owners, scenes) +
                     collection_claims(program, collections, lists, widths, measured: !worth.nil?)
            claims = claims.map { |claim| worth && list_claim?(claim.name) ? claim.with(work: worth.fetch(claim.name)) : claim }
            # Every allocation is rounded up to a whole word, so the gap the probe leaves is
            # the gap there really is — there is no alignment slop to keep back for. The
            # collections the plan weighs are given their room back to be weighed for.
            plan = QuickMemoryPlan.choose(claims_in_planning_order(claims, worth),
                                          room: room,
                                          dispatch: dispatch && QuickMemoryPlan::Dispatch.new(scenes: scenes, clauses: dispatch.clauses.size))
            @lists_left_out = collections.reject { |collection, _| plan.kept?(list_claim_name(collection)) }
                                         .values.flatten.to_set
            adopt_scene_sets(plan, dispatch, scenes, owners)
            # Kept for the report: what each routine came to, and what a reader will want to
            # know afterwards is why theirs is not on the list. A collection the plan left out is
            # said by the roomy memory's own report.
            @passed_over = plan.missed.reject { |missed| list_claim?(missed.name) }.map do |missed|
              PassedOver.new(name: missed.name, bytes: missed.bytes, room: missed.room,
                             measured: @routine_profile&.busiest_share_of(missed.name),
                             scene: missed.scene && scene_name(missed.scene))
            end
            @routine_sizes = sizes.merge(plan.charged.reject { |name, _| list_claim?(name) })
            plan.resident.reject { |name| list_claim?(name) }.to_set
          end

          # A call into a scene's set reads a word saying where its routine is now (SceneQuickMemory#where_word),
          # and those words are variables. Within reach of the variables' base register the read is
          # the one load the call is charged for; past it (a game of more than a thousand
          # variables' worth), the word's address is read from the number table first, and the
          # call comes to four bytes more than CROSS_CALL_GROWTH_WITH_TABLE. Which words are past it
          # is not known until the plan has picked the sets, so where they could be, every call to
          # a routine that could go in a set is charged the four bytes more. Charged only the table
          # read, three such calls in a set game's enemy routines took the quick memory past its
          # end. A routine charged without a table (CROSS_CALL_GROWTH) already covers the far word.
          FAR_WHERE_WORD_GROWTH = 4

          # +sizes+ with each routine charged FAR_WHERE_WORD_GROWTH more for every call it holds to a
          # routine that could go in a scene's set (one a scene of +owners+ runs, or one the build
          # made for a scene: a routine two scenes run goes in one's set where the author insisted
          # on it, see #asking_scene), where the words saying where such routines are could be past
          # the base register's reach: the variables +probe+ placed, and a word for each such routine.
          def with_far_where_words(sizes, probe, owners)
            in_a_set = ->(name) { scene_routines.key?(name) || owners.key?(name) }
            could_go_in_sets = sizes.keys.count(&in_a_set)
            furthest = probe.var_addresses.values.select { |address| quick_memory?(address) }.max || IWRAM_START
            return sizes if furthest - IWRAM_START + (4 * (could_go_in_sets + 2)) <= Primitives::FURTHEST_FROM_BASE

            sizes.to_h do |name, size|
              next [name, size] unless @call_charges.fetch(name, 0) == CROSS_CALL_GROWTH_WITH_TABLE

              [name, size + (FAR_WHERE_WORD_GROWTH * (@crossing_targets[name] || []).count(&in_a_set))]
            end
          end

          # The memory address a func runs from once the program is lowered — its place in
          # the moved block, or nil if it stayed in the cartridge. Used to resolve a call
          # that crosses between the two.
          def fast_func_address(name)
            return nil unless @fast_funcs.include?(name)

            @hot_base + (@emit.label_offset(@functions.func_label(name)) - @emit.label_offset(HOT_START))
          end

          # What the variables at one end and the lists and buffers at the other have
          # left between them. Read off the throwaway pass to know how much room there
          # is for code.
          def iwram_free = @memory.free

          # Each func's size in bytes, likewise read off the throwaway pass.
          def func_sizes
            @functions.func_ranges.to_h { |name, range| [name, range.size + @functions.stop_bytes.fetch(name, 0)] }
          end

          # The calls to a routine the build made for itself that each routine holds, read off
          # the throwaway pass by where each call was written (see #crossing_call_targets):
          # the name of the routine called, or nil for one that always stays in the cartridge.
          def generated_calls_by_routine
            found = Placement.within_each_range(generated_call_sites, @functions.func_ranges, &:first)
            found.transform_values { |inside| inside.map(&:last) }.reject { |_, targets| targets.empty? }
          end

          # Each such call as [where it was written, the routine it calls or nil].
          def generated_call_sites = (@generated_call_sites ||= [])

          # The loads a number table could take in each routine, top to bottom, each placed by
          # how far into its routine it is. Likewise read off the throwaway pass.
          def number_loads_by_routine
            found = Placement.within_each_range(@emit.number_loads, @functions.func_ranges, &:pos)
            found.to_h do |name, inside|
              start = @functions.func_ranges.fetch(name).begin
              [name, inside.map { |load| load.with(pos: load.pos - start) }]
            end
          end

          # What the routine +name+'s number table goes by — the size the routine was measured
          # at and how far from that end a load is still read (a {TableEffect}; see
          # {NumberTable}). Nil for a routine that gets no table: one that is not being
          # emitted into the quick memory, or one the build never measured.
          def number_table_for(name)
            return nil unless @emitting_hot

            (@table_effects || {})[name]
          end

          # Once the game loop's body is going to the quick memory it needs a name and a
          # place in the routine table, so that everything downstream — emitting it,
          # calling it, reporting it — treats it as the routine it has become. Its "body"
          # is the loop node's own statements.
          def register_frame_routine(program)
            @frame_loop = program.walk.find { |node| node.kind == :loop }
            return unless @fast_funcs.include?(FRAME_ROUTINE)

            @functions.funcs[FRAME_ROUTINE] = @frame_loop if @frame_loop
          end

          # Whether +node+ is the game loop whose body is the frame routine (#register_frame_routine,
          # #placeable_nodes): the program's first loop. A game loop written inside a routine is
          # lowered where it is written, as any statement of that routine is.
          def frame_loop?(node) = node.equal?(@frame_loop)

          # Emit the moved routines, back to back, between the two labels boot copies
          # between. One block, not several, so their distances from each other survive
          # the copy and they go on calling each other with a plain jump.
          def emit_hot_functions
            return if @fast_funcs.empty? && !swaps_quick_memory?

            @emit.emit(ASM.loop_forever) # fall-through guard, outside the block so it is not copied
            unless @fast_funcs.empty?
              @emit.place_label(HOT_START)
              @emitting_hot = true
              @emitting_region = :resident
              @functions.funcs.each { |name, node| @functions.emit_one_function(name, node) if @fast_funcs.include?(name) }
              while_emitting_interrupt { emit_irq_handler } if irq_runs_fast?
              @emitting_hot = false
              @emitting_region = nil
              @emit.place_label(HOT_END)
              @emit.keep_jumps_inside(HOT_START, HOT_END)
            end
            emit_scene_sets
          end

          # Is +name+ emitted in a block copied to the quick memory, rather than with the
          # routines that stay in the cartridge?
          def emitted_for_quick_memory?(name) = @fast_funcs.include?(name) || !set_holding(name).nil?

          # Where a routine runs: :resident for one kept for the whole game, the number of the
          # set that holds it, or :cartridge. A call between two routines in the same place is
          # a plain jump; any other has to name the place it is going.
          def region_of(name)
            set_holding(name) || (@fast_funcs.include?(name) ? :resident : :cartridge)
          end

          # Where the code being emitted right now will run.
          def emitting_region = @emitting_region || :cartridge

          # Does the routine the console interrupts into run from the quick memory this
          # build? When it does, it is emitted inside the moved block above and the vector
          # is pointed at where the block lands rather than at the cartridge.
          def irq_runs_fast?
            uses_irq? && @fast_funcs.include?(IRQ_ROUTINE)
          end

          # Give the moved block its home: the first spare word above everything else in
          # the quick memory. Nothing may be given an address there afterwards.
          def place_hot_code
            return if @fast_funcs.empty? && !swaps_quick_memory?

            # The copy moves whole words, and every allocation is rounded up to one, so
            # what comes back is already on a word.
            unless @fast_funcs.empty?
              @hot_bytes = @emit.label_offset(HOT_END) - @emit.label_offset(HOT_START)
              @hot_base = @memory.alloc(@hot_bytes, Memory::Purpose.code(KEPT_ROUTINES_CLAIM_NAME))
            end
            # Every scene's set goes to one place, as big as the biggest of them.
            @swap_base = @memory.alloc(biggest_set_bytes, Memory::Purpose.code("the room the scenes' routines are copied into")) if swaps_quick_memory?
            check_fast_code_fits!
          end

          # What each moved routine was charged against what it came out at, for the one
          # test that can tell whether the charge (#moved_sizes, less what #table_effects
          # takes off) is still the upper bound it claims to be (a charge that is short does not fail here — it fails much later, in
          # #check_fast_code_fits!, on a game that fits). Valid after #lower.
          def charged_and_emitted_sizes
            (@fast_funcs.to_a + routines_in_sets).to_h do |name|
              [name, [(@routine_sizes || {})[name].to_i, @functions.func_ranges[name]&.size.to_i]]
            end
          end

          # Copy the block from the cartridge into the quick memory, once, at boot.
          #
          # By the transfer engine rather than an instruction at a time, and the difference
          # matters more than it looks: a whole game's loop can be twenty thousand bytes,
          # and reading those a word at a time — from the cartridge, which is the slow
          # thing this whole file exists to avoid — took nearly half a frame before the
          # game had drawn anything. The engine does the same copy in a fraction of that.
          # (The divide routines are copied the slow way still; they are a few hundred
          # bytes and it does not show.)
          def emit_copy_hot_code_to_iwram
            # None of the three is known yet, so each is a slot filled in once it is: the
            # block where it sits in the cartridge, where it is going, and how much of it
            # there is — a size rather than an address, so that one refers to nothing.
            @primitives.emit_start_copy_engine(
              from: -> { @emit.emit_load_label_address(ACC, HOT_START) },
              to: -> { emit_load_fast_address(ACC, HOT_START) },
              control: lambda do
                @emit.fixups << Emit::AddressLoad.new(pos: @emit.pos, kind: :hot_size, reg: ACC, target: nil)
                @emit.emit(ASM.load_immediate_fixed(ACC, 0))
              end
            )
          end

          # A placeholder only this lowering knows, filled in once everything has a place: Emit
          # hands every kind it does not own here (Emit#resolve_fixups).
          def resolve_fixup(fix)
            case fix.kind
            when :fast_addr then resolve_fast_address(fix)
            when :fast_word then resolve_fast_word(fix)
            when :hot_size then resolve_hot_size(fix)
            when :routine_word then resolve_routine_word(fix)
            when :quick_word then resolve_quick_word(fix)
            else raise LoweringError, "nothing fills in a #{fix.kind.inspect} placeholder"
            end
          end

          # Patch in the transfer's size and start it: whole words, both ends advancing.
          def resolve_hot_size(fix)
            words = @hot_bytes / 4
            Primitives.refuse_copy_of_nothing!(words)
            @emit.patch16(fix.pos, ASM.load_immediate_fixed(fix.reg, words | DMA_32BIT | DMA_ENABLE))
          end

          # Call a routine. A call that stays on one side of the cartridge/quick-memory
          # line is the plain jump it always was; one that crosses has to get the address
          # into a register and jump through it, because the two are far too far apart for a
          # jump to reach. From the cartridge the address is built; from a routine in the
          # quick memory it is read from that routine's number table where the read reaches.
          def emit_call_func(name)
            generated_call_sites << [@emit.pos, name] if @functions.generated_func?(name)
            refuse_interrupt_call_into_set!(name)
            target = region_of(name)
            return @emit.emit_branch(:bl, @functions.func_label(name)) if target == emitting_region

            case target
            when :resident then emit_load_fast_address(ADDR, @functions.func_label(name))
            when :cartridge then @emit.emit_load_label_address(ADDR, @functions.func_label(name))
            else @primitives.load_var(ADDR, where_word(name)) # wherever its set has put it
            end
            @emit.emit_call_through(ADDR)
          end

          # Call a routine that never itself moves to the quick memory — always in the
          # cartridge, whichever call reaches it: the digit routines (see
          # Drawing#emit_digit_routines), a flash chip's byte routines (see SaveChip), the
          # routine that brings a background another set of tiles (see
          # BackgroundDrawing#emit_set_swap_routines) and the frame of a sound effect that has
          # something to do (see Audio#emit_sound_effect_step_routine).
          # Plain when the call is cold too, and the same address-and-jump-through
          # #emit_call_func's own crossing call uses when the call is running from inside
          # the moved block, since a label back in the cartridge is too far from the quick
          # memory for a relative branch to reach. So it is counted where the measuring
          # pass writes it, as a call the build made for itself (see #crossing_call_targets).
          def emit_call_cold_routine(label)
            generated_call_sites << [@emit.pos, nil] # nil: no routine that could be kept beside the caller
            return @emit.emit_branch(:bl, label) unless @emitting_hot

            @emit.emit_load_label_address(ADDR, label)
            @emit.emit_call_through(ADDR)
          end

          # ...and a jump there that does not come back (FaultStops), which grows the same way
          # when its routine moves, and is counted the same way.
          def emit_jump_to_cold_routine(label)
            generated_call_sites << [@emit.pos, nil]
            return @emit.emit_branch(:b, label) unless @emitting_hot

            @emit.emit_load_label_address(ADDR, label)
            @emit.emit(ASM.bx(ADDR))
          end

          # Call a routine emitted inside the screen's interrupt routine, past its return (see
          # GBA#emit_irq_handler), from the game's own code. It is where the interrupt routine is,
          # so the call crosses the cartridge/quick-memory line exactly when a call to that
          # routine would, and it is counted as one (see #crossing_call_targets).
          def emit_call_irq_routine(label)
            generated_call_sites << [@emit.pos, IRQ_ROUTINE]
            return @emit.emit_branch(:bl, label) if (irq_runs_fast? ? :resident : :cartridge) == emitting_region

            if irq_runs_fast?
              emit_load_fast_address(ADDR, label)
            else
              @emit.emit_load_label_address(ADDR, label)
            end
            @emit.emit_call_through(ADDR)
          end

          # Load the quick-memory address of a label inside the moved block. Where the
          # block lands is not known until every variable has one, so this is a
          # placeholder patched in the second pass — the same trick a reference to
          # embedded data uses: a read of the routine's number table where it has one that
          # reaches, the fixed four instructions otherwise.
          #
          # A call from a scene's set to a routine kept for the whole game is one of these, and is
          # charged as a read (CROSS_CALL_GROWTH_WITH_TABLE). Built every time, as it once was, it
          # came out eight bytes over its charge, and a save's routines in a scene's set holding a
          # few such calls took the quick memory past its end.
          def emit_load_fast_address(reg, label) = @emit.emit_load_fast_label_address(reg, label)

          # Also a custom fixup kind, handed to Emit's resolver map the same way
          # #resolve_hot_size is.
          def resolve_fast_address(fix)
            @emit.patch16(fix.pos, ASM.load_immediate_fixed(fix.reg, fast_label_address(fix.target)))
          end

          # The word of a number table that holds a fast address (see #emit_load_fast_address).
          def resolve_fast_word(fix) = @emit.patch_code_word(fix.pos, fast_label_address(fix.target))

          # Where code label +label+, inside the moved block, runs once boot has copied the block.
          def fast_label_address(label) = @hot_base + (@emit.label_offset(label) - @emit.label_offset(HOT_START))

          # A table of where routines start, one word each in the order given, for a call that
          # picks one by number (see Functions#emit_call_one_of). It is kept in the cartridge
          # with the pictures and the tunes rather than in the code, because a routine moved to
          # the quick memory takes its code with it — and a table of a hundred and more words
          # would take that much of the 32K along for one load a call.
          #
          # Each word is where its routine runs: the quick memory for a routine moved there, the
          # cartridge for one left behind. Neither is known until every routine has its place, so
          # the words are filled in with the other placeholders, in the second pass. A call
          # through the table jumps through a register either way, so it is the same few
          # instructions wherever the routines landed, and it never grows when one of them moves.
          #
          # Two calls picking from the same list share one table.
          def routine_table(names)
            @routine_tables ||= {}
            @routine_tables[names] ||= begin
              blob = :"__routines#{@routine_tables.size}"
              @emit.data_blobs[blob] = "\x00".b * (4 * names.length)
              names.each_with_index do |name, i|
                @emit.fixups << Emit::BlobWord.new(kind: :routine_word, blob: blob, offset: 4 * i,
                                                   target: @functions.func_label(name))
              end
              blob
            end
          end

          # Also a custom fixup kind, handed to Emit's resolver map the same way.
          def resolve_routine_word(fix)
            @emit.patch_word(fix.blob, fix.offset, runtime_address(fix.target))
          end

          # Where code label +label+ is when the program runs: inside the moved block it is
          # wherever boot copied the block to, and anywhere else it is where it sits in the
          # cartridge.
          def runtime_address(label)
            at = @emit.label_offset(label)
            start = @emit.labels[HOT_START]
            return @emit.label_address(label) unless start && at >= start && at < @emit.label_offset(HOT_END)

            @hot_base + (at - start)
          end

          private

          # The quick memory is 32KB and everything shares it. Growing past what is left
          # would quietly overwrite the console's own startup stack, so say so instead,
          # and say what to do about it.
          def check_fast_code_fits!
            over = @memory.overrun
            return if over.zero?

            # With the choosing off, everything kept there is what the author insisted on, so the
            # error names those routines rather than offering the setting already in use.
            unless @fast_code
              named = @fast_funcs.map { |name| "`#{name}`" }.join(", ")
              raise LoweringError,
                    "this program needs #{@memory.used} bytes of the console's quick memory, " \
                    "which is #{over} more than there is. #{@hot_bytes} of it is the routines marked " \
                    "`fast: true`: #{named}. To fix this, remove `fast: true` from one of them."
            end

            raise LoweringError,
                  "this program needs #{@memory.used} bytes of the console's quick memory, " \
                  "which is #{over} more than there is. #{@hot_bytes} of it is routines kept there to " \
                  "run faster. To fix this, mark a routine `func :name, fast: false` to leave it in the " \
                  "cartridge, or build with `fast_code: false` to keep them all there."
          end

          # Every variable goes where the measuring pass put it, before this pass mentions one.
          #
          # A variable is given its address the first time anything names it, and the two
          # passes do not name them in the same order: the measuring pass emits every routine
          # where it was written, and this one emits the routines it keeps in the quick memory
          # after all the others. So a variable the build made for itself inside a routine —
          # a loop's counter, a walk's place — landed somewhere else the second time. And where
          # a variable lands decides what reaching it costs: one within reach of the base
          # register is a single instruction, one past it needs its whole address, and an
          # address is one, two or three instructions depending on its bits.
          #
          # That made the measurement a measurement of a slightly different program. In a game
          # with over a thousand variables, routines came out holding address loads the
          # measuring pass never saw, which is growth nobody charged for; and two loads the
          # measuring pass saw as one number, sharing a word of a table, need not have been.
          # Claiming them all here, in the order that pass did, makes them the same numbers.
          #
          # The small lists kept beside the variables (Lists#near_list?) share that end of the
          # memory, and that pass placed them before it named most variables, where this one
          # places the lists only after this. So their room is claimed here too, each in the
          # turn its address shows, and the lists then take it when they are placed: a list
          # that pass did not keep there is not kept there here either.
          #
          # A variable that pass put in the roomy memory goes there here too, and has to be told
          # so: it went there with the collection that owns it, and this pass has not placed the
          # collections yet when it gets here.
          def allocate_variables_where_measured(probe)
            quick, roomy = probe.var_addresses.partition { |_name, address| quick_memory?(address) }
            roomy.each { |name, _address| @primitives.claim_roomy_var(name) }
            @lists.follow_measured_near_lists
            near = probe.near_list_places
            claims = quick.map { |name, address| [address, name, nil] } +
                     near.map { |name, place| [place.base, name, place.bytes] }
            claims.sort_by(&:first).each do |_address, name, list_bytes|
              list_bytes ? @lists.claim_measured_near_list(name, list_bytes) : @primitives.var_addr(name)
            end
          end

          def quick_memory?(address) = address.between?(IWRAM_START, IWRAM_START + IWRAM_SIZE - 1)

          # The routines the author named one way or the other. `fast: true` is taken as
          # an instruction and is placed before anything the framework picked; `fast:
          # false` is taken as an instruction too and is never picked.
          def funcs_marked(program, want)
            program.walk.select { |node| node.kind == :func && node.fast == want }
                   .map { |node| node.name }.to_set
          end

          # How big each routine will be once moved. A routine measured in the throwaway
          # pass grows in only one way — every call it makes to a routine left behind grows
          # by CROSS_CALL_GROWTH — so charging it for all of its calls is an upper bound
          # (#moved_sizes). It also shrinks in one way, by reading its big numbers from a
          # table, and what is certain of that comes off again (#table_effects). Being a
          # little pessimistic here means the last routine chosen might have fitted after
          # all; being optimistic would mean a build that overruns the memory, so this is
          # the direction to be wrong in.
          #
          # Not every crossing call is a `call` the author wrote, and each kind that was
          # missed made this an under-estimate rather than an upper bound. Some are invented
          # by the lowering, with no `call` node anywhere to show for them. One is counted
          # from the tree here, and the rest where the measuring pass wrote them (see
          # #crossing_call_targets):
          #
          # A multi-way dispatch calls the scene it lands on, one call per clause, built out
          # of `call` nodes made while emitting rather than nodes the tree holds (see
          # Functions#emit_case). That is a game's whole scene table — and it lands on the
          # game loop's own body, which is the routine that can least afford to be
          # mismeasured, because it is the first one the chooser takes.
          #
          # A call picked by number is not among them, because it never grows: it jumps
          # through an address read out of a table, whichever memory the routine it lands in
          # was given (see #routine_table).
          #
          # Answers the routine each such call in +node+ names, one entry a call, because
          # which routine it is decides whether the call crosses in the end (see
          # {QuickMemoryPlan}, which gives back the charge of a call between neighbours).
          def crossing_targets_in(node)
            node.walk.flat_map do |child|
              case child.kind
              when :call then [child.target]
              when :case then child.clauses.map(&:last)
              else []
              end
            end
          end

          # The calls counted where they are written, because no node of the tree records where:
          #
          # Calls to routines the build made for itself — each scene's moving sprites, the
          # sprites nothing moves, a see-through layer's amounts, a big map's view brought
          # along. Most are made by the frame, in the gap after the picture, but a see-through
          # layer's amounts are told again wherever something puts the blend back (a scene
          # taking over the display, a fade lifting), and a big map's view is filled again
          # wherever its background goes up or an area's tiles come in.
          #
          # Calls to routines that always stay in the cartridge (#emit_call_cold_routine). A
          # run-time digit shares one glyph-drawing routine per font, so a game with a score on
          # screen calls it once per digit place — a couple of hundred bytes in
          # examples/breakout.rb. A 128K flash chip is read and written a byte at a time through
          # one, so a save routine holds a call for every byte it reads or writes. A background
          # that walks between areas calls one wherever it is shown a map, to bring an area's
          # tiles in.
          #
          # +made_calls+ is both kinds, by routine, the interrupt's included: for each call the
          # routine it names, or nil for one that always stays in the cartridge.
          #
          # Answers, for each routine, the routine named by every call in it that could cross.
          # +loop_blocks+ is each block of the game loop the measuring pass made into a scene's
          # routine, by that routine's name.
          def crossing_call_targets(program, made_calls = {}, loop_blocks = {})
            calls = Hash.new { |_, _| [] }
            program.walk.each do |node|
              name = node.kind == :loop ? FRAME_ROUTINE : (node.name if node.kind == :func)
              calls[name] = crossing_targets_in(node) if name
            end
            calls[IRQ_ROUTINE] = TopOfQuickMemory.interrupt_bodies(program).flat_map { |node| crossing_targets_in(node) }
            # A block of the game loop made into one scene's routine holds its calls there, not in
            # the loop (see SceneQuickMemory#prepare_scene_loop_work), so they move from the one to
            # the other; the call to the routine itself is one the build made, counted below.
            loop_blocks.each do |name, node|
              moved = node.children.flat_map { |child| crossing_targets_in(child) }
              calls[name] = moved
              moved.each { |target| calls[FRAME_ROUTINE].delete_at(calls[FRAME_ROUTINE].index(target)) }
            end
            made_calls.each { |name, targets| calls[name] += targets }
            calls
          end

          # +measured+ is each routine's size off the throwaway pass, and +crossings+ how many
          # calls each holds that could cross.
          def moved_sizes(measured, crossings)
            measured.to_h do |name, size|
              wrapper = name == FRAME_ROUTINE ? ROUTINE_WRAPPER : 0
              [name, size + (crossings[name] * CROSS_CALL_GROWTH) + wrapper]
            end
          end

          # How big each routine will be once its big numbers are read from a table, which is
          # how a routine kept in the quick memory is emitted (see {NumberTable}). The throwaway
          # pass built every number, so what it measured is too big by exactly what the table
          # saves — and a routine charged too much is a routine, or the one after it, turned
          # away from room it would have fitted in.
          #
          # The charge still has to be an upper bound, so the saving taken has to be one the
          # real pass makes. Which loads become reads is settled here, from the measurement
          # (see #loads_read_from_table), and the emitter is handed the line that was drawn,
          # so it reads those same loads. Each saves every instruction it was built from but
          # the one that reads. The table then costs a word for each different number among
          # them, since two loads of one number read the same word — which is most of what a
          # routine that names one register or one list over and over gets back. (Two loads
          # are one number in the real pass because they were one in the measuring pass: see
          # #allocate_variables_where_measured.)
          #
          # The routine the console interrupts into is written out by hand and gets no table.
          def table_effects(built, loads, crossings)
            built.to_h do |name, size|
              if name == IRQ_ROUTINE
                next [name, TableEffect.new(measured_bytes: size, read_within: 0, saved: 0, call_charge: CROSS_CALL_GROWTH)]
              end

              [name, table_effect(size, loads[name] || [], crossings[name])]
            end
          end

          # What a number table does to one routine, settled before the routine is emitted
          # for real:
          #
          #   +measured_bytes+  its size with every number built, calls that could cross and
          #                     all — the routine the distances below are counted in
          #   +read_within+     how far from the end of that routine a load can be and still
          #                     be read from the table rather than built
          #   +saved+           the bytes that come off what it is charged
          #   +call_charge+     what it is still charged for one call that could cross, and
          #                     so what it is given back for one that does not
          #                     (see {QuickMemoryPlan})
          TableEffect = Data.define(:measured_bytes, :read_within, :saved, :call_charge)

          # +size+ is the routine with every number built, +loads+ the loads a table could
          # take, and +crossings+ how many calls it holds that could cross.
          #
          # A crossing call is a load too: the address it jumps through is read from the table
          # like any other (see #emit_call_func), so it grows a call by
          # CROSS_CALL_GROWTH_WITH_TABLE rather than by CROSS_CALL_GROWTH. Nothing records where
          # in the routine such a call is — it is counted off the tree, not off the code — so
          # that is taken only for a routine small enough that a read anywhere in it reaches a
          # table of every word it could hold.
          def table_effect(size, loads, crossings)
            read = loads_read_from_table(size, loads, crossings)
            gone = read.sum { |load| (load.instructions - 1) * 4 }
            saved = gone - (4 * read.map(&:word).uniq.size)
            whole_routine_reaches = read.size == loads.size && size - gone + (4 * crossings) <= NumberTable::REACH
            unless whole_routine_reaches
              # The line, counted from the measured end: as far as a read reaches, plus what
              # the reads below the line save (anything above it has all of them between it
              # and the table), less room for the crossing calls' words. It falls between the
              # topmost load that is read and the one above it — and a crossing call's own
              # address load is read or built by the same line, wherever the call is.
              within = (NumberTable::REACH - (4 * crossings) + gone).clamp(0, size)
              return TableEffect.new(measured_bytes: size, read_within: within, saved: saved,
                                     call_charge: CROSS_CALL_GROWTH)
            end

            TableEffect.new(measured_bytes: size, read_within: size, call_charge: CROSS_CALL_GROWTH_WITH_TABLE,
                            saved: saved + (crossings * (CROSS_CALL_GROWTH - CROSS_CALL_GROWTH_WITH_TABLE)))
          end

          # The loads that will be reads, worked out from the bottom of the routine up, because
          # a routine shrinks as its numbers become reads. The last load is nearest the table
          # and reaches if anything does. Each load above it is further from the end by the
          # code in between, but nearer by what the reads below it saved — so each is asked
          # with those taken off, and the first one that still cannot reach ends it, since
          # everything above that one is further again. The reads are always the bottom of
          # the routine.
          #
          # A word is as far into the table as the reads above it put it, and that settles
          # itself for the loads counted here: each read above another is at least one
          # instruction of code between it and the end, and at most one word in the table
          # ahead of the other's, so the topmost read is the one that reaches least. What it
          # cannot see is a call that crosses. Such a call reads its address from the table
          # too, nothing records where in the routine it is, and one sitting just above the line
          # can put its word in first — so the topmost read is asked as though every one of
          # the +crossings+ had.
          #
          # The emitter draws the same line, by how far a load is from the measured end (see
          # NumberTable#reaches?), so these are the loads it reads.
          def loads_read_from_table(size, loads, crossings)
            gone_below = 0
            loads.reverse.take_while do |load|
              reaches = (size - load.pos) - gone_below + (4 * crossings) <= NumberTable::REACH
              gone_below += (load.instructions - 1) * 4 if reaches
              reaches
            end
          end

          # What every frame runs, whatever it measured: the game loop, the routines placed
          # with it (see #beside_frame_routine), and the routine the console interrupts into.
          def every_frame_routines = [FRAME_ROUTINE, *routines_placed_with_frame, IRQ_ROUTINE]

          # What wants a place in the quick memory, given as plain numbers for {QuickMemoryPlan}:
          # what the author insisted on, then what the build would pick, in its order. Each routine
          # one scene alone runs may go in that scene's set (see {SceneQuickMemory}); a save
          # record's routines go with the one scene that asks for its saves, though every pass of
          # the game loop can reach them, since a save is written a piece a pass and finishes
          # wherever it is. What every frame runs is marked, for a split of the scenes is not used where it would leave it out:
          # the game loop, the routine the console interrupts into, and the routine that brings a
          # big map's view along — which goes into its scene's set where its background is a scene's.
          def quick_memory_claims(program, wanted, insisted, sizes, owners, scenes)
            only_scene = ->(name) { (who = owners[name]) && who.size == 1 && scenes.include?(who.first) ? who.first : nil }
            asked = insisted_routines(program, insisted, sizes)
            insisted_claims = asked.map do |name|
              QuickMemoryPlan::Claim.new(name: name, bytes: sizes[name], insisted: insisted_words(name, insisted),
                                         scene: only_scene.call(name) || asking_scene(name, owners, scenes),
                                         calls: @crossing_targets[name], call_charge: @call_charges.fetch(name, 0))
            end
            every_frame = every_frame_routines
            optional = wanted - asked
            # What the plan fills the room with after everything a playing found busy, and after the
            # lists. The game loop and the routines placed with it keep their rank whatever they
            # measured.
            with_frame = [FRAME_ROUTINE, *routines_placed_with_frame]
            filler = @routine_profile ? optional.reject { |name| with_frame.include?(name) || busy_in_playing?(name, sizes) } : []
            optional_claims = optional.each_with_index.map do |name, index|
              # Name each routine the build may pick as it is handed over, in the words an author
              # would use. It is the one place a build names the routines it is deciding between,
              # and that is worth seeing.
              @progress.report_count(index + 1, optional.length, Messages::PlainWords.routine(name))
              busy = !filler.include?(name)
              QuickMemoryPlan::Claim.new(name: name, bytes: sizes[name], scene: only_scene.call(name),
                                         every_frame: every_frame.include?(name), filler: !busy,
                                         scene_work: (scene_work_of(name) if busy),
                                         work: (@routine_profile&.work_of(name) if busy),
                                         calls: @crossing_targets[name], call_charge: @call_charges.fetch(name, 0))
            end
            insisted_claims + optional_claims
          end

          # The routines the author asked for by name. A scene insisted on takes the routines the
          # build made for it (its sprites, its see-through amounts) with it, those it made at all.
          def insisted_routines(program, insisted, sizes)
            named = program.walk.select { |node| node.kind == :func && insisted.include?(node.name) }.map(&:name)
            (named + scene_routines.filter_map { |routine, scene| routine if insisted.include?(scene) && sizes[routine] }).uniq
          end

          # What the author wrote to insist on +name+: a record's word for its save routines, a
          # scene's for the scene and the routines the build made for it, a func's for anything else.
          def insisted_words(name, insisted)
            record = save_record_insisting_on(name, insisted)
            record ? "`save_data :#{record}, fast: true`" : fast_true_snippet(name)
          end

          # What a frame of each scene was measured to spend in +name+, by scene routine: empty for
          # a routine measured in no scene's counts, nil for one never measured.
          def scene_work_of(name)
            return nil unless @routine_profile&.measured?(name)

            @routine_profile.scenes.to_h { |scene, counts| [scene_routine_named(scene), counts.fetch(name, 0)] }
          end

          # The routine that runs the scene a measurement names by the scene's own name.
          def scene_routine_named(scene) = DerivedNames.join(SceneQuickMemory::SCENE_PREFIX, scene)

          # A collection in the quick memory is a claim on it too, weighed by the same rule as the
          # code: a read from the roomy memory waits about six times as long, as a routine left in
          # the cartridge runs slower. Each the author set nothing about is one, named apart from
          # every routine (see #list_claim_name). +collections+ is the lists of each, by
          # collection, +lists+ the room each list holds, and +widths+ the bytes a slot of each is.
          #
          # MEASURED, a collection is weighed by what each scene's frames were measured to save by
          # keeping it, as a routine is by what they spend in it, and not as something every frame
          # needs: in a set per scene that would put every list a frame touches ahead of every
          # routine again, whatever the counts showed.
          def collection_claims(program, collections, lists, widths, measured:)
            touched = Roomy.touched_every_frame(program)
            collections.map do |collection, names|
              QuickMemoryPlan::Claim.new(name: list_claim_name(collection), bytes: names.sum { |name| lists.fetch(name) },
                                         every_frame: !measured && names.any? { |name| touched.include?(name) },
                                         scene_work: (if measured
                                                        @routine_profile.worth_of_lists_by_scene(widths.slice(*names))
                                                                        .transform_keys { |scene| scene_routine_named(scene) }
                                                      end))
            end
          end

          # What keeping each collection in the quick memory was measured to save a frame, by claim
          # name, in instructions a frame; nil where the measurement counted no list, or missed one
          # of these (added since it was taken), so that every collection is weighed one way.
          def measured_worth_of_collections(collections, widths)
            worth = collections.to_h do |collection, names|
              [list_claim_name(collection), @routine_profile&.worth_of_lists(widths.slice(*names))]
            end
            worth if worth.values.all?
          end

          # The collection a list is part of: a pool for each of its columns and the lists it keeps
          # for itself, since a walk of it reads them side by side and they move together or not
          # at all; the list itself for any other.
          def collection_of(name)
            kind, parts = Messages::MadeNames.read(name)
            %i[pool_field pool_part].include?(kind) ? :"pool #{parts[:pool]}" : name
          end

          # Where a collection comes among the claims, after what the author insisted on.
          #
          # MEASURED, by what keeping it saves a frame (+worth+, by claim name, in instructions a
          # frame — see Diagnostics::RoutineProfile#worth_of_lists), against what each routine
          # was measured to run: a collection goes ahead of the first routine worth less than it.
          # The routines keep the order they were ranked in. A routine the measurement never saw
          # counts as worth nothing, as it ranks last among the routines.
          #
          # Not measured (+worth+ nil), one a frame touches goes ahead of the routines the build
          # would pick, and one no frame touches after all of them. What a frame touches is waited
          # on every frame, as the code is, and with nothing to show how often, a busy one keeps the
          # place it always had. One no frame touches is waited on by nobody, and it holds room a
          # routine a frame runs would use.
          #
          # Filler (QuickMemoryPlan::Claim#filler) goes after every other claim, the collections
          # included: it only fills room left over.
          def claims_in_planning_order(claims, worth)
            insisted, rest = claims.partition(&:insisted)
            lists, routines = rest.partition { |claim| list_claim?(claim.name) }
            filler, routines = routines.partition(&:filler)
            return insisted + merge_lists_into_routines(lists, routines, worth) + filler if worth

            touched, untouched = lists.partition(&:every_frame)
            insisted + touched + routines + untouched + filler
          end

          def merge_lists_into_routines(lists, routines, worth)
            # Two worth the same stay in the order given, so every machine builds the same one.
            waiting = lists.each_with_index.sort_by { |claim, at| [-worth.fetch(claim.name), at] }.map(&:first)
            routines.flat_map do |routine|
              ahead = waiting.take_while { |claim| worth.fetch(claim.name) > (@routine_profile.work_of(routine.name) || 0) }
              waiting = waiting.drop(ahead.size)
              ahead + [routine]
            end + waiting
          end

          # A collection's claim is named so no routine can share it: a routine's name is one word.
          LIST_CLAIM_PREFIX = "collection "

          def list_claim_name(collection) = DerivedNames.join(LIST_CLAIM_PREFIX, collection)

          def list_claim?(name) = name.to_s.start_with?(LIST_CLAIM_PREFIX)

          # The routines of +ranked+ the build may keep: not kept out by their author, not
          # holding raw bytes, and measured at all.
          def wanted_by_frame_cost(program, ranked, sizes)
            forbidden = funcs_marked(program, false)
            # A scene the author kept out of the quick memory keeps what the build made for it
            # out with it: its sprites, and its see-through amounts.
            forbidden += scene_routines.filter_map { |routine, scene| routine if forbidden.include?(scene) }
            ranked.reject { |name| forbidden.include?(name) || sizes[name].nil? || !movable?(program, name) }
          end

          # The trees a name stands for: a routine the author wrote, the loop itself for the
          # game loop's body, or every announcement body for the routine those run in.
          def placeable_nodes(program, name)
            case name
            # The first loop only, matching the one #register_frame_routine actually emits.
            when FRAME_ROUTINE then [program.walk.find { |node| node.kind == :loop }].compact
            when IRQ_ROUTINE   then TopOfQuickMemory.interrupt_bodies(program)
            else routines_by_name(program).fetch(name, [])
            end
          end

          # Every routine the program writes, by name, found in one walk of the tree rather than
          # one walk for each name asked about: a big game asks about hundreds of them.
          def routines_by_name(program)
            @routines_by_name = nil unless @routines_by_name_of.equal?(program)
            @routines_by_name_of = program
            @routines_by_name ||= program.walk.select { |node| node.kind == :func }.group_by(&:name)
          end

          # What a frame spends in each routine, dearest first. The cost model already
          # answers this. The game loop's body is in the list too, priced at the whole
          # frame, which is what puts it at the top where it belongs.
          #
          # Dearest FIRST rather than best value for its size, which is the other obvious
          # way to fill a fixed space. Value for size was tried and is worse here, because
          # the one routine that matters is usually also the biggest: it takes a handful
          # of small cheap routines first and then has no room left for the one the game
          # actually spends its time in. Measured on examples/breakout.rb, where value for
          # size moved the game-over screen and left the playing scene behind.
          #
          # That holds for a routine and the game loop's body only where the loop is a small part of the work. A
          # routine that does more work for each byte than the loop goes ahead of it, measured
          # (#ranked_by_measured_density, which weighs every routine by its measured work a byte, the loop included)
          # or not (#frame_among). A frame that mostly skips a big loop body gains nothing from its room, and the
          # frame cost of every example, breakout's among them, was checked not to grow.
          #
          # From a measurement where there is one (#ranked_by_measured_playing), and from the shape
          # of the program where there is not. Nothing here estimates what a routine costs.
          #
          # A measured profile is the right answer and the only one that can be checked: the
          # game was run, and this is what its frames were really spent on. It survives a
          # rebuild because it is keyed by routine name rather than by anything that moves.
          #
          # With no profile there is no honest number to be had, so this does not invent one.
          # It orders by REACHABILITY instead — the frame's own body, then what the frame calls,
          # then what those call — which is a fact about the program rather than a guess about
          # the machine. It gets the common case right (a title screen's routines rank last,
          # because a frame never reaches them) and claims nothing it cannot back.
          def ranked_by_frame_cost(program, sizes, room)
            @progress.step(choosing_phase_name)
            names = placeable_names(program, sizes)
            ranked = if @routine_profile
                       ranked_by_measured_playing(program, names, sizes)
                     else
                       reachable_first(program, names, sizes)
                     end
            beside_frame_routine(ranked, sizes, room)
          end

          # The order of a measured build. First what the playing ran enough of
          # (#busy_in_playing?). Then what no playing reached and the loop's calls lead to, in the
          # order a build with nothing measured takes it. Then what the playing ran and found doing
          # next to nothing for its size, and last what no playing reached and no call from the
          # loop leads to. Every routine is in the list, so room left over is filled: a game that
          # waits at a menu never reaches its busy part, and the playing says nothing about that
          # part.
          #
          # What was not found busy is filler, but for the game loop and the routines placed with
          # it. Filler takes only the room the stack, the lists and the busy routines leave
          # (QuickMemoryPlan::Planner#choose). It costs a longer copy into the quick memory, at
          # power-on and, in a game that holds a set for each scene, at each change to a scene
          # whose set holds some of it.
          def ranked_by_measured_playing(program, names, sizes)
            busy, rest = @routine_profile.order_by_work(names).partition { |name| busy_in_playing?(name, sizes) }
            unreached = reachable_first(program, names, sizes).reject { |name| @routine_profile.measured?(name) }
            ranked_by_measured_density(program, busy, names, sizes) | unreached | rest
          end

          # A measured routine that did enough work to be worth the room, in code a frame does not
          # mostly skip.
          def busy_in_playing?(name, sizes)
            @routine_profile.worth_quick_memory?(name) &&
              @routine_profile.peak_work_of(name) >= sizes[name].to_i * SPARSE_WORK_PER_BYTE
          end

          # A routine a frame ran fewer than one instruction in eight of, an instruction being four
          # bytes. Most of it is code a frame skips, so it saves little for the room it takes. The
          # bar is a share of the routine's own code and not of the game loop's: a loop that waits
          # at a menu runs little of its own code too, and would set a bar too low to catch
          # anything. Each scene's frame is judged by its own count (the busiest one), as the counts
          # added up over scenes are scaled down for a scene with time to spare.
          SPARSE_WORK_PER_BYTE = 1.0 / 32

          # A measured build puts a routine ahead of the game loop when the work a frame was measured to spend in it
          # for each byte is clearly more than the loop's own, by MEASURED_DENSITY_MARGIN. What keeping code in the
          # quick memory saves is the work the code runs, and what it costs is its bytes: a loop that is mostly code
          # a frame never reaches takes room that a counted loop in a routine it calls would use better.
          #
          # Only clearly more. A survey is the passes the game happened to play: a title screen's routines are busy
          # in it, and the loop that will spend the rest of the game is the same work for each byte when it runs. So
          # the loop keeps its place ahead of routines that are about as dense. The routines that go ahead of it are
          # taken the most work a byte first; the rest keep the order they were measured in. A profile that never saw
          # the loop puts it first, as a measurement cannot say what it is worth.
          def ranked_by_measured_density(program, ranked, names, sizes)
            return ranked unless names.include?(FRAME_ROUTINE) && frame_does_work?(program)

            others = ranked - [FRAME_ROUTINE]
            return [FRAME_ROUTINE, *others] unless @routine_profile.measured?(FRAME_ROUTINE)

            bar = measured_work_per_byte(FRAME_ROUTINE, sizes) * MEASURED_DENSITY_MARGIN
            denser, rest = others.partition { |name| measured_work_per_byte(name, sizes) > bar }
            denser = denser.each_with_index.sort_by { |name, index| [-measured_work_per_byte(name, sizes), index] }.map(&:first)
            [*denser, FRAME_ROUTINE, *rest]
          end

          # How many times the work a byte of the game loop a measured routine must do to go ahead of it.
          MEASURED_DENSITY_MARGIN = 2

          def measured_work_per_byte(name, sizes)
            bytes = sizes[name].to_i
            bytes.zero? ? 0.0 : @routine_profile.work_of(name).to_f / bytes
          end

          # Everything that could be moved: the routines somebody wrote, plus the two nobody
          # did — the frame's own body and the routine the console interrupts into — and the routines the build
          # wrote for the frame (the light's rows, a big map's view), which a measured build ranks by their own work.
          def placeable_names(program, sizes)
            named = program.walk.select { |node| node.kind == :func }.map(&:name)
            named << FRAME_ROUTINE if sizes.key?(FRAME_ROUTINE)
            named << IRQ_ROUTINE if sizes.key?(IRQ_ROUTINE)
            named.concat(scene_routines.keys)
            named.concat(routines_placed_with_frame)
            named.uniq.select { |name| sizes[name].to_i.positive? }
          end

          # The routines the build made for a scene — its sprite writer, a see-through layer's
          # amounts — by name, with the scene each works for (the frame's own routine for a
          # see-through layer no one scene owns). Empty until the measuring pass has run.
          def scene_routines = @scene_routines || {}

          # The routines that are the frame's own work, written once and called: the one that
          # brings each big map's view along (see GBA#prepare_map_view_routines), the light's
          # rows and a blit's (BlitRoutines). Empty until the measuring pass has run.
          def routines_placed_with_frame = @routines_placed_with_frame || []

          # The frame's own routines go right after the frame's, whatever they measured.
          #
          # Bringing a big map's view along was written out in the frame's routine, so it was
          # kept in the quick memory whenever the frame was. As a routine of its own it would
          # be weighed by what a frame was measured to spend in it, and that measure is taken
          # with nobody playing: the view stands still, and the routine does a few dozen
          # instructions finding that out. Its real work is on the frames the view moves, and
          # most of all on the frame a whole view is filled, which shows the backdrop over
          # its top rows when the fill runs at the cartridge's speed. So it keeps the place
          # the frame has, as it had when it was part of the frame.
          #
          # Only where the frame can be kept at all. A frame bigger than the whole room runs from
          # the cartridge, and its routines taking room ahead of the ones that do fit would spend
          # the room on code that is only worth keeping beside the frame.
          def beside_frame_routine(ranked, sizes, room)
            own = routines_placed_with_frame.select { |name| sizes[name].to_i.positive? }
            return ranked if own.empty? || !ranked.include?(FRAME_ROUTINE) || sizes[FRAME_ROUTINE] > room

            # One that does more work a byte than the frame (#frame_among) was ranked ahead of it, and stays there.
            behind = own - ranked.take_while { |name| name != FRAME_ROUTINE }
            rest = ranked - behind
            rest.insert(rest.index(FRAME_ROUTINE) + 1, *behind)
          end

          # What the build made for a scene goes right after the scene, when nothing has been
          # measured. The frame calls such a routine on the frames the scene runs, so it is
          # worth what the scene is worth, and nothing in the tree reaches it for the walk below
          # to find.
          def with_scene_routines(order, candidates)
            of_scene = scene_routines.select { |routine, _| candidates.include?(routine) }
                                      .group_by { |_, scene| scene }
            order.flat_map { |name| [name, *of_scene.fetch(name, []).map(&:first)] }
          end

          # The order to try when nothing has been measured. The frame's own body first, since
          # it is the frame; then out along the calls, nearest first, so a routine the frame
          # reaches every pass is preferred to one only a menu can get to.
          #
          # The routine the console interrupts into is placed by a fact about the program too,
          # not by a guess: a background that bends row by row is entered after every line the
          # display draws, 228 times a frame, and is then the busiest thing in the game by a
          # wide margin. Anything else enters it once a frame and it is worth almost nothing,
          # so it goes last.
          def reachable_first(program, names, sizes)
            candidates = names.to_set
            frame_works = candidates.include?(FRAME_ROUTINE) && frame_does_work?(program)
            order = []
            order << IRQ_ROUTINE if candidates.include?(IRQ_ROUTINE) && interrupts_often?(program)

            reached = calls_outward_from(program, frame_body(program), candidates - order.to_set - [FRAME_ROUTINE])
            reached += (routines_placed_with_frame.select { |name| sizes[name].to_i.positive? } - reached)
            reached = frame_among(program, reached, sizes) if frame_works
            with_scene_routines(order_with_frame_first(order, reached), candidates)
          end

          # The frame's own body goes before the routines it calls, as the loop runs every pass, unless some of them
          # do more work for each byte they take. A body that is mostly code a frame never reaches (a long run of
          # tests, each with a few lines behind it) takes room a counted loop in a routine it calls would use better:
          # what keeping code in the quick memory saves is the work the code runs, and what it costs is its bytes.
          # The routines that do more work a byte go first, the most work a byte first and ties in the order they were
          # reached, then the frame's body, then the rest.
          def frame_among(program, reached, sizes)
            frame_density = static_work_per_byte(program, FRAME_ROUTINE, sizes)
            densities = reached.to_h { |name| [name, static_work_per_byte(program, name, sizes)] }
            denser, rest = reached.partition { |name| densities[name] && densities[name] > frame_density }
            [*denser.each_with_index.sort_by { |name, index| [-densities[name], index] }.map(&:first), FRAME_ROUTINE, *rest]
          end

          # The frame's body goes ahead of the routine the console interrupts into when it is first among the
          # routines reached, as it always did; behind them it stays where #frame_among put it.
          def order_with_frame_first(order, reached)
            reached.first == FRAME_ROUTINE ? [FRAME_ROUTINE, *order, *reached.drop(1)] : [*order, *reached]
          end

          # How many turns a counted loop is taken to run when its count is not a number written in the program.
          STATIC_LOOP_TURNS = 8

          # How much of a test's work is counted for each of its arms. A tree has no profile to say which arm runs,
          # and a frame that is idle most of the time runs the arm of a test that rarely passes almost never, so
          # each arm counts for half: a body that is mostly tests with code behind them is worth less a byte than
          # a loop that runs every frame.
          STATIC_ARM_WEIGHT = 0.5

          # How many statements one entry of a sort is worth: reading its number, comparing it with its
          # neighbour's and, where they are out of order, moving it. The sort starts from last frame's order, so a
          # frame where nobody passed anybody does one compare for each entry.
          STATIC_SORT_STATEMENTS_PER_ENTRY = 4

          # The instructions the routine +name+ is estimated to run, for each byte it takes, read off the program:
          # each statement and each part of it counts once, the lines of a counted loop count as many times as the
          # loop turns (STATIC_LOOP_TURNS where the count is not a number written in the program), each arm of a test
          # counts for STATIC_ARM_WEIGHT, and a statement the build writes as a loop of its own counts for the
          # turns of that loop: a sort for its entries. Nil for a routine the program does not hold, such as one the
          # build made with no statement of the program in it. It ranks a routine by the shape of its loops, which
          # is a fact about the program and not a measurement.
          def static_work_per_byte(program, name, sizes)
            return nil if sizes.fetch(name).to_i.zero?

            nodes = placeable_nodes(program, name)
            return generated_routine_work(program, name)&.fdiv(sizes.fetch(name)) if nodes.empty?

            capacities = list_capacities(program)
            nodes.sum { |node| static_work(node, 1, capacities) }.fdiv(sizes.fetch(name))
          end

          # The work a routine the build writes as a loop of its own is estimated to do in a frame,
          # in the statements #static_work counts, and nil where no verb gives it. It is read off
          # the verb that made it (the routine has no lines in the program): a light runs its
          # statement, which works out a row's width, once for every visible row of its table. A
          # light nothing in a frame writes has its rows worked out once and then kept, so it is
          # given none.
          def generated_routine_work(program, name)
            return unless name == Raster::LIGHT_ROWS_ROUTINE

            light = program.walk.find { |node| node.kind == :shade_outside }
            return unless frame_writes_light_shape?(program, light)

            Raster::VISIBLE_LINES * static_work(light, 1, list_capacities(program))
          end

          # Whether anything that runs while the game plays writes a number +light+'s rows are
          # worked out from: the loop, every timer's tick handler (one that waits too), every bent
          # background's block, and what any of those calls. The rows are worked out again only when
          # one of those numbers has changed. Raw instructions can write any of them.
          def frame_writes_light_shape?(program, light)
            handlers = program.walk.select { |node| %i[on_timer scroll_rows].include?(node.kind) }
            routines = IR::LightScenes.routines_of(program)
            run = IR::LightScenes.statements_run_by(routines, [frame_body(program), *handlers], [])
            written = IR::Accesses.names(*run.map(&:own_variables_written))
            written.intersect?(IR::LightScenes.span_vars(light))
          end

          def static_work(node, turns, capacities)
            case node.kind
            when :if
              arm = turns * STATIC_ARM_WEIGHT
              static_work_of_nodes(node.operand_nodes - Array(node.else).flatten, turns, capacities) +
                static_work_of_nodes(Array(node.else).flatten, arm, capacities) +
                static_work_of_nodes(node.children, arm, capacities) + turns
            when :list_sort
              static_work_of_nodes(node.operand_nodes, turns, capacities) +
                (turns * (1 + (capacities.fetch(node.name, 1) * STATIC_SORT_STATEMENTS_PER_ENTRY)))
            else
              inner = node.kind == :repeat ? turns * repeat_turns(node) : turns
              static_work_of_nodes(node.operand_nodes, turns, capacities) +
                static_work_of_nodes(node.children, inner, capacities) + turns
            end
          end

          def static_work_of_nodes(nodes, turns, capacities) = nodes.sum { |node| static_work(node, turns, capacities) }

          # How many entries each list the program declares holds, by name.
          def list_capacities(program)
            @list_capacities = nil unless @list_capacities_of.equal?(program)
            @list_capacities_of = program
            @list_capacities ||= program.walk.select { |node| node.kind == :list_new }.to_h { |node| [node.name, node.capacity] }
          end

          def repeat_turns(node)
            count = node.count
            count.kind == :int ? [count.value.to_i.abs, 1].max : STATIC_LOOP_TURNS
          end

          # Does the console interrupt often enough for that routine to be worth the room? Both
          # answers are facts about the program rather than guesses about the machine, which is
          # what lets this be decided with nothing measured.
          #
          # A background bending row by row, with no copying engine left to feed it, is entered
          # after every line the display draws — 228 times a frame, which makes it the busiest
          # thing in the program. A timer is the other one: `per_second: 4000` lands 67 times a
          # frame. Anything else enters it once a frame and leaves again, and then the room is
          # better spent on almost anything else.
          def interrupts_often?(program)
            # ...and it is a bend the copier cannot feed that does it. Where an engine feeds
            # the rows the display announces nothing at all, and the block runs in the frame
            # with everything else. BendForm answers this for the report already, so the two
            # cannot disagree about it.
            return true if BendForm.kept_interrupt_reason(program)

            program.walk.any? { |node| node.kind == :timer_start && node.hz.to_i >= TICKS_A_FRAME }
          end

          # A timer at least this fast lands once a frame or more. Below it, the routine the
          # console interrupts into is entered for the frame's own sake and hardly ever else.
          TICKS_A_FRAME = 60

          # Does the frame's own body do anything? A game loop that only waits for the screen
          # is the case, and it is worth catching: every frame of it is the console asleep, so
          # moving the body buys nothing and costs the room and a longer call at every site.
          # It is the job WORTH_MOVING did for the estimate, asked of the program rather than
          # of a price.
          #
          # A bending background counts even though the loop looks empty, and so does a light,
          # whose circle is worked out the same way. Where the program
          # waits for frames, a bend's block is worked out in the frame, into a table — so the
          # frame is doing 160 rows of the author's own arithmetic that the loop's statements
          # know nothing about. Miss that and the busiest thing in such a program is left in
          # the cartridge.
          NO_WORK_KINDS = %i[loop wait_vblank].freeze

          def frame_does_work?(program)
            body = frame_body(program) or return false
            return true unless BendForm.row_feeds(program).empty?

            body.walk.any? { |node| !NO_WORK_KINDS.include?(node.kind) }
          end

          # Walk out along the calls from the code a frame runs, taking each routine with
          # everything it goes on to call before moving to the next.
          #
          # Depth first, and that is the whole of this rule's judgement. Level by level looks
          # more sensible and is worse, because of scenes: a scene dispatch puts every scene one
          # call from the frame, so all of them — the title, the game-over screen, the one
          # being played — rank ahead of anything a scene itself calls. The room then goes to
          # screens that are not on, and the routines doing the work are left in the cartridge.
          # Measured on examples/snake_buffered.rb, where level-by-level kept three scenes and
          # dropped `draw_all`, which is what that game spends its frame in.
          #
          # Taken depth first, a scene is followed immediately by what it uses, which matches
          # the one thing that is certainly true of a dispatch: only one of those scenes runs
          # on any frame.
          #
          # A routine a frame cannot reach is left off the list entirely rather than put at the
          # end of it. Moving one would cost nothing in speed — the room is empty otherwise —
          # but every call that then crosses between the two memories grows, so a title
          # screen's helpers would be paid for in cartridge size and never earn it back.
          def calls_outward_from(program, root, candidates)
            bodies = program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
            found = []
            visit = lambda do |node|
              callees_of(node).each do |name|
                next if found.include?(name) || !candidates.include?(name)

                found << name
                body = bodies[name] and visit.call(body)
              end
            end
            visit.call(root) if root
            found
          end

          # The routines one body reaches: the ones it calls outright, the scenes a dispatch
          # can land on, and every routine a call picked by number can. A scene is a routine
          # and a scene dispatch is how a game reaches the one it is playing, so leaving those out
          # would miss the most important routine in most games — the playing scene.
          def callees_of(node)
            node.walk.flat_map(&:callees)
          end

          def frame_body(program) = program.walk.find { |node| node.kind == :loop }

          # What the author wrote to insist on +name+: a scene's own word for the scene and for
          # the routines the build made for it, a func's for anything else.
          def fast_true_snippet(name)
            scene = scene_routines.fetch(name, name).to_s
            return "`func :#{name}, fast: true`" unless scene.start_with?("_scene_")

            "`scene :#{scene.delete_prefix('_scene_')}, fast: true`"
          end

          # The record whose word put a save routine here, by the name the game gave it, or nil
          # for a routine that is not a save routine: an author writes `fast: true` on a
          # record, never on one of the routines the record is built into, so the record is
          # what a message has to name. A record's own routine names which record it is. A
          # routine of the queue is shared by the records and is here because one of them
          # insisted (see Builder::SaveRecords#fast_for_queue), so it names the first of
          # those among +insisted+.
          def save_record_insisting_on(name, insisted)
            kind, parts = Messages::MadeNames.read(name)
            return parts[:record] if kind == :save_record
            return nil unless kind == :save_jobs

            insisted.filter_map do |other|
              other_kind, other_parts = Messages::MadeNames.read(other)
              other_parts[:record] if other_kind == :save_record
            end.first
          end

          # A routine holding raw pre-assembled bytes stays where it is, whatever anyone
          # asked for. The framework cannot see inside those bytes, and code that is moved
          # has to be built entirely from instructions that do not care where they run —
          # which is a promise it can make about its own output and not about someone
          # else's.
          def movable?(program, name)
            placeable_nodes(program, name).none? { |node| node.walk.any? { |c| c.kind == :raw } }
          end
        end
      end
    end
  end
end
