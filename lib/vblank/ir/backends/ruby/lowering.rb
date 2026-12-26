# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Ruby
        # One program, written out as Ruby. Make one per program and ask for #text_and_gaps.
        #
        # The program is built as a tree of statements — globals, routines, tables of numbers,
        # and calls into a runtime, never an operator on a number — by the lowering this
        # inherits (Computer::Lowering), so how a program is treated (which kinds are refused, which art is worked out in
        # Ruby while building) is decided in one place; Printer writes that tree as Ruby.
        class Lowering < Computer::Lowering
          # The program as the body of the game's class, and the runtime functions it calls that
          # the runtime it is to run with does not have yet (+runtime_functions+, the functions of
          # the runtime and the driver it is put together with), each said in a few words.
          def text_and_gaps(runtime_functions)
            refuse_unlowered_kinds!
            items = top_level
            printer = Printer.new
            text = printer.print_file(items)
            [text, runtime_gaps(items, printer.called, runtime_functions)]
          end

          # The console the game is played as, in the numbers the runtime needs from it, as the
          # first lines of the game's class, so the runtime keeps none of any one console's and
          # reads each as a constant: the size of its screen, the cycles its clock counts a second,
          # the cycles a frame lasts, and whether its cartridge's clock keeps the date. A frame's
          # share of a second is what decides how many samples of sound a frame makes, and how far
          # the cartridge's clock moves on. The names and numbers are the C and JavaScript
          # runtimes' (Computer::ConsoleNumbers), with true and false kept as Ruby's own.
          def console_text
            Computer::ConsoleNumbers.values(@program.described_console).map { |name, value| "#{name} = #{value}\n" }.join +
              Computer::StateFile.ruby_text(@program) + crowd_names_text
          end

          # The words a crowded row is told in (CrowdedRows): the console's title, the names of
          # the game's sprites, and which of them each sprite, by its number, goes by.
          def crowd_names_text
            arrays = @program.array_names
            declared = Guardrails::SpriteWords.sprite_names(@program)
            sprites = by_name(@program.walk, :object).each_value
            words = sprites.map { |node| Guardrails::SpriteWords.standing_words(node, arrays, declared) }
            names = words.uniq
            kept = Guardrails::SpriteWords.whole_square_words(@program)
            "RG_CONSOLE_TITLE = #{@program.described_console.title.inspect}.freeze\n" \
              "RG_CROWDED_ROWS_ALLOWED = #{@program.crowded_rows_allowed == true}\n" \
              "RG_SPRITE_WORDS = [#{names.map(&:inspect).join(', ')}].freeze\n" \
              "RG_SPRITE_WORD_OF = [#{words.map { |word| names.index(word) }.join(', ')}].freeze\n" \
              "RG_WHOLE_SQUARE_SPRITE_WORDS = [#{kept.map(&:inspect).join(', ')}].freeze\n" \
              "#{crowd_mends_text(sprites.to_a)}"
          end

          # What a crowded row's advice asks of a sprite beyond its picture
          # (CrowdedRows::Choices): which sprites never move, and how tall one piece can be.
          def crowd_mends_text(sprites)
            stay = IR::Movement.sprites_that_stay_put(@program)
            numbers = sprites.each_index.select { |number| stay.include?(sprites[number].name) }
            console = @program.described_console
            piece = @program.sprite_piece_size_on(console.name)
            tallest = console.sprite_piece_shape == :rectangles ? 32 : (piece ? piece.last : 8)
            "RG_STILL_SPRITE_NUMBERS = [#{numbers.join(', ')}].freeze\nRG_TALLEST_SPRITE_PIECE = #{tallest}\n"
          end

          private

          def build_name = "the Ruby build"

          # What the runtime cannot do yet, found before the game is played rather than part way
          # through it: every function the printed game calls that is neither the runtime's nor
          # one of the game's own routines (Ruby::HEADLESS_FUNCTIONS and LIVE_FUNCTIONS list what
          # each has). Empty once the runtime is whole. In the order they first appear in the
          # printed program, and the first is the one a test that skips is counted under.
          def runtime_gaps(items, called, runtime_functions)
            own = items.grep(Computer::Statements::Function).map { |function| function.name.text }
            called.to_a - own - runtime_functions
          end
        end
      end
    end
  end
end
