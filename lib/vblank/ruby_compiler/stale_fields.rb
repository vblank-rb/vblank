# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The fields of the game's objects that the console counts in the setting up, kept from a later
    # line of it.
    #
    # `game.repeat(5) { @x += 8 }` in a method of an object is recorded, and the console runs it
    # later. Ruby's `@x` still holds the number from before. Only a local of the game block can be
    # handed its variable (SetupWrites), and no tree shows every line that reads a field: a method
    # called later, or a line of the game block that asks the object.
    #
    # ### How a use is found
    #
    # The field is given a stand-in (StandIn) in place of its number. A question about the number,
    # asked of the stand-in, is refused at the line that asks it. So nothing is watched and no line
    # is read until one goes wrong. The exception is Ruby's own test of a class (`when Integer`),
    # which asks the value nothing: a field that a line tests so gets no stand-in (Lines).
    #
    # * Where the build knows the number the console leaves (KnownWrites), the field takes that.
    # * While game code is walked, and once the setting up has ended, the field holds what Ruby left
    #   in it (#while_walking, #refuse_uses_and_restore!): the game is built as it would be with no stand-in.
    # * A field that holds something else by then was set again, which the console would do in
    #   the other order. A stand-in found in another place was copied there. Both are refused, at
    #   the lines that can have done it (Lines).
    #
    # Method: our own. Lazy evaluation's thunk, with a refusal where the value would be worked out.
    class StaleFields
      # A field the console counted: +object+ and its field +name+ (nil for the items of an Array or
      # a Hash), +written+ as a message names it,
      # what Ruby +left+ in it, what it holds +now+ in place of that, the +writer+ line as
      # "path:line", +writers+, each such line => the statements recorded there, and
      # +set_by_setup+, true once a line of setup set the field between two counts.
      Field = Struct.new(:object, :name, :written, :left, :now, :writer, :writers, :set_by_setup) do
        def restore = Places.set_field(object, name, left)
        def replace = Places.set_field(object, name, now)
      end

      # Is +value+ what a counted field holds in place of its number? A question about its number
      # is refused, so the library asks this before it compares one.
      def self.stand_in?(value) = StandIn === value

      # What Ruby left in the field +step+ of +object+, which holds +held+: +held+ itself, unless
      # the console counts the field and it still holds what was put in place of Ruby's number.
      # With +of_bends_only+, only a field that nothing but bends write counts so: a bend's block
      # is kept for the console to run as the game plays, and other lines run as setup does.
      def left_in(object, step, held, of_bends_only: false)
        field = @fields[[object.__id__, step]] || (Symbol === step && @fields[[object.__id__, step.name]])
        return held unless field && !field.set_by_setup && Places.same?(field.now, held)
        return held if of_bends_only && !field.writers.each_value.all? { |statements| statements.all? { |each| each.kind == :scroll_rows } }

        field.left
      end

      def initialize(builder, places)
        @builder = builder
        @places = places
        @fields = {}
        @routine_written_fields = []
        @walking = false
      end

      # A routine that the setting up calls writes +object+ on the console, at the line +writer+:
      # its field +name+, or an item of an Array or a Hash where +name+ is nil. It cannot do that if
      # a later line freezes the object. Nothing else is known of the write, so there is no
      # stand-in.
      def note_write_if_frozen(object, name, written:, writer:)
        left = name && Places.field_start(object, name)
        @routine_written_fields << Field.new(object:, name:, written:, left:, writer: with_folder(writer, object), writers: {})
      end

      # The statement recorded at +writer+ counts +object+'s field +name+ on the console, and leaves
      # +known+ in it (a KnownWrites::Known, or KnownWrites::UNKNOWN). +variable+ is the field's
      # own.
      def note_console_write(object, name, written:, known:, writer:, statement:, variable:)
        held = Places.field_start(object, name)
        field = @fields[[object.__id__, name]]
        known = known.is_a?(KnownWrites::Known) ? known : nil
        # A flag or a Symbol has no stand-in that Ruby asks before it tests it.
        return forget(field) unless number?(field ? field.left : held) || (known && SetupWrites.plain?(held))

        # A second count of it: the number before the first is the one the game starts with. A
        # line of setup that set it since is kept, as this count covers the number it set.
        field.set_by_setup ||= !held_still?(field) if field
        field ||= Field.new(object:, name:, left: held, writers: {})
        @fields[[object.__id__, name]] = field
        field.written = written
        field.writer = with_folder(writer.to_s, object)
        (field.writers[field.writer] ||= []) << statement
        return field.now = held if own_handle?(held, variable)
        # Ruby's own test of a class asks the value nothing, so such a field is left as it was.
        return forget(field) if !known && Lines.new(field, @builder.setup_tree).kind_tested?

        field.now = known ? known.value : StandIn.new(field.left) { refuse_use!(field) }
        field.replace
      end

      # Runs the block, a walk of game code, with each field as Ruby left it.
      def while_walking
        return yield if @walking || @fields.empty?

        refuse_set_again!
        refuse_frozen!
        begin
          @walking = true
          replaced.each(&:restore)
          yield
        ensure
          @walking = false
          replaced.each(&:replace)
        end
      end

      # The setting up has ended: refuses what it did with a field the console changes, and each
      # field holds again what Ruby left in it.
      def refuse_uses_and_restore!
        # A refusal that a `rescue` of the game's took still stops the build.
        raise @refusal if @refusal

        refuse_set_again!
        refuse_frozen!
        refuse_copied!
      ensure
        restore
      end

      # Each field as Ruby left it, with nothing asked: the build stopped. A field of an object
      # frozen since keeps its stand-in, as Ruby lets nothing set it.
      def restore
        replaced.each { |field| field.restore unless field.object.frozen? }
        @fields.clear
        @routine_written_fields.clear
      end

      # Refuses `n = row.x` at +line+ ("game.rb:9"), where +n+ holds a variable and +given+ is what
      # a counted field holds.
      def refuse_rebind_to!(given, line)
        field = StandIn === given && @fields.values.find { |each| Places.same?(each.now, given) }
        return unless field

        refuse_at!(field, line ? [Lines::Line.new(*Messages::AuthorSource.path_and_line(line))] : [], "is copied here")
      end

      # Refuses a number that a line of the setting up copied to another place, after the console
      # counted it.
      def refuse_copied!
        return if @fields.empty?

        counted = {}.compare_by_identity
        @fields.each_value { |field| counted[field.now] = field if StandIn === field.now }
        return if counted.empty?

        @places.each_part_setup_holds do |object, step, part|
          field = StandIn === part ? counted[part] : nil
          next if field.nil? || (Places.same?(object, field.object) && step == field.name)

          refuse_at!(field, Lines.new(field, @builder.setup_tree).reads, "is copied here")
        end
      end

      private

      # +place+ ("row.rb:10"), the line that counts a field of +object+, with its file's folder, so
      # that the file can be read. As it is where no file is found.
      def with_folder(place, object)
        name, line = Messages::AuthorSource.path_and_line(place)
        return place if File.absolute_path?(name)

        running = caller_locations(1).find { |frame| frame.lineno == line && File.basename(frame.path) == name }&.path
        path = running || Lines.files_of(object, @builder.setup_tree).find { |each| File.basename(each) == name }
        path ? "#{path}:#{line}" : place
      end

      # The field is as Ruby left it, and no longer kept from a later line.
      def forget(field)
        return unless field

        field.restore
        @fields.delete([field.object.__id__, field.name])
      end

      # Is +held+ a number to Ruby, written out or worked out by the game?
      def number?(held) = Integer === held || Float === held || (DSL::Value === held)

      # Does the field hold +held+, the handle of its own +variable+? A read of it is right as it
      # is.
      def own_handle?(held, variable) = DSL::Value === held && held.handle? && held.name == variable&.handle&.name

      # The fields that hold something in place of what Ruby left.
      def replaced = @fields.values.reject { |field| DSL::Value === field.now }

      def refuse_set_again!
        again = @fields.each_value.find { |field| !held_still?(field) } or return
        refuse_at!(again, Lines.new(again, @builder.setup_tree).writes, "is set again here")
      end

      # An object frozen since its field was counted holds for good what the field was given.
      def refuse_frozen!
        field = [*replaced, *@routine_written_fields].find { |each| each.object.frozen? } or return
        found = Lines.new(field, @builder.setup_tree).freeze_lines(@builder.setup_binding)
        refuse!(field, frozen_words(field, found), Fix.new(field).freeze_words(found))
      end

      # What happened to the object of +field+, and the lines that can have frozen it (+found+,
      # a Lines::FreezeLines).
      def frozen_words(field, found)
        subject = case field.object
                  when Array then "The Array `#{field.written}`"
                  when Hash then "The Hash #{'of ' if field.name}`#{field.written}`"
                  else "The object of `#{field.written}`"
                  end
        first = found.lines.first
        return "#{subject} is frozen in setup, after the console changes it." unless first

        at = "#{File.basename(first.path)}:#{first.number}: #{subject}"
        return "#{at} is frozen here, above the loop, after the console changes it." if found.certain
        return "#{at} is frozen in setup, after the console changes it. This line can be the one that freezes it." if found.lines.one?

        "#{at} is frozen in setup, after the console changes it. It is frozen on one of these lines: #{listed(found.lines)}."
      end

      # "4 and 9", or each with its file where they are not all in one file.
      def listed(lines)
        one_file = lines.map(&:path).uniq.one?
        named = lines.map { |line| one_file ? line.number.to_s : "#{File.basename(line.path)}:#{line.number}" }
        "#{named[0...-1].join(', ')} and #{named.last}"
      end

      def held_still?(field)
        held = Places.field_start(field.object, field.name)
        # The library gives a place that held a handle a copy of its own, which it names.
        return true if DSL::Value === field.now && DSL::Value === held && held.handle? && held.name.start_with?("__") && !SetupWrites.draw?(held)

        Places.same?(held, field.now) || (SetupWrites.plain?(held) && SetupWrites.plain?(field.now) && held.eql?(field.now))
      end

      # The stand-in was asked what only a number can answer.
      def refuse_use!(field)
        frame = caller_locations(1).find { |each| RubyCompiler.game_code_path?(each.path) }
        refuse_at!(field, frame ? [Lines::Line.new(frame.path, frame.lineno)] : [], "is used here")
      rescue Refused => e
        @refusal = e
        raise
      end

      # +lines+ are those that can have used the field. The line that changes it stands in where no
      # line is found, as where a setter of a library's set it. +done+ says what happened there.
      def refuse_at!(field, lines, done)
        lines = [Lines::Line.new(*Messages::AuthorSource.path_and_line(field.writer))] if lines.empty?
        first = lines.first
        others = lines.drop(1).map { |line| " or on line #{line.number}" }.join
        happened = "#{File.basename(first.path)}:#{first.number}: `#{field.written}` #{done}#{others}, above the loop, " \
                   "after the console changes it."
        refuse!(field, happened, Fix.new(field).words)
      end

      def refuse!(field, happened, fix)
        kept = if field.name.nil? then "items"
               else number?(field.left) ? "number" : "value"
               end
        raise Refused, "#{happened}\n" \
                       "The console runs #{Messages::AuthorSource.file_and_line(field.writer)} later. " \
                       "So Ruby still has the old #{kept} of `#{field.written}`.\n" \
                       "To fix this, #{fix}"
      end
    end
  end
end
