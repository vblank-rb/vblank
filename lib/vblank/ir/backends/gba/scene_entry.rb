# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # What has to happen once as a scene takes over, and not on every frame it runs.
        #
        # A scene's own routine is reached on every frame it is the active state, so anything
        # in it that sets the console UP rather than moving what is already there has to be
        # guarded: sending its scenery's maps and pictures, sending its sprites' pictures.
        # Both are a copy, and both throw away whatever the game has done since if repeated.
        #
        # The guard is a note in memory saying whose scenery, or whose sprite pictures, are
        # up: a scene number counting from 1, so that 0 means nobody's. A scene taking over
        # finds a number that is not its own, does the work and writes its own; a scene
        # already running finds its own and skips it — one compare a frame. This is the one
        # place that numbers the scenes, keeps those notes and clears them, because the way
        # this has gone wrong before is one part of the console build forgetting to clear a
        # note another part kept: after a scene with nothing of its own, and after a change to
        # a screen of another kind.
        class SceneEntry
          # The notes, one per kind of thing a scene puts up as it takes over, and one for which
          # scene ran last (see #emit_return_on_arrival_pass).
          MARKERS = { scenery: :_scene_scenery, art: :_scene_art, pass: :_scene_pass, backdrop: :_scene_backdrop }.freeze

          # Which scenes' pictures and colors are still in memory, a bit each
          # (ScreenLayout#scene_copy).
          COPIES_IN_PLACE = :_scene_copies_in_place

          def initialize(emitter:, primitives:)
            @emitter = emitter
            @primitives = primitives
            @numbers = {}
            @layout = nil
          end

          attr_writer :layout

          # Run the block's code only on the frame +scene+ takes over: when the +marker+ note
          # names some other scene, or nobody's.
          def emit_once_on_arrival(marker, scene)
            number = scene_number(scene)
            emit_unless_holds(MARKERS.fetch(marker), number) do
              yield
              @primitives.store_word_immediate(number, @primitives.var_addr(MARKERS.fetch(marker)))
            end
          end

          # Note +scene+'s +marker+ things as up, part way through the arrival that puts them up,
          # for what reads the note from an interrupt (Raster#emit_bends_on_arrival). The arrival
          # writes it again as it ends.
          def emit_note_up(marker, scene)
            @primitives.store_word_immediate(scene_number(scene), @primitives.var_addr(MARKERS.fetch(marker)))
          end

          # Run the block, +scene+'s copy of its sprite pictures and colors, where they are not in
          # memory already, and note the scene up either way. A scene whose ScreenLayout::SceneCopy
          # has no bit is copied each time it takes over.
          def emit_once_art_copied(scene)
            copy = @layout.screen.scene_copy(scene)
            unless copy.bit
              return emit_once_on_arrival(:art, scene) do
                yield
                emit_copies_replaced(copy.replaces)
              end
            end

            kept = @emitter.gensym
            @primitives.load_var(ACC, COPIES_IN_PLACE)
            @emitter.emit(ASM.tst_imm(ACC, 1 << copy.bit))
            @emitter.emit_branch(:bcond, kept, cond: :ne)
            yield
            emit_copies_replaced(copy.replaces, set: 1 << copy.bit)
            @emitter.place_label(kept)
            @primitives.store_word_immediate(scene_number(scene), @primitives.var_addr(MARKERS.fetch(:art)))
          end

          # Run the block's code only while +scene+'s pictures and colors are in memory.
          def emit_if_art_in_place(scene, &)
            copy = @layout.screen.scene_copy(scene)
            return emit_if_scene_up(:art, scene, &) unless copy.bit

            emit_unless_art_bit(copy.bit, clear: true, &)
          end

          # ...and the other way round.
          def emit_unless_art_in_place(scene, &)
            copy = @layout.screen.scene_copy(scene)
            return emit_unless_scene_up(:art, scene, &) unless copy.bit

            emit_unless_art_bit(copy.bit, clear: false, &)
          end

          # Run the block's code only while +scene+'s +marker+ things are the ones up — for work
          # done outside the scene that touches what it put up, like a tint rewriting the colours
          # of a layer the scene owns.
          def emit_if_scene_up(marker, scene, &) = emit_if_var_names_scene(MARKERS.fetch(marker), scene, &)

          # ...and the other way round: the block's code only while some other scene's +marker+
          # things are up, or nobody's, which is when #emit_once_on_arrival sends them.
          def emit_unless_scene_up(marker, scene, &) = emit_unless_holds(MARKERS.fetch(marker), scene_number(scene), &)

          # The same, reading the scene from +var+, a copy of a note or a scene named outright
          # (#emit_marker_copy_into, #emit_scene_number_into): for a routine called both where
          # the note records whose things are up and where a scene is taking over before it does.
          def emit_if_var_names_scene(var, scene)
            @primitives.load_var(ACC, var)
            @emitter.emit(ASM.cmp_imm(ACC, scene_number(scene)))
            skip = @emitter.gensym
            @emitter.emit_branch(:bcond, skip, cond: :ne)
            yield
            @emitter.place_label(skip)
          end

          # Copy the +marker+ note into +var+.
          def emit_marker_copy_into(var, marker)
            @primitives.load_var(ACC, MARKERS.fetch(marker))
            @primitives.store_var(ACC, var)
          end

          # Write +scene+'s number into +var+.
          def emit_scene_number_into(var, scene)
            @primitives.store_word_immediate(scene_number(scene), @primitives.var_addr(var))
          end

          # Mark nobody's +marker+ things as up — for a scene with none of its own, which still
          # takes the last scene's down (see IR::SceneHandover::Arrival).
          def emit_clear_marker(marker)
            @primitives.store_word_immediate(0, @primitives.var_addr(MARKERS.fetch(marker)))
          end

          # Mark nothing as up at all. At power-on, since the console makes no promise about
          # its memory and a stale number would make the first scene skip putting its things
          # up; and wherever the display is set up again for a screen of another kind, which
          # sends its pictures afresh. Only the notes some scene uses are written, so a game
          # with no scenes of its own emits nothing here.
          def emit_clear_used_markers
            emit_clear_marker(:scenery) if scenery_by_scene?
            emit_clear_marker(:art) if @layout.screen.scene_art?
            @primitives.store_word_immediate(0, @primitives.var_addr(COPIES_IN_PLACE)) if @layout.screen.keeps_scene_copies?
          end

          # The same at power-on, and the note of which scene ran last as well: none has yet.
          # That one is not cleared for a screen of another kind, since a scene arriving on one
          # was still handed over to.
          def emit_clear_markers_at_power_on
            emit_clear_used_markers
            emit_clear_marker(:pass) if handover.any_loads_first?
          end

          # End the pass a scene that loads first is handed over on, once its pictures are up, by
          # returning from its routine before its own work: the copy has that pass to itself (see
          # IR::SceneHandover::Arrival#loads_first?). The note records which scene ran last, so the
          # next pass finds its own number and goes on into the scene's work. A note of nobody's
          # is power-on, where nothing handed over and the work starts on the first pass.
          #
          # Every other scene writes its own number there, so a scene that comes back after it
          # is handed over to again. That is one store a frame, and only in a game where some
          # scene loads first.
          def emit_return_on_arrival_pass(scene)
            number = scene_number(scene)
            unless handover.arrival(scene).loads_first?
              emit_note_ran_last(number) if handover.any_loads_first?
              return
            end

            emit_unless_holds(MARKERS.fetch(:pass), number) do
              at_power_on = @emitter.gensym
              @emitter.emit(ASM.cmp_imm(ACC, 0)) # the note, still in hand from the compare
              @emitter.emit_branch(:bcond, at_power_on, cond: :eq)
              emit_note_ran_last(number)
              @emitter.emit(ASM.pop(15)) # pop {pc}: return, as the routine's own end does
              @emitter.place_label(at_power_on)
              emit_note_ran_last(number)
            end
          end

          # Run the block's code unless the pass about to start is a scene's copy. The game chose a scene
          # that loads first, and it has not run yet: it was not the last to, and a note of
          # nobody's is power-on, where its work starts on the first pass. That pass shows nothing
          # new and the pictures are not in video memory yet, so the frame's sprite work is left for
          # the pass after, which finds the same numbers. A game none of whose scenes load first
          # emits nothing here.
          def emit_unless_scene_is_loading
            choices = handover.choices_loading_first
            return yield if choices.empty?

            past = @emitter.gensym
            choices.each do |var, value, scene|
              next_choice = @emitter.gensym
              @primitives.load_var(ACC, var)
              @emitter.emit(ASM.cmp_imm(ACC, value))
              @emitter.emit_branch(:bcond, next_choice, cond: :ne)
              @primitives.load_var(ACC, MARKERS.fetch(:pass))
              @emitter.emit(ASM.cmp_imm(ACC, scene_number(scene)))
              @emitter.emit_branch(:bcond, next_choice, cond: :eq)
              @emitter.emit(ASM.cmp_imm(ACC, 0))
              @emitter.emit_branch(:bcond, past, cond: :ne)
              @emitter.place_label(next_choice)
            end
            yield
            @emitter.place_label(past)
          end

          # Run the block's code unless +var+ holds +value+. The cost when it does is the
          # compare and the branch.
          def emit_unless_holds(var, value)
            @primitives.load_var(ACC, var)
            @emitter.emit(ASM.cmp_imm(ACC, value))
            skip = @emitter.gensym
            @emitter.emit_branch(:bcond, skip, cond: :eq)
            yield
            @emitter.place_label(skip)
          end

          private

          # Clear the bits of the scenes a copy wrote over, and set those of the scene it copied.
          def emit_copies_replaced(replaces, set: 0)
            return if replaces.zero? && set.zero?

            @primitives.load_var(ACC, COPIES_IN_PLACE)
            unless replaces.zero?
              @emitter.emit_number(TMP, replaces)
              @emitter.emit(ASM.bic_reg(ACC, ACC, TMP))
            end
            @emitter.emit(ASM.orr_imm(ACC, ACC, set)) unless set.zero?
            @primitives.store_var(ACC, COPIES_IN_PLACE)
          end

          # Run the block's code where +bit+ is set in the note, with +clear+, or clear without it.
          def emit_unless_art_bit(bit, clear:)
            @primitives.load_var(ACC, COPIES_IN_PLACE)
            @emitter.emit(ASM.tst_imm(ACC, 1 << bit))
            skip = @emitter.gensym
            @emitter.emit_branch(:bcond, skip, cond: clear ? :eq : :ne)
            yield
            @emitter.place_label(skip)
          end

          # The number +scene+'s notes hold, counting from 1 in the order scenes are first met.
          def scene_number(scene) = (@numbers[scene] ||= @numbers.size + 1)

          # Write +number+ as the scene that ran last.
          def emit_note_ran_last(number)
            @primitives.store_word_immediate(number, @primitives.var_addr(MARKERS.fetch(:pass)))
          end

          def scenery_by_scene? = @layout.screen.picture.scenery.any? { |bg| handover.on_arrival?(bg) }

          def handover = @layout.screen.handover
        end
      end
    end
  end
end
