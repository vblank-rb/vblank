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
        # A Game Boy Advance loses a line on each of those screens. A Game Boy Color paints both
        # kinds of painted screen and shows a painted screen's sprites over tiles, so there only
        # the painting over a tiled screen is lost.
        #
        # > The game loop can draw this `<verb>` while a <kind> screen is up. There a <console> loses
        # > it, because the loop draws only for a <kind> screen. Draw it from the scene of the screen
        # > that must show it.
        #
        # For a `background` line:
        #
        # > The game loop can run this `background` line of :<name> while a <kind> screen is up. There
        # > a <console> loses the background, because the loop draws only for a <kind> screen. Call the
        # > line from the scene of the screen that must show it.
        #
        # For a `sprite`, which a tear-free screen cannot show:
        #
        # > A `sprite` cannot show on that screen. To show the picture there, use `blit` in the scene
        # > of the <kind> screen.
        #
        # Where the screen is a tiled one:
        #
        # > The game loop can draw this `<verb>` while a tiled screen is up. A tiled screen shows
        # > backgrounds and sprites only, so a <console> does not show this drawing there. Draw it from
        # > the scene of the painted screen that must show it.
        #
        # For a painting line of the setting up after `screen :tiled`:
        #
        # > This `<verb>` runs after `screen :tiled`. That screen shows backgrounds and sprites
        # > only, so a <console> does not show this drawing there. Draw it before the
        # > `screen :tiled` line.
        #
        # Where the game loop has no painted screen at all, the last sentence is "To show something
        # there, use a background or a sprite." For a `sprite` declared on a painted screen, then:
        #
        # > The game loop can draw this `sprite` while a tiled screen is up. You declared it on a
        # > painted screen, so a tiled screen does not show it. To show it there, declare it after the
        # > `screen :tiled` line.
        #
        #--
        # The check runs for a console that loses painting over tiles (Console::Description
        # #loses_painting_on_tiles). A build that writes a line for one screen
        # (#loop_draws_for_own_screen_only) writes the loop's for the game's own, which is mode_at,
        # and so it loses lines on the other painted screen too.
        # A loop built for tiles writes as for a plain painted screen. A routine reached from
        # scenes of different kinds is refused already (Modes::Conflict), so only the loop's road
        # to a line is asked about here.
        #
        # Which check owns a `background` line: one built for a painted screen is this one's, and
        # one built for tiles is BackgroundHiddenByPaintedScreen's, so no line has both warnings.
        # A tiled screen shows a painted game's background, so only the other painted screen is
        # asked about it here.
        #
        # A game that draws a screen's lines in the loop often tests the number that picks the
        # scene. Under such a test only the scenes it lets through are asked about (#screens_at).
        # One plain form is read, the number against a written one, which is also what a `case`
        # on the number holds, alone or joined to other tests with "and". Any other test is taken
        # to let every scene through.
        #++
        class LoopDrawingOnAnotherScreen
          NAME = :loop_drawing_on_another_screen
          PLAIN_NAME = "drawing from the game loop that another screen does not show"
          TOPIC = :backgrounds

          # The words for a screen of each kind that draws into a painted picture.
          SCREEN_WORDS = { Modes::DIRECT => "plain painted", Modes::BUFFERED => "tear-free" }.freeze

          # What one program's lines are asked against: how its routines are built (+modes+), what
          # its loop reaches (+put_ups+), the kinds of screen its scenes put up (+up+), the loop's
          # calls of each routine (+calls+), the console's name for a person (+title+), the line
          # that picks the scene (+pick+, see #scene_pick) in +program+, and whether the build
          # writes each line for one screen (+one_screen+).
          Screens = Data.define(:program, :modes, :put_ups, :up, :calls, :title, :pick, :one_screen)

          def detect(program)
            return [] unless program.kind == :program && program.described_build.loses_painting_on_tiles

            screens = screens_of(program)
            lines = program.walk.select { |node| draws?(node) }
            in_loop, rest = lines.partition { |node| screens.put_ups.runs_outside_scenes?(node) }
            (in_loop.flat_map { |node| findings(node, screens) } + setup_findings(rest, screens))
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
            Screens.new(program: program, modes: modes, put_ups: put_ups, calls: calls,
                        title: program.described_console.title, pick: scene_pick(program, modes.scene_funcs),
                        one_screen: program.described_build.loop_draws_for_own_screen_only,
                        up: (modes.scene_funcs.map { |scene| modes.mode_of(scene) } + [modes.loop_mode]).uniq)
          end

          # The `case` of the game loop that picks which of +scenes+ runs, where no other line of
          # the program runs one. The number it reads then says which screen is up.
          def scene_pick(program, scenes)
            runs = program.walk.select { |node| Reach.routines_named([node]).intersect?(scenes) }
            runs.first if runs.one? && runs.first.kind == :case && runs.first.parent.kind == :loop
          end

          def draws?(node) = node.kind == :background || Backends::PaintedPutUps::PAINTING_KINDS.include?(node.kind)

          # The painted drawing of the setting up that runs after a `screen` line has changed to
          # tiles.
          def setup_findings(lines, screens)
            modes = screens.modes
            lines.filter_map do |node|
              next if node.kind == :background || !modes.painted_game_line_outside_scenes?(node)

              tiles = modes.tiles_screen_running(node) || modes.mode_at(node)
              next if Modes::BITMAP_MODES.include?(tiles)

              warn_of(node, setup_message(node, tiles, screens.title))
            end
          end

          def setup_message(node, mode, title)
            line = mode == Modes::AFFINE ? "screen :rotozoom" : "screen :tiled"
            "This `#{Messages::PlainWords.verb_written(node)}` runs after `#{line}`. That screen shows " \
              "backgrounds and sprites only, so a #{title} does not show this drawing there. Draw it before " \
              "the `#{line}` line."
          end

          # A loop's line is judged as one of the screen the game starts on, where that is painted.
          def built_for(node, modes)
            painted = node.kind != :background && modes.painted_game_line_outside_scenes?(node)
            painted ? modes.default_mode : modes.mode_at(node)
          end

          def findings(node, screens)
            built_for = built_for(node, screens.modes)
            return never_shown_findings(node, screens) if sprite_never_shown?(node, built_for, screens)
            return [] unless screen_not_showing(node, built_for, screens, screens.up)

            lines_of(node, screens).filter_map do |line|
              lost = screen_not_showing(node, built_for, screens, screens_at(line, screens))
              next unless lost

              warn_of(line, warning_message(node, writes_for(built_for), lost, screens))
            end
          end

          def warn_of(line, message) = Finding.new(check: NAME, severity: :warning, node: line, message: message)

          # Is +node+ a painted screen's sprite, where no screen of the game loop is painted?
          def sprite_never_shown?(node, built_for, screens)
            screens.one_screen && sprite?(node) && Modes::BITMAP_MODES.include?(built_for) &&
              !painted_screen_up?(screens)
          end

          def painted_screen_up?(screens) = screens.up.any? { |mode| SCREEN_WORDS.key?(mode) }

          def never_shown_findings(node, screens)
            where = screens.modes.scene_funcs.empty? ? "after the `screen :tiled` line" : "in the scene that shows it"
            message = "The game loop can draw this `sprite` while a tiled screen is up. You declared it on a " \
                      "painted screen, so a tiled screen does not show it. To show it there, declare it #{where}."
            lines_of(node, screens).map { |line| warn_of(line, message) }
          end

          # The kinds of screen up while +line+ runs: those of the scenes a test of the number
          # that picks the scene lets through, and otherwise those of every scene.
          def screens_at(line, screens)
            pick = screens.pick
            path = pick && path_in(pick.parent, line)
            test = path && test_of_number(path, pick.var)
            return screens.up unless test && !loop_changes_number?(screens, path, test)

            picked = pick.clauses.to_h
            scenes = numbers_let_through(test.cond, pick.var).map { |number| picked[number] }
            # A number with no scene leaves up whatever screen was there.
            scenes.all? ? scenes.map { |scene| screens.modes.mode_of(scene) }.uniq : screens.up
          end

          # +line+ and each node above it, up to the statement of +game_loop+ they are in; nil
          # where the line is not inside it.
          def path_in(game_loop, line)
            path = [line]
            path << path.last.parent while path.last.parent && !path.last.parent.equal?(game_loop)
            path if path.last.parent
          end

          # The nearest test on +path+ that lets its line run only while the variable +number+
          # holds a number written there. An `else` is what a test does not let through.
          def test_of_number(path, number)
            path.each_cons(2).find do |step, above|
              above.kind == :if && step.kind != :else && numbers_let_through(above.cond, number)
            end&.last
          end

          # The values of +number+ that +cond+ can hold for, where it compares it with a written
          # number: alone, joined with "or" as a `case` naming several does, or joined with "and"
          # to any other test. Nil for any other test.
          def numbers_let_through(cond, number)
            return unless cond.kind == :binop

            case cond.op
            when :==
              read, written = cond.lhs.kind == :int ? [cond.rhs, cond.lhs] : [cond.lhs, cond.rhs]
              [written.value] if read.kind == :var_ref && read.name == number && written.kind == :int
            when :or
              either = numbers_of_sides(cond, number)
              either.flatten(1) if either.all?
            when :and
              # Both hold where the line runs, so a side that does not name the number adds none.
              numbers_of_sides(cond, number).compact.reduce(:&)
            end
          end

          def numbers_of_sides(cond, number) = [cond.lhs, cond.rhs].map { |side| numbers_let_through(side, number) }

          # Can the game loop change the number between the `case` that picked the scene now up
          # and +test+? Below the `case`, only the lines between the two run. Above it, the scene
          # up is the last pass's, and any line of the loop can have run since. A scene's own
          # change of the number is not followed.
          def loop_changes_number?(screens, path, test)
            pick = screens.pick
            statements = pick.parent.children
            picked_at = statements.index { |node| node.equal?(pick) }
            tested_at = statements.index { |node| node.equal?(path.last) }
            between = if tested_at > picked_at
                        statements[(picked_at + 1)...tested_at] + lines_before(path, test)
                      else
                        statements.reject { |node| node.equal?(pick) }
                      end
            Accesses.over(screens.program, between).variables_written.include?(pick.var)
          end

          # The lines that run before +test+ inside the statement of the loop that holds it.
          def lines_before(path, test)
            path.drop_while { |node| !node.equal?(test) }[0...-1].flat_map do |step|
              step.parent.children.take_while { |node| !node.equal?(step) }
            end
          end

          # The kind of painted screen a line built for +built_for+ draws for.
          def writes_for(built_for) = built_for == Modes::BUFFERED ? Modes::BUFFERED : Modes::DIRECT

          # The mode, of the screens +node+ can run over, that does not show what it draws; nil
          # where each shows it.
          def screen_not_showing(node, built_for, screens, screens_up)
            painted = Modes::BITMAP_MODES.include?(built_for)
            return if node.kind == :background && !painted

            up = screens_under(node, screens_up)
            other = up.find { |mode| SCREEN_WORDS.key?(mode) && mode != writes_for(built_for) }
            return other if other && screens.one_screen

            up.find { |mode| !SCREEN_WORDS.key?(mode) } if painted && node.kind != :background
          end

          # A sprite waits for a painted screen (Builder::Sprites#finalize_scene_sprite_handover),
          # so no tiled screen is under it.
          def screens_under(node, screens_up)
            return screens_up unless sprite?(node)

            screens_up.select { |mode| SCREEN_WORDS.key?(mode) }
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

          def warning_message(node, writes, lost, screens)
            title = screens.title
            verb = Messages::PlainWords.verb_written(node)
            return tiled_message(verb, screens) unless SCREEN_WORDS.key?(lost)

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

          def tiled_message(verb, screens)
            remedy = if painted_screen_up?(screens)
                       "Draw it from the scene of the painted screen that must show it."
                     else
                       "To show something there, use a background or a sprite."
                     end
            "The game loop can draw this `#{verb}` while a tiled screen is up. A tiled screen shows " \
              "backgrounds and sprites only, so a #{screens.title} does not show this drawing there. #{remedy}"
          end
        end
      end
    end
  end
end
