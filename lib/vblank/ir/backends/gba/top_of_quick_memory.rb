# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # What the build holds back at the top of the quick memory, and where each piece of it goes.
        #
        # The hardware, briefly. The console's quick memory is 32K, and its top 256 bytes belong to
        # the console's own startup code, which keeps the stacks it answers an interrupt on there.
        # Just below them is the game's own stack: every routine pushes where to return to on the
        # way in and takes it back on the way out, and a value with nowhere else to wait waits there
        # too. It grows down, towards everything else.
        #
        # From the top down, then: the console's 256 bytes, the game's stack, and the two routines
        # that divide — this chip has no instruction that divides — copied there at boot when the
        # game divides by something it works out as it runs. Everything below is the variables, the
        # collections and the code kept in the quick memory, and #ceiling is where that ends.
        #
        # It matters which end the divide routines go at. Variables start at the very beginning of
        # the quick memory, and that address is one the chip can name in a single instruction — a
        # rare piece of luck worth keeping, because a program names a variable thousands of times
        # and names a divide routine a handful. Putting a routine there instead pushed every
        # variable past the single-instruction address and cost one game an extra 5,700 bytes of
        # code, all of it in variable reads.
        #
        # How much stack. A game's stack, measured on the console with every scene held and played,
        # goes a few dozen bytes below where its game loop keeps it — while the build used to hold
        # back the whole 4K for it. So a game gets DEFAULT_STACK_BYTES, many times what any game
        # measured, unless its deepest chain of calls needs more (see .stack_needed), and a game that
        # sets how much it wants (`stack_room:`) gets exactly that. Too little is not an error
        # anything can see: the stack walks down into the game's own code and lists and writes over
        # them.
        #
        # The interrupt stack is the other one in those 256 BYTES, and it is small. When the console
        # stops the game to answer an interrupt, it switches to a stack of its own, which starts 96
        # bytes below the top and grows down towards the game's. The console's own handler saves 24
        # bytes there and ours saves 36 more, which leaves 100 before it reaches the game's stack
        # (HANDLER_OWN_BYTES).
        # A timer's `on_tick` runs there, and so does a bend in a game with no frame (in a game
        # with one, the rows are worked out after the frame wakes the game, on the game's stack).
        # Each routine one of those calls costs more: measured on the console, a handler could
        # call 25 routines deep and the 26th wrote over the return addresses at the top of the
        # game's stack, and the game went wrong. So a handler that calls routines gets room for
        # them: the game's own stack starts that much lower (#stack_starts_at, which the boot code
        # sets), and the gap is the interrupt stack's to grow into.
        #
        # A timer's handler that lets the blank and the sound driver in while it runs is the
        # exception: it runs on the game's own stack, so its calls are counted in the game's stack
        # room instead (.nested_handler_bytes), on top of what the game loop asked for.
        #
        # The routine that fills a face of a place goes below the divide routines, for a game that
        # draws a place (see Faces): it runs once for every pixel of every face, and from the
        # cartridge each of its instructions would wait on the cartridge to be read.
        TopOfQuickMemory = Data.define(:ceiling, :divide_at, :divide_fix_at, :fill_face_at, :stack_bytes,
                                       :stack_starts_at)

        class TopOfQuickMemory
          include Console::Hardware

          END_OF_QUICK = IWRAM_START + IWRAM_SIZE

          # The console's own, at the very top.
          CONSOLE_BYTES = 256

          # The interrupt stack inside those: it starts this far below the top, and the console's
          # handler saves r0-r3, r12 and lr there and ours the registers in GBA::IRQ_SAVED_REGS.
          INTERRUPT_STACK_BELOW_TOP_BYTES = 96
          CONSOLE_HANDLER_SAVES_BYTES = 24
          DISPATCHER_SAVES_BYTES = 36

          # What is left of the console's bytes once the two have saved theirs, before the
          # interrupt stack reaches the game's: room for what a handler does itself, which
          # .interrupt_room_needed does not count. Of it a handler whose code copies keeps
          # HANDLER_COPY_BYTES on the stack at most, at any depth of calls: the fill's colour word
          # (Primitives#with_fill_word_saved) and the interrupt switch while a copy is set up
          # (Primitives#with_copy_setup_held). The rest is for the values a long expression leaves
          # waiting there.
          HANDLER_OWN_BYTES = CONSOLE_BYTES - INTERRUPT_STACK_BELOW_TOP_BYTES - CONSOLE_HANDLER_SAVES_BYTES -
                              DISPATCHER_SAVES_BYTES
          HANDLER_COPY_BYTES = 8

          # The stack room a game gets unless its calls nest deeper or it sets otherwise.
          DEFAULT_STACK_BYTES = 1024

          # What one call deeper costs the stack, held at its dearest: the return address, and the
          # values a counted loop keeps safe around its body. The floor is for the console's own
          # routines a game calls (waiting for the screen, unpacking a picture), which work on the
          # game's stack, and for the values a long expression leaves waiting.
          STACK_BYTES_PER_CALL = 16
          STACK_FLOOR_BYTES = 256

          # The most stack room there can be, asked for or worked out: half of the quick memory.
          MOST_STACK_BYTES = 16_384

          # A game whose calls go round in a circle has no deepest chain to count, so it gets twice
          # the usual room, and can ask for more.
          UNBOUNDED_STACK_BYTES = 2 * DEFAULT_STACK_BYTES

          # The layout for +program+. +stack_room+ is the bytes a game asked for its stack, or nil
          # for the build to decide; +divides+ and +divides_fractions+ whether it needs each divide
          # routine, and +fills_faces+ whether it needs the routine that fills a face (+lights_faces+
          # whether it needs that routine's larger form, that lights them too, +stretch_runs+ which of
          # its runs of whole stretches it has, Faces.stretch_runs, and +see_through_runs+ which of
          # those have a twin for see-through pictures, Faces.see_through_runs).
          def self.for(program, stack_room: nil, divides: false, divides_fractions: false, fills_faces: false,
                       lights_faces: false, stretch_runs: Faces::STRETCH_RUNS, see_through_runs: [])
            stack = stack_room || stack_needed(program).clamp(DEFAULT_STACK_BYTES, MOST_STACK_BYTES)
            stack += nested_handler_bytes(program)
            starts_at = END_OF_QUICK - CONSOLE_BYTES - interrupt_room_needed(program)
            fix_at = starts_at - stack - (divides_fractions ? Divide::FIX_ROUTINE_BYTES : 0)
            divide_at = fix_at - (divides ? Divide::ROUTINE_BYTES : 0)
            fill_bytes = Faces.routine_bytes(lit: lights_faces, runs: stretch_runs, see_through_runs: see_through_runs)
            fill_at = divide_at - (fills_faces ? fill_bytes : 0)
            new(ceiling: fill_at, divide_at: (divide_at if divides), divide_fix_at: (fix_at if divides_fractions),
                fill_face_at: (fill_at if fills_faces), stack_bytes: stack, stack_starts_at: starts_at)
          end

          # Whether the game's stack starts somewhere other than where the console puts it, so the
          # boot code has to set it.
          def stack_moved? = stack_starts_at != END_OF_QUICK - CONSOLE_BYTES

          # What each piece held back takes, in bytes: the console's own with the interrupt
          # stack's room, the divide routines, and the routine that fills a face.
          def console_bytes = END_OF_QUICK - stack_starts_at
          def divide_bytes = below_stack - divide_bottom
          def fill_face_bytes = divide_bottom - ceiling

          # The quick memory is full: the variables, +variables+ bytes, ran +over+ bytes into the
          # far end, which holds +kept+ bytes of lists, tables and buffers. The author is told
          # what takes the room, piece by piece, and what to change.
          def overrun_message(over:, variables:, kept:)
            pieces = [["the variables", variables], ["the lists and tables in it", kept],
                      ["the routine that fills the faces of a place", fill_face_bytes],
                      ["the routines that divide", divide_bytes], ["the stack", stack_bytes],
                      ["the part that the console keeps", console_bytes]].reject { |_, bytes| bytes.zero? }
            listed = pieces.map { |name, bytes| "#{name} (#{size_words(bytes)})" }
            quick = Messages::PlainWords::QUICK_MEMORY
            "The game does not fit in the #{quick}. It needs #{size_words(over)} more than the " \
              "#{size_words(IWRAM_SIZE)} that the #{quick} has. The #{quick} holds these parts of the game: " \
              "#{listed[0...-1].join(', ')}, and #{listed.last}. To make the game fit, use fewer variables. " \
              "Or keep the same numbers in a list. The build can move a list to the roomier memory." \
              "#{fill_face_advice}"
          end

          private

          def below_stack = stack_starts_at - stack_bytes
          def divide_bottom = divide_at || divide_fix_at || below_stack

          # A game that fills faces can make that routine smaller (Faces.routine_bytes).
          def fill_face_advice
            return "" if fill_face_bytes.zero?

            " Or draw the places with fewer `perspective:` settings. Each setting makes the routine that " \
              "fills the faces larger. A see-through picture drawn in perspective makes it larger again."
          end

          # Bytes as a short size: whole KB where it is exact, one decimal otherwise, and plain
          # bytes under 1KB, as the build's other sizes are written (Guardrails::IwramBudget).
          def size_words(bytes)
            return "#{bytes}B" if bytes < 1024

            kb = bytes / 1024.0
            kb == kb.round ? "#{kb.round}KB" : "#{format('%.1f', kb)}KB"
          end

          # The stack the deepest chain of calls needs, from the game loop's body: the longest run of
          # routines each calling the next. What the console runs on an interrupt is not counted
          # here, since it runs on the console's own stack (see .interrupt_room_needed).
          #
          # A timer's handler that waits runs on the game's stack, from any wait, and again inside its
          # own wait (FrameBoundaryCalls): calls going round in a circle, which get the room for those.
          def self.stack_needed(program)
            depth = deepest_call_depth(program, program.walk.select { |node| node.kind == :loop })
            return UNBOUNDED_STACK_BYTES if depth == Float::INFINITY
            return UNBOUNDED_STACK_BYTES if boundary_plan(program).waiting.any?

            STACK_FLOOR_BYTES + (depth * STACK_BYTES_PER_CALL)
          end

          # The room below the console's 256 bytes that the interrupt stack needs, past the
          # HANDLER_OWN_BYTES the console leaves it: the deepest chain of calls from a timer's
          # handler, or from a bend worked out a line at a time, each call held at its dearest, and
          # the most any handler saves around itself (FrameBoundaryCalls::SavedState#bytes). The
          # HANDLER_OWN_BYTES stay for what a handler does itself, HANDLER_COPY_BYTES among them.
          # A handler that calls nothing needs none, which is every
          # game that does not write one that does, so the game's stack stays where it always was.
          def self.interrupt_room_needed(program)
            nested = nests_timer_handlers?(program)
            bodies = nested ? interrupt_bodies(program) - nested_handler_bodies(program) : interrupt_bodies(program)
            depth = deepest_call_depth(program, bodies)
            return UNBOUNDED_INTERRUPT_BYTES if depth == Float::INFINITY

            saved = nested ? 0 : (boundary_plan(program).for_handler.values.map(&:bytes).max || 0)
            (depth * STACK_BYTES_PER_CALL) + saved + (nested ? NESTED_INTERRUPT_BYTES : 0)
          end

          # What the game's stack needs for the timer handlers that let the blank in
          # (GBA#emit_nested_timer_handler): they run on the game's own stack, from whatever depth
          # the game loop had reached when the tick came. So their calls, the state they save
          # (FrameBoundaryCalls::SavedState#bytes), the link register the handler pushes and what a
          # handler does itself (HANDLER_OWN_BYTES) come on top of the loop's own deepest point.
          # None for a game that does not nest, whose handlers run on the interrupt stack.
          def self.nested_handler_bytes(program)
            return 0 unless nests_timer_handlers?(program)

            depth = deepest_call_depth(program, nested_handler_bodies(program))
            return UNBOUNDED_STACK_BYTES if depth == Float::INFINITY

            saved = boundary_plan(program).for_handler.values.map(&:bytes).max || 0
            (depth * STACK_BYTES_PER_CALL) + saved + HANDLER_OWN_BYTES + LINK_REGISTER_BYTES
          end

          LINK_REGISTER_BYTES = 4

          def self.nested_handler_bodies(program)
            interrupt_bodies(program).select { |node| node.kind == :on_timer }
          end
          private_class_method :nested_handler_bodies

          # A timer's handler lets the screen's interrupt and the sound driver's in while it runs
          # (GBA#emit_nested_timer_handler), where the game has a sound driver on interrupts. The
          # interrupt that comes in saves the console's 24 bytes and the dispatcher's 36 on the
          # interrupt stack again, and the handler keeps the status it was in and the interrupts
          # it had on (8 bytes) there while it runs.
          NESTED_INTERRUPT_BYTES = CONSOLE_HANDLER_SAVES_BYTES + DISPATCHER_SAVES_BYTES + 8

          def self.nests_timer_handlers?(program)
            return false unless Tunes.effect_interrupt_rate(program)

            interrupt_bodies(program).any? { |node| node.kind == :on_timer }
          end

          def self.boundary_plan(program) = FrameBoundaryCalls.plan(program)
          private_class_method :boundary_plan

          # A handler whose calls go round in a circle can go as deep as any such circle may
          # (IR::SelfCalls::MOST_CALLS), and calls others from there.
          UNBOUNDED_INTERRUPT_BYTES = (IR::SelfCalls::MOST_CALLS * STACK_BYTES_PER_CALL) + STACK_FLOOR_BYTES

          # The trees the console runs on an announcement: every bending background's block
          # and every timer's tick body. There is no one node standing for all of it the way
          # a routine has one, so the pieces are gathered.
          #
          # A bend in a paced program is not among them: its block runs in the frame like
          # ordinary code, into a table, and what the announcement then does is read one
          # number out of it (see {BendForm}). Nor is a timer's handler that waits, which runs on the
          # game's stack (FrameBoundaryCalls).
          def self.interrupt_bodies(program)
            kinds = BendForm.rows_per_scanline?(program) ? %i[scroll_rows on_timer] : %i[on_timer]
            waiting = boundary_plan(program).waiting.values
            program.walk.select { |node| kinds.include?(node.kind) && waiting.none? { |handler| handler.equal?(node) } }
          end

          # How many calls deep the deepest of +roots+ goes.
          def self.deepest_call_depth(program, roots)
            bodies = program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
            roots.map { |root| call_depth(root, bodies, {}, Set.new) }.max || 0
          end
          private_class_method :deepest_call_depth

          # How many calls deep +node+ goes, or infinity where a routine is reached again while it is
          # still being counted — calls going round in a circle.
          def self.call_depth(node, bodies, known, open)
            node.walk.flat_map(&:callees).uniq.map do |name|
              next 1 unless (body = bodies[name])
              next Float::INFINITY if open.include?(name)

              known[name] ||= begin
                open << name
                1 + call_depth(body, bodies, known, open)
              ensure
                open.delete(name)
              end
            end.max || 0
          end
          private_class_method :call_depth
        end
      end
    end
  end
end
