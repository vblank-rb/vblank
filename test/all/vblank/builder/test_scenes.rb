# frozen_string_literal: true

require "test_helper"
require "differential"
require "ruby_answers"

# Scenes, the dispatch that picks one (a plain `case`, or `call` with a Hash), and routines declared from inside another
# routine's body, played on every run. That each of them builds into the Advance's cartridge and
# does the same on its console, read in the emulator, is in
# test/lowering/gba/vblank/builder/test_scenes_cartridge.rb, which plays the games kept here in
# ScenesGames.
module ScenesGames
  include SharedConstants # Builder, which the game below names from inside the module

  # The same guarantee where it is hardest to keep: the scene that runs changes the
  # state, which is what a scene ordinarily does on its last line. Scenes are numbered
  # in the order a player meets them, so an ordinary transition goes FORWARD — to a
  # clause the dispatch has not reached yet. Each scene here hands on to the next, so a
  # dispatch that answered the new value would run the whole table in one pass.
  #
  # One pass, one scene body: nothing but the first counter moves.
  private def handing_on_game(builder)
    builder.instance_eval do
      screen :bitmap
      state = var :state, 0 # `var`: `call` above the loop finds no plain number by name
      ran_first = 0
      ran_second = 0
      ran_third = 0
      scene(:first)  { ran_first += 1;  state = 1 }
      scene(:second) { ran_second += 1; state = 2 }
      scene(:third)  { ran_third += 1 }

      call({ 0 => :first, 1 => :second, 2 => :third }, number: :state)
      halt
    end
  end

  OVER = 2 # The state the last of #three_screens is up for

  # Three screens picked by a number, each handing on to the next on a pass the loop counts, the
  # last named by a constant. +pick+ is how the scene is picked: a plain Ruby `case`
  # (`:plain_case`), or `call` with a Hash built while the cartridge is made (`:hash`), with an
  # `if` and a loop. The title has a sprite of its own, shown only while it is up.
  private def three_screens(pick:)
    builder = Builder.new
    builder.instance_eval do
      screen :tiled
      image(:block, "#" => :red) { "########\n" * 8 }
      state = 0
      step = 0
      ran_title = 0
      ran_play = 0
      ran_over = 0
      scene(:title) do
        sprite :block, at: [40, 40]
        ran_title += 1
        state = 1 if step == 2
      end
      scene(:play) do
        ran_play += 1
        state = OVER if step == 5
      end
      scene(:over) do
        ran_over += 1
        state = 0 if step == 8
      end
      case pick
      when :hash
        screens = { 0 => :title }
        [[1, :play], [OVER, :over]].each { |number, name| screens[number] = name }
        screens[OVER + 1] = :play if pick == :never
        game_loop do
          call screens, number: state
          step += 1
        end
      when :hash_in_loop
        # The Hash written in the game loop, a key added by a test Ruby answers while building: names
        # the game picks a routine by, which stay Ruby's own Hash.
        over_too = true
        game_loop do
          rooms = { 0 => :title, 1 => :play }
          rooms[OVER] = :over if over_too
          call rooms, number: state
          step += 1
        end
      when :plain_case
        game_loop do
          case state
          when 0 then call :title
          when 1 then call :play
          when OVER then call :over
          end
          step += 1
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  # A title, then a game over shown for two states in turn, 1 and then 2, with a sprite of its
  # own. +pick+ is how the game over is picked: by both numbers in one `when`
  # (`:one_scene_by_case`), by two keys of a Hash (`:one_scene_by_hash`), or, the answer key, as
  # two scenes of the same content, one for each number (`:two_scenes`). +kind+ is the screen's:
  # a sprite on a painted one is painted into the picture by the game, which keeps it off while
  # its scene is away in a way of its own.
  private def game_over_for_two_states(pick:, kind: :tiled)
    builder = Builder.new
    builder.instance_eval do
      screen kind
      image(:block, "#" => :red) { "########\n" * 8 }
      state = 0
      step = 0
      scene(:title) { state = 1 if step == 2 }
      scene(:over) do
        sprite :block, at: [40, 40]
        state = 2 if step == 5
        state = 0 if step == 8
      end
      case pick
      when :one_scene_by_case
        game_loop do
          case state
          when 0 then call :title
          when 1, 2 then call :over
          end
          step += 1
        end
      when :one_scene_by_hash
        game_loop do
          call({ 0 => :title, 1 => :over, 2 => :over }, number: state)
          step += 1
        end
      when :two_scenes
        scene(:over_again) do
          sprite :block, at: [40, 40]
          state = 2 if step == 5
          state = 0 if step == 8
        end
        game_loop do
          case state
          when 0 then call :title
          when 1 then call :over
          when 2 then call :over_again
          end
          step += 1
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  # A routine declared the first time something asks for it: the outer one declares the
  # middle one inside its own body, and the middle one declares the inner one. Bodies are
  # built after the program block, so these declarations happen while other bodies are
  # being built — and each must still be built, or the call to it goes nowhere.
  private def declared_inside_game(builder)
    builder.instance_eval do
      ran_outer = 0
      ran_middle = 0
      ran_inner = 0
      func(:outer) do
        ran_outer += 1
        func(:middle) do
          ran_middle += 1
          func(:inner) { ran_inner += 1 }
          call :inner
        end
        call :middle
      end
      call :outer
      halt
    end
  end

  # A title that hands over on its third pass to :play, on a tiled screen. :play has a sprite
  # of its own, whose picture is copied into video memory as it takes over, and notes the
  # pass it first ran on.
  private def handing_over(loads_first:, first: 0)
    builder = Builder.new
    builder.instance_eval do
      screen :tiled
      image(:block, "#" => :red) { "########\n" * 8 }
      state = first
      step = 0
      began = -1
      scene(:title) { state = 1 if step == 2 }
      scene(:play, loads_first: loads_first) do
        sprite :block, at: [40, 40]
        began = step if began == -1
      end
      game_loop do
        call({ 0 => :title, 1 => :play }, number: :state)
        step += 1
      end
    end
    builder.finalize_program
    builder.program
  end
end

# What the Array of Structs of a test below holds: a name a game calls by.
NamedStep = Struct.new(:mode)

class TestScenes < Minitest::Test
  include RubyAnswers
  include ScenesGames
  include Differential

  # ========================================================================
  # The scene dispatch
  # ========================================================================

  def test_a_scene_that_hands_on_does_not_run_the_scene_it_hands_to
    builder = Builder.new
    handing_on_game(builder)
    builder.finalize_program
    ran = game_player.run(builder.program)

    assert_equal [1, 0, 0], [ran[:ran_first], ran[:ran_second], ran[:ran_third]],
                 "one pass should run one scene body, whatever that scene sets the state to"
    assert_equal 1, ran[:state], "the scene it handed on to runs on the NEXT pass"
  end

  # ========================================================================
  # A plain Ruby case that picks a scene
  # ========================================================================

  def test_scenes_picked_by_a_plain_case_run_one_a_pass_each_handing_on
    counts = ->(ran) { %i[ran_title ran_play ran_over state].map { |name| ran[name] } }
    by_plain_case = game_player.run(three_screens(pick: :plain_case), frames: 12)

    assert_equal [6, 3, 3, 0], counts.call(by_plain_case)
  end

  def test_a_scenes_sprite_shows_only_while_a_plain_case_has_it_up
    shown = lambda do |frames|
      player = game_player
      player.run(three_screens(pick: :plain_case), frames: frames)
      player.screen.pixel(44, 44)
    end

    refute_equal shown.call(2), shown.call(6), "the title's sprite goes when play takes over"
  end

  # A `call` of a name has an arm for every scene, so a name that is only ever a func's has one
  # for a scene it can never pick. What the scene shows follows the variable that can.
  def test_a_scenes_sprite_shows_where_a_call_of_a_funcs_name_comes_before_it
    built = VBlank.game("FUNCSFIRST", consoles: [game_console]) do
      screen :tiled
      image(:red_box, "#" => :red) { (["#" * 8] * 8).join("\n") }
      picked = :title
      step = :tick
      ticks = 0
      scene(:title) { sprite(:hero, at: [40, 40], facing: { right: :red_box }) }
      scene(:over) { picked = :title }
      func(:tick) { ticks += 1 }
      func(:tock) { step = :tick }
      game_loop do
        step = :tock if ticks == 90
        picked = :over if ticks == 90
        call step
        call picked
      end
    end

    assert_equal Color.resolve(:red), game_player.run(built.program(console: game_console), frames: 4).screen.pixel(44, 44)
  end

  # A scene called above the game loop, by a variable no game code writes, is on the screen
  # until the loop picks another, so a splash held by waits is seen.
  def test_a_splash_called_above_the_loop_shows_while_the_setting_up_waits
    built = VBlank.game("SPLASHHELD", consoles: [game_console]) do
      screen :tiled
      image(:red_box, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:green_box, "#" => :green) { (["#" * 8] * 8).join("\n") }
      scene(:splash) { sprite(:logo, at: [40, 40], facing: { right: :red_box }) }
      scene(:title) { sprite(:name, at: [60, 40], facing: { right: :green_box }) }
      scene(:play) {}
      first = :splash
      call first
      60.times { wait_vblank }
      mode = :title
      game_loop do
        call mode
        mode = :play
      end
    end

    logo = ->(frames) { game_player.run(built.program(console: game_console), frames: frames).screen.pixel(44, 44) }

    assert_equal Color.resolve(:red), logo.call(30), "the splash while the setting up waits"
    refute_equal Color.resolve(:red), logo.call(70), "the splash once the game loop has picked"
  end

  # Two places hold two names, and each call runs its scene: both show, as where the game loop
  # picks by two variables it writes.
  def test_two_calls_above_the_loop_by_two_places_show_both_scenes
    built = VBlank.game("TWOPLACES", consoles: [game_console]) do
      screen :tiled
      image(:red_box, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:green_box, "#" => :green) { (["#" * 8] * 8).join("\n") }
      scene(:left) { sprite(:one, at: [40, 40], facing: { right: :red_box }) }
      scene(:right) { sprite(:two, at: [60, 40], facing: { right: :green_box }) }
      m1 = :left
      m2 = :right
      call m1
      call m2
      game_loop {}
    end

    assert_both_boxes_shown(built)
  end

  def test_two_calls_above_the_loop_by_two_vars_show_both_scenes
    built = VBlank.game("TWOVARS", consoles: [game_console]) do
      screen :tiled
      image(:red_box, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:green_box, "#" => :green) { (["#" * 8] * 8).join("\n") }
      scene(:left) { sprite(:one, at: [40, 40], facing: { right: :red_box }) }
      scene(:right) { sprite(:two, at: [60, 40], facing: { right: :green_box }) }
      m1 = var(:first_pick, :left)
      m2 = var(:second_pick, :right)
      call m1
      call m2
      game_loop {}
    end

    assert_both_boxes_shown(built)
  end

  private def assert_both_boxes_shown(built)
    screen = game_player.run(built.program(console: game_console), frames: 4).screen
    assert_equal [Color.resolve(:red), Color.resolve(:green)], [screen.pixel(44, 44), screen.pixel(64, 44)]
  end

  # A name read from an Array of Structs may be any, as far as the build can tell, so it refuses
  # no line that picks a scene for it.
  def test_a_name_read_from_an_array_of_structs_is_picked_beside_a_case
    built = VBlank.game("STRUCTNAMES", consoles: [game_console]) do
      screen :tiled
      image(:red_box, "#" => :red) { (["#" * 8] * 8).join("\n") }
      steps = [NamedStep.new(:tick), NamedStep.new(:tock)]
      step = :tick
      last = :title
      ticks = 0
      state = 0
      at = 0
      scene(:title) { sprite(:hero, at: [40, 40], facing: { right: :red_box }) }
      scene(:over) {}
      func(:tick) { ticks += 1 }
      func(:tock) { ticks += 2 }
      game_loop do
        step = steps[at].mode
        case state
        when 0 then call :title
        when 1 then call :over
        end
        call step
        at = (at + 1) & 1
        state = (state + 1) & 1 if ticks > 100
        last = :over if last == :title && ticks > 100
      end
    end

    assert_equal Color.resolve(:red), game_player.run(built.program(console: game_console), frames: 4).screen.pixel(44, 44)
  end

  # The colours of a box in each of two scenes, after a game whose setting up the block writes.
  private def boxes_of_two_scenes(title, &setup)
    built = VBlank.game(title, consoles: [game_console]) do
      screen :tiled
      image(:red_box, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:green_box, "#" => :green) { (["#" * 8] * 8).join("\n") }
      scene(:left) { sprite(:one, at: [40, 40], facing: { right: :red_box }) }
      scene(:right) { sprite(:two, at: [60, 40], facing: { right: :green_box }) }
      instance_exec(&setup)
    end
    screen = game_player.run(built.program(console: game_console), frames: 4).screen
    [screen.pixel(44, 44), screen.pixel(64, 44)]
  end

  # ========================================================================
  # call with a Hash of numbers to scenes
  # ========================================================================

  def test_scenes_picked_from_a_hash_play_as_with_a_plain_case
    counts = ->(ran) { %i[ran_title ran_play ran_over state].map { |name| ran[name] } }
    by_plain_case = game_player.run(three_screens(pick: :plain_case), frames: 12)
    by_hash = game_player.run(three_screens(pick: :hash), frames: 12)

    assert_equal counts.call(by_plain_case), counts.call(by_hash)
  end

  def test_scenes_picked_from_a_hash_made_in_the_game_loop_play_as_with_a_plain_case
    counts = ->(ran) { %i[ran_title ran_play ran_over state].map { |name| ran[name] } }
    by_plain_case = game_player.run(three_screens(pick: :plain_case), frames: 12)
    by_hash = game_player.run(three_screens(pick: :hash_in_loop), frames: 12)

    assert_equal counts.call(by_plain_case), counts.call(by_hash)
  end

  def test_a_scenes_sprite_shows_only_while_a_hash_has_it_up
    shown = lambda do |pick, frames|
      player = game_player
      player.run(three_screens(pick: pick), frames: frames)
      player.screen.pixel(44, 44)
    end

    assert_equal [shown.call(:plain_case, 2), shown.call(:plain_case, 6)], [shown.call(:hash, 2), shown.call(:hash, 6)]
  end

  def test_a_scene_picked_by_two_keys_of_a_hash_shows_its_sprite_for_both
    assert_equal game_over_pictures(:two_scenes, :tiled), game_over_pictures(:one_scene_by_hash, :tiled)
  end

  # A scene is picked by a game variable, which everything that asks which scene is up reads.
  def test_a_hash_of_scenes_picked_by_a_working_out_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      Builder.new.instance_eval do
        state = 0
        scene(:title) { state = 1 }
        game_loop { call({ 1 => :title }, number: state + 1) }
      end
    end

    assert_match(/game variable/, error.message)
  end

  def test_a_hash_of_scenes_picked_by_an_item_or_from_two_keys_says_to_keep_it_in_a_variable
    { item: [{ 1 => :title }, ->(at) { [1, at][at] }], two_keys: [{ 1 => :title, 2 => :play }, ->(at) { at + 1 }] }.each do |way, (routines, number)|
      error = assert_raises(ArgumentError, way.to_s) do
        VBlank.build("PICKED", console: :gba, out: nil, err: nil) do
          screen :tiled
          at = 0
          scene(:title) { at = 1 }
          scene(:play) { at = 0 }
          game_loop { call(routines, number: number.call(at)) }
        end
      end

      assert_match(/keep the number in a game variable/, error.message, way.to_s)
    end
  end

  # A line refused in one reading is refused in the next, though the game shows enough to build.
  def test_a_hash_of_scenes_picked_by_an_item_is_refused_in_a_game_with_a_sprite
    error = assert_raises(ArgumentError) do
      number = ->(at) { [1, at][at] }
      VBlank.build("PICKED", console: :gba, out: nil, err: nil) do
        screen :tiled
        image(:dot, "#" => :red) { (["########"] * 8).join("\n") }
        sprite :dot, at: [0, 0]
        at = 0
        scene(:title) { at = 1 }
        game_loop { call({ 1 => :title }, number: number.call(at)) }
      end
    end

    assert_match(/keep the number in a game variable/, error.message)
  end

  def test_a_hash_of_scenes_and_funcs_together_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      builder = Builder.new
      builder.instance_eval do
        state = 0
        scene(:title) { state = 1 }
        func(:reset) { state = 0 }
        game_loop { call({ 0 => :title, 1 => :reset }, number: state) }
      end
      builder.finalize_program
    end

    assert_match(/scenes and other routines together/, error.message)
  end

  # Unlike a plain `case`, a Hash can name scenes declared below it: it is made the dispatch once
  # every scene is declared.
  def test_a_hash_naming_scenes_declared_below_it_picks_them
    builder = Builder.new
    builder.instance_eval do
      state = 0
      ran_title = 0
      ran_play = 0
      game_loop { call({ 0 => :title, 1 => :play }, number: state) }
      scene(:title) do
        ran_title += 1
        state = 1
      end
      scene(:play) { ran_play += 1 }
    end
    builder.finalize_program
    ran = game_player.run(builder.program, frames: 4)

    assert_equal [1, 3], [ran[:ran_title], ran[:ran_play]]
  end

  # A scene declared inside another scene's body is declared only as that body is built, after
  # the Hash is made the dispatch. It is picked all the same.
  def test_a_hash_picks_a_scene_declared_inside_another_scenes_body
    builder = Builder.new
    builder.instance_eval do
      state = 0
      ran_menu = 0
      ran_options = 0
      scene(:menu) do
        ran_menu += 1
        state = 1
        scene(:options) { ran_options += 1 }
      end
      game_loop { call({ 0 => :menu, 1 => :options }, number: state) }
    end
    builder.finalize_program
    ran = game_player.run(builder.program, frames: 4)

    assert_equal [1, 3], [ran[:ran_menu], ran[:ran_options]]
  end

  def test_a_hash_naming_a_scene_never_declared_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      builder = Builder.new
      builder.instance_eval do
        state = 0
        scene(:menu) { state = 1 }
        game_loop { call({ 0 => :menu, 1 => :options }, number: state) }
      end
      builder.finalize_program
    end

    assert_match(/scene :options is picked but never declared/, error.message)
  end

  # `number:` named by the variable's name gets the checks the variable itself gets.
  def test_a_hash_of_scenes_picked_by_a_variable_of_names_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      builder = Builder.new
      builder.instance_eval do
        var :mode, :title # `var`: the refusal is about its handle's names
        scene(:title) {}
        scene(:play) {}
        game_loop { call({ 0 => :title, 1 => :play }, number: :mode) }
      end
      builder.finalize_program
    end

    assert_match(/holds names/, error.message)
  end

  def test_a_hash_of_scenes_picked_by_a_name_that_is_no_variable_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      builder = Builder.new
      builder.instance_eval do
        var :state, 0 # `var`: a refusal above the loop
        scene(:title) {}
        game_loop { call({ 0 => :title }, number: :stat) }
      end
      builder.finalize_program
    end

    assert_match(/no variable :stat/, error.message)
  end

  # A `case` on a Symbol is plain Ruby, answered while the game is built: :state is not 0, so
  # nothing is picked and no dispatch is made.
  def test_a_plain_case_on_a_symbol_does_not_pick_a_scene
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      Builder.new.instance_eval do
        var :state, 0 # `var`: a refusal above the loop
        scene(:title) {}
        game_loop do
          case :state
          when 0 then call :title
          end
        end
      end
    end

    assert_match(/cannot run a scene/, error.message)
    assert_match(/not a Symbol/, error.message)
  end

  def test_a_func_declared_after_a_hash_with_a_scenes_name_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      builder = Builder.new
      builder.instance_eval do
        state = 0
        scene(:title) { state = 0 }
        game_loop { call({ 0 => :title }, number: state) }
        func(:title) { state = 0 }
      end
      builder.finalize_program
    end

    assert_match(/both a scene and a func/, error.message)
  end

  # A `case` whose arms call funcs is the chain of tests it always was: one arm a pass, though
  # the func that runs hands on to the next value.
  def test_a_plain_case_that_calls_funcs_runs_one_arm_a_pass
    builder = Builder.new
    builder.instance_eval do
      state = 0
      ran_first = 0
      ran_second = 0
      func(:first) { ran_first += 1; state = 1 }
      func(:second) { ran_second += 1 }
      game_loop do
        case state
        when 0 then call :first
        when 1 then call :second
        end
      end
    end
    builder.finalize_program
    ran = game_player.run(builder.program, frames: 3)

    assert_equal [1, 2], [ran[:ran_first], ran[:ran_second]]
  end

  # A scene picked by two numbers is up for both, its sprite shown for each as it would be by
  # two scenes of the same content.
  def test_a_scene_picked_by_two_numbers_of_a_case_shows_its_sprite_for_both
    assert_sprite_shown_for_both_numbers(:tiled)
  end

  def test_a_scene_picked_by_two_numbers_paints_its_sprite_for_both
    assert_sprite_shown_for_both_numbers(:bitmap)
  end

  # The console's picture of the same game, while each number has the scene up.
  def test_a_scene_picked_by_two_numbers_shows_its_sprite_for_both_on_the_console
    %i[tiled bitmap].product(%i[one_scene_by_case one_scene_by_hash]).each do |kind, pick|
      assert_backends_agree(game_over_for_two_states(pick: pick, kind: kind), frames: [5, 8], name: "TWONUMS")
    end
  end

  private def assert_sprite_shown_for_both_numbers(kind)
    pictures = game_over_pictures(:two_scenes, kind)

    assert_equal pictures, game_over_pictures(:one_scene_by_case, kind)
    refute_equal pictures[:title], pictures[:first_number]
    assert_equal pictures[:first_number], pictures[:second_number]
  end

  # Where the game over's sprite stands, on the title, then while each of its two numbers has it
  # up: a pass late enough in each for the sprite drawn a frame behind to show.
  private def game_over_pictures(pick, kind)
    %i[title first_number second_number].zip([2, 5, 8]).to_h do |moment, frames|
      player = game_player
      player.run(game_over_for_two_states(pick: pick, kind: kind), frames: frames)
      [moment, player.screen.pixel(44, 44)]
    end
  end

  # A func declared below the `case`, named as a scene it picks, would have been what `call`
  # ran: the build stops rather than run the scene in its place.
  def test_a_func_declared_after_a_plain_case_with_a_scenes_name_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      builder = Builder.new
      builder.instance_eval do
        state = 0
        ran = 0
        scene(:title) { ran += 1 }
        game_loop do
          case state
          when 0 then call :title
          end
        end
        func(:title) do
          ran += 1000
          state = 0
        end
      end
      builder.finalize_program
    end

    assert_match(/both a scene and a func/, error.message)
  end

  # A `case` whose value is read is the chain of tests, so a scene called there is refused, not
  # made the dispatch with no value to give.
  def test_a_plain_case_whose_value_is_read_does_not_pick_a_scene
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      builder = Builder.new
      builder.instance_eval do
        state = 0
        scene(:title) { state = 0 }
        game_loop do
          picked = (case state
                    when 0 then call :title
                    end)
        end
      end
      builder.finalize_program
    end

    assert_match(/cannot run a scene/, error.message)
    assert_match(/value is used/, error.message)
  end

  # A scene is picked by a game variable. A `case` on a working-out is a chain of tests, and a
  # scene named there is a friendly error saying what to write.
  def test_a_scene_called_from_a_case_on_a_working_out_is_a_friendly_error
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      builder = Builder.new
      builder.instance_eval do
        state = 0
        scene(:title) { state = 1 }
        game_loop do
          case state + 1
          when 1 then call :title
          end
        end
      end
      builder.finalize_program
    end

    assert_match(/cannot run a scene/, error.message)
    assert_match(/worked out/, error.message)
  end

  # ========================================================================
  # scene loads_first: its pictures go up on a pass of their own
  # ========================================================================

  # The title hands over on pass 2, so :play takes over on pass 3. Its pictures are copied
  # on that pass, and its own work starts on pass 4, in a frame the copy has no part of.
  def test_a_scene_that_loads_first_starts_its_work_on_the_pass_after_it_takes_over
    assert_equal 4, game_player.run(handing_over(loads_first: true), frames: 8)[:began]
  end

  def test_a_scene_starts_its_work_on_the_pass_it_takes_over_unless_it_loads_first
    assert_equal 3, game_player.run(handing_over(loads_first: false), frames: 8)[:began]
  end

  # Up at power-on, nothing handed over to :play, and its copy is part of starting up: a game
  # counting frames from power-on has no hand-over it could move to make up a pass.
  def test_a_scene_that_loads_first_and_is_up_at_power_on_starts_its_work_on_the_first_pass
    assert_equal 0, game_player.run(handing_over(loads_first: true, first: 1), frames: 4)[:began]
  end

  def test_loads_first_that_is_not_true_or_false_is_a_friendly_error
    error = assert_raises(ArgumentError) { Builder.new.instance_eval { scene(:play, loads_first: 1) {} } }

    assert_match(/must be true or false/, error.message)
  end

  # ========================================================================
  # scene measure_holding: what the build holds while it measures the scene
  # ========================================================================

  def test_measure_holding_a_button_the_advance_does_not_have_is_a_friendly_error
    error = assert_raises(ArgumentError) { Builder.new.instance_eval { scene(:play, measure_holding: %i[b x]) {} } }

    assert_match(/:x/, error.message)
    assert_match(/buttons/, error.message)
  end

  def test_measure_holding_something_that_is_not_buttons_or_a_tape_is_a_friendly_error
    error = assert_raises(ArgumentError) { Builder.new.instance_eval { scene(:play, measure_holding: 3) {} } }

    assert_match(/tape/, error.message)
  end

  def test_measure_holding_a_tape_that_counts_passes_is_a_friendly_error
    tape = VBlank::Playthroughs::Tape.parse("vblank tape 1\nrecorded on: PASS 0x00000000\nstarts from: power-on\n" \
                                             "counts: passes\n\n2 b\n")
    error = assert_raises(ArgumentError) { Builder.new.instance_eval { scene(:play, measure_holding: tape) {} } }

    assert_match(/passes/, error.message)
  end

  # Nothing the game does changes: the word is about how the build measures it.
  def test_a_scene_measured_holding_a_button_plays_as_it_did
    builder = Builder.new
    builder.instance_eval do
      screen :bitmap
      state = 0
      n = 0
      scene(:play, measure_holding: %i[b]) { n += 1 }
      game_loop do
        state += 1 if pressed(:a) # a write, so that state is a number the game keeps
        call({ 0 => :play }, number: :state)
      end
    end
    builder.finalize_program

    assert_equal 3, game_player.run(builder.program, frames: 3)[:n]
  end

  # ========================================================================
  # func declared from inside another func's body
  # ========================================================================

  def test_a_func_declared_inside_another_func_body_is_built_however_deep
    builder = Builder.new
    declared_inside_game(builder)
    builder.finalize_program
    ran = game_player.run(builder.program)

    assert_equal [1, 1, 1], [ran[:ran_outer], ran[:ran_middle], ran[:ran_inner]]
  end

  # A scene's sprite is shown while the scene is up, which only a dispatch in the game loop's own code says, since a
  # routine's body is built after the scenes' gates are read. One inside a routine would leave the sprite on every pass.
  def test_a_scene_with_a_sprite_picked_inside_a_routine_is_refused
    error = assert_raises(ArgumentError) do
      built_program(:compiled) do
        screen :tiled
        image(:block, "#" => :red) { "########\n" * 8 }
        step = 0
        state = 0
        scene(:title) { state = 1 if step == 2 }
        scene(:play) do
          sprite :block, at: [40, 40]
          state = 0 if step == 6
        end
        func(:pick) do
          case state
          when 0 then call :title
          when 1 then call :play
          end
        end
        game_loop do
          call :pick
          step += 1
        end
      end
    end
    assert_match(/The scene :play is picked inside `func :pick`.*To fix this, put the `case` in the game loop/, error.message)
  end

  # What a scene shows is what its body declares that is its own (Builder::SceneParts::SCENES_OWN): its own screen line too.
  # A Hash given to `call` inside another scene's body is told to move that line.
  def test_a_scene_with_a_screen_of_its_own_picked_by_a_hash_inside_a_scene_is_refused
    error = assert_raises(ArgumentError) do
      built_program(:compiled) do
        screen :tiled
        image(:block, "#" => :red) { "########\n" * 8 }
        sprite :block, at: [0, 0]
        step = 0
        state = 0
        part = 0
        scene(:inner) { screen :bitmap }
        scene(:other) { step += 1 }
        scene(:outer) { call({ 0 => :inner, 1 => :other }, number: part) }
        game_loop do
          state += 1 if pressed(:a) # a write, so that state is a number the game keeps
          call({ 0 => :outer }, number: state)
          part = step % 2
        end
      end
    end
    assert_match(/The scene :inner is picked inside `scene :outer`.*To fix this, put the line that calls it \(`call \.\.\.`\) in the game loop/,
                 error.message)
  end

  # What a scene class's `scene` line hands its `initialize` means nothing to a scene block.
  def test_a_scene_block_given_more_than_its_name_is_refused
    error = assert_raises(ArgumentError) { Builder.new.instance_eval { scene(:title, 5, speed: 2) { wait_vblank } } }
    assert_match(/`scene :title` was given 5, speed: 2\. A scene block takes its name/, error.message)
  end
end
