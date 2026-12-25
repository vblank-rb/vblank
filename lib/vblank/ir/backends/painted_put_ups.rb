# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # Which `background` lines can run while a painted screen is up, in a game with painted and
      # tiled screens. Which screen is up is known only as the game runs, so this says what the
      # program allows. Such a line is in no scene, is not a status bar's, and can run more than
      # once: it is in a routine or in the game loop.
      class PaintedPutUps
        # Every kind that writes into the painted picture.
        PAINTING_KINDS = %i[pixel fill_rect clear_screen draw_rect_at draw_column_at blit blit_pose draw_text
                            draw_digit draw_place fill_face].freeze

        # The answers for +program+, worked out once for a written program (Node#cached).
        def self.of(program) = program.cached(:painted_put_ups) { new(program) }

        def initialize(program)
          @program = program
          @modes = Modes.resolve(program)
          @funcs = program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
          @tick_handlers = Nodes::OnTimer.of(program).values
          scenes = program.walk.select { |node| node.kind == :case }
                          .flat_map { |node| node.clauses.map(&:last) }.uniq
          @painted, @tiled = scenes.partition { |scene| painted?(scene) }
        end

        # Can +bg+'s line run while a painted screen is up? The game loop, the timers' handlers and
        # the painted scenes can, with every routine they call. A tiled scene's own are not
        # followed, nor what runs only before the game loop.
        def can_run_while_painted?(bg)
          return false unless bg.scene.nil? && !bg.bar? && bg.parent&.kind != :program &&
                              @modes.crosses_display_systems?

          while_painted.include?(bg)
        end

        # Can +node+ run from the game loop, or a timer's handler, outside every scene?
        def runs_outside_scenes?(node) = outside_scenes.include?(node)

        # Is +node+ drawing that the game loop, or a timer's handler, runs outside every scene? A
        # copy of such a statement (an unrolled loop's) counts by the line it was written on.
        def drawn_by_loop?(node)
          PAINTING_KINDS.include?(node.kind) &&
            (outside_scenes.include?(node) || (!node.source.nil? && loop_drawing_lines.include?(node.source)))
        end

        # Can the game loop, or a timer's handler, run +bg+'s line outside every scene, in a game
        # with screens of both kinds? It then runs with whichever screen the scene of the pass put
        # up.
        def game_loop_runs_outside_scenes?(bg) = can_run_while_painted?(bg) && outside_scenes.include?(bg)

        # Can the game loop, or a timer's handler, run +bg+'s line while a painted screen is up?
        # Such a line is in no scene, so it is built for the screen of tiles the game loop is built
        # for, and runs whichever screen the scene of the pass put up. A line a painted scene
        # reaches is built for that screen, and is not one of these.
        def game_loop_can_run_while_painted?(bg)
          game_loop_runs_outside_scenes?(bg) && !painted_mode?(@modes.mode_at(bg)) &&
            @modes.modes_in_use.any? { |mode| painted_mode?(mode) }
        end

        private

        def painted?(scene) = painted_mode?(@modes.mode_of(scene))

        def painted_mode?(mode) = Modes::SCREEN_OF_MODE.fetch(mode) == :bitmap

        def loops = @loops ||= @program.walk.select { |node| node.kind == :loop }

        def outside_scenes
          @outside_scenes ||= reached([*loops, *@tick_handlers], past: @painted + @tiled)
        end

        def loop_drawing_lines
          @loop_drawing_lines ||= outside_scenes.filter_map do |node|
            node.source if PAINTING_KINDS.include?(node.kind)
          end.to_set
        end

        def while_painted
          @while_painted ||= reached([*loops, *@tick_handlers, *scene_funcs(@painted)], past: @tiled)
        end

        def scene_funcs(scenes) = scenes.map { |scene| @funcs.fetch(scene) }

        # The statements under +roots+ and in every routine they call, however deep, except the
        # routines named in +past+.
        def reached(roots, past:)
          statements = Reach.statements_from(*roots)
          followed = Set.new
          waiting = Reach.routines_named(statements)
          until waiting.empty?
            name = waiting.shift
            next if followed.include?(name) || past.include?(name) || !@funcs.key?(name)

            followed << name
            more = Reach.statements_under(@funcs.fetch(name))
            statements.concat(more)
            waiting.concat(Reach.routines_named(more))
          end
          statements.to_set.compare_by_identity
        end
      end
    end
  end
end
