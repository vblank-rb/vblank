# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      module Computer
        # One program, written out for a computer, as a tree of statements (Statements): globals,
        # routines, tables of numbers, and calls into a runtime. Make one per program, as a build's
        # own lowering (Native::Lowering writes the tree as C, JS::Lowering as JavaScript,
        # Ruby::Lowering as Ruby), and ask it for the text. Each build supplies #build_name, what a
        # refusal calls it, and the way its printer writes the tree.
        #
        # The shape follows the interpreter's own (Backends::Reference): a table naming the
        # method for each kind of statement, and one for each kind of value, so the two read
        # side by side and a kind missing from either table is one line to find. A kind this
        # backend cannot write yet is refused by name at the start, rather than half the program
        # being written first.
        #
        # What the program holds, top to bottom: the game's variables, every routine, the
        # program itself as rg_game_main (the runtime calls it once a frame from power-on, and it
        # carries on from where it stopped: Resumable), and
        # rg_game_dump_state, which a test build uses to print where every variable and list stands.
        class Lowering
          include BendSchedule
          include Picture
          include Sound
          include Saving
          include StartFileFills

          # The operators of a binop, by the rg_int32.h function that does each one.
          OPERATORS = Ractor.make_shareable({
                                              :+ => "rg_add", :- => "rg_sub", :* => "rg_mul",
                                              :/ => "rg_div", :% => "rg_mod",
                                              :& => "rg_and", :| => "rg_or", :^ => "rg_xor",
                                              :<< => "rg_shl", :>> => "rg_shr",
                                              :< => "rg_lt", :<= => "rg_le", :> => "rg_gt",
                                              :>= => "rg_ge", :== => "rg_eq", :!= => "rg_ne",
                                              and: "rg_both", or: "rg_either"
                                            })

          # Every kind this lowering writes, each by a method of its own called by name in #lower and
          # #value_by_kind; read by test_native_kind_coverage.rb and #refuse_unlowered_kinds!. A
          # declaration writes nothing where it is (#lower_nothing).
          STATEMENT_KINDS = (%i[
            program set add sub copy negate abs negate_abs clamp if loop repeat break_repeat next_repeat every after call
            call_one_of
            case halt stop wait_vblank timer_start timer_stop on_timer set_clock list_new list_push list_drop
            list_set list_fill list_copy list_sort list_pack screen clear_screen fill_rect draw_rect_at
            pixel draw_text draw_digit inside camera blit blit_pose draw_column_at draw_place fill_face
            save_region restore_region background affine_background scroll_background place_bar box_background
            scroll_rows shade_outside show_light_now set_tile set_tile_block show_map show_held_tiles background_colors
            color_list_holds show_picture_group load_table_group copy_tiles copy_owed_tiles load_sprite_tiles present_objects
            hide_sprites rumble fade tint pixelate see_through beep enable_sound play_song stop_music
            hold_music play_from_list play_sound_effect play_sample stop_sample wave stop_wave noise save_init
            save_store save_write save_erase save_load_list save_store_list
          ] + Nodes.of_role(:declaration)).freeze

          def lower(node)
            case node.kind
            when :program then lower_children(node)
            when :set then lower_set(node)
            when :add then lower_add(node)
            when :sub then lower_sub(node)
            when :copy then lower_copy(node)
            when :negate then lower_negate(node)
            when :abs then lower_abs(node)
            when :negate_abs then lower_negate_abs(node)
            when :clamp then lower_clamp(node)
            when :if then lower_if(node)
            when :loop then lower_loop(node)
            when :repeat then lower_repeat(node)
            when :break_repeat then [Statements::Break.new]
            when :next_repeat then lower_next_repeat(node)
            when :every then lower_every(node)
            when :after then lower_after(node)
            when :call then lower_call(node)
            when :call_one_of then lower_call_one_of(node)
            when :case then lower_case(node)
            when :halt then lower_halt(node)
            when :stop then lower_stop(node)
            when :wait_vblank then lower_wait_vblank(node)
            when :timer_start then lower_timer_start(node)
            when :timer_stop then lower_timer_stop(node)
            when :on_timer then lower_nothing(node)
            when :set_clock then lower_set_clock(node)
            when :list_new then lower_list_new(node)
            when :list_push then lower_list_push(node)
            when :list_drop then lower_list_drop(node)
            when :list_set then lower_list_set(node)
            when :list_fill then lower_list_fill(node)
            when :list_copy then lower_list_copy(node)
            when :list_sort then lower_list_sort(node)
            when :list_pack then lower_list_pack(node)
            when :screen then lower_screen(node)
            when :clear_screen then lower_clear_screen(node)
            when :fill_rect then lower_fill_rect(node)
            when :draw_rect_at then lower_draw_rect_at(node)
            when :pixel then lower_pixel(node)
            when :draw_text then lower_draw_text(node)
            when :draw_digit then lower_draw_digit(node)
            when :inside then lower_inside(node)
            when :camera then lower_camera(node)
            when :blit then lower_blit(node)
            when :blit_pose then lower_blit_pose(node)
            when :draw_column_at then lower_draw_column_at(node)
            when :draw_place then lower_draw_place(node)
            when :fill_face then lower_fill_face(node)
            when :save_region then lower_save_region(node)
            when :restore_region then lower_restore_region(node)
            when :background then lower_background(node)
            when :affine_background then lower_affine_background(node)
            when :scroll_background then lower_scroll_background(node)
            when :place_bar then lower_place_bar(node)
            when :box_background then lower_box_background(node)
            when :scroll_rows then lower_scroll_rows(node)
            when :shade_outside then lower_nothing(node)
            when :show_light_now then lower_show_light_now(node)
            when :set_tile then lower_set_tile(node)
            when :set_tile_block then lower_set_tile_block(node)
            when :show_map then lower_show_map(node)
            when :show_held_tiles then lower_show_held_tiles(node)
            when :background_colors then lower_background_colors(node)
            when :color_list_holds then lower_color_list_holds(node)
            # every picture is in reach whatever is up: nothing to do
            when :show_picture_group then lower_nothing(node)
            # every table is in reach the whole time
            when :load_table_group then lower_nothing(node)
            when :copy_tiles then lower_copy_tiles(node)
            when :copy_owed_tiles then lower_copy_owed_tiles(node)
            when :load_sprite_tiles then lower_load_sprite_tiles(node)
            when :present_objects then lower_present_objects(node)
            when :hide_sprites then lower_hide_sprites(node)
            when :rumble then lower_rumble(node)
            when :fade then lower_fade(node)
            when :tint then lower_tint(node)
            when :pixelate then lower_pixelate(node)
            when :see_through then lower_see_through(node)
            when :beep then lower_beep(node)
            when :enable_sound then lower_enable_sound(node)
            when :play_song then lower_play_song(node)
            when :stop_music then lower_stop_music(node)
            when :hold_music then lower_hold_music(node)
            when :play_from_list then lower_play_from_list(node)
            when :play_sound_effect then lower_play_sound_effect(node)
            when :play_sample then lower_play_sample(node)
            when :stop_sample then lower_stop_sample(node)
            when :wave then lower_wave(node)
            when :stop_wave then lower_stop_wave(node)
            when :noise then lower_noise(node)
            when :save_init then lower_save_init(node)
            when :save_store then lower_save_store(node)
            when :save_write then lower_save_write(node)
            when :save_erase then lower_save_erase(node)
            when :save_load_list, :save_store_list then lower_save_list_move(node)
            else lower_declaration_or_refuse(node)
            end
          end

          VALUE_KINDS = %i[
            int var_ref binop neg bit_not absolute clamped mul_fix div_fix shift_right held pressed pulled
            players_connected local_player chance table_get data_byte list_get list_len timer_ticks clock
            pixels_overlap save_read save_sum
          ].freeze

          def value_by_kind(node)
            case node.kind
            when :int then value_of_int(node)
            when :var_ref then value_of_var_ref(node)
            when :binop then value_of_binop(node)
            when :neg then value_of_neg(node)
            when :bit_not then value_of_bit_not(node)
            when :absolute then value_of_absolute(node)
            when :clamped then value_of_clamped(node)
            when :mul_fix then value_of_mul_fix(node)
            when :div_fix then value_of_div_fix(node)
            when :shift_right then value_of_shift_right(node)
            when :held then value_of_held(node)
            when :pressed then value_of_pressed(node)
            when :pulled then value_of_pulled(node)
            when :players_connected then value_of_players_connected(node)
            when :local_player then value_of_local_player(node)
            when :chance then value_of_chance(node)
            when :table_get then value_of_table_get(node)
            when :data_byte then value_of_data_byte(node)
            when :list_get then value_of_list_get(node)
            when :list_len then value_of_list_len(node)
            when :timer_ticks then value_of_timer_ticks(node)
            when :clock then value_of_clock(node)
            when :pixels_overlap then value_of_pixels_overlap(node)
            when :save_read then value_of_save_read(node)
            when :save_sum then value_of_save_sum(node)
            else raise LoweringError, "the native backend has no writer for #{node.kind.inspect}"
            end
          end

          # Every kind this backend cannot write yet, listed rather than found out. Native
          # trails the other two backends, so a kind may be missing here — but only on this list,
          # which test_native_kind_coverage.rb holds against every kind there is. A kind leaves
          # the list the day it joins STATEMENT_KINDS or VALUE_KINDS.
          NOT_LOWERED_YET = Ractor.make_shareable({ "a sound driver clock that changes" => %i[sound_clock] })

          # For each kind of NOT_LOWERED_YET, the verb whose answer (Console::Answers) tells whether
          # the console's own build makes it.
          VERB_OF_UNLOWERED_KIND = Ractor.make_shareable({ sound_clock: :sound_driver_clock })

          # How many bytes a slot of a list takes, by the width it was declared with.
          SLOT_BYTES = Ractor.make_shareable({ byte: 1, half: 2, word: 4, nil => 4 })

          # +title+ is the game's name, for the window. +seeded+ writes the routine that adds a seed to
          # the game's random numbers (#mix_seed) for a game of one player too, for a windowless program
          # handed a seed of a playing's own.
          def initialize(program, title: "VBlank", seeded: false)
            @program = program
            @title = title
            @seeded = seeded
            @names = Names.new
            @locals = 0
            @funcs = by_name(program.walk, :func)
            # The bend each background's rows are given (RowBends), in the order they are worked out.
            @bends = RowBends.new(program)
            # The game's light: the last one written, wherever, since it stands from power-on
            # (Reference#collect_definitions), or nil for a game with none.
            @shade = program.walk.select { |node| node.kind == :shade_outside }.last
            # ...and whether it takes turns with the scenes it is off in, set as each frame ends.
            @switches_shade = @shade && IR::LightScenes.switches?(program)
            # ...and whether a scene it is on in has a fade placed in the stack to take off
            # (Reference#lift_placed_fade_for_light).
            @light_lifts_placed_fade = @switches_shade && program.walk.any? { |node| IR::LightScenes.placed_fade?(node) }
            # What each timer does when it ticks: its handler, wherever that is written, since it
            # is the timer's from power-on (Nodes::OnTimer.of). And the number the runtime knows
            # each timer by.
            @tick_handlers = Nodes::OnTimer.of(program)
            @timers = timer_numbers
            @called = called_routines
            # Everything a run can reach: the program, every routine it calls, however deep, and
            # what each bend runs as its lines are worked out. A routine nothing calls is left
            # out of the file altogether, so nothing in it (a table it reads, a routine it calls)
            # can leave something declared and unused.
            @reachable = statements_from(program, *@called.map { |name| @funcs.fetch(name) }, *@bends.nodes,
                                         *@tick_handlers.values)
            @tables = by_name(program.walk, :table)
            @shadings = by_name(program.walk, :shading)
            @data = by_name(program.walk, :data, :bitmap)
            # A list is there, empty, from power-on wherever it is declared (the interpreter
            # gathers them before running), so its storage is the first declaration's.
            @lists = by_name(@reachable.reverse, :list_new)
            @slot_places = place_pools(program)
            @scenes = scene_numbers
            @start_file_fills = [] # what the routine reading the start file writes into the pictures' pixels (StartFileFills)
            @start_file_background_fills = [] # ...and into the tiles of each background whose map is read from it
            @start_file_marked_pixels = [] # ...and the pixels written as markers, put in their colours then
            @start_file_marked_numbers = [] # ...and the numbers of a table of colours written as markers
            @start_file_followed_tiles = [] # ...and which tiles of such a background are drawn from each list it follows
            @start_file_moving_cells = [] # ...and which of its cells show a tile taking turns through pictures
            @start_file_shading_fills = [] # ...and the colours and levels of each lit fill's shading read from it
            @start_file_tile_writes = [] # ...and the tiles a background read from it holds that draw something it does not fill
            @start_file_colors = nil # the colours it reads that are no part of a picture, once asked (StartFileFills#start_file_colors)
            prepare_picture
            prepare_sound
          end

          # Every step a run of the program can reach, values inside them included: what is
          # written out, and what is refused when it cannot be. A check that has to answer the same
          # as the lowering about a step in a routine nothing calls asks for this.
          def reachable_steps = @reachable

          # The runtime features (RuntimeFeatures) the program's steps need: all of them, not only
          # the ones a run can reach, because the picture's tables are made from the whole program
          # (Picture#prepare_picture). A background declared in a routine nothing calls is still
          # in them, and a reachable scroll of it still calls the feature's code.
          def runtime_features = @runtime_features ||= RuntimeFeatures.used_by(@program.walk)

          # How many bytes each type an array can be written in takes.
          ARRAY_TYPE_BYTES = Ractor.make_shareable({ "int8_t" => 1, "uint8_t" => 1, "int16_t" => 2, "uint16_t" => 2, "int32_t" => 4 })

          # The bytes the game sets aside for what the start file fills (Statements::StartFileArray): the
          # tables, colours and numbers a build that reads its pack as the game starts keeps while it runs,
          # in whichever language it is written. The written game names only their sizes, so what it holds
          # at run time is not in its length. Public for the tests of what such a build costs
          # (test/pack_stand_in_size_tests.rb); asking lowers the program, so ask a lowering made for it.
          def start_file_array_bytes
            top_level.sum { |item| item.is_a?(Statements::StartFileArray) ? item.count * ARRAY_TYPE_BYTES.fetch(item.type) : 0 }
          end

          # The bytes of room the game makes as it starts for the sprite pictures the start file fills
          # (StartFileFills#build_start_file_pixel_room), which the written game names only by size.
          # Public for the same tests; asking lowers the program.
          def start_file_image_room_bytes
            top_level
            (@image_pixel_count - @image_pixels_held) * ARRAY_TYPE_BYTES.fetch("int16_t")
          end

          # The bytes of room the game makes as it starts for the background tiles the start file fills,
          # the same way. Public for the same tests; asking lowers the program.
          def start_file_tile_room_bytes
            top_level
            (@tile_pixel_count - @tile_pixels_held) * ARRAY_TYPE_BYTES.fetch("uint16_t")
          end

          private

          # --- the file ---

          # Only what a run can reach is written: the compiler is told to treat an unused routine
          # or table as a mistake, which it is in C somebody wrote, and a routine nothing calls
          # never runs (the build has already warned about it).
          #
          # The routines are written first, the ones the picture asks the game through among
          # them, because writing them is what finds the art they draw with; the art then goes
          # above them in the file.
          #
          # Every routine that can wait for a frame is then made resumable (Resumable), so the place
          # the game has reached is in its globals between frames, in every language it is printed in.
          def top_level
            items = Resumable.new(top_level_items).items.map { |item| without_repeated_comments(item) }
            [*items, Statements::Function.new(name: @names.own("visit_state"), body: visit_state(items), exported: true)]
          end

          # A routine with each comment naming where in the game its statements were written left
          # out where the comment before it, read down the routine, already names the same line. A
          # Ruby loop in a game makes many statements from one line, and the comment above the first
          # stands for the rest. Each resumable step starts afresh, since a printer may write a step
          # as a function of its own.
          def without_repeated_comments(item)
            return item unless item.is_a?(Statements::Function)

            item.with(body: comments_once(item.body, [nil]))
          end

          # +last+ holds the comment last kept, shared by every body read after it in the routine.
          def comments_once(body, last)
            body.filter_map do |statement|
              case statement
              when Statements::Comment
                next if statement == last[0]

                last[0] = statement
              when Statements::If
                statement = statement.with(body: comments_once(statement.body, last),
                                           otherwise: comments_once(statement.otherwise, last))
              when Statements::While, Statements::Block
                statement = statement.with(body: comments_once(statement.body, last))
              when Statements::Steps
                statement = statement.with(steps: statement.steps.map { |step| comments_once(step, [nil]) })
              end
              statement
            end
          end

          # The game's half of the state image (runtime/rg_state.h): every global the build wrote and every
          # list, found among the finished top level, so a global added anywhere in the lowering, a
          # routine's place and locals among them (Resumable), is in the image without being named
          # here. A global is a field of one number, "game." and its name; a list is "list." and the
          # game's name for it. Then each patch of picture the game keeps under a sprite, "patch." and
          # its name, which the runtime keeps but only the build knows the size of.
          #
          # Last, the tiles of each background that follows several lists the game changes are copied
          # again from what each list holds (Picture#followed_tile_copies_again): the image holds the
          # number each list holds and not the tiles copied for it, and a picture owed as the state
          # was written is built from the tiles before the game runs another statement. Writing a
          # state, the tiles are as they should be already and nothing is copied.
          def visit_state(items)
            fields = items.flat_map do |item|
              case item
              when Statements::Global
                [Statements::Assign.new(item.name, call("rg_state_number", Statements::Text.new("game.#{item.name.text}"), item.name))]
              when Statements::ListStorage
                [eval_call("rg_state_list", Statements::Text.new("list.#{item.label}"), Statements::AddressOf.new(item.name))]
              else []
              end
            end
            patches = @patches.map do |name, buffer|
              eval_call("rg_patch_visit_state", Statements::Text.new("patch.#{name}"), Statements::Int.new(@patch_numbers.fetch(name)),
                        Statements::Int.new(buffer.width), Statements::Int.new(buffer.height))
            end
            fields + patches + followed_tile_copies_again
          end

          def top_level_items
            routines = @called.map { |name| Statements::Function.new(name: routine(name), body: body_of(@funcs.fetch(name))) }
            answers = [see_through_amounts, bend_offsets, work_out_bends, shade_span, shade_amount, timer_ticks,
                       sprites_over_picture_routine]
            main = Statements::Function.new(name: @names.own("main"), body: [*build_start_file_reads, *power_on, *lower(@program)], exported: true)
            # The routine reading the start file is written once the art is, which fixes how many pixels
            # there are, and before the arrays it asks for are written out.
            tables = constant_arrays
            art = picture_data
            start_file_routines = build_start_file_routines
            [Statements::Comment.new("Written by VBlank's native backend. Do not edit; build the game again."),
             *written_sound_array_defines, *marked_table_defines,
             Statements::Include.new("rg_int32.h"), Statements::Include.new("rg_runtime.h"), Statements::Include.new("rg_list.h"),
             Statements::Include.new("rg_screen.h"), Statements::Include.new("rg_sound.h"),
             Statements::Include.new("rg_save.h"), Statements::Include.new("rg_state.h"), *RuntimeFeatures.c_headers(runtime_features).map { |header| Statements::Include.new(header) },
             *variable_names.map { |name| Statements::Global.new(name: variable(name)) },
             *list_storage,
             *(@scenes.empty? ? [] : [Statements::Global.new(name: @names.own("scene"), value: -1)]),
             *(loops_ending_passes.empty? ? [] : [Statements::Global.new(name: running_loop_variable, value: 0)]),
             *held_colors_globals, *sprites_hidden_globals,
             *tables, *picked_tile_arrays, *art, *@drawing_arrays, title_array, controls_array, seats_array, keyboard_array, *sound_tables,
             save_memory_table,
             *@called.map { |name| Statements::Prototype.new(name: routine(name)) }, *build_start_file_prototypes,
             *routine_table_declarations,
             *routines, *answers, main, *start_file_routines,
             Statements::Function.new(name: @names.own("dump_state"), body: dump_state, exported: true),
             *(@program.several_players? || @seeded ? [Statements::Function.new(name: @names.own("mix_seed"), body: mix_seed, exported: true)] : [])]
          end

          # The game's name as a C string. A character outside plain ASCII is written as '?', since
          # what C keeps a character in may not hold more.
          def title_array
            bytes = @title.to_s.each_char.map { |char| char.ord.between?(32, 126) ? char.ord : "?".ord }
            Statements::ConstArray.new(name: @names.own("title"), type: "char", values: bytes + [0], exported: true)
          end

          # The keys and gamepad buttons the game adds to VBlank's layout, as the window, the Ruby
          # window and the web page read them (IR::ComputerControls.runtime_numbers): [0] for a game that adds
          # none.
          def controls_array
            Statements::ConstArray.new(name: @names.own("controls"), type: "int32_t",
                                       values: ComputerControls.runtime_numbers(@program.computer_controls), exported: true)
          end

          # The two keyboard players' keys a game for two or more starts on, as the window and the
          # web page read them (IR::ComputerControls.keyboard_numbers): [0] for a game for one.
          def keyboard_array
            Statements::ConstArray.new(name: @names.own("keyboard"), type: "int32_t",
                                       values: ComputerControls.keyboard_numbers(@program.max_players), exported: true)
          end

          # The most players the build seats (`players:`), 0 for a game that names none, as the
          # window, the Ruby window and the web page read it: only a game for two or more gives
          # player 2 keys and each gamepad a player of its own (rg_seats.h, Live::Seats).
          def seats_array
            Statements::ConstArray.new(name: @names.own("seats"), type: "int32_t", values: [@program.max_players || 0], exported: true)
          end

          # A program that waits for frames shows nothing until its first frame is set up
          # (Reference#run): the console's picture is switched off until then.
          def power_on
            waits = @program.walk.any? { |node| node.kind == :wait_vblank }
            [*(waits ? [eval_call("rg_screen_hold", Statements::Int.new(1))] : []), *sound_power_on]
          end

          # What a run can reach, as IR::Reach works it out for every lowering: the statements under a
          # root, the routines they name, every routine reached from the program, from what each
          # bend runs and from what each timer does when it ticks, and every variable.
          def statements_under(root) = Reach.statements_under(root)
          def statements_from(*roots) = Reach.statements_from(*roots)
          def routines_named(nodes) = Reach.routines_named(nodes)
          def called_routines = Reach.routines(@program, also: [*@bends.nodes, *@tick_handlers.values])
          def variable_names = @variable_names ||= (Reach.variables(@program) + loop_variables).uniq

          def by_name(nodes, *kinds) = nodes.select { |node| kinds.include?(node.kind) }.to_h { |node| [node.name, node] }

          # The routine a match played by several machines calls once, after the game has set itself up, to add the
          # match's shared seed (rg_match_seed, nought when the game is played alone) to the game's random
          # numbers: what makes the colours `rand` picks differ from one match to the next and agree within one.
          # A game that never draws one has an empty routine, and a game for one player has none at all, so it
          # builds as it did before matches were played, unless it is built for a playing's own seed
          # (+seeded+), which the windowless C program adds the same way (`--seed`, rg_headless.c).
          def mix_seed
            stream = Builder::Randomness::RNG_STATE
            return [] unless variable_names.include?(stream)

            [assign(stream, call("rg_add", variable(stream), call("rg_match_seed")))]
          end

          # Every variable and then every list the game keeps, for a test build to print.
          def dump_state
            variable_names.map { |name| eval_call("rg_dump_variable", Statements::Text.new(name.to_s), variable(name)) } +
              @lists.keys.map { |name| eval_call("rg_dump_list", Statements::AddressOf.new(list(name))) }
          end

          # The numbers fixed when the program is built that a run reads: tables, and the bytes
          # of data and pictures.
          #
          # A table read from the file the program is handed as it starts is written as its size
          # alone, and filled from the file before the game's first statement (StartFileFills).
          def constant_arrays
            tables_read.map do |table|
              name = @names.of(:table, table.name)
              next Statements::StartFileArray.new(name: name, type: table_type(table), count: table.entry_count) if table.read_from_file?

              Statements::ConstArray.new(name: name, type: table_type(table), values: table_entries(table))
            end + @data.values.select { |data| arrays_read.include?(data.name) }.map do |data|
              refuse_picture_from_start_file!(data.name, "a piece of data read a byte at a time")
              bytes = data.kind == :data ? data.bytes : data.pixels
              Statements::ConstArray.new(name: @names.of(:data, data.name), type: "uint8_t", values: bytes.bytes)
            end + start_file_color_arrays + start_file_sound_number_arrays
          end

          # The names of the tables and the data a run reads, by an entry or by copying a run of them.
          def arrays_read
            @arrays_read ||= @reachable.filter_map do |node|
              case node.kind
              when :table_get, :data_byte then node.name
              when :list_copy, :load_sprite_tiles then node.table
              end
            end.uniq
          end

          # The tables a run reads.
          def tables_read = @tables.values.select { |table| arrays_read.include?(table.name) }

          # The C type a table's entries are kept in, by the width the game declared and whether
          # they are signed, with the range that type holds.
          TABLE_TYPES = Ractor.make_shareable({ [:byte, true] => ["int8_t", -128..127], [:byte, false] => ["uint8_t", 0..255],
                                                [:half, true] => ["int16_t", -32_768..32_767],
                                                [:half, false] => ["uint16_t", 0..65_535] })

          # Each of those as the number rg_list.h knows it by (RG_TABLE_INT8...).
          TABLE_KEPT_AS = Ractor.make_shareable({ "int8_t" => 0, "uint8_t" => 1, "int16_t" => 2, "uint16_t" => 3, "int32_t" => 4 })

          # A table kept at the width the game declared it, as the cartridge keeps it: a byte or a
          # half, signed or not, and a whole word otherwise. The build has already checked every
          # entry fits; a table built by hand that names no width, or whose entries do not fit the one it
          # names, keeps whole words. Reading an entry widens it back to a whole number, so nothing
          # that reads one changes.
          def table_type(table)
            type, range = TABLE_TYPES[[table.width, table.signed ? true : false]]
            type && table_entries(table).all? { |v| range.cover?(v) } ? type : "int32_t"
          end

          # A table's entries as the whole numbers a game reads.
          def table_entries(table) = table.values.map { |v| Int32.wrap(v) }

          def list_storage
            @lists.values.map do |node|
              Statements::ListStorage.new(name: list(node.name), items: @names.of(:list, "#{node.name}.items"),
                                 capacity: list_capacities.fetch(node.name).max, width: slot_place(node.name).width,
                                 label: node.name.to_s)
            end
          end

          # --- pools (Backends::PoolLayout) ---
          #
          # A pool is kept in the layout its placement gives, and these builds keep every pool as lists,
          # whatever layout the game names for the console it is made as: a list of the runtime's for
          # each of the pool's lists (runtime/rg_list.h), each item as wide as the list. A layout is
          # where a cartridge keeps a pool in the console's memory so its processor reaches a field
          # in fewer instructions; a build for a computer has no such memory to fit, its runtime
          # reaches an item by index whatever the layout, and it is checked against the interpreter,
          # which keeps every pool as lists. So the build made as any console is the same text for the
          # same game, and a pool laid out its console's way plays here as it always has.
          #
          # Every list's item width is read from its slot's place (#slot_place), a pool's from the
          # placement, so a layout these builds take later is placed in one spot. The headless run
          # reads the items back as the runtime prints them, a number each, so a pool's list needs
          # no place of its own there.
          def self.pool_layout(_shape) = PoolLayout::ADAPTERS.fetch(:lists)

          # Every pool's slot lists placed (#pool_layout), by list.
          def place_pools(program)
            (program.pools || []).each_with_object({}) do |shape, places|
              placement = self.class.pool_layout(shape).place(shape)
              refuse_unmade_pool_placement!(shape, placement)
              places.merge!(placement.slots)
            end
          end

          # Where a list's slots are, in bytes: a pool's list as its layout placed it, any other a
          # slot of its declared width after another.
          def slot_place(name)
            @slot_places.fetch(name) do
              bytes = SLOT_BYTES.fetch(@lists.fetch(name).width)
              PoolLayout::SlotPlace.new(area: name, offset: 0, stride: bytes, width: bytes, scale: 1)
            end
          end

          # A placement the runtimes cannot keep: anything but a list of the runtime's for each list,
          # items one after another as wide as the list.
          def refuse_unmade_pool_placement!(shape, placement)
            placement.slots.each do |list, slot|
              declared = @lists[list] or next
              next if slot.area == list && slot.scale == 1 && slot.offset.zero? && slot.stride == slot.width &&
                      slot.width == SLOT_BYTES.fetch(declared.width)

              raise LoweringError, "pool :#{shape.name} is placed as #{placement.layout}, which #{build_name} cannot keep"
            end
          end

          # One array of routines for each list a call-by-number picks from.
          def routine_table_declarations
            calls = @reachable.select { |node| node.kind == :call_one_of }
            calls.map(&:targets).uniq.map do |targets|
              Statements::FunctionTable.new(name: routine_table_name(targets), functions: targets.map { |name| routine(name) })
            end
          end

          # --- refusing what cannot be written yet ---

          # What a refusal calls the build this lowering makes: each build names its own.
          def build_name = raise(NotImplementedError, "#{self.class} must say what its build is called")

          # What is refused is only what the program can reach: a console-only step in a routine
          # nothing calls never runs, so the game as C plays the same without it, as the
          # interpreter does, which complains of one only when it is reached.
          def refuse_unlowered_kinds!
            hardware = @reachable.map(&:kind).uniq.select { |kind| Portability.hardware_only?(kind) }
            unless hardware.empty?
              raise LoweringError,
                    "this program uses #{hardware.map(&:inspect).join(', ')}, which only means something on " \
                    "the console itself, so #{build_name} cannot make it."
            end

            missing = @reachable.map(&:kind).uniq.reject do |kind|
              STATEMENT_KINDS.include?(kind) || VALUE_KINDS.include?(kind) || %i[else].include?(kind)
            end
            return if missing.empty?

            # Every kind is either written or listed as not yet (test_native_kind_coverage.rb
            # holds that), so a kind on neither is a mistake in this file, not in the game.
            unknown = missing - NOT_LOWERED_YET.values.flatten
            unless unknown.empty?
              raise LoweringError, "the native backend has no writer for #{unknown.map(&:inspect).join(', ')}"
            end

            parts = NOT_LOWERED_YET.select { |_, kinds| kinds.intersect?(missing) }.keys.join(", ")
            raise NotMadeYet.new("this program uses #{missing.map(&:inspect).join(', ')}, which #{build_name} " \
                                 "cannot make yet (#{parts}).#{' The cartridge build can.' if cartridge_makes?(missing)}",
                                 part: parts)
          end

          # Whether the cartridge build of the game's console makes each of +kinds+, of
          # NOT_LOWERED_YET.
          private def cartridge_makes?(kinds)
            answers = Console.for(@program.described_console.name).answers
            kinds.all? { |kind| answers.answer(VERB_OF_UNLOWERED_KIND.fetch(kind)).works? }
          end

          # --- statements ---

          # Each statement of a body, after where it was written — and, before any statement the
          # interpreter paints an owed rebuild of the picture for, the same painting (see
          # Reference.defers_repaint?, which this asks rather than keeping a copy of the rule).
          def body_of(node) = statements_of(node.children)

          # The same for a list of statements.
          def statements_of(children)
            children.flat_map do |child|
              paint = Reference.defers_repaint?(child) ? [] : [eval_call("rg_screen_paint_owed_rebuild")]
              [*source_comment(child), *paint, *lower(child)]
            end
          end

          # Where in the game a statement was written, for a person reading what was built. The file
          # is handed on, so it names no folder of the author's machine (Messages::ShownPath).
          def source_comment(node)
            node.source ? [Statements::Comment.new(Messages::ShownPath.of(node.source, @program.game_folder))] : []
          end

          def lower_children(node) = body_of(node)

          def lower_nothing(_node) = []

          # A declaration is gathered before the program is written, so it writes nothing where
          # it is; any other kind with no writer is a mistake in this file.
          def lower_declaration_or_refuse(node)
            return lower_nothing(node) if Nodes.of_role(:declaration).include?(node.kind)

            raise LoweringError, "the native backend has no writer for #{node.kind.inspect}"
          end

          # A variable set to itself changes nothing, and C's compiler refuses the statement
          # written out, so nothing is written for one. A game comes to it honestly: a helper
          # that takes where to keep its answer, handed the place the answer already is.
          def lower_set(node)
            return [] if node.value.is_a?(Node) && node.value.kind == :var_ref && node.value.name == node.var

            [assign(node.var, value(node.value))]
          end

          def lower_add(node) = [assign(node.var, call("rg_add", variable(node.var), value(node.operand)))]
          def lower_sub(node) = [assign(node.var, call("rg_sub", variable(node.var), value(node.operand)))]
          def lower_copy(node) = node.dest == node.src ? [] : [assign(node.dest, variable(node.src))]
          def lower_negate(node) = [assign(node.var, call("rg_neg", variable(node.var)))]
          def lower_abs(node) = [assign(node.var, call("rg_abs", variable(node.var)))]

          # -|v|: turned round only when it is above nought, so the lowest number stays itself.
          def lower_negate_abs(node)
            v = variable(node.var)
            [Statements::If.new(condition: call("rg_gt", v, Statements::Int.new(0)), body: [assign(node.var, call("rg_neg", v))])]
          end

          def lower_clamp(node)
            [assign(node.var, call("rg_clamp", variable(node.var), value(node.min), value(node.max)))]
          end

          def lower_if(node)
            otherwise = node.else ? body_of(node.else) : []
            [Statements::If.new(condition: value(node.cond), body: body_of(node), otherwise: otherwise)]
          end

          # Reference#exec_loop: the loop's statements in the order its console runs them
          # (IR::Frames.loop_in_console_order). On a console that places a frame's sprites and
          # scroll before its wait, each pass ends by placing them, and the first wait comes once
          # before the loop.
          def lower_loop(node)
            order = console_loop(node)
            running = loops_ending_passes.any? ? [Statements::Assign.new(running_loop_variable, Statements::Int.new((loops_ending_passes.index(node) || -1) + 1))] : []
            [*statements_of(order.before), *running, *loop_begun_calls,
             Statements::While.new(condition: Statements::Int.new(1), body: statements_of(order.each_time))]
          end

          def console_loop(node)
            (@console_loops ||= {})[node.object_id] ||= Frames.console_order_of(node, @program.described_console)
          end

          # The game loops that end each pass by placing the frame's writes
          # (IR::Frames::ConsoleLoop#pass_end), which a halt has to end as the running one does.
          def loops_ending_passes
            @loops_ending_passes ||= @program.walk.select { |node| node.kind == :loop && console_loop(node).pass_end.any? }
          end

          # Which of those is running, counted from 1, and nought for none: a halt can be anywhere,
          # in a routine called from any loop or from none (#lower_halt).
          def running_loop_variable = @names.own("loop_running")

          # The variables the game loops keep of their own in their console's order.
          def loop_variables = @program.walk.select { |node| node.kind == :loop }.flat_map { |node| console_loop(node).variables }

          # A counted loop. The count is read once, before the first pass, as the interpreter
          # reads it; the index counts 0, 1, 2... and is stored in the game's variable at the
          # top of each pass; and +stop_when+ is asked before the body, so a loop already
          # finished on its first pass runs the body no times.
          def lower_repeat(node)
            count = local_name("count")
            index = local_name("index")
            pass = []
            pass << assign(node.index, index) if node.index
            pass << Statements::If.new(condition: value(node.stop_when), body: [Statements::Break.new]) if node.stop_when
            repeat_indexes.push(index)
            begin
              pass.concat(body_of(node))
            ensure
              repeat_indexes.pop
            end
            pass << next_turn(index)
            [Statements::Block.new([Statements::Local.new(name: count, value: value(node.count)),
                           Statements::Local.new(name: index, value: Statements::Int.new(0)),
                           Statements::While.new(condition: call("rg_lt", index, count), body: pass)])]
          end

          # Ruby's `next` in a repeat (IR::LoopJumps): the innermost loop's index steps on, as the end of
          # its turn would, and the loop goes back to its test.
          def lower_next_repeat(_node) = [next_turn(repeat_indexes.last), Statements::Continue.new]

          def next_turn(index) = Statements::Assign.new(index, call("rg_add", index, Statements::Int.new(1)))

          # The index locals of the repeats being lowered, the innermost last.
          def repeat_indexes = (@repeat_indexes ||= [])

          # A beat (`every`, `after`) is the plain statements IR::Frames turns it into.
          def lower_beat(node) = Frames.beat_statements(node).flat_map { |statement| lower(statement) }

          alias lower_every lower_beat
          alias lower_after lower_beat

          def lower_call(node) = [Statements::Eval.new(Statements::Call.new(function: routine(node.target)))]

          def eval_call(function, *args) = Statements::Eval.new(call(function, *args))

          # One of a list of routines by a number the game works out. The number is checked
          # against the ends of the list before the array is read, so a number naming no
          # routine calls nothing.
          def lower_call_one_of(node)
            which = local_name("which")
            last = Statements::Int.new(node.targets.length - 1)
            in_range = call("rg_both", call("rg_ge", which, Statements::Int.new(0)), call("rg_le", which, last))
            picked = Statements::Index.new(routine_table_name(node.targets), which)
            [Statements::Block.new([Statements::Local.new(name: which, value: value(node.which)),
                           Statements::If.new(condition: in_range, body: [eval_call("rg_call_routine", picked)])])]
          end

          # Picks the scene to run by the variable, read once: a scene usually ends by setting
          # the variable to the next scene, and reading it again per clause would run that one
          # too, in the same pass.
          def lower_case(node)
            state = local_name("state")
            clauses = node.clauses.map do |clause_value, target|
              Statements::If.new(condition: call("rg_eq", state, Statements::Int.new(clause_value)), body: scene_call_statements(target))
            end
            note = Frames.note_name_at_dispatch(node, @program.walk.select { |each| each.kind == :loop }.map { |each| console_loop(each) })
            noting = note ? [assign(note, variable(node.var))] : []
            [Statements::Block.new([*noting, Statements::Local.new(name: state, value: variable(node.var)), *clauses])]
          end

          # The statements that run +scene+ for a pass. A scene taking over is remembered, so what
          # a scene does as it arrives — its screen, its scenery — happens on the frame it changes
          # and not again while it stays. A scene that loads first and is handed over to has that
          # pass to itself for its pictures, and its routine runs from the pass after; the scene up
          # at power-on, which nothing handed over to, runs on the first pass all the same (see
          # IR::SceneHandover::Arrival#loads_first?). Before any scene, the note holds -1.
          def scene_call_statements(scene)
            current = @names.own("scene")
            number = Statements::Int.new(@scenes.fetch(scene))
            work = [Statements::Eval.new(Statements::Call.new(function: routine(scene)))]
            arriving = [Statements::Assign.new(current, number), *scene_arrival(scene)]
            taking_over = call("rg_ne", current, number)
            return [Statements::If.new(condition: taking_over, body: arriving), *work] unless @handover.arrival(scene).loads_first?

            at_power_on = local_name("at_power_on")
            [Statements::If.new(condition: taking_over,
                       body: [Statements::Local.new(name: at_power_on, value: call("rg_eq", current, Statements::Int.new(-1))),
                              *arriving, Statements::If.new(condition: at_power_on, body: work)],
                       otherwise: work)]
          end

          # A pass that halts ends as every pass does, with its sprites and scroll placed: the
          # running game loop's (Reference#place_pass_end_before_halt), and nothing before any runs.
          def lower_halt(_node)
            ends = loops_ending_passes.each_with_index.map do |ending, i|
              order = console_loop(ending)
              Statements::If.new(condition: call("rg_eq", running_loop_variable, Statements::Int.new(i + 1)),
                        body: statements_of(order.pass_end))
            end
            [*ends, eval_call("rg_halt")]
          end

          # Reference#exec_stop: the runtime faults in the words the build kept.
          # Each place in the words is a number the line holds, handed over as the game stops.
          def lower_stop(node) = [eval_call("rg_stop", Statements::Text.new(node.message), *(node.values || []).map { |each| value(each) })]

          # Reference#exec_rumble. A desktop or a web page shakes no gamepad yet, but the runtime
          # keeps the motor as the console runs it, on a console whose cartridge carries one.
          def lower_rumble(node) = [eval_call("rg_rumble", value(node.frames), value(node.pattern))]

          # --- timers (Reference#exec_timer_start, #exec_timer_stop, #timer_ticks) ---

          # The most timers a game may have (RG_MAX_TIMERS).
          MAX_TIMERS = 32

          # Every timer the program names, by starting it, stopping it, reading it or saying what
          # it does when it ticks, and the number the runtime knows each by.
          def timer_numbers
            names = @program.walk.filter_map do |node|
              case node.kind
              when :timer_start, :timer_stop, :timer_ticks then node.name
              when :on_timer then node.timer
              end
            end.uniq
            if names.size > MAX_TIMERS
              raise LoweringError, "this program has #{names.size} timers, and #{build_name} has room for #{MAX_TIMERS}."
            end

            names.each_with_index.to_h
          end

          def timer_number(name) = Statements::Int.new(@timers.fetch(name))

          # The interpreter's sixty frames a second go with the rate, so the C divides by the
          # number Ruby divides by.
          def lower_timer_start(node)
            [eval_call("rg_timer_start", timer_number(node.name), Statements::Int.new(node.hz), Statements::Int.new(Reference::FRAME_RATE))]
          end

          def lower_timer_stop(node) = [eval_call("rg_timer_stop", timer_number(node.name))]
          def value_of_timer_ticks(node) = call("rg_timer_ticks", timer_number(node.name))

          # The routine the runtime calls for each tick of a timer (Reference#accrue_timer),
          # running what that timer does when it ticks. Where a handler is written, nothing
          # runs: it is its timer's, not the line's (Reference#exec_on_timer).
          def timer_ticks
            handlers = @tick_handlers.map do |timer, handler|
              Statements::If.new(condition: call("rg_timer_ticking", timer_number(timer)), body: body_of(handler))
            end
            Statements::Function.new(name: @names.own("timer_ticks"), body: handlers, exported: true)
          end

          # A game whose light takes turns sets first whether the scene that just ran has it on
          # (Reference#advance_frame). The runtime ends the frame (shows it, reads the buttons, keeps time), and the frame
          # counters the program can read move on, where the interpreter moves them. Last, a game
          # that bends a background it has works every bend's lines out for the pass to come
          # (Reference#work_out_bends), and a game with a light works out where it falls
          # (Reference#work_out_shade).
          #
          # A console that places a pass's scroll before its wait works the bends out there too,
          # first of all, so a row's bend and its scroll show on one frame.
          def lower_wait_vblank(_node)
            count = variable(Frames::COUNT)
            bends = @bends.empty? ? [] : [eval_call("rg_screen_work_out_bends")]
            bends_first = @program.described_console.sprites_placed_before_wait
            [*(bends_first ? bends : []),
             *(@switches_shade ? [eval_call("rg_shade_switch", variable(IR::LightScenes::ON))] : []),
             *(@light_lifts_placed_fade ? [eval_call("rg_lift_placed_fade_for_light", variable(IR::LightScenes::ON))] : []),
             eval_call("rg_wait_vblank"),
             assign(Frames::COUNT, call("rg_add", count, Statements::Int.new(1))),
             assign(Frames::SEEN, count),
             assign(Frames::STEP, Statements::Int.new(1)),
             *(bends_first ? [] : bends),
             *lower_show_light_now(nil)]
          end

          # The light worked out again where this is reached, so the picture shown at the next
          # frame's end is read with it (Reference#exec_show_light_now) — as every gap does too.
          def lower_show_light_now(_node) = @shade ? [eval_call("rg_screen_work_out_shade")] : []

          # --- lists (runtime/rg_list.h does the work and the checking) ---

          # A list declared with several capacities (#list_capacities) takes this declaration's
          # first; its storage has room for the most of them (#list_storage).
          def lower_list_new(node)
            made = node.full_of ? list_call("rg_list_full", node, Statements::Int.new(node.full_of)) : list_call("rg_list_empty", node)
            return [made] unless list_capacities.fetch(node.name).length > 1

            [list_call("rg_list_set_capacity", node, Statements::Int.new(node.capacity)), made]
          end

          # The capacities each list is declared with, by name: one, or several where scenes declare a
          # list of one name each their own way. Each declaration makes the list anew at its own
          # capacity (Reference#exec_list_new), as LoweringPlan#list_capacities says for the cartridges.
          def list_capacities
            @list_capacities ||= @reachable.select { |node| node.kind == :list_new }
                                           .group_by(&:name).transform_values { |made| made.map(&:capacity).uniq }
          end
          def lower_list_push(node) = [list_call(item_access_function("rg_list_push", node.name), node, value(node.value))]
          def lower_list_drop(node) = [list_call("rg_list_drop", node, Statements::Int.new(node.from == :front ? 1 : 0))]
          def lower_list_set(node) = [list_call(item_access_function("rg_list_set", node.name), node, value(node.index), value(node.value))]

          def lower_list_fill(node)
            [list_call("rg_list_fill", node, value(node.from), value(node.count), value(node.value))]
          end

          # A copy into the list of runs that show only where a cell of the file is pointed at them
          # is made only once one is (StartFileFills#made_where_any_run_pointed).
          def lower_list_copy(node)
            table = @tables.fetch(node.table)
            kept = TABLE_KEPT_AS.fetch(table_type(table))
            copy = list_call("rg_list_copy", node, @names.of(:table, node.table), Statements::Int.new(kept), Statements::Int.new(table.entry_count),
                             value(node.at), Statements::Int.new(node.count))
            runs = runs_painted_from(node.name)
            [runs.empty? ? copy : made_where_any_run_pointed(runs.map(&:name), copy)]
          end

          # Reference#exec_list_pack, written as the loop it stands for: a computer sets a byte in a
          # few instructions, so a routine of its own would save little.
          def lower_list_pack(node) = ListPacking.loops_for(node).flat_map { |loop| lower(loop) }

          # Reference#exec_list_sort, as one call: the runtime sorts the list in place by the
          # numbers +by+ holds, stably.
          #
          # With +shown+, whether each place shows is written into an array of its own first, a place
          # at a time, and the runtime puts every item not showing behind the rest.
          def lower_list_sort(node)
            return node.children.flat_map { |child| lower(child) } if node.by.nil? # the items alone: the insertion sort that means it

            by = Statements::AddressOf.new(list(node.by))
            descending = Statements::Int.new(node.descending ? 1 : 0)
            return [list_call("rg_list_sort", node, by, descending)] unless node.shown

            shown = drawing_array("shown", "int32_t", Array.new(node.shown.length, 0), writable: true)
            marks = node.shown.each_with_index.map do |showing, place|
              Statements::Assign.new(Statements::Index.new(shown, Statements::Int.new(place)), value(showing))
            end
            [*marks, list_call("rg_list_sort_shown", node, by, descending, shown)]
          end

          def list_call(function, node, *args)
            Statements::Eval.new(call(function, Statements::AddressOf.new(list(node.name)), *args))
          end

          # The runtime function that reads or writes one item of the list +name+ (rg_list_get,
          # rg_list_set, rg_list_push). Every runtime takes the one name; a runtime with a function
          # for each width of item names it here (Native::Lowering).
          def item_access_function(function, _name) = function

          # --- values ---

          def value(operand)
            case operand
            when Integer then Statements::Int.new(Int32.wrap(operand))
            when Symbol then variable(operand)
            when Node then value_by_kind(operand)
            else raise LoweringError, "cannot write #{operand.inspect} as a number"
            end
          end

          def value_of_int(node) = Statements::Int.new(Int32.wrap(node.value))
          def value_of_var_ref(node) = variable(node.name)
          def value_of_binop(node) = call(OPERATORS.fetch(node.op), value(node.lhs), value(node.rhs))
          def value_of_neg(node) = call("rg_neg", value(node.operand))
          def value_of_bit_not(node) = call("rg_not", value(node.operand))
          def value_of_absolute(node) = call("rg_abs", value(node.operand))
          # An end that is the farthest a whole number reaches is not tested (ClampEnds).
          def value_of_clamped(node)
            floor = ClampEnds.floor_tested?(node.min)
            ceiling = ClampEnds.ceiling_tested?(node.max)
            return call("rg_clamp", value(node.operand), value(node.min), value(node.max)) if floor && ceiling
            return call("rg_at_least", value(node.operand), value(node.min)) if floor
            return call("rg_at_most", value(node.operand), value(node.max)) if ceiling

            value(node.operand)
          end
          def value_of_mul_fix(node) = call("rg_mul_fix", value(node.lhs), value(node.rhs), fraction_bits(node))
          def value_of_div_fix(node) = call("rg_div_fix", value(node.lhs), value(node.rhs), fraction_bits(node))

          # How many bits of a number hold its fraction. rg_int32.h is written for 0 to 32,
          # which is every scale the framework uses; any other would shift past what its 64-bit
          # sums can hold.
          def fraction_bits(node)
            bits = node.fraction_bits
            raise LoweringError, "a fraction kept in #{bits} bits cannot be written as C (0 to 32 can)" unless bits.between?(0, 32)

            Statements::Int.new(bits)
          end
          def value_of_shift_right(node) = call("rg_shr", value(node.operand), Statements::Int.new(node.bits))

          # A reading of the cartridge's clock, asked of the runtime by its place in
          # IR::Clock::READINGS. Where the time comes from is the runtime's driver's to set: the
          # computer's clock in a window, the test's moment with none (rg_driver.h).
          #
          # A time the game set is added on, from the two saved numbers it is kept in, in a game
          # that sets one (see IR::Clock::OFFSET_DAYS).
          def value_of_clock(node)
            offsets = sets_clock? ? IR::Clock::OFFSETS.map { |name| variable(name) } : [Statements::Int.new(0), Statements::Int.new(0)]
            call("rg_clock_reading", Statements::Int.new(IR::Clock::READINGS.index(node.reading)), *offsets)
          end

          def sets_clock? = @sets_clock.nil? ? (@sets_clock = IR::Clock.sets_clock?(@program)) : @sets_clock

          # Setting the clock: the runtime works out how far the time set is from its clock's, and
          # the game keeps the two parts in its saved numbers (Reference#exec_set_clock).
          def lower_set_clock(node)
            parts = [node.year, node.month, node.day, node.hour, node.minute, node.second].map { |part| value(part) }
            [eval_call("rg_clock_set_to", *parts),
             assign(IR::Clock::OFFSET_DAYS, call("rg_clock_kept_days", variable(IR::Clock::OFFSET_DAYS))),
             assign(IR::Clock::OFFSET_SECONDS, call("rg_clock_kept_seconds", variable(IR::Clock::OFFSET_SECONDS)))]
          end

          def value_of_held(node) = button_call("rg_held", node)
          def value_of_pressed(node) = button_call("rg_pressed", node)

          # How far a button is pulled. A build for a computer asks the runtime about a gamepad's
          # triggers, which the window hands it part pulled (IR::Buttons.pull_shift); every other
          # button, and every button of a build for a cartridge, is all or nothing, as the
          # interpreter answers it (Reference#value_of_pulled).
          def value_of_pulled(node)
            return value(Build.pulled_as_held(node)) unless @program.for_computer && Buttons::PULLED_BUTTONS.include?(node.button)

            call("rg_pulled", Statements::Int.new(button_number(node.button)), Statements::Int.new(Buttons.pull_shift(node.button)),
                 Statements::Int.new(node.player))
          end

          # The first player's button is a bit to look at. Anything that names another player asks
          # the runtime about that player's buttons, by number (0 for any connected player), and a
          # mask of the buttons it asks about in one player's bits (IR::Buttons.player_mask).
          def button_call(reader, node)
            return call(reader, Statements::Int.new(button_number(node.button))) if node.player == 1

            player = node.player == Buttons::ANY ? 0 : node.player
            mask = Buttons.player_mask(Buttons.names_asked(node.button, 1), 1)
            call("#{reader}_by", Statements::Int.new(player), Statements::Int.new(mask))
          end

          # How many players are connected now (IR::Buttons.masks): the length of the list of
          # buttons the driver hands the runtime each pass.
          def value_of_players_connected(_node) = call("rg_players_connected")
          def value_of_local_player(_node) = call("rg_local_player")

          # A chance holds when the random draw lands below the threshold.
          def value_of_chance(node) = call("rg_lt", value(node.draw), Statements::Int.new(node.percent))

          # A table read with an index out of range made safe the way the other backends make
          # it: a table whose length is a power of two wraps the index (what an angle wants),
          # any other clamps it to the ends.
          def value_of_table_get(node)
            count = @tables.fetch(node.name).entry_count
            index = value(node.index)
            safe = if count.positive? && (count & (count - 1)).zero?
                     call("rg_and", index, Statements::Int.new(count - 1))
                   else
                     call("rg_clamp", index, Statements::Int.new(0), Statements::Int.new(count - 1))
                   end
            Statements::Index.new(@names.of(:table, node.name), safe)
          end

          def value_of_list_get(node)
            call(item_access_function("rg_list_get", node.name), Statements::AddressOf.new(list(node.name)), value(node.index))
          end
          def value_of_list_len(node) = call("rg_list_length", Statements::AddressOf.new(list(node.name)))

          # One byte of a named piece of data. The index is a number written in the program, so
          # one past the end is refused here, where the interpreter would refuse it as it runs.
          def value_of_data_byte(node)
            data = @data.fetch(node.name) { raise LoweringError, "reference to undefined data #{node.name.inspect}" }
            length = (data.kind == :data ? data.bytes : data.pixels).bytesize
            unless node.index.between?(0, length - 1)
              raise LoweringError, "data_byte index #{node.index} is past the end of #{node.name.inspect}"
            end

            Statements::Index.new(@names.of(:data, node.name), Statements::Int.new(node.index))
          end

          # --- names and small pieces ---

          # The buttons in the order the console's key register holds them, which is also
          # IR::Buttons::NAMES's order; -1 means any of them.
          def button_number(button)
            return -1 if button == Buttons::ANY

            Buttons::NAMES.index(button) or raise LoweringError, "unknown button #{button.inspect}"
          end

          # Every scene a `case` can hand over to, numbered from 0 in the order they appear.
          def scene_numbers
            @program.walk.select { |node| node.kind == :case }.flat_map { |node| node.clauses.map(&:last) }
                    .uniq.each_with_index.to_h
          end

          def variable(name) = @names.of(:variable, name)
          def list(name) = @names.of(:list, name)
          def routine(name) = @names.of(:routine, name)
          def routine_table_name(targets) = @names.of(:table_of_routines, targets.join("_"))
          def assign(name, expression) = Statements::Assign.new(variable(name), expression)
          def call(function, *args) = Statements::Call.new(function: Statements::Name.new(function), args: args)

          def local_name(what)
            @locals += 1
            @names.of(:local, "#{what}#{@locals}")
          end
        end
      end
    end
  end
end
