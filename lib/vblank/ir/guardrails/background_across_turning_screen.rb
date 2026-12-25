# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error for a setting up that puts up a background and then changes between
        # `screen :tiled` and `screen :rotozoom`, on a console that loses the background there:
        #
        # > This `screen :rotozoom` line comes after a `background` line on the other kind of
        # > screen. A <console> cannot keep that background up there. To fix this, move the
        # > `background` line below this line, or remove one of the two `screen` lines.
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

          def detect(program)
            return [] unless program.kind == :program && program.described_build.drops_backgrounds_across_turning_screen

            funcs = program.walk.select { |node| node.kind == :func }.to_h { |func| [func.name, func] }
            findings = []
            screen = nil # the screen of backgrounds up
            put_up = nil # and the one a background went up on
            program.children.reject { |node| %i[func loop].include?(node.kind) }.each do |statement|
              each_line_run(statement, funcs, []) do |node|
                if node.kind == :background
                  put_up ||= screen
                elsif node.kind == :screen && Modes::TILE_SCREENS.include?(node.mode)
                  screen = node.mode
                  findings << finding(node, program) if put_up && put_up != screen
                end
              end
            end
            findings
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

          def finding(screen, program)
            message = "This `screen :#{screen.mode}` line comes after a `background` line on the other kind " \
                      "of screen. A #{program.described_console.title} cannot keep that background up there. " \
                      "To fix this, move the `background` line below this line, or remove one of the two " \
                      "`screen` lines."
            Finding.new(check: NAME, severity: :error, node: screen, message: message)
          end
        end
      end
    end
  end
end
