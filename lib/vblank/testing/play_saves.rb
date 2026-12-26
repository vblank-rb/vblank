# frozen_string_literal: true

module VBlank
  module Testing
    # The save a play powers on with (Testing::Play's `save:`), and what the game found in it, which
    # the report of a failure says: a save the game cannot read starts it as a new cartridge does,
    # with no word from the game.
    module PlaySaves
      # `save:` was left out, which is not the same as `save: nil`.
      NONE_GIVEN = :no_save_given

      # What a play powered on with: the save memory +image+ (IR::SaveImage), what the game found in
      # it (Found), and the records by name that the play which made it ended before writing.
      Start = Data.define(:image, :found, :unwritten)

      # What the game read from a save as it powered on, each in words: what it can use, and what
      # it finds damaged.
      Found = Data.define(:good, :damaged)

      # What +save+, as `play` was given it, is for +game+ as +read+ (an UnbuiltGame): save memory
      # fitted to the game's, or nil where none was given. Refuses in words what cannot be one.
      def self.image_of(game, read, save)
        return nil if save == NONE_GIVEN

        if save.nil?
          raise ArgumentError, "`save:` is nil. A play gives no save when its game keeps nothing in save memory. " \
                               "To fix this, keep a value with `save_var` or `save_data`, or remove `save:`."
        end
        if save.is_a?(Playthroughs::Playthrough::Played)
          raise ArgumentError, "`save:` was given a whole play. Give it the save of that play: `save: first.save`."
        end

        Playthroughs::Playthrough.refuse_save_without_memory!(read.source_program, game.title)
        Playthroughs::Playthrough.save_fitted_to(read, Playthroughs::Playthrough.save_from(save))
      end

      # What the game of +program+, running as +running+ (a LoweredGame) and just powered on with
      # the save +image+, found in it.
      def self.found_in(program, running, image)
        good = []
        damaged = []
        saved_numbers = save_var_numbers(program, running, image)
        good << "the save_var numbers" if saved_numbers == :good
        damaged << "The save_var numbers are damaged." if saved_numbers == :damaged
        program.save_data_records.each do |record, _half, copies, _kept|
          states = states_of(running, record)
          copies.times do |copy|
            good << "save_data :#{record} copy #{copy}" if states[copy] == :good
            damaged << "save_data :#{record} copy #{copy} is damaged." if states[copy] == :damaged
          end
        end
        Found.new(good: good, damaged: damaged)
      end

      # :good, :damaged or nil. On battery memory the numbers are in place behind a mark that says
      # they are this framework's; on flash and EEPROM they are a record.
      def self.save_var_numbers(program, running, image)
        init = program.walk.find { |node| node.kind == :save_init }
        return (:good if image.word(IR::SaveLayout::SAVE_VAR_MARKER_AT) == IR::Int32.wrap(init.magic)) if init
        record = IR::SaveLayout::SAVE_VAR_RECORD
        memory = program.walk.find { |node| node.kind == :save_memory }
        return unless memory&.records.to_a.any? { |one| one.first == record }

        states_of(running, record).first
      end

      # The state of each copy of +record+, as the game worked it out at power-on.
      def self.states_of(running, record)
        list = Messages::MadeNames.make(:save_directory, record: record, kept: :state)
        running.list(list).map { |state| IR::SaveLayout::STATES[state] }
      end

      # The lines of a report about +start+ (a Start). +path+ is the file the save was written to,
      # or nil where none could be.
      def self.report_lines(start, path)
        lines = ["Save    The play started from a save#{": #{path}" if path}#{'.' unless path}"]
        unless start.unwritten.empty?
          lines << "        When the play that made this save ended, this was not yet written: " \
                   "#{start.unwritten.map { |record| record_words(record) }.join(', ')}."
        end
        found = start.found
        lines << if found.good.empty?
                   "        The game found nothing in it that it can read, so it started as with a new cartridge."
                 else
                   "        The game found in it: #{found.good.join(', ')}."
                 end
        lines.concat(found.damaged.map { |one| "        #{one}" })
      end

      def self.record_words(record)
        record == IR::SaveLayout::SAVE_VAR_RECORD ? "the save_var numbers" : "save_data :#{record}"
      end

      private_class_method :save_var_numbers, :states_of, :record_words
    end
  end
end
