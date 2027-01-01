# frozen_string_literal: true

require "test_helper"
require "conformance_fixture"

# The interpreter, noting each variable and list it reads, writes or resizes, two ways: against
# the node it was running as it did (+nodes_noted+), and against every statement it was running,
# the one it was in and each that one was running inside (+statements_noted+). The second is what
# holds a statement to what it makes other lines do, `halt` placing the sprites being one.
#
# A statement's lines are not its own there: those under it, those of the routines it calls, and
# what a timer, a bend or a light runs between any two statements.
class AccessRecorder < VBlank::IR::Backends::Reference
  Touched = Data.define(:variables_read, :variables_written, :lists_read, :lists_written, :lists_resized)

  # The variables, noting each read and write.
  class Variables < Hash
    def initialize(recorder)
      super()
      self.default = 0
      @recorder = recorder
    end

    def [](name)
      @recorder.note(:variables_read, name)
      super
    end

    def fetch(name, *otherwise)
      @recorder.note(:variables_read, name)
      super
    end

    def []=(name, value)
      @recorder.note(:variables_written, name)
      super
    end
  end

  # One list, noting what is read from it, written to it and done to its length.
  class WatchedList
    def initialize(name, list, recorder)
      @name = name
      @list = list
      @recorder = recorder
    end

    def capacity = @list.capacity
    def slot_range = @list.slot_range
    def length = read { @list.length }
    def empty? = read { @list.empty? }
    def full? = read { @list.full? }
    def index?(index) = read { @list.index?(index) }
    def get(index) = read { @list.get(index) }
    def to_a = read { @list.to_a }
    def set(index, value) = write { @list.set(index, value) }
    def push(value) = write { @list.push(value) }
    def replace(values) = write { @list.replace(values) }
    def shift = write { @list.shift }
    def pop = write { @list.pop }

    private

    def read
      @recorder.note(:lists_read, @name)
      yield
    end

    def write
      @recorder.note(:lists_written, @name)
      length = @list.length
      yield.tap { @recorder.note(:lists_resized, @name) unless @list.length == length }
    end
  end

  # The lists by name, each handed out watched.
  class Lists < Hash
    def initialize(recorder)
      super()
      @recorder = recorder
    end

    def [](name) = watched(name, super)
    def fetch(name) = watched(name, super)

    # A list made new is written, and given a length of its own.
    def []=(name, list)
      @recorder.note(:lists_written, name)
      @recorder.note(:lists_resized, name)
      super
    end

    private def watched(name, list) = list && WatchedList.new(name, list, @recorder)
  end

  # The statements whose rows a light or a bend works out, and a timer's ticks.
  RUN_BETWEEN_STATEMENTS = %i[on_timer scroll_rows shade_outside].freeze

  # What each node that ran was seen to touch.
  attr_reader :nodes_noted, :statements_noted

  def initialize
    super
    @node_running = nil
    @statements_running = [] # outermost first
    @nodes_noted = {}.compare_by_identity
    @statements_noted = {}.compare_by_identity
    @lines_apart = {}.compare_by_identity
    @vars = Variables.new(self)
    @lists = Lists.new(self)
  end

  def run(program, **options)
    @program = program
    @lines_written = program.walk.to_a.to_set.compare_by_identity
    super
  end

  def note(kind, name)
    return unless @node_running

    observed(@nodes_noted, @light_shown_now || @node_running)[kind] << name
    inside = []
    @statements_running.reverse_each do |node|
      observed(@statements_noted, node)[kind] << name unless inside.any? { |line| apart?(node, line) }
      inside << node
    end
  end

  def exec(node) = running(node) { super }
  def value_by_kind(node) = running(node) { super }

  private

  def observed(noted, node) = noted[node] ||= Touched.members.to_h { |member| [member, Set.new] }

  def running(node)
    before = @node_running
    outside = @statements_running
    @node_running = node
    if node
      observed(@nodes_noted, node)
      if node.statement?
        observed(@statements_noted, node)
        @statements_running = [*outside, node]
      end
    else
      @statements_running = []
    end
    yield
  ensure
    @node_running = before
    @statements_running = outside
  end

  # Is +line+, run while +node+ runs, a line of its own rather than part of what +node+ does?
  def apart?(node, line)
    # A game loop's frame boundary is the console's order, written as lines the program does not
    # hold (IR::Frames.loop_in_console_order), which a lowering writes where it lowers the loop.
    return true if node.kind == :loop && !@lines_written.include?(line)

    lines_apart(node).include?(line)
  end

  def lines_apart(node)
    @lines_apart[node] ||= begin
      reach = VBlank::IR::Reach
      funcs = @program.walk.select { |each| each.kind == :func }.to_h { |each| [each.name, each] }
      lines = reach.statements_from(node, *funcs.values_at(*reach.routines_called_from(@program, [node])))
      # `show_light_now` runs the light's lines itself.
      unless node.kind == :show_light_now
        between = @program.walk.select { |each| RUN_BETWEEN_STATEMENTS.include?(each.kind) }
        lines += reach.statements_from(*between)
      end
      lines.reject { |each| each.equal?(node) }.to_set.compare_by_identity
    end
  end

  # A bend's and a light's rows are worked out by the framework, and are those nodes' work.
  def run_bend_for_row(bend, py) = running(bend) { super }
  def work_out_shade = running(@shade) { super }

  # `show_light_now` works the light's rows out itself, so what the light's lines do then is that
  # node's work, as a bend's rows are the bend's.
  def exec_show_light_now(node)
    @light_shown_now = node
    super
  ensure
    @light_shown_now = nil
  end

  # A repaint the framework owes is not the work of the statement it happens before.
  def paint_owed_repaint = running(nil) { super }
  def exec_present_objects(node) = running(node) { super }

  # The statements a console tells its display the see-through amounts from, as it runs them.
  TELLS_SEE_THROUGH = %i[case screen].freeze

  # A repaint asked for takes the see-through amounts it will be painted with. That is the
  # picture's read, as the repaint is, and no asking statement's: a console holds the amount its
  # display was last told. So it is charged only to the statements that tell it (a scene taking
  # over, a screen put up). The others that ask are not: `scroll_background` writes the scroll
  # registers, `show_map` copies a map and `box_background` writes a window, and none of the three
  # tells the display an amount on any console.
  def capture_see_through_weights
    outside = @statements_running
    @statements_running = outside.select { |node| TELLS_SEE_THROUGH.include?(node.kind) }
    super
  ensure
    @statements_running = outside
  end
end

# What each kind of node declares it reads and writes (IR::Accesses), held to what the
# interpreter does when it runs one.
class TestNodeAccesses < Minitest::Test
  Nodes = VBlank::IR::Nodes
  ANY = VBlank::IR::ANY

  # A kind may declare a read the interpreter does not make, where a console makes it. A write or
  # a change of length it declares and never makes is a mistake: passes would forget what they
  # know for nothing.
  #
  # Reads no game here shows, so nothing holds them to anything: the lists `wait_vblank` reads (the
  # interpreter's wait reads none, and a console's frame boundary may), and the lists
  # `show_light_now` reads, since a light's shape is refused one
  # (Drawing#refuse_light_shape_with_side_effects!).
  MUST_BE_SEEN = %i[variables_written lists_written lists_resized].freeze

  # The kinds the interpreter never runs, so nothing here holds what they declare to anything,
  # each with why it cannot.
  NEVER_RUN = {
    raw: "instructions of the game's own, which the interpreter has no processor for",
    read_scanline: "the row the console is drawing, which the interpreter has no beam to give",
    else: "never run itself: `if` runs the lines under it",
    see_through_layer: "a declaration, which `see_through` reads and nothing runs"
  }.freeze

  # A kind that stops running here has lost its check.
  def test_every_kind_but_these_is_run
    ran = played.filter_map { |node, _seen| node&.kind }

    assert_equal NEVER_RUN.keys.sort, (Nodes.by_kind.keys - ran).sort
  end

  # A new kind says what it does, ANY included, so that ANY is never a thing somebody forgot.
  def test_every_kind_declares_what_it_reads_and_writes
    silent = Nodes.by_kind.reject { |_kind, type| type.accesses_declared? }.keys

    assert_empty silent,
                 "these kinds declare no `accesses` (or `accesses_nothing`) in ir/nodes.rb: #{silent.inspect}"
  end

  def test_a_node_reads_and_writes_no_more_than_its_kind_declares
    undeclared = played.flat_map do |node, seen|
      next [] unless node

      AccessRecorder::Touched.members.filter_map do |access|
        extra = seen.fetch(access).reject { |name| declared(node, access).include?(name) }
        extra -= rows_worked_out_by_handlers if node.kind == :wait_vblank && access == :variables_written
        "#{node.kind} #{access} #{extra.to_a.inspect}" unless extra.empty?
      end
    end

    assert_empty undeclared.uniq
  end

  # The same held against every statement being run, so what a statement makes another line do is
  # in what it, its values included, is declared to do.
  def test_a_statement_answers_for_all_that_is_done_while_it_runs
    missed = runs.flat_map(&:statements_noted).flat_map do |noted|
      noted.flat_map do |node, seen|
        AccessRecorder::Touched.members.filter_map do |access|
          extra = seen.fetch(access).reject { |name| answered(node, access).include?(name) }
          extra -= rows_worked_out_by_handlers if node.kind == :wait_vblank && access == :variables_written
          "#{node.kind} #{access} #{extra.to_a.inspect}" unless extra.empty?
        end
      end
    end

    assert_empty missed.uniq
  end

  def test_a_kind_writes_everything_it_declares
    made = Hash.new { |hash, key| hash[key] = [Set.new, Set.new] }
    # `halt` writes through the lines of the pass's end that it runs, which are no node of its
    # own, so what it was seen to do as a statement counts for it.
    halted = runs.flat_map { |run| run.statements_noted.to_a }.select { |node, _seen| node.kind == :halt }
    (played + halted).each do |node, seen|
      MUST_BE_SEEN.each do |access|
        names = declared(node, access)
        next if names.equal?(ANY)

        wanted, found = made[[node.kind, access]]
        wanted.merge(names)
        found.merge(seen.fetch(access))
      end
    end
    unmade = made.filter_map do |(kind, access), (wanted, found)|
      "#{kind} #{access} #{(wanted - found).to_a.inspect}" unless wanted.subset?(found)
    end

    assert_empty unmade
  end

  # The kinds that do nothing but write one variable are listed for passes that ask that, and
  # the operand listed has to be the one the kind declares.
  def test_the_kinds_that_only_write_one_variable_declare_that_one
    VBlank::IR::Unchanging::VARIABLE_WRITERS.each do |kind, operand|
      type = Nodes.by_kind.fetch(kind)
      node = type.allocate
      node.define_singleton_method(operand) { :written }

      assert_equal %i[written], node.own_variables_written, "#{kind} writes its :#{operand}"
      assert_empty node.own_lists_written, "#{kind} writes no list"
    end
  end

  # A kind listed as one that only draws, or that places a sprite, is taken to change no variable.
  def test_the_kinds_taken_to_change_no_variable_declare_none
    (VBlank::IR::Unchanging::ONLY_DRAWING + VBlank::IR::Unchanging::PLACING).each do |kind|
      node = Nodes.by_kind.fetch(kind).allocate

      assert_empty node.own_variables_written, "#{kind} writes no variable"
      assert_empty node.own_lists_written, "#{kind} writes no list"
    end
  end

  def test_a_value_adds_what_it_reads_to_the_statement_holding_it
    set = program(set(:x, add_of(var_ref(:y), list_get(:items, var_ref(:at))))).children.first

    assert_equal %i[x], set.variables_written
    assert_equal %i[y at], set.variables_read
    assert_equal %i[items], set.lists_read
  end

  def test_a_node_that_declares_nothing_can_do_anything
    raw = B.raw("\x00\x00\x00\x00".b)

    assert raw.variables_written.include?(:anything)
    assert_raises(VBlank::IR::InvariantError) { raw.variables_written.each { nil } }
  end

  # flat_map, a splat and Array() would otherwise take it for one name among others, which
  # holds none of the game's.
  def test_every_name_cannot_be_folded_into_a_list_of_names
    assert_raises(VBlank::IR::InvariantError) { [*ANY] }
    assert_raises(VBlank::IR::InvariantError) { Array(ANY) }
    assert_raises(VBlank::IR::InvariantError) { [ANY, [:x]].flat_map { |names| names } }
    assert VBlank::IR::Accesses.names(%i[x], ANY, nil).include?(:anything)
  end

  def test_a_body_writes_what_its_routines_scenes_and_handlers_write
    built = program(B.func(:deep, B.set(:in_routine, 1)),
                    B.func(:middle, B.call(:deep)),
                    B.func(:scene, B.set(:in_scene, 1)),
                    B.on_timer(:beat, B.set(:in_tick, 1)),
                    B.loop_(B.call(:middle), B.case_(:state, [[0, :scene]])),
                    B.set(:outside, 1))
    body = built.children.find { |node| node.kind == :loop }

    written = VBlank::IR::Accesses.over(built, [body]).variables_written

    assert_equal %i[in_routine in_scene in_tick], written.sort
  end

  # A console tells its display what a see-through layer is mixed from again where a fade lifts,
  # a tint takes over from one and a screen is put up. The interpreter mixes as it paints, so no
  # run of it shows these reads.
  def test_a_fade_a_tint_and_a_screen_read_what_a_see_through_layer_is_mixed_from
    hall = the_hall
    game = built do
      screen :tiled
      layers :ground, :sea
      image(:block, "#" => :red) { TILE }
      tiles :set, "#" => :block
      mix = 40
      layer(:sea, transparency: mix) { background :water, tiles: :set, map: hall }
      game_loop do
        mix += 1
        fade :black, 0
        tint :red, 0
      end
    end

    %i[screen fade tint].each do |kind|
      line = game.walk.find { |node| node.kind == kind }

      assert_includes line.variables_read, :mix, "#{kind} reads what the layer is mixed from"
    end
  end

  private

  B = VBlank::IR::Build
  TILE = (["########"] * 8).join("\n").freeze

  def program(*statements) = B.program(*statements)
  def set(name, value) = B.set(name, value)
  def var_ref(name) = B.var_ref(name)
  def list_get(name, index) = B.list_get(name, index)
  def add_of(left, right) = B.binop(:+, left, right)

  def declared(node, access)
    case access
    when :variables_read then node.own_variables_read
    when :variables_written then node.own_variables_written
    when :lists_read then node.own_lists_read
    when :lists_written then node.own_lists_written
    when :lists_resized then node.own_lists_resized
    end
  end

  # The row variables of the program's bends and light, which the interpreter also sets as it
  # ends a frame.
  def rows_worked_out_by_handlers
    ConformanceFixture.program.walk.select { |node| %i[scroll_rows shade_outside].include?(node.kind) }.map(&:row)
  end

  def the_hall = Array.new(20) { "#" * 32 }

  # What the node itself and the values it works out are declared to do.
  def answered(node, access)
    case access
    when :variables_read then node.variables_read
    when :variables_written then node.variables_written
    when :lists_read then node.lists_read
    when :lists_written then node.lists_written
    when :lists_resized then node.lists_resized
    end
  end

  # Every node seen to run, with what it touched while it was the one running.
  def played = runs.flat_map { |run| run.nodes_noted.to_a }

  # The fixture, which holds every kind, with a clock to set; a match of a game that draws random
  # numbers, which the fixture does not; games that make one statement do another line's work; and
  # the two kinds the fixture cannot reach.
  def runs
    fixture = AccessRecorder.new.hold(:a, :right).clock_at(Time.utc(2030, 1, 1))
    fixture.run(ConformanceFixture.program, frames: 30)
    match = AccessRecorder.new.play_as_match(seed: 5, players: 1)
    match.run(program(B.set(VBlank::Builder::Randomness::RNG_STATE, 1), B.wait_vblank), frames: 2)
    games = [scene_scenery_game, color_scene_game, color_screen_back_game, scene_bar_game, always_up_scenery_game,
             halting_game, light_shown_now_game, pick_inside_test_game, program(B.sound_clock(false))]
    [fixture, match, *games.map { |game| AccessRecorder.new.tap { |run| run.run(game, frames: 14) } }, stopped_run]
  end

  # A `stop` ends the run with its message, after it is noted.
  def stopped_run
    AccessRecorder.new.tap do |run|
      assert_raises(VBlank::IR::Backends::Reference::ProgramError) { run.run(program(B.stop("no"))) }
    end
  end

  def built(&game)
    builder = VBlank::Builder.new
    builder.instance_eval(&game)
    builder.finalize_program
    builder.program
  end

  # A scene with a map picked as the game runs, a box, tiles painted from a list in a see-through
  # layer whose amount the game keeps, and sprites in a drawn order. The game leaves it for
  # another and comes back.
  def scene_scenery_game
    hall = the_hall
    built do
      screen :tiled
      layers :ground, :sea, :things
      image(:block, "#" => :red) { TILE }
      tiles :set, "#" => :block
      colors :ink, [:transparent, :white]
      canvas = list :canvas, capacity: 32, width: :byte
      repeat(32) { canvas.push 0 }
      mix = 40
      tick = 0
      state = 0
      layer(:things) do
        hero = sprite(:hero, at: [10, 10], facing: { right: :block })
        guard = sprite(:guard, at: [14, 14], facing: { right: :block })
        draw_in_order hero, guard
      end
      scene(:play) do
        box = tiles :box, from: canvas, count: 1, colors: :ink
        layer(:ground) do
          rooms = background :rooms, tiles: :set, map: { hall: hall, cave: hall }
          rooms.show_map :cave if tick == 2
          rooms.show_only_inside 0, 0, 100, 100 if tick == 3
          rooms.scroll_to tick, 0
        end
        layer(:sea, transparency: mix) { background :water, tiles: :box, map: [[1]] }
      end
      scene(:away) { layer(:ground) { background :elsewhere, tiles: :set, map: hall } }
      game_loop do
        tick += 1
        mix += 1
        state = 1 if tick == 5
        state = 0 if tick == 8
        call({ 0 => :play, 1 => :away }, number: state)
      end
    end
  end

  # A scrolled scene in the Color's order, where a scene that takes over and a screen put up read
  # where the game has each background then.
  def color_scene_game
    VBlank.game("SCENES", consoles: %i[gbc]) do
      screen :tiled
      image(:block, "#" => :red) { TILE }
      tiles :set, "#" => :block
      tick = 0
      state = 0
      scene(:play) do
        rooms = background :rooms, tiles: :set, map: ["#" * 32] * 20
        rooms.scroll_to tick, 0
      end
      scene(:away) { background :elsewhere, tiles: :set, map: ["#" * 32] * 20 }
      game_loop do
        tick += 1
        # The number set beside a dispatch deeper in the loop, which the pass notes as it ends.
        if tick < 100
          state = (tick / 5) % 2
          call({ 0 => :play, 1 => :away }, number: state)
        end
        halt if tick == 12
      end
    end.program(console: :gbc)
  end

  # A scene picked inside a test in the Color's order, by a number set apart from the pick, which
  # the pick notes for the frame's sprites.
  def pick_inside_test_game
    VBlank.game("PICKS", consoles: %i[gbc]) do
      screen :tiled
      image(:block, "#" => :red) { TILE }
      tick = 0
      mode = 0
      scene(:play) { sprite :box, at: [8, 8], image: :block }
      scene(:away) { sprite :other, at: [80, 80], image: :block }
      game_loop do
        tick += 1
        mode = 1 if tick == 5
        if tick < 10
          case mode
          when 0 then call :play
          when 1 then call :away
          end
        end
      end
    end.program(console: :gbc)
  end

  # A scrolled background every screen shows, put up again by a `screen` line in the Color's order,
  # where the line reads where the game has it then.
  def color_screen_back_game
    VBlank.game("BACK", consoles: %i[gbc]) do
      screen :tiled
      image(:block, "#" => :red) { TILE }
      tiles :set, "#" => :block
      rooms = background :rooms, tiles: :set, map: ["#" * 32] * 20
      rooms.scroll_to 3, 0
      tick = 0
      game_loop do
        tick += 1
        screen :bitmap if tick == 4
        screen :tiled if tick == 7
      end
    end.program(console: :gbc)
  end

  # A scene with a bar the game moves, left and come back to.
  def scene_bar_game
    hall = the_hall
    built do
      screen :tiled
      image(:block, "#" => :red) { TILE }
      tiles :set, "#" => :block
      tick = 0
      state = 0
      scene(:play) do
        bar = status_bar :score, tiles: :set, map: ["###"], top: 152
        bar.move_to 150 if tick == 2
      end
      scene(:away) { background :elsewhere, tiles: :set, map: hall }
      game_loop do
        tick += 1
        state = 1 if tick == 5
        state = 0 if tick == 8
        call({ 0 => :play, 1 => :away }, number: state)
      end
    end
  end

  # Scenery up in every scene, which a `screen` line puts up again, with the maps at the first
  # and the painted tiles copied in, as it comes back from a painted screen.
  def always_up_scenery_game
    hall = the_hall
    built do
      screen :tiled
      image(:block, "#" => :red) { TILE }
      tiles :set, "#" => :block
      colors :ink, [:transparent, :white]
      canvas = list :canvas, capacity: 32, width: :byte
      repeat(32) { canvas.push 0 }
      box = tiles :box, from: canvas, count: 1, colors: :ink
      rooms = background :rooms, tiles: :set, map: { hall: hall, cave: hall }
      background :front, tiles: :box, map: [[1]]
      # Scrolled, so each way of putting it up reads where it is.
      rooms.scroll_to 3, 0
      tick = 0
      game_loop do
        tick += 1
        rooms.show_map :cave if tick == 2
        rooms.show_only_inside 0, 0, 100, 100 if tick == 3
        screen :bitmap if tick == 4
        screen :tiled if tick == 7
      end
    end
  end

  # Sprites moved on the pass that halts, on a console that places the sprites before the wait,
  # so `halt` places them, sorted through the list their drawn order is kept in.
  def halting_game
    VBlank.game("HALTS", consoles: %i[gbc]) do
      screen :tiled
      image(:block, "#" => :red) { TILE }
      hero = sprite(:hero, at: [10, 10], facing: { right: :block })
      guard = sprite(:guard, at: [14, 14], facing: { right: :block })
      draw_in_order hero, guard
      tick = 0
      game_loop do
        tick += 1
        if tick == 3
          hero.x = 100
          halt
        end
      end
    end.program(console: :gbc)
  end

  # A light with a shape of the game's own, shown as the game asks.
  def light_shown_now_game
    built do
      screen :tiled
      wide = 2
      light = spotlight at: [120, 80], radius: 20, outside: :nothing
      light.shape { |row| light.circle(row) + wide }
      game_loop do
        wide += 1
        light.show_now
      end
    end
  end
end
