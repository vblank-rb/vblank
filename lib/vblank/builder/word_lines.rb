# frozen_string_literal: true

module VBlank
  class Builder
    # A line of words or a number on a tiled screen shows what was so on its line, and stays until
    # the code that drew it runs again without drawing it, or its scene ends.
    #
    # The letters are sprites, placed once the pass has ended, so what they read then can have been
    # changed by a later line. So a line that runs writes a record in ordinary variables: a copy of
    # each number it shows, and that it ran. The sprites read the record, and every lowering builds
    # it as it builds any other variable.
    #
    # ### Whose words they are
    #
    # A line belongs to the nearest of the scene it is in and the game loop. That owner's run
    # starts with no line marked as run, and ends by showing the lines that are. A store of the
    # number a variable already holds changes nothing on screen, so a line that runs on every pass
    # leaves its sprites as they were.
    #
    # ### Lines under `every` and `after`
    #
    # The block is a run of its own: it starts and ends as an owner's run does, so its lines show
    # what they drew the last time it ran, and stay until it runs again without drawing them. They
    # come down when a run of the owner no longer reaches the block. So where the block stands
    # under an `if`, the owner notes each time it reaches it, and the sprites read a flag that is
    # set only where the block was reached and the line was drawn.
    #
    # What a block's lines showed belongs with its counter. Where the game puts the counter back,
    # as `start_over` does, the lines show nothing until the block draws them again.
    #
    # An `every` whose length a test picks is built once for each length. Those builds are the one
    # `every` of the game, so the one that ran last shows, and takes down what the others drew.
    #
    # A line that every run reaches has nothing to be marked again. Those of one owner with no
    # wait for a frame between them share one flag, set as the first of them runs: no frame is
    # shown between them, so they can show together.
    #
    # Where a run can wait part way, a line's words show as soon as it has run, and a wait shows
    # what the run has done by then: at a wait, a line is settled if this run has passed it or can
    # no longer reach it, and one it may still reach stands as the last run left it. A line passed
    # by is settled as not drawn, and so is one in the other arm of an `if` the wait is in. (An
    # arm not taken inside a loop that goes round again can still be reached; a line in a loop
    # that waits keeps no record, so no wait has one to settle.)
    #
    # The words of a scene that is left are not shown, and a scene that comes back shows nothing
    # from the time before. Each variable that picks scenes is watched as each of its scenes starts
    # and before the sprites are placed, and where it picks another scene than the last, the words
    # of the one it picks are taken down. Those of the scene left stay in its variables, hidden by
    # the scene's own test, so a frame placed with the number of that scene still shows them, as
    # it shows the scene's other sprites.
    #
    # ### Lines with no record
    #
    # These are built as a sprite declared once, whose words follow the game: the lines that setup
    # runs, a menu's rows, and in a scene a line in a loop that waits for a frame, or under an
    # `every` or `after` that waits or stands inside another. A line in the other arm of an `if`
    # from one of them follows the game too, or the two arms could show together, or neither.
    # In the game loop, a line under such a block is refused.
    module WordLines # :nodoc:
      # A line of words: the sprites it declared (WordSprite), the numbers it shows (WordNumber),
      # the columns and rows it takes from the game (WordPlace), the messages to raise where it
      # keeps no record, and the place in the game's file.
      WordLine = Data.define(:sprites, :numbers, :places, :refusals, :source)

      # A column or a row the game works out, and the variable the line copies it into.
      WordPlace = Data.define(:name, :value)

      # One sprite of a line, and the test of whether its scene is up, or nil for none.
      WordSprite = Data.define(:node, :scene_test)

      # A number a line shows: the read of it, the sprites it sets, how they show it (the form of
      # a tiled number's columns, #column_statement, or :color for a pose that picks a color), and
      # its place in @tiled_numbers, or nil.
      WordNumber = Data.define(:read, :sprites, :form, :tiled_at)

      # One sprite a WordNumber sets: its node, and for a digit's column, the place it shows.
      NumberSprite = Data.define(:node, :place)

      # A line that keeps a record, with the statements that make it: its owner (a scene's routine
      # or the game loop), the body whose runs mark it (+run+: the owner, or an `every` or `after`
      # block in it), the flag those runs write, the flag the sprites read (+shown+, the same one
      # unless the owner has to note reaching the block), +ran+ (nil for a line every run reaches),
      # +reached+ (the variable the owner notes reaching the block in, or nil), +drawn+ (what
      # +shown+ is set to as the owner's run settles it, nil where nothing has to),
      # whether the owner waits part way, and the `if`s the line is under (#arms_around).
      Record = Data.define(:line, :owner, :run, :flag, :shown, :ran, :reached, :drawn, :held, :arms)

      # Where a line that keeps a record stands: its owner, and the `every` or `after` around it,
      # or nil.
      Standing = Data.define(:owner, :timer)

      # What a walk of one owner's run knows: its records by each line's first sprite, the call
      # of each routine one call alone runs, every routine by name, and the wait the run starts or
      # ends with.
      OwnerRun = Data.define(:lines, :builds, :calls, :routines, :own_wait)

      # A line to record: its owner, the body whose runs mark it, the flag it shares where every
      # run reaches it, the `if`s it stands under, and for a block the owner has to note reaching,
      # the variable that notes it (+reached+) and the flags the sprites read, by the block's.
      Placed = Data.define(:line, :owner, :run, :shared, :arms, :reached, :gated)

      # The verbs' own words are the verb's to place (Text#with_text_owned_by), and a scene class's
      # `initialize` is setup, so neither keeps a record.
      private def recording_word_line
        return yield if @word_line || @verb_owns_text || @scene_setup || !Text::TILE_HARDWARE_MODES.include?(@screen_mode)

        begin
          @word_line = WordLine.new(sprites: [], numbers: [], places: [], refusals: [],
                                    source: Messages::AuthorSource.author_source)
          result = yield
          (@word_lines ||= []) << @word_line unless @word_line.sprites.empty?
          result
        ensure
          @word_line = nil
        end
      end

      # Notes a number the line being drawn shows: the read of it, how its columns show it, and
      # its columns, which are the last +count+ sprites declared, front digit first.
      private def note_word_number(read, form, count, tiled_at: nil)
        return unless @word_line

        sprites = @word_line.sprites.last(count).each_with_index.map do |sprite, at|
          NumberSprite.new(node: sprite.node, place: 10**(count - 1 - at))
        end
        @word_line.numbers << WordNumber.new(read: read, sprites: sprites, form: form, tiled_at: tiled_at)
      end

      # A color picked by a test as the line runs is a number the line shows too, kept for the
      # last +count+ sprites.
      private def note_word_color(pose, count)
        return if pose.kind == :int || !@word_line

        sprites = @word_line.sprites.last(count).map { |sprite| NumberSprite.new(node: sprite.node, place: nil) }
        @word_line.numbers << WordNumber.new(read: pose.copy, sprites: sprites, form: :color, tiled_at: nil)
      end

      # The pose of a sprite that shows the column at +place+ of a number of +form+, worked out
      # from +read+, and the test that shows it where a number too short hides it.
      private def word_pose(read, form, place)
        return [read, nil] if form == :color

        reached = Build.binop(:>=, read.copy, Build.int(place)) if form == :bare && place > 1
        pose = %i[spaced spaced_zeros].include?(form) ? hud_digit_pose(read, place, leading_zeros: form == :spaced_zeros) : digit_at(read, place)
        [pose, reached]
      end

      # Run once every body is built and before the passes that read what a sprite reads.
      private def finalize_word_lines
        return unless @word_lines

        in_views = sprite_names_in_views
        calls = single_calls
        built = @word_lines.select do |line|
          line.sprites.all? { |sprite| sprite.node.parent && hud_object?(sprite.node.name) }
        end
        owners = built.to_h do |line|
          viewed = line.sprites.any? { |sprite| in_views.include?(sprite.node.name) }
          [line, (word_line_standing(line.sprites.first.node, calls) unless viewed)]
        end.compare_by_identity
        arms = built.to_h { |line| [line, arms_around(line.sprites.first.node, calls)] }.compare_by_identity
        causes = follow_beside_unrecorded_arms(owners, arms)
        built.each do |line|
          next if owners[line]

          refuse_unrecorded_line!(line, calls, causes)
          refuse_words_under_timer!(line, calls)
        end
        lines = built.filter_map { |line| [line, owners[line]] if owners[line] }
        return if lines.empty?

        records = record_word_lines(lines, arms, calls)
        records.group_by { |record| record.run.object_id }.each_value { |marked| mark_runs(marked) }
        take_down_other_builds(records)
        note_timers_reached(records)
        settle_at_waits(records, calls)
        watch_scenes_left(records)
        clear_words_with_counters(records)
      end

      # The blocks that are the one `every` or `after` of the game +block+ is a build of, itself
      # among them.
      private def builds_of(block) = @timer_builds&.fetch(block, nil) || [block]

      # A run of one build of an `every` is the latest run of the `every`, so as it ends it takes
      # down what the other builds showed, a build with no line of its own too.
      private def take_down_other_builds(records)
        in_blocks = records.reject { |record| record.run.equal?(record.owner) }
        by_block = in_blocks.group_by { |record| record.run.object_id }
        in_blocks.flat_map { |record| builds_of(record.run) }.uniq(&:object_id).each do |build|
          others = builds_of(build).reject { |other| other.equal?(build) }
          flags = others.flat_map { |other| by_block.fetch(other.object_id, []).map(&:flag) }.uniq
          insert_statements(build, build.children.size, flags.map { |flag| Build.set(flag, Build.int(0)) })
        end
      end

      # Wherever a line of the game writes a block's counter, what the block's lines showed is
      # cleared there too.
      private def clear_words_with_counters(records)
        by_counter = records.reject { |record| record.run.equal?(record.owner) }.group_by { |record| record.run.counter }
        return if by_counter.empty?

        @program.walk.select { |node| node.kind == :set && by_counter.key?(node.var) }.each do |write|
          names = by_counter[write.var].flat_map { |record| [record.shown, record.flag, record.ran] }.compact.uniq
          at = write.parent.children.index(write) + 1
          insert_statements(write.parent, at, names.map { |name| Build.set(name, Build.int(0)) })
        end
      end

      # A line in the game loop under an `every` or `after` that cannot keep what it drew would show
      # on every frame, so it is refused. A scene's line there follows the game.
      private def refuse_words_under_timer!(line, calls)
        node = line.sprites.first.node
        under = timer_cannot_keep(node, calls) or return
        return unless in_game_loop?(node, calls)

        where = line.source && "#{Messages::AuthorSource.file_and_line(line.source)}: "
        raise ArgumentError, "#{where}This line is under #{under}. The words cannot keep what they showed there. " \
                             "To fix this, write the line under one `every` or `after` that does not wait for a frame."
      end

      private def in_game_loop?(node, calls)
        while (up = node.parent)
          return true if up.kind == :loop && up.parent.equal?(@program)

          if up.kind == :func
            return false if scene_routine_name?(up.name)

            up = calls[up.name] or return false
          end
          node = up
        end
        false
      end

      # What keeps the `every` or `after` around +node+ from keeping words, in the author's words,
      # or nil where there is none or it can.
      private def timer_cannot_keep(node, calls)
        inner = nil
        while (up = node.parent)
          if Text::TIMER_CONTAINERS.include?(up.kind)
            return "`#{up.kind}` that waits for a frame" if waits_within?(up)
            return "`#{inner.kind}` inside another `#{up.kind}`" if inner

            inner = up
          elsif up.kind == :func
            up = calls[up.name] unless scene_routine_name?(up.name)
            return unless up
          end
          node = up
        end
        nil
      end

      # The first of +lines+, those a walk written out drew, that a later round of the same line
      # of code covers: a letter of one put where a letter of the other is, with another picture
      # there. Nil where each round has a place of its own, as letters that appear one at a time
      # have, or puts the same letters where they were, as a word that grows does. +statements+
      # are the walk's.
      private def covered_word_line(lines, statements)
        lines.group_by(&:source).each_value do |rounds|
          shown = {} # by place, the picture there and the line that put it
          rounds.each do |line|
            word_pictures(line, statements).each do |place, picture|
              before, first = shown[place]
              return first if before && before != picture

              shown[place] = [picture, line]
            end
          end
        end
        nil
      end

      # Each place +line+ puts a letter or a digit, with what it shows there. A number's column
      # shows what no other sprite does, since each round keeps the number it got. One sprite that
      # holds several letters answers for each of them.
      private def word_pictures(line, statements)
        kept = line.places.to_h { |place| [place.name, place.value] }
        numbered = line.numbers.flat_map { |number| number.sprites.map { |sprite| sprite.node.name } }
        line.sprites.flat_map do |sprite|
          node = sprite.node
          letters = node.words ? node.words[1].to_a : [[node.x, node.poses]]
          letters.map do |x, pictures|
            column = x.is_a?(Integer) ? [nil, x] : word_place(x, kept, statements)
            picture = numbered.include?(node.name) ? node.name : [pictures, node.pose.to_h]
            [[column, word_place(node.y, kept, statements)], picture]
          end
        end
      end

      # A column or a row as two that can be compared: the number the game works out that it
      # starts at, nil for none, and how far from there. A start that the walk changes is another
      # place in each round, so it is like no other.
      private def word_place(node, kept, statements)
        return [nil, node.value] if node.kind == :int
        return word_place(kept[node.name], kept, statements) if node.kind == :var_ref && kept[node.name]

        if node.kind == :binop && node.op == :+ && node.rhs.kind == :int
          start, from = word_place(node.lhs, kept, statements)
          return [start, from + node.rhs.value]
        end
        moves = statements.any? { |statement| written_in_loop?(node.variables_read, statement) }
        [moves ? Object.new : node.to_h, 0]
      end

      # A line that keeps no record cannot take a number or a place from the game as it runs.
      private def refuse_unrecorded_line!(line, calls, causes)
        return if line.refusals.empty?

        where = line.source && "#{Messages::AuthorSource.file_and_line(line.source)}: "
        raise ArgumentError, "#{where}#{why_line_follows(line, calls, causes)}#{line.refusals.first}"
      end

      # Why the words of +line+ follow the game, where something it is under makes them: its own
      # place, or that of the line in the other arm of an `if` that started it.
      private def why_line_follows(line, calls, causes)
        under = verb_line_follows_under(line.sprites.first.node, calls)
        return "This line is under #{under}. A line there follows the game, so it keeps nothing from the line. " if under

        cause = causes[line] or return
        cause = causes[cause] while causes[cause]
        under = verb_line_follows_under(cause.sprites.first.node, calls) or return
        "This line is in an `if`, and the other arm has a line under #{under}. A line there follows the game, " \
          "so both arms do, and this line keeps nothing from the line. "
      end

      # What a line whose words follow the game is under, in the author's words, or nil.
      private def verb_line_follows_under(node, calls)
        timer = timer_cannot_keep(node, calls)
        return timer if timer

        while (up = node.parent)
          case up.kind
          when :repeat then return "a loop that waits for a frame" if waits_within?(up)
          when :func then up = calls[up.name] unless scene_routine_name?(up.name)
          end
          return unless up

          node = up
        end
      end

      # The `if`s +node+ stands under, each with the arm it is in, out through the routines one call
      # runs to the body that runs it.
      private def arms_around(node, calls)
        arms = []
        while (up = node.parent)
          case up.kind
          when :if then arms << [up, :then]
          when :else
            arms << [up.parent, :else]
            up = up.parent
          when :func
            up = calls[up.name] unless scene_routine_name?(up.name)
            break arms unless up
          end
          node = up
        end
        arms
      end

      # A line in the other arm of an `if` from one that keeps no record keeps none either: one
      # would show what was so on its line, the other what is so after the pass. Returns, for each
      # line that lost its record so, the line that made it.
      private def follow_beside_unrecorded_arms(owners, arms)
        causes = {}.compare_by_identity
        tests = arms.values.flat_map { |around| around.map(&:first) }.uniq(&:object_id)
        loop do
          changed = tests.count do |test|
            sides = lines_by_arm(owners.keys, arms, test)
            cause = unrecorded_beside_recorded(sides, owners) or next false

            sides.values.flatten(1).each do |line|
              next unless owners[line]

              causes[line] = cause
              owners[line] = nil
            end
          end
          break causes if changed.zero?
        end
      end

      private def lines_by_arm(lines, arms, test)
        lines.each_with_object({}) do |line, sides|
          _, side = arms[line].find { |node, _| node.equal?(test) }
          (sides[side] ||= []) << line if side
        end
      end

      # A line with no record in one arm of +sides+, where the other arm has a line with one.
      private def unrecorded_beside_recorded(sides, owners)
        [%i[then else], %i[else then]].each do |one, other|
          unrecorded = sides.fetch(one, []).find { |line| !owners[line] }
          return unrecorded if unrecorded && sides.fetch(other, []).any? { |line| owners[line] }
        end
        nil
      end

      private def record_word_lines(lines, arms, calls)
        waits = {}.compare_by_identity # by owner, whether its run can wait for a frame part way
        lines.each { |_, at| waits[at.owner] = run_waits_part_way?(at.owner) unless waits.key?(at.owner) }
        runs = lines.map { |line, at| [line, at.timer || at.owner] }
        held = lines.to_h { |_, at| [at.timer || at.owner, !at.timer && waits[at.owner]] }.compare_by_identity
        # Each line has a number of its own, which the names of its variables hold.
        numbers = lines.to_h { |line, _| [line, @words_numbered = @words_numbered.to_i + 1] }.compare_by_identity
        shared = shared_flags(runs, held, calls, numbers)
        reached = {}.compare_by_identity # by `every` or `after`, the variable its owner notes it in
        gated = {}                       # by a block's flag, the one the sprites read
        lines.map do |line, standing|
          timer = standing.timer
          builds = builds_of(timer) if timer
          if timer && builds.none? { |build| every_run_reaches_timer?(build, standing.owner, calls) }
            noted = (reached[builds.first] ||= declare_word_variable(:reached, numbers[line]))
          end
          placed = Placed.new(line: line, owner: standing.owner, run: timer || standing.owner, shared: shared[line],
                              arms: arms[line], reached: noted, gated: gated)
          record_word_line(placed, numbers[line], waits: waits[standing.owner])
        end
      end

      # Does every run of +owner+ reach the block +timer+: no `if` or loop between them?
      private def every_run_reaches_timer?(timer, owner, calls)
        at = timer.parent
        at = calls[at.name]&.parent while at && at.kind == :func && !at.equal?(owner)
        at.equal?(owner)
      end

      # The flag of each line that every run of its owner reaches, by line: one for all of an
      # owner's with no wait between them. Each is [its variable, whether this line sets it].
      # Here an owner is the body whose runs mark the line, an `every` or `after` block being one.
      private def shared_flags(lines, waits, calls, numbers)
        segments = {}.compare_by_identity # by owner, the waits run before each of its sprites
        made = {}
        flags = {}.compare_by_identity
        lines.each do |line, owner|
          next unless every_run_reaches?(line, owner, calls)

          segments[owner] ||= waits_before_sprites(owner, calls)
          key = [owner.object_id, segments[owner][line.sprites.first.node]]
          sets = !made.key?(key)
          made[key] ||= declare_word_variable(waits[owner] ? :held : :shown, numbers[line])
          flags[line] = [made[key], sets]
        end
        flags
      end

      # How many statements that can wait for a frame a run of +owner+ passes before each sprite
      # it reaches with no test.
      private def waits_before_sprites(owner, calls)
        counts = {}.compare_by_identity
        passed = 0
        walk = lambda do |statements|
          statements.each do |statement|
            routine = calls[statement.target]&.equal?(statement) && routines_by_name[statement.target] if statement.kind == :call
            if routine then walk.call(routine.children)
            elsif statement.kind == :object then counts[statement] = passed
            elsif statement.kind == :wait_vblank || waits_within?(statement) then passed += 1
            end
          end
        end
        walk.call(owner.children)
        counts
      end

      # Puts before each wait of an owner's run the settling of the lines that run has passed or
      # can no longer reach. A line that every run reaches needs none: it stands until it runs
      # again.
      private def settle_at_waits(records, calls)
        held = records.select { |record| record.held && record.drawn }
        return if held.empty?

        routines = routines_by_name
        held.group_by { |record| record.owner.object_id }.each_value do |owned|
          owner = owned.first.owner
          lines = owned.to_h { |record| [record.line.sprites.first.node, record] }.compare_by_identity
          run = OwnerRun.new(lines: lines, builds: records_by_build(owned), calls: calls, routines: routines,
                             own_wait: own_wait(owner))
          settle_statements(owner.children, [], run)
        end
      end

      # By `every` or `after`, the records of all its builds: a wait after it has passed them all.
      private def records_by_build(records)
        records.reject { |record| record.run.equal?(record.owner) }.each_with_object({}.compare_by_identity) do |record, by_build|
          builds_of(record.run).each { |build| (by_build[build] ||= []) << record }
        end
      end

      # Goes through +statements+ in the order written. +settled+ holds the records a wait here
      # settles, those passed and those of arms not taken on the way in, and grows as it goes.
      private def settle_statements(statements, settled, run)
        statements.to_a.dup.each do |statement|
          settle_statement(statement, settled, run)
          settled.concat(records_under(statement, run))
        end
      end

      private def settle_statement(statement, settled, run)
        case statement.kind
        when :wait_vblank then insert_settling(statement, settled) unless statement.equal?(run.own_wait)
        when :if then settle_arms(statement, settled, run)
        when :every, :after then settle_statements(statement.children, settled.dup, run)
        else
          routine = run.routines[statement.target] if statement.kind == :call && run.calls[statement.target]&.equal?(statement)
          return settle_statements(routine.children, settled.dup, run) if routine

          # A loop that waits, or a call of a routine that other calls run too: none of the lines
          # inside keeps a record, so settling before it is settling at its waits.
          insert_settling(statement, settled) if waits_within?(statement)
        end
      end

      # A wait in the first arm cannot reach the lines of the other; a wait in the other has
      # passed those of the first.
      private def settle_arms(test, settled, run)
        other = test.else ? records_under(test.else, run) : []
        first = test.children.flat_map { |statement| records_under(statement, run) }
        settle_statements(test.children, settled + other, run)
        settle_statements(test.else.children, settled + first, run) if test.else
      end

      private def records_under(statement, run)
        statement.each.flat_map do |node|
          next records_under(run.routines[node.target], run) if node.kind == :call && run.calls[node.target]&.equal?(node) && run.routines[node.target]

          run.lines.fetch(node, nil) || run.builds.fetch(node, [])
        end
      end

      private def insert_settling(statement, settled)
        settled.uniq(&:shown).each { |record| insert_before(statement, Build.set(record.shown, record.drawn.copy)) }
      end

      private def every_run_reaches?(line, owner, calls)
        line.sprites.all? do |sprite|
          at = sprite.node.parent
          at = calls[at.name]&.parent while at && at.kind == :func && !at.equal?(owner)
          at.equal?(owner)
        end
      end

      # The call of each routine that one call alone runs, by the routine's name. A method's words
      # are built where it is called, so they belong to whoever calls it.
      private def single_calls
        named = @program.walk.flat_map { |node| IR::Reach.routines_named([node]).map { |name| [name, node] } }
        named.group_by(&:first).filter_map do |name, uses|
          [name, uses.first.last] if uses.size == 1 && uses.first.last.kind == :call
        end.to_h
      end

      # Where +node+'s line stands: the body whose runs it belongs to, a scene's routine or the
      # game loop, and the one `every` or `after` around it in that body. Nil where a line has no
      # such body, as in setup, or stands under something that runs it some passes and not others
      # and cannot keep it.
      private def word_line_standing(node, calls)
        timer = nil
        at = node.parent
        while at
          case at.kind
          when :if, :else then nil
          when :every, :after
            return if timer || waits_within?(at)

            timer = at
          when :repeat then return if waits_within?(at)
          when :func
            return Standing.new(owner: at, timer: timer) if scene_routine_name?(at.name)

            at = calls[at.name] or return
          when :loop
            return Standing.new(owner: at, timer: timer) if at.parent.equal?(@program)
            return if waits_within?(at)
          else return
          end
          at = at.parent
        end
      end

      private def waits_within?(node)
        each_statement_run_by(node, routines_by_name, {}).any? { |statement| statement.kind == :wait_vblank }
      end

      private def routines_by_name = IR::Guardrails::FrameReach.index_funcs(@program)

      # Every statement +node+ can run: those under it, and those of the routines it calls.
      private def each_statement_run_by(node, funcs, seen)
        under = node.each.to_a
        under + under.flat_map(&:callees).flat_map do |name|
          next [] if seen[name] || !funcs[name]

          seen[name] = true
          each_statement_run_by(funcs[name], funcs, seen)
        end
      end

      # The wait a game loop ends or starts each run with, or nil.
      private def own_wait(owner)
        owner.children.find { |child| child.kind == :wait_vblank } if owner.kind == :loop
      end

      # Can a run of +owner+ wait for a frame part way: anywhere but at a game loop's own wait?
      private def run_waits_part_way?(owner)
        own = own_wait(owner)
        each_statement_run_by(owner, routines_by_name, {}).any? { |node| node.kind == :wait_vblank && !node.equal?(own) }
      end

      # Puts +line+'s record before its first sprite and makes its sprites read it.
      private def record_word_line(placed, id, waits:)
        line = placed.line
        # Where a run can wait part way the sprites are placed there too, so words that have run
        # show at once, and the sprite count takes two arms as one only where the arms take each
        # other's words down (IR::ShownTogether). An `every` or `after` block waits nowhere.
        timer = !placed.run.equal?(placed.owner)
        at_once = waits && !timer
        flag, sets = placed.shared
        flag ||= declare_word_variable(at_once ? :held : :shown, id)
        ran = declare_word_variable(:ran, id) unless placed.shared
        copies = line.numbers.map.with_index { |number, at| copy_word_number(number, "#{id}_#{at + 1}") }

        statements = line.places.map { |place| Build.set(place.name, place.value.copy) }
        statements.concat(copies.map { |number, name| Build.set(name, number.read.copy) })
        statements << Build.set(ran, Build.int(1)) if ran
        statements << Build.set(flag, Build.int(1)) if sets || (at_once && ran)
        first = line.sprites.first.node
        insert_statements(first.parent, first.parent.children.index(first), statements)

        shown = placed.reached ? (placed.gated[flag] ||= declare_word_variable(waits ? :gated_held : :gated, id)) : flag
        read_copies_in_sprites(line, shown, copies)
        drawn = if placed.reached then Build.binop(:&, Build.var_ref(placed.reached), Build.var_ref(flag))
                elsif !timer && ran then Build.var_ref(ran)
                end
        Record.new(line: line, owner: placed.owner, run: placed.run, flag: flag, shown: shown, ran: ran,
                   reached: placed.reached, drawn: drawn, held: waits, arms: placed.arms)
      end

      private def copy_word_number(number, id)
        [number, declare_word_variable(:copy, id)]
      end

      private def read_copies_in_sprites(line, shown, copies)
        tests = {}.compare_by_identity
        copies.each do |number, copy|
          number.sprites.each do |sprite|
            pose, test = word_pose(Build.var_ref(copy), number.form, sprite.place)
            sprite.node.pose = pose
            tests[sprite.node] = test if test
          end
          next unless number.tiled_at

          @tiled_numbers[number.tiled_at] = @tiled_numbers[number.tiled_at].with(read: Build.var_ref(copy))
        end
        line.sprites.each do |sprite|
          factors = [Build.var_ref(shown), sprite.scene_test&.copy, tests[sprite.node]].compact
          sprite.node.active = factors.reduce { |product, factor| Build.binop(:*, product, factor) }
        end
      end

      # The starts and ends of the runs of one body: none of its lines has run as it starts, and it
      # ends by showing those that have. A line that every run reaches needs neither.
      private def mark_runs(records)
        marked = records.select(&:ran)
        return if marked.empty?

        body = marked.first.run
        insert_statements(body, run_start(body), marked.map { |record| Build.set(record.ran, Build.int(0)) })
        insert_statements(body, run_end(body), marked.map { |record| Build.set(record.flag, Build.var_ref(record.ran)) })
      end

      # Where a block stands under an `if`, its owner's run starts with the block not reached,
      # notes it where the block stands, and ends by showing its lines only where it was.
      private def note_timers_reached(records)
        records.select(&:reached).group_by(&:reached).each do |reached, under|
          owner = under.first.owner
          builds_of(under.first.run).each do |build|
            build.parent.insert_child(build.parent.children.index(build), Build.set(reached, Build.int(1)))
          end
          insert_statements(owner, run_start(owner), [Build.set(reached, Build.int(0))])
          insert_statements(owner, run_end(owner), under.uniq(&:shown).map { |record| Build.set(record.shown, record.drawn.copy) })
        end
      end

      # Where a run of +owner+ starts: after the game loop's wait and the writes that follow it.
      private def run_start(owner)
        return 0 unless owner.kind == :loop

        wait = owner.children.index { |child| child.kind == :wait_vblank } or return 0
        wait + 1 + owner.children.drop(wait + 1).take_while { |child| IR::Frames.placed_at_boundary?(child) }.size
      end

      # Where a run of +owner+ ends: before the wait a game loop ends its pass with, if it has one.
      private def run_end(owner)
        children = owner.children
        return children.size unless owner.kind == :loop

        last = children.rindex { |child| child.kind == :wait_vblank }
        return children.size unless last&.positive? && children.drop(last + 1).all? { |child| IR::Frames.placed_at_boundary?(child) }

        last
      end

      private def insert_statements(container, at, statements)
        statements.each_with_index { |statement, offset| container.insert_child(at + offset, statement) }
      end

      # Where a variable picks scenes that keep words, one routine takes down the words of a scene
      # as the variable comes to pick it: run as each of its scenes starts, so another scene that
      # runs for one pass is seen, and before each frame's sprites are placed, so a pass that runs
      # no scene is seen too. A routine is drawn for one screen, so a scene of a painted screen has
      # the same lines written out instead.
      private def watch_scenes_left(records)
        in_scenes = records.select { |record| record.owner.kind == :func && @scene_gates[record.owner.name] }
        return if in_scenes.empty?

        funcs = @program.walk.select { |node| node.kind == :func }.to_h { |func| [func.name, func] }
        modes = IR::Modes.resolve(@program)
        in_scenes.group_by { |record| @scene_gates.fetch(record.owner.name).first }.each_with_index do |(variable, owned), at|
          scenes = @scene_gates.select { |name, (picks, _)| picks == variable && funcs[name] }
          routine = build_scene_watch(variable, scenes, owned, at + 1)
          sites = scenes.keys.map { |name| [modes.mode_of(name), ->(lines) { lines.reverse_each { |line| funcs.fetch(name).insert_child(0, line) } }] }
          sites += @present_nodes.map { |present| [modes.mode_at(present), ->(lines) { lines.each { |line| insert_before(present, line) } }] }
          insert_scene_watch(routine, sites)
        end
      end

      # Runs the watch +routine+ at each of +sites+, each the screen it is on and how lines go in
      # there.
      private def insert_scene_watch(routine, sites)
        sites.each do |mode, insert|
          lines = mode == IR::Modes::TILED ? [Build.call(routine)] : @program.walk.find { |node| node.kind == :func && node.name == routine }.children.map(&:copy)
          insert.call(lines)
        end
      end

      # The routine that, once +variable+ picks another scene than the one it picked before, takes
      # down the words of the scene it picks now. +scenes+ are those it picks between, each name to
      # its gate.
      private def build_scene_watch(variable, scenes, records, id)
        held = declare_word_variable(:scene_held, id)
        picked = declare_word_variable(:scene_picked, id) if scenes.any? { |_, (_, values)| values.size > 1 }
        routine = Messages::MadeNames.make(:words_scene_check, number: id)
        kept = records.group_by { |record| record.owner.name }
        @functions[routine] = proc {}
        push_container(Build.func(routine)) do
          now = picked ? record_picked_scene(picked, scenes.values) : variable
          clears = kept.map do |scene, owned|
            names = owned.flat_map { |record| [record.shown, record.flag, record.ran] }.compact.uniq
            Build.if_(scene_up(scenes.fetch(scene)), *names.map { |name| Build.set(name, Build.int(0)) })
          end
          record(Build.if_(Build.binop(:!=, Build.var_ref(now), Build.var_ref(held)),
                           *clears, Build.set(held, Build.var_ref(now))))
        end
        routine
      end

      # Puts in +picked+ which of +gates+' scenes is up, from 1, or 0 for none, and returns it. A
      # scene that more than one number picks is not left as the number goes from one to another.
      private def record_picked_scene(picked, gates)
        record(Build.set(picked, Build.int(0)))
        gates.each.with_index(1) { |gate, number| record(Build.if_(scene_up(gate), Build.set(picked, Build.int(number)))) }
        picked
      end

      private def declare_word_variable(part, id)
        name = Messages::MadeNames.make(:words_part, part: part, number: id)
        raise IR::InvariantError, "two lines of words were given #{name}" unless (@word_variables ||= Set.new).add?(name)

        ensure_var(name)
        at_boot(Build.set(name, Build.int(0)))
        name
      end
    end
  end
end
