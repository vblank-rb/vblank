# frozen_string_literal: true

require "test_helper"

# Where a name or a number that picks a scene is fixed while the game is built: a game with one
# scene, or with two and no line yet that changes between them. Each plays as the same game does
# with that line written, until START is pressed.
module StillScenes
  # The name a constant holds, for a game that calls the scene a constant names.
  START = :title
  HUD = :hud
  PAUSE = :pause
  STATE = 7

  # A part that keeps the scene the game is on, read through its reader.
  class Keeper
    def initialize(mode) = @mode = mode
    attr_reader :mode
  end

  # A game of a title, its sprite shown only while it is up, and a play screen with a sprite of
  # another colour. +pick+ is how the scene is picked, +changing+ whether a line changes to the play
  # screen on START, which nobody presses.
  private def two_screens(pick:, changing:)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :tiled
      image(:red_block, "#" => :red) { "########\n" * 8 }
      image(:green_block, "#" => :green) { "########\n" * 8 }
      title_passes = 0
      play_passes = 0
      scene(:title, loads_first: true) do
        sprite :red_block, at: [40, 40]
        title_passes += 1
      end
      scene(:play) do
        sprite :green_block, at: [40, 40]
        play_passes += 1
      end
      case pick
      when :name
        mode = :title
        game_loop do
          call mode
          mode = :play if changing && pressed(:start)
        end
      when :number_case
        state = 0
        game_loop do
          case state
          when 0 then call :title
          when 1 then call :play
          end
          state = 1 if changing && pressed(:start)
        end
      when :symbol_case
        mode = :title
        game_loop do
          case mode
          when :title then call :title
          when :play then call :play
          end
          mode = :play if changing && pressed(:start)
        end
      when :hash
        state = 0
        game_loop do
          call({ 0 => :title, 1 => :play }, number: state)
          state = 1 if changing && pressed(:start)
        end
      when :instance_variable
        @mode = :title
        game_loop do
          call @mode
          @mode = :play if changing && pressed(:start)
        end
      when :local_of_setup
        start = :title
        game_loop { call start }
      when :constant
        game_loop { call START }
      when :reader_of_a_part
        keeper = Keeper.new(:title)
        game_loop { call keeper.mode }
      when :local_of_the_pass
        game_loop do
          which = :title
          call which
        end
      when :constant_number
        game_loop do
          case Keeper.new(0).mode
          when 0 then call :title
          when 1 then call :play
          end
        end
      when :setting_leaves_one
        levels = setting(:levels, 1)
        state = 0
        game_loop do
          state = 1 if levels > 1 && pressed(:start)
          case state
          when 0 then call :title
          when 1 then call :play
          end
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  # What the screen shows and how often each scene has run after +frames+, the sprites' place
  # being at (44, 44).
  private def what_plays(pick:, changing:, frames:)
    player = game_player
    ran = player.run(two_screens(pick: pick, changing: changing), frames: frames)
    [ran[:title_passes], ran[:play_passes], player.screen.pixel(44, 44)]
  end

  private def assert_plays_as_the_changing_game(still:, changing: still)
    [1, 4].each do |frames|
      assert_equal what_plays(pick: changing, changing: true, frames: frames),
                   what_plays(pick: still, changing: false, frames: frames), "after #{frames} frames"
    end
    title_passes, play_passes, pixel = what_plays(pick: still, changing: false, frames: 4)

    assert_equal [4, 0, :red], [title_passes, play_passes, colour_of(pixel)]
  end

  private def colour_of(pixel) = %i[red green].find { |name| VBlank::Graphics::Color.resolve(name) == pixel }

  # A scene's sprite and a `func` picked by name, its call before or after the scene's.
  private def scene_beside_funcs_by_name(picked_by:, funcs_first:)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :tiled
      image(:red_block, "#" => :red) { "########\n" * 8 }
      mode = :title
      action = :walk
      steps = 0
      func(:walk) { steps += 1 }
      func(:run) { steps += 10 }
      scene(:title) { sprite :red_block, at: [40, 40] }
      scene(:play) {}
      game_loop do
        call action if funcs_first
        case picked_by
        when :name then call mode
        when :constant then call StillScenes::START
        end
        call action unless funcs_first
        action = :run if pressed(:a)
      end
    end
    builder.finalize_program
    builder.program
  end

  # A game on a painted screen with a title and a heads-up scene, whose game loop picks by +lines+.
  private def two_picks(lines)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap
      mode = :title
      hud = :hud
      state = 0
      other = 0
      passes = 0
      scene(:title) { passes += 1 }
      scene(:hud) { passes += 1 }
      scene(:pause) { passes += 1 }
      func(:pick_hud) { call StillScenes::HUD }
      game_loop do
        case lines
        when :either_side
          if pressed(:start)
            call StillScenes::PAUSE
          else
            call StillScenes::START
          end
        when :constant_beside_a_name
          call StillScenes::HUD
          call mode
        when :constant_in_a_func
          call mode
          call :pick_hud
        when :two_names
          call mode
          call hud
        when :two_cases
          case state
          when 0 then call :title
          end
          case other
          when 0 then call :hud
          end
        when :fixed_beside_a_changing_case
          call hud
          case state
          when 0 then call :title
          end
          state = 1 if pressed(:start)
        when :helper_given_two_names
          [StillScenes::START, StillScenes::HUD].each { |name| call name }
        end
      end
    end
    builder.finalize_program
  end

  # A title, a play screen and a screen of sounds, each with a sprite of its own but the play one,
  # beside a `case` that is switched off and calls the sounds screen. +main+ is what picks the other
  # screens, +from+ where the switch's number comes from, and +where+ the switched-off `case` is.
  private def beside_a_switched_off_case(main:, from:, where: :before)
    builder = VBlank::Builder.new(settings: {})
    builder.instance_eval do
      screen :tiled
      image(:red_block, "#" => :red) { "########\n" * 8 }
      image(:green_block, "#" => :green) { "########\n" * 8 }
      mode = :title
      state = 0
      debug = from == :setting ? setting(:debug, 0) : 0
      scene(:title) { sprite :red_block, at: [40, 40] }
      scene(:play) {}
      scene(:sounds) { sprite :green_block, at: [80, 40] }
      game_loop do
        if where == :before
          case debug
          when 1 then call :sounds
          end
        end
        case main
        when :name
          call mode
          mode = :play if pressed(:start)
        when :changing_case
          case state
          when 0 then call :title
          when 1 then call :play
          end
          state = 1 if pressed(:start)
        when :fixed_case
          case state
          when 0 then call :title
          when 1 then call :play
          end
        end
        if where == :after
          case debug
          when 1 then call :sounds
          end
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  # A game on a painted screen whose scene is picked by a `case` inside a `func`.
  private def picked_in_a_func(changing:)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap
      state = 0
      title_passes = 0
      scene(:title) do
        clear_screen :red
        title_passes += 1
      end
      func(:pick) do
        case state
        when 0 then call :title
        end
        state = 1 if changing && pressed(:start)
      end
      game_loop { call :pick }
    end
    builder.finalize_program
    builder.program
  end
end

class TestStillScenes < Minitest::Test
  include StillScenes

  def test_a_name_that_no_line_changes_runs_its_scene
    assert_plays_as_the_changing_game(still: :name)
  end

  def test_a_number_a_case_picks_by_that_no_line_changes_runs_its_scene
    assert_plays_as_the_changing_game(still: :number_case)
  end

  def test_a_symbol_a_case_picks_by_that_no_line_changes_runs_its_scene
    assert_plays_as_the_changing_game(still: :symbol_case)
  end

  def test_a_number_given_to_a_hash_that_no_line_changes_runs_its_scene
    assert_plays_as_the_changing_game(still: :hash)
  end

  def test_an_instance_variable_that_no_line_changes_runs_its_scene
    assert_plays_as_the_changing_game(still: :instance_variable)
  end

  def test_a_setting_that_leaves_one_scene_runs_it
    assert_plays_as_the_changing_game(still: :setting_leaves_one, changing: :number_case)
  end

  def test_a_name_from_a_local_of_setup_runs_its_scene
    assert_plays_as_the_changing_game(still: :local_of_setup, changing: :name)
  end

  def test_a_name_from_a_constant_runs_its_scene
    assert_plays_as_the_changing_game(still: :constant, changing: :name)
  end

  def test_a_name_from_a_reader_of_a_part_runs_its_scene
    assert_plays_as_the_changing_game(still: :reader_of_a_part, changing: :name)
  end

  def test_a_name_set_on_each_pass_runs_its_scene
    assert_plays_as_the_changing_game(still: :local_of_the_pass, changing: :name)
  end

  def test_a_number_worked_out_while_building_runs_its_scene
    assert_plays_as_the_changing_game(still: :constant_number, changing: :number_case)
  end

  def test_a_scene_picked_by_a_case_inside_a_func_runs
    played = [false, true].map do |changing|
      player = game_player
      ran = player.run(picked_in_a_func(changing: changing), frames: 4)
      [ran[:title_passes], player.screen.pixel(10, 10)]
    end

    assert_equal played.first, played.last
    assert_equal 4, played.first.first
  end

  def test_a_scene_declared_below_the_loop_runs_from_a_name_that_no_line_changes
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap
      mode = :title
      title_passes = 0
      game_loop { call mode }
      scene(:title) { title_passes += 1 }
    end
    builder.finalize_program

    assert_equal 4, game_player.run(builder.program, frames: 4)[:title_passes]
  end

  def test_a_name_that_a_slice_starts_elsewhere_runs_that_scene
    game = self.class.sliced_game
    played = game_player.run(game.slice(:play_only).program(console: game_console), frames: 4)

    assert_equal [0, 4], [played[:title_passes], played[:play_passes]]
  end

  # The line that changes to the play screen is one feature's, so a slice that leaves the feature
  # out has no line that changes the state.
  def self.sliced_game
    VBlank.game("STILL", consoles: %i[gba gbc snes genesis ps1 dos], features: { change: [] },
                         slices: { play_only: { features: [], starts: { state: 1 } } }) do
      screen :bitmap
      state = 0
      title_passes = 0
      play_passes = 0
      scene(:title) { title_passes += 1 }
      scene(:play) { play_passes += 1 }
      game_loop do
        state = 1 if feature?(:change) && pressed(:start)
        case state
        when 0 then call :title
        when 1 then call :play
        end
      end
    end
  end

  # Setup runs an `each` block once for each item, so its name is no one variable of the game.
  def test_a_func_made_in_a_setup_each_runs_the_scene_its_name_picks
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap
      passes = 0
      scene(:title) { passes += 1 }
      %i[title].each { |name| func(:"go_#{name}") { call name } }
      game_loop { call :go_title }
    end
    builder.finalize_program

    assert_equal 4, game_player.run(builder.program, frames: 4)[:passes]
  end

  def test_funcs_made_in_a_setup_each_call_the_funcs_their_names_pick
    builder = VBlank::Builder.new
    builder.instance_eval do
      ones = 0
      twos = 0
      func(:one) { ones += 1 }
      func(:two) { twos += 1 }
      %i[one two].each { |name| func(:"go_#{name}") { call name } }
      game_loop do
        call :go_one
        call :go_two
      end
    end
    builder.finalize_program
    played = game_player.run(builder.program, frames: 4)

    assert_equal [4, 4], [played[:ones], played[:twos]]
  end

  # A method of the game's own given the name, called once by setup.
  def test_a_func_made_by_a_method_setup_calls_runs_the_scene_its_name_picks
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap
      passes = 0
      scene(:title) { passes += 1 }
      def make(name) = func(:"go_#{name}") { call name }
      make(:title)
      game_loop { call :go_title }
    end
    builder.finalize_program

    assert_equal 4, game_player.run(builder.program, frames: 4)[:passes]
  end

  # A \`call\` of a name that only funcs are given picks no scene.
  def test_a_call_of_a_func_by_name_beside_the_scene_is_no_second_pick
    %i[name constant].product([true, false]) do |picked_by, funcs_first|
      player = game_player
      played = player.run(scene_beside_funcs_by_name(picked_by: picked_by, funcs_first: funcs_first), frames: 4)

      assert_equal [4, :red], [played[:steps], colour_of(player.screen.pixel(44, 44))], "#{picked_by}, #{funcs_first}"
    end
  end

  # Each run of a block of setup has a local of its own, so two funcs call two scenes: two picks.
  def test_two_scenes_called_by_funcs_made_in_a_setup_each_are_refused_as_two_picks
    error = assert_raises(ArgumentError, VBlank::BuildError) do
      builder = VBlank::Builder.new
      builder.instance_eval do
        screen :bitmap
        passes = 0
        scene(:title) { passes += 1 }
        scene(:hud) { passes += 1 }
        %i[title hud].each { |name| func(:"go_#{name}") { call name } }
        game_loop do
          call :go_title
          call :go_hud
        end
      end
      builder.finalize_program
    end

    assert_match(/A game shows one scene at a time/, error.message)
    assert_names_one_line(error.message, line_named("%i[title hud].each", after: "def test_two_scenes_called_by_funcs_made_in_a_setup_each_are_refused_as_two_picks"))
  end

  def test_two_scenes_called_by_funcs_a_method_makes_are_refused_as_two_picks
    error = assert_raises(ArgumentError, VBlank::BuildError) do
      builder = VBlank::Builder.new
      builder.instance_eval do
        screen :bitmap
        passes = 0
        scene(:title) { passes += 1 }
        scene(:hud) { passes += 1 }
        def make(name) = func(:"go_#{name}") { call name }
        make(:title)
        make(:hud)
        game_loop do
          call :go_title
          call :go_hud
        end
      end
      builder.finalize_program
    end

    assert_match(/A game shows one scene at a time/, error.message)
    assert_names_one_line(error.message, line_named("def make(name)", after: "def test_two_scenes_called_by_funcs_a_method_makes_are_refused_as_two_picks"))
  end

  # ========================================================================
  # One line picks the scenes, where what it picks by never changes
  # ========================================================================

  def test_a_scene_name_on_each_side_of_a_test_is_refused
    message = assert_refuses_a_second_pick(:either_side)

    assert_names_both_picks(message, line_named("call StillScenes::PAUSE", after: "when :either_side"),
                            line_named("call StillScenes::START", after: "when :either_side"))
  end

  def test_a_scene_called_by_a_constant_beside_a_mode_is_refused
    message = assert_refuses_a_second_pick(:constant_beside_a_name)

    assert_names_both_picks(message, line_named("call StillScenes::HUD", after: "when :constant_beside_a_name"),
                            line_named("call mode", after: "when :constant_beside_a_name"))
  end

  def test_a_scene_called_in_a_func_beside_a_mode_is_refused
    message = assert_refuses_a_second_pick(:constant_in_a_func)

    assert_names_both_picks(message, line_named("call mode", after: "when :constant_in_a_func"),
                            line_named("func(:pick_hud)", after: "private def two_picks"))
  end

  def test_two_names_no_line_changes_are_refused
    message = assert_refuses_a_second_pick(:two_names)

    assert_names_both_picks(message, line_named("call mode", after: "when :two_names"),
                            line_named("call hud", after: "when :two_names"))
  end

  def test_two_cases_that_no_line_changes_are_refused
    message = assert_refuses_a_second_pick(:two_cases)

    assert_names_both_picks(message, line_named("case state", after: "when :two_cases"),
                            line_named("case other", after: "when :two_cases"))
  end

  def test_a_name_no_line_changes_beside_a_changing_case_is_refused
    message = assert_refuses_a_second_pick(:fixed_beside_a_changing_case)

    assert_names_both_picks(message, line_named("call hud", after: "when :fixed_beside_a_changing_case"),
                            line_named("case state", after: "when :fixed_beside_a_changing_case"))
  end

  def test_scene_names_from_a_setup_array_walked_in_the_loop_are_refused
    message = assert_refuses_a_second_pick(:helper_given_two_names)

    assert_names_one_line(message, line_named("each { |name| call name }", after: "when :helper_given_two_names"))
  end

  private def assert_refuses_a_second_pick(lines)
    error = assert_raises(ArgumentError, VBlank::BuildError) { two_picks(lines) }

    assert_match(/A game shows one scene at a time/, error.message)
    assert_match(/write `call mode` one time/, error.message)
    error.message
  end

  # The line of this file that holds +text+, at or after the first line that holds +after+, as a
  # message names it.
  private def line_named(text, after:)
    source = File.readlines(__FILE__)
    from = source.index { |line| line.include?(after) }
    number = (from...source.size).find { |index| source[index].include?(text) } + 1
    "test_still_scenes.rb:#{number}"
  end

  # +message+ names the two lines that pick, as the file and the line and nothing before them.
  private def assert_names_both_picks(message, first, second)
    named = message.scan(/the line at (\S+:\d+)/i).flatten

    assert_equal [first, second].sort, named.sort, message
  end

  # +message+ names the one line that picks more than one scene.
  private def assert_names_one_line(message, line)
    assert_match(/The line at #{Regexp.escape(line)} picks more than one scene\./, message)
  end

  # ========================================================================
  # What still stops the build
  # ========================================================================

  # A `case` that no line can turn on runs nothing, as in Ruby, and is no second pick. The scene
  # only it names shows none of its sprites.
  def test_a_switched_off_case_beside_the_scenes_runs_nothing_and_shows_nothing_of_its_scene
    %i[name changing_case fixed_case].product(%i[setting written], %i[before after]).each do |main, from, where|
      player = game_player
      player.run(beside_a_switched_off_case(main: main, from: from, where: where), frames: 4)

      assert_equal [:red, nil], [colour_of(player.screen.pixel(44, 44)), colour_of(player.screen.pixel(84, 44))],
                   "#{main}, #{from}, #{where}"
    end
  end

  # With no other line that picks a scene, a number a setting gives is one a build may change.
  def test_a_switched_off_case_of_a_setting_alone_builds_and_shows_nothing_of_its_scene
    player = game_player
    player.run(beside_a_switched_off_case(main: :none, from: :setting), frames: 4)

    assert_nil colour_of(player.screen.pixel(84, 44))
  end

  def test_a_number_that_names_no_scene_in_a_case_is_a_friendly_error
    assert_refuses_a_missed_case(:local)
  end

  def test_a_constant_that_names_no_scene_in_a_case_is_a_friendly_error
    assert_refuses_a_missed_case(:constant)
  end

  private def assert_refuses_a_missed_case(subject)
    error = assert_raises(ArgumentError) do
      builder = VBlank::Builder.new
      builder.instance_eval do
        state = 7
        passes = 0
        scene(:title) { passes += 1 }
        scene(:play) { passes += 1 }
        game_loop do
          case subject
          when :local
            case state
            when 0 then call :title
            when 1 then call :play
            end
          when :constant
            case StillScenes::STATE
            when 0 then call :title
            when 1 then call :play
            end
          end
        end
      end
      builder.finalize_program
    end

    assert_match(/is given 7, and no `when` has 7\. Its `when` values are 0, 1\./, error.message)
  end

  # A number no `when` holds at first is a game like any other once a line changes it.
  def test_a_number_that_names_no_scene_until_a_line_changes_it_builds
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap
      state = 7
      passes = 0
      scene(:title) { passes += 1 }
      game_loop do
        case state
        when 0 then call :title
        end
        state = 0 if pressed(:start)
      end
    end
    builder.finalize_program

    assert_equal 0, game_player.run(builder.program, frames: 4)[:passes]
  end

  # ========================================================================
  # The stop a `call` of a name can reach
  # ========================================================================

  def test_a_call_of_a_name_that_only_names_scenes_warns_of_no_stop
    assert_empty stop_warnings(changing: false)
    assert_empty stop_warnings(changing: true)
  end

  private def stop_warnings(changing:)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap
      mode = :title
      scene(:title) { clear_screen :red }
      scene(:play) { clear_screen :green }
      game_loop do
        call mode
        mode = :play if changing && pressed(:start)
      end
    end
    builder.finalize_program
    findings = VBlank::IR::Guardrails::Checks::StopFromPowerOn.new.detect(builder.program)
    findings.map(&:message)
  end

  def test_a_number_that_names_no_scene_in_a_hash_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      builder = VBlank::Builder.new
      builder.instance_eval do
        state = 5
        scene(:title) { clear_screen :red }
        game_loop { call({ 0 => :title }, number: state) }
      end
      builder.finalize_program
    end

    assert_match(/no routine for 5/, error.message)
  end

  def test_a_name_that_names_nothing_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      builder = VBlank::Builder.new
      builder.instance_eval do
        mode = :none
        scene(:title) { clear_screen :red }
        game_loop { call mode }
      end
      builder.finalize_program
    end

    assert_match(/never defined/, error.message)
  end

  def test_a_hash_of_scenes_and_funcs_picked_by_a_fixed_number_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      builder = VBlank::Builder.new
      builder.instance_eval do
        state = 0
        score = 0
        scene(:title) { score += 1 }
        func(:reset) { score = 0 }
        game_loop { call({ 0 => :title, 1 => :reset }, number: state) }
      end
      builder.finalize_program
    end

    assert_match(/scenes and other routines together/, error.message)
  end

  def test_a_scene_name_written_out_is_a_friendly_error_that_says_what_to_write
    error = assert_raises(ArgumentError) do
      builder = VBlank::Builder.new
      builder.instance_eval do
        passes = 0
        scene(:title) { passes += 1 }
        game_loop { call :title }
      end
      builder.finalize_program
    end

    assert_match(/keep the name in a variable/, error.message)
    assert_match(/write `call mode`/, error.message)
  end

  def test_a_number_written_out_to_a_hash_of_scenes_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      builder = VBlank::Builder.new
      builder.instance_eval do
        passes = 0
        scene(:title) { passes += 1 }
        game_loop { call({ 0 => :title }, number: 0) }
      end
      builder.finalize_program
    end

    assert_match(/`call :title` names a scene/, error.message)
  end
end
