# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        class Lowering
          # The game's light (`spotlight`): the routine that works out every row's two edges
          # from the light's own statements, as the interpreter does
          # (Reference#work_out_shade), and the places it is called. Runtime::Light darkens the
          # picture with them. Mixed into Lowering.
          #
          # ### The rows are worked out only where they can have changed
          #
          # The routine is called as each wait ends, and asks how dark the light is. Rows are
          # worked out only where that darkens anything, and where a number the edges are worked
          # out from (IR::LightScenes.span_vars) is another than the rows were last worked out
          # for. Otherwise the rows kept are the rows it would work out again, since a shape reads
          # only the game's numbers and tables. A light that is off or stands still then costs a
          # few instructions a pass, where working the rows out is a few dozen a row.
          #
          # This is what the Advance does (GBA::Raster#emit_stage_light_rows). The numbers are
          # compared here, after everything that changes them: the screen's count of frames and
          # the timers' handlers have both run by then (Lowering#emit_wait_vblank).
          #
          # Only a light that leaves full black outside it is made: each darkness a game asks
          # for must be 0 or 100 (LightDarkness), unless the light shows nothing outside it.
          module Light
            # The routine that works the light's rows out.
            WORK_OUT = "game light"

            PART_PARTLY_DARK = "a partly dark light"

            # The light the build of +program+ makes, or nil: its light, where a run reaches a
            # line that names it (IR::Reach.reachable_nodes). One written only where no run
            # goes is not made, so it stops no build and keeps no colour. The interpreter shines
            # that one from the start all the same: the two can agree once a partly dark light is
            # made, since a game may keep one from this console with `built_for?`.
            def self.made_of(program)
              light = IR::LightScenes.light_of(program) or return
              light if IR::Reach.reachable_nodes(program).any? { |node| node.equal?(light) }
            end

            # What +program+'s light leaves outside it: :black, :backdrop for one that shows
            # nothing there, or nil for a game whose build makes no light.
            def self.outside_of(program)
              light = made_of(program) or return
              light.shuts_out ? :backdrop : :black
            end

            private

            def light
              return @light if defined?(@light)

              @light = Light.made_of(@program)
            end

            # The tables the light's rows are read from, which the plan does not list for a light
            # first written in a routine nothing calls.
            def light_tables_read
              return [] unless light

              names = light.walk.select { |node| node.kind == :table_get }.map(&:name)
              @plan.tables.values.select { |table| names.include?(table.name) }
            end

            # Whether the light keeps a palette entry of its own, so the game has one less.
            def keeps_light_entry? = Light.outside_of(@program) == :black

            def refuse_partly_dark_light!
              return unless keeps_light_entry?

              fault = LightDarkness.new(@program, @plan).fault or return
              where = fault.line ? "#{Messages::AuthorSource.file_and_line(fault.line)}: " : ""
              darkness = fault.darkness
              words = darkness ? partly_dark_words(darkness) : unknown_darkness_words
              raise NotMadeYet.new(where + words, part: PART_PARTLY_DARK)
            end

            def partly_dark_words(darkness)
              default = darkness == Builder::Spotlights::DARK_UNSAID
              named = default ? " A `spotlight` that names no `dark:` is #{darkness}." : ""
              "This light can be partly dark: its darkness can be #{darkness}.#{named} " \
                "#{CONSOLE.title} does not make a partly dark light yet. It makes a light " \
                "that is fully black outside. To fix this, write `dark: 100`."
            end

            def unknown_darkness_words
              "The build cannot tell how dark this light can be. #{CONSOLE.title} makes a " \
                "light that is fully black outside, so each darkness must be 0 or 100. To " \
                "fix this, write a number here, 0 or 100, and the game can build."
            end

            def emit_light_start = (@asm.call("rt_light_start") if light)

            def emit_light_work_out_call = (@asm.call(WORK_OUT) if light)

            # The switch the scenes set, read as the pass ends and before the wait, where the
            # interpreter reads it (Reference#advance_frame).
            def emit_light_scene_switch
              return unless light && IR::LightScenes.switches?(@program)

              @asm.mov(:eax, number_at(IR::LightScenes::ON))
              @asm.mov(runtime_at(Runtime::Light::SCENE_ON), :eax)
            end

            def emit_light_routine
              return unless light

              emit_own_routine(WORK_OUT) do
                with_numbers_kept([light]) do
                  emit_light_on
                  emit_light_rows_where_changed
                end
              end
            end

            # Where the light is on, its rows worked out if they never were, or if a number they
            # are worked out from has changed since they were: that number is then kept.
            def emit_light_rows_where_changed
              filled = runtime_at(Runtime::Light::FILLED)
              kept = IR::LightScenes.span_vars(light).to_h do |name|
                [name, X86.mem(nil, @memory.reserve("the light's rows from #{name}", 4), size: 32)]
              end
              changed = fresh_label("light_changed")
              done = fresh_label("light_rows_done")
              @asm.cmp(runtime_at(Runtime::Light::ON), 0)
              @asm.je(done)
              @asm.cmp(filled, 0)
              @asm.je(changed)
              kept.each do |name, last|
                @asm.mov(:eax, number_at(name))
                @asm.cmp(:eax, last)
                @asm.jne(changed)
              end
              @asm.jmp(done)
              @asm.label(changed)
              kept.each do |name, last|
                @asm.mov(:eax, number_at(name))
                @asm.mov(last, :eax)
              end
              @asm.mov(filled, 1)
              emit_light_rows
              @asm.label(done)
            end

            # Each row in turn: its number, the light's statements, then its two edges.
            def emit_light_rows
              counter = runtime_at(Runtime::Light::ROW)
              again = fresh_label("light_row")
              @asm.mov(counter, 0)
              @asm.label(again)
              @asm.mov(:eax, counter)
              @asm.mov(number_at(light.row), :eax)
              light.children.each { |child| emit_statement(child) }
              emit_value(light.left)
              @asm.push(:eax)
              emit_value(light.right)
              @asm.pop(:ecx)
              @asm.mov(:ebx, counter)
              @asm.call("rt_light_row")
              @asm.inc(counter)
              @asm.cmp(counter, @memory.screen.height)
              @asm.jl(again)
            end

            # On where the darkness comes to any sixteenth at all.
            def emit_light_on
              on = runtime_at(Runtime::Light::ON)
              done = fresh_label("light_off")
              emit_value(light.amount)
              @asm.mov(on, 0)
              @asm.cmp(:eax, Runtime::Light::LOWEST_DARKNESS)
              @asm.jl(done)
              @asm.mov(on, 1)
              @asm.label(done)
            end
          end
        end
      end
    end
  end
end
