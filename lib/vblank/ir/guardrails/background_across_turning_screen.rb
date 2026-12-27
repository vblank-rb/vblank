# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A setting up that puts up a background and then changes between `screen :tiled` and
        # `screen :rotozoom`, on a console that loses the background there. With no `background`
        # line after the change it is an error:
        #
        # > This `screen :rotozoom` line comes after a `background` line on the other kind of
        # > screen. A <console> cannot keep that background up there. To fix this, move the
        # > `background` line below this line, or remove one of the two `screen` lines.
        #
        # With one, it is a warning, and the last sentence is "If the next background does not cover
        # the screen, the backdrop shows in the rest of it."
        #
        #--
        # The two screens keep their layers in ways of their own on the Advance
        # (Console::Description#drops_backgrounds_across_turning_screen), and the interpreter keeps
        # the background up. A painted screen between the two changes nothing: the interpreter puts
        # the background back on the screen of backgrounds that follows.
        #
        # Only the setting up is read. A scene names its screen and puts up its own backgrounds as
        # it takes over.
        #++
        class BackgroundAcrossTurningScreen
          NAME = :background_across_turning_screen
          PLAIN_NAME = "a background that a turning screen does not keep"
          TOPIC = :backgrounds

          def detect(program)
            return [] unless program.kind == :program && program.described_build.drops_backgrounds_across_turning_screen

            funcs = program.walk.select { |node| node.kind == :func }.to_h { |func| [func.name, func] }
            carried = [] # the `screen` lines a background cannot be kept up across
            followed = 0 # how many of them have a `background` line after them
            screen = nil # the screen of backgrounds up
            put_up_on = [] # and those a background went up on
            program.children.reject { |node| %i[func loop].include?(node.kind) }.each do |statement|
              each_line_run(statement, funcs, []) do |node|
                if node.kind == :background
                  followed = carried.size
                  put_up_on |= [screen].compact
                elsif node.kind == :screen && Modes::TILE_SCREENS.include?(node.mode)
                  carried << node if node.mode != screen && put_up_on.any? { |on| on != node.mode }
                  screen = node.mode
                end
              end
            end
            carried.each_with_index.map { |line, at| finding(line, program, followed: at < followed) }
          end

          private

          # Each line +node+ runs, in the order they run, a routine's where it is called.
          def each_line_run(node, funcs, open, &block)
            node.walk do |inner|
              yield inner
              inner.callees.each do |name|
                next if open.include?(name) || Modes.scene_func?(name) || !funcs.key?(name)

                each_line_run(funcs[name], funcs, open + [name], &block)
              end
            end
          end

          # A `background` line after the change gives the new screen a picture, so the game builds
          # with a warning. With none, the screen is black.
          def finding(screen, program, followed:)
            message = "This `screen :#{screen.mode}` line comes after a `background` line on the other kind " \
                      "of screen. A #{program.described_console.title} cannot keep that background up there. "
            message += if followed
                         "If the next background does not cover the screen, the backdrop shows in the rest of it."
                       else
                         "To fix this, move the `background` line below this line, or remove one of the two " \
                           "`screen` lines."
                       end
            Finding.new(check: NAME, severity: followed ? :warning : :error, node: screen, message: message)
          end
        end
      end
    end
  end
end
