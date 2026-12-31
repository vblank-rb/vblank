# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        class Lowering
          # A palette for each scene, for a game with more colours than the card shows at
          # once whose scenes each fit. Mixed into Lowering.
          #
          # A pixel of a picture is the number of a place in the card's palette, and that
          # number is written into the art as the game is built. So each colour keeps one
          # place for the whole game and no picture is made twice. Two colours share a place
          # only where no scene shows both, and the card is given the colours of the scene
          # that runs (Runtime::Fades), in the retrace its picture goes out in.
          #
          # The colours are those of the scene that took over last: the one that ran last
          # before the pass's wait, wherever in the game loop it was run.
          #
          # What a scene shows is the colours every scene shows, its own, and those another
          # scene painted that can still be on the screen under it. A colour that cannot be
          # traced to particular scenes counts in every one.
          module ScenePalettes
            # The palette of each scene, in the order of their places in the runtime's list,
            # or nil for a game whose colours fit one.
            attr_reader :scene_palettes

            # The colours of one scene: +painted+, which stay on the screen until something
            # paints over them, and +taken_down+, its scenery's and sprites', which go as
            # the next scene arrives.
            SceneColors = Data.define(:painted, :taken_down)

            # Why the card cannot be given each scene's colours: what the build +found+ in the
            # game, and the +fix+.
            PickFault = Data.define(:found, :fix)

            PICK_OUTSIDE_GAME_LOOP = PickFault.new(
              found: "This game picks a scene in a `func`, in a scene, in a timer's block, or " \
                     "outside the game loop.",
              fix: "pick the scene in the game loop"
            )
            PICKS_NOT_FOLLOWED = PickFault.new(
              found: "This game picks scenes in more than one place, or inside an `if` or a " \
                     "`repeat`, in a way that the DOS build cannot follow.",
              fix: "write one `case` straight in the game loop"
            )
            PASS_WITHOUT_WAIT = PickFault.new(
              found: "This game loop does not wait for a frame on every pass.",
              fix: "write `wait_vblank` as a line of the game loop"
            )
            PASS_WITH_EXTRA_WAIT = PickFault.new(
              found: "This game waits for more than one frame in a pass.",
              fix: "keep only the wait of the game loop"
            )

            private

            # The palette the card starts with, for a game with +colors+ besides black,
            # which is more than it shows at once. Sets the palette of each scene and each
            # colour's place.
            def palette_by_scene(colors)
              scenes = picked_scenes
              refuse_past_palette!(colors) if scenes.empty? || scene_picks.empty?

              drawn = scenes.to_h { |name| [name, colors_of_scene(name)] }
              everywhere = colors_in_every_scene(scenes, drawn, colors)
              own = drawn.transform_values do |each|
                (everywhere | each.painted | each.taken_down) & colors
              end
              own.each { |name, set| refuse_scene_past_palette!(name, set) }
              refuse_unfollowed_picks!(colors)

              give_scene_palettes(colors, shown_colors(scenes, drawn, own))
              palette_holding(everywhere)
            end

            # What each scene can show: its own colours, and, where it leaves some of the
            # screen as it was, what any scene paints.
            def shown_colors(scenes, drawn, own)
              left_over = drawn.values.flat_map(&:painted).uniq & own.values.flatten
              shown = own.to_h do |name, set|
                [name, screen_covered?(name, scenes) ? set : set | left_over]
              end
              shown.each { |name, set| refuse_colors_left_over!(name, set) }
              shown
            end

            def give_scene_palettes(colors, shown)
              @entries = share_entries(colors, shown.values)
              refuse_entries_not_shared!(colors) unless @entries

              @entries[0] = 0
              @scene_palettes = shown.values.map { |set| palette_holding(set) }
              @palette_numbers = shown.keys.each_with_index.to_h
            end

            # The scenes a `case` picks, by name. A scene the game also calls as a plain
            # routine is left out: that call changes no colours, so its own count in every
            # scene. `call` refuses a scene by its name, so only a game that writes the
            # routine's own name, such as `:_scene_title`, makes that call.
            def picked_scenes
              called = @plan.reachable.flat_map do |node|
                case node.kind
                when :call then [node.target]
                when :call_one_of then node.targets
                else []
                end
              end
              picked = @plan.scenes.keys.select do |name|
                Modes.scene_func?(name) && @plan.funcs.key?(name)
              end
              picked - called
            end

            def colors_of_scene(name)
              nodes = @plan.funcs.fetch(name).walk.to_a
              stamped = nodes.select do |node|
                node.kind == :background && !@plan.handover.on_arrival?(node)
              end
              sprites = sprite_declarations.select { |sprite| sprite.scene == name }
              SceneColors.new(
                painted: painted_colors(nodes) | tile_colors_of(stamped),
                taken_down: tile_colors_of(@plan.handover.arrival(name).scenery) |
                            sprite_colors(sprites)
              )
            end

            # The colours painted outside every scene, those of the backdrops, of the sprites
            # and scenery no scene owns, of tiles the game loads, and any of +colors+ that no
            # scene of +scenes+ was found to draw.
            def colors_in_every_scene(scenes, drawn, colors)
              inside = scenes.flat_map { |name| @plan.funcs.fetch(name).walk.to_a }
                             .to_set(&:object_id)
              outside = @plan.reachable.reject { |node| inside.include?(node.object_id) }
              shared = scenery_backgrounds.reject { |bg| scenes.include?(bg.scene) }
              sprites = sprite_declarations.reject { |sprite| scenes.include?(sprite.scene) }
              traced = drawn.values.flat_map { |each| each.painted | each.taken_down }

              (painted_colors(outside) | background_tile_colors(shared) |
                sprite_colors(sprites) | scenery_backdrop_colors | sprite_tile_colors |
                (colors - traced)) & colors
            end

            # The colours +nodes+ paint: those they name, and those of the pictures they draw.
            def painted_colors(nodes)
              painting = nodes.select { |node| PAINTING_KINDS.include?(node.kind) }
              named = painting.flat_map do |node|
                [node.color, (node.picked if node.kind == :draw_text)].compact
              end
              drawn = pictures_drawn_by(nodes).uniq.flat_map { |name| picture_colors(name) }
              named.map { |color| Graphics::Color.resolve(color) } | drawn
            end

            def tile_colors_of(backgrounds)
              wanted = backgrounds.to_set(&:object_id)
              background_tile_colors(
                scenery_backgrounds.select { |bg| wanted.include?(bg.object_id) }
              )
            end

            def sprite_declarations
              @sprite_declarations ||= @program.walk.select { |node| node.kind == :object }
            end

            # Every colour +sprites+ show, in their own lists and in each they can be drawn
            # with.
            def sprite_colors(sprites)
              sprites.flat_map do |sprite|
                own = sprite.poses.flat_map { |name| picture_colors(name) }
                own | recolored_colors_of(sprite)
              end.uniq
            end

            # Every `case` of the program that picks a scene.
            def scene_picks
              @scene_picks ||= @program.walk.select { |node| Frames.scene_dispatch?(node) }
            end

            # Why the colours at a wait would not be one scene's, or nil where they are those of
            # the scene that ran last before it.
            def scene_pick_fault
              picks = scene_picks
              game_loop = @program.children.find do |node|
                node.kind == :loop && picked_in_lines_of?(node, picks)
              end
              return PICK_OUTSIDE_GAME_LOOP unless game_loop
              return PICKS_NOT_FOLLOWED unless number_names_scene_run_last?(game_loop, picks)

              wait_fault(game_loop)
            end

            # Whether each of +picks+ is a line of +game_loop+, or of an `if` or a `repeat` in it,
            # and none is in a timer's block.
            def picked_in_lines_of?(game_loop, picks)
              lines = game_loop.children.flat_map { |line| Frames.dispatches_inside(line) }
              handled = Reach.handlers(@program).flat_map { |handler| handler.walk.to_a }
              followed = lines.to_set(&:object_id) - handled.map(&:object_id)
              picks.all? { |pick| followed.include?(pick.object_id) }
            end

            # A console places the sprites of the scene the number names
            # (Frames.loop_in_console_order), so at each wait the number must name the scene that
            # ran last. It does in two shapes: every pick is a line of the game loop's own and picks
            # from the same scenes, or the number changes only on the line before a pick.
            #
            # A scene class's `update` is written in the second shape, with a number the compiler
            # keeps, which names only the scene its line runs. A game's own number can name a scene
            # that the line does not pick, so its picks must also be from the same scenes.
            def number_names_scene_run_last?(game_loop, picks)
              return false unless picks.map(&:var).uniq.one?

              number = picks.first.var
              alike = picks.map(&:clauses).uniq.one?
              return true if alike && picks.all? { |pick| pick.parent.equal?(game_loop) }

              (alike || number.start_with?(Build::KEPT_VARIABLE_PREFIX)) &&
                number_set_only_by_picks?(game_loop, number)
            end

            # Whether the game loop writes +number+ only on the line before a pick, and no routine
            # or timer's block writes it. A `halt` puts the number back as it ends the game, so its
            # write is not counted.
            def number_set_only_by_picks?(game_loop, number)
              return false unless Frames.set_only_beside_dispatch?(game_loop.children, number)

              handlers = Reach.handlers(@program)
              called = Reach.routines_called_from(@program, [game_loop, *handlers])
              [*handlers, *called.map { |name| @plan.funcs.fetch(name) }].none? do |root|
                root.walk.any? do |node|
                  node.kind != :halt && node.own_variables_written.include?(number)
                end
              end
            end

            # The card is given its colours at a wait, so each pass must have one wait: a line of
            # the game loop itself, under no test, and no other.
            def wait_fault(game_loop)
              waits = statements_run_by(game_loop).select { |node| node.kind == :wait_vblank }
              return PASS_WITHOUT_WAIT if waits.none? { |wait| wait.parent.equal?(game_loop) }

              PASS_WITH_EXTRA_WAIT unless waits.one? && @plan.tick_handlers_waiting.empty?
            end

            # The statements under +roots+, and those of every routine they call.
            def statements_run_by(*roots)
              called = Reach.routines_called_from(@program, roots)
              Reach.statements_from(*roots, *called.map { |name| @plan.funcs.fetch(name) })
            end

            # Whether nothing another scene of +scenes+ painted is left on the screen at the
            # end of the first pass of the scene +name+: it clears the screen, its scenery is
            # built over the whole of it, or the screen is wiped whichever scene came before.
            def screen_covered?(name, scenes)
              clears_screen?(name) || @plan.handover.arrival(name).scenery.any? ||
                (scenes - [name]).all? { |before| screen_wiped?(before, name) }
            end

            # A `clear_screen` of the scene's own, under no test, with no line before it that
            # can stop the game. A scene that loads first runs no line on the pass it arrives.
            def clears_screen?(name)
              return false if @plan.handover.arrival(name).loads_first?

              lines = @plan.funcs.fetch(name).children
              at = lines.index { |line| line.kind == :clear_screen }
              return false unless at

              before = statements_run_by(*lines.take(at))
              before.none? { |node| %i[halt stop].include?(node.kind) }
            end

            # Whether the screen is wiped as the scene +after+ takes over from +before+:
            # scenery taken down leaves the backdrop, and so does a screen of another kind.
            def screen_wiped?(before, after)
              from = @plan.handover.arrival(before)
              to = @plan.handover.arrival(after)
              from.scenery.any? ||
                SceneHandover.crossing?(screen_of_mode(from), screen_of_mode(to))
            end

            def screen_of_mode(arrival) = Modes::SCREEN_OF_MODE.fetch(arrival.mode)

            # Each colour's place, from 1: the colours the most scenes show first, each in the
            # first place no colour of the same scene has. Nil when they do not all get one.
            def share_entries(colors, sets)
              scenes_of = colors.to_h { |color| [color, 0] }
              sets.each_with_index do |set, at|
                set.each { |color| scenes_of[color] |= 1 << at }
              end
              shown_by = ->(color) { scenes_of[color].to_s(2).count("1") }
              ordered = colors.sort_by.with_index { |color, at| [-shown_by.call(color), at] }
              place_colors(ordered, scenes_of)
            end

            def place_colors(colors, scenes_of)
              taken_by = Array.new(TRANSPARENT_ENTRY, 0)
              colors.to_h do |color|
                entry = (1...TRANSPARENT_ENTRY).find do |place|
                  taken_by[place].nobits?(scenes_of[color])
                end
                return nil unless entry

                taken_by[entry] |= scenes_of[color]
                [color, entry]
              end
            end

            # The palette that holds +colors+ each at its place, black everywhere else.
            def palette_holding(colors)
              palette = Array.new(@entries.values.max + 1, 0)
              colors.each { |color| palette[@entries.fetch(color)] = color }
              palette
            end

            # The card is given the colours of +scene+ with the picture of the pass it takes
            # over on.
            def emit_scene_palette(scene)
              number = @palette_numbers&.[](scene) or return

              offset = Runtime::Fades.palette_offset(number, colors: @palette.size)
              @asm.mov(runtime_at(Runtime::Fades::PALETTE_ASKED), offset)
            end

            def reserve_scene_palettes
              return unless @scene_palettes

              unless Lowering.walks_colors?(@program)
                Runtime::Fades.reserve(@memory, channel_fades: false)
              end
              Runtime::Fades.reserve_palette_pick(@memory)
            end

            def refuse_past_palette!(colors)
              raise LoweringError,
                    "This game paints with #{colors.size} colours besides black. DOS shows " \
                    "#{TRANSPARENT_ENTRY - 1} at once, and every list a sprite is drawn " \
                    "with adds its colours. To fix this, use fewer colours."
            end

            def refuse_scene_past_palette!(name, colors)
              return if colors.size < TRANSPARENT_ENTRY

              raise LoweringError,
                    "The scene #{scene_shown_as(name)} paints with #{colors.size} colours " \
                    "besides black. DOS shows #{TRANSPARENT_ENTRY - 1} at once. This " \
                    "includes the colours that every scene shows, and every list a sprite " \
                    "is drawn with. To fix this, use fewer colours."
            end

            def refuse_unfollowed_picks!(colors)
              fault = scene_pick_fault
              return unless fault

              refuse_colors_not_shared!(
                "This game paints with #{colors.size} colours besides black. DOS shows " \
                "#{TRANSPARENT_ENTRY - 1} at once, and the DOS build cannot change them " \
                "from scene to scene in this game. #{fault.found} To fix this, " \
                "#{fault.fix}, or use fewer colours."
              )
            end

            def refuse_colors_left_over!(name, colors)
              return if colors.size < TRANSPARENT_ENTRY

              why, fix = why_left_over_and_fix(name)
              refuse_colors_not_shared!(
                "The scene #{scene_shown_as(name)} can show #{colors.size} colours besides " \
                "black, because #{why}. DOS shows #{TRANSPARENT_ENTRY - 1} at once. To fix " \
                "this, #{fix}. Or use fewer colours."
              )
            end

            # Why what other scenes paint can be on the screen of the scene +name+, and what the
            # game can do about it. A scene that loads first runs no line as it arrives, so a
            # `clear_screen` of its own cannot help while it does.
            def why_left_over_and_fix(name)
              if @plan.handover.arrival(name).loads_first?
                ["it loads first: the screen stays as it was for a pass, with what other " \
                 "scenes painted",
                 "remove `loads_first: true` from this scene, and write `clear_screen` as a " \
                 "line of its own in it"]
              else
                ["what other scenes paint can stay on the screen",
                 "write `clear_screen` as a line of its own in each scene. Do not put it in an " \
                 "`if`, a `repeat` or a `func`. Put it above any `next`, and above any line " \
                 "that can stop the game"]
              end
            end

            def refuse_entries_not_shared!(colors)
              refuse_colors_not_shared!(
                "This game paints with #{colors.size} colours besides black. Each scene " \
                "fits in the #{TRANSPARENT_ENTRY - 1} that DOS shows, but the DOS build " \
                "cannot give them all a place. To fix this, use fewer colours that more " \
                "than one scene shows."
              )
            end

            def refuse_colors_not_shared!(message)
              part = "colours of all scenes together past #{TRANSPARENT_ENTRY - 1}"
              raise NotMadeYet.new(message, part: part)
            end

            def scene_shown_as(name) = name.to_s.delete_prefix("_scene_").to_sym.inspect
          end
        end
      end
    end
  end
end
