# frozen_string_literal: true

# Plain Ruby game code held to Ruby's own answers. A case is a block of game code: names set
# above `game_loop`, and the loop's body. It is run twice: once as plain Ruby, nothing rewritten,
# the body called once for each pass with no button down (RubyAnswers::Stage), and once as a game
# on the run's own player (`game_player`), for as many passes. The names the case reads are
# compared as each pass ends, so a wrong answer that a later pass writes over is seen. A difference
# fails naming the case, the first pass that differs and each name.
#
# A name holding a number is read as the game's number; one holding an Array of numbers as the
# list of that name, and one holding an Array of Structs as the pool of that name, each thing as
# its fields, in no order (Ruby's order is asked for by a case that reads it into a number).
#
# Each case is played on the front ends +on:+ names: `:rewritten`, today's source rewrite and the
# default, and `:compiled`, the plain Ruby compiler (VBlank::RubyCompiler). A case both answer
# plays on BOTH, and one only the compiler builds plays on COMPILER; a difference between the two
# is the compiler's bug or the rewrite's, and Ruby says which.
#
# Included by test/all/vblank/dsl/test_plain_ruby_answers.rb, which holds the cases.
module RubyAnswers
  # A count of the times a game is built, which the game's setup adds to (`builds << :built`). A build puts back what a
  # game keeps outside it before it runs setup again (RubyCompiler::OutsideState): a local around the game's block, an
  # Array it holds, and an object's own variables among them, so a count kept in any of those would read one build. The
  # count is kept in the Ractor's own storage, which a build does not look at.
  class Builds
    def initialize = clear
    def count = Ractor.current[key]
    def clear = Ractor.current[key] = 0

    def <<(_built)
      Ractor.current[key] += 1
      self
    end

    private def key = :"ruby_answers_builds_#{object_id}"
  end

  # The front ends a case can be played on.
  REWRITE = %i[rewritten].freeze
  COMPILER = %i[compiled].freeze
  BOTH = %i[rewritten compiled].freeze

  # The game's verbs a case may use, as plain Ruby has them with nothing on screen and no button
  # down: a button is never pressed, drawing does nothing, `var` answers its start, and `func` and `call` keep and run a
  # block, and `in_scene` runs its block. `game_loop` keeps its body, run once for each pass when the case's block is done, and
  # where it was written, which is where the names a case reads are found.
  class Stage
    # Runs the block as each pass ends, where it is given one.
    def initialize(passes, &at_pass_end)
      @passes = passes
      @at_pass_end = at_pass_end
      @funcs = {}
    end

    # Keeps the loop's body, played once the case's block has run (#play): a `func` or a `scene` declared below the
    # loop is there to call, and a game may write nothing else below it.
    def game_loop(&body) = @body = body

    def play
      @passes.times do
        @body.call
        @at_pass_end&.call(self)
      end
    end

    # What +name+ holds now.
    def read(name) = @body.binding.local_variable_get(name)

    def pressed(*) = false
    def held(*) = false
    def screen(*, **) = nil
    def clear_screen(*) = nil
    # What a game that draws sprites sets up, which plain Ruby has no picture for.
    def layers(*) = nil
    def image(*, **) = nil
    def layer(*) = yield
    def sprite(*, **) = nil
    def draw_rect_at(*) = nil
    def draw_number(*, **) = nil
    def draw_text(*, **) = nil
    def var(_name, start, **) = start
    # A table read inside its ends answers as a frozen Array of its numbers does.
    def table(_name, items, **) = items.dup.freeze
    def func(name, &body) = @funcs[name] = body
    def scene(name, *given, **settings, &body)
      return @funcs[name] = body unless name.is_a?(Class)

      # A scene class, made as Ruby makes it: the game calls its `update`. What its numbers were as `initialize` left
      # them is kept for `start_over`.
      made = name.new_in_game(self, *given, **settings)
      # Saving whatever the scene holds, which `start_over` puts back: the point is to reach every instance variable.
      # So are the instance variables of every object the scene's `initialize` made, which the game did not hand it.
      handed = objects_reached(given + settings.values)
      starts = (@scene_starts ||= {}.compare_by_identity)
      objects_reached([made]).each do |object|
        next if handed.any? { |each| each.equal?(object) }

        starts[object] = object.instance_variables.to_h { |each| [each, object.instance_variable_get(each)] } # rubocop:disable VBlank/ReachAround -- saving whatever the scene holds
      end
      (@scene_owned ||= {}.compare_by_identity)[made] = starts.keys.select { |object| objects_reached([made]).any? { |each| each.equal?(object) } }
      (@part_scenes ||= Hash.new { |parts, part| parts[part] = [] })[@part_open] << made if @part_open
      made
    end

    # VBlank's `part` line: the scenes made from here on are in the part.
    def part(name) = @part_open = name

    # VBlank's `start_over` of a scene object, or of a part, which puts back the scenes made in it: each scene's
    # instance variables back as its `initialize` left them.
    def start_over(*names)
      scenes = names.flat_map { |name| name.is_a?(Symbol) ? @part_scenes.fetch(name) : [name] }
      scenes.each do |scene|
        # Putting back whatever the scene and the objects it made held, as saved above.
        @scene_owned.fetch(scene).each do |object|
          @scene_starts.fetch(object).each { |name, value| object.instance_variable_set(name, value) } # rubocop:disable VBlank/ReachAround -- putting back whatever the scene held
        end
      end
    end

    # Every object of the game's own that +roots+ reach through instance variables and Arrays, each once.
    private def objects_reached(roots)
      found = []
      queue = roots.dup
      until queue.empty?
        object = queue.shift
        next if found.any? { |each| each.equal?(object) }

        case object
        when Array then queue.concat(object)
        when Numeric, Symbol, String, NilClass, TrueClass, FalseClass, Module, Proc, Range, Hash then nil
        else
          found << object
          queue.concat(object.instance_variables.map { |each| object.instance_variable_get(each) }) # rubocop:disable VBlank/ReachAround -- following whatever the scene holds
        end
      end
      found
    end

    def in_scene(_name) = yield
    def call(name) = @funcs.fetch(name).call
    def repeat(count) = count.times { |at| yield at }

    # VBlank's `every` and `after`, a pass being one frame: each line counts the passes that reach
    # it, `every` running its block each time the count reaches +frames+ (and taking it off), and
    # `after` once, when it first does.
    def every(frames, &)
      counts = (@every ||= Hash.new(0))
      site = Proc.new(&).source_location
      counts[site] += 1
      return unless counts[site] >= frames

      counts[site] -= frames
      yield
    end

    def after(frames, &)
      counts = (@after ||= Hash.new(0))
      site = Proc.new(&).source_location
      return unless counts[site] < frames

      counts[site] += 1
      yield if counts[site] >= frames
    end

    # Ruby's meaning of the compiler's `once`: the block's answer kept by where it is written, its
    # line and column, so two onces on one line are two, and by the `self` it is written in (a
    # part's method calls `game.once`), nil kept too.
    def once(&block)
      made = (@once ||= {})
      site = [*block.source_location, VBlank::RubyCompiler::Source.block_start_column(block), block.binding.receiver.__id__]
      made.fetch(site) { made[site] = yield }
    end
  end

  # The case named +name+ answers as Ruby does as each of +passes+ passes ends, for each of +reads+, on
  # each front end +on+ names.
  private def agrees(name, reads:, passes: 2, on: REWRITE, rooms: {}, &game)
    ruby = ruby_answers_by_pass(passes, reads, &game)
    start = ruby_answers(0, reads, &game)
    on.each do |front_end|
      differences = differences_by_pass(built_program(front_end, rooms: rooms, &game), ruby, start)
      assert_empty differences, "#{name}: the game built #{front_end} does not answer as Ruby does"
    end
  end

  # What +program+ answers otherwise than +ruby+, a Hash of answers for each pass, in words, as the first pass that
  # differs ends. +start+ are Ruby's answers before any pass.
  private def differences_by_pass(program, ruby, start)
    player = game_player
    found = []
    ended = -1 # the game waits for a vblank before each pass, the first too
    player.each_vblank do
      found = differences(player, ruby[ended], start, ended) if found.empty? && ended >= 0
      ended += 1
    end
    player.run(program, frames: ruby.size)
    found.empty? ? differences(player, ruby.last, start, ruby.size - 1) : found
  end

  private def differences(player, answers, start, at)
    answers.filter_map do |read, answer|
      got = game_answer(player, read, answer) { start.fetch(read) }
      "#{read} after pass #{at + 1}: Ruby #{answer.inspect}, the game #{got.inspect}" unless got == comparable(answer)
    end
  end

  # The case named +name+ is a known gap, written in +gap+ (what the open work on it is called):
  # today the game answers otherwise than Ruby, or stops. When it answers as Ruby does, the case
  # fails saying so, and it moves to #agrees.
  private def known_gap(name, gap:, reads:, passes: 2, on: :rewritten, &game)
    ruby = ruby_answers(passes, reads, &game)
    agree = begin
      played = played_game(passes, on, &game)
      reads.all? { |read| game_answer(played, read, ruby.fetch(read)) == comparable(ruby.fetch(read)) }
    rescue StandardError
      false
    end
    refute agree, "#{name}: the game now answers as Ruby does, so \"#{gap}\" is done for it. Make it an `agrees` case."
  end

  # The case named +name+ is refused while it builds, with a friendly error holding +phrase+,
  # never a raw Ruby error, and in words that name no verb plain Ruby never writes.
  private def refused(name, phrase, on: :rewritten, &game)
    error = assert_raises(StandardError, "#{name}: built #{on}, and it must be refused") { built_program(on, &game) }
    refute RAW_ERRORS.any? { |raw| error.is_a?(raw) }, "#{name}: stopped with a raw Ruby error: #{error.class}: #{error.message}"
    assert_match phrase, error.message, "#{name}: refused in other words"
    refute_match INTERNAL_VERBS, error.message, "#{name}: refused in words that name a verb plain Ruby never writes"
  end

  # The verbs plain Ruby is turned into, which its refusals never name.
  INTERNAL_VERBS = /\b(?:list|pool) :/

  # The case named +name+ builds, and stops the game as it plays with words holding +phrase+:
  # what Ruby would do there, the console cannot (an Array grown past its room).
  private def stops(name, phrase, passes: 2, on: REWRITE, rooms: {}, &game)
    on.each do |front_end|
      error = assert_raises(VBlank::IR::ProgramError, "#{name}: built #{front_end}, it played on, and it must stop") do
        played_game(passes, front_end, rooms: rooms, &game)
      end
      assert_match phrase, error.message, "#{name}: stopped in other words, built #{front_end}"
    end
  end

  # Errors Ruby raises by itself, which a friendly refusal never is.
  RAW_ERRORS = [NoMethodError, NameError, TypeError, ZeroDivisionError, FrozenError, KeyError, LocalJumpError].freeze

  # Ruby's answers for +reads+ after +passes+ passes, once the last has ended.
  private def ruby_answers(passes, reads, &game)
    stage = run_as_ruby(Stage.new(passes), &game)
    reads.to_h { |read| [read, as_it_is_now(stage.read(read))] }
  end

  # The same as each pass ends.
  private def ruby_answers_by_pass(passes, reads, &game)
    [].tap do |answers|
      run_as_ruby(Stage.new(passes) { |stage| answers << reads.to_h { |read| [read, as_it_is_now(stage.read(read))] } }, &game)
    end
  end

  private def run_as_ruby(stage, &game)
    # Plain Ruby, with no game being built: a builder an earlier test made by hand on this thread
    # would take the parts' instance variables for game code's, and a part's Array is Ruby's. VBlank's
    # `capacity:` and other settings of `Array.new` are taken off as a build takes them off: plain Ruby grows
    # an Array, and the setting only says how much room the console sets aside.
    VBlank::RubyCompiler::ArraySettings.keeping({}) do
      # Alone, as a build on the compiler is: setup may change what a game keeps outside it, which a build puts back.
      VBlank::RubyCompiler.building_alone do
        VBlank::Builder::Session.running_as_plain_ruby do
          stage.instance_eval(&game)
          stage.play
        end
      end
    end
    stage
  end

  # Built as a game is built (Cartridge::EvaluatedGame), which may build it again where game code
  # read an instance variable before changing it, and asked every check a build asks (EvaluatedGame#checks):
  # a case a test player plays and a real game file's build stops on would otherwise pass.
  private def built_program(front_end = :rewritten, rooms: {}, &game)
    evaluated = VBlank::Cartridge::EvaluatedGame.new(game_block_for(front_end, game, rooms: rooms))
    program = evaluated.program
    errors = VBlank::IR::ProgramChecks.findings_for!(program, checks: evaluated.checks).errors
    raise VBlank::BuildError, errors.map(&:message).join("\n") unless errors.empty?

    program
  end

  # The game played for +passes+ passes: the interpreter starts its first pass in the first frame.
  private def played_game(passes, front_end = :rewritten, rooms: {}, &game)
    game_player.run(built_program(front_end, rooms: rooms, &game), frames: passes)
  end

  # The parts the cases use (test/ruby_answers_parts.rb), which sit outside the folder of the file
  # that holds the cases, and so are named to the compiler's constant rule.
  private def answer_parts = Object.constants.grep(/\AAnswer/).map(&:to_s)

  # The block +front_end+ builds +game+ from: the rewrite's, unchecked, or the compiler's, given
  # +rooms+ (RubyCompiler::Settings).
  private def game_block_for(front_end, game, rooms: {})
    case front_end
    when :rewritten then VBlank::DSL::PlainRuby.rewrite(game, checked: false)
    when :compiled then VBlank::RubyCompiler.game_block(game, VBlank::RubyCompiler::Settings.new(allow: answer_parts, rooms: rooms))
    else raise ArgumentError, "no front end #{front_end.inspect}: :rewritten or :compiled"
    end
  end

  # What +player+ holds for the name +read+, whose Ruby answer is +ruby+. A number the game has no
  # variable for is one per-frame code never writes, which the compiler leaves as setup left it
  # (the block gives that, the case's names after no pass).
  private def game_answer(player, read, ruby)
    case ruby
    when Array
      return player.list(read) unless ruby.first.is_a?(Struct)

      fields = ruby.first.members.map { |field| player.pool(read, field) }
      fields.transpose.reject { |thing| thing.first.nil? }.sort
    else
      return yield if block_given? && player.respond_to?(:var?) && !player.var?(read)

      player[read]
    end
  end

  # +answer+, kept whatever a later pass changes in it.
  private def as_it_is_now(answer)
    answer.is_a?(Array) ? answer.map { |item| item.is_a?(Struct) ? item.dup : item } : answer
  end

  # A Ruby answer as the game's is compared with it: an Array of Structs as each thing's fields, sorted.
  private def comparable(answer)
    return answer.map(&:to_a).sort if answer.is_a?(Array) && answer.first.is_a?(Struct)

    answer
  end
end
