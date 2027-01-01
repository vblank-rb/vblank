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
    # ### A place that can hold nil after its handle is made
    #
    # With `held = item` in a `func`, where setup or another body made `item`, the sprite can be
    # there before `held` is given it, and the line that made it cannot tell. Nor can it where a
    # body sets the place back to nil. So where a line tests such a place for nil, the place is
    # noted (HeldPlace), and in the readings that play the test it keeps which handle it holds, or
    # nil.
    # `item` is the same handle, so a test of `item` notes the place too. That costs a variable and
    # changes no answer.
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

      # A place that starts nil, is given +handle+, and can hold nil after the handle is made, by
      # its site and the name Choices gives the handle (Choices::APart). It is asked, tested and
      # left out as a line is.
      HeldPlace = Data.define(:site, :handle) do
        # Does a line of a body make the handle? That line has a byte of its own, so a test of the
        # place has an answer without the place too: what the byte says.
        def made_by_line? = handle.key.first == :body
      end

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
        @finding = false
        @found_flags = {}.compare_by_identity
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

      # A place that started nil holds +handle+ and no other.
      def note_beside_nil(handle) = @beside_nil[handle] = true

      # The place at +site+, which started nil, is given a handle, and holds it from here on.
      def note_given(site) = @given_at[site] << @builder.statement_mark

      # Has a line of game code made +handle+ on every way to here? A place given it now is given it
      # each time the line runs, so the line's byte says whether the place holds it.
      def just_made?(handle) = @lines.key?(handle) && made_on_way_here?(handle)

      # The handle of +field+ (a Kinds::FixedField) is read from the place at +site+, which started
      # nil and can hold nil after the handle is made.
      def note_read_from(site, field)
        handle = field.read
        return if on_way_here?(@given_at.fetch(site, []))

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

      # Was +handle+ read from a place that can hold nil after the handle is made?
      def held_elsewhere?(handle) = @read_from.key?(handle)

      # Can a place that +handle+ was read from hold nil still? Asked before a line asks for nil
      # (#place_of), where the answer can turn on another handle.
      def may_be_nil?(handle) = @read_from.key?(handle) || line_may_not_have_run?(handle)

      # The place that says whether +given+ is nil still, or nil where it is no such handle, or its
      # line has run on every way to here. It is asked in +statement+ (a Prism node) of +file+.
      def place_of(given, file, statement)
        held = @read_from.key?(given) ? note_places_asked(given, file, statement) : []
        return found_flag(given, *held) unless line_may_not_have_run?(given)

        note_asked_in(@lines.fetch(given), file, statement.location) if statement
        return flag(given) if tested?(given)

        @asked[given] = true
        found_flag(given, @lines.fetch(given))
      end

      # The place that says whether +handle+'s line has run, where a test that this build plays
      # asks it, or nil.
      def played_flag(handle) = @flags[handle]

      # Has every test of a handle that this reading meets played, where the build does not know
      # what is to become of it (HandleTrial): the tests inside its other side are then met in the
      # same reading. Such a reading is never the one the game is built as, since the tests are
      # played right only by a reading that knows of them from its start.
      def find_tests! = @finding = true

      # Did this reading play a test that it found?
      def found_tests? = @found_flags.any?

      # The lines of the handles whose tests the build answered and the game is to play, and the
      # places that were asked (HeldPlace). A place read as the last of several is left as it is.
      def lines_asked
        lines = @asked.keys.reject { |handle| @several.key?(handle) }.map { |handle| @lines.fetch(handle) }
        lines.uniq + @places_asked.select { |_, field| field.seen.one? }.keys
      end

      # Of +tested+, the lines and places whose nil test holds a line that +error+ names, the
      # innermost test of each. One of them inside another is left off: without the outer test, the
      # side that holds the inner one is not walked, so the inner one may still be playable. Where
      # no test holds such a line (`return unless me` and a refused line after it), the one asked
      # about last before the first line named. None where +error+ names no such line.
      def tested_around(error, tested)
        spans = @asked_in.select { |line, _| tested.include?(line) }.values.flatten.group_by(&:file)
        named = error.message.scan(/([^\s:()`"]+):(\d+)/).map { |file, line| [spans.fetch(File.basename(file), []), line.to_i] }
        around = named.filter_map { |near, line| near.select { |span| span.lines.cover?(line) }.min_by { |span| span.lines.size } }
        around = named.filter_map { |near, line| near.select { |span| span.lines.begin <= line }.max_by { |span| span.lines.begin } }.take(1) if around.empty?
        outermost = around.reject do |span|
          around.any? { |other| other.file == span.file && other.lines != span.lines && other.lines.cover?(span.lines) }
        end
        outermost.map(&:made_by).uniq
      end

      # Refuses a test already played of a handle that was then found to share its place.
      def refuse_tests_of_several!
        return unless @flags.keys.any? { |handle| @several.key?(handle) }

        raise Refused, "A nil test of a handle whose place holds one of several cannot be played."
      end

      # A line was built that is right for sure only where every nil test of the game's sprites is
      # played. +refusal+ is what the line is refused with where one is not.
      def note_only_built_with_tests(refusal)
        @only_with_tests ||= refusal
      end

      # Refuses a game that keeps the build's answer to a nil test (HandleTrial) where one of its
      # lines wants them all played. Such an answer is wrong until the sprite is there, and a game
      # that is refused says so where one that plays wrong does not.
      def refuse_without_tests!
        raise @only_with_tests if only_built_with_tests?
      end

      def only_built_with_tests? = !@only_with_tests.nil?

      # Refuses a game whose nil tests the readings of a trial did not finish playing (HandleTrial),
      # naming the first test of the handles that +lines+ make.
      def refuse_unfinished_tests!(lines)
        span = lines.flat_map { |line| @asked_in.fetch(line, []) }.first
        where = "#{span.file}:#{span.lines.begin}: " if span
        raise Refused, "#{where}VBlank cannot build this test of a sprite or a background for nil. The build cannot work " \
                       "out the code behind the test. Keep a true or false of your own. Set it to true on the line that " \
                       "makes the sprite, and test that."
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

      def line_may_not_have_run?(handle) = @beside_nil.key?(handle) && @lines.key?(handle) && !made_on_way_here?(handle)

      def tested?(handle) = @places.tested_handle_line?(@lines.fetch(handle))

      # A line in a container that is still open ran before anything recorded in it now.
      def made_on_way_here?(handle) = @marks.key?(handle) && on_way_here?(@marks[handle])

      def on_way_here?(marks) = marks.any? { |mark| !@builder.recorded_after(mark).nil? }

      def note_places_asked(handle, file, statement)
        return [] unless nameable?(handle)

        name = Choices::APart.new(key: @places.part_key(handle))
        @read_from[handle].map do |site, field|
          held = HeldPlace.new(site: site, handle: name)
          note_asked_in(held, file, statement.location) if statement
          @places_asked[held] = field
          held
        end
      end

      # What a reading that finds tests (#find_tests!) has a test of +handle+ ask, where the build
      # knows nothing yet of one of +lines+, or nil. Nothing writes it.
      def found_flag(handle, *lines)
        return if !@finding || lines.all? { |line| @places.tested_handle_line?(line) || @places.untested_handle_line?(line) }

        @found_flags[handle] ||= nil_flag
      end

      def nil_flag
        kept = @builder.hidden_nil_flag(:__unmade_handle)
        Kinds::OrNil.new(:number, kept, absent: kept)
      end

      def flag(handle)
        @flags[handle] ||= begin
          @places.note_tested_handle_line(@lines.fetch(handle))
          nil_flag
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
    # to it costs no reading.
    #
    # ### How many readings
    #
    # A reading that finds more to know is followed by another, since what the game does behind a
    # test can take many readings to find. A reading that finds nothing new, or that is refused, is
    # counted: READINGS of those at most, however many handles the game has, and as many again
    # where a reading is refused. Where refusals leave no test to play, or no such reading, every
    # test keeps the build's answer. A trial takes MOST_READINGS readings at most in all.
    #
    # A trial that ends with no test left out by a refusal has not finished: the build's answer
    # would be wrong for the tests it never played, so the game is refused
    # (UnmadeHandles#refuse_unfinished_tests!).
    #
    # A test inside the other side of another is met only once that side is walked. So a reading
    # here walks both sides of a test it had not met (UnmadeHandles#find_tests!), and one reading
    # meets them all, however deep one is inside another.
    #
    # ### Where a reading is refused
    #
    # The place that keeps which sprite it holds is the test most often refused, since the game may
    # put it somewhere that takes one sprite and not one of several. Its sprite's line has a byte,
    # which answers the test as well as it can without the place. So a refusal leaves out such
    # places first, the one whose test is innermost round the refused line and then the next, and
    # every line keeps its byte: a test that one place loses changes no answer of another. After
    # them the tests round a refused line are left out. The tests left have READINGS readings more,
    # besides those not used yet, with the last place left out (or all of them, where the readings
    # are spent), or with the first other test. That happens once in a trial, so the readings of the
    # whole trial are never more than twice READINGS.
    #
    # ### The least readings
    #
    # Where nothing is refused, two readings are the least for a game whose tests have a side left
    # out before. The first walks that side and finds the variables only it writes, and only a
    # reading that starts knowing them plays them from the game's first line. The tests cannot be
    # played in the readings that settle the game: a mistake of the author's would be met there with
    # the tests in the way, and what a refused side taught could not be told from what the game
    # itself did.
    HandleTrial = Data.define(:settled, :tested, :reading, :readings_left, :renewed, :readings_taken) do
      def self.of(settled, lines, readings_left = self::READINGS, renewed: false, readings_taken: 1)
        new(settled: settled, tested: lines, reading: reading_of(settled, lines), readings_left: readings_left, renewed: renewed,
            readings_taken: readings_taken)
      end

      def self.reading_of(block, lines)
        block.rebuilt_with(known: block.known | lines.flat_map { |line| UnmadeHandles.known_to_test(line) }).finding_handle_tests
      end

      # The trial after a reading that did not settle: +following+ is what it knows now, and
      # +lines+ the handles whose tests no side walked before asked for. Nil where the trial has no
      # reading left for them.
      def learning(following, lines)
        return if readings_taken >= self.class::MOST_READINGS

        found = finding(lines)
        next_reading = self.class.reading_of(following, lines)
        left = next_reading.starts_as?(reading) ? readings_left - 1 : readings_left
        # A reading that a wrong guess of a room cost (EarlyRooms) is not one of the trial's.
        taken = next_reading.drops_early_rooms_of?(reading) ? readings_taken : readings_taken + 1
        return found.with(reading: next_reading, readings_left: left, readings_taken: taken) if left.positive?

        found.without_places(found.places_of_lines) if found.places_of_lines.any? && !renewed
      end

      # The trial once its reading met the tests of the handles that +lines+ make.
      def finding(lines) = with(tested: tested | lines)

      # The trial after its reading was refused with +error+, without the tests around the lines it
      # names (+handles+, the UnmadeHandles of that reading, says which). Nil where it names none,
      # or no test or reading is left.
      def without_refused(error, handles)
        if places_of_lines.any?
          around = handles.tested_around(error, places_of_lines)
          return without_places(around.empty? || readings_left == 1 ? places_of_lines : around)
        end
        refused = handles.tested_around(error, tested)
        without(refused, renewing: true) if refused.any?
      end

      # The tested places whose handle a line makes.
      def places_of_lines = tested.grep(UnmadeHandles::HeldPlace).select(&:made_by_line?)

      # The trial with +places+ left out: their readings are renewed once no place is left.
      def without_places(places) = without(places, renewing: (places_of_lines - places).empty?)

      private

      # The trial with the tests of +lines+ left out, or nil where no test or reading is left, and
      # OUT_OF_READINGS where the trial has taken all the readings it can. The
      # tests left have READINGS readings more where +renewing+, the first time in a trial.
      def without(lines, renewing:)
        left = tested - lines
        renewing &&= !renewed
        readings = readings_left - 1 + (renewing ? self.class::READINGS : 0)
        return if left.empty? || !readings.positive?
        return self.class::OUT_OF_READINGS if readings_taken >= self.class::MOST_READINGS

        self.class.of(settled.answering_handle_tests(lines), left, readings, renewed: renewed || renewing,
                                                                          readings_taken: readings_taken + 1)
      end
    end
    HandleTrial::READINGS = 3
    HandleTrial::OUT_OF_READINGS = :out_of_readings
    HandleTrial::MOST_READINGS = 32 # Every reading of a trial, those that find more to know too
  end
end
