# frozen_string_literal: true

module VBlank
  module IR
    # Which scenes a game's light is off in.
    #
    # A light is a darkening outside a shape, and on a display that mixes the picture as it
    # draws it, the darkening and a see-through layer — or a darkening of its own placed in the
    # stack — ask for the same part of it. That part can be told what to do afresh each frame,
    # though, and a game is only in one scene at a time. So the two can share it by
    # taking turns: in a scene whose screen sees through a layer, or that fades under one, the
    # light is OFF, and in every other scene it is on. A scene that does both — sees through
    # a layer and moves the light — is the one thing that cannot be, and a guardrail says so
    # (see Guardrails::Checks::LightCannotShare).
    #
    # A light that shows nothing outside it (Nodes::ShadeOutside#shuts_out) darkens nothing, so
    # it stays on in a scene that sees through a layer, and the layer goes on mixing inside it.
    # It still takes turns with a fade placed in the stack: such a fade keeps the things in front
    # of it out with a second shape of its own, which a light's shape would take the place of.
    #
    # A game with no scenes is one screen, which is dark here only if the light is refused.
    #
    # When it switches, on every backend: off on the picture of the pass whose scene has it off,
    # since that scene's own mixing takes the part there and then; on again only from the light
    # worked out in the gap after a lit scene's pass, a picture later, as a moved light is.
    #
    # Every backend reads this, so the scenes the light is off in are decided once.
    module LightScenes
      module_function

      # Why the light is off in each scene it is off in: { scene => SeeThroughLayer node, or a
      # :fade node placed in the stack }. Empty for a game with no light, or one whose light
      # is on everywhere — and for a game with no scenes at all.
      def dark(program)
        light = light_of(program) or return {}

        names = scenes(program)
        return {} if names.empty?

        see_through = shares_with_see_through?(light) ? [] : SeeThrough.layers(program)
        on_screen = Stacking.screenfuls(program).to_h do |screenful|
          [screenful.scene, SeeThrough.on_screen(screenful, see_through).first]
        end
        routines = routines_of(program)
        names.to_h do |scene|
          [scene, on_screen[scene] || statements_run_by(routines, [routines[scene]], names).find { |node| placed_fade?(node) }]
        end.compact
      end

      # The scenes among +dark+ that move the light, each with why it is dark: the scenes a
      # guardrail refuses. A timer's handler that moves it is not counted, since it runs whichever
      # scene is up and is no scene's own.
      def dark_scenes_moving_light(program)
        light = light_of(program) or return {}
        names = scenes(program)
        # The screen moves the count of frames on, in a scene that waits as in any other.
        moved = light_vars(light) - Reach::FRAME_VARIABLES
        routines = routines_of(program)
        dark(program).select do |scene, _|
          ran = statements_run_by(routines, [routines[scene]], names)
          ran.any? { |node| node.own_variables_written.intersect?(moved) }
        end
      end

      # A fade placed in the stack by code outside every scene — the game loop, a routine it
      # calls — which is in force whatever scene is up, the light's included. nil for none.
      def placed_fade_outside_scenes(program)
        names = scenes(program)
        routines = routines_of(program)
        outside = program.children.reject { |node| node.kind == :func }
        statements_run_by(routines, outside, names).find { |node| placed_fade?(node) }
      end

      # The variable a game with dark scenes keeps the light switched on or off in, 1 or 0:
      # each scene sets it as it runs, and the light's darkness is that much of what it holds.
      ON = :__spotlight_on

      # Does +program+ switch its light as its scenes take turns? Asked of the program itself,
      # by whether anything sets the switch, so a backend handed a program nobody gave a switch
      # — one built by hand — keeps its light on throughout, as it asks.
      def switches?(program) = program.walk.any? { |node| node.kind == :set && node.var == ON }

      def light_of(program) = program.walk.find { |node| node.kind == :shade_outside }

      # Is +light+ on in a scene that sees through a layer? One that shows nothing outside it is:
      # it darkens nothing, so it never asks for the mixing the layer needs.
      def shares_with_see_through?(light) = light.shuts_out

      def placed_fade?(node) = node.kind == :fade && !node.under.nil?

      # Every scene the game dispatches to.
      def scenes(program) = Stacking.screenfuls(program).filter_map(&:scene)

      # The variables the light is worked out from — where it is, how big and how dark — read
      # off its own statement, so nothing here has to know what a backend or the builder
      # called them. The row it is worked out for, what it works out once a row on its way to
      # the edges, and the switch the build gives it are the light's own, not the game's.
      def light_vars(light) = (vars_read(light, [light.left, light.right, light.amount, *light.children]) - [ON]).uniq

      # The variables the light's rows are worked out from — where it is and how big, but not how
      # dark, which is the same on every row. Rows worked out from the same numbers come out the
      # same, which is what lets a backend keep them from one frame to the next.
      def span_vars(light) = vars_read(light, [light.left, light.right, *light.children]).uniq

      # What the framework's own steps of +light+ write on their way to a row's edges, the row
      # included. A build that does not work out the rows of a light that has not changed, or
      # is off, leaves each holding what it did last, so a checked run does not compare them.
      # Their names start with two underscores, which are VBlank's own.
      def scratch_vars(light)
        written = light.children.flat_map { |child| child.walk.map(&:own_variables_written) }
        [light.row, *Accesses.names(*written).select { |name| name.start_with?("__") }]
      end

      # Every variable read in +parts+ of +light+, but the row it is worked out for and what it
      # works out once a row on its way to the edges, which are its own.
      def vars_read(light, parts)
        read = Accesses.names(*parts.flat_map { |part| part.walk.map(&:own_variables_read) })
        own = Accesses.names(*light.children.flat_map { |child| child.walk.map(&:own_variables_written) })
        read - [light.row, *own]
      end

      def routines_of(program) = program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }

      # Every statement under +starts+, and those of every routine they call, except scenes,
      # which run as scenes of their own.
      def statements_run_by(routines, starts, scene_names)
        seen = Set.new
        waiting = starts.compact
        nodes = []
        while (start = waiting.pop)
          start.walk.each do |node|
            nodes << node
            node.callees.each do |name|
              next if scene_names.include?(name) || !seen.add?(name)

              waiting << routines[name] if routines[name]
            end
          end
        end
        nodes
      end
    end
  end
end
