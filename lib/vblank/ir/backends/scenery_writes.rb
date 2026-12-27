# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # The writes to a background that every cartridge lowering writes alike (the Color's, the
      # Super Nintendo's, the Genesis's and the PlayStation's): which declaration a change to a
      # background goes to, and what a background is told as it goes up. Where the labels go and
      # what is tested is the program's; how a label, a jump and a store are written is each
      # processor's. Written out in each lowering, the copies were the same but for the console's
      # name for a fresh label.
      #
      # What the lowering supplies: the ControlFlow hooks fresh_label, place_label, jump,
      # jump_unless, keep_local and statement, its plan (@plan, LoweringPlan),
      # #emit_scroll_background_on and #emit_bar_placed_on for a background it has put up, and, for
      # #for_background, @scene, the variable the scene up is kept in, and @lowering_scene, the
      # scene whose routine is being written, or nil.
      module SceneryWrites
        # The declared background a scroll, a changed cell or a map handed over names, as the routine being written
        # sees it (LoweringPlan#background_named); nil where that cannot be told while the game is built.
        def background_declared_for(node) = @plan.background_named(node, scene: @lowering_scene)

        # +node+'s change made to the background it names (#background_declared_for), yielded to the block. Where
        # that is not known while the game is built (a change outside every scene's routine, to a name several
        # scenes declare), the change is made to the one of the scene up when it runs, each scene its own branch.
        def for_background(node)
          bg = background_declared_for(node)
          return yield(bg) if bg

          @plan.scenes.each do |scene, number|
            own = @plan.handover.arrival(scene).scenery.find { |declared| declared.name == node.name }
            next unless own

            other = fresh_label("not_scene")
            jump_unless(Build.binop(:==, Build.var_ref(@scene), Build.int(number)), other)
            yield own
            place_label(other)
          end
        end

        # #for_background for a change to the cells or the map, made only while the background's
        # scene is up where the line can run with another up (#emit_while_change_shows). A change
        # whose scene is not known is tested already, one scene at a time.
        def for_background_change(node)
          bg = background_declared_for(node)
          return for_background(node) { |own| yield own } unless bg

          emit_while_change_shows(bg) { yield bg }
        end

        # The block's code, a change to the cells or the map of +bg+. Where the line can run while
        # the background's scene is down (IR::DownSceneChanges), it is made only while that scene is
        # up: its layer and its stretch of video memory hold another's the rest of the time.
        def emit_while_change_shows(bg)
          return yield if bg.equal?(@tested_block_background) || !@plan.handover.change_waits_for_scene?(bg)

          emit_while_scene_up(bg.scene) { yield }
        end

        # The block's code, a block of cells of +bg+ written a cell at a time: where each cell would
        # be tested, one test goes round them all. +bg+ is nil for a name of several scenes, whose
        # cells are each tested for the declaration up.
        def emit_block_while_change_shows(bg)
          return yield unless bg

          emit_while_change_shows(bg) do
            @tested_block_background = bg
            yield
            @tested_block_background = nil
          end
        end

        # The block's code, run only while +scene+ is the scene up. A scene nothing hands over to is
        # never up.
        def emit_while_scene_up(scene)
          number = @plan.scenes[scene] or return

          down = fresh_label("scene_down")
          jump_unless(Build.binop(:==, Build.var_ref(@scene), Build.int(number)), down)
          yield
          place_label(down)
        end

        # A background whose line can run more than once (one in a routine, or in the game loop) is up already the
        # second time, and the interpreter puts it up as it now is: the cells the game changed, and the map it
        # chose, stay (Reference#put_up_background keeps its copy of the map). So its declared map is copied onto
        # its layer the first time alone, noted in a number of the lowering's own for +layer+; every time after,
        # it goes up keeping what the layer holds. The block writes the put-up, handed true where it keeps the
        # cells. A line written once in the program, before or after the game loop, runs once and needs no note.
        #
        # Only a background every screen shows comes this way: a scene's own goes up as its scene takes over,
        # as declared (IR::SceneHandover), and its layer is another's while it is down.
        def emit_put_up_keeping_cells(bg, layer)
          return yield(false) if bg.parent&.kind == :program

          copied = (@cells_copied ||= {})[layer] ||= keep_local(:"cells_copied_#{layer}")
          kept = fresh_label("cells_kept")
          done = fresh_label("put_up_done")
          jump_unless(Build.binop(:==, Build.var_ref(copied), Build.int(0)), kept)
          statement(Build.set(copied, 1))
          yield false
          jump(done)
          place_label(kept)
          yield true
          place_label(done)
        end

        # A status bar shown before its own line runs (IR::SceneHandover#bar_shown_early) goes up
        # beside every background put up until it has gone up once, as the interpreter's picture
        # shows it from the first. The lowering calls this after it puts +node+ up, by a line or as
        # a scene takes over (nil there): the bar's own line notes that the bar is up
        # (#keep_bar_shown_early_note keeps the note), and any other background puts the bar up
        # unless the note is set, through the lowering's emit_background as its line would. Nothing
        # in a game with no such bar.
        def emit_bar_beside(node)
          bar = @plan.handover.bar_shown_early
          return unless bar && @bar_shown_early_note
          return statement(Build.set(@bar_shown_early_note, 1)) if node.equal?(bar)
          return if node&.bar?

          up = fresh_label("bar_up")
          jump_unless(Build.binop(:==, Build.var_ref(@bar_shown_early_note), Build.int(0)), up)
          emit_background(bar)
          place_label(up)
        end

        # The same beside a scene's own scenery, put up as the scene takes over
        # (IR::SceneHandover#bar_put_up_on_arrival?).
        def emit_bar_beside_arrival(arrival)
          emit_bar_beside(nil) if @plan.handover.bar_put_up_on_arrival?(arrival)
        end

        # The bar the screen's change puts up again with the scenery every screen shows, noted as up, where the
        # lowering puts that scenery up itself.
        def emit_bar_shown_early_noted
          bar = @plan.handover.bar_shown_early
          emit_bar_beside(bar) if bar
        end

        # What a background just put up is told beyond how it was declared: the scroll the game
        # holds, and a moved status bar's row (IR::SceneHandover#writes_on_put_up). The lowering
        # writes each for the background it knows it put up (#emit_scroll_background_on,
        # #emit_bar_placed_on).
        def emit_writes_on_put_up(bg)
          @plan.handover.writes_on_put_up(bg).each do |write|
            write.kind == :place_bar ? emit_bar_placed_on(write, bg) : emit_scroll_background_on(write, bg)
          end
        end

        # The note that the bar shown early is up (#emit_bar_beside), kept in a game with such a
        # bar.
        def keep_bar_shown_early_note
          @bar_shown_early_note = keep_local(:bar_shown_early) if @plan.handover.bar_shown_early
        end
      end
    end
  end
end
