# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Which handles (a sprite, a background) a test for nil must be asked of as the game plays,
    # since the line that makes the handle may not have run yet.
    #
    # A handle is a thing the build makes, with no value on the console. So a local or field that
    # starts nil and is given a sprite by one scene is read as that sprite in every body walked
    # after, and `if me` was answered while the game was built: yes, before the sprite was there.
    #
    # Each such handle keeps a byte that is 1 until the line that makes it has run. While it is 1 no
    # place can hold the handle, so nil is the right answer however the handle came to the test:
    # through its place, a copy, a parameter or an item of an Array. Once it is 0 the test answers
    # as it did without the byte. Only a line that asks for nil reads it (NilCalls#unmade_place). A
    # call on a handle that is not made yet is not checked: a check at each use is work in every
    # game that never makes that mistake.
    #
    # ### The tests come in after the game is read
    #
    # A test the game plays walks a side that was left out before, and a line there may be one no
    # build makes. So the game is first read to its end with each such test answered by the build,
    # which notes the lines whose handles were asked about (#lines_asked). HandleTrial then has it
    # read again with those tests played.
    #
    # ### A handle that setup made
    #
    # With `held = item` in a `func`, where setup made `item`, the sprite is there from power-on and
    # no line that makes it can tell whether `held` holds it yet. So where a line tests `held` for
    # nil, the place is noted (HeldPlace) and not a line, and in the readings that play the test it
    # keeps which handle it holds, or nil. `item` is the same handle, so a test of `item` notes the
    # place too. That costs a variable and changes no answer.
    #
    # Method: the annotation of a prebuilt constant that can be None, as RPython's annotator keeps
    # it (SomePBC.can_be_None): None and one object is a fact of its own, a test of it is played,
    # and a plain use is not checked. RPython tests a null pointer. Ours is a byte for each handle,
    # which has no pointer, and the way back to an answer of the build's is ours.
    class UnmadeHandles
      # A line of game code that makes a handle, by the routine walked, the file and the place in
      # it: known of a build where the nil tests of its handles are played, or are not to be.
      Tested = Data.define(:line)
      Untested = Data.define(:line)

      # A place that starts nil and is given +handle+, one that setup made, by its site and the
      # name Choices gives the handle (Choices::APart). It is asked, tested and left out as a line
      # is.
      HeldPlace = Data.define(:site, :handle)

      # What a build knows that plays the nil tests of +line+'s handles. One of a HeldPlace is
      # played by the place keeping which handle it holds, or nil (Kinds::ChoiceVariable).
      def self.known_to_test(line)
        tested = Tested.new(line: line)
        return [tested] unless line.is_a?(HeldPlace)

        [tested, Places::ChoicePlace.new(site: line.site), Places::ChoiceMember.new(site: line.site, member: line.handle)]
      end

      def initialize(builder, places)
        @builder = builder
        @places = places
        @lines = {}.compare_by_identity
        @made_at = {}.compare_by_identity
        @marks = Hash.new { |marks, handle| marks[handle] = [] }.compare_by_identity
        @beside_nil = {}.compare_by_identity
        @several = {}.compare_by_identity
        @asked = {}.compare_by_identity
        @flags = {}.compare_by_identity
        @read_from = Hash.new { |fields, handle| fields[handle] = {} }.compare_by_identity
        @given_at = Hash.new { |marks, site| marks[site] = [] }
        @places_asked = {}
        @asked_in = Hash.new { |spans, line| spans[line] = [] }
      end

      # The +line+ of game code just walked made +handle+, or was given it again (Rehearsal).
      def note_made(handle, line, place = nil)
        @made_at[handle] = place if place
        @lines[handle] = line
        @builder.record_statement(IR::Build.set(flag(handle).absent.name, 0)) if tested?(handle)
        @marks[handle] << @builder.statement_mark
      end

      # The file and line of game code that made +handle+, or nil.
      def made_at(handle) = @made_at[handle]

      # Is +handle+ known by the same name in every build? One that a line of a body made is where
      # the line is its name. Its place in the list of declared sprites changes with the order the
      # bodies are walked in.
      def nameable?(handle) = @lines.key?(handle) ? !@places.body_made_path(handle).nil? : !@places.part_key(handle).nil?

      # Has each of +handles+ a name that no other of them has?
      def named_apart?(handles) = handles.map { |handle| @places.part_key(handle) }.uniq.size == handles.size

      # A place that started nil holds +handle+ and no other.
      def note_beside_nil(handle) = @beside_nil[handle] = true

      # The place at +site+, which started nil, is given a handle, and holds it from here on.
      def note_given(site) = @given_at[site] << @builder.statement_mark

      # The handle of +field+ (a Kinds::FixedField) is read from the place at +site+, which started
      # nil.
      def note_read_from(site, field)
        handle = field.read
        return if @lines.key?(handle) || on_way_here?(@given_at.fetch(site, []))

        @read_from[handle][site] = field
      end

      # The place at +site+ is asked for nil in +statement+ (a Prism node) of +file+, a test the
      # game plays. Where this build knows the place to be tested, the build after needs to know it
      # still.
      def note_played_test(site, file, statement)
        held = tested_places[site] or return
        @places.note_tested_handle_line(held)
        note_asked_in(held, file, statement.location) if statement
      end

      # Does the place at +site+ keep nil in this build only for its tests (HeldPlace)?
      def tested_place?(site) = tested_places.key?(site)

      # One place holds each of +handles+ in turn, and is read as the last: whether that one is
      # made does not say whether the place holds one.
      def note_several(handles) = handles.each { |handle| @several[handle] = true }

      # Did a line of game code make +handle+?
      def made_by_line?(handle) = @lines.key?(handle)

      # Can a place that +handle+ was read from hold nil still? Asked before a line asks for nil
      # (#place_of), where the answer can turn on another handle.
      def may_be_nil?(handle) = @read_from.key?(handle) || line_may_not_have_run?(handle)

      # The place that says whether +given+ is nil still, or nil where it is no such handle, or its
      # line has run on every way to here. It is asked in +statement+ (a Prism node) of +file+.
      def place_of(given, file, statement)
        note_places_asked(given, file, statement) if @read_from.key?(given)
        return nil unless line_may_not_have_run?(given)

        note_asked_in(@lines.fetch(given), file, statement.location) if statement
        return flag(given) if tested?(given)

        @asked[given] = true
        nil
      end

      # The lines of the handles whose tests the build answered and the game is to play, and the
      # places that hold one setup made. A place read as the last of several is left as it is.
      def lines_asked
        lines = @asked.keys.reject { |handle| @several.key?(handle) }.map { |handle| @lines.fetch(handle) }
        lines.uniq + @places_asked.select { |_, field| field.seen.one? }.keys
      end

      # Of the lines that make a handle, those whose nil test holds a line that +error+ names, the
      # innermost test of each. Where none does (`return unless me` and a refused line after it),
      # the one asked about last before the first line named. None where +error+ names no such line.
      def lines_tested_around(error)
        places = error.message.scan(/([^\s:()`"]+):(\d+)/).map { |file, line| [File.basename(file), line.to_i] }
        around = places.filter_map { |file, line| spans_in(file).select { |span| span.lines.cover?(line) }.min_by { |span| span.lines.size } }
        around = places.filter_map { |file, line| spans_in(file).select { |span| span.lines.begin <= line }.max_by { |span| span.lines.begin } }.take(1) if around.empty?
        around.map(&:made_by).uniq
      end

      # Refuses a test already played of a handle that was then found to share its place.
      def refuse_tests_of_several!
        return unless @flags.keys.any? { |handle| @several.key?(handle) }

        raise Refused, "A nil test of a handle whose place holds one of several cannot be played."
      end

      private

      def tested_places = @tested_places ||= @places.tested_handle_lines.grep(HeldPlace).to_h { |held| [held.site, held] }

      # A statement of game code, its +lines+ in +file+ (its base name), that asks whether the
      # handle that the line +made_by+ makes is nil.
      Span = Data.define(:made_by, :file, :lines)
      private_constant :Span

      def note_asked_in(line, file, location)
        spans = @asked_in[line]
        span = Span.new(made_by: line, file: File.basename(file), lines: location.start_line..location.end_line)
        spans << span unless spans.include?(span)
      end

      def spans_in(file) = @asked_in.values.flatten.select { |span| span.file == file }

      def line_may_not_have_run?(handle) = @beside_nil.key?(handle) && @lines.key?(handle) && !made_on_way_here?(handle)

      def tested?(handle) = @places.tested_handle_line?(@lines.fetch(handle))

      # A line in a container that is still open ran before anything recorded in it now.
      def made_on_way_here?(handle) = @marks.key?(handle) && on_way_here?(@marks[handle])

      def on_way_here?(marks) = marks.any? { |mark| !@builder.recorded_after(mark).nil? }

      def note_places_asked(handle, file, statement)
        return unless nameable?(handle)

        name = Choices::APart.new(key: @places.part_key(handle))
        @read_from[handle].each do |site, field|
          held = HeldPlace.new(site: site, handle: name)
          note_asked_in(held, file, statement.location) if statement
          @places_asked[held] = field
        end
      end

      def flag(handle)
        @flags[handle] ||= begin
          @places.note_tested_handle_line(@lines.fetch(handle))
          kept = @builder.hidden_nil_flag(:__unmade_handle)
          Kinds::OrNil.new(:number, kept, absent: kept)
        end
      end
    end

    # The readings of a game that play the nil tests of its handles (UnmadeHandles).
    #
    # +settled+ is the game as it is with each of those tests answered by the build. The game is
    # read again from it with the tests of the +tested+ lines played, all together. +reading+ is the
    # block to read next.
    #
    # What the settled game was built as is kept meanwhile (Cartridge::EvaluatedGame), so going back
    # to it costs no reading. The tests take at most READINGS readings, however many handles the
    # game has: where that is not enough, or no test is left, every test keeps the build's answer.
    # A read past an Array's end that the tests' other sides hold, tried as nil after them as any
    # such read is (Cartridge::EvaluatedGame), can take a reading on top.
    #
    # Where nothing is refused, two readings are the least for a game whose tests have a side left
    # out before. The first walks that side and finds the variables only it writes, and only a
    # reading that starts knowing them plays them from the game's first line. The tests cannot be
    # played in the readings that settle the game: a mistake of the author's would be met there with
    # the tests in the way, and what a refused side taught could not be told from what the game
    # itself did.
    HandleTrial = Data.define(:settled, :tested, :reading) do
      def self.of(settled, lines) = new(settled: settled, tested: lines, reading: reading_of(settled, lines))

      def self.reading_of(block, lines)
        block.rebuilt_with(known: block.known | lines.flat_map { |line| UnmadeHandles.known_to_test(line) })
      end

      # The trial after a reading that found more to know, which +following+ knows, and the tests of
      # the handles that +lines+ make, which no side walked before asked for.
      def learning(following, lines) = with(tested: tested + lines, reading: self.class.reading_of(following, lines))

      # The trial after its reading was refused with +error+, without the tests around the lines it
      # names (+handles+, the UnmadeHandles of that reading, says which). Nil where it names none,
      # or no test is left.
      def without_refused(error, handles)
        refused = handles.lines_tested_around(error) & tested
        left = tested - refused
        return if refused.empty? || left.empty?

        self.class.of(settled.answering_handle_tests(refused), left)
      end
    end
    HandleTrial::READINGS = 3
  end
end
