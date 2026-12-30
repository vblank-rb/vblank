# frozen_string_literal: true

module VBlank
  module Diagnostics
    # The variables a game never asked for, listed where somebody looking at what a cartridge costs
    # will see them. Normal Ruby sometimes needs a number kept that the author gave no `var`: a
    # swap, a name that holds nil, a number kept from a line above. Each takes one word of the
    # console's small working memory and a few instructions, and a game at the limit wants to
    # know which lines those were, and how to write them so nothing is needed.
    module HiddenVariables
      BYTES_EACH = 4

      WORDS = Ractor.make_shareable({
        copy: ["keeps the number it got on this line, as Ruby does.",
               IR::Guardrails::Checks::IwramBudget::COPY_ADVICE],
        swap: ["keeps one number while the others are written.", nil],
        start_value: ["keeps the number setup gave a variable, for start_over to put back.",
                      "Unneeded if nothing changes the variable after setup."],
        start_list: ["keeps the items setup gave an Array, for start_over to put back.",
                     "Unneeded if nothing changes the Array after setup."],
        start_list_place: ["keeps the place in an Array as its items are copied for start_over.", nil],
        setup_phase: ["tells a start_over that setup is running it.", nil],
        handed_copy: ["keeps a number of its own, as Ruby does: this instance variable was handed another " \
                      "place's number, and game code gives it another.",
                      "Unneeded if you change the other place itself (`cursor.selection = 5`) where you mean " \
                      "it to change, or keep the number in a plain local where you only read it."],
        field: ["keeps the number a Struct's field was given, as Ruby does.",
                "Unneeded if the field is read before the numbers it was given from change."],
        parameter: ["keeps the number a method of the game's was given, as Ruby does.",
                    "Unneeded if the method reads it before the number it was given from changes."],
        stop_number: ["keeps a number that a `raise` shows in its words. Every such line uses the same ones.", nil],
        picked: ["keeps the number the test picked.", nil],
        handed: ["keeps a number that a call gives to its method, which is built as one routine for many calls.", nil],
        colour: ["keeps the colour this line draws in, which the game works out.", nil],
        picked_name: ["keeps the number of the name this line gets, which the game picks.", nil],
        picked_value: ["keeps the number this line gets, which the game picks from the few it can be.", nil],
        list_entry: ["keeps the number of the list entry that the picked name stands for.", nil],
        cell_number: ["keeps the cell number set_cell works out. Every such line of the routine uses this one.", nil],
        cell_col: ["keeps the column of a cell the game works out, to compare it with the width of the map.", nil],
        cell_row: ["keeps the row of a cell the game works out, to compare it with the height of the map.", nil],
        cell_block:["keeps a place or a size of this block of cells. It is worked out one time for all the block.",
                     "Unneeded if the place and the size are numbers or variables."],
        cell_block_pick: ["keeps the number that picks the tile of each cell in the block.", nil],
        cell_block_place: ["keeps the tile of the map that each cell gets back.", nil],
        drawn_place: ["keeps the place a drawn thing is shown at, as a fraction, where the Array keeps whole numbers and fractions.", nil],
        drawn_place_number: ["keeps the place a drawn thing is shown at, as the number the game gave it.", nil],
        number_source: ["keeps the number draw_number shows. Every such line of the routine uses this one.", nil],
        number_digit: ["keeps the digit draw_number draws. Every such line of the routine uses this one.", nil],
        number_started: ["keeps whether draw_number drew a digit. Every such line of the routine uses this one.", nil],
        join: ["keeps the answer of `&&` or `||`.", "Unneeded in an `if` with no `else`."],
        promoted: ["makes this name a variable, as a test the game makes changes it.", nil],
        list_answer: ["keeps the answer of sum, min, max or include? on a list as it walks the items.", nil],
        taken: ["keeps the item that shift, pop or delete takes out, as Ruby hands it back.",
                "Unneeded where the line does not use the item."],
        taken_slot: ["keeps whether `shift` took a thing out of an Array drawn as sprites.",
                     "Unneeded where the line does not test the answer."],
        read_item: ["keeps the item this line reads from an Array, or nil where the Array has none there.",
                    "Unneeded where the place is sure to be in the Array: the number of a loop over it, or `n % 8` in an Array of 8."],
        count_start: ["keeps the number the loop starts from, as Ruby does when the body changes it.",
                      "Unneeded if nothing in the loop changes that number."],
        counted: ["keeps how many things the test holds for, as it counts them.", nil],
        jump: ["keeps whether `break` or `next` ran in this round of the loop.", nil],
        position: ["keeps the place in the walk that each_with_index hands the block.", nil],
        clamped: ["keeps the thing that clamp hands back.", nil],
        found: ["keeps whether the Array held a thing for min or max to hand back.", nil],
        best: ["keeps the thing that min or max has found so far.", nil],
        kept: ["keeps which thing this name holds after the walk that handed it over.", nil],
        part_started: ["keeps whether this part, made on every pass, has put its first things in, so they go in once.",
                       "Unneeded if the part is made above the game loop."],
        moved_to: ["keeps the place a thing taken out of an Array drawn as sprites is moved to, so the places that held it follow it.", nil],
        kept_field: ["keeps the field of a thing that a place holds, read from where the thing is now.", nil],
        scene_pick: ["keeps the name or number that picks a scene, as no line of the game changes it.", nil],
        setup_scene: ["keeps the name that picks a scene above the game loop.", nil],
        scene_up: ["keeps which scene shows its parts: the one that ran its `update` last.", nil],
        scene_ran: ["keeps which scene ran its `update` in this pass, so that a second one stops the game.", nil],
        named_write: ["keeps the number that a verb writes by name, before VBlank gives it to that name.", nil],
        truth: ["keeps a second hidden variable for nil, or for false beside a number.",
                "Unneeded if it starts with false, or a number such as -1."]
      })

      module_function

      def render(rom, printer)
        notes = rom.respond_to?(:hidden_variables) ? rom.hidden_variables : []
        return if notes.empty?

        printer.puts("hidden variables: #{notes.length} (#{bytes_of(notes)} bytes)")
        notes.group_by { |note| [note.source, note.why] }.each do |(source, why), same|
          said, advice = WORDS.fetch(why)
          count = same.length > 1 ? "#{same.length} of them, " : ""
          printer.puts("  #{place(source)}  #{line_text(source)}  #{said} (#{count}#{bytes_of(same)} bytes)")
          printer.puts("    #{advice}") if advice
        end
        printer.puts("")
      end

      # The same list as data, for `rom.profile(format: :json)`.
      def as_json(rom)
        notes = rom.hidden_variables
        { hidden_variables: { count: notes.length, bytes: bytes_of(notes),
                              lines: notes.map { |note| line_json(note) } } }
      end

      def line_json(note)
        said, advice = WORDS.fetch(note.why)
        { at: place(note.source), line: line_text(note.source), why: note.why.to_s, bytes: bytes_of([note]), says: said,
          advice: advice }
      end

      def bytes_of(notes) = notes.sum { |note| note.bytes || BYTES_EACH }

      def place(source) = source ? Messages::AuthorSource.file_and_line(source) : "the library"

      # What the author wrote there, which shows more than a line number on its own.
      def line_text(source)
        path, line = Messages::AuthorSource.path_and_line(source)
        return "" unless line && File.file?(path)

        File.readlines(path, chomp: true).fetch(line - 1, "").strip
      end
    end
  end
end
