# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# What the scenes below add to.
class SceneClassTotal
  attr_accessor :n

  def initialize = @n = 0
end

# A part a scene makes in its initialize, handed the scene.
class SceneClassCounter
  attr_reader :n

  def initialize(scene, by)
    @scene = scene
    @by = by
    @n = 0
  end

  def step = @n += @by
end

class SceneClassOne < VBlank::Scene
  def initialize(total)
    @total = total
    @counter = SceneClassCounter.new(self, 1)
    @passes = 0
  end

  def update
    @passes += 1
    @total.n += @counter.step + @passes
  end
end

class SceneClassTwo < VBlank::Scene
  def initialize(total)
    @total = total
    @counters = Array.new(2) { |at| SceneClassCounter.new(self, (at + 1) * 100) }
  end

  def update
    @counters.each { |counter| @total.n += counter.step }
  end
end

# A swimmer a scene makes: a sprite of its own, moved each pass, that beeps when A goes down.
class SceneClassSwimmer
  def initialize(game, name, x)
    @game = game
    @sprite = game.sprite(name, at: [x, 40])
    @step = 1
  end

  def swim
    @sprite.x += @step
    @step = -@step if @sprite.x > 200 || @sprite.x < 4
    @game.beep :blip if @game.pressed(:a)
  end
end

# The sea: two swimmers, and B leaves for the shore.
class SceneClassSea < VBlank::Scene
  def initialize(where)
    @where = where
    @swimmers = [SceneClassSwimmer.new(self, :fish, 10), SceneClassSwimmer.new(self, :eel, 100)]
  end

  def update
    @swimmers.each(&:swim)
    @where.n = 1 if pressed(:b)
  end
end

# The shore: a crab of its own, and B goes back to the sea.
class SceneClassShore < VBlank::Scene
  def initialize(where)
    @where = where
    @crab = SceneClassSwimmer.new(self, :crab, 60)
  end

  def update
    @crab.swim
    @where.n = 0 if pressed(:b)
  end
end

# A scene that runs another scene's update from its own.
class SceneClassOuter < VBlank::Scene
  def initialize(inner) = @inner = inner
  def update = @inner.update
end

# A scene that makes another scene with `new` in its initialize.
class SceneClassHoldsAScene < VBlank::Scene
  def initialize = @inner = SceneClassTally.new(1)
  def update = @inner.update
end

# A scene that draws in its initialize, which runs while the game is built.
class SceneClassDrawsInSetup < VBlank::Scene
  def initialize = fill_rect(0, 0, 8, 8, :red)
  def update = nil
end

# A scene with nothing to do each pass.
class SceneClassWithNoUpdate < VBlank::Scene
  def initialize = @n = 0
end

# A scene that keeps its numbers in instance variables of its own.
# A scene that hands a block on to a method of its own.
class SceneClassOwnBlock < VBlank::Scene
  attr_reader :n

  def initialize
    @counters = [SceneClassCounter.new(self, 2), SceneClassCounter.new(self, 7)]
    @n = 0
  end

  def each_counter = @counters.each { |counter| yield counter }
  def step_all(&) = each_counter(&)

  def update
    step_all { |counter| counter.step }
    @n = @counters[0].n + @counters[1].n
  end
end

# A scene whose Array the game changes.
class SceneClassChangesAnArray < VBlank::Scene
  attr_reader :counts

  def initialize = @counts = [0, 0]
  def update = @counts[0] += 1
end

# Scene classes made as the test runs.
module SceneClassTestKinds
  # A scene class with no name, made new each time, as a class made with Class.new and kept in no constant is.
  def self.unnamed
    Class.new(VBlank::Scene) do
      attr_reader :n

      def initialize = @n = 5
      def update = @n += 3
    end
  end
end

# A scene that stops the game as Ruby stops, on its third pass.
class SceneClassStops < VBlank::Scene
  def initialize = @passes = 0

  def update
    @passes += 1
    raise "too many passes" if @passes == 3
  end
end

# A scene that asks for its game in update.
class SceneClassAsksItsGame < VBlank::Scene
  def update = game
end

class SceneClassTally < VBlank::Scene
  attr_reader :n

  def initialize(by)
    @by = by
    @n = by * 10
    @passes = 0
  end

  def update
    @passes += 1
    @n += @by * @passes
  end
end

# A title that hands over on its third pass, and a scene with a sprite of its own that notes the pass it first ran on.
class SceneClassHandsOver < VBlank::Scene
  def initialize(state, step)
    @state = state
    @step = step
  end

  def update
    @state.n = 1 if @step.n == 2
  end
end

class SceneClassNotesItsStart < VBlank::Scene
  def initialize(step, began)
    @step = step
    @began = began
    sprite :block, at: [40, 40]
  end

  def update
    @began.n = @step.n if @began.n == -1
  end
end

# A scene class whose every scene counts its passes in a number of its own, and asks the game's verbs in update.
class SceneClassCounted < VBlank::Scene
  attr_reader :n

  def initialize(by)
    @by = by
    @n = 0
  end

  def update
    @n += @by
    every(2) { @n += 100 }
  end

  def done? = @n > 300
end

# A scene whose initialize makes a background and bends its rows by a number its update changes.
class SceneClassBent < VBlank::Scene
  def initialize
    @slide = 0
    logo = background :logo, tiles: :stripes, map: Array.new(20) { "#" * 30 }
    logo.scroll_each_row { |row| row >= 40 ? @slide : 0 }
  end

  def update = @slide += 1
end

# A scene written as a class: its initialize is setup, run as Ruby while the game is built, and its update is the
# scene's body, played each pass the scene is up.
class TestSceneClasses < Minitest::Test
  include RubyAnswers

  # A bend declared in initialize is asked each row as the screen is drawn, so the rows slide as update changes the number.
  def test_a_bend_declared_in_initialize_follows_the_number_update_changes
    bar_rows = lambda do |passes|
      program = built_program(:compiled) do
        screen :tiled
        image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
        tiles :stripes, "#" => :bar
        title = scene SceneClassBent
        game_loop { title.update }
      end
      screen = game_player.run(program, frames: passes).screen
      [10, 60].map { |y| (0...12).map { |x| screen.pixel(x, y).to_i.zero? ? "." : "R" }.join }
    end
    first = bar_rows.call(2)
    later = bar_rows.call(5)
    assert_equal ["RR......RR.."] * 2, [first.first, later.first], "above the split line the bars sit as drawn"
    refute_equal first.last, later.last, "below the split line the bars slid as update changed the number"
  end

  def test_two_scene_classes_answer_as_ruby_does
    agrees("scene SceneClassOne, scene SceneClassTwo", reads: %i[m k], passes: 7, on: COMPILER) do
      total = SceneClassTotal.new
      k = m = 0
      one = scene SceneClassOne, total
      two = scene SceneClassTwo, total
      current = one
      game_loop do
        k += 1
        current.update
        current = two if k == 3
        m = total.n
      end
    end
  end

  # Two scenes of one class are two scenes; one's method is asked from the game loop; a verb with a block runs in update.
  def test_two_scenes_of_one_class_and_a_method_asked_of_one
    agrees("scene SceneClassCounted twice", reads: %i[m n k], passes: 9, on: COMPILER) do
      k = m = n = 0
      slow = scene SceneClassCounted, 1
      fast = scene SceneClassCounted, 50
      current = fast
      game_loop do
        k += 1
        current.update
        current = slow if fast.done?
        m = slow.n
        n = fast.n
      end
    end
  end

  # The scene's own numbers go back as its initialize left them; the other scene's stay.
  def test_start_over_a_scene_puts_its_numbers_back
    agrees("start_over tally", reads: %i[m n k], passes: 9, on: COMPILER) do
      k = m = n = 0
      tally = scene SceneClassTally, 3
      other = scene SceneClassTally, 5
      game_loop do
        k += 1
        k.odd? ? tally.update : other.update
        start_over tally if k == 6
        m = tally.n
        n = other.n
      end
    end
  end

  # Only the scene's own numbers go back. A part it made in its initialize, whose field update changes, is not the
  # scene's: the game or another scene may hold it too.
  def test_start_over_a_scene_whose_part_changes_is_refused
    refused("start_over one", /`start_over` or `keep part:` in a game where setup makes a field the game changes \(`@n`\)/, on: :compiled) do
      k = 0
      one = scene SceneClassOne, SceneClassTotal.new
      game_loop do
        k += 1
        one.update
        start_over one if k == 3
      end
    end
  end

  # An Array the scene made in its initialize, and only it reaches, goes back with the scene.
  def test_start_over_a_scene_puts_back_an_array_it_made
    agrees("start_over counting", reads: %i[m k], passes: 8, on: COMPILER) do
      k = m = 0
      counting = scene SceneClassChangesAnArray
      game_loop do
        k += 1
        counting.update
        start_over counting if k == 3
        m = counting.counts[0]
      end
    end
  end

  # A save that keeps a scene whole keeps its own numbers: a load puts back what the save held.
  def test_keep_part_keeps_a_scenes_numbers
    player = played_game(9, :compiled) do
      k = 0
      m = 0
      tally = scene SceneClassTally, 3
      files = save_data(:game) { keep part: tally }
      game_loop do
        k += 1
        tally.update
        files[0].save if k == 3
        files[0].load if k == 7
        m = tally.n
      end
    end
    # 30, then 3, 6, 9 more on passes 1 to 3: 48 saved; 48 again after the load on pass 7, then 3 * 1 * 8 ... from the
    # scene's own count of passes, which the save kept as 3: pass 8 adds 12 and pass 9 adds 15.
    assert_equal 48 + 12 + 15, player[:m]
  end

  # One scene's parts show on a pass: a second update is a stop naming the line.
  def test_two_updates_in_one_pass_stop_the_game
    stops("one.update; two.update", /Two scenes ran `update` in one pass/, on: COMPILER) do
      total = SceneClassTotal.new
      one = scene SceneClassOne, total
      two = scene SceneClassTwo, total
      game_loop do
        one.update
        two.update
      end
    end
  end

  # A `case` that runs one scene's update in each branch runs one a pass, so the build warns of no stop: the check is the
  # compiler's own, as a check of a place in an Array is, and stops the game only where two run.
  def test_a_case_that_picks_one_scene_a_pass_warns_of_no_stop
    game = proc do
      total = SceneClassTotal.new
      one = scene SceneClassOne, total
      two = scene SceneClassTwo, total
      k = 0
      game_loop do
        k += 1
        case k % 2
        when 0 then one.update
        when 1 then two.update
        end
      end
    end
    evaluated = VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game))
    found = VBlank::IR::ProgramChecks.findings_for!(evaluated.program, checks: evaluated.checks)
    assert_empty found.warnings.map(&:message).grep(/Two scenes ran/)
  end

  def test_a_scene_run_from_another_scenes_update_is_refused
    refused("@inner.update", /`update` of a scene inside another scene.s `update` or a `func` cannot run on the console/, on: :compiled) do
      total = SceneClassTotal.new
      outer = scene SceneClassOuter, scene(SceneClassOne, total)
      game_loop { outer.update }
    end
  end

  def test_a_scene_made_with_new_is_refused
    refused("SceneClassOne.new", /`SceneClassOne.new` makes a scene outside a `scene` line.*write `scene SceneClassOne`/, on: :compiled) do
      one = SceneClassOne.new(SceneClassTotal.new)
      game_loop { one.update }
    end
  end

  def test_the_old_front_end_refuses_a_scene_class
    refused("scene SceneClassOne", /Only the plain Ruby compiler builds a scene class.*plain_ruby: :compiled/, on: :rewritten) do
      one = scene SceneClassOne, SceneClassTotal.new
      game_loop { one.update }
    end
  end

  def test_a_block_given_to_the_scene_line_is_refused
    refused("scene SceneClassTally { }", /`scene SceneClassTally` is given a block.*move the block into `update`/, on: :compiled) do
      tally = scene(SceneClassTally, 1) { 1 }
      game_loop { tally.update }
    end
  end

  def test_update_given_arguments_is_refused
    refused("tally.update(1)", /`update` given arguments cannot run on the console yet/, on: :compiled) do
      tally = scene SceneClassTally, 1
      game_loop { tally.update(1) }
    end
  end

  def test_a_scene_made_inside_another_scenes_initialize_is_refused
    refused("SceneClassTally.new in initialize", /`SceneClassTally.new` makes a scene outside a `scene` line/, on: :compiled) do
      outer = scene SceneClassHoldsAScene
      game_loop { outer.update }
    end
  end

  # A scene's numbers are in the part open at its `scene` line, as any part's made there are.
  def test_start_over_a_part_puts_back_the_numbers_of_a_scene_made_in_it
    agrees("part :play; scene; start_over :play", reads: %i[m k], passes: 7, on: COMPILER) do
      k = m = 0
      part :play
      tally = scene SceneClassTally, 4
      game_loop do
        k += 1
        tally.update
        start_over :play if k == 4
        m = tally.n
      end
    end
  end

  # A class with no name is a scene too: the game never names a scene.
  def test_a_scene_class_with_no_name
    agrees("scene Class.new(VBlank::Scene)", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      unnamed = scene SceneClassTestKinds.unnamed
      game_loop do
        unnamed.update
        m = unnamed.n
      end
    end
  end

  def test_a_block_handed_on_to_a_scenes_own_method
    agrees("each_counter(&)", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      counted = scene SceneClassOwnBlock
      game_loop do
        counted.update
        m = counted.n
      end
    end
  end

  def test_ruby_stopping_in_update_stops_the_game
    stops("raise in update", /too many passes/, passes: 4, on: COMPILER) do
      stopping = scene SceneClassStops
      game_loop { stopping.update }
    end
  end

  def test_the_answer_of_update_is_refused
    refused("m = tally.update", /The answer of `update` cannot run on the console yet/, on: :compiled) do
      m = 0
      tally = scene SceneClassTally, 1
      game_loop { m = tally.update }
    end
  end

  # The game is the scene's to hand verbs to, and no value of the game's.
  def test_a_scene_asking_for_its_game_in_update_is_refused
    refused("game in update", /`game` on SceneClassAsksItsGame cannot run on the console yet/, on: :compiled) do
      asks = scene SceneClassAsksItsGame
      game_loop { asks.update }
    end
  end

  def test_a_scene_class_needs_an_update
    refused("SceneClassWithNoUpdate", /names a class with no `update`/, on: :compiled) do
      scene SceneClassWithNoUpdate
      game_loop { wait_vblank }
    end
  end

  def test_initialize_cannot_draw
    refused("fill_rect in initialize", /A line in the `initialize` of SceneClassDrawsInSetup draws.*`initialize` runs one time.*put the line in `update`/m, on: :compiled) do
      screen :bitmap
      drawn = scene SceneClassDrawsInSetup
      game_loop { drawn.update }
    end
  end

  def test_a_scene_never_run_is_refused
    refused("scene SceneClassOne, never run", /`scene SceneClassOne` at .* makes a scene whose `update` the game loop never runs/, on: :compiled) do
      scene SceneClassOne, SceneClassTotal.new
      game_loop { wait_vblank }
    end
  end

  # A press of A on these frames beeps, and of B changes the scene.
  KEYS = { 4 => [:a], 9 => [:b], 14 => [:a], 21 => [:b], 27 => [:a], 33 => [:b] }.freeze
  PASSES = 40

  # The answer key is what the game's keys say: B changes the scene and A beeps, so the scene on screen and the beeps of each
  # pass follow from KEYS. A scene's sprites are painted in the gap after its `update` runs, from the pass before: the sea shows from
  # the second pass, and a press of B on pass n shows the shore from pass n + 2. Nothing shows on the first two passes.
  SHOWN_AFTER_PASSES = 2

  # Which scene shows on each pass of the run: :none, :sea or :shore.
  private def expected_scenes
    switches = KEYS.select { |_pass, buttons| buttons.include?(:b) }.keys
    Array.new(PASSES) do |pass|
      next :none if pass < SHOWN_AFTER_PASSES

      switches.count { |at| at + SHOWN_AFTER_PASSES <= pass }.even? ? :sea : :shore
    end
  end

  # The scene on screen on each pass, read off the picture: the fish are the sea's and the crab the shore's.
  private def scenes_shown(wait: false, pausing: false)
    colors = { fish: shown(:red), crab: shown(:blue) }
    scenes = []
    seen = scene_classes_seen(wait, pausing: pausing) do |player|
      on_screen = colors.select { |_name, color| (0...240).any? { |x| player.screen.pixel(x, 44) == color } }.keys
      scenes << { [] => :none, [:fish] => :sea, [:crab] => :shore }.fetch(on_screen)
    end
    [scenes, seen]
  end

  # The beeps are those of the presses of A, one pass each, after the sound's own start on the first pass.
  private def beeps_of(seen)
    seen.each_index.select { |pass| !seen[pass][1].empty? && pass.positive? }
  end

  def test_scene_classes_show_their_scene_and_beep_as_the_keys_say
    scenes, seen = scenes_shown
    assert_equal expected_scenes, scenes
    assert_equal KEYS.select { |_pass, buttons| buttons.include?(:a) }.keys, beeps_of(seen)
  end

  # A wait the game writes before the scene runs shows the scene of the pass before, as a `case` shows its scene: a game
  # that writes its own waits (`frame_sync: :manual`) writes one there. The same scenes show, and the same beeps sound.
  def test_a_wait_before_update_shows_the_scene_before
    scenes, seen = scenes_shown(wait: true)
    assert_equal expected_scenes, scenes
    assert_equal beeps_of(scenes_shown.last), beeps_of(seen)
  end

  # Passes that run no scene's update, several in a row, leave the scene that ran last on screen, as a `case` not run
  # leaves its scene: a pause does not blank the screen, and nothing moves until the updates run again.
  PAUSED = (15...20)

  def test_passes_with_no_update_keep_the_last_scene_shown
    scenes, seen = scenes_shown(pausing: true)
    assert_equal expected_scenes, scenes
    frames = seen.map(&:first)
    PAUSED.each { |pass| assert_equal frames[PAUSED.first], frames[pass + 1], "pass #{pass + 1} moved while no update ran" }
    refute_equal frames[PAUSED.last + 1], frames[PAUSED.last + 2], "it never moves again"
  end

  # The fish are the sea's and the crab is the shore's: each shows, and never in the same picture.
  # The scene line takes a scene block's settings, `loads_first:` among them: the scene taking over on pass 3 has its
  # pictures put up on that pass and starts its work on the next, as a scene block given it does.
  def test_a_scene_line_given_loads_first
    assert_equal [4, 3], [true, false].map { |loads| game_player.run(handing_over_to_a_class(loads), frames: 8)[:began] }
  end

  private def handing_over_to_a_class(loads)
    built_program(:compiled) do
      screen :tiled
      image(:block, "#" => :red) { "########\n" * 8 }
      state = SceneClassTotal.new
      step = SceneClassTotal.new
      start = SceneClassTotal.new
      start.n = -1
      title = scene SceneClassHandsOver, state, step
      play = scene SceneClassNotesItsStart, step, start, loads_first: loads, fast: false
      began = -1
      game_loop do
        if state.n == 0
          title.update
        else
          play.update
        end
        step.n += 1
        began = start.n
      end
    end
  end

  def test_a_scenes_parts_show_in_that_scene_alone
    colors = { fish: shown(:red), crab: shown(:blue) }
    seen = []
    scene_classes_seen { |player| seen << colors.transform_values { |color| (0...240).any? { |x| player.screen.pixel(x, 44) == color } } }
    assert(seen.any? { |each| each[:fish] }, "the fish show in the sea")
    assert(seen.any? { |each| each[:crab] }, "the crab shows on the shore")
    refute(seen.any? { |each| each[:fish] && each[:crab] }, "the crab shows in the sea")
  end

  # The block a game hands `screens_and_swimmers`: the screen, the sound and the swimmers' pictures.
  def self.screens_and_swimmers(game)
    game.instance_eval do
      screen :tiled, backdrop: :black
      enable_sound
      define_sound :blip, frequency: 440
      { fish: :red, eel: :green, crab: :blue }.each { |name, color| image(name, "#" => color) { "########\n" * 8 } }
    end
  end

  private def scene_classes_seen(wait = false, pausing: false, &each_frame)
    passes_seen(each_frame, wait: wait) do
      TestSceneClasses.screens_and_swimmers(self)
      where = SceneClassTotal.new
      sea = scene SceneClassSea, where
      shore = scene SceneClassShore, where
      k = 0
      game_loop do
        wait_vblank if wait
        k += 1
        current = where.n.zero? ? sea : shore
        current.update unless pausing && k >= 15 && k < 20
      end
    end
  end

  # The picture and the sound of each pass of +game+ built on the compiler, the player handed to
  # +each_frame+ too where it is given.
  private def passes_seen(each_frame = nil, wait: false, &game)
    seen = []
    heard = 0
    player = game_player
    player.input_each_frame { |at| KEYS.fetch(at, []) }
    player.each_vblank do
      each_frame&.call(player)
      seen << [player.screen.shown.hash, player.audio.drop(heard)]
      heard = player.audio.size
    end
    player.run(wait ? built_waiting(game) : built_program(:compiled, &game), frames: PASSES)
    seen
  end

  # +game+ built on the compiler with `frame_sync: :manual`, so the game's own `wait_vblank` is the only wait of a pass.
  private def built_waiting(game)
    evaluated = VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game), options: VBlank::Cartridge::Options.new(frame_sync: :manual))
    program = evaluated.program
    errors = VBlank::IR::ProgramChecks.findings_for!(program, checks: evaluated.checks).errors
    raise VBlank::BuildError, errors.map(&:message).join("\n") unless errors.empty?

    program
  end
end
