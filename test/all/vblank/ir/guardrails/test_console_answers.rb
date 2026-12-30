# frozen_string_literal: true

require "test_helper"

# A game hears, while it builds, what its console does with what it asks for (Console::Answers,
# read for the console the build is for): an error for what the hardware cannot do, and a warning
# for a row with more sprites than it draws. The Advance does all of it, so a game built for the
# Advance hears none of it.
class TestConsoleAnswers < Minitest::Test
  CHECK = VBlank::IR::Guardrails::Checks::ConsoleAnswers.new

  TURNING = VBlank.game("TURNING", consoles: %i[gba gbc]) do
    screen :rotozoom
    image(:dark, "#" => :black) { "########\n" * 8 }
    tiles :floor, "#" => :dark
    board = background :board, tiles: :floor, map: ["#" * 4] * 4
    game_loop { board.rotate! 30 }
  end

  # A sprite turned by a little more each pass: its angle is worked out as the game runs.
  SPINNING = VBlank.game("SPINNING", consoles: %i[gba gbc]) do
    screen :tiled
    image(:ship, "#" => :white) { "########\n" * 8 }
    ship = sprite :ship, at: [40, 40]
    game_loop { ship.turn 4 }
  end

  SHOULDERS = VBlank.game("SHOULDERS", consoles: %i[gba gbc]) do
    count = 0
    game_loop { count += 1 if held(:l) }
  end

  X_BUTTON = VBlank.game("XBUTTON", consoles: %i[gba gbc snes]) do
    count = 0
    game_loop { count += 1 if held(:x) }
  end

  # How far L2 is pulled asks for L2, which only a PlayStation has.
  PULLED_L2 = VBlank.game("PULLEDL2", consoles: %i[gba ps1]) do
    total = 0
    game_loop { total += pulled(:l2) }
  end

  # Any button at all is not a button a console can lack.
  ANY_BUTTON = VBlank.game("ANYBUTTON", consoles: %i[gba gbc]) do
    count = 0
    game_loop { count += 1 if pressed(:any) }
  end

  CROWDED = VBlank.game("CROWDED", consoles: %i[gba gbc]) do
    screen :tiled
    draw_text "ABCDEFGHIJKL", 4, 20, :white
    game_loop { wait_vblank }
  end

  # A layer seen through by an amount written in the program is told to the console once, at boot,
  # so there is no step of the game's for it: only the layers' declaration says it.
  GHOST = VBlank.game("GHOST", consoles: %i[gba gbc]) do
    screen :tiled
    image(:ghost, "#" => :white) { "########\n" * 8 }
    layers :world, :ghosts
    layer(:ghosts, transparency: 40) { sprite :ghost, at: [40, 40] }
    game_loop { wait_vblank }
  end

  # A voice clip played once, as it was recorded: the Color plays that.
  CLIP = VBlank.game("CLIP", consoles: %i[gba gbc]) do
    hello = sample :hello, pcm: [60, -60] * 200
    hello.play
    game_loop { wait_vblank }
  end

  # ...and each way of playing a recording that the Color plays too: looped, at another note, at
  # three quarters of its volume (played at full).
  CLIP_PARTS = {
    loop: VBlank.game("CLIPLOOP", consoles: %i[gba gbc]) do
      sample(:hum, pcm: [60, -60] * 200).play(loop: true)
      game_loop { wait_vblank }
    end,
    pitch: VBlank.game("CLIPNOTE", consoles: %i[gba gbc]) do
      sample(:hum, pcm: [60, -60] * 200).play(pitch: :E4)
      game_loop { wait_vblank }
    end,
    volume: VBlank.game("CLIPVOL", consoles: %i[gba gbc]) do
      sample(:hum, pcm: [60, -60] * 200).play(volume: :three_quarter)
      game_loop { wait_vblank }
    end
  }.freeze

  # A shaped recording, which a clip player has no way to play: its loudness is all or nothing.
  SHAPED_CLIP = VBlank.game("CLIPSHAPE", consoles: %i[gba gbc]) do
    sample(:hum, pcm: [60, -60] * 200, envelope: { release: 0.2 }).play
    game_loop { wait_vblank }
  end

  # The game's own wave beside a recording: it takes effect as the recording ends.
  CLIP_AND_WAVE = VBlank.game("CLIPWAVE", consoles: %i[gba gbc]) do
    sample(:hum, pcm: [60, -60] * 200).play
    wave :triangle, 440
    game_loop { stop_wave }
  end

  # A song with a part on the wave voice beside a recording: the part stands aside while the
  # recording plays, so the Color plays both.
  CLIP_AND_SONG = VBlank.game("CLIPSONG", consoles: %i[gba gbc]) do
    song(:pad) { voice(:low, plays: :wave) { |v| v.note :A4, :whole } }
    play_song :pad
    sample(:hum, pcm: [60, -60] * 200).play
    game_loop { wait_vblank }
  end

  # A game that reads the clock, and one that sets it.
  CLOCKED = VBlank.game("CLOCKED", consoles: %i[gba gbc snes]) do
    hour = 0
    game_loop { hour = clock.hour }
  end

  SETTING_CLOCK = VBlank.game("SETCLOCK", consoles: %i[gba gbc snes]) do
    clock.set_to(year: 2026, month: 10, day: 30, hour: 9, minute: 0)
    game_loop { wait_vblank }
  end

  # A layer seen through by an amount the game works out, which is told to the console again
  # before every frame.
  FADING_GHOST = VBlank.game("FADEGHOST", consoles: %i[gba snes]) do
    screen :tiled
    image(:ghost, "#" => :white) { "########\n" * 8 }
    image(:dark, "#" => :black) { "########\n" * 8 }
    tiles :floor, "#" => :dark
    see = 50
    layers :world, :ghosts
    layer(:world) { background :ground, tiles: :floor, map: ["#" * 32] * 32 }
    layer(:ghosts, transparency: see) { background :mist, tiles: :floor, map: ["#" * 32] * 32 }
    game_loop { see = 52 }
  end

  CELL_SHOWN_NOW = VBlank.game("CELL NOW", consoles: %i[gba gbc snes]) do
    screen :tiled
    image(:red_tile, "#" => :red) { "########\n" * 8 }
    tiles :floor, "r" => :red_tile
    bar = status_bar :menu, tiles: :floor, map: ["r" * 20], top: screen_height - 8
    game_loop { bar.set_tile 1, 0, "r", now: true if pressed(:down) }
  end

  # A place made of one face, drawn as a viewer sees it.
  PLACE = VBlank.game("PLACE", consoles: %i[gba gbc snes genesis dos]) do
    screen :bitmap, tear_free: true
    image(:wall, "#" => :white) { "##\n##\n" }
    place :room do
      a = point(-1.0, 1.0, 2.0)
      b = point(1.0, 1.0, 2.0)
      c = point(1.0, -1.0, 2.0)
      face a, b, c, picture: :wall, on_picture: [[0, 0], [2, 0], [2, 2]]
    end
    eye = viewer :eye, at: [0.0, 0.0, 0.0]
    game_loop { draw_place :room, seen_by: eye }
  end

  private def findings(game, console) = CHECK.detect(game.program(console: console))

  def test_a_place_is_refused_naming_what_each_console_lacks
    { gbc: /does not draw a place on a Game Boy Color yet/, snes: /Super FX chip/, genesis: /does not draw a place on a Genesis yet/,
      dos: /does not make 3D places yet/ }.each do |console, words|
      found = findings(PLACE, console)

      assert_equal [:error], found.map(&:severity), "one line that draws a place is one problem on #{console}"
      assert_match(/draw_place/, found.first.message)
      assert_match(words, found.first.message)
    end
    assert_empty findings(PLACE, :gba)
  end

  def test_a_bar_cell_shown_now_is_refused_on_the_super_nintendo
    found = findings(CELL_SHOWN_NOW, :snes)

    assert_equal [:error], found.map(&:severity).uniq
    assert_match(/between frames/, found.first.message)
    assert_empty findings(CELL_SHOWN_NOW, :gba)
    assert_empty findings(CELL_SHOWN_NOW, :gbc)
  end

  def test_a_bar_cell_told_now_with_anything_but_true_or_false_is_refused
    error = assert_raises(ArgumentError) do
      VBlank.game("CELL WHEN", consoles: %i[gba]) do
        screen :tiled
        image(:red_tile, "#" => :red) { "########\n" * 8 }
        tiles :floor, "r" => :red_tile
        bar = status_bar :menu, tiles: :floor, map: ["r" * 20], top: 120
        game_loop { bar.set_tile 1, 0, "r", now: :soon }
      end.program(console: :gba)
    end

    assert_match(/must be true or false/, error.message)
  end

  def test_reading_or_setting_the_clock_is_refused_on_the_super_nintendo_in_its_words
    [CLOCKED, SETTING_CLOCK].each do |game|
      found = findings(game, :snes)

      assert_equal [:error], found.map(&:severity).uniq, game.title
      assert_match(/does not read a clock on a Super Nintendo yet/, found.first.message)
      assert_empty findings(game, :gba), game.title
      assert_empty findings(game, :gbc), game.title
    end
  end

  def test_a_see_through_amount_the_game_works_out_is_refused_on_the_super_nintendo
    found = findings(FADING_GHOST, :snes)

    assert_equal [:error], found.map(&:severity).uniq
    assert_match(/only by half/, found.first.message)
    assert_empty findings(FADING_GHOST, :gba)
  end

  def test_a_songs_wave_part_beside_a_recording_works_on_the_color
    assert_empty findings(CLIP_AND_SONG, :gbc)
  end

  def test_the_games_own_wave_beside_a_recording_works_on_the_color
    assert_empty findings(CLIP_AND_WAVE, :gbc)
  end

  def test_a_recording_played_once_as_recorded_works_on_the_color
    assert_empty findings(CLIP, :gbc)
  end

  # Neither console's build hears anything of these.
  def test_a_looped_pitched_or_three_quarter_recording_plays_on_the_color
    CLIP_PARTS.each do |part, game|
      assert_empty findings(game, :gbc), part.to_s
      assert_empty findings(game, :gba), part.to_s
    end
  end

  def test_a_shaped_recording_is_refused_on_the_color
    found = findings(SHAPED_CLIP, :gbc)

    assert_equal [:error], found.map(&:severity)
    assert_match(/`envelope:`/, found.first.message)
    assert_match(/one recording at a time/, found.first.message)
    assert_empty findings(SHAPED_CLIP, :gba)
  end

  def test_a_layer_seen_through_by_a_fixed_amount_is_refused_in_plain_words
    found = findings(GHOST, :gbc)

    assert_equal [:error], found.map(&:severity)
    assert_match(/`transparency:`/, found.first.message)
  end

  # Nothing is shown differently on the Color: a turning screen, and the line that turns its
  # background, are each refused.
  def test_a_turning_screen_and_a_turned_background_are_refused
    found = findings(TURNING, :gbc)

    assert_equal %i[error error], found.map(&:severity)
    assert(found.any? { |finding| finding.message.include?("cannot turn or resize a background") })
  end

  def test_a_turning_sprite_is_refused_naming_what_the_color_lacks
    found = findings(SPINNING, :gbc)

    assert_equal [:error], found.map(&:severity)
    assert_match(/cannot turn or resize a sprite/, found.first.message)
    assert_empty findings(SPINNING, :gba)
  end

  def test_a_shoulder_button_is_refused_in_plain_words
    found = findings(SHOULDERS, :gbc)

    assert_equal [:error], found.map(&:severity)
    assert_match(/:l button/, found.first.message)
    assert_match(/no shoulder buttons/, found.first.message)
  end

  # X and Y are the Super Nintendo's alone.
  def test_x_and_y_are_refused_where_the_console_has_neither
    [:gba, :gbc].each do |console|
      found = findings(X_BUTTON, console)

      assert_equal [:error], found.map(&:severity)
      assert_match(/:x button/, found.first.message)
      assert_match(/no X or Y button/, found.first.message)
    end
    assert_empty findings(X_BUTTON, :snes)
  end

  def test_how_far_a_button_the_console_lacks_is_pulled_is_refused
    found = findings(PULLED_L2, :gba)

    assert_equal [:error], found.map(&:severity)
    assert_match(/:l2 button/, found.first.message)
    assert_empty findings(PULLED_L2, :ps1)
  end

  def test_any_button_is_not_refused
    assert_empty findings(ANY_BUTTON, :gbc)
  end

  # Text that always shows and always loses letters stops the build (Checks::CrowdedSpriteRows).
  def test_a_row_of_more_than_ten_sprites_is_named
    found = VBlank::IR::Guardrails::Checks::CrowdedSpriteRows.new.detect(CROWDED.program(console: :gbc))

    assert_equal [:error], found.map(&:severity)
    assert_match(/Row 20\b.*draws 10 sprite pieces on one row/, found.first.message)
  end

  def test_the_advances_build_hears_nothing
    [TURNING, SPINNING, SHOULDERS, CROWDED, GHOST].each { |game| assert_empty findings(game, :gba) }
    assert_empty VBlank::IR::Guardrails::Checks::CrowdedSpriteRows.new.detect(CROWDED.program(console: :gba))
  end

  # A computer plays the game itself (`vblank run`), so what only a console's own build does not
  # make yet stops nothing there.
  def test_a_build_for_a_computer_is_not_stopped_by_what_a_cartridge_does_not_make_yet
    shown = proc do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      sprite :dot, at: [40, 40]
    end
    dark = proc { game_loop { spotlight at: [120, 80], radius: 40, dark: 75 } }
    saving = proc do
      best = save_var(:best, 0)
      game_loop { best += 1 }
    end
    bar = proc do
      image :stripe, width: 8, height: 8, data: Array.new(64, :red)
      tiles :ground, "#" => :stripe
      status_bar :hud, tiles: :ground, map: ["####"], top: 0
      game_loop {}
    end
    { dos: dark, gbc: dark, ps1: saving, genesis: bar }.each do |console, play|
      said = StringIO.new
      program = VBlank.build("PLAYED", consoles: [console], console: console, cartridge: false,
                                       out: StringIO.new, err: said) do
        instance_exec(&shown)
        instance_exec(&play)
      end

      assert_equal :program, program.kind, "#{console}: #{said.string}"
    rescue VBlank::StoppedByChecks
      flunk "the build for a computer as #{console} stopped: #{said.string}"
    end
  end

  # What the console's hardware cannot do stops a computer's build of the game too.
  def test_a_build_for_a_computer_stops_on_what_the_hardware_cannot_do
    said = StringIO.new
    assert_raises(VBlank::StoppedByChecks) do
      VBlank.build("SHOULDERS", consoles: %i[gbc], console: :gbc, cartridge: false, out: StringIO.new, err: said) do
        count = 0
        game_loop { count += 1 if held(:l) }
      end
    end
    assert_match(/:l button/, said.string)
  end

  # A timer's handler is the timer's from power-on wherever it is written, in a routine nothing
  # calls too, so what it asks for is asked.
  def test_a_tick_written_in_a_routine_no_run_calls_is_asked
    said = StringIO.new
    assert_raises(VBlank::StoppedByChecks) do
      VBlank.build("TICK", consoles: %i[gbc], console: :gbc, out: StringIO.new, err: said) do
        count = 0
        beat = timer :beat, per_second: 20
        func(:never) { beat.on_tick { count += 1 if held(:l) } }
        game_loop { count += 0 }
      end
    end
    assert_match(/:l button/, said.string)
  end

  # The check asks of the very steps a lowering builds: what differs would be refused and never
  # built, or built and never asked.
  def test_the_nodes_asked_are_the_nodes_a_lowering_builds
    tick = proc do
      count = 0
      beat = timer :beat, per_second: 20
      func(:never) { beat.on_tick { count += 1 if held(:a) } }
      game_loop { count += 0 }
    end
    called = proc do
      count = 0
      func(:add) { count += 1 }
      func(:twice) { call :add }
      func(:never) { call :add }
      game_loop { call :twice }
    end
    bent = proc do
      screen :tiled
      image :dot, width: 8, height: 8, data: Array.new(64, :red)
      tiles :ground, "#" => :dot
      field = background :field, tiles: :ground, map: ["####"]
      count = 0
      func(:add) { count += 1 }
      field.scroll_each_row do |row|
        call :add
        row
      end
      game_loop {}
    end
    [tick, called, bent].each do |game|
      program = VBlank.game("STEPS", consoles: %i[gba], &game).program(console: :gba)
      plan = VBlank::IR::Backends::LoweringPlan.new(program, console: VBlank::Console.described(:gba),
                                                             error: VBlank::BuildError)
      asked = {}.compare_by_identity
      VBlank::IR::Reach.reachable_nodes(program).each { |node| asked[node] = true }

      assert_empty plan.reachable.reject { |node| asked.key?(node) }.map(&:kind), "built and not asked"
      assert_equal plan.reachable.uniq(&:object_id).size, asked.size, "asked and not built"
    end
  end

  # A routine this console's build never calls never runs, so what it holds stops nothing.
  def test_a_verb_in_a_routine_no_run_calls_is_not_asked
    said = StringIO.new
    program = VBlank.build("UNRUN", consoles: %i[gba dos], console: :dos, out: StringIO.new, err: said) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      sprite :dot, at: [40, 40]
      func(:buzz) { rumble frames: 4 }
      func(:dark) { spotlight at: [120, 80], radius: 40, dark: 75 }
      game_loop do
        unless built_for?(:dos)
          call :buzz
          call :dark
        end
      end
    end

    assert program, said.string
  rescue VBlank::StoppedByChecks
    flunk "the DOS build stopped: #{said.string}"
  end

  # A verb written in other verbs leaves no step of its own, so it is asked by where the game
  # wrote it.
  def test_a_verb_made_of_others_in_a_routine_no_run_calls_is_not_asked
    # A `pulse` and a `pixelate_out` keep a step in the loop whatever calls them, so only a console
    # whose build makes that step builds their games.
    %i[gbc snes genesis ps1].product([:iris_in]).concat([:dos].product(%i[iris_in pulse pixelate_out])).each do |console, verb|
      said = StringIO.new
      program = VBlank.build("UNRUN", consoles: [:gba, console], console: console, out: StringIO.new, err: said) do
        screen :tiled
        image(:dot, "#" => :white) { "########\n" * 8 }
        dot = sprite :dot, at: [40, 40]
        func(:show) do
          case verb
          when :iris_in then iris_in
          when :pulse then pulse dot, to: 2
          else pixelate_out
          end
        end
        game_loop { call :show if built_for?(:gba) }
      end

      assert program, "#{console} #{verb}: #{said.string}"
    rescue VBlank::StoppedByChecks
      flunk "the #{console} build stopped on `#{verb}` in a routine it never calls: #{said.string}"
    end
  end

  def test_a_verb_made_of_others_in_a_routine_a_run_calls_is_refused
    said = StringIO.new
    assert_raises(VBlank::StoppedByChecks) do
      VBlank.build("RUN", consoles: %i[gba dos], console: :dos, out: StringIO.new, err: said) do
        screen :tiled
        image(:dot, "#" => :white) { "########\n" * 8 }
        sprite :dot, at: [40, 40]
        func(:close) { iris_in }
        func(:show) { call :close }
        game_loop { call :show }
      end
    end
    assert_match(/`iris_in`/, said.string)
  end

  # A light works from power-on wherever it is first written, so one that a running routine moves
  # is refused though the routine that first wrote it is never called.
  def test_a_light_first_written_in_a_routine_nothing_calls_is_refused_where_a_run_moves_it
    %i[gbc snes genesis].each do |console|
      said = StringIO.new
      assert_raises(VBlank::StoppedByChecks, console.to_s) do
        VBlank.build("LIGHT", consoles: [:gba, console], console: console, out: StringIO.new, err: said) do
          screen :tiled
          image(:dot, "#" => :white) { "########\n" * 8 }
          sprite :dot, at: [40, 40]
          func(:never) { spotlight at: [120, 80], radius: 90, dark: 100 }
          func(:used) { spotlight.radius = 20 }
          game_loop { call :used }
        end
      end
      assert_match(/spotlight/, said.string, console.to_s)
    end
  end

  # A computer build that lacks a part says the cartridge build makes it only for a console whose
  # cartridge build does: the Color's alone changes a sound driver's clock.
  def test_a_computer_build_names_the_cartridge_build_only_where_it_makes_the_part
    words = %i[gba gbc].map do |console|
      program = VBlank.game("CLOCK", consoles: [console]) do
        sound_driver interrupts_per_second: 64
        game_loop { sound_driver_clock :timer if pressed(:a) }
      end.program(console: console)

      assert_raises(VBlank::IR::Backends::NotMadeYet) { VBlank::IR::Backends::JS.new.lower(program) }.message
    end

    refute_match(/cartridge build/, words.first)
    assert_match(/The cartridge build can\./, words.last)
  end

  # An iris is a light underneath, and the game writes a light of its own on another line: the
  # refusal of the iris names the line of the iris.
  def test_a_verb_made_of_another_is_refused_at_its_own_line
    iris_line = __LINE__ + 7 # the `iris_in` line below
    game = VBlank.game("IRIS", consoles: %i[gba dos]) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      sprite :dot, at: [40, 40]
      game_loop do
        spotlight at: [40, 40], radius: 20 if held(:b)
        iris_in if pressed(:a)
      end
    end

    found = findings(game, :dos).find { |finding| finding.message.include?("`iris_in`") }

    assert_equal "test_console_answers.rb:#{iris_line}", File.basename(found.source.to_s)
  end

  def test_a_color_build_stops_on_a_refusal
    said = StringIO.new
    assert_raises(VBlank::StoppedByChecks) do
      SHOULDERS.build_rom(console: :gbc, out: StringIO.new, err: said, profile: false)
    end

    assert_match(/Build stopped: SHOULDERS for the Game Boy Color/, said.string)
    assert_match(/:l button/, said.string, "the refusal is printed under the headline")
  end
end
