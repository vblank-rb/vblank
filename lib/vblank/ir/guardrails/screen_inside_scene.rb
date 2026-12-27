# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error about a `screen` written where it changes the screen part way through the game:
        # under a test inside a scene, in a routine, or in the game loop with another kind of
        # screen. Inside a scene the message is
        #
        # > The scene :<scene> has `screen :<kind>` inside a test. A scene changes the screen as it
        # > takes over, before it puts up its scenery. A `screen` that is not at the top of the scene
        # > changes the screen after that, and the scenery is lost. To fix this, move
        # > `screen :<kind>` to the top of the scene :<scene>. If the game shows another screen, give
        # > that screen a scene of its own.
        #
        # and in a routine it is
        #
        # > The routine :<routine> has `screen :<kind>`. A scene changes the screen as it takes over,
        # > before it puts up its scenery. A `screen` in a routine changes the screen after that, and
        # > the scenery is lost. To fix this, move `screen :<kind>` to the top of the scene that
        # > calls :<routine>.
        #
        # and in the game loop it is
        #
        # > The game loop has `screen :<kind>`, but the game is on `screen :<other>`. A scene changes
        # > the screen as it takes over, before it puts up its scenery. A `screen` in the game loop
        # > changes the screen part way through the game, and what was on the screen is lost. To fix
        # > this, give each kind of screen a scene of its own, with `screen` at the top of it. If the
        # > game shows one kind of screen only, write `screen :<kind>` above `game_loop`.
        #
        # Where a scene shows the other kind, the message names that scene. A `screen` in the game
        # loop with the same kind as the game and every scene is left alone. With no `screen` line
        # above the loop, the game is on `screen :bitmap` only where something is shown there: by a
        # scene that names no screen, or by painting outside the scenes.
        #
        # Changing the kind of screen wipes whatever was on it. A scene picks its screen first and
        # then puts up its scenery, so a `screen` that comes later wipes that scenery and the scene
        # shows nothing. Write `screen` as one of the first lines of the scene. A game that needs
        # two kinds of screen gives each one a scene of its own.
        #
        #--
        # A scene picks its screen as it takes over, and that is read off the top of its block:
        # the console switches the display before the scene's scenery goes up, because changing
        # the kind of screen wipes whatever was up (see IR::SceneHandover). A `screen` anywhere
        # else in a scene — under a test, or in a routine it calls — would change the screen
        # part way through, after the scenery was put up, and the scene would show nothing of
        # it. So it is refused, and the way round it is a scene of its own for the other screen.
        #
        # A line in the game loop is no scene's, so no backend switches the display for it as a
        # scene takes over: the modes are resolved without it (IR::Modes). Of another kind, it
        # leaves each backend to do something of its own. A line of the same kind switches nothing,
        # and can still give a backdrop (IR::SceneHandover#backdrop_of).
        #++
        class ScreenInsideScene
          NAME = :screen_inside_scene
          PLAIN_NAME = "a screen change part way through the game"
          TOPIC = :backgrounds

          SCENE_PREFIX = "_scene_"

          def detect(program)
            routine_findings(program) + loop_findings(program)
          end

          # The `screen` lines of the game loop that give another kind of screen. EmptyTiledScreen
          # asks too, so that it says nothing of a game whose screen is not settled yet.
          def loop_findings(program)
            shown = screens_shown(program)
            loop_screens(program).filter_map do |screen|
              next unless IR::SceneHandover::DISPLAYS.key?(screen.mode)

              where, other = shown.find { |_, mode| mode != screen.mode }
              finding(screen, loop_message(screen.mode, where, other)) if other
            end
          end

          private

          def routine_findings(program)
            program.each.select { |node| node.kind == :func }.flat_map do |func|
              hidden_screens(func).map { |screen| finding(screen, message(func, screen)) }
            end
          end

          # The `screen` statements written in the game loop itself, and not in a routine it calls.
          def loop_screens(program)
            program.children.reject { |node| node.kind == :func }
                   .flat_map { |node| node.walk.select { |inner| inner.kind == :loop } }
                   .flat_map { |loop_node| loop_node.walk.select { |inner| inner.kind == :screen } }
          end

          # Each kind of screen the game shows, after the words for where it is shown. First the
          # game's own: the last `screen` line above the loop, or `:bitmap` with none where that
          # screen shows something. Then each scene's.
          def screens_shown(program)
            funcs = program.each.select { |node| node.kind == :func }.to_h { |func| [func.name, func] }
            scenes = funcs.values.select { |func| scene?(func) }
            game = program.children.reverse.find { |node| node.kind == :screen }&.mode
            game ||= :bitmap if start_screen_shown?(program, funcs, scenes)
            named = scenes.filter_map do |func|
              own = own_screen(func)
              ["the scene :#{func.name.to_s.delete_prefix(SCENE_PREFIX)} has", own.mode] if own
            end
            [["the game is on", game], *named].select { |_, mode| IR::SceneHandover::DISPLAYS.key?(mode) }
          end

          def own_screen(func) = func.children.find { |node| node.kind == :screen }

          # Whether anything is shown on the screen a game starts on, where no line above the loop
          # names one. It is not where each scene names its own and only the scenes paint.
          def start_screen_shown?(program, funcs, scenes)
            return true if scenes.empty? || scenes.any? { |func| own_screen(func).nil? }

            paints_outside_scenes?(program, funcs)
          end

          # Whether the program paints above the loop, in it, or in a routine run from either that
          # is no scene. A scene's own painting is on the screen the scene names.
          def paints_outside_scenes?(program, funcs)
            queue = program.children.reject { |node| node.kind == :func }
            reached = {}
            until queue.empty?
              queue.shift.walk do |node|
                return true if TiledDisplay::BITMAP_DRAWS.include?(node.kind)

                routines_run_by(node).each do |name|
                  next if reached.key?(name) || !funcs.key?(name) || scene?(funcs[name])

                  reached[name] = true
                  queue << funcs[name]
                end
              end
            end
            false
          end

          def routines_run_by(node)
            case node.kind
            when :call then [node.target]
            when :case then node.clauses.map { |_, target| target }
            else []
            end
          end

          def finding(screen, message) = Finding.new(check: NAME, severity: :error, message: message, node: screen)

          def loop_message(mode, where, other)
            said = "`screen :#{mode}`"
            "The game loop has #{said}, but #{where} `screen :#{other}`. A scene changes the screen as it " \
              "takes over, before it puts up its scenery. A `screen` in the game loop changes the screen " \
              "part way through the game, and what was on the screen is lost. To fix this, give each kind " \
              "of screen a scene of its own, with `screen` at the top of it. If the game shows one kind " \
              "of screen only, write #{said} above `game_loop`."
          end

          # The `screen` statements in +func+ that are not at the top of a scene's block.
          def hidden_screens(func)
            on_top = scene?(func) ? func.children.select { |node| node.kind == :screen } : []
            func.walk.select { |node| node.kind == :screen } - on_top
          end

          def scene?(func) = func.name.to_s.start_with?(SCENE_PREFIX)

          def message(func, screen)
            said = "`screen :#{screen.mode}`"
            if scene?(func)
              scene = func.name.to_s.delete_prefix(SCENE_PREFIX)
              "The scene :#{scene} has #{said} inside a test. A scene changes the screen as it takes over, " \
                "before it puts up its scenery. A `screen` that is not at the top of the scene changes the " \
                "screen after that, and the scenery is lost. To fix this, move #{said} to the top of the " \
                "scene :#{scene}. If the game shows another screen, give that screen a scene of its own."
            else
              "The routine :#{func.name} has #{said}. A scene changes the screen as it takes over, before it " \
                "puts up its scenery. A `screen` in a routine changes the screen after that, and the scenery " \
                "is lost. To fix this, move #{said} to the top of the scene that calls :#{func.name}."
            end
          end
        end
      end
    end
  end
end
