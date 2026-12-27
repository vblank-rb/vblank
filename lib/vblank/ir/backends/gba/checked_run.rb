# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # An Advance cartridge played in the emulator (HeadlessRun), and then the same buttons, pass
        # for pass, played on the interpreter — stopping at the first pass the two disagree on about
        # any variable, list or pool, and at the end about the save memory (CartridgeCheck). The
        # picture, the sprites and the sound are not compared yet.
        #
        #   run = VBlank::IR::Backends::GBA::CheckedRun.new
        #   run.input_each_frame { |frame| frame < 30 ? [:right] : [] }.run(game.program, frames: 60)
        #   run[:x]
        class CheckedRun < HeadlessRun
          include CartridgeCheck

          # Besides a pool walk's own, what a cartridge or the framework keeps in a variable for
          # itself. No game can name one, and none is read before it is written again.
          def self.uncompared_variables(program)
            program.walk.each_with_object(super) do |node, names|
              case node.kind
              when :repeat then names << node.index if node.index # a count kept in a register, not in memory
              when :scroll_rows then names << node.row # the row being worked out
              when :shade_outside then names.merge([node.row, *light_scratch(node)])
              when :color_list then names << IR::Nodes::ColorList.source_var(node.name) # an address in this cartridge
              when :background then names.merge(background_scratch(node))
              end
            end
          end

          # What the framework's own steps of a light write on their way to a row's edges. A light
          # that has not changed is not worked out again here, so each holds what it did last. A
          # shape's steps may change variables of the game's own, which are compared.
          def self.light_scratch(light)
            written = light.children.flat_map { |child| child.walk.map(&:own_variables_written) }
            IR::Accesses.names(*written).select { |name| name.start_with?("__") }
          end

          # Where the cartridge's list of colours in force is, which map its copy of a background
          # bigger than the screen's holds, and the size its turning layer was last told.
          def self.background_scratch(node)
            [IR::Nodes::Background.colors_at_var(node.name), *IR::Nodes::Background.stream_vars(node.name),
             BackgroundDrawing.told_size_var(node.name)]
          end
          private_class_method :light_scratch, :background_scratch

          private

          # A flash chip wipes a block in its own time, which a game sees by the passes a save takes
          # (`saving?`), and the interpreter cannot know how long that is. So a game that writes one
          # while it plays is refused, before anything is compared. What setting up writes comes
          # before the first wait and is part of no pass.
          def after_interpreter_run(interpreter)
            super
            return unless @flash_save && @flash_save.written != @flash_at_first_wait

            refuse_question!("a flash chip takes its own time to wipe, so a game that writes one while " \
                             "it plays cannot be checked")
          end

          def unkept_variables = @places.unkept_variables

          # The cartridge is given its buttons frame by frame from its first wait on, and holds the
          # buttons of power-on until then. A first pass can count more frames than that one wait,
          # where its setup ended just as a frame did, and the interpreter is told it did. So the
          # interpreter is given the buttons of power-on through those frames too.
          def interpreter_buttons(frames)
            sent = super
            before_first_wait = frames_took(1) - 1
            return sent if @pass_presses || before_first_wait.zero?

            ->(frame) { frame <= before_first_wait ? @held : sent.call(frame - before_first_wait) }
          end

          # The interpreter's moment without what is not read from the cartridge yet, and with the
          # numbers the cartridge keeps that the interpreter has no need of.
          def moment_of(interpreter, frame, width, height)
            @flash_at_first_wait ||= @flash_save&.written
            moment = super.with(sounds: 0, sprites: [], sounding: [], motor: false)
            moment.with(variables: moment.variables.merge(sets_in_place(moment.variables)))
          end

          # A background drawn from several sets of tiles has room for one of them in tile memory,
          # and the cartridge keeps which. It is the set of the map showing.
          def sets_in_place(variables)
            backgrounds = @built_for.walk.select { |node| node.kind == :background && node.several_sets? }
            backgrounds.to_h do |node|
              showing = variables.fetch(IR::Nodes::Background.map_in_cells_var(node.name), 0)
              [IR::Nodes::Background.set_var(node.name), node.map_sets.fetch(showing)]
            end
          end

          def picture_check(_screen, _width, _height) = nil

          def further_difference(program, before)
            self.class.save_difference(before, @save) if SaveLayout.named_by?(program)
          end

          # A player's cartridge does not check where a list is read or written: it goes on where
          # the interpreter stops, so there is nothing of the cartridge to compare.
          def play_on_interpreter(program, frames, width, height, save)
            @flash_save = (save if SaveLayout.memory_of(program).flash?)
            @flash_at_first_wait = nil
            super
          rescue ListIndexError => e
            refuse_question!("an Advance cartridge does not check the places of a list, so it goes on where " \
                             "the interpreter stops: #{e.message}")
          end
        end
      end
    end
  end
end
