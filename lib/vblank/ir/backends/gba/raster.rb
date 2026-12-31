# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # Bending a background row by row — the lowering of `:scroll_rows`.
        #
        # How the picture is built. The console does not hold a finished picture anywhere.
        # It builds the screen one horizontal line at a time, top to bottom, and for every
        # single line it re-reads where each background layer is scrolled to. So the scroll
        # position is not one setting for the whole picture — it is a setting the display
        # asks for 160 times a frame, and nobody says the answer has to be the same each
        # time.
        #
        # That is the whole trick. Give line 40 an offset two pixels to the left and line
        # 41 two to the right, and the picture BENDS. Move the pattern down a little every
        # frame and the bend travels: water rippling, a reflection wobbling, hot air
        # shimmering over a desert. Nothing is redrawn, and the layer costs exactly what a
        # still one costs — the picture is made of the same tiles, just fetched from a
        # different place per line.
        #
        # Where the rows are worked out. In the gap between frames, all 160 of them, into a
        # table — the program's own expression run 160 times in an ordinary loop. That is
        # the whole of what a bend costs, and it is the same either way the table is then
        # fed to the display.
        #
        # The gap is where it belongs, not a convenience. Everything else about a frame is
        # settled there — where the sprites are, where each background is scrolled to — so
        # a bend worked out there shows the frame that moved it at the same moment they do.
        # Work the rows out while the picture is being drawn instead, which is the obvious
        # thing to try, and the bend answers the frame's body one frame before the sprite
        # standing on it does; and the display is meanwhile reading the same rows we are
        # writing, so a long frame tears its own wave part way down.
        #
        # How we get in between the lines. After the display finishes drawing a line it
        # pauses briefly before starting the next (the gap is there so the hardware can
        # fetch what it needs). Two different things can move a row's number out of the
        # table in that pause, and which one a bend gets is {BendForm}'s answer.
        #
        # The copier is the cheap one. The console has four small copying engines, and one
        # of them can be told "at the end of every line, move one number from here into
        # that register". Point it at the table and at the layer's scroll register and it
        # feeds the display by itself, with the CPU untouched: the per-line cost is nothing
        # at all.
        #
        # An engine feeds one register, so a bending layer needs one of its own: three
        # layers, three tables, three engines, all filled in the same pass at the frame
        # boundary. Which engines there are to give out is {BendForm}'s answer.
        #
        # Two details make the table line up. The engine's first move happens at the end of
        # LINE 0, so what it moves is row 1's offset, and the table it walks starts one
        # entry in; row 0 is written straight to the register instead. And an engine keeps
        # walking forward, so before each picture it has to be pointed back at the top, in
        # the gap between frames, where it is idle (the display raises no line-ends while it
        # is not drawing). The screen's interrupt does that as each gap starts
        # (#emit_rearm_row_feeds), whether or not the game has got as far as its wait.
        #
        # A bend's table is worked out again in the gap, in place, ahead of the display. Work
        # that lasts a whole frame is still going as the next gap starts, and the pictures drawn
        # then join the rows written so far to the rows not yet written.
        #
        # The interrupt is what answers when there is no engine left. The display can raise
        # an interrupt at the start of that same pause: the handler reads the next line's
        # number out of the table and writes the scroll register, and the display picks
        # that up as it draws it. Same numbers, same picture — only the CPU carries them.
        #
        # What the interrupt costs. An interrupt per line is real work — the console stops
        # the game, saves registers, runs the handler, and resumes, 228 times a frame (the
        # display keeps counting lines past the bottom of the picture). Three things keep
        # it small. The handler is the first thing the dispatcher checks, because it fires
        # far more often than anything else. It stops early on the lines below the picture,
        # where there is nothing to bend — about a third of them. And the dispatcher itself
        # is normally worth keeping in the console's quick memory, which the build works out
        # on its own (see Placement#IRQ_ROUTINE) and which measured a shade under half the
        # cost off. What is left is the part of an interrupt the console does itself, which
        # nothing we can do reaches.
        #
        # A program with no frame has no gap to fill a table in, and then the handler runs
        # the block itself, line by line, which is what this did everywhere before there
        # was a table. Nothing is paced in such a program, so there is nothing for the bend
        # to be a frame out of step with.
        #
        # A light is fed the same way. A spotlight is the display's first window, a rectangle
        # whose left and right edges are read again for every line like a scroll is — so a
        # circle is a span per row, worked out into a table in the same gap and moved into the
        # window's register by the same engine or the same interrupt. Everything below that
        # says "bend" holds for the light too; it is one more table, keyed {LIGHT}, fed to a
        # different register. What a light adds is the setting up around it: which layers
        # show inside the window and outside it, and how dark outside is (#emit_boot_light,
        # #emit_light_amount).
        #
        # Owns the five maps/flags that answer "which layers bend, and how": which nodes
        # bend (@row_bends), each one's own scroll to measure from (@row_bend_base), its
        # table of worked-out offsets when one is latched ahead of the frame
        # (@row_bend_table), which copying engine feeds that table (@row_bend_engine), and
        # whether a copier is doing the feeding at all (@copies_row_bends) — and the light
        # (@light), whose table and engine sit in the same two maps under LIGHT. `backgrounds:`
        # is a live reference to the backend's own name -> layer map — it is filled after
        # this object is built (tiled backgrounds are prepared first), so only bg_number,
        # called at emission time, ever actually reads it.
        class Raster
          # The statements this part writes (Lowering#statements_written_by), each by its own method.
          STATEMENT_KINDS = %i[show_light_now].freeze

          def emit_statement(node)
            case node.kind
            when :show_light_now then emit_light_now(node)
            else raise LoweringError, "no writer here for #{node.kind.inspect}"
            end
          end

          include Console::Hardware
          include BendSchedule

          # The lines the picture is drawn on. The display counts on past the bottom of the
          # picture (through 227) while nothing is being drawn, so a line at or past this
          # has nothing to bend — except the very last one, which is where the top line of
          # the next frame is set up.
          VISIBLE_LINES = 160
          LAST_LINE = 227

          attr_reader :row_bends # name -> :scroll_rows node (Drawing reads this to skip a bending layer's own scroll)

          def initialize(emitter:, primitives:, memory:, lowering:, framebuffer:, frames:)
            @emitter = emitter
            @primitives = primitives
            @memory = memory
            @lowering = lowering
            @layers = {} # background name -> which of the console's layers draws it (see #prepare_row_bends)
            # dma_fill_control lives on Framebuffer, alongside the other shared clip/fill
            # machinery a bend's boot table also needs.
            @framebuffer = framebuffer
            @frames = frames
            @row_bends = {}         # name -> :scroll_rows node giving each of that layer's rows its own offset
            @row_bend_base = {}     # name -> the layer's own scroll, which a row's offset is measured from
            @row_bend_table = {}    # name -> where its table of row offsets sits, worked out each frame
            @row_bend_engine = {}   # name -> which copying engine feeds it from that table
            @scroll_in_table = {}   # name -> where the scroll its table's rows were worked out on is noted
            @copies_row_bends = false # are those tables fed by a copying engine rather than per-line interrupts?
            @light = nil            # the light's :shade_outside node, fed under the key LIGHT
          end

          # The key the light's table and engine are kept under, beside the backgrounds'
          # names. Underscored the way every name the framework makes for itself is, so no
          # background a game declares can be called it.
          LIGHT = :__spotlight

          # Which backgrounds bend, name -> its :scroll_rows node (RowBends: the last of each
          # background the game declares), and the light, if there is one. Collected in the
          # definitions pass so whichever mechanism answers them can be set up at boot, before any
          # of the program's own code runs.
          def register_row_bends(program)
            @bends = RowBends.of(program)
            @bends.bends.each { |bend| @row_bends[bend.background] = bend.node }
            @lines_copy = InterruptCopies.lines_copy?(program)
            program.walk.each { |node| @light = node if node.kind == :shade_outside }
            @light_reads_tick_number = !@light.nil? && tick_handlers_write_light_numbers?(program)
            @dark_scenes = IR::LightScenes.switches?(program) ? IR::LightScenes.dark(program).keys : []
            # A game that places a fade in the stack keeps the object window's field of the
            # register switched on too (SpriteDrawing#emit_boot_object_windows).
            @places_fade = program.walk.any? { |node| IR::LightScenes.placed_fade?(node) }
            @outside_window_shown = WIN_ALL_LAYERS | WIN_EFFECT | (@places_fade ? WIN_ALL_LAYERS << WINOUT_OBJ_SHIFT : 0)
            # ...where a darkening light that is on darkens the sprites the fade keeps out as well
            # as everything else outside it: the object window's field is the same as outside.
            @lit_outside_shown = WIN_ALL_LAYERS | WIN_EFFECT | (@places_fade ? (WIN_ALL_LAYERS | WIN_EFFECT) << WINOUT_OBJ_SHIFT : 0)
          end

          # The light's window and the window that keeps sprites out of a placed fade. The display
          # has two kinds of window here: the first window, which is the light's circle, and the
          # object window, the shape of the twin sprites that keep what is in front of a placed fade
          # out of it (SpriteDrawing#emit_boot_object_windows). Where the two overlap, the first
          # window wins. So in a scene the light is off in, the light's window is shut, top and
          # bottom on the same line, and the object window is the only one there; the gap after a
          # lit scene's pass opens it to the whole screen again. A scene that has both is refused
          # (Guardrails::Checks::LightCannotShare), so no scene needs both at once.
          def emit_light_window_shut = @emitter.write_reg16(REG_WIN0V, 0)
          def emit_light_window_open = @emitter.write_reg16(REG_WIN0V, VISIBLE_LINES)

          # What the blend unit is told while the light is on: darken every layer, the sprites
          # and the backdrop, by however much the frame sets.
          LIGHT_CONTROL = BLD_DARKEN | BLD_ALL_LAYERS

          # Does the light take turns with scenes it is off in (see IR::LightScenes)?
          def switches_light? = @light && !@dark_scenes.empty?

          # A light that shows nothing outside it is the window and nothing else
          # (Nodes::ShadeOutside#shuts_out). Inside the window every layer shows and the colour
          # effect applies, so whatever the game mixes there, a see-through layer or a fade, goes
          # on as if there were no window. Outside it no layer is switched on, and the display
          # shows its backdrop colour. The blend unit is never written for it: this is the circle
          # the console's own games close a scene with.
          def light_shuts_out? = !@light.nil? && @light.shuts_out

          # Does the light darken, and so hold the blend unit while it is on?
          def light_darkens? = !@light.nil? && !@light.shuts_out

          # Whether the last gap between frames switched the light on, 1 or 0. A lit scene's
          # pass reads it to tell the blend unit the same, so a scene arriving from one the light
          # was off in shows its first picture with no light, as every backend does.
          LIGHT_SHOWN = :_light_shown

          # Taking turns with the light, set by a scene as its pass starts. The light switches
          # OFF at once — the scene it is off in takes the blend unit for its own mixing there and
          # then, and lets that mixing through the light's window, inside as well as out — and
          # back ON only at the next gap between frames, where its darkness is worked out (see
          # #emit_light_for_scene). This is what the other backends do, by the same rule
          # (Reference#advance_frame).
          #
          # A scene the light is off in hands back the light's darkening before anything of its
          # own is told the blend unit, so what it then sets is not taken for a fade holding it.
          # It hands it straight to +control+, the mixing that scene wants. An interrupt can stop
          # a pass here for dozens of rows, and the console draws them from whatever this left.
          def emit_light_leaving(scene, control)
            return unless switches_light? && @dark_scenes.include?(scene)

            @emitter.write_reg16(REG_WININ, WIN_ALL_LAYERS | WIN_EFFECT)
            emit_light_window_shut if @places_fade
            # A light that shows nothing outside it never held the blend unit: switching it off is
            # switching the layers back on outside its window. A darkening light's outside has the
            # layers on already, but darkens the sprites a placed fade keeps out with the rest.
            @emitter.write_reg16(REG_WINOUT, @outside_window_shown) if light_shuts_out? || @places_fade
            return if light_shuts_out?

            kept = @emitter.gensym
            @emitter.emit_number(ADDR, REG_BLDCNT)
            @emitter.emit(ASM.load_halfword(ACC, ADDR))
            @emitter.emit_number(TMP, LIGHT_CONTROL)
            @emitter.emit(ASM.cmp_reg(ACC, TMP))
            @emitter.emit_branch(:bcond, kept, cond: :ne)
            @emitter.write_reg16(REG_BLDCNT, control)
            @emitter.place_label(kept)
          end

          # Write the block's code so it runs only while the blend unit holds something other than
          # the light's darkening. What puts away a fade must not take the light for one.
          def emit_unless_light_holds_blend
            return yield unless light_darkens?

            skip = @emitter.gensym
            @emitter.emit_number(TMP, REG_BLDCNT)
            @emitter.emit(ASM.load_halfword(TMP, TMP))
            @emitter.emit(ASM.cmp_imm(TMP, LIGHT_CONTROL))
            @emitter.emit_branch(:bcond, skip, cond: :eq)
            yield
            @emitter.place_label(skip)
          end

          # Is +scene+ one a switching light is on in, so the light alone writes the blend unit?
          def light_owns_blend_in?(scene) = switches_light? && light_darkens? && !@dark_scenes.include?(scene)

          # Is +scene+ one that a light showing nothing outside it is on in, in a game where that
          # light takes turns with a fade placed in the stack? A lit scene takes such a fade off,
          # where any other scene leaves a fade as the game set it (Reference#lift_placed_fade_for_light).
          # A darkening light's own write to the blend unit does that; this light writes nothing
          # there, so the scene itself tells the unit to mix nothing (see Drawing#emit_scene_blend).
          def shut_out_light_lifts_fade?(scene)
            switches_light? && light_shuts_out? && !@dark_scenes.include?(scene)
          end

          # ...and a scene the light is on in tells the blend unit what the last gap did: the
          # darkening if it switched the light on, nothing if the light is still off. It is the
          # only thing such a scene writes there (see Drawing#emit_scene_blend).
          def emit_light_for_lit_scene(scene)
            return unless light_owns_blend_in?(scene)

            shown = @emitter.gensym
            done = @emitter.gensym
            @primitives.load_var(ACC, LIGHT_SHOWN)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, shown, cond: :ne)
            @emitter.write_reg16(REG_BLDCNT, BLD_OFF)
            @emitter.emit_branch(:b, done)
            @emitter.place_label(shown)
            @emitter.write_reg16(REG_BLDCNT, LIGHT_CONTROL)
            @emitter.place_label(done)
          end

          # Whether any row is answered per line by an interrupt — which is what decides
          # whether the display is asked to announce its lines at all.
          def interrupts_rows?
            feeds_rows? && !@copies_row_bends
          end

          # Is anything fed to the display a row at a time: a bend, or a light?
          def feeds_rows? = !@row_bends.empty? || !@light.nil?

          # Does this program have a light, whose window has to be switched on?
          def feeds_light? = !@light.nil?

          # Every thing fed a row at a time, by the key its table and engine are kept under.
          def feed_keys = @row_bends.keys + (@light ? [LIGHT] : [])

          def copies_row_bends?
            @copies_row_bends
          end

          # Whether the rows are worked out ahead of the frame into a table. True for every
          # bend in a paced program, whichever moves the numbers afterwards; false only where
          # there is no frame to work them out in, and the handler runs the block per line.
          def row_bend_tables?
            !@row_bend_table.empty?
          end

          # Where a bending background's rows are measured from: the layer's own scroll
          # position, so a background can scroll AND bend. Every scroll_by/scroll_to on a
          # background reads the same hidden variable, so any one of its scroll statements
          # names it; a background that never scrolls sits at 0.
          def row_bend_base(program, name)
            node = program.walk.find { |n| n.kind == :scroll_background && n.name == name }
            node ? node.x : Build.int(0)
          end

          # The scroll +across+ of a flat background on a bent layer as its scene takes over: the
          # copy kept of it at the last wait, where its put-up shows that
          # (IR::SceneHandover#writes_on_put_up).
          def flat_scroll_on_arrival(name, across, scene_scenery)
            return across unless scene_scenery.any? { |node| node.name == name && node.keeps_place_at_wait }

            Build.var_ref(IR::Nodes::Background.scroll_at_wait_vars(name).first)
          end

          # +layers+ names which of the console's layers draws each background, which is what a
          # bend writes the offsets of. +scene_scenery+ is the backgrounds a scene puts up as it
          # takes over, each saying its scene, and +scene_entry+ keeps the note of whose are up (see
          # #emit_if_bend_up). A background not among them is up in every scene it is shown in.
          def prepare_row_bends(program, layers:, scene_scenery:, scene_entry:)
            @layers = layers
            @scene_of = scene_scenery.to_h { |node| [node.name, node.scene] }
            @scene_entry = scene_entry
            @row_bends.each_key { |name| @row_bend_base[name] = row_bend_base(program, name) }
            @flat_on_bent_layers = flat_backgrounds_on_bent_layers
            @flat_scroll = @flat_on_bent_layers.to_h { |name, _| [name, row_bend_base(program, name)] }
            @flat_scroll_on_arrival = @flat_scroll.to_h { |name, across| [name, flat_scroll_on_arrival(name, across, scene_scenery)] }
            @copies_row_bends = BendForm.fed_by_dma?(program)
            return unless BendForm.rows_precomputed?(program)

            # A table per bending layer, and an engine each for as many as there are engines
            # to give. The table lives in the same quick memory the variables do, and holds a
            # row's offset per entry with one to spare: the engine's last move of a frame
            # reads one past the bottom of the picture, on a line nothing is drawn on.
            engines = @copies_row_bends ? BendForm.free_engines(program) : []
            feed_keys.each_with_index do |name, i|
              @row_bend_table[name] = @memory.alloc(TABLE_BYTES, Memory::Purpose.framework("the rows of the bend of #{name}"))
              @row_bend_engine[name] = engines[i] if @copies_row_bends
            end
            # ...and a word beside each bend's table for the scroll its rows were worked out on,
            # taken back out as its background goes up (#emit_bend_put_up).
            @row_bends.each_key { |name| @scroll_in_table[name] = @memory.alloc(4, Memory::Purpose.framework("the scroll the bend of #{name} was worked out on")) }
            # ...and a second table for the light, which its rows are worked out into at the end
            # of a pass and copied from in the gap (see #emit_stage_light_rows).
            @light_staging = @memory.alloc(TABLE_BYTES, Memory::Purpose.framework("the rows of the light, before they are copied")) if @light
          end

          # The table the copier walks: one 16-bit offset per row, and one spare (see
          # above), rounded up to a whole word so the next thing given room stays aligned.
          TABLE_ENTRIES = VISIBLE_LINES + 1
          TABLE_BYTES = ((TABLE_ENTRIES * 2) + 3) & ~3

          # The three registers of each engine a bend can ride, by engine number: where it
          # reads from, where it writes to, and what it is doing. Which engines are free to
          # be handed out, and in what order, is {BendForm}'s answer — the cost model asks it
          # too, so it cannot live here.
          COPIER_SAD = [REG_DMA0SAD, REG_DMA1SAD, REG_DMA2SAD].freeze
          COPIER_DAD = [REG_DMA0DAD, REG_DMA1DAD, REG_DMA2DAD].freeze
          COPIER_CNT = [REG_DMA0CNT, REG_DMA1CNT, REG_DMA2CNT].freeze

          # Move ONE 16-bit number at the end of every line the display draws, and keep
          # doing it: the destination stays put (it is a register, not a run of memory)
          # while the source walks forward through the table.
          COPIER_CONTROL = DMA_ENABLE | DMA_AT_HBLANK | DMA_REPEAT | DMA_DEST_FIXED | 1

          # Set the tables up once, at boot, before the screen's interrupt is armed, since from
          # then on it reads them. Each starts flat, because quick memory does not come up as
          # zeroes and a table of leftovers would show as a scrambled first frame. Each engine
          # is told here which register it feeds, and the first gap starts it.
          def emit_boot_row_feeds
            scratch = @primitives.var_addr(:_bend_clear)
            @primitives.store_word_immediate(0, scratch)
            @row_bend_table.each do |name, base|
              # From one word of zeroes, read over and over.
              @primitives.emit_start_copy_engine(from: scratch, to: base,
                                                 control: @framebuffer.dma_fill_control(TABLE_BYTES / 4))
              next unless copies_row_bends?

              @primitives.store_word_immediate(register_fed(name), COPIER_DAD[engine_for(name)])
            end
          end

          # ...and the rest of what boot does for the rows, once the screen is set up.
          def emit_boot_row_bends
            # No scroll noted beside any table yet, for a background put up before the first
            # gap has worked its rows out (#emit_bend_put_up).
            @scroll_in_table.each_value { |note| @primitives.store_word_immediate(0, note) }
            emit_boot_light if @light
          end

          # The register a row's number goes into: a bending layer's sideways scroll, or the
          # light's window edges.
          def register_fed(name) = name == LIGHT ? REG_WIN0H : BackgroundDrawing::BG_HOFS_REGS[bg_number(name)]

          # What the window means, set once at boot. Inside it every layer and every sprite
          # shows and the darkening is off; outside it the same things show and the darkening
          # is on. Its top and bottom are the whole screen, so which rows are lit is entirely
          # the spans: a row outside the circle has a span with no columns in it. The darkening
          # reaches every layer, the sprites and the backdrop, and starts at none — how dark is
          # the frame's to set (see #emit_light_amount).
          #
          # The window itself is switched on with the layers, in the display's control register
          # (see Drawing#tiled_bg_enable_bits), so a screen that is not drawn from tiles has none.
          #
          # A light that shows nothing outside it starts with every layer and the effect on both
          # sides of the window, which is no light at all, and writes nothing to the blend unit;
          # the frame switches the layers off outside (see #emit_light_shut_out).
          def emit_boot_light
            @emitter.write_reg16(REG_WIN0V, VISIBLE_LINES)
            if light_shuts_out?
              @emitter.write_reg16(REG_WININ, WIN_ALL_LAYERS | WIN_EFFECT)
              @emitter.write_reg16(REG_WINOUT, @outside_window_shown)
            else
              @emitter.write_reg16(REG_WININ, WIN_ALL_LAYERS)
              @emitter.write_reg16(REG_WINOUT, @lit_outside_shown)
              @emitter.write_reg16(REG_BLDCNT, LIGHT_CONTROL)
              @emitter.write_reg16(REG_BLDY, 0)
            end
            @primitives.store_word_immediate(0, @primitives.var_addr(LIGHT_ROWS_FILLED)) # no rows worked out yet
            return unless @light_staging

            @primitives.store_word_immediate(0, @primitives.var_addr(LIGHT_ROWS_STAGED)) # ...nor waiting
            @primitives.store_word_immediate(0, @primitives.var_addr(LIGHT_PASSES_BEGUN)) # still setting up
          end

          # The light at the gap between frames, in a game where it takes turns: where the scene
          # that just ran has it on, it is the darkening and a window whose inside is left alone,
          # as at boot, and its darkness for the frame to come. Either way the gap remembers what
          # it did, for the next pass of a lit scene to read (see #emit_light_for_lit_scene). Where
          # the light is off the scene has already set that (see #emit_light_leaving).
          def emit_light_for_scene
            off = @emitter.gensym
            done = @emitter.gensym
            @primitives.load_var(ACC, IR::LightScenes::ON)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, off, cond: :eq)
            emit_light_window_open if @places_fade
            if light_darkens?
              @emitter.write_reg16(REG_WININ, WIN_ALL_LAYERS)
              @emitter.write_reg16(REG_WINOUT, @lit_outside_shown) if @places_fade
              @emitter.write_reg16(REG_BLDCNT, LIGHT_CONTROL)
            end
            emit_light_amount
            @primitives.store_word_immediate(1, @primitives.var_addr(LIGHT_SHOWN))
            @emitter.emit_branch(:b, done)
            @emitter.place_label(off)
            @primitives.store_word_immediate(0, @primitives.var_addr(LIGHT_SHOWN))
            @emitter.place_label(done)
          end

          # How dark outside the light is this frame: the program's amount, 0 to 100, turned
          # into the display's sixteenths the way a fade's is, and held to them.
          def emit_light_amount
            return emit_light_shut_out if light_shuts_out?

            @lowering.value(FadeSteps.steps_value(@light.amount, fraction_bits: nil, walked: false))
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit(ASM.mov_imm_cond(:lt, ACC, 0))
            @emitter.emit(ASM.cmp_imm(ACC, BLD_MAX))
            @emitter.emit(ASM.mov_imm_cond(:gt, ACC, BLD_MAX))
            @primitives.store_halfword_acc(REG_BLDY)
          end

          # What shows outside a light that shows nothing there, this frame: no layer at all while
          # the program's amount comes to a sixteenth or more, which is the light on, and every
          # layer while it does not, which is the light off. One register, and the same amount in
          # the same sixteenths the darkening light counts in, so on and off fall where the other
          # backends put them.
          def emit_light_shut_out
            @lowering.value(FadeSteps.steps_value(@light.amount, fraction_bits: nil, walked: false))
            @emitter.emit_number(TMP, @outside_window_shown)
            @emitter.emit_number(ADDR, REG_WINOUT)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit(ASM.mov_imm_cond(:gt, TMP, 0))
            @emitter.emit(ASM.store_halfword(TMP, ADDR))
          end

          # Run from the screen's interrupt as each gap between frames starts: put each thing's
          # row 0 in its register and point its engine back at the top of its table. In the
          # interrupt, not in the game's wait, because a pass that runs long reaches its wait
          # after the display has started the next picture, and an engine that walks on past
          # its table feeds the display whatever memory follows (GBATEK, "GBA DMA Transfers":
          # a repeating copy goes on from where its source got to, and only switching it off
          # and on again reads the address anew).
          #
          # So this is how a table gets read again: stop the engine, aim it, start it. It aims
          # one row past the one it puts in the register, because the engine's first move of a
          # frame lands on row 1 — the end of line 0 is the first line-end there is.
          #
          # An interrupt answered late, after another that ran long, can find the display part
          # way down a picture. Then it starts at the first row still to be fed
          # (#emit_row_still_to_feed) and not at the top, so each line still to come shows its
          # own row. While the last line is drawn, the one copy still to come is for the next
          # picture, so the engine is aimed at the top of the table (#emit_rearm_row_feed). And
          # a line's pause that begins while the engines are being started asks for a copy none
          # of them hears, so the row is asked again afterwards and they are started over where
          # it has moved on.
          #
          # An engine whose bend is not up is stopped and left stopped (see #emit_if_bend_up).
          # Where the interrupt on each line carries the rows there is no engine: the handler
          # reads the row of the line it is on, and nothing is done here.
          def emit_rearm_row_feeds
            aim = @emitter.gensym
            @emitter.place_label(aim)
            emit_row_still_to_feed(SPARE)
            @emitter.emit(ASM.lsl_imm(SPARE, SPARE, 1)) # two bytes a row
            feed_keys.each { |name| emit_rearm_row_feed(name) }
            emit_row_still_to_feed(TMP)
            @emitter.emit(ASM.lsl_imm(TMP, TMP, 1))
            @emitter.emit(ASM.cmp_reg(SPARE, TMP))
            @emitter.emit_branch(:bcond, aim, cond: :ne)
          end

          # Into +register+, the first row the display has not been fed yet: the line it is
          # drawing, or the one after once that line's pause has begun, since the copy the pause
          # asks for has been missed. Nought in the gap between pictures. The line's number and
          # the pause's flag are read at once, as the two halves of one word.
          def emit_row_still_to_feed(register)
            @emitter.emit_number(ADDR, REG_DISPSTAT)
            @emitter.emit(ASM.ldr(ACC, ADDR))
            @emitter.emit(ASM.lsr_imm(register, ACC, 16)) # REG_VCOUNT's half
            @emitter.emit(ASM.tst_imm(ACC, DISPSTAT_IN_HBLANK))
            @emitter.emit(ASM.add_imm_cond(:ne, register, register, 1))
            @emitter.emit(ASM.cmp_imm(register, VISIBLE_LINES))
            @emitter.emit(ASM.mov_imm_cond(:ge, register, 0))
          end

          # One engine stopped, its register given the row SPARE names, and started on the row
          # after that: the next line-end's copy. After the picture's last row, that is row 0, for
          # the next picture's first line.
          def emit_rearm_row_feed(name)
            engine = engine_for(name)
            @primitives.store_word_immediate(0, COPIER_CNT[engine])
            emit_if_bend_up(name) do
              @emitter.emit_number(ADDR, @row_bend_table.fetch(name))
              @emitter.emit(ASM.add_reg(ADDR, ADDR, SPARE))
              @emitter.emit(ASM.load_halfword(ACC, ADDR))
              @primitives.store_halfword_acc(register_fed(name))
              @emitter.emit(ASM.add_imm(TMP, SPARE, 2))
              @emitter.emit(ASM.cmp_imm(TMP, VISIBLE_LINES * 2))
              @emitter.emit(ASM.add_imm(ADDR, ADDR, 2))
              @emitter.emit(ASM.sub_imm_cond(:eq, ADDR, ADDR, VISIBLE_LINES * 2))
              @emitter.emit_number(TMP, COPIER_SAD[engine])
              @emitter.emit(ASM.str(ADDR, TMP))
              @primitives.store_word_immediate(COPIER_CONTROL, COPIER_CNT[engine])
            end
          end

          # A bend is fed only while its background is up. Scenes take turns showing their
          # backgrounds, and two scenes' backgrounds can be shown on the same layer of the console,
          # one at a time. Each bend has a table and a feeder of its own, all aimed at that one
          # layer's scroll register: fed regardless, the last one fed wins, and a scene that bends
          # its background bends the next scene's as well. So everything that feeds a bend — its
          # row 0 into the register at the gap, its engine, the per-line handler — asks first
          # whether the scene its background belongs to is the one whose backgrounds are up, from
          # the same note the scene keeps as it puts them up (SceneEntry). Its rows are still worked
          # out at every gap, up or not, because a scene's first picture is drawn from the rows the
          # gap before it worked out, while the last scene was still up (see #emit_bends_on_arrival).
          # A background up in every scene is fed every frame, as before, and so is the light.
          def emit_if_bend_up(key, &block)
            scene = key == LIGHT ? nil : @scene_of[key]
            return yield unless scene

            @scene_entry.emit_if_scene_up(:scenery, scene, &block)
          end

          # ...and a layer whose bend is not up gets back the plain sideways scroll of the
          # background that is, since the last bend fed left its own last row in the register. A
          # scene's background is up only while its scene's are, so on each layer at most one of
          # these writes. Written at the gap with the bends' first rows, before the picture starts.
          def emit_flat_scroll_of_backgrounds_up
            @flat_on_bent_layers.each do |name, scene|
              @scene_entry.emit_if_scene_up(:scenery, scene) { emit_flat_scroll(name) }
            end
          end

          def emit_flat_scroll(name, scrolls = @flat_scroll)
            @lowering.value(scrolls.fetch(name))
            @primitives.store_halfword_acc(register_fed(name))
          end

          # The backgrounds a scene puts up that do not bend, name -> scene, on a layer some scene's
          # bend is fed to.
          def flat_backgrounds_on_bent_layers
            bent = @row_bends.keys.select { |name| @scene_of[name] }.map { |name| bg_number(name) }
            @scene_of.select { |name, _| !@row_bends.key?(name) && bent.include?(bg_number(name)) }
          end

          # Which engine feeds this layer, settled in #prepare_row_bends.
          def engine_for(name)
            @row_bend_engine.fetch(name)
          end

          # Work out where every row of every bending layer sits, into the table the display
          # is fed from. Run once a frame, from the frame boundary — so the program's block
          # is worked out 160 times here instead of once per line while the picture is drawn.
          #
          # Every layer's row 0 goes first, before any layer's remaining rows, and that
          # ordering is load-bearing. Row 0 is the one that is written straight into the
          # display's register, and it has to be there before the picture starts. The rest
          # is a table nobody reads until the line it belongs to, so it may take as long as
          # it likes — a program bending four layers from the cartridge spends longer on
          # this than the gap between frames is, and if a register write were at the end of
          # that it would land on a line being drawn and put a seam across the picture.
          #
          # The light's darkness goes with its row 0, and before any table, for the same
          # reason: it is a register the whole picture reads.
          #
          # The light's rows are as a rule not worked out here, only its darkness and its row 0. The
          # gap is also where the frame's sprites are written, and the display starts drawing the
          # top of the next picture from them the moment the gap ends. A light that changes every
          # frame and has a long shape could fill the whole gap by itself, and then the sprites were
          # written while the top rows were already on their way to the screen, half old and half
          # new. So the rows are worked out at the end of the pass, before the console sleeps
          # (#emit_stage_light_rows), into a table of their own; here they are only copied into the
          # table the display is fed from, which is a short loop. A light that reads a number that
          # can move after the end of the pass is looked at again here, and its rows are worked out
          # again if the number is another one (#light_rows_checked_again_in_gap?).
          #
          # Except at the first gap, after the setting up. The setting up is not a pass: it ends
          # wherever its work runs out, often right up against the gap, and working a light's rows
          # out on the end of it would carry it past the gap, so the game's first pass would start
          # a frame late. No picture has been shown yet and there are no sprites on screen to
          # catch half written, so the first gap works them out itself, as it always did.
          def emit_fill_row_bend_tables
            if @light
              @frames.emit_store_held_light_count if light_reads_frame_count?
              emit_light_darkness
              emit_stage_first_light_rows
              emit_stage_light_rows if light_rows_checked_again_in_gap?
            end
            emit_bends_worked_out do
              emit_light_first_row if @light
              emit_flat_scroll_of_backgrounds_up
            end
          end

          # Can a number the light is worked out from move after the end of the pass, where the rows
          # are worked out? Then the gap looks at the numbers again, and works the rows out again
          # only if one is another than they were worked out for. A shape so heavy that its rows do
          # not fit in the gap can then show old rows at the top of the picture.
          def light_rows_checked_again_in_gap? = light_reads_frame_count? || @light_reads_tick_number

          # The wake moves the count of frames on after the end of the pass, so the rows are worked
          # out there for the count the wake is expected to hold
          # (Frames#emit_store_expected_light_count). The count is another one in the gap where a
          # frame ended while the rows were being worked out.
          def light_reads_frame_count? = IR::LightScenes.light_vars(@light).include?(Frames::LIGHT_COUNT)

          # A timer's ticks come between any two instructions, so what its handler changes, itself
          # or in a routine it calls, can move between the end of the pass and the wake.
          private def tick_handlers_write_light_numbers?(program)
            handlers = IR::Nodes::OnTimer.of(program).values
            run = IR::LightScenes.statements_run_by(IR::LightScenes.routines_of(program), handlers, [])
            IR::Accesses.names(*run.map(&:own_variables_written)).intersect?(IR::LightScenes.span_vars(@light))
          end

          # The game's bends, for the schedule (BendSchedule): every bend's row 0 by
          # #emit_bend_first_row, then the rest of each by #emit_fill_row_table.
          def bends = @bends ? @bends.bends : []

          def bend_screen_height = VISIBLE_LINES

          def emit_bend_rows(bend, first, past)
            return emit_bend_first_row(bend.background) if first.zero? && past == 1
            raise ArgumentError, "a bend's rows after the first go to the bottom of the picture" unless past == VISIBLE_LINES

            emit_fill_row_table(bend.background, first: first)
          end

          # #emit_fill_row_table counts in the row variable and stops at the height, so the
          # variable is there already.
          def emit_row_variable_set(_bend, _height) = nil

          # The light's rows are one routine, called at the end of every pass and from
          # Spotlight#show_now. A light whose shape is worked out row by row costs a few dozen
          # instructions a row, and written out at each place that asks, the one inside a pass ran
          # wherever that pass's routine was kept: from the cartridge, at well under half the
          # speed, on the one frame that does it, which no measuring of whole frames would find.
          # As one routine it goes where the frame's own work goes
          # (Placement#routines_placed_with_frame), so both places run it at the same speed.
          LIGHT_ROWS_ROUTINE = :__light_rows

          # Whether the program has that routine: a light, worked out into a table of rows.
          def light_rows_routine? = feeds_light? && row_bend_tables?

          def emit_call_light_rows = @lowering.statement(Build.call(LIGHT_ROWS_ROUTINE))

          # The body of that routine: every row of the light, row 0 too, into the light's second
          # table, which the display never reads.
          def emit_light_rows_routine = emit_fill_row_table(LIGHT, base: @light_staging, first: 0)

          # A bend's row 0: always into its table, since every bend is worked out at every gap
          # whether its background is up or not, as the interpreter works them out; into the
          # layer's register only while its background is up.
          def emit_bend_first_row(key)
            emit_note_scroll_in_table(key)
            return emit_first_row(key) unless @scene_of[key]

            emit_first_row_into_table(key)
            emit_if_bend_up(key) { emit_between_pictures { emit_table_top_into_register(key) } }
          end

          # The row 0 a bend's table holds, into its layer's register.
          def emit_table_top_into_register(key)
            @emitter.emit_number(ADDR, @row_bend_table.fetch(key))
            @emitter.emit(ASM.load_halfword(ACC, ADDR))
            @primitives.store_halfword_acc(register_fed(key))
          end

          # A scene taking over switches its layers' bends, as its backgrounds go up. The gap before
          # fed whatever was up then, the last scene's, and the scene's first picture is drawn
          # from the bends of the backgrounds it shows: so here the other scenes' engines on the
          # layers this scene's backgrounds use stop, this scene's bend is pointed at its table
          # (worked out at that gap, as every bend is), and a background of its own that does not
          # bend puts its plain scroll back.
          def emit_bends_on_arrival(scene)
            return unless row_bend_tables?

            layers = @scene_of.select { |_, owner| owner == scene }.keys.map { |name| bg_number(name) }
            sharing = @row_bends.keys.select { |name| @scene_of[name] && layers.include?(bg_number(name)) }
            arriving, leaving = sharing.partition { |name| @scene_of[name] == scene }
            # The note goes up here, before the arrival is over, so a gap's interrupt that comes
            # from now feeds this scene's bends and not the last one's (#emit_rearm_row_feeds).
            @scene_entry.emit_note_up(:scenery, scene) unless sharing.empty?
            leaving.each { |name| @primitives.store_word_immediate(0, COPIER_CNT[engine_for(name)]) } if copies_row_bends?
            arriving.each do |name|
              emit_table_top_into_register(name)
              next unless copies_row_bends?

              engine = engine_for(name)
              @primitives.store_word_immediate(0, COPIER_CNT[engine])
              @primitives.store_word_immediate(@row_bend_table.fetch(name) + 2, COPIER_SAD[engine])
              @primitives.store_word_immediate(COPIER_CONTROL, COPIER_CNT[engine])
            end
            @flat_on_bent_layers.each { |name, owner| emit_flat_scroll(name, @flat_scroll_on_arrival) if owner == scene }
          end

          # A background put up shows the scroll of its write +scroll+, bent or not
          # (IR::SceneHandover#writes_on_put_up). A flat one has its scroll registers written as it
          # goes up. A bent one's rows come from its table, worked out in the gap before on top of
          # the scroll held then. So the gap notes that scroll beside the table, and the background
          # going up moves every row from it to the write's scroll, leaving the bend as it was. With
          # no write (+scroll+ nil) the rows are left as the bend alone. A
          # scene's own bend reaches its layer's register as the scene takes over
          # (#emit_bends_on_arrival). Any other's row 0 goes there now, but only while the display
          # is between pictures: once it is drawing, the register is fed a line at a time from the
          # table, and a write would land on the line being drawn, unbending it.
          def emit_bend_put_up(name, scroll:)
            scroll ? emit_table_moved_to_scroll(name, scroll.x) : emit_scroll_out_of_table(name)
            return if @scene_of[name]

            emit_between_pictures { emit_table_top_into_register(name) }
          end

          # Whether a background's sideways place comes from its bend's table on every line, so that
          # the table, and not a plain write of the layer's register, puts it up
          # (#emit_bend_put_up).
          def bent_from_table?(name) = row_bend_tables? && @row_bends.key?(name)

          # The scroll the gap works a bend's rows out on, noted beside its table.
          def emit_note_scroll_in_table(key)
            @lowering.value(@row_bend_base.fetch(key))
            @emitter.emit_number(ADDR, @scroll_in_table.fetch(key))
            @emitter.emit(ASM.str(ACC, ADDR))
          end

          # The rows without the scroll noted beside them: each halfword less it.
          def emit_scroll_out_of_table(name)
            @emitter.emit_number(ADDR, @scroll_in_table.fetch(name))
            @emitter.emit(ASM.ldr(SPARE, ADDR))
            emit_take_off_every_row(name)
            # The rows hold no scroll now, so a second put-up in the same pass takes none out.
            @primitives.store_word_immediate(0, @scroll_in_table.fetch(name))
          end

          # The rows on the scroll +across+ rather than the one noted: each halfword less the
          # difference, and the note set to what the rows now hold.
          def emit_table_moved_to_scroll(name, across)
            @lowering.value(across)
            @emitter.emit_number(ADDR, @scroll_in_table.fetch(name))
            @emitter.emit(ASM.ldr(SPARE, ADDR))
            @emitter.emit(ASM.str(ACC, ADDR))
            @emitter.emit(ASM.sub_reg(SPARE, SPARE, ACC))
            emit_take_off_every_row(name)
          end

          # SPARE taken off each row of the table. Only the low bits of a row are read, so taking it
          # off the halfword wraps as the layer's register does.
          def emit_take_off_every_row(name)
            top = @emitter.gensym
            @emitter.emit_number(ADDR, @row_bend_table.fetch(name))
            @emitter.emit(ASM.add_imm(TMP, ADDR, VISIBLE_LINES * 2)) # one past the last row, two bytes each
            @emitter.place_label(top)
            @emitter.emit(ASM.load_halfword(ACC, ADDR))
            @emitter.emit(ASM.sub_reg(ACC, ACC, SPARE))
            @emitter.emit(ASM.store_halfword(ACC, ADDR))
            @emitter.emit(ASM.add_imm(ADDR, ADDR, 2))
            @emitter.emit(ASM.cmp_reg(ADDR, TMP))
            @emitter.emit_branch(:bcond, top, cond: :lt)
          end

          # Whether the rows in the table were ever worked out, which they are not at power-on; and
          # whether rows worked out at the end of a pass are waiting in the second table for the
          # gap to copy, 1 or 0.
          LIGHT_ROWS_FILLED = :_light_rows_filled
          LIGHT_ROWS_STAGED = :_light_rows_staged

          # Where each number the light's rows are worked out from stood when they last were.
          def light_rows_from_var(name) = :"_light_rows_from_#{name}"

          # The light's darkness for the frame to come, into the display's register: in a game
          # where it takes turns, only where the scene that ran has it on.
          def emit_light_darkness
            switches_light? ? emit_light_for_scene : emit_light_amount
          end

          # Whether the first gap has been reached, so that what comes before a wait is a pass's
          # end and no longer the setting up (see #emit_fill_row_bend_tables), 1 or 0.
          LIGHT_PASSES_BEGUN = :_light_passes_begun

          # The light's rows at the end of a pass, where there has been one.
          def emit_light_rows_at_pass_end
            setting_up = @emitter.gensym
            emit_branch_if_zero(LIGHT_PASSES_BEGUN, setting_up)
            @frames.emit_store_expected_light_count if light_reads_frame_count?
            emit_stage_light_rows
            @emitter.place_label(setting_up)
          end

          # ...and at the first gap, where the setting up left them.
          def emit_stage_first_light_rows
            begun = @emitter.gensym
            @primitives.load_var(ACC, LIGHT_PASSES_BEGUN)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, begun, cond: :ne)
            @primitives.store_word_immediate(1, @primitives.var_addr(LIGHT_PASSES_BEGUN))
            emit_stage_light_rows
            @emitter.place_label(begun)
          end

          # The light's rows at the end of a pass, before the console sleeps until the gap, and in
          # the gap where a number can have moved since (#light_rows_checked_again_in_gap?). Most of
          # the game's numbers stand at the end of a pass as the gap will find them, so the rows are
          # worked out there, into the second table: the display is still drawing this pass's
          # picture from the first one. The count of frames, and what a timer's handler changes, can
          # move after that. The rows are worked out only where the light can show — on in the
          # scene that ran, darkening something — and has moved or changed size since they last
          # were; then the gap is told there are rows to copy. The darkness asked here is asked
          # again in the gap, for the display's register.
          def emit_stage_light_rows
            done = @emitter.gensym
            changed = @emitter.gensym
            emit_branch_if_zero(IR::LightScenes::ON, done) if switches_light?
            @lowering.value(FadeSteps.steps_value(@light.amount, fraction_bits: nil, walked: false))
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, done, cond: :le) # held to none: nothing darkened
            emit_branch_if_zero(LIGHT_ROWS_FILLED, changed)
            IR::LightScenes.span_vars(@light).each do |name|
              @primitives.load_var(ACC, name)
              @primitives.load_var(TMP, light_rows_from_var(name))
              @emitter.emit(ASM.cmp_reg(ACC, TMP))
              @emitter.emit_branch(:bcond, changed, cond: :ne)
            end
            @emitter.emit_branch(:b, done)
            @emitter.place_label(changed)
            IR::LightScenes.span_vars(@light).each do |name|
              @primitives.load_var(ACC, name)
              @primitives.store_var(ACC, light_rows_from_var(name))
            end
            @primitives.store_word_immediate(1, @primitives.var_addr(LIGHT_ROWS_FILLED))
            @primitives.store_word_immediate(1, @primitives.var_addr(LIGHT_ROWS_STAGED))
            emit_call_light_rows
            @emitter.place_label(done)
          end

          # The light worked out during a pass (Spotlight#show_now), for the picture being drawn:
          # what a game does that hands the display its rows while it draws. The darkness, and
          # the rows only where they show and have changed, worked out as the end of a pass works
          # them out and then copied at once into the table the display goes on reading a line at
          # a time, so every line it has not reached yet shows the new rows. Row 0 goes straight
          # into the register only while the display is still between pictures; once it is
          # drawing, the register is fed a line at a time from the table, and a write would land
          # on the line being drawn.
          #
          # This is the lead the gap's own comment warns of — the light a picture ahead of the
          # sprites — and that is the point: a game that asks for it is copying one that has it.
          def emit_light_now(_node = nil)
            return unless light_rows_routine?

            @frames.emit_store_held_light_count if light_reads_frame_count?
            emit_light_darkness
            emit_stage_light_rows
            emit_if_light_rows_staged do
              @emitter.emit_number(ADDR, @row_bend_table.fetch(LIGHT))
              @emitter.emit(ASM.load_halfword(ACC, ADDR))
              emit_between_pictures { @primitives.store_halfword_acc(register_fed(LIGHT)) }
            end
          end

          # The light's row 0 into the display's register, from the table it is fed from, after
          # copying in the rows the end of the pass worked out, if it did.
          def emit_light_first_row
            emit_if_light_rows_staged {}
            @emitter.emit_number(ADDR, @row_bend_table.fetch(LIGHT))
            @emitter.emit(ASM.load_halfword(ACC, ADDR))
            emit_between_pictures { @primitives.store_halfword_acc(register_fed(LIGHT)) }
          end

          # Where rows are waiting in the second table: copy them into the table the display is
          # fed from, note that none are waiting now, and then +block+.
          def emit_if_light_rows_staged
            skip = @emitter.gensym
            emit_branch_if_zero(LIGHT_ROWS_STAGED, skip)
            emit_copy_staged_light_rows
            @primitives.store_word_immediate(0, @primitives.var_addr(LIGHT_ROWS_STAGED))
            yield
            @emitter.place_label(skip)
          end

          # The whole second table into the first, a word (two rows) at a time: five
          # instructions a word, a few hundred in all, where working the rows out is a few dozen
          # a row.
          def emit_copy_staged_light_rows
            top = @emitter.gensym
            @emitter.emit_number(ADDR, @light_staging)
            @emitter.emit_number(SPARE, @row_bend_table.fetch(LIGHT))
            @emitter.emit_number(TMP, TABLE_BYTES / 4)
            @emitter.place_label(top)
            @emitter.emit(ASM.ldr(ACC, ADDR))
            @emitter.emit(ASM.add_imm(ADDR, ADDR, 4))
            @emitter.emit(ASM.str_post(ACC, SPARE, 4))
            @emitter.emit(ASM.subs_imm(TMP, TMP, 1))
            @emitter.emit_branch(:bcond, top, cond: :ne)
          end

          # Go to +label+ when the variable +name+ holds nought.
          def emit_branch_if_zero(name, label)
            @primitives.load_var(ACC, name)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, label, cond: :eq)
          end

          # One thing's row 0: into the table, and straight into its register, since
          # whatever feeds the rest only starts moving numbers at the end of line 0. Nothing
          # else writes that register for a bending layer — a `scroll_by` on one leaves it
          # alone, because the layer's scroll is already in every entry of the table (see
          # BackgroundDrawing#emit_scroll_background).
          def emit_first_row(key)
            emit_first_row_into_table(key)
            emit_between_pictures { @primitives.store_halfword_acc(register_fed(key)) }
          end

          # Run the block only between pictures. Once one is being drawn the register is fed a
          # line at a time from the table, and a write would land on the line being drawn.
          def emit_between_pictures
            drawing = @emitter.gensym
            @emitter.emit_number(ADDR, REG_VCOUNT)
            @emitter.emit(ASM.load_halfword(TMP, ADDR))
            @emitter.emit(ASM.cmp_imm(TMP, VISIBLE_LINES))
            @emitter.emit_branch(:bcond, drawing, cond: :lt)
            yield
            @emitter.place_label(drawing)
          end

          # ...into the table alone, its value left in r0.
          def emit_first_row_into_table(key)
            @primitives.store_word_immediate(0, @primitives.var_addr(row_var(key)))
            emit_row_value(key)
            @emitter.emit_number(ADDR, @row_bend_table.fetch(key))
            @emitter.emit(ASM.store_halfword(ACC, ADDR))
          end

          # ...and the rest of its rows, from +first+ (1, row 0 having gone first) into the table at
          # +base+. The loop keeps its count in the block's own row variable, which the block
          # reads anyway: the block is free to reach a routine or the console's divide, and either
          # would land in whatever register a count was being held in.
          def emit_fill_row_table(key, base: @row_bend_table.fetch(key), first: 1)
            row = row_var(key)
            top = @emitter.gensym
            @primitives.store_word_immediate(first, @primitives.var_addr(row))
            @emitter.place_label(top)
            emit_row_value(key)
            @primitives.load_var(TMP, row)
            @emitter.emit(ASM.lsl_imm(SPARE, TMP, 1))         # two bytes an entry
            @emitter.emit_number(ADDR, base)
            @emitter.emit(ASM.add_reg(ADDR, ADDR, SPARE))
            @emitter.emit(ASM.store_halfword(ACC, ADDR))
            @emitter.emit(ASM.add_imm(TMP, TMP, 1))
            @primitives.store_var(TMP, row)
            @emitter.emit(ASM.cmp_imm(TMP, VISIBLE_LINES))
            @emitter.emit_branch(:bcond, top, cond: :lt)
          end

          # The variable a thing fed by rows is handed each row number in.
          def row_var(key) = key == LIGHT ? @light.row : @row_bends.fetch(key).row

          # The number for the row now in that variable, left in r0. First whatever else the
          # thing works out once a row. Then, for a bending layer, its offset, measured from the
          # layer's own scroll; for the light, its span, as the window's register holds one —
          # the left edge in the high byte and the right in the low.
          def emit_row_value(key)
            node = key == LIGHT ? @light : @row_bends.fetch(key)
            node.children.each { |child| @lowering.statement(child) }
            @lowering.value(key == LIGHT ? light_span : Build.binop(:+, node.offset, @row_bend_base[node.name]))
          end

          def light_span = Build.binop(:|, Build.binop(:<<, @light.left, Build.int(8)), @light.right)

          # Which of the console's layers draws this background. Outside tile mode there is
          # none, and the scroll registers do nothing — the same harmless fallback a plain
          # scroll takes.
          def bg_number(name)
            @layers[name] || 0
          end

          # The per-line handler, run from the interrupt dispatcher.
          #
          # The line the display is about to draw is one past the one it just finished, so
          # the offset written here is the next line's. On the display's last line that
          # wraps to the top line of the next frame, which is what keeps the topmost row of
          # the picture bent like all the others.
          def emit_row_bend_handler
            done = @emitter.gensym
            @emitter.emit_number(TMP, REG_VCOUNT)
            @emitter.emit(ASM.load_halfword(ACC, TMP))         # r0 = the line just finished
            @emitter.emit(ASM.cmp_imm(ACC, LAST_LINE))
            @emitter.emit(ASM.mov_imm_cond(:eq, ACC, 0))       # the last line sets up the next frame's first
            @emitter.emit(ASM.add_imm_cond(:ne, ACC, ACC, 1))  # ...otherwise the next line down
            @emitter.emit(ASM.cmp_imm(ACC, VISIBLE_LINES))
            @emitter.emit_branch(:bcond, done, cond: :ge)      # below the picture: nothing to bend
            if row_bend_tables?
              @emitter.emit(ASM.lsl_imm(SPARE, ACC, 1))        # two bytes an entry, held for them all
              feed_keys.each { |key| emit_if_bend_up(key) { emit_read_row_from_table(key) } }
            else
              # Every bend is told the line first, because working one offset out needs the
              # accumulator the line number is sitting in.
              feed_keys.each { |key| @primitives.store_var(ACC, row_var(key)) }
              emit_rows_without_table
            end
            @emitter.place_label(done)
          end

          # Each thing's number for this line, worked out here, with the fill's colour word saved
          # around them where a block can copy or fill: the block runs between any two of the
          # game's instructions, as a timer's handler does (Primitives#with_fill_word_saved).
          def emit_rows_without_table
            rows = -> { feed_keys.each { |key| emit_row_without_table(key) } }
            @lines_copy ? @primitives.with_fill_word_saved(&rows) : rows.call
          end

          # One thing's row, out of the table and into its register. The display reads that
          # register as it draws the line, so this is the whole of the handler's work — the
          # number was worked out in the gap between frames.
          def emit_read_row_from_table(key)
            @emitter.emit_number(ADDR, @row_bend_table.fetch(key))
            @emitter.emit(ASM.add_reg(ADDR, ADDR, SPARE))
            @emitter.emit(ASM.load_halfword(ACC, ADDR))
            @primitives.store_halfword_acc(register_fed(key))
          end

          # One thing's number for this line, worked out here and now and written. This is
          # what a program with no frame gets, having had no gap to work its rows out in
          # ahead of time.
          def emit_row_without_table(key)
            emit_row_value(key)
            @primitives.store_halfword_acc(register_fed(key))
          end
        end
      end
    end
  end
end
