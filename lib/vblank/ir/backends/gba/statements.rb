# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # Which of the three shapes a loop got, which decides what a pass of it costs.
        #
        # +shape+ is :registers (the count stays in two registers the whole way), :spilled (it
        # stays there, and the pair is saved around the few statements that would land in
        # them), or :memory (the count lives in the console's quick memory and is fetched every
        # pass). +spills+ is how many statements a spilled loop brackets. +blocked_by+ is what
        # in the body made it more than the plain fast shape, in words a person can read.
        #
        # Whether the count is in registers is derived: a spilled loop keeps it there too, and
        # storing that separately is how the two answers drift apart.
        #
        # It lives here because this is where it is decided — which registers are free is a
        # fact about a lowering, and nothing else can work it out afterwards. It rides on the
        # build record so a finished cartridge can still show what shape each of its loops got.
        LoopShape = Data.define(:shape, :blocked_by, :spills) do
          def initialize(shape:, blocked_by: nil, spills: 0) = super

          def counter_held? = shape != :memory
          def spilled? = shape == :spilled
        end

        # Statement lowering: variable ops and control flow.
        class Statements
          # The statements this part writes (Lowering#statements_written_by), each by its own method.
          STATEMENT_KINDS = %i[
            set add sub copy negate abs negate_abs clamp if loop repeat break_repeat next_repeat inside every after
            call raw
          ].freeze

          def emit_statement(node)
            case node.kind
            when :set then emit_set(node)
            when :add then emit_add(node)
            when :sub then emit_sub(node)
            when :copy then emit_copy(node)
            when :negate then emit_negate(node)
            when :abs then emit_abs(node)
            when :negate_abs then emit_negate_abs(node)
            when :clamp then emit_clamp(node)
            when :if then emit_if(node)
            when :loop then emit_loop(node)
            when :repeat then emit_repeat(node)
            when :break_repeat then emit_break_repeat(node)
            when :next_repeat then emit_next_repeat(node)
            when :inside then emit_inside(node)
            when :every then emit_every(node)
            when :after then emit_after(node)
            when :call then emit_call(node)
            when :raw then emit_raw(node)
            else raise LoweringError, "no writer here for #{node.kind.inspect}"
            end
          end

          include Console::Hardware

          def initialize(emitter:, primitives:, lowering:, expressions:, placement:, functions:)
            @emitter = emitter
            @primitives = primitives
            @lowering = lowering
            @expressions = expressions
            @placement = placement
            @functions = functions
            @loop_shapes = {}
            @unread_indexes = Set.new
            @loop_jumps = []
          end

          # Which shape each loop got (register/spilled/memory), keyed by its index —
          # handed on by GBA#loop_shapes to the build record.
          attr_reader :loop_shapes

          # The loops whose index nothing reads, which count down (see LoopForm.unread_indexes).
          # Worked out from the whole program before anything is emitted; until then every loop
          # counts up, which is right for any of them.
          attr_writer :unread_indexes, :scene_entry

          # The lists (Lists), which a stepped walk holds a register on a thing of
          # (#emit_stepped_walk), and the program, whose walks it asks the shared plan about.
          attr_writer :lists, :program, :fault_stops

          # Where a loop counting up in the quick memory keeps how many passes it makes, by its index.
          def self.limit_var(index) = DerivedNames.join(index, "__limit")

          def emit_set(node)
            @lowering.value(node.value)
            @primitives.store_var(ACC, node.var)
          end

          # add/sub: new value = var (op) operand. Evaluate the operand into the
          # accumulator, load the variable alongside it, combine with the instruction the
          # block gives, store back.
          def emit_accumulate(node)
            @lowering.value(node.operand)       # r0 = operand
            @primitives.load_var(TMP, node.var) # r1 = current value
            @emitter.emit(yield)                # r0 = r1 (op) r0
            @primitives.store_var(ACC, node.var)
          end

          def emit_add(node) = emit_accumulate(node) { ASM.add_reg(ACC, TMP, ACC) }
          def emit_sub(node) = emit_accumulate(node) { ASM.sub_reg(ACC, TMP, ACC) }

          def emit_copy(node)
            @primitives.load_var(ACC, node.src)
            @primitives.store_var(ACC, node.dest)
          end

          def emit_negate(node)
            @primitives.load_var(ACC, node.var)
            @emitter.emit(ASM.rsb_imm(ACC, ACC, 0))   # r0 = 0 - r0
            @primitives.store_var(ACC, node.var)
          end

          def emit_abs(node) = emit_conditional_negate(node.var, skip_when: :ge)
          def emit_negate_abs(node) = emit_conditional_negate(node.var, skip_when: :le)

          # Negate a variable only when it sits on one side of zero — the shared
          # shape of abs (|v|: negate when < 0, so skip when >= 0) and negate_abs
          # (-|v|: negate when > 0, so skip when <= 0). Compare to zero, jump over
          # the negate when the value is already on the wanted side.
          def emit_conditional_negate(var, skip_when:)
            @primitives.load_var(ACC, var)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            done = @emitter.gensym
            @emitter.emit_branch(:bcond, done, cond: skip_when)
            @emitter.emit(ASM.rsb_imm(ACC, ACC, 0))
            @emitter.place_label(done)
            @primitives.store_var(ACC, var)
          end

          # Clamp a variable into [min, max]: the variable held in its range, stored back — the
          # same two compare-and-maybe-replace steps as the new number (see
          # Expressions#eval_clamped).
          def emit_clamp(node)
            @lowering.value(Build.clamped(Build.var_ref(node.var), node.min, node.max))
            @primitives.store_var(ACC, node.var)
          end

          # if: run the then-body when the condition is non-zero. With no else, a
          # false condition jumps past the body. With an else, a false condition
          # jumps to the else-body, and the then-body jumps over it to the end.
          #
          # An else that only stops the game (a full pool's stop) is written out of line, after
          # the routine (FaultStops#later): a spawn that fits then costs one branch not taken, as
          # an `if` with no else does, where an else inline would cost a jump over it each time.
          def emit_if(node)
            else_node = node.else
            if else_node && only_stops?(else_node)
              stop = @fault_stops.later { else_node.children.each { |stmt| @lowering.statement(stmt) } }
              return emit_then_only(node, skip: stop)
            end

            if else_node
              else_label = @emitter.gensym
              end_label = @emitter.gensym
              @expressions.emit_branch_when(node.cond, holds: false, to: else_label)
              node.children.each { |stmt| @lowering.statement(stmt) }
              @emitter.emit_branch(:b, end_label)                 # then done => skip the else
              @emitter.place_label(else_label)
              else_node.children.each { |stmt| @lowering.statement(stmt) }
              @emitter.place_label(end_label)
            else
              skip = @emitter.gensym
              emit_then_only(node, skip: skip)
              @emitter.place_label(skip)
            end
          end

          # +node+'s then-body, after a jump to +skip+ when its test fails.
          def emit_then_only(node, skip:)
            @expressions.emit_branch_when(node.cond, holds: false, to: skip)
            # A block of the game loop that runs for one scene alone is that scene's routine
            # (see SceneQuickMemory#prepare_scene_loop_work), and only called from here.
            routine = @placement.scene_loop_routine_for(node)
            routine ? @placement.emit_call_func(routine) : node.children.each { |stmt| @lowering.statement(stmt) }
          end

          # Whether +node+ holds statements and every one is a full pool's stop or a message's, or a test choosing
          # between stops on both its sides.
          #
          # Nothing jumps back from code written after the routine, so it must stop on every path:
          # an empty block, or a test with no else, finishes when it is not taken, and the processor
          # would run on into whatever follows the routine (its table of numbers, in a routine kept
          # in the quick memory). An `elsif` with nothing in it builds both.
          def only_stops?(node)
            return false if node.children.empty?

            node.children.all? do |child|
              case child.kind
              when :stop_full, :stop then true
              when :if then child.else && only_stops?(child) && only_stops?(child.else)
              else false
              end
            end
          end

          # loop: an endless repeat of the body — a jump back to the top. A `halt`
          # (or the step budget, on the interpreter) is what ends it.
          #
          # The body is usually the busiest code in the whole program, so it is the first
          # thing worth keeping in the console's quick memory. When it has been chosen for
          # that (see {Placement}) the loop becomes a call into it and the body is emitted
          # with the other moved routines; otherwise it stays inline, exactly as it was.
          # Everything inside stays inside these edges. There is nothing to emit for the area
          # itself: it is not a thing the console knows about, it is the edges every shape below
          # is cut against — so it is remembered while the children are emitted and each of them
          # works its own clipping out against these instead of against the whole screen.
          #
          # Which is why the edges must be settled while building. A shape clips by comparing
          # against a number, and a number known here is an instruction; a number the game works
          # out would be a register held across every shape in the block.
          def emit_inside(node)
            @lowering.with_draw_area(node.x, node.y, node.w, node.h) do
              node.children.each { |stmt| @lowering.statement(stmt) }
            end
          end

          def emit_loop(node)
            return emit_loop_in_routine(node) unless @placement.frame_loop?(node)

            @placement.emit_start_counting_frames # the setting up before this is not play
            top = @emitter.gensym
            @emitter.place_label(top)
            if @placement.fast_funcs.include?(Placement::FRAME_ROUTINE)
              @placement.emit_call_func(Placement::FRAME_ROUTINE)
              return @emitter.emit_branch(:b, top)
            end

            start = @emitter.pos
            node.children.each { |stmt| @lowering.statement(stmt) }
            # Remember how big it came out: the measuring pass reads this to decide
            # whether moving it would fit.
            @functions.func_ranges[Placement::FRAME_ROUTINE] = (start...@emitter.pos)
            @emitter.emit_branch(:b, top)
            # Its stops follow the jump back (FaultStops), and are counted in its size, as they
            # are inside it moved into a routine of its own.
            stops = @emitter.pos
            @fault_stops.emit_pending
            @functions.stop_bytes[Placement::FRAME_ROUTINE] = @emitter.pos - stops
          end

          # A game loop written inside a routine: its body where it is, and a jump back to its top.
          # Only the program's first loop is the frame routine the quick memory may hold, so this
          # one is never a call to that routine, whose body is another loop's.
          def emit_loop_in_routine(node)
            top = @emitter.gensym
            @emitter.place_label(top)
            node.children.each { |stmt| @lowering.statement(stmt) }
            @emitter.emit_branch(:b, top)
          end

          # repeat: a counted loop. The count is evaluated once into a hidden limit (matching
          # the interpreter, which captures the bound up front) and a hidden counter runs
          # 0..count-1 with the body on each pass.
          #
          # Where those two numbers are kept is the whole difference between the two shapes
          # below, and it is decided by the body and nothing else — see LoopForm.
          #
          # The answer is remembered as it is made, so the build record holds which shape really
          # runs without anyone working it out again: which registers are free is this file's
          # business. #loop_shapes hands it over the way #var_addresses hands over where a
          # variable landed.
          def emit_repeat(node)
            # Not `counted&.step.equal?(...)`: a loop with an empty body has no last statement, and
            # nil is nil.
            counted = walk_plan.loop_form.counted_while(node)
            if counted && counted.step.equal?(node.children.last)
              shape = counted_while_in_registers?(node, counted) ? :registers : :memory
              return record_loop_shape(node, shape) { emit_counted_while(node, counted, shape) }
            end
            return record_loop_shape(node, :registers) { emit_stepped_walk(node) } if stepped_walk?(node)
            return record_loop_shape(node, :registers) { emit_repeat_in_registers(node) } if LoopForm.counter_in_registers?(node)
            return record_loop_shape(node, :spilled) { emit_repeat_spilled(node) } if LoopForm.spills?(node)

            record_loop_shape(node, :memory) { emit_repeat_in_memory(node) }
          end

          # A counted while (Backends::LoopForm#counted_while): a game's `while i < n` ending `i += 1`,
          # where nothing else in the loop writes `i` or `n`. Written as it reads, a turn counts the
          # loop's hidden index in memory, loads `i` and compares it to ask whether to stop, and loads,
          # adds to and stores `i` again at the end. Here `i` is the loop's count: held in the fast
          # shape's counter register (LoopForm::COUNTER) and the limit in the other, where nothing in
          # the body needs them (as #emit_repeat_in_registers), so a turn ends in an add, a compare and
          # a branch back, and `i` is written back once as the loop ends. Where something in the body
          # needs them, `i` stays in memory and only the hidden count and the test at the top go.
          #
          # The test is asked before the first turn and then at the end of each, as the shared walk
          # asks it (ControlFlow#emit_counted_while), and none before the first where the start and the
          # limit are written in the program and a turn is sure. The hidden index is written once as
          # the loop ends: the turns made, which is `i` less where it started.
          def emit_counted_while(node, counted, shape)
            variable = counted.variable
            limit = counted.limit.kind == :int ? counted.limit.value : nil
            start = counted.starts_at
            sure = start && limit && start < limit
            return @lowering.statement(Build.set(node.index, Build.int(0))) if start && limit && !sure

            top = @emitter.gensym
            done = @emitter.gensym
            @lowering.statement(Build.set(node.index, Build.neg(Build.var_ref(variable)))) unless start
            if shape == :registers
              emit_counted_while_in_registers(node, counted, sure, top, done)
            else
              with_loop_jumps(node, done) { emit_counted_while_in_memory(node, counted, sure, top, done) }
            end
            @emitter.place_label(done)
            turns = start ? Build.binop(:-, Build.var_ref(variable), Build.int(start)) : Build.binop(:+, Build.var_ref(node.index), Build.var_ref(variable))
            @lowering.statement(Build.set(node.index, turns))
          end

          # Whether nothing in a counted while's body but its one more needs the fast shape's two
          # registers (LoopForm.needs_loop_registers?).
          #
          # Nor where a timer's handler names the loop's variable or its limit. The handler runs from
          # the interrupt, which can land between any two instructions of the loop: with the count in
          # a register it would read a number the loop has not stored, and what it wrote would be
          # overwritten when the loop stores the count at its end.
          def counted_while_in_registers?(node, counted)
            node.children[0...-1].none? { |child| LoopForm.first_blocker_in_statement(child, counted.variable) } &&
              !timer_handlers_name?([counted.variable, (counted.limit.name if counted.limit.kind == :var_ref)].compact)
          end

          # Whether a timer's handler, or a routine it calls however deep, reads or writes any of +names+.
          def timer_handlers_name?(names)
            @handler_names ||= {}
            @handler_names[@program.object_id] ||= begin
              handlers = Nodes::OnTimer.of(@program).values
              called = Reach.routines_called_from(@program, handlers)
              routines = @program.walk.select { |each| each.kind == :func && called.include?(each.name) }
              Reach.statements_from(*handlers, *routines).flat_map do |each|
                [*(each.name if each.kind == :var_ref), *Reach::VARIABLES_OF[each.kind]&.call(each)]
              end.to_set
            end
            @handler_names[@program.object_id].intersect?(names)
          end

          def emit_counted_while_in_registers(node, counted, sure, top, done)
            variable = counted.variable
            @primitives.load_var(LoopForm::COUNTER, variable)
            if counted.limit.kind == :int
              @emitter.emit_number(LoopForm::LIMIT, counted.limit.value)
            else
              @primitives.load_var(LoopForm::LIMIT, counted.limit.name)
            end
            unless sure
              @emitter.emit(ASM.cmp_reg(LoopForm::COUNTER, LoopForm::LIMIT))
              @emitter.emit_branch(:bcond, done, cond: :ge)
            end
            @emitter.place_label(top)
            # A `break` comes to +left+, where the variable is written back as the loop ends.
            left = @emitter.gensym
            with_loop_jumps(node, left) do
              @primitives.with_var_in_register(variable, LoopForm::COUNTER) do
                node.children[0...-1].each { |stmt| @lowering.statement(stmt) }
              end
            end
            @emitter.emit(ASM.add_imm(LoopForm::COUNTER, LoopForm::COUNTER, 1))
            @emitter.emit(ASM.cmp_reg(LoopForm::COUNTER, LoopForm::LIMIT))
            @emitter.emit_branch(:bcond, top, cond: :lt)
            @emitter.place_label(left)
            # A loop that made no turn goes past this: its variable is still the one in memory.
            @primitives.store_var(LoopForm::COUNTER, variable)
          end

          def emit_counted_while_in_memory(node, counted, sure, top, done)
            below = Build.binop(:<, Build.var_ref(counted.variable), counted.limit)
            @expressions.emit_branch_when(below, holds: false, to: done) unless sure
            @emitter.place_label(top)
            node.children.each { |stmt| @lowering.statement(stmt) }
            @expressions.emit_branch_when(below, holds: true, to: top)
          end

          # A walk of a pool stepped as an ARM game steps one. The tree's walk keeps the thing it goes
          # to next and the last it visits in variables, tests and copies them each turn, and reads
          # the link out of a list at an index bounded and scaled each time; and every field the body
          # reads or writes bounds and scales the index again. The ARM's way to reach the fields of
          # one thing is a register holding the thing's address and each field one load or store at
          # a distance written in the instruction, [Rn, #offset] (GBATEK, "ARM Opcodes: Memory: Single
          # Data Transfer"; "ARM CPU Instruction Cycle Times" for what each costs).
          #
          # Here, for a pool kept at one stride (Lists#reserve_pool_areas): r11 holds the pool's
          # block and r10 the thing's address in it (Lists::THING), the block plus the slot times the
          # stride, which is what the links keep; every field of the thing in the body is a load or
          # store at its distance from r10 (Lists#held_field?). The next thing is its link read at r10,
          # NONE being negative, and the walk ends on it where the chain cannot change during it
          # (LoweringPlan#chain_changed_during_walks?), else at the last thing as the tree does. The
          # walk's variables end as the tree leaves them: the thing it was on and the next (NONE).
          # The repeat's index is read by nothing (LoopForm.unread_indexes), so it is not counted.
          #
          # Only where the body leaves r10 and r11 alone, as a loop holding its count in them needs
          # (LoopForm.needs_loop_registers?), but for calls of the game's routines, made with the
          # two kept on the stack around them (#emit_call); and where nothing in it writes the walk's
          # own variables.
          def stepped_walk?(node)
            walk = node.pool_walk
            return false unless walk && @lists&.pool_block(walk.pool) && walk.step_statements == 2
            return false unless @unread_indexes.include?(node.index) && node.count.kind == :int && node.count.value.positive?

            links = @lists.slot_place(walk.links, @lists.list_info(walk.links))
            return false unless links.scale == links.stride && links.width == 2

            nodes = walk_plan.walk_body(node).flat_map { |child| child.walk.to_a }
            nodes.all? { |each| each.kind == :call || !LoopForm.needs_loop_registers?(each) } &&
              nodes.none? { |each| [walk.at, walk.ahead, walk.last].any? { |name| LoopForm.writes?(each, name) } }
          end

          # The shared plan of the program, asked which walks can leave out what (LoweringPlan#walk_body).
          def walk_plan
            @walk_plans ||= {}
            @walk_plans[@program.object_id] ||= LoweringPlan.new(@program, console: Console::ADVANCE, error: LoweringError)
          end

          def emit_stepped_walk(node)
            walk = node.pool_walk
            plan = walk_plan
            body = plan.walk_body(node)
            shift = Math.log2(@lists.slot_place(walk.links, @lists.list_info(walk.links)).stride).to_i
            stops_at_last = plan.walk_stops_at_last?(walk)
            # A routine the body calls may read the walk's thing by its slot (the walk's own variable), which only a
            # store each turn keeps right; what the routine reads is not in the body.
            reads_at = plan.routine_reads_variable?(body, walk.at) ||
                       body.flat_map { |child| child.walk.to_a }.any? { |each| reads_current_beyond_fields?(each, walk) }
            thing = Lists::THING
            block = LoopForm::LIMIT
            top = @emitter.gensym
            done = @emitter.gensym
            none = @emitter.gensym
            last = Statements.limit_var(node.index)

            @emitter.emit_number(block, @lists.pool_block(walk.pool))
            if stops_at_last
              @primitives.load_var(ACC, walk.last)
              @emitter.emit(ASM.add_reg_lsl(ACC, block, ACC, shift))
              @primitives.store_var(ACC, last)                     # the last thing's address
            end
            @primitives.load_var(ACC, walk.ahead)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, none, cond: :lt)          # nothing to walk
            @emitter.emit(ASM.add_reg_lsl(thing, block, ACC, shift)) # r10 = the first thing
            @emitter.place_label(top)
            if reads_at
              @emitter.emit(ASM.sub_reg(ACC, thing, block))
              @emitter.emit(ASM.asr_imm(ACC, ACC, shift)) if shift.positive?
              @primitives.store_var(ACC, walk.at)
            end
            @lists.with_held_walk(walk) { body.each { |stmt| @lowering.statement(stmt) } }
            if stops_at_last
              @primitives.load_var(ACC, last)
              @emitter.emit(ASM.cmp_reg(thing, ACC))
              @emitter.emit_branch(:bcond, done, cond: :eq)
            end
            @lists.emit_held_link_read(walk.links)                 # r0 = the next thing's distance
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit(ASM.add_reg_cond(:ge, thing, block, ACC)) # r10 = the next thing
            @emitter.emit_branch(:bcond, top, cond: :ge)
            @emitter.place_label(done)
            unless reads_at
              @primitives.load_var(ACC, walk.last)
              @primitives.store_var(ACC, walk.at)
            end
            @emitter.place_label(none)
            @emitter.emit_number(ACC, DSL::Pool::NONE)
            @primitives.store_var(ACC, walk.ahead)
          end

          # Whether +node+ reads the walk's current thing other than as the index of a field the held
          # register reaches (Lists#held_field?).
          def reads_current_beyond_fields?(node, walk)
            node.attrs.values.flatten.any? do |operand|
              next false unless operand.is_a?(Node) && operand.kind == :var_ref && operand.name == walk.at

              !(%i[list_get list_set].include?(node.kind) && node.index.equal?(operand) && @lists.pool_field?(node.name, walk.pool))
            end
          end

          # Remember which shape this loop got before emitting it, so the cost estimate charges
          # for the code that will really run. The build decides; the estimate is told.
          def record_loop_shape(node, shape)
            @loop_shapes[node.index] =
              LoopShape.new(shape: shape,
                            blocked_by: shape == :registers ? nil : LoopForm.register_blocker_phrase(node),
                            spills: shape == :spilled ? LoopForm.blocking_children(node).size : 0)
            yield
          end

          # The safe shape: the counter and the limit live in the console's quick memory, so
          # anything at all may happen in the body — a call, a nested loop, a divide that
          # reaches the console's own routine — and the loop still counts right.
          #
          # Counting up, the test is at the END of a pass: load the counter, add one, store it,
          # load the limit, compare and branch back while there are passes left. That loads the
          # counter once, where a test at the start of a pass would load it to compare and again
          # to add, and spend a branch out as well as the branch back. A test at the end cannot
          # see a loop with no passes, so a count of nought or less is caught before the first.
          def emit_repeat_in_memory(node)
            return emit_countdown_in_memory(node) if counts_down?(node)

            index = node.index
            limit = Statements.limit_var(index)
            top = @emitter.gensym
            done = @emitter.gensym

            @lowering.value(node.count)                  # r0 = count
            @primitives.store_var(ACC, limit)            # limit = count (once)
            @emitter.emit_number(TMP, 0)
            @primitives.store_var(TMP, index)            # counter = 0
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, done, cond: :le) # no passes at all

            @emitter.place_label(top)
            emit_stop_test(node, done)

            with_loop_jumps(node, done) { node.children.each { |stmt| @lowering.statement(stmt) } }

            @primitives.load_var(ACC, index)
            @emitter.emit(ASM.add_imm(ACC, ACC, 1))      # counter += 1
            @primitives.store_var(ACC, index)
            @primitives.load_var(TMP, limit)
            @emitter.emit(ASM.cmp_reg(ACC, TMP))
            @emitter.emit_branch(:bcond, top, cond: :lt) # passes left => go round
            @emitter.place_label(done)
          end

          # The other way out of a loop: one given something to stop for asks before every pass,
          # so one already answered on its first pass runs the body no times at all.
          def emit_stop_test(node, done)
            return unless LoopForm.stops_early?(node)

            @expressions.emit_branch_when(node.stop_when, holds: true, to: done)
          end

          # ...and counting down, when nothing reads the index. The passes left are kept in the
          # index's own variable, so there is no limit to keep at all: a pass loads that, takes
          # one off, stores it back and branches while it has not reached nought. The store
          # sits between the subtract and the branch, which is safe because storing a number
          # leaves the flags as the subtract set them.
          #
          # The test is at the end of a pass rather than the start, so a count of nought or
          # less has to be caught before the first one.
          def emit_countdown_in_memory(node)
            index = node.index
            top = @emitter.gensym
            done = @emitter.gensym

            @lowering.value(node.count)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, done, cond: :le)
            @primitives.store_var(ACC, index)

            @emitter.place_label(top)
            emit_stop_test(node, done)

            with_loop_jumps(node, done) { node.children.each { |stmt| @lowering.statement(stmt) } }

            @primitives.load_var(ACC, index)
            @emitter.emit(ASM.subs_imm(ACC, ACC, 1))
            @primitives.store_var(ACC, index)
            @emitter.emit_branch(:bcond, top, cond: :ne)
            @emitter.place_label(done)
          end

          def counts_down?(node) = @unread_indexes.include?(node.index)

          # The fast shape: the counter and the limit stay in two registers for the whole loop,
          # so a pass ends in an add, a compare and a branch back — where the safe shape loads
          # and stores its two numbers besides.
          #
          # The body may still READ the index (`xs[i]` is what most loops are for), and it
          # reads it out of the register: #load_var is told the index is being held, so a read
          # is one move rather than three instructions of address and load. The index is
          # written back to its memory once on the way out, so anything after the loop sees
          # the value it would have seen anyway.
          def emit_repeat_in_registers(node)
            copies = counts_down?(node) ? 1 : LoopForm.unrolled_copies(node)
            bodies = copies > 1 ? (0...copies).map { |offset| LoopForm.copy_of_body(node, offset) } : [node.children]
            bodies = [node.children] if bodies.any?(&:nil?)
            steps = held_steps(node, bodies.flatten)
            return emit_repeat_loop(node) { node.children.each { |stmt| @lowering.statement(stmt) } } if steps.empty?

            @emitter.emit(ASM.push(*steps.values))
            @primitives.with_products_in_registers(node.index, steps) do
              if bodies.size > 1
                emit_unrolled_loop(node, bodies, steps)
              else
                emit_repeat_loop(node, steps: steps) { node.children.each { |stmt| @lowering.statement(stmt) } }
              end
            end
            @emitter.emit(ASM.pop(*steps.values))
          end

          # A held loop whose turn runs +bodies+, copies of its body each reading the count a round
          # further on (LoopForm.unrolled_copies, LoopForm.copy_of_body), the count stepped by as
          # many each turn and each held number by its factor times as many. The count is written
          # in the program, so the turns are known while building: the limit is the last whole
          # turn's end, and the rounds left past it are copies after the loop, which read the count
          # and the held numbers where the last turn left them.
          def emit_unrolled_loop(node, bodies, steps)
            copies = bodies.size
            rounds = node.count.value
            left = rounds % copies
            top = @emitter.gensym

            @emitter.emit_number(LoopForm::COUNTER, 0)
            @emitter.emit_number(LoopForm::LIMIT, rounds - left)
            steps.each_value { |reg| @emitter.emit_number(reg, 0) }
            @primitives.with_var_in_register(node.index, LoopForm::COUNTER) do
              @emitter.place_label(top)
              bodies.each { |body| body.each { |stmt| @lowering.statement(stmt) } }
              emit_steps_on(steps, times: copies)
              @emitter.emit(ASM.add_imm(LoopForm::COUNTER, LoopForm::COUNTER, copies))
              @emitter.emit(ASM.cmp_reg(LoopForm::COUNTER, LoopForm::LIMIT))
              @emitter.emit_branch(:bcond, top, cond: :lt)
              (0...left).each { |offset| LoopForm.copy_of_body(node, offset).each { |stmt| @lowering.statement(stmt) } }
            end
            @emitter.emit(ASM.add_imm(LoopForm::COUNTER, LoopForm::COUNTER, left)) if left.positive?
            @primitives.store_var(LoopForm::COUNTER, node.index)
          end

          # The numbers a held loop keeps stepped, each factor with its register
          # (LoopForm::STEP_REGISTERS), or none.
          #
          # A body that works a number out as the count times a number written in the program,
          # `k * 12 + 4`, multiplies every turn, where the console's own loops add: the number
          # is held in a register that starts at nought and has the factor added as each turn
          # ends, beside the count's own add, and each read of it is that register, read straight
          # into the instruction that uses it (Expressions#emit_operand). What a Ruby `times` the
          # build folds into one loop works its stepping numbers out as
          # (PlainRuby::Counts::KnownRounds).
          #
          # A factor is held where that pays: read more than once a turn, or one whose multiply is
          # more than one instruction (Expressions.one_instruction_factor?). One read of a cheap
          # factor costs the same either way, one instruction a turn, and holding it adds the
          # registers' saving and restoring around the loop. The registers are saved and restored
          # because code around the loop may keep something of its own in them. Only where every
          # kind in the body leaves them alone (LoopForm.keeps_step_registers?), and at most as
          # many factors as there are registers, the first read first.
          def held_steps(node, statements)
            return {} if counts_down?(node) || !LoopForm.keeps_step_registers?(node)

            reads = statements.flat_map { |stmt| stmt.walk.filter_map { |inner| stepped_factor(inner, node.index) } }.tally
            held = reads.select { |factor, count| count > 1 || !Expressions.one_instruction_factor?(factor) }.keys
            held.first(LoopForm::STEP_REGISTERS.size).zip(LoopForm::STEP_REGISTERS).to_h
          end

          # The factor +node+ multiplies the loop's count +index+ by, or nil.
          def stepped_factor(node, index)
            return nil unless node.kind == :binop && node.op == :* && node.lhs.kind == :var_ref && node.lhs.name == index
            return nil unless node.rhs.kind == :int && ![0, 1].include?(node.rhs.value)

            node.rhs.value
          end

          # Each held number's register stepped on by its factor, +times+ over, as a turn ends.
          def emit_steps_on(steps, times: 1)
            steps.each do |factor, reg|
              step = IR::Int32.wrap(factor * times)
              if ASM.encode_rotated_immediate(step) then @emitter.emit(ASM.add_imm(reg, reg, step))
              elsif ASM.encode_rotated_immediate(-step) then @emitter.emit(ASM.sub_imm(reg, reg, -step))
              else
                @emitter.emit_number(TMP, step)
                @emitter.emit(ASM.add_reg(reg, reg, TMP))
              end
            end
          end

          # The third shape: the counter and the limit stay in registers, and the few statements
          # that would land in those registers are bracketed — the pair saved before and put
          # back after.
          #
          # This is what lets a loop keep the fast shape while its body does the thing the
          # framework asks for: behaviour in a func, called once per instance. A routine may
          # use any register it likes, which is why a call gives up the registers for the whole
          # body otherwise — but it can only do that while it runs, so saving the pair across
          # it is enough.
          #
          # A bracket is the count written out to its variable, so a body that reads the loop's
          # index inside the bracket reads the true one (the fast shape only writes it back on
          # the way out, so its memory is stale until then), and the pair saved and restored
          # around the statement. How many of those still beat a pass through memory is what
          # LoopForm::SPILL_LIMIT holds.
          def emit_repeat_spilled(node)
            index = node.index
            bracketed = LoopForm.blocking_children(node).to_set

            emit_repeat_loop(node) do
              node.children.each do |statement|
                next @lowering.statement(statement) unless bracketed.include?(statement)

                emit_bracketed(index) { @lowering.statement(statement) }
              end
            end
          end

          # One statement run with the loop's pair kept safe across it. The index is written to
          # its variable first and read from there while the bracket is open, since the register
          # holding it is about to be somebody else's.
          #
          # A loop counting down has no index anyone reads and no limit, so the bracket is the
          # save and the restore of the one register.
          def emit_bracketed(index)
            return emit_preserving(LoopForm::COUNTER) { yield } if @unread_indexes.include?(index)

            @primitives.store_var(LoopForm::COUNTER, index)
            emit_preserving(LoopForm::COUNTER, LoopForm::LIMIT) { @primitives.without_var_in_register(index) { yield } }
          end

          def emit_preserving(*registers)
            @emitter.emit(ASM.push(*registers))
            @loop_jumps.last&.pushed&.push(registers)
            yield
            @loop_jumps.last&.pushed&.pop
            @emitter.emit(ASM.pop(*registers))
          end

          # The counting the two register shapes share: set up, run the body, step on, test.
          # Only what happens to the body differs between them, so only that is passed in.
          #
          # The test is at the end of a pass — an add, a compare and a branch back — which spends
          # no branch out of the loop on the passes that go round. Moving the count into its
          # register sets the flags on the way, so that same instruction shows whether there is a
          # first pass to make at all.
          #
          # +steps+ is the numbers the loop keeps stepped (#held_steps): each register set to
          # nought before the first turn and stepped on as each turn ends.
          def emit_repeat_loop(node, steps: {}, &body)
            return emit_countdown_loop(node, &body) if counts_down?(node)

            top = @emitter.gensym
            done = @emitter.gensym

            @lowering.value(node.count)
            @emitter.emit_number(LoopForm::COUNTER, 0)
            @emitter.emit(ASM.subs_imm(LoopForm::LIMIT, ACC, 0))
            @emitter.emit_branch(:bcond, done, cond: :le)
            steps.each_value { |reg| @emitter.emit_number(reg, 0) }

            @emitter.place_label(top)
            with_loop_jumps(node, done) { @primitives.with_var_in_register(node.index, LoopForm::COUNTER) { yield } }
            emit_steps_on(steps)
            @emitter.emit(ASM.add_imm(LoopForm::COUNTER, LoopForm::COUNTER, 1))
            @emitter.emit(ASM.cmp_reg(LoopForm::COUNTER, LoopForm::LIMIT))
            @emitter.emit_branch(:bcond, top, cond: :lt)
            @emitter.place_label(done)
            @primitives.store_var(LoopForm::COUNTER, node.index)
          end

          # ...and counting down, when nothing reads the index: a pass ends in a subtract and a
          # branch, one instruction fewer again, because the subtract is its own test.
          def emit_countdown_loop(node)
            top = @emitter.gensym
            done = @emitter.gensym

            @lowering.value(node.count)
            @emitter.emit(ASM.subs_imm(LoopForm::COUNTER, ACC, 0))
            @emitter.emit_branch(:bcond, done, cond: :le)

            @emitter.place_label(top)
            with_loop_jumps(node, done) { yield }
            @emitter.emit(ASM.subs_imm(LoopForm::COUNTER, LoopForm::COUNTER, 1))
            @emitter.emit_branch(:bcond, top, cond: :ne)
            @emitter.place_label(done)
          end

          # Where a `break` and a `next` in the loop being written go (IR::LoopJumps): +leave+, past
          # the loop's end, and the turn's end, placed by the block's end just before the count
          # steps on, for a body with a `next`. +pushed+ is the registers a bracket (#emit_preserving)
          # has on the stack at the jump, which it takes off first.
          LoopExits = Data.define(:leave, :turn_end, :pushed)

          def with_loop_jumps(node, leave)
            turn_end = @emitter.gensym if IR::LoopJumps.next_in?(node)
            @loop_jumps.push(LoopExits.new(leave:, turn_end:, pushed: []))
            begin
              yield
            ensure
              @loop_jumps.pop
            end
            @emitter.place_label(turn_end) if turn_end
          end

          def emit_break_repeat(_node) = emit_loop_jump(@loop_jumps.last.leave)
          def emit_next_repeat(_node) = emit_loop_jump(@loop_jumps.last.turn_end)

          # A branch out of the brackets open in the loop's body, each taken off the stack first, the
          # innermost first.
          def emit_loop_jump(label)
            @loop_jumps.last.pushed.reverse_each { |registers| @emitter.emit(ASM.pop(*registers)) }
            @emitter.emit_branch(:b, label)
          end

          # A beat (`every`, `after`) is the plain statements IR::Frames turns it into, emitted
          # through the shared statement emitters. A beat shorter than the frames a pass took
          # fires once and catches up on the next pass rather than several times in one: a
          # bounded lag, against a body running three times where the author wrote it once.
          def emit_beat(node) = IR::Frames.beat_statements(node).each { |statement| @lowering.statement(statement) }

          alias emit_every emit_beat
          alias emit_after emit_beat

          # A routine the frame's sprite work rests on has nothing to do on a scene's copying pass,
          # which draws no sprites (see SceneEntry#emit_unless_scene_is_loading).
          def emit_call(node)
            # A routine called inside a stepped walk may use any register, so the walk's two are
            # kept on the stack around it (#emit_stepped_walk).
            return emit_preserving(Lists::THING, LoopForm::LIMIT) { emit_routine_call(node) } if @lists&.held_walk?

            emit_routine_call(node)
          end

          def emit_routine_call(node)
            return @placement.emit_call_func(node.target) unless SPRITE_WORK_ROUTINE.match?(node.target)

            @scene_entry.emit_unless_scene_is_loading { @placement.emit_call_func(node.target) }
          end

          # A draw_in_order's sort, and a pool's copy of its things into the order it draws them in.
          SPRITE_WORK_ROUTINE = /\A__(draw_order_\d+__sort|stacking_pool_)/

          def emit_raw(node) = @emitter.emit(node.bytes) # Escape hatch: pre-assembled bytes, verbatim
          def emit_halt(_node) = @emitter.emit(ASM.loop_forever)
        end
      end
    end
  end
end
