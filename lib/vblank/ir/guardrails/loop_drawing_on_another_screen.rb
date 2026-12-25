# frozen_string_literal: true

require_relative "tiled_display"
require VBlank.root.join("lib/vblank/ir/modes").to_s

module VBlank
  module IR
    module Guardrails
      module Checks
        # A line the game loop draws with, such as `fill_rect`, `sprite` or `background`, while a
        # scene can have up a screen that does not show it: tear-free where the loop draws for a
        # plain painted screen, plain where it draws for a tear-free one, or tiled. The
        # interpreter shows the drawing there. It is a warning, not an error: a loop that draws
        # only while its own kind of screen is up plays right.
        #
        #--
        # A console's build that writes a line for one screen (Console::Description
        # #loop_draws_for_own_screen_only) writes the loop's for the game's own, which is mode_at.
        # A loop built for tiles writes as for a plain painted screen. A routine reached from
        # scenes of different kinds is refused already (Modes::Conflict), so only the loop's road
        # to a line is asked about here.
        #
        # Which check owns a `background` line: one built for a painted screen is this one's, and
        # one built for tiles is BackgroundHiddenByPaintedScreen's, so no line has both warnings.
        # A tiled screen shows a painted game's background, so only the other painted screen is
        # asked about it here.
        #++
        class LoopDrawingOnAnotherScreen
          NAME = :loop_drawing_on_another_screen
          PLAIN_NAME = "drawing from the game loop that another screen does not show"

          # Every kind that writes into the painted picture.
          PAINTS = (TiledDisplay::BITMAP_DRAWS + %i[draw_place fill_face]).freeze

          # The words for a screen of each kind that draws into a painted picture.
          SCREEN_WORDS = { Modes::DIRECT => "plain painted", Modes::BUFFERED => "tear-free" }.freeze

          # What one program's lines are asked against: how its routines are built (+modes+), what
          # its loop reaches (+put_ups+), the kinds of screen its scenes put up (+up+), the loop's
          # calls of each routine (+calls+), and the console's name for a person (+title+).
          Screens = Data.define(:modes, :put_ups, :up, :calls, :title)

          def detect(program)
            return [] unless program.kind == :program && program.described_build.loop_draws_for_own_screen_only

            screens = screens_of(program)
            program.walk.select { |node| draws?(node) && screens.put_ups.runs_outside_scenes?(node) }
                   .flat_map { |node| findings(node, screens) }
                   .uniq { |finding| finding.node.source || finding.node.object_id }
          rescue Modes::Conflict
            [] # one routine reached from two kinds of screen, which the build refuses
          end

          private

          def screens_of(program)
            modes = Modes.resolve(program)
            put_ups = Backends::PaintedPutUps.of(program)
            calls = program.walk.select { |node| node.kind == :call && put_ups.runs_outside_scenes?(node) }
                           .group_by(&:target)
            Screens.new(modes: modes, put_ups: put_ups, calls: calls, title: program.described_console.title,
                        up: modes.scene_funcs.map { |scene| modes.mode_of(scene) }.uniq)
          end

          def draws?(node) = node.kind == :background || PAINTS.include?(node.kind)

          def findings(node, screens)
            built_for = screens.modes.mode_at(node)
            lost = screen_not_showing(node, built_for, screens)
            return [] unless lost

            message = warning_message(node, writes_for(built_for), lost, screens.title)
            lines_of(node, screens).map do |line|
              Finding.new(check: NAME, severity: :warning, node: line, message: message)
            end
          end

          # The kind of painted screen a line built for +built_for+ draws for.
          def writes_for(built_for) = built_for == Modes::BUFFERED ? Modes::BUFFERED : Modes::DIRECT

          # The mode, of the screens +node+ can run over, that does not show what it draws; nil
          # where each shows it.
          def screen_not_showing(node, built_for, screens)
            painted = Modes::BITMAP_MODES.include?(built_for)
            return if node.kind == :background && !painted

            up = screens_under(node, screens)
            other = up.find { |mode| SCREEN_WORDS.key?(mode) && mode != writes_for(built_for) }
            return other if other

            up.find { |mode| !SCREEN_WORDS.key?(mode) } if painted && node.kind != :background
          end

          # A sprite waits for a painted screen (Builder::Sprites#finalize_scene_sprite_handover),
          # so no tiled screen is under it.
          def screens_under(node, screens)
            return screens.up unless sprite?(node)

            screens.up.select { |mode| SCREEN_WORDS.key?(mode) }
          end

          def sprite?(node) = Messages::PlainWords.verb_written(node) == "sprite"

          # The lines of the game a drawing stands on: the node's own, or, for the digits of a
          # number in pictures, which a routine of the framework's draws for every such number,
          # each of the loop's calls of it.
          def lines_of(node, screens)
            routine = routine_of(node)
            made = routine && routine.name.to_s.start_with?("__")
            return [node] unless made && Messages::PlainWords.verb_written(node) == "draw_number"

            screens.calls.fetch(routine.name, [node])
          end

          def routine_of(node)
            node = node.parent while node && node.kind != :func
            node
          end

          def warning_message(node, writes, lost, title)
            verb = Messages::PlainWords.verb_written(node)
            return tiled_message(verb, title) unless SCREEN_WORDS.key?(lost)

            other = SCREEN_WORDS.fetch(lost)
            act, object = act_and_object(node, verb)
            "The game loop can #{act} while a #{other} screen is up. There a #{title} loses #{object}, because " \
              "the loop draws only for a #{SCREEN_WORDS.fetch(writes)} screen. #{remedy(node, other)}"
          end

          def act_and_object(node, verb)
            return ["run this `background` line of :#{node.name}", "the background"] if node.kind == :background

            ["draw this `#{verb}`", "it"]
          end

          def remedy(node, other)
            return "Call the line from the scene of the screen that must show it." if node.kind == :background
            return "Draw it from the scene of the screen that must show it." unless sprite?(node)

            "A `sprite` cannot show on that screen. To show the picture there, use `blit` in the scene of " \
              "the #{other} screen."
          end

          def tiled_message(verb, title)
            "The game loop can draw this `#{verb}` while a tiled screen is up. A tiled screen shows " \
              "backgrounds and sprites only, so a #{title} does not show this drawing there, and the drawing " \
              "can damage the tile pictures. Draw it from the scene of the painted screen that must show it."
          end
        end
      end
    end
  end
end
