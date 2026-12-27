# frozen_string_literal: true

require_relative "tiled_display"

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error for a `call` inside an `inside` block, to a routine that draws:
        #
        # > `inside` clips what it draws, but <how the routine is called>, outside any area.
        # > `:<routine>` draws with `<verb>`, directly or through another routine it calls, so that
        # > drawing will not stay inside this area on the <console>. The interpreter clips it here;
        # > the <console> does not.
        #
        # The part about how the routine is called reads "`call :<routine>` calls a routine built
        # once", or, for a call that picks one routine from several, "this `call` can pick
        # `:<routine>`, a routine built once".
        #
        # On some consoles a routine is built once, apart from every place that calls it, so an
        # area round the call cannot reach the drawing inside the routine. The game would draw
        # outside the area there and inside it everywhere else. To fix this, put
        # `inside x, y, w, h do ... end` inside the routine itself. Then the area holds wherever
        # the routine runs. Consoles that keep the area as the game runs are not refused.
        #
        #--
        # `inside` clips what it draws, but only what it draws directly. A `call` to
        # a routine is a branch to code built once, outside any area — so a routine
        # that draws, called from inside an `inside` block, stays clipped in the
        # reference interpreter (which re-checks the area every time it runs the
        # routine) but not on the console (which bakes the clip into the routine's
        # own instructions wherever that routine happens to be lowered, never at the
        # call site). The two backends would show a different picture, and nothing
        # crashes to say so.
        #
        # Refusing the combination is the fix: an author can always move the
        # `inside` block inside the routine itself, so the clip travels with the
        # routine everywhere it's called from instead of living at one call site.
        #
        # Only a console that bakes the clip in this way is the hazard. The others keep
        # the area as numbers in memory while the game runs, which every drawing routine
        # reads wherever it was built (a Super FX routine is handed them too), so a
        # routine called inside an area is clipped there exactly as the interpreter clips
        # it (Console::Description#area_clips_called_routines). Their builds are not refused.
        #++
        class CallInsideArea
          NAME = :call_inside_area
          PLAIN_NAME = "a routine called inside an area"
          TOPIC = :backgrounds

          # Every draw op `inside` actually clips on the console — see
          # IR::Backends::GBA::Lowering#draw_area and the framebuffer clip bounds it
          # feeds. Kept apart from TiledDisplay::BITMAP_DRAWS, which means a different
          # thing (what a tiled screen never shows), though today the two hold the same
          # draws.
          CLIPPED_DRAWS = %i[pixel fill_rect draw_rect_at draw_column_at
                              blit blit_pose clear_screen draw_text draw_digit].freeze

          # The two ways of calling a routine: by its name, and picked by number from a list.
          CALLS = %i[call call_one_of].freeze

          def detect(program)
            console = program.described_console
            return [] if console.area_clips_called_routines

            funcs = program.each.select { |node| node.kind == :func }.to_h { |func| [func.name, func] }

            program.each.select { |node| node.kind == :inside }.flat_map do |area|
              calls_that_draw(area, funcs).map do |call_node, target, drawn_by|
                Finding.new(check: NAME, severity: :error,
                            message: message(call_node, target, drawn_by, console.title), node: call_node)
              end
            end
          end

          private

          # Every call inside +area+'s block that can reach a routine that draws — with the
          # first such routine and the draw that convicts it.
          def calls_that_draw(area, funcs)
            area.children.flat_map { |child| find_calls(child) }.filter_map do |call_node|
              hits = call_node.callees.filter_map do |target|
                drawn_by = unclipped_draw_in_func_named(target, funcs)
                [target, drawn_by] if drawn_by
              end
              [call_node, *hits.first] unless hits.empty?
            end
          end

          # Every call in a subtree — descends into `:if`/`:loop`/`:repeat`
          # bodies (real children of the `inside` block) and an `.else`, never
          # into a `:func` definition (there isn't one inside a block; funcs are
          # top-level).
          def find_calls(node)
            calls = CALLS.include?(node.kind) ? [node] : []
            calls + node.statement_bodies.flat_map { |child| find_calls(child) }
          end

          # Does the func named +name+ draw on the bitmap screen outside any area of its
          # own — directly, or through a routine it calls, however many hops away?
          # Returns the draw node (for the message), or nil. +seen+ stops a call
          # cycle.
          #
          # A draw the routine itself wraps in `inside` is not the hazard: that area is
          # baked into the routine's own instructions, so the console clips it there
          # exactly as the interpreter does — it is the fix this check recommends, and
          # a game that already did it must not be told to do it again.
          def unclipped_draw_in_func_named(name, funcs, seen = Set.new)
            return nil if seen.include?(name)

            func = funcs[name] or return nil

            unclipped_draw_in(func, funcs, seen | Set[name])
          end

          def unclipped_draw_in(node, funcs, seen)
            return nil if node.kind == :inside
            return node if CLIPPED_DRAWS.include?(node.kind)
            if CALLS.include?(node.kind)
              return node.callees.lazy.filter_map { |target| unclipped_draw_in_func_named(target, funcs, seen) }.first
            end

            node.statement_bodies.each do |child|
              hit = unclipped_draw_in(child, funcs, seen)
              return hit if hit
            end
            nil
          end

          def message(call_node, target, drawn_by, console_title)
            verb = TiledDisplay.verb_for(drawn_by)
            calls = if call_node.kind == :call
                      "`call :#{target}` calls a routine built once"
                    else
                      "this `call` can pick `:#{target}`, a routine built once"
                    end
            "`inside` clips what it draws, but #{calls}, " \
              "outside any area. `:#{target}` draws with `#{verb}`, directly or through " \
              "another routine it calls, so that drawing will not stay inside this area on " \
              "the #{console_title}. The interpreter clips it here; the #{console_title} does not.\n\n" \
              "Put `inside x, y, w, h do ... end` inside `:#{target}` itself instead. Then the " \
              "clip applies everywhere that routine runs, not only from this one call."
          end
        end
      end
    end
  end
end
