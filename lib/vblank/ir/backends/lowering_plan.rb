# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # What a cartridge lowering does not make yet, as opposed to what its console cannot do at
      # all: a part of the build still to be written. A lowering's own error for that includes this,
      # and names the +part+ that is missing ("the picture"), so a test run can skip on it and count
      # its skips by part (Testing::CartridgeCheckedPlayer), whichever console's lowering raised it.
      module NotMadeYet
        attr_reader :part

        def initialize(message, part:)
          super(message)
          @part = part
        end
      end

      # What a cartridge lowering works out from a program before it writes one instruction. The Color
      # and Super Nintendo lowerings (GBC::Lowering, SNES::Lowering) each turn a program into machine
      # code for a processor of their own, and both first have to answer the same questions about it:
      # which routines a run can reach and which statements, the number each timer and scene is
      # known by, which tables a run reads and how narrow each can be kept, what a sum written out
      # in numbers comes to, and whether the program asks for something the console cannot do at
      # all. None of those answers depends on the processor, so they are worked out here, once, and
      # read by both; a lowering keeps only what is its own — the instructions, and where its
      # console keeps things.
      #
      # Answered twice, the two copies drifted apart: one counted the routines a bend's steps call
      # and the other did not, one worked out a table read at a fixed index and the other read it
      # as the game ran, and each refused a game's faults in its own order. Kept here, a fix lands on
      # every console at once.
      class LoweringPlan
        # How a table keeps its entries, by the width the game declared and whether they are
        # signed: bytes an entry, and the range that holds. Any other table keeps whole words.
        TABLE_WIDTHS = Ractor.make_shareable({ [:byte, true] => [1, -128..127], [:byte, false] => [1, 0..255],
                                               [:half, true] => [2, -32_768..32_767], [:half, false] => [2, 0..65_535] })

        # How many bytes a slot of a list takes, by the width it was declared with.
        SLOT_BYTES = Ractor.make_shareable({ byte: 1, half: 2, word: 4, nil => 4 })

        # What a sum or a comparison of numbers written in the program comes to, worked out while the
        # cartridge is built rather than as it runs: IR::Int32's own answer, which every runtime's is.
        FOLDED = Ractor.make_shareable({
                                         :+ => ->(a, b) { Int32.add(a, b) }, :- => ->(a, b) { Int32.sub(a, b) },
                                         :* => ->(a, b) { Int32.mul(a, b) }, :/ => ->(a, b) { Int32.div(a, b) },
                                         :% => ->(a, b) { Int32.mod(a, b) }, :& => ->(a, b) { Int32.bit_and(a, b) },
                                         :| => ->(a, b) { Int32.bit_or(a, b) }, :^ => ->(a, b) { Int32.bit_xor(a, b) },
                                         :<< => ->(a, b) { Int32.shift_left(a, b) },
                                         :>> => ->(a, b) { Int32.shift_right(a, b) },
                                         :< => ->(a, b) { Int32.cmp(a, b).negative? ? 1 : 0 },
                                         :<= => ->(a, b) { Int32.cmp(a, b) <= 0 ? 1 : 0 },
                                         :> => ->(a, b) { Int32.cmp(a, b).positive? ? 1 : 0 },
                                         :>= => ->(a, b) { Int32.cmp(a, b) >= 0 ? 1 : 0 },
                                         :== => ->(a, b) { Int32.cmp(a, b).zero? ? 1 : 0 },
                                         :!= => ->(a, b) { Int32.cmp(a, b).zero? ? 0 : 1 },
                                         and: ->(a, b) { !Int32.wrap(a).zero? && !Int32.wrap(b).zero? ? 1 : 0 },
                                         or: ->(a, b) { !Int32.wrap(a).zero? || !Int32.wrap(b).zero? ? 1 : 0 }
                                       })

        # Reference#exec_table_get: a table index out of range made safe. A table whose length is a
        # power of two wraps it (what an angle wants), any other holds it to the ends.
        def self.index_wraps?(count) = count.positive? && count.nobits?(count - 1)

        # ...as the sum a lowering works out before it reads the entry at +index+ (a value node).
        def self.index_kept_in_range(index, count)
          return Build.binop(:&, index, Build.int(count - 1)) if index_wraps?(count)

          Build.clamped(index, Build.int(0), Build.int(count - 1))
        end

        # Reference#exec_load_sprite_tiles: a load (Nodes::LoadSpriteTiles) is made only where each of
        # its two numbers is from 0 to the most it can be, so the run stays inside the table and the
        # set. Each pair is [the number, the most], for a lowering that has worked each out once; and
        # none at all for a load that can never fit (more tiles than the table or the set holds).
        # +table_bytes+ is how many bytes the table holds, +set_count+ how many tiles the set holds.
        def self.sprite_tile_load_bounds(node, table_bytes:, set_count:)
          tiles = table_bytes / Nodes::LoadSpriteTiles::TILE_BYTES
          return nil if tiles < node.count || set_count < node.count

          [[node.at, tiles - node.count], [node.to, set_count - node.count]]
        end

        # The console the cartridge is for (a Console::Description), whose answers and frame order
        # the plan follows.
        attr_reader :console

        # The program's routines by name; what each timer does when it ticks, by the timer, wherever
        # that is written; and the number each timer is known by, in the order the program first
        # names them.
        attr_reader :funcs, :tick_handlers, :timers

        # The routines a run can reach, by name, and every statement a run can reach.
        attr_reader :called, :reachable

        # The lists the program declares, by name: a list is there, empty, from power-on wherever it
        # is declared (the interpreter gathers them before running), so its storage is the first
        # declaration's, made room for the most items any declaration holds (#most_list_capacity).
        # And every table, by name.
        attr_reader :declared_lists, :tables

        # What each scene hands the next across a change of screen (SceneHandover), and the number
        # each scene is known by, in the order the program first dispatches to them.
        attr_reader :handover, :scenes

        # The game's row-by-row bends, which each is and what can be told of its block (RowBends).
        attr_reader :row_bends

        # The plan of +program+ for +console+, made once for a written program (Node#cached): each
        # pass of a build lowers the same program and reads the same plan.
        def self.of(program, console:, error:, leaves_tests_out: false)
          program.cached([:lowering_plan, console, error, leaves_tests_out]) do
            new(program, console: console, error: error, leaves_tests_out: leaves_tests_out)
          end
        end

        # +error+ is the lowering's own error class, which every refusal here raises.
        # +leaves_tests_out+ is a lowering that writes nothing for a test that can never hold, so
        # the ranges take no write from under one (NumberRanges#never_holds?).
        def initialize(program, console:, error:, leaves_tests_out: false)
          @program = program
          @leaves_tests_out = leaves_tests_out
          @console = console
          @error = error
          @funcs = program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
          @tick_handlers = Nodes::OnTimer.of(program)
          @timers = program.walk.filter_map do |node|
            case node.kind
            when :timer_start, :timer_stop, :timer_ticks then node.name
            when :on_timer then node.timer
            end
          end.uniq.each_with_index.to_h
          # A bend's steps run at every frame boundary, wherever it is declared, so a routine they
          # call is reached as a timer's handler's is. Only the bends that are worked out (RowBends):
          # one replaced by a later bend of the same background is never asked.
          @row_bends = RowBends.of(program)
          @bend_roots = @row_bends.nodes
          @called = Reach.routines(program, also: @tick_handlers.values + @bend_roots)
          @reachable = Reach.running(program, bends: @bend_roots)
          @declared_lists = @reachable.reverse.select { |node| node.kind == :list_new }.to_h { |node| [node.name, node] }
          @tables = program.walk.select { |node| node.kind == :table }.to_h { |node| [node.name, node] }
          @handover = SceneHandover.of(program)
          @scenes = program.walk.select { |node| node.kind == :case }.flat_map { |node| node.clauses.map(&:last) }
                           .uniq.each_with_index.to_h
          @stop_numbers = Nodes::Stop.numbers(program)
        end

        # The number a cartridge's fault keeps for the stop +node+ that stopped it, which its reader
        # turns back into the message (CartridgeFaults::STOPPED, Nodes::Stop.words).
        def stop_number(node) = @stop_numbers.fetch(node.message)

        # A routine of the game's, as the author names it: a scene as one.
        def routine_said(name) = @scenes.key?(name) ? "scene #{name.inspect}" : name.to_s

        # The one scene whose sprites alone show the picture +name+, or nil where sprites of two
        # scenes show it, or one declared in no scene. A sprite declared in a scene shows only while
        # that scene is up, so a picture only one scene's sprites show is wanted in video memory only
        # then, and a console short of room keeps it there only then (SNES::Art's scene tiles,
        # Genesis::Art's).
        def scene_showing_picture(name)
          @objects_by_name ||= @program.walk.select { |node| node.kind == :object }.to_h { |node| [node.name, node] }
          scenes = @objects_by_name.values.select { |obj| obj.poses.include?(name) }.map(&:scene).uniq
          scenes.first if scenes.one?
        end

        # The tables a run reads, by an entry or by copying a run of them into a list.
        def tables_read
          @tables_read ||= begin
            read = @reachable.filter_map do |node|
              case node.kind
              when :table_get then node.name
              when :list_copy then node.table
              end
            end
            @tables.values.select { |table| read.include?(table.name) }
          end
        end

        # How +table+ keeps its entries — [bytes an entry, whether signed] — as the cartridge keeps
        # it: at the width the game declared when every entry fits it, and whole words otherwise.
        # Reading an entry widens it back to a whole number either way. Worked out once a table, since
        # a lowering asks at every read of it.
        def table_keeping(table)
          (@table_keepings ||= {})[table.object_id] ||= begin
            signed = table.signed ? true : false
            bytes, range = TABLE_WIDTHS[[table.width, signed]]
            bytes && table.values.all? { |entry| range.cover?(Int32.wrap(entry)) } ? [bytes, signed] : [4, true]
          end
        end

        # The number +node+ comes to when everything in it is written in the program, or nil.
        def folded(node)
          case node
          when Integer then Int32.wrap(node)
          when Node then folded_node(node)
          end
        end

        # Sorts a cartridge lowering may keep its own way, by the name of the list each sorts: a draw
        # order's (Builder::DrawOrder#order_sort_nodes). Each sorts a list made empty and filled by one
        # loop pushing its places in order as the game starts, so the order starts as declared, by a
        # list of whole words made full and written only at places written in the program, every one
        # of them; and nothing else in the program names either list. Both are the framework's own,
        # which nothing compares with the interpreter's, so a lowering that keeps the order in tables
        # of its own (SNES::Lowering#emit_keyed_sort, Genesis::Lowering#emit_keyed_sort) answers for
        # what is drawn from it and nothing else. The Color sorts the list itself, its places written
        # out one by one (GBC::Lowering::KeyedSort).
        def sorts_kept_apart
          @sorts_kept_apart ||= begin
            uses = list_uses
            @reachable.select { |node| node.kind == :list_sort && sort_kept_apart?(node, uses) }.to_h { |node| [node.name, node] }
          end
        end

        # Which shape each `repeat` of the program can take (LoopForm).
        def loop_form
          @loop_form ||= LoopForm.new(@program, apart_in: routines_reentered_at_frame_boundary.map { |name| @funcs.fetch(name) } +
                                                          tick_handlers_waiting.values) { |statements| statements_wait?(statements) }
        end

        # The tick handlers that can wait, by their timer's name. A handler runs at the frame boundary, so one
        # that waits, itself or in a routine it calls, runs again inside its own wait, and the interpreter
        # keeps each run's loop counts and ticks still to answer to itself (Reference#accrue_timer). A cartridge
        # keeps them at fixed places, so it keeps them apart and puts them back as it does a routine's
        # (#routines_reentered_at_frame_boundary).
        def tick_handlers_waiting
          @tick_handlers_waiting ||= @tick_handlers.select { |_, handler| statements_wait?(Reach.statements_under(handler)) }
        end

        # Whether the build keeps the number of the last pass a reader of the running cartridge compares (each
        # runtime's Frame::LAST_PASS). It otherwise marks the last pass as it reads it (Frame::LAST_PASS_TAKEN), and the
        # boundary after it moves nothing on, as the interpreter's run stops there (Reference#advance_frame).
        # A tick handler that waits ends a pass inside the boundary it runs at, so the pass the game loop
        # ended and the handler's own end in one frame, and the reader sees neither: the boundary past the
        # last pass would move the timers on before it could be marked. With the number written ahead, the
        # runtime itself finds that boundary.
        def keeps_last_pass_number? = tick_handlers_waiting.any?

        # The routines a frame boundary can call while a call of them is still going, by name. What a timer
        # does as it ticks, and a bend's steps, run at the frame boundary, which can be inside a routine's
        # own wait, or inside a routine it called that waits. A routine they call that can be waiting
        # there runs again from its start while the call that waits is part way through, and the
        # interpreter keeps each call's own numbers (a loop's count, the scene a `case` read) to itself
        # (Reference#exec_repeat, #exec_case). A cartridge keeps them at fixed places, which the second
        # call writes over: so it keeps them apart from the game's variables and puts them back after the
        # boundary's routines have run.
        def routines_reentered_at_frame_boundary
          @routines_reentered_at_frame_boundary ||=
            Reach.routines_called_from(@program, @tick_handlers.values + @bend_roots).select { |name| waits?(name) }
        end

        # Whether a lowering that works the bends out at each wait makes them one routine, which every wait
        # calls, rather than code in place at each wait: when a bend's steps call a routine that can be
        # waiting at that boundary (#routines_reentered_at_frame_boundary). The numbers such a call puts
        # back around the steps are known only once every routine is made, after the waits made in place.
        # Any other game keeps its bends in place.
        def bends_in_own_routine?
          return @bends_in_own_routine unless @bends_in_own_routine.nil?

          called = Reach.routines_called_from(@program, @bend_roots)
          @bends_in_own_routine = called.intersect?(routines_reentered_at_frame_boundary)
        end

        # The statements a frame boundary can come inside: a wait, and a game loop, whose every pass ends in
        # one. The interpreter ends a frame only in #exec_wait_vblank.
        FRAME_ENDING_KINDS = %i[wait_vblank loop].freeze

        # Whether the routine +name+ can reach a frame boundary of the game's own: a wait, or a game loop,
        # in it or in a routine it calls. A routine is taken as not waiting while its own calls are asked
        # about, so one that calls itself, which never waits (IR::SelfCalls), ends.
        def waits?(name)
          (@waits ||= {}).fetch(name) do
            @waits[name] = false
            @waits[name] = statements_wait?(Reach.statements_under(@funcs.fetch(name)))
          end
        end

        # Whether +statements+ reach a frame boundary of the game's own, among them or in a routine they call.
        def statements_wait?(statements)
          statements.any? { |node| FRAME_ENDING_KINDS.include?(node.kind) } ||
            Reach.routines_named(statements).uniq.any? { |called| @funcs.key?(called) && waits?(called) }
        end

        # Whether a thing of +pool+ can be on its chain while it is not live, so a walk of it must
        # test each thing it passes (DSL::Pool#each). A thing removed outside a walk is taken out of
        # the chain at once; one removed during a walk stays in it, dead, on the pool's retired list
        # until the walks end (DSL::Pool#removal_routine). So the only way to a dead thing on the
        # chain is a push onto the retired list, and that is reached only by a removal made while a
        # walk of the pool runs: in a walk's body, in a routine it calls, or in what a timer's tick
        # or a bend runs, which can come in the middle of one. Where none of those removes a thing of
        # the pool, every thing on its chain is live.
        def dead_on_chain?(pool) = written_during_walks?(pool, DSL::Pool.retired_list(pool))

        # The body of a pool's walk, +repeat+ (IR::WalkShape), for a lowering stepping the walk its
        # own way: the statements after the walk's steps, without the test of whether the thing is
        # live where every thing on the pool's chain is (#dead_on_chain?), so only the statements
        # the test held. The test reads a byte and compares it each turn; the console's own games
        # walk a chain that holds only live things and test nothing.
        def walk_body(repeat)
          walk = repeat.pool_walk
          body = repeat.children.drop(walk.step_statements).take(repeat.children.length - walk.step_statements - walk.added_steps)
          return body unless body.length == 1 && live_test?(body.first, walk) && !dead_on_chain?(walk.pool)

          body.first.children
        end

        # Whether +node+ is a walk's `if` on the thing at +walk+'s slot being live, with no else.
        def live_test?(node, walk)
          cond = node.cond if node.kind == :if
          return false unless cond.is_a?(Node) && node.else.nil? && cond.kind == :binop && cond.op == :== && folded(cond.rhs) == 1

          read = cond.lhs
          read.is_a?(Node) && read.kind == :list_get && read.name == DSL::Pool.active_list(walk.pool) &&
            read.index.is_a?(Node) && read.index.kind == :var_ref && read.index.name == walk.at
        end

        # WHETHER +pool+'S chain can change while a walk of it runs. A walk stops after the thing
        # that was last when it began (DSL::Pool#each), because a thing spawned during it is added
        # after that one. The chain is changed only by the pool's routines that write its links:
        # adding a spawn at the end, and taking a thing out, which outside a walk is at once and
        # during one waits until the walks end. Where no walk can reach a write of the links, the
        # last thing's link is NONE all through the walk, as the chain's end always is, so a walk
        # can stop on that link alone.
        def chain_changed_during_walks?(pool)
          written_during_walks?(pool, DSL::Pool.next_list(pool)) || written_during_walks?(pool, DSL::Pool.prev_list(pool))
        end

        # Whether a routine that statements +body+ call, or any it calls in turn, reads the variable +name+.
        def routine_reads_variable?(body, name)
          nodes_of_called_routines(body).any? { |node| node.kind == :var_ref && node.name == name }
        end

        # Every node of the routines that statements +body+ call, and of those they call in turn.
        def nodes_of_called_routines(body)
          queue = Reach.routines_named(body.flat_map { |child| child.walk.to_a })
          nodes_by_routine = {}
          until queue.empty?
            routine = queue.shift
            next if nodes_by_routine.key?(routine) || !@funcs.key?(routine)

            nodes_by_routine[routine] = @funcs.fetch(routine).walk.to_a
            queue.concat(Reach.routines_named(nodes_by_routine[routine]))
          end
          nodes_by_routine.values.flatten(1)
        end

        # Whether the walk +walk+ (IR::WalkShape) stops at the thing that was last when it began, where a lowering steps
        # it its own way: the chain can change during walks of its pool, and the walk is not one that reaches what the
        # body adds, which goes on to the chain's end.
        def walk_stops_at_last?(walk) = !walk.reaches_added? && chain_changed_during_walks?(walk.pool)

        # Whether a statement that can run while a walk of +pool+ runs writes the list +list+.
        def written_during_walks?(pool, list)
          statements_during_walks(pool).any? { |node| !LIST_READS.include?(node.kind) && node.attrs.values.flatten.include?(list) }
        end

        # The steps that name a list and only read it.
        LIST_READS = %i[list_get list_len].freeze

        # The statements that can run while a walk of +pool+ RUNS: a walk's body, the routines it
        # calls, and what a timer's tick or a bend runs, which can come in the middle of one. The
        # pool's own routines test whether a walk of it is in progress before they change its chain
        # (DSL::Pool#not_walking): what they do only when none is, is left out, since a walk is.
        def statements_during_walks(pool)
          (@statements_during_walks ||= {}).fetch(pool) do
            walking = DSL::Pool.part_name(pool, :walking)
            walks = @reachable.select { |node| node.kind == :repeat && node.pool_walk&.pool.to_s == pool.to_s }
            found = []
            routines = []
            waiting = walks + @tick_handlers.values + @bend_roots
            until waiting.empty?
              before = found.length
              statements_while_walking(waiting.shift, walking, found)
              Reach.routines_named(found.drop(before)).each do |name|
                next if routines.include?(name) || !@funcs.key?(name)

                routines << name
                waiting << @funcs.fetch(name)
              end
            end
            @statements_during_walks[pool] = found
          end
        end

        # The statements under +root+ added to +found+, as Reach.statements_under finds them, but for
        # what an `if` does only while no walk is in progress (+walking+ nought).
        def statements_while_walking(root, walking, found)
          found << root
          nodes = root.children + root.operand_nodes
          nodes = [root.cond, root.else].compact if root.kind == :if && only_when_not_walking?(root.cond, walking)
          nodes.each do |node|
            case node.kind
            when :func then next
            when :scroll_rows, :on_timer then found << node
            else statements_while_walking(node, walking, found)
            end
          end
        end

        # Whether +cond+ holds only while the count of walks +walking+ is nought: that test, or one
        # side of an `and`.
        def only_when_not_walking?(cond, walking)
          return false unless cond.is_a?(Node) && cond.kind == :binop

          if cond.op == :and
            only_when_not_walking?(cond.lhs, walking) || only_when_not_walking?(cond.rhs, walking)
          else
            cond.op == :== && cond.lhs.is_a?(Node) && cond.lhs.kind == :var_ref && cond.lhs.name == walking &&
              folded(cond.rhs) == 0
          end
        end

        # What range each number of the program stays in (NumberRanges), for a lowering that works a
        # small one at a narrower width. A game loop's own numbers (IR::Frames::ConsoleLoop) are
        # written by statements the program does not hold, so nothing is proven of them.
        # How often a run names each variable, weighted by the loops around it (VariableUse), for a
        # lowering that keeps the busiest where its processor reaches them quickest.
        def variable_use = @variable_use ||= VariableUse.new(@program)

        def number_ranges
          @number_ranges ||= NumberRanges.new(@program, also_whole: game_loops.flat_map { |node| console_loop(node).variables },
                                                        leaves_tests_out: @leaves_tests_out)
        end

        # Every game loop of the program.
        def game_loops = @game_loops ||= @program.walk.select { |node| node.kind == :loop }

        # +node+'s statements in the console's order (IR::Frames.loop_in_console_order): on a console
        # that sends its sprites and scroll from a copy as the wait ends, the frame's are placed
        # before its wait; on another, as written.
        def console_loop(node)
          (@console_loops ||= {})[node.object_id] ||= Frames.console_order_of(node, @console)
        end

        # Every name read after the lines that name it: by what a game loop places at the end of a
        # pass, its pass-end statements too, and by what stands (IR::LaterReads). A lowering that
        # shares a place between numbers needed for a moment (IR::ScratchSlots) keeps each apart.
        def names_read_at_pass_end
          @names_read_at_pass_end ||= begin
            writes = game_loops.map { |loop_node| console_loop(loop_node) }
                               .flat_map { |console| console.placed + console.pass_end }
            nodes = writes.flat_map { |write| write.walk.to_a }
            nodes.flat_map { |node| UnneededCopies.names_in(node) }.to_set | LaterReads.of(@program)
          end
        end

        # The declared background a change to one by +node+'s name means, written in +scene+'s routine (nil
        # outside every scene's): SceneHandover#background_named, raising the lowering's own error for a name
        # nothing declares.
        def background_named(node, scene:) = @handover.background_named(node, scene: scene, error: @error)

        # A stack a lowering's layers cannot show: a scene's own background behind one every screen shows
        # (SceneHandover#own_scenery_behind_shared?), where the lowering keeps a scene's own scenery in the
        # layers in front of the shared. Refused with +not_made_yet+ (an error that includes
        # Backends::NotMadeYet) naming +part+; the block picks the backgrounds the lowering stacks in its
        # layers, as SceneHandover's does.
        def refuse_unmade_stacking!(not_made_yet, part:, &stacked)
          return unless @scenes.each_key.any? { |scene| @handover.own_scenery_behind_shared?(scene, &stacked) }

          raise not_made_yet.new(
            "This game puts a scene's own background in a layer behind a background that every screen shows. The " \
            "#{@console.title} build does not make that yet. To fix this, build the game for the Game Boy Advance " \
            "alone for now (`consoles: %i[gba]`).", part: part
          )
        end

        # The refusals every cartridge lowering makes, in one order, before it makes anything; a
        # console's own refusals come after these. Written in each lowering they drifted, and one game
        # with two faults was refused for a different one by each console. The order:
        #
        # 1. a file handed to the game as it starts, which no cartridge is (refuse_start_file_on_cartridge!);
        # 2. a step only the Advance has (#refuse_hardware_only_kinds!);
        # 3. what this lowering does not make yet (#refuse_kinds_not_made_yet!, and a background that
        #    follows several lists of colours where +makes_followed_lists+ is false): a refusal a test
        #    run skips on, so it comes before the faults below, which fail (a console's own parts not
        #    made yet are refused after all of these, by its lowering);
        # 4. what the console cannot do at all (#refuse_what_console_lacks!), the words the game's own
        #    build has already refused it in, since the build's checks run before any lowering;
        # 5. a routine that calls itself in a program that does not save its numbers
        #    (#refuse_routines_that_call_themselves!), which no game is.
        #
        # +not_lowered_yet+ is the lowering's table of kinds by part, and +not_made_yet+ its error for
        # one (an error that includes Backends::NotMadeYet). +parts_refused_by_lowering+ are
        # parts of a verb, each as [verb, part] (Console::Answers::PARTS), that the lowering refuses
        # itself after this as not made yet, so step 4 leaves them to it.
        def refuse_unbuildable!(not_lowered_yet:, not_made_yet:, makes_followed_lists: true, makes_poses_of_banks: false,
                                makes_sprites_under_solid: true, makes_recolored_solid: true,
                                makes_solid_cells_in_front: true, parts_refused_by_lowering: [])
          Backends.refuse_start_file_on_cartridge!(@program, @console, @error)
          refuse_hardware_only_kinds!
          refuse_kinds_not_made_yet!(not_lowered_yet, not_made_yet)
          refuse_unmade_followed_lists!(not_made_yet) unless makes_followed_lists
          refuse_unmade_poses_of_banks!(not_made_yet) unless makes_poses_of_banks
          refuse_unmade_sprites_under_solid!(not_made_yet) unless makes_sprites_under_solid
          refuse_unmade_recolored_solid!(not_made_yet) unless makes_recolored_solid
          refuse_unmade_solid_cells_in_front!(not_made_yet) unless makes_solid_cells_in_front
          refuse_what_console_lacks!(parts_refused_by_lowering)
          refuse_routines_that_call_themselves!
        end

        # A step a run can reach that only means something on the Advance, refused by name. A step in
        # a routine nothing calls never runs, and is not refused.
        def refuse_hardware_only_kinds!
          hardware = @reachable.map(&:kind).uniq.select { |kind| Portability.hardware_only?(kind) }
          return if hardware.empty?

          raise @error, "This game uses #{hardware.map(&:inspect).join(', ')}, which only means something on the " \
                        "Game Boy Advance. The #{@console.title} build cannot make it. To fix this, build the game " \
                        "for the Game Boy Advance alone."
        end

        # What a run can reach that the lowering does not make yet, refused naming the part it is
        # in: +not_lowered_yet+ is the lowering's table of kinds by part, and +not_made_yet+ its
        # error for it (one that includes Backends::NotMadeYet), which a test run skips on.
        def refuse_kinds_not_made_yet!(not_lowered_yet, not_made_yet)
          kinds = @reachable.map(&:kind).uniq
          missing = not_lowered_yet.select { |_, listed| listed.intersect?(kinds) }
          return if missing.empty?

          uses = missing.values.flatten & kinds
          raise not_made_yet.new(
            "This game uses #{uses.map(&:inspect).join(', ')}, part of #{missing.keys.join(' and ')}. The " \
            "#{@console.title} build does not make that yet. To fix this, build the game for the Game Boy " \
            "Advance alone for now (`consoles: %i[gba]`).", part: missing.keys.join(" and ")
          )
        end

        # A background that follows several lists of colours the game changes (Nodes::Background
        # #follows_each) keeps no sets and no write of its own: each list's write changes the tiles
        # drawn from it. How that is done is each console's own (a Genesis draws those tiles from
        # the list's own palette), so a lowering that does not make it yet refuses it here, with
        # +not_made_yet+, before it draws the background in its declared colours for good.
        def refuse_unmade_followed_lists!(not_made_yet)
          background = @program.walk.find { |node| node.kind == :background && node.follows_several? } or return

          raise not_made_yet.new(
            "The background #{background.name.inspect} draws with #{background.lists_followed.length} lists of colors that " \
            "the game changes with `recolor`. The #{@console.title} build does not make that yet. To fix this, tell the " \
            "background to draw with one of those lists only.", part: "a background that follows several lists of colours"
          )
        end

        # A background that shows its first colour (Nodes::Background#first_color_solid) shows a
        # sprite behind it wherever it has place 0, as on a Game Boy Color, where a sprite behind a
        # background shows over its colour 0 (Pan Docs, "Tile Maps", "BG-to-OBJ Priority"). A build
        # that keeps that colour in another place of the palette hides the sprite, so it refuses the
        # game with +not_made_yet+.
        def refuse_unmade_sprites_under_solid!(not_made_yet)
          return if Console::Answers.refusal_lifted?(:background, :solid_first_color_behind_sprite)

          hidden = IR::Stacking.screenfuls(@program).any? do |screenful|
            solid = screenful.scenery.select(&:first_color_solid)
            !solid.empty? && IR::Stacking.scenery_over_objects?(screenful.depths, scenery: solid, objects: screenful.objects)
          end
          return unless hidden

          raise not_made_yet.new(
            "This game puts a sprite behind a background that shows its first colour (`first_color_solid: true`). " \
            "The #{@console.title} build does not make that yet. To fix this, take the sprite out from behind " \
            "that background, or take away `first_color_solid: true`.", part: "a sprite behind a background that keeps its first colour"
          )
        end

        # A background that shows its first colour with cells in front of the sprites shows a sprite
        # under such a cell at place 0, as a Game Boy Color does. A build that keeps that colour in
        # another place of the palette draws the cell's place 0 solid over the sprite. It draws such
        # a cell by a place in the console's order that is over the other backgrounds too, so
        # place 0 also covers a background in front. It refuses a game with both and a sprite that
        # is not `in_front:`, or a background in front, with +not_made_yet+.
        def refuse_unmade_solid_cells_in_front!(not_made_yet)
          return if Console::Answers.refusal_lifted?(:background, :solid_first_color_in_front)

          covered = IR::Stacking.screenfuls(@program).any? do |screenful|
            behind = screenful.scenery.index { |bg| bg.first_color_solid && bg.cells_in_front? }
            next false unless behind

            screenful.objects.any? { |obj| !obj.in_front } ||
              screenful.scenery.drop(behind + 1).any? { |bg| !bg.bar? } # a status bar is over by its rows
          end
          return unless covered

          raise not_made_yet.new(
            "This game has a background with both `first_color_solid: true` and `cells_in_front: true`, " \
            "and a sprite or another background in front of it. The #{@console.title} build does not make " \
            "that yet. To fix this, take away one of the two settings of the background.",
            part: "a background that keeps its first colour and has cells in front"
          )
        end

        # A background that shows its first colour and whose colours the game changes (`recolor`,
        # `draw_with`): a build that writes each new list with colour 0 see-through loses that
        # colour, so it refuses the game with +not_made_yet+.
        def refuse_unmade_recolored_solid!(not_made_yet)
          return if Console::Answers.refusal_lifted?(:background, :solid_first_color_recolored)

          background = @program.walk.find do |node|
            node.kind == :background && node.first_color_solid && (!Array(node.recolors).empty? || node.follows_several?)
          end
          return unless background

          raise not_made_yet.new(
            "This game changes the colours of a background that shows its first colour (`first_color_solid: true`), " \
            "#{background.name.inspect}. The #{@console.title} build does not make that yet. To fix this, draw it " \
            "with one list of colours, or take away `first_color_solid: true`.",
            part: "a background that keeps its first colour and changes its colours"
          )
        end

        # Tiles the game paints as it runs (`tile_pictures`) on a background that shows its first
        # colour draw their place 0 too. A build whose painting keeps place 0 see-through loses that
        # colour, so it refuses the game with +not_made_yet+.
        def refuse_unmade_solid_painted_tiles!(not_made_yet)
          return if Console::Answers.refusal_lifted?(:background, :solid_first_color_turning_tiles)
          return unless @program.walk.any? { |node| node.kind == :tile_run && node.first_color_solid }

          raise not_made_yet.new(
            "This game has tiles that take turns (`tile_pictures`) on a background that shows its first colour " \
            "(`first_color_solid: true`). The #{@console.title} build does not make that yet. To fix this, keep " \
            "the tiles still, or take away `first_color_solid: true`.",
            part: "tiles that take turns on a background that keeps its first colour"
          )
        end

        # A pose of the pieces of several banks of colours (Nodes::Bitmap#bank_places, `image ...,
        # banks:`) is drawn with each piece in its own bank's list. Each of these consoles' sprite
        # entries names its own palette too (Pan Docs, "OAM": attribute bits 0-2 on the Color;
        # fullsnes, "SNES PPU Sprites (OBJs)": attribute bits 1-3; plutiedev, "Sprites": the pattern
        # word's palette bits on the Genesis; psx-spx, "GPU Render Polygon/Rectangle Commands": a
        # sprite's CLUT), so the way is the same; a lowering that does not make it yet refuses it here,
        # with +not_made_yet+, and passes +makes_poses_of_banks+ once it does.
        def refuse_unmade_poses_of_banks!(not_made_yet)
          pose = @program.walk.find { |node| node.kind == :bitmap && node.bank_places && node.colors.length > node.bank_places }
          return unless pose

          raise not_made_yet.new(
            "The picture #{pose.name.inspect} is a frame whose pieces are drawn from several banks of colors " \
            "(banks:). The #{@console.title} build does not make that yet. To fix this, make a pose for each bank " \
            "with bank:, and show each pose with a sprite of its own.", part: "a pose of several banks of colours"
          )
        end

        # What the console cannot do at all, the layers one screen cannot have, more sprites than
        # it keeps places for, a picture the game paints shown beside other poses, and a sprite of
        # several lists of colours its build does not make, refused in the words a game's build and
        # the interpreter refuse them in (Console::Answers#refusals, Checks::LayerRefusals,
        # Checks::TooManySprites, Checks::PaintedPictureWithOtherPoses,
        # Checks::PosesWithDifferentColors). A
        # program handed straight to a lowering, as a test's is, never passes the build's checks;
        # and one that names no console, or another, is asked about as this one's. It reads every
        # step of the program, and a build's tries share one plan (BuildCache), so a program found
        # to ask for nothing the console lacks is not asked again.
        def refuse_what_console_lacks!(parts_refused_by_lowering = [])
          return if @console_lacks_nothing

          refused = Console.for(@console.name).answers.refusals(Reach.reachable_nodes(@program), @console)
                           .find { |refusal| !parts_refused_by_lowering.include?([refusal.verb, refusal.part]) }
          asked = @program.console == @console.name ? @program : @program.copy.tap { |copy| copy.console = @console.name }
          refusal = (refused && refusal_with_line(refused)) || Guardrails::Checks::LayerRefusals.message(asked) ||
                    Guardrails::Checks::TooManySprites.new.refusal_message(asked) ||
                    Guardrails::Checks::PaintedPictureWithOtherPoses.new.refusal_message(asked) ||
                    Guardrails::Checks::PosesWithDifferentColors.new.refusal_message(asked)
          raise @error, refusal if refusal

          @console_lacks_nothing = true
          nil
        end

        # +refused+ (a Console::Answers::Refusal) as the build's check prints it, with its line of
        # the game where its node has one.
        def refusal_with_line(refused)
          Guardrails::Finding.new(check: Guardrails::Checks::ConsoleAnswers::NAME, severity: :error,
                                  node: refused.node, message: refused.words).full_message
        end
        private :refusal_with_line

        # A routine's own numbers are kept at fixed places, so a routine that can come round to
        # calling itself again would write over its own numbers while it still needs them. A
        # program from a game saves them itself (IR::SelfCalls) and marks each such routine; one
        # that does not is refused.
        def refuse_routines_that_call_themselves!
          calls = @called.to_h { |name| [name, Reach.routines_named(Reach.statements_under(@funcs.fetch(name))).uniq & @called] }
          @called.each do |start|
            next if @funcs.fetch(start).reentrant

            seen = []
            waiting = calls.fetch(start).dup
            until waiting.empty?
              name = waiting.shift
              if name == start
                raise @error, "The routine #{start.inspect} can call itself again before it has finished. The " \
                              "#{@console.title} build cannot make that yet. To fix this, count with a loop in the " \
                              "routine instead."
              end
              next if seen.include?(name)

              seen << name
              waiting.concat(calls.fetch(name))
            end
          end
        end

        # Whether +node+, or a statement under it, calls a routine that can call itself.
        def calls_reentrant?(node)
          node.walk.any? { |inner| inner.callees.any? { |name| @funcs[name]&.reentrant } }
        end

        # The capacities each list is declared with, by name: one, or several where scenes declare a
        # list of one name each their own way. Each declaration makes the list anew at its own
        # capacity (Reference#exec_list_new), so a lowering keeps room for the most of them and, for
        # a list with several, sets the capacity it keeps as each declaration runs.
        def list_capacities
          @list_capacities ||= @reachable.select { |node| node.kind == :list_new }
                                         .group_by(&:name).transform_values { |made| made.map(&:capacity).uniq }
        end

        # The most items list +name+ is declared to hold, which its room is made for.
        def most_list_capacity(name) = list_capacities.fetch(name).max

        # Whether list +name+ is declared with more than one capacity (#list_capacities).
        def list_capacity_varies?(name) = list_capacities.fetch(name).length > 1

        # The lists made before anything can read or write them, by name: each made by a statement of
        # the program's own top level that comes before every statement that names it, however deep in
        # the routines that statement calls. A read or a write before a list is made stops the
        # interpreter's game (Reference#list_value: the list is empty), and a console checks it by the
        # length it keeps, nought until the list is made. So only for one of these can a lowering leave
        # out the test of an index, or test it against the capacity instead of the length: a list made
        # full and never resized holds its capacity from the moment anything can reach it.
        #
        # A timer's tick and a bend run at a frame's boundary, so a list either of them names is made
        # first only where nothing before it can reach a wait.
        #
        # A list made inside a scene or a routine is never one of these: it is made each time that
        # runs, and something can reach the list before it first does.
        def lists_made_before_use
          @lists_made_before_use ||= begin
            named = Set.new
            made = Set.new
            made_after_wait = Set.new
            waited = false
            @program.children.each do |child|
              next if child.kind == :func

              if child.kind == :list_new && !named.include?(child.name)
                made << child.name
                made_after_wait << child.name if waited
              end
              reached = statements_reached_from(child)
              reached.each { |node| named.merge(names_in(node)) }
              waited ||= statements_wait?(reached)
            end
            made - (made_after_wait & names_at_frame_boundaries)
          end
        end

        private

        # The statements under +root+ and in every routine they call, however deep. Each routine's
        # statements are found once a build: a program's top level is asked statement by statement.
        def statements_reached_from(root)
          found = Reach.statements_under(root)
          reached = Set.new
          waiting = Reach.routines_named(found)
          until waiting.empty?
            name = waiting.shift
            next if reached.include?(name) || !@funcs.key?(name)

            reached << name
            body = routine_statements(name)
            found += body
            waiting.concat(Reach.routines_named(body))
          end
          found
        end

        # The names held in +node+'s operands: a list it reads or writes, among others.
        def names_in(node) = node.named_operands.flat_map { |_field, held| Array(held).flatten.grep(Symbol) }

        # Every name a timer's tick or a bend reaches, in the routines they call too.
        def names_at_frame_boundaries
          roots = @tick_handlers.values + @bend_roots
          Reach.statements_from(*roots, *Reach.routines_called_from(@program, roots).map { |name| @funcs.fetch(name) })
               .flat_map { |node| names_in(node) }.to_set
        end

        def routine_statements(name)
          (@routine_statements ||= {})[name] ||= Reach.statements_under(@funcs.fetch(name))
        end

        # Every node of the program naming a list, by the list's name.
        def list_uses
          @program.walk.each_with_object(Hash.new { |hash, key| hash[key] = [] }) do |node, uses|
            node.named_operands.each { |_field, held| Array(held).flatten.grep(Symbol).each { |name| uses[name] << node } }
          end
        end

        # Whether +sort+ is one #sorts_kept_apart takes, given every node naming each list (+uses+).
        def sort_kept_apart?(sort, uses)
          order = @declared_lists[sort.name]
          keys = @declared_lists[sort.by]
          return false unless order && keys && !order.full_of && keys.full_of && [:word, nil].include?(keys.width)
          return false unless keys.capacity == order.capacity && order.capacity >= 2 && %i[byte half].include?(order.width)

          order_uses = uses[sort.name].reject { |node| node.equal?(order) || node.equal?(sort) }
          key_uses = uses[sort.by].reject { |node| node.equal?(keys) || node.equal?(sort) }
          return false unless uses[sort.name].count { |node| node.kind == :list_sort } == 1
          return false unless order_uses.one? && places_pushed_in_order?(order_uses.first, order.capacity)
          return false unless key_uses.all? { |node| node.kind == :list_set && node.name == sort.by }

          key_uses.map { |node| folded(node.index) }.sort == (0...keys.capacity).to_a
        end

        # Whether +push+ is the only step of a loop that pushes the numbers from nought to +count+.
        def places_pushed_in_order?(push, count)
          loop = push.parent
          push.kind == :list_push && loop&.kind == :repeat && loop.children == [push] && folded(loop.stop_when)&.zero? &&
            folded(loop.count) == count && push.value.kind == :var_ref && push.value.name == loop.index
        end

        def folded_node(node)
          case node.kind
          when :int then Int32.wrap(node.value)
          when :binop
            lhs = folded(node.lhs)
            rhs = folded(node.rhs)
            lhs && rhs ? Int32.wrap(FOLDED.fetch(node.op).call(lhs, rhs)) : nil
          when :neg then folded(node.operand)&.then { |n| Int32.neg(n) }
          when :bit_not then folded(node.operand)&.then { |n| Int32.bit_not(n) }
          when :clamped then folded_clamp(node)
          when :table_get then folded_table_get(node)
          end
        end

        # Reference#value_of_table_get: a table never changes, so its entry at an index the program
        # writes is a number the program writes, and nothing is read as the game runs.
        def folded_table_get(node)
          index = folded(node.index)
          values = @tables[node.name]&.values
          return nil unless index && values&.any?

          count = values.length
          at = self.class.index_wraps?(count) ? index & (count - 1) : index.clamp(0, count - 1)
          Int32.wrap(values[at])
        end

        # Reference#clamp_value: held at the floor, then at the ceiling.
        def folded_clamp(node)
          number, floor, ceiling = [node.operand, node.min, node.max].map { |part| folded(part) }
          return nil unless number && floor && ceiling

          [[number, floor].max, ceiling].min
        end
      end
    end
  end
end
