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
# Each case is played on the plain Ruby compiler (VBlank::RubyCompiler), which `on: COMPILER` names.
#
# Included by test/all/vblank/dsl/test_plain_ruby_answers.rb, which holds the cases.
require "object_array_reading"
require "kept_names_agreement"

# These tests are about the words a refusal prints for a call the compiler would otherwise keep
# (VBlank::RubyCompiler.keeping_calls?), so they build with that off.
module KeptCallsOff
  def setup
    Ractor.current[:ruby_compiler_keeping_calls] = false
    super
  end

  def teardown
    Ractor.current[:ruby_compiler_keeping_calls] = nil
    super
  end
end

module RubyAnswers
  include ObjectArrayReading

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
  COMPILER = %i[compiled].freeze

  # The verbs' own `overlaps?` in plain Ruby: two rectangles whose edges touch or cross.
  module PlacedEdges
    def overlaps?(other) = left <= other.right && other.left <= right && top <= other.bottom && other.top <= bottom
  end

  # The game's verbs a case may use, as plain Ruby has them with nothing on screen and no button
  # down: a button is never pressed, drawing does nothing, `var` answers its start, and `func` and `call` keep and run a
  # block. `game_loop` keeps its body, run once for each pass when the case's block is done, and
  # where it was written, which is where the names a case reads are found.
  class Stage
    # Runs the block as each pass ends, where it is given one, and +at_start+ once setup has run.
    def initialize(passes, features_built: [], at_start: nil, &at_pass_end)
      @passes = passes
      @features_built = features_built
      @at_start = at_start
      @at_pass_end = at_pass_end
      @funcs = {}
      @frame_blocks = []
      @waits = 0
      # Each object made while a scene or a part is made, found by its `initialize` running.
      @created_into = nil
      @trace = TracePoint.new(:call, :c_call) do |point|
        @created_into << point.self if @created_into && point.method_id == :initialize && !point.self.is_a?(Module)
      end
      @trace.enable
    end

    # Keeps the loop's body, played once the case's block has run (#play): a `func` or a `scene` declared below the
    # loop is there to call, and a game may write nothing else below it.
    def game_loop(&body)
      @trace.disable
      keep_starts
      keep_local_starts
      @body = body
    end

    # Runs the case's block, keeping a binding of it, for a verb written above the loop that sets a
    # local of the block by its name (#roll).
    def run_setup(&game)
      file = game.source_location.first
      kept = TracePoint.new(:line) { |point| @setup_binding ||= point.binding if point.self.equal?(self) && point.path == file }
      kept.enable { instance_eval(&game) }
    end

    def play
      @at_start&.call(self)
      @passes.times do
        run_frame_blocks
        @timer_reaches = Hash.new(0)
        drawn.clear
        @body.call
        @at_pass_end&.call(self)
      end
    end

    # The frames the setting up waited for.
    attr_reader :waits

    # A `once_a_frame` block runs at each frame the game waits for: each wait of the setting up, and
    # the one before each pass of the loop.
    def once_a_frame(_name = nil, &block) = @frame_blocks << block

    def wait_vblank
      @waits += 1
      run_frame_blocks
    end

    private def run_frame_blocks = @frame_blocks.each(&:call)

    # What +name+ holds now.
    def read(name)
      # A case's `@` variable is the stage's, which the case's block runs on.
      return instance_variable_get(name) if name.start_with?("@") # rubocop:disable VBlank/ReachAround -- see above

      @body.binding.local_variable_get(name)
    end

    # Whether this build has the feature, as the case named them (RubyAnswers#with_features).
    def feature?(name) = @features_built.include?(name)
    def pressed(*) = false
    def held(*) = false
    # `roll` of a range of one number sets the game block's local of that name, as the game's
    # `roll` does.
    def roll(name, range)
      rolled << name
      (@body&.binding || @setup_binding).local_variable_set(name, range.begin)
    end

    # Starts Ruby's random numbers at +number+, as the game's `seed` starts the game's. The two give
    # other numbers, so a case compares two draws from one seed and never reads one.
    def seed(number)
      srand(number)
      nil
    end

    # The names the case rolls, whose numbers the game draws by chance and Ruby here does not.
    def rolled = (@rolled ||= [])
    def screen(*, **) = nil
    def clear_screen(*) = nil
    # What a game that draws sprites sets up, which plain Ruby has no picture for.
    def layers(*) = nil
    def image(*, **) = nil
    def layer(*) = yield
    # A sprite as Ruby holds it: an object with a position, which a game moves.
    # A sprite as plain Ruby has it: a place, a way it points (degrees, 0 to 359) and a size, which
    # `turn` and `scale` change as the game's sprite does.
    PlacedSprite = Struct.new(:x, :y, :angle, :size) do
      include PlacedEdges

      def initialize(x, y) = super(x, y, 0, 1.0)

      # Two sprites at one place are two sprites, as the game's are.
      def ==(other) = equal?(other)
      def eql?(other) = equal?(other)
      def hash = object_id

      # A case that asks a sprite's edges draws it 8 by 8, every pixel solid.
      def left = x
      def top = y
      def right = x + 8
      def bottom = y + 8

      def turn(degrees)
        self.angle = (angle + degrees) % 360
        self
      end

      def scale(to = nil)
        return size if to.nil?

        self.size = to
        self
      end

      def move_to(x, y)
        self.x = x
        self.y = y
        self
      end
    end
    def sprite(*, at: [0, 0], **) = PlacedSprite.new(*at)

    # A box as plain Ruby has it: a corner and a size.
    PlacedBox = Struct.new(:x, :y, :w, :h) do
      include PlacedEdges

      def left = x
      def top = y
      def right = x + w
      def bottom = y + h
    end
    def box(x, y, w, h) = PlacedBox.new(x, y, w, h)
    def draw_rect_at(*) = nil
    def draw_in_order(*, **) = nil
    def draw_number(value, x, y, *, **) = drawn << [:number, value, x, y]
    def draw_text(text, x, y, *, **) = drawn << [:text, text.to_s.dup, x, y]

    # How wide the words are in pixels, in a font that ships.
    def text_width(text, font: :default) = VBlank::Graphics::Fonts.get(font).text_width(text)

    # The words and numbers the pass played last drew, each with the place it was drawn at.
    def drawn = (@drawn ||= [])
    def var(_name, start, **) = start
    # A table read inside its ends answers as a frozen Array of its numbers does.
    def table(_name, items, **) = items.dup.freeze
    def func(name, &body) = @funcs[name] = body
    # A scene class is made as Ruby makes it: the game calls its `update`. The objects its `initialize` made (each one
    # whose `initialize` ran while it was made) are its own, as are the Arrays only they hold. What they held as
    # `initialize` left them is kept for `start_over`.
    def scene(name, *given, **settings, &body)
      return (@scene_bodies ||= {})[name] = @funcs[name] = body unless name.is_a?(Class)

      created = []
      outer = @created_into
      @created_into = created
      made = name.new_in_game(self, *given, **settings)
      @created_into = outer
      (@scene_roots ||= {}.compare_by_identity)[made] = Root.new(created: created, kind: name, given: given, settings: settings)
      (@part_scenes ||= Hash.new { |parts, part| parts[part] = [] })[@part_open] << made if @part_open
      made
    end

    # VBlank's `part` line: what is made from here on, the scenes and the objects of the game block, is in the part.
    #
    # With a block, only what the block makes is.
    def part(name)
      note_part_locals
      around = [@part_open, @created_into]
      @part_open = name
      @created_into = (@part_created ||= Hash.new { |parts, part| parts[part] = [] })[name]
      return unless block_given?

      yield
      note_part_locals
      @part_open, @created_into = around
    end

    # The locals of the game block given their first value since the last `part` line are that
    # part's. A local with no value yet reads nil.
    private def note_part_locals
      return unless @setup_binding

      # A local can hold a BasicObject, which answers neither `nil?` nor `is_a?`.
      unset = @setup_binding.local_variables.select { |local| nil.equal?(@setup_binding.local_variable_get(local)) }
      if @part_open
        ((@part_locals ||= {})[@part_open] ||= []).concat(@unset_locals - unset)
      end
      @unset_locals = unset
    end

    # What each part's numbers and Arrays held as setup ended.
    private def keep_local_starts
      note_part_locals
      @local_starts = (@part_locals || {}).transform_values do |locals|
        locals.to_h { |local| [local, @setup_binding.local_variable_get(local)] }
              .select { |_local, value| Numeric === value || Array === value }
              .transform_values { |value| Array === value ? value.dup : value }
      end
    end

    private def put_part_locals_back(name)
      @local_starts&.fetch(name, nil)&.each do |local, start|
        next @setup_binding.local_variable_set(local, start) unless start.is_a?(Array)

        held = @setup_binding.local_variable_get(local)
        held.replace(start) unless held.frozen?
      end
    end

    # VBlank's `start_over` of a scene object, or of a part. A scene is made again as Ruby makes
    # it: its class's `new`, given what the `scene` line gave. Whatever the scene's `initialize`
    # hands back, a memo's object or an entry in a class's list, is then what Ruby says it is,
    # with nothing looked for. The scene object the game holds takes the new object's place: it
    # holds what the new one holds.
    #
    # A part also puts back the numbers and Arrays its lines of the game block gave names, and
    # what that block made in it: the instance variables of each object made, and the Arrays only
    # those hold, all as they were when setup ended. An object that something
    # else reaches, or that the game handed in, is left alone.
    #
    # A scene written as a block forgets what a `||=` or a `once` in it made, so Ruby makes each
    # again on the next pass that reaches its line.
    def start_over(*names)
      names.each { |name| forget_made_in_scene(@scene_bodies[name]) if @scene_bodies&.key?(name) }
      names.each { |name| remake_scene(name) unless name.is_a?(Symbol) }
      names.grep(Symbol).each { |name| @part_scenes&.fetch(name, nil)&.each { |scene| remake_scene(scene) } }
      names.grep(Symbol).each { |name| put_part_locals_back(name) }
      owned = names.grep(Symbol).flat_map { |name| owned_by_part(name) }
      owned.each do |object|
        state = @starts.fetch(object)
        state.fetch(:ivars).each { |ivar, value| object.instance_variable_set(ivar, value) } # rubocop:disable VBlank/ReachAround -- putting back whatever the object held
        object.replace(state.fetch(:items)) if state.key?(:items)
        object.each_pair.map(&:first).zip(state.fetch(:members)) { |member, value| object[member] = value } if state.key?(:members)
      end
    end

    private def forget_made_in_scene(body)
      found = VBlank::RubyCompiler::Source.tree_of(body)
      queue = [found.node]
      until queue.empty?
        node = queue.shift
        remove_instance_variable(node.name) if node.is_a?(Prism::InstanceVariableOrWriteNode) && instance_variable_defined?(node.name)
        queue.concat(node.compact_child_nodes)
      end
      lines = found.node.location.start_line..found.node.location.end_line
      @once&.delete_if { |(file, line, *), _made| file == found.file && lines.cover?(line) }
    end

    # What a scene made (+created+: the objects whose
    # `initialize` ran while it was made), its class (+kind+) and what the `scene` line gave it,
    # which makes it again.
    Root = Data.define(:created, :kind, :given, :settings) do
      def handed = given + settings.values
    end

    # Makes +scene+ again, as Ruby does: its class's `new`, given what the `scene` line gave.
    # Whatever `initialize` hands back (a memo's object) or adds to (a class's list) is then what
    # Ruby says it is, with nothing looked for.
    #
    # The scene object and the helpers it holds keep their identity, as `start_over` keeps them on
    # the console, where a part of the game that holds one sees it put back. So each takes what the
    # new one holds (#take_over).
    private def remake_scene(scene)
      root = @scene_roots.fetch(scene)
      # A routine the new scene declares (`game.func`) is the old one's, which the old objects run.
      funcs = @funcs.dup
      fresh = root.kind.new_in_game(self, *root.given, **root.settings)
      @funcs = funcs
      take_over(scene, fresh, {}.compare_by_identity)
    end

    # Gives +old+ what +fresh+ holds, variable by variable. An object that is the same in both is
    # left as it is, which is a memo handed back. Two objects of one kind are one object whose
    # variables are put back, the same way down; any other value is replaced.
    #
    # Old and new objects are paired by position: the variable they are held in, or the place in
    # an Array. That keeps each object's identity, as `start_over` does on the console, and it
    # breaks where the scene points two of its variables at one object and the game moved one of
    # them, since the new objects pair by variable and not by what the old ones were. The build
    # refuses the shapes where the identity would matter, so no case plays them.
    private def take_over(old, fresh, seen)
      return if old.equal?(fresh) || seen.key?(old)

      seen[old] = true
      case old
      when Array then old.replace(fresh.each_with_index.map { |now, at| at < old.size ? settled_value(old[at], now, seen) : now })
      when Struct then old.each_pair { |member, was| old[member] = settled_value(was, fresh[member], seen) }
      end
      (old.instance_variables - fresh.instance_variables).each { |ivar| old.remove_instance_variable(ivar) }
      fresh.instance_variables.each do |ivar|
        old.instance_variable_set(ivar, settled_value(old.instance_variable_get(ivar), fresh.instance_variable_get(ivar), seen)) # rubocop:disable VBlank/ReachAround -- putting back whatever the object held
      end
    end

    # What +old+ holds once the new +fresh+ is taken in: +old+ itself where the two are objects of
    # one kind, and +fresh+ else. A block written on the same line is the old one, which runs on the
    # old objects.
    private def settled_value(old, fresh, seen)
      return old if old.is_a?(Proc) && fresh.is_a?(Proc) && old.source_location == fresh.source_location
      return fresh unless mergeable?(old, fresh)

      take_over(old, fresh, seen)
      old
    end

    private def mergeable?(old, fresh)
      !old.equal?(fresh) && old.class.equal?(fresh.class) && !old.frozen? &&
        !(old.is_a?(Module) || old.is_a?(Proc) || old.is_a?(Hash) || old.is_a?(String) || old.is_a?(Numeric) || old.is_a?(Symbol))
    end

    # The end of setup: what every object a root made holds is kept, for the roots to be put back to.
    private def keep_starts
      roots = [*(@scene_roots || {}).values.map(&:created), *(@part_created || {}).values]
      @owned = {}.compare_by_identity
      @starts = {}.compare_by_identity
      (@part_created || {}).values.each do |created|
        others = reached(roots.reject { |each| each.equal?(created) }.flatten)
        handed = reached((@scene_roots || {}).values.select { |root| root.created.equal?(created) }.flat_map(&:handed))
        mine = reached(created).reject do |object|
          object.frozen? || others.any? { |each| each.equal?(object) } || handed.any? { |each| each.equal?(object) }
        end
        mine = mine.select { |object| created.any? { |each| each.equal?(object) } || object.is_a?(Array) }
        @owned[created] = mine
        mine.each { |object| @starts[object] = state_of(object) }
      end
    end

    private def state_of(object)
      state = { ivars: object.instance_variables.to_h { |ivar| [ivar, object.instance_variable_get(ivar)] } } # rubocop:disable VBlank/ReachAround -- keeping whatever the object held
      state[:items] = object.dup if object.is_a?(Array)
      state[:members] = object.to_a if object.is_a?(Struct)
      state
    end

    private def owned_by_part(name)
      # A `start_over` of setup comes before what setup left is kept. At that line the part holds
      # what it is given back, so it puts nothing back.
      @owned && @part_created&.key?(name) ? @owned.fetch(@part_created.fetch(name)) : []
    end

    # Every object of the game's own that +roots+ reach through instance variables, Struct members
    # and Arrays, each once. It stops at a Proc and a Hash, so what a kept block closed over is not
    # put back here: a game whose helper is reached only through blocks is refused by the build, so
    # no case plays it.
    private def reached(roots)
      found = []
      queue = roots.dup
      until queue.empty?
        object = queue.shift
        next if found.any? { |each| each.equal?(object) }

        case object
        when Numeric, Symbol, String, NilClass, TrueClass, FalseClass, Module, Proc, Range, Hash then nil
        when Array
          found << object
          queue.concat(object)
        else
          found << object
          queue.concat(object.instance_variables.map { |each| object.instance_variable_get(each) }) # rubocop:disable VBlank/ReachAround -- following whatever the scene holds
          queue.concat(object.to_a) if object.is_a?(Struct)
        end
      end
      found
    end

    # A `func` is built once, however often it is called, so its timers are the same whichever call reaches them.
    def call(name, number: nil)
      # `number: :state` is the number of the local of that name, as the game reads it.
      number = @body.binding.local_variable_get(number) if number.is_a?(Symbol)
      name = name[number] if number
      outside = [@timer_reaches, @timer_func]
      @timer_reaches = Hash.new(0)
      @timer_func = name
      @funcs.fetch(name).call
    ensure
      @timer_reaches, @timer_func = outside
    end

    # `stop_when:` is a test the console asks before every turn, where Ruby has the value it was
    # written as once, at the call. A value that holds there stops the loop before its first turn,
    # as the console does. One that holds only part way through has no Ruby answer here, so a case
    # that changes it in the body shows a difference to explain and is not given a looser answer.
    def repeat(count, stop_when: nil, &)
      # A number is a test as the console reads it: 0 does not hold, any other number does.
      return if stop_when.is_a?(Numeric) ? !stop_when.zero? : stop_when

      count.times(&)
    end

    # VBlank's `every` and `after`, a pass being one frame: each time a line is reached counts the passes that reach
    # it, so a line reached twice in a pass (a loop, a method called twice) is two timers, as each call records a timer of its
    # own on today's front end, `every` running its block each time the count reaches +frames+ (and taking it off), and
    # `after` once, when it first does.
    def every(frames, &)
      counts = (@every ||= Hash.new(0))
      site = reach_of(Proc.new(&).source_location)
      counts[site] += 1
      return unless counts[site] >= frames

      counts[site] -= frames
      yield
    end

    # +line+ and how many times it has been reached in this pass (or in this call of the `func` it is in), counting this
    # one: the timer that reach owns.
    private def reach_of(line) = [@timer_func, line, ((@timer_reaches ||= Hash.new(0))[line] += 1)]

    def after(frames, &)
      counts = (@after ||= Hash.new(0))
      site = reach_of(Proc.new(&).source_location)
      return unless counts[site] < frames

      counts[site] += 1
      yield if counts[site] >= frames
    end

    # Ruby's meaning of the compiler's `once`: the block's answer kept by where it is written, its
    # line and column, so two onces on one line are two, and by the `self` it is written in (a
    # part's method calls `game.once`), nil kept too.
    def once(&block)
      made = (@once ||= {})
      site = [*block.source_location, block.source_range.start_column, block.binding.receiver.__id__]
      made.fetch(site) { made[site] = yield }
    end
  end

  # The case named +name+ answers as Ruby does as each of +passes+ passes ends, for each of +reads+, on
  # each front end +on+ names.
  private def agrees(name, reads:, passes: 2, on: COMPILER, rooms: {}, wrong_by_name: [], &game)
    # The interpreter's game is read by name too, as a test's play reads it (Testing::Play). It is
    # built once, as a play builds it, and that one play answers for both.
    by_play = game_player.is_a?(VBlank::IR::Backends::Reference)
    # Built before Ruby plays the case: a part made outside the game (and so outside what a build
    # puts back) keeps what Ruby's run changed in it, and the build would then start from that.
    built = on.to_h do |front_end|
      made = by_play ? played_case(front_end, rooms: rooms, &game) : built_game(front_end, rooms: rooms, &game)
      [front_end, made]
    end
    # +wrong_by_name+ are names of the game block that are known to read otherwise than Ruby holds
    # them. They are not read back by name, and are counted with the refused names.
    names = KeptNamesAgreement.block_names(game) - wrong_by_name
    forms = []
    ruby = ruby_answers_by_pass(passes, reads, forms: forms, names: names, &game)
    waits = @setup_waits
    start = ruby_answers(0, reads, &game)
    refusals = []
    built.each do |front_end, made|
      differences, by_name =
        if by_play then differences_in_play(made, ruby, start, forms, refusals, waits: waits)
        else [differences_by_pass(made.program, ruby, start, waits: waits), []]
        end
      assert_empty differences, "#{name}: the game built #{front_end} does not answer as Ruby does"
      assert_empty by_name, "#{name}: a play reads by name other than Ruby holds"
    end
    return unless by_play

    wrong = wrong_by_name.map { |local| "#{local}: not read back, known to differ from Ruby" }
    KeptNamesAgreement.note_refusals(name, refusals + wrong, forms)
  end

  # The case's game as a test's play makes it (Playthroughs::UnbuiltGame), from a game declared
  # as `VBlank.game` declares one.
  private def played_case(front_end, rooms:, &game)
    declared = VBlank::Cartridge::Game.new("CASE", consoles: %i[gba], options: answer_options,
                                                   block: game_block_for(front_end, game, rooms: rooms))
    VBlank::Playthroughs::UnbuiltGame.of(declared, err: StringIO.new)
  end

  # What one play of +unbuilt+ answers otherwise than Ruby, in words, as the first pass that differs
  # ends: its numbers and lists beside +ruby+ (#differences_by_pass), and what it reads by name
  # beside +forms+. The names it was refused are put in +refusals+. +waits+ are the frames the
  # setting up waits for.
  private def differences_in_play(unbuilt, ruby, start, forms, refusals, waits:)
    playing = VBlank::Playthroughs::ImmediatePlaying.new("CASE", unbuilt)
    playing.wait(frames: waits) if waits.positive?
    ruby.each_with_index do |answers, at|
      playing.wait(frames: 1)
      assert_equal waits + at + 1, playing.game.passes # a play counts frames, the setting up's waits among them
      found = differences(playing.game, answers, start, at)
      by_name = KeptNamesAgreement.differences(playing.game, forms, at, refusals).map { |each| "after pass #{at + 1}: #{each}" }
      return [found, by_name] unless found.empty? && by_name.empty?
    end
    [[], []]
  ensure
    playing&.finish
  end

  # The forms of +names+ (KeptNamesAgreement.form) as +stage+ holds them now, without those the
  # case rolled.
  private def ruby_forms(stage, names)
    made = {}.compare_by_identity
    (names - stage.rolled).to_h { |name| [name, KeptNamesAgreement.form(stage.read(name), made)] }
  end

  # The case named +name+ shows what plain Ruby draws in its pass +passes+: the picture is held to
  # a game that draws exactly those words and numbers, as literals. The interpreter builds a game
  # as the consoles do, so a picture wrong for both is wrong against this one alone. +drawn+
  # names the words and numbers where Ruby's pass is not the answer.
  private def shows(name, passes: 2, drawn: nil, &game)
    drawn ||= run_as_ruby(Stage.new(passes), &game).drawn
    refute_empty drawn, "#{name}: plain Ruby draws nothing, so the case holds nothing"
    program = built_program(&game)
    assert picture_of(program, passes) == picture_of(game_drawing(drawn), passes), "#{name}: the game shows other than Ruby draws"
  end

  # A game of one scene that draws +drawn+ (Stage#drawn) as literals.
  private def game_drawing(drawn)
    texts, numbers = %i[text number].map do |kind|
      drawn.select { |each| each.first == kind }.map { |each| each.drop(1) }
    end
    built_program do
      screen :tiled
      mode = :list
      scene(:list) do
        texts.each { |text, x, y| draw_text text, x, y, :white }
        numbers.each { |value, x, y| draw_number value, x, y, :white }
      end
      game_loop { call mode }
    end
  end

  # The top of the screen of +program+ after +passes+ passes and a few frames more, where a case
  # draws its words.
  private def picture_of(program, passes)
    screen = game_player.run(program, frames: passes + 4).screen
    (0...24).flat_map { |y| (0...160).map { |x| screen.pixel(x, y) } }
  end

  # What +program+ answers otherwise than +ruby+, a Hash of answers for each pass, in words, as the first pass that
  # differs ends. +start+ are Ruby's answers before any pass, and +waits+ the frames the setting up
  # waits for.
  private def differences_by_pass(program, ruby, start, waits: 0)
    player = game_player
    found = []
    ended = -1 - waits # the game waits for a vblank before each pass, the first too
    compare = ->(at) { found = differences(player, ruby[at], start, at) }
    player.each_vblank do
      compare.call(ended) if found.empty? && ended >= 0
      ended += 1
    end
    player.run(program, frames: ruby.size + waits)
    compare.call(ruby.size - 1) if found.empty?
    found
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
  private def known_gap(name, gap:, reads:, passes: 2, on: :compiled, &game)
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
  private def refused(name, phrase, on: :compiled, rooms: {}, &game)
    error = assert_raises(StandardError, "#{name}: built #{on}, and it must be refused") { built_program(on, rooms: rooms, &game) }
    refute RAW_ERRORS.any? { |raw| error.is_a?(raw) }, "#{name}: stopped with a raw Ruby error: #{error.class}: #{error.message}"
    assert_match phrase, error.message, "#{name}: refused in other words"
    refute_match INTERNAL_VERBS, error.message, "#{name}: refused in words that name a verb plain Ruby never writes"
  end

  # The verbs plain Ruby is turned into, which its refusals never name.
  INTERNAL_VERBS = /\b(?:list|pool) :/

  # The case named +name+ builds, and stops the game as it plays with words holding +phrase+:
  # what Ruby would do there, the console cannot (an Array grown past its room).
  private def stops(name, phrase, passes: 2, on: COMPILER, rooms: {}, &game)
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
    stage = run_as_ruby(Stage.new(passes, features_built: @answer_features_built || []), &game)
    reads.to_h { |read| [read, as_it_is_now(stage.read(read))] }
  end

  # The same as each pass ends. +forms+, where given, gets the forms of +names+ as setup ends and
  # then as each pass ends, of one run, so that each object in them is one Ruby object throughout.
  private def ruby_answers_by_pass(passes, reads, forms: nil, names: [], &game)
    [].tap do |answers|
      at_pass_end = lambda do |stage|
        answers << reads.to_h { |read| [read, as_it_is_now(stage.read(read))] }
        forms << ruby_forms(stage, names) if forms
      end
      at_start = ->(stage) { forms << ruby_forms(stage, names) } if forms
      stage = Stage.new(passes, features_built: @answer_features_built || [], at_start: at_start, &at_pass_end)
      run_as_ruby(stage, &game)
      @setup_waits = stage.waits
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
          stage.run_setup(&game)
          stage.play
        end
      end
    end
    stage
  end

  # The features the case's game declares are +declared+, and +built+ of them are on in this
  # build. The
  # case asks `feature?` as Ruby (Stage) and as a game (Cartridge::Options) with the same answer.
  private def with_features(declared, built)
    @answer_features = declared
    @answer_features_built = built
  end

  # How the case's game is built: with the features it was given (#with_features), if any.
  private def answer_options(console: nil)
    return VBlank::Cartridge::Options.new(console: console) unless @answer_features

    VBlank::Cartridge::Options.new(features: @answer_features.to_h { |name| [name, []] }, features_built: @answer_features_built,
                                   console: console)
  end

  # Built as a game is built (Cartridge::EvaluatedGame), which may build it again where game code
  # read an instance variable before changing it, and asked every check a build asks (EvaluatedGame#checks):
  # a case a test player plays and a real game file's build stops on would otherwise pass.
  # +console+ names the console the game is built for where its numbers depend on that console's screen
  # (a clamp to the screen), nil for the build's default.
  private def built_program(front_end = :compiled, rooms: {}, shortcuts: nil, console: nil, &game)
    built_game(front_end, rooms: rooms, shortcuts: shortcuts, console: console, &game).program
  end

  private def built_game(front_end = :compiled, rooms: {}, shortcuts: nil, console: nil, &game)
    # These cases are of the compiler, so a data pack's unpacking routine is compiled, not run as
    # plain Ruby.
    VBlank::Original::PlainUnpacking.turned_off do
      evaluated = VBlank::Cartridge::EvaluatedGame.new(game_block_for(front_end, game, rooms: rooms, shortcuts: shortcuts),
                                                       options: answer_options(console: console))
      program = evaluated.program
      errors = VBlank::IR::ProgramChecks.findings_for!(program, checks: evaluated.checks).errors
      raise VBlank::BuildError, errors.map(&:message).join("\n") unless errors.empty?

      evaluated
    end
  end

  # The game played for +passes+ passes: the interpreter starts its first pass in the first frame.
  private def played_game(passes, front_end = :compiled, rooms: {}, &game)
    game_player.run(built_program(front_end, rooms: rooms, &game), frames: passes)
  end

  # The parts the cases use (test/ruby_answers_parts.rb), which sit outside the folder of the file
  # that holds the cases, and so are named to the compiler's constant rule.
  private def answer_parts = Object.constants.grep(/\A(Answer|PlainFile)/).map(&:to_s)

  # The block +front_end+ builds +game+ from: the compiler's, given +rooms+
  # (RubyCompiler::Settings).
  # +shortcuts+ (RubyCompiler::Shortcuts) are those of the run (`VBLANK_PLAIN`) where nil.
  private def game_block_for(front_end, game, rooms: {}, shortcuts: nil)
    case front_end
    when :compiled
      options = shortcuts ? { shortcuts: shortcuts } : {}
      VBlank::RubyCompiler.game_block(game, VBlank::RubyCompiler::Settings.new(allow: answer_parts, rooms: rooms, **options))
    else raise ArgumentError, "no front end #{front_end.inspect}: :compiled"
    end
  end

  # What +player+ holds for the name +read+, whose Ruby answer is +ruby+. A number the game has no
  # variable for is one per-frame code never writes, which the compiler leaves as setup left it
  # (the block gives that, the case's names after no pass).
  private def game_answer(player, read, ruby)
    case ruby
    when Array
      return player.list(read) unless ruby.first.is_a?(Struct)

      kind = ruby.first.class
      return things_in(player, read, kind).sort if VBlank::DSL::StructSettings.drawing_of(kind).empty?

      fields = kind.members.map { |field| player.pool(read, field) }
      fields.transpose.reject { |thing| thing.first.nil? }.sort
    else
      return yield if block_given? && player.respond_to?(:var?) && !player.var?(read)

      return nil if nil_in_game?(player, read)

      fraction_in_game?(player, read) ? player.var(read) / (1 << VBlank::DSL::Fraction::DEFAULT_BITS).to_f : player.var(read)
    end
  end

  # Does the game hold a fraction in the place +read+? A place that holds a whole number or a
  # fraction as the game goes keeps the fraction as its raw fixed-point number, and a byte beside it
  # (`<name>_kind`) that says so.
  private def fraction_in_game?(player, read)
    kind = :"#{read}_kind"
    player.respond_to?(:var?) && player.var?(kind) && player.var(kind) == VBlank::RubyCompiler::Kinds::Mixed::FRACTION
  end

  # Does the game hold nil in the place +read+? A number that may be nil has a variable beside it
  # (`<name>_is_nil`) that holds 1 where the place holds nil, and the number itself is then 0.
  private def nil_in_game?(player, read)
    flag = :"#{read}_is_nil"
    player.respond_to?(:var?) && player.var?(flag) && player.var(flag) == 1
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
