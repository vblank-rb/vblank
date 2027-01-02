# frozen_string_literal: true

require "test_helper"
require "all/vblank/builder/test_recolor_several_lists"
require "sound_moments_game"

# The state image of the C, JavaScript and Ruby builds (runtime/rg_state.h, Computer::StateFields):
# a game's whole state written at a frame boundary and read into a fresh run of the same build,
# which then plays on frame for frame as the unbroken run did. Kept once here and played by each of
# the three runs' own test file (test/lowering/{native,js,ruby}/), which says which build's
# windowless run plays it (#state_run) and which other builds' it reads a state across from
# (#other_runs): between them every pair of the three, both ways.
#
# The answer key is the same build's unbroken run, not the interpreter: a run read from a state
# starts at a pass the interpreter never reached by itself. Until the sound's half of the state is
# in, these games make no sound.
module StateImageTests
  include RecolorSeveralListsGames # a background that follows several lists the game changes

  STATE_AFTER = 40  # the frame the state is written after
  FRAMES_ON = 120   # how many frames the run read from it plays on
  SPEAKERS = %i[left right].freeze
  CALL_RANK = VBlank::IR::Backends::Reference::SoundProgram::CALL_RANK

  # The game +game+ as the program this run plays, built as a game file is, for the console and,
  # where +with_variant+, the variant the run is of.
  private def state_program(title, frame_sync: :auto, with_variant: true, &game)
    variant = VBlank::Testing.variant if with_variant
    variants = variant ? { game_console => variant } : {}
    VBlank.game(title, consoles: [game_console], variants: variants, frame_sync: frame_sync, &game)
         .program(console: game_console)
  end

  # A game of every kind of state the image holds so far: variables, a list shifted round its ring,
  # a pool whose things come and go, random numbers, a timer and its handler, a press and a hold, a routine that waits for a frame
  # two calls deep, and save memory. It paints its whole picture every pass from those numbers, so
  # its picture says where it stands. It places its own waits (frame_sync: :manual), so the one in
  # spin is a frame of its own and not caught up with the loop's.
  private def state_game
    state_program("STATE1", frame_sync: :manual) do
      screen :bitmap
      best = save_var :best, 0
      x = 0
      spins = 0
      beats = 0
      trail = list :trail, capacity: 4, width: :byte
      sparks = pool :spark, x: 0, y: 0, capacity: 6
      beat = timer :beat, per_second: 25
      beat.on_tick { beats += 1 }
      func(:spin) do
        repeat(3) do
          wait_vblank
          spins += 1
        end
      end
      func(:spin_twice) { call :spin }
      game_loop do
        clear_screen :blue
        x += rand(1..3)
        x = 0 if x > 200
        trail.shift if trail.length == 4
        trail.push x
        best = x if x > best
        draw_rect_at x, 20, 8, 8, :white
        draw_rect_at beats % 200, 40, 8, 8, :red
        draw_rect_at spins % 200, 60, 8, 8, :green
        draw_rect_at trail[0], 80, 4, 4, :yellow
        draw_rect_at best, 100, 4, 4, :white if held(:b)
        sparks.spawn(x: x, y: 120) if x % 5 == 0
        sparks.each do |spark|
          spark.x += 3
          spark.remove if spark.x > 230
          draw_rect_at spark.x, spark.y, 2, 2, :yellow
        end
        call :spin_twice if pressed(:a)
        wait_vblank
      end
    end
  end

  # The buttons held on frame +frame+ counted from power-on: A pressed now and then, B held for a while.
  private def buttons_on(frame)
    [*(:a if (frame % 17).zero?), *(:b if (frame / 25).odd?)]
  end

  # Each frame's variables and the checks of its picture as stored and as shown (through the window,
  # a fade and the blocks), from the frame after +from+ on, watched as +run+ plays.
  private def frames_seen(run, program, frames:, from: 0)
    seen = []
    run.input_each_frame { |frame| buttons_on(from + frame) }
       .each_vblank do |_frame|
         pictures = [run.screen.to_a, run.screen.shown].map { |cells| VBlank::IR::Backends::RunComparison.picture_check(cells) }
         seen << [run.vars.dup, pictures]
       end
       .run(program, frames: frames)
    seen
  end

  # The unbroken run, frame by frame, and the state it wrote after STATE_AFTER.
  private def unbroken_with_state(program)
    run = state_run.writing_state_after(STATE_AFTER)
    [frames_seen(run, program, frames: STATE_AFTER + FRAMES_ON), run.state]
  end

  # Every frame's numbers and picture, from the first frame after the state came in.
  private def assert_plays_on_from(state, program, unbroken, reader: state_run, from: STATE_AFTER, frames: FRAMES_ON)
    resumed = frames_seen(reader.starting_from_state(state), program, frames: frames, from: from)
    resumed.each_with_index do |(vars, picture), k|
      assert_equal unbroken[from + k].first, vars, "frame #{from + k + 1}'s numbers read from the state differ from the unbroken run's"
      assert_equal unbroken[from + k].last, picture, "frame #{from + k + 1}'s picture differs from the unbroken run's"
    end
  end

  # A game whose picture is its history: it never clears, so each pass's square stays on the page it
  # was drawn on, and only the state's copy of the pages can bring the picture back. On a tear-free
  # screen the squares fall on the two pages turn about. The window onto the picture moves too, a
  # square is drawn held inside an area that a frame ends within, and a sprite walks over the
  # squares, putting back the patch it covered each time it moves.
  private def kept_picture_game(tear_free:)
    state_program("STATE2", frame_sync: :manual) do
      screen :bitmap, tear_free: tear_free
      image(:block, "#" => :green) { "####\n####\n####\n####" }
      x = 0
      walker = sprite :block, at: [0, 30]
      game_loop do
        x += rand(1..9)
        x = 0 if x > 220
        draw_rect_at x, (x * 7) % 140, 3, 3, :white
        draw_rect_at (x * 5) % 220, 31, 2, 2, :yellow
        walker.x = (x * 3) % 220
        camera x % 5, 0
        inside(0, 0, 120, 80) do
          draw_rect_at x, x % 70, 2, 2, :red
          wait_vblank
        end
      end
    end
  end

  # A DOS game's save file is never made shorter, so one run of a game can hold more save
  # memory than another. A state read into a run that holds less takes the longer memory with
  # it, and one read into a run that holds more leaves the rest of that as it was.
  def test_a_dos_state_carries_its_save_memory_into_a_run_that_holds_more_or_less
    program = VBlank.game("STATEDOS", consoles: %i[dos]) do
      screen :bitmap
      best = save_var :best, 0
      game_loop do
        best += 1
        clear_screen :black
        draw_rect_at best % 200, 20, 4, 4, :white
      end
    end.program(console: :dos, variant: :none)
    run = ->(save) { state_run.class.new(save: save) }
    longer = VBlank::IR::SaveImage.new(kilobytes: 44)
    longer.write(40_000, 0x5A, 1)

    wrote = run.call(VBlank::IR::SaveImage.from_sav(longer.to_sav)).writing_state_after(10)
    wrote.run(program, frames: 10)
    shorter = VBlank::IR::SaveImage.new
    run.call(shorter).starting_from_state(wrote.state).run(program, frames: 5)

    assert_equal [44 * 1024, 0x5A], [shorter.memory.size, shorter.written[40_000]]

    wrote = run.call(VBlank::IR::SaveImage.new).writing_state_after(10)
    wrote.run(program, frames: 10)
    kept = VBlank::IR::SaveImage.from_sav(longer.to_sav)
    run.call(kept).starting_from_state(wrote.state).run(program, frames: 5)

    assert_equal [44 * 1024, 0x5A], [kept.memory.size, kept.written[40_000]]
  end

  [false, true].each do |tear_free|
    define_method(:"test_a_kept_picture_comes_back_from_the_state#{"_on_two_pages" if tear_free}") do
      program = kept_picture_game(tear_free: tear_free)
      unbroken, state = unbroken_with_state(program)

      assert_operator unbroken.map(&:last).uniq.length, :>, 20, "the game's picture moves"
      assert_plays_on_from(state, program, unbroken)
      other_runs.each { |other| assert_plays_on_from(state, program, unbroken, reader: other) }
    end
  end

  # A game with a fade, a tint and blocks under way: each is set only now and then, so for many
  # frames after the state the picture shows one the game set before it, which only the state's
  # copy of the drawing features brings back.
  private def effects_game(tear_free:)
    state_program("STATE3", frame_sync: :manual) do
      screen :bitmap, tear_free: tear_free
      n = 0
      x = 0
      level = 0
      size = 1
      game_loop do
        n += 1
        x += rand(1..5)
        x = 0 if x > 200
        level = (n * 3) % 90
        size = ((n / 13) % 6) + 1
        clear_screen :blue
        draw_rect_at x, 40, 30, 30, :white
        draw_rect_at 0, 0, 4, 4, :red
        draw_rect_at 4, 0, 4, 4, :green
        fade :black, level, inside: [0, 0, 120, 80] if n % 32 == 7
        tint :red, level if n % 32 == 23
        pixelate size if n % 13 == 0
        wait_vblank
      end
    end
  end

  [false, true].each do |tear_free|
    define_method(:"test_a_fade_and_blocks_under_way_come_back_from_the_state#{"_on_two_pages" if tear_free}") do
      program = effects_game(tear_free: tear_free)
      unbroken, state = unbroken_with_state(program)

      # After STATE_AFTER the fade held to a rectangle and blocks of 4 are in force.
      assert_plays_on_from(state, program, unbroken)
      other_runs.each { |other| assert_plays_on_from(state, program, unbroken, reader: other) }
      # After frame 30 a tint is, set on frame 23.
      tinted = state_run.writing_state_after(30)
      frames_seen(tinted, program, frames: 31)
      [state_run, *other_runs].each { |reader| assert_plays_on_from(tinted.state, program, unbroken, reader: reader, from: 30, frames: 20) }
      assert_runtime_fields(state, kept_fields(program, save_memory: false, features: %i[fades pixelation]))
    end
  end

  # A game with a light over its scenery, moving as the game plays: +outside+ is what the light
  # shows past its circle (`spotlight outside:`).
  private def light_game(outside)
    tile = Minitest::Test::SOLID_TILE
    state_program("STATE12", frame_sync: :manual) do
      screen :tiled
      image(:red_t, "#" => :red) { tile }
      image(:white_t, "#" => :white) { tile }
      tiles :set, "#" => :red_t, "." => :white_t
      background :field, tiles: :set, map: Array.new(32) { |row| Array.new(32) { |col| (row + col).odd? ? "#" : "." }.join }
      light = spotlight at: [20, 40], radius: 30, dark: 80, outside: outside
      x = 20
      game_loop do
        x += 3
        x = 20 if x > 200
        light.move_to x, 40
        wait_vblank
      end
    end
  end

  # The light is worked out in the gap before a frame, so the first picture after a state shows it
  # only if the state holds it.
  def test_a_light_comes_back_from_the_state_in_the_first_picture
    %i[darkened nothing].each do |outside|
      program = light_game(outside)
      unbroken, state = unbroken_with_state(program)

      assert_operator unbroken.map(&:last).uniq.length, :>, 20, "the light moves"
      [state_run, *other_runs].each { |reader| assert_plays_on_from(state, program, unbroken, reader: reader) }
      assert_runtime_fields(state, kept_fields(program, save_memory: false, features: %i[light tiled]))
    end
  end

  # A state saved before the light was kept has no light fields, and loads all the same.
  def test_a_state_with_no_light_fields_still_loads
    program = light_game(:darkened)
    unbroken, state = unbroken_with_state(program)
    older = state.lines.reject { |line| line.start_with?("light") }.join

    assert_operator older.length, :<, state.length
    [state_run, *other_runs].each do |reader|
      resumed = frames_seen(reader.starting_from_state(older), program, frames: 5, from: STATE_AFTER)

      assert_equal unbroken[STATE_AFTER, 5].map(&:first), resumed.map(&:first)
    end
  end

  # A game of scenery drawn from tiles: a field scrolled only now and then, shown from its second
  # map since frame 25 and changed a cell at a time since, so after the state the picture shows a
  # scroll, a map and cells the game set before it. On the Advance a second background is held to a
  # box that moves now and then, in front of the field, bent row by row, and see-through by an
  # amount the game changes now and then; and a fade now and then is placed under it.
  private def scenery_game
    tile = Minitest::Test::SOLID_TILE
    boxed = game_console == :gba
    state_program("STATE4", frame_sync: :manual) do
      screen :tiled
      image(:red_t, "#" => :red) { tile }
      image(:blue_t, "#" => :blue) { tile }
      image(:white_t, "#" => :white) { tile }
      tiles :set, "#" => :red_t, "." => :blue_t, "o" => :white_t
      checks = Array.new(32) { |row| Array.new(32) { |col| (row + col).odd? ? "#" : "." }.join }
      stripes = Array.new(32) { |row| (row.even? ? "o" : ".") * 32 }
      field = background :field, tiles: :set, map: { checks: checks, stripes: stripes }
      n = 0
      x = 0
      haze = 30
      if boxed
        layers :fog
        sky = nil
        layer(:fog, transparency: haze) { sky = background :sky, tiles: :set, map: Array.new(32) { "o#" * 16 } }
        sky.scroll_each_row { |row| (row + n) % 16 }
      end
      game_loop do
        n += 1
        x += rand(1..5)
        field.scroll_to x, n * 2 if n % 9 == 4
        field.show_map 1 if n == 25
        field.set_tile n % 32, (n / 32) % 32, "o" if n % 3 == 0
        if boxed
          sky.show_only_inside n % 100, 10, 60, 40 if n % 11 == 5
          haze = 20 + ((n * 7) % 60) if n % 10 == 3
          fade :black, (n * 3) % 90, under: :fog if n % 32 == 7
        end
        wait_vblank
      end
    end
  end

  def test_scenery_scrolled_and_changed_comes_back_from_the_state
    program = scenery_game
    unbroken, state = unbroken_with_state(program)

    assert_operator unbroken.map(&:last).uniq.length, :>, 20, "the game's picture moves"
    assert_plays_on_from(state, program, unbroken)
    other_runs.each { |other| assert_plays_on_from(state, program, unbroken, reader: other) }
    features = game_console == :gba ? %i[fades tiled] : %i[tiled]
    assert_runtime_fields(state, kept_fields(program, save_memory: false, features: features))
  end

  # A game of the rarer scenery: a wall told now and then to draw with other colours, whose cells
  # the game changes held together (`held: true`), under a status bar that moves now and then and
  # covers the ship for a while. Each pass waits five frames, so the state, taken in the middle of
  # one, holds what the pass set before it.
  private def rare_scenery_game
    tile = Minitest::Test::SOLID_TILE
    halves = Array.new(64) { |i| (i % 8) < 4 ? :red : :green }
    state_program("STATE5", frame_sync: :manual) do
      screen :tiled
      image :bars, width: 8, height: 8, data: halves, colors: %i[transparent red green]
      image :plain, width: 8, height: 8, data: Array.new(64, :green), colors: %i[transparent red green]
      colors :shimmer, %i[transparent yellow white]
      colors :dusk, %i[transparent blue white]
      image(:green_t, "#" => :green) { tile }
      image(:white_t, "#" => :white) { tile }
      tiles :wall, "#" => :bars, "." => :plain
      tiles :bar_tiles, "#" => :green_t, "o" => :white_t
      rays = background :rays, tiles: :wall, map: Array.new(32) { "#" * 32 }, held: true
      bar = status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "o" * 32], top: screen_height - 16
      ship = sprite :white_t, at: [100, screen_height - 20]
      n = 0
      game_loop do
        n += 1
        ship.x = (n * 3) % 200
        rays.draw_with %i[shimmer dusk], showing: n % 3 if n % 5 == 2
        rays.set_tile n % 30, (n / 30) % 20, "." if n % 2 == 1
        rays.set_tile n % 30, (n / 30) % 20, "#" if n % 2 == 0
        bar.move_to screen_height - 16 - (n % 24) if n % 8 == 3
        bar.covers_sprites = true if n % 16 == 4
        bar.covers_sprites = false if n % 16 == 12
        repeat(5) { wait_vblank }
      end
    end
  end

  # A background that turns now and then, on a screen that turns its scenery. The game hands its
  # turn over again every frame, so this shows the turned picture comes back, not that the state's
  # copy of the turn is needed.
  private def turned_scenery_game
    tile = Minitest::Test::SOLID_TILE
    state_program("STATE6", frame_sync: :manual) do
      screen :rotozoom
      image(:red_t, "#" => :red) { tile }
      image(:white_t, "#" => :white) { tile }
      tiles :t, "#" => :red_t, "." => :white_t
      board = background :board, tiles: :t, map: Array.new(32) { |row| Array.new(32) { |col| (row + col).odd? ? "#" : "." }.join }
      n = 0
      game_loop do
        n += 1
        board.rotate!(n * 7) if n % 6 == 1
        repeat(5) { wait_vblank }
      end
    end
  end

  def test_recoloured_held_and_status_bar_scenery_comes_back_from_the_state
    programs = [rare_scenery_game]
    programs << turned_scenery_game if game_console == :gba
    programs.each do |program|
      unbroken, state = unbroken_with_state(program)

      assert_operator unbroken.map(&:last).uniq.length, :>, 5, "the game's picture moves"
      assert_plays_on_from(state, program, unbroken)
      other_runs.each { |other| assert_plays_on_from(state, program, unbroken, reader: other) }
    end
  end

  # Scenery that follows several lists the game changed long before the state: two of its lists hold
  # other sets from early passes on and are never told again, and the background scrolls, so every
  # frame after the state is built from the tiles. The state holds the number each list holds and
  # not the tiles copied for it (rg_background_follow), so the run read from it shows the lists'
  # colours only if it copies them again.
  def test_scenery_following_several_lists_comes_back_from_the_state
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: game_console, variant: VBlank::Testing.variant))
    program = several_lists_game(builder: builder) do |sets, title|
      pass = 0
      game_loop do
        pass += 1
        recolor :words, sets.fetch(:words), showing: 1 if pass >= 5
        recolor :trim, sets.fetch(:trim), showing: 2 if pass >= 8
        title.scroll_by 1, 0
      end
    end
    unbroken, state = unbroken_with_state(program)

    assert_operator unbroken.map(&:last).uniq.length, :>, 5, "the game's picture moves"
    assert_plays_on_from(state, program, unbroken)
    other_runs.each { |other| assert_plays_on_from(state, program, unbroken, reader: other) }
  end

  # A game of sprites the framework draws over scenery: a row of a dozen that crowds one line of
  # the screen, which a console that draws only so many on a line leaves some of out, a ship, and a
  # badge whose picture the game paints from a list. Each pass places them once and then waits seven
  # frames while the water scrolls, so the frames after the state, the middle of a pass, show the
  # sprites and the badge's picture as the pass left them.
  private def sprites_game
    tile = Minitest::Test::SOLID_TILE
    state_program("STATE7", frame_sync: :manual) do
      screen :tiled
      image(:sea_t, "#" => :blue) { tile }
      image(:ship, "#" => :white) { tile }
      image(:buoy, "#" => :red) { tile }
      tiles :sea, "#" => :sea_t
      water = background :water, tiles: :sea, map: Array.new(32) { "#" * 32 }
      colors :ink, %i[transparent white yellow]
      canvas = list :canvas, capacity: 32, width: :byte, full_of: 0
      badge = image :badge, from: canvas, width: 8, height: 8, colors: :ink
      sprite :badge, at: [100, 120]
      ship = sprite :ship, at: [10, 100]
      buoys = Array.new(12) { |i| sprite :buoy, at: [i * 12, 40] }
      n = 0
      game_loop do
        n += 1
        ship.x = (n * 5) % 200
        buoys[3].y = 40 + (n % 3)
        canvas[n % 32] = (n % 3) * 0x11
        badge.changed if n % 4 == 1
        repeat(7) do
          water.scroll_by 1, 0
          wait_vblank
        end
      end
    end
  end

  def test_sprites_the_framework_draws_come_back_from_the_state
    program = sprites_game
    unbroken, state = unbroken_with_state(program)

    assert_operator unbroken.map(&:last).uniq.length, :>, 10, "the game's picture moves"
    assert_plays_on_from(state, program, unbroken)
    other_runs.each { |other| assert_plays_on_from(state, program, unbroken, reader: other) }
    assert_runtime_fields(state, kept_fields(program, save_memory: false, features: %i[tiled sprites]))
  end

  # A game that sounds: a song on all four voices coming round, a part on each speaker, its volume
  # turned down, faded and turned again, a sound effect over it, a beep that fades on the second
  # voice, a hit on the noise voice, the game's own waveform on the wave voice, and, on a console
  # that mixes recordings, a recording that loops and one that plays once. Mid-note, mid-effect and
  # mid-recording at the state, and changed again after it. +on_timer+ counts the effect, at 50 ticks a
  # second, on the sound driver's timer, waking twice as often, whose count the state keeps too;
  # +interrupts+ wakes the driver at 83 and a third a second and sets its count again where the tune
  # starts, which the state keeps as well.
  private def sounding_game(on_timer: false, interrupts: false)
    mixes = VBlank::Console.described(game_console).recordings_at_once.positive?
    driver = interrupts ? { interrupts_per_second: Rational(8000, 0x60), tick_count_at_song_start: 255/256r } : { interrupts_per_second: 100 }
    state_program("STATE8", frame_sync: :manual) do
      screen :bitmap
      sound_driver(**driver) if on_timer
      song :tune do
        tempo 150
        voice(:melody) { duty :half; note :A4, :quarter; note :C5, :eighth; rest :eighth; note :E5, :quarter, slide_up: { every: 2, shift: 7 } }
        voice(:bass) { duty %i[eighth half]; vibrato depth: 3, speed: 4; volume 8; note :A3, :half; note :E3, :half, pan: :right }
        voice(:pad, plays: :wave) { note :A3, :half; note :C4, :half }
        voice(:drums, plays: :noise) { note :C3, :quarter; rest :quarter; note :C5, :quarter, pan: :left; rest :quarter }
      end
      score = VBlank::Audio::Score
      hit = score.new(tempo: 150, ticks_per_beat: on_timer ? 20 : 24, priority: 68, parts: [score::Part.new(volume: 12, notes: [
                                                         score::Note.new(at: 0, key: :E5, length: 20), score::Note.new(at: 20, key: :G5, length: 20)
                                                       ])])
      effects = sound_effects :sfx, { hit: hit }
      if mixes
        boom = sample :boom, pcm: [0, 60, 0, -60] * 900, rate: 8000
        hum = sample :hum, pcm: [0, 30, 50, 30, 0, -30, -50, -30] * 50, rate: 16_000
      end
      n = 0
      play_song :tune
      game_loop do
        n += 1
        clear_screen :black
        draw_rect_at n % 200, 10, 4, 4, :white
        beep 990, duty: :eighth, decay: :slow if n % 23 == 9
        noise :explosion if n % 31 == 12
        music_volume 50 if n == 20
        fade_music_out frames: 30 if n == 30
        music_volume 70 if n == 38
        effects.play :hit if n % 37 == 36
        wave :triangle, :A4 if n == 44
        fade_music_in frames: 30 if n == 70
        music_volume 40 if n == 90
        if mixes
          hum.play(loop: true) if n == 8
          boom.play if n % 29 == 25
        end
        wait_vblank
      end
    end
  end

  # The sound a run makes: each speaker's samples, the mixer's slices and the sound log, as it
  # plays +frames+ frames.
  # The log is each frame's entries from the frame after +from+ on: a run read from a state logs what
  # its own start-up did before the state came in, which the state then replaces.
  private def sound_heard(run, program, frames:, from: 0)
    logged = {}
    run.recording_sound.each_vblank { |frame| logged[frame] = run.audio.length }.run(program, frames: frames)
    { left: run.sound, right: run.sound_right, mixed: run.mixed_sound, log: run.audio.drop(logged.fetch(from, 0)) }
  end

  def test_music_and_sound_under_way_come_back_from_the_state
    assert_sound_comes_back(sounding_game)
  end

  def test_sound_effects_on_a_timer_come_back_from_the_state
    skip_on_cartridge_builds("sound on the sound driver's timer") # Guardrails::Checks::SoundDriverNotMadeYet
    assert_sound_comes_back(sounding_game(on_timer: true))
  end

  # On the driver's timer the game's own sound is heard as its pass ends and put on its voice as the
  # next frame starts, so a state written between the two holds it, already heard.
  def test_a_beep_heard_and_not_yet_on_its_voice_comes_back_from_the_state
    tune = SoundMomentsGame.tune
    program = state_program("STATE14") do
      screen :bitmap
      sound_driver interrupts_per_second: 100
      music = songs :music, [tune]
      n = 0
      game_loop do
        n += 1
        music.play 0 if n == 2
        beep 880, duty: :half, decay: :slow if n > 30
      end
    end
    unbroken_run = state_run.writing_state_after(STATE_AFTER)
    unbroken = sound_heard(unbroken_run, program, frames: STATE_AFTER + 20)

    [state_run, *other_runs].each do |reader|
      resumed = sound_heard(reader.starting_from_state(unbroken_run.state), program, frames: 20)
      SPEAKERS.each { |side| assert_equal unbroken[side].last(resumed[side].length), resumed[side], "the #{side} speaker after the state" }
    end
  end

  # A game whose sound driver first wakes two seconds in sends its music volume as each pass ends, and no
  # wake picks one up before then. Each takes the place of the one before, which the same wake would hear
  # only to hear the next: so after 60 passes the state keeps two requests, that volume and the song the
  # first pass named, and not 61.
  def test_a_late_first_wake_keeps_one_music_volume
    program = SoundMomentsGame.program(console: game_console, driver: { interrupts_per_second: 100, first_wake_at: 2 },
                                       silent_on: 5, song_on: { 0 => nil })
    state = state_run.writing_state_after(60).run(program, frames: 61).state
    requests = state.lines.find { |line| line.start_with?("music.requests\t") }

    assert_equal 2 * 5, Integer(requests.split("\t").last.split.first)
  end

  # A song asked `now: true` on the timer is kept, ranked as a call, until a wake comes,
  # here two seconds in: the state written before then holds it, and a run read from it hears it.
  # The Color starts the song at the call and keeps nothing.
  def test_a_call_waiting_for_its_wake_comes_back_from_the_state
    tune = SoundMomentsGame.tune
    program = state_program("STATE11") do
      screen :bitmap
      sound_driver interrupts_per_second: 100, first_wake_at: 2
      music = songs :music, [tune]
      n = 0
      game_loop do
        n += 1
        music.play 0, now: true if n == 3
      end
    end
    unbroken_run = state_run.writing_state_after(STATE_AFTER)
    unbroken = sound_heard(unbroken_run, program, frames: STATE_AFTER + FRAMES_ON, from: STATE_AFTER)

    unless VBlank::Console.described(game_console).timer_at_call_requests_unstamped
      requests = unbroken_run.state.lines.find { |line| line.start_with?("music.requests\t") }
      kept = requests.split("\t").last.split.drop(1).each_slice(5).map { |_, _, rank, _, _| Integer(rank) }
      assert_includes kept, CALL_RANK
    end
    refute_empty unbroken[:log], "the song is heard after the state"
    [state_run, *other_runs].each do |reader|
      resumed = sound_heard(reader.starting_from_state(unbroken_run.state), program, frames: FRAMES_ON)
      assert_equal unbroken[:log], resumed[:log].last(unbroken[:log].length), "the sound log after the state differs"
    end
  end

  def test_sound_effects_counted_on_a_drivers_interrupt_come_back_from_the_state
    skip_on_cartridge_builds("sound on the sound driver's timer") # Guardrails::Checks::SoundDriverNotMadeYet
    assert_sound_comes_back(sounding_game(on_timer: true, interrupts: true))
  end

  # A game of an `fm:` sound played by name on the Genesis, sounding as the state is written and
  # stopped after it: with a song on every voice of the chip the play borrows one, whose count back
  # to the song the state keeps too, and beside a song of one part it takes a free one.
  private def chip_play_game(borrowing:)
    VBlank.game("STATE13", consoles: %i[genesis]) do
      bell = instrument :bell, fm: :bell
      keys = instrument :keys, fm: :electric_piano
      song :tune do
        tempo 150
        (borrowing ? 6 : 1).times { |number| voice(:"part#{number}", plays: keys) { 20.times { note :C4, :eighth } } }
      end
      play_song :tune
      pass = 0
      game_loop do
        pass += 1
        bell.play(:C5) if pass == 30
        bell.stop if pass == 60
        bell.play(:E5) if pass == 100
      end
    end.program(console: :genesis)
  end

  def test_a_play_on_a_free_voice_of_the_chip_comes_back_from_the_state
    assert_sound_comes_back(chip_play_game(borrowing: false))
  end

  def test_a_play_on_a_borrowed_voice_of_the_chip_comes_back_from_the_state
    assert_sound_comes_back(chip_play_game(borrowing: true))
  end

  private def assert_sound_comes_back(program)
    unbroken_run = state_run.writing_state_after(STATE_AFTER)
    unbroken = sound_heard(unbroken_run, program, frames: STATE_AFTER + FRAMES_ON, from: STATE_AFTER)
    SPEAKERS.each { |side| refute unbroken[side].all?(&:zero?), "the game makes sound on the #{side}" }
    mixes = VBlank::Console.described(game_console).recordings_at_once.positive?
    refute unbroken[:mixed].flatten.all?(&:zero?), "the mixer sounds" if mixes
    assert_runtime_fields(unbroken_run.state,
                          kept_fields(program, save_memory: false, features: mixes ? %i[mix music] : %i[music]))

    [state_run, *other_runs].each do |reader|
      resumed = sound_heard(reader.starting_from_state(unbroken_run.state), program, frames: FRAMES_ON)
      SPEAKERS.each do |side|
        heard = resumed[side]
        expected = unbroken[side].last(heard.length)
        first = heard.each_index.find { |i| heard[i] != expected[i] }
        assert_nil first, "the #{side} speaker after the state differs from the unbroken run's first at sample #{first} of #{heard.length}"
      end
      assert_equal unbroken[:mixed].last(resumed[:mixed].length), resumed[:mixed], "the mixer after the state differs"
      refute_empty unbroken[:log], "the game logs sound after the state"
      assert_equal unbroken[:log], resumed[:log].last(unbroken[:log].length), "the sound log after the state differs"
    end
  end

  def test_a_run_read_from_a_state_plays_on_as_the_unbroken_run
    program = state_game
    unbroken, state = unbroken_with_state(program)

    assert_operator unbroken.map(&:last).uniq.length, :>, 20, "the game's picture moves"
    assert_plays_on_from(state, program, unbroken)
  end

  def test_a_state_read_into_a_run_waiting_two_calls_deep_carries_on_inside_them
    program = state_game
    seen = frames_seen(state_run, program, frames: STATE_AFTER + FRAMES_ON)
    # A frame on which spin counted and counts again on the next: the game is between two of spin's
    # waits there, inside spin, inside spin_twice.
    spins = seen.map { |vars, _| vars[:spins] }
    middle = (1...(spins.length - 1)).find { |k| spins[k] != spins[k - 1] && spins[k + 1] != spins[k] }
    refute_nil middle, "the game spins for several frames running"
    inside = state_run.writing_state_after(middle + 1)
    frames_seen(inside, program, frames: middle + 2)

    assert_plays_on_from(inside.state, program, seen, from: middle + 1, frames: 20)
  end

  # A game whose timer's handler waits, twice a tick, inside a loop of its own: a frame boundary can
  # come while the handler is stopped, part way through the timers, so the state holds where that walk is.
  # The handler draws a square where its turn has got to, and the game a square that moves.
  private def waiting_handler_game
    state_program("STATE9", with_variant: false) do
      screen :bitmap
      depth = 0
      turns = 0
      inner = 0
      x = 0
      beat = timer :beat, per_second: 20
      beat.on_tick do
        depth += 1
        repeat(2) do |turn|
          if depth == 1
            turns += 1
            draw_rect_at turn * 10, 100, 8, 8, :red
            wait_vblank
          else
            inner += 1
          end
        end
        depth -= 1
      end
      game_loop do
        clear_screen :blue
        x = (x + 1) % 200
        draw_rect_at x, 20, 8, 8, :white
        wait_vblank
      end
    end
  end

  # Each frame the run shows, by its number, with its numbers and its picture as stored: a frame a
  # waiting handler held up is not shown, and the one it reaches is shown twice.
  private def frames_shown(run, program, frames:)
    shown = []
    run.each_vblank { |frame| shown << [frame, run.vars.dup, VBlank::IR::Backends::RunComparison.picture_check(run.screen.to_a)] }
       .run(program, frames: frames)
    shown
  end

  def test_a_state_written_while_a_timer_handler_waits_plays_on_inside_it
    program = waiting_handler_game
    unbroken = frames_shown(state_run, program, frames: 60)
    # A frame shown while the handler is stopped in its first wait: the next frame shown, the
    # boundary the state is written at, is that of its second.
    stopped = unbroken.each_cons(2).find { |(frame, vars, _), (_, after, _)| frame > 10 && vars[:depth] == 1 && after[:depth] == 1 }
    refute_nil stopped, "the handler is stopped in its first wait at a frame shown"
    stopped = stopped.first.first
    writer = state_run.writing_state_after(stopped)
    frames_shown(writer, program, frames: stopped + 1)
    resumed = frames_shown(state_run.starting_from_state(writer.state), program, frames: 60 - stopped)

    assert_equal(unbroken.select { |frame, _, _| frame >= stopped + 1 },
                 resumed.map { |frame, vars, picture| [frame + stopped, vars, picture] })
  end

  def test_the_runtimes_fields_are_the_ones_every_runtime_keeps
    program = state_game
    _, state = unbroken_with_state(program)

    assert_runtime_fields(state, kept_fields(program, save_memory: true))
  end

  # The fields a state of +program+ holds besides the game's own (Computer::StateFields.kept).
  private def kept_fields(program, **)
    VBlank::IR::Backends::Computer::StateFields.kept(capacitor: program.described_console.speaker_output.capacitor?, **)
  end

  # The runtime's fields in +state+ are +fields+, in order, each holding the numbers it says.
  private def assert_runtime_fields(state, fields)
    assert_equal fields.map(&:name), runtime_field_names(state)
    counts = state.lines.select { |line| line.include?("\t") }
                  .to_h { |line| [line.split("\t").first, line.split("\t").last.split.first.to_i] }
    fields.each do |field|
      assert_equal field.count, counts.fetch(field.name), "#{field.name} holds #{field.count} numbers" if field.count.is_a?(Integer)
    end
  end

  def test_a_state_from_another_build_of_the_game_reads_here
    program = state_game
    unbroken, = unbroken_with_state(program)
    other_runs.each do |other|
      run = other.writing_state_after(STATE_AFTER)
      frames_seen(run, program, frames: STATE_AFTER + 1)

      assert_plays_on_from(run.state, program, unbroken)
    end
  end

  def test_a_state_written_here_reads_in_another_build_of_the_game
    program = state_game
    unbroken, state = unbroken_with_state(program)
    other_runs.each { |other| assert_plays_on_from(state, program, unbroken, reader: other) }
  end

  # A small game with no save memory, of a variable that counts.
  private def counting_game
    state_program("STATE10") do
      screen :bitmap
      other_x = 0
      game_loop { other_x += 1 }
    end
  end

  def test_a_game_with_no_save_memory_keeps_no_save_fields
    program = counting_game
    run = state_run.writing_state_after(2)
    run.run(program, frames: 3)
    runtime = runtime_field_names(run.state)

    assert_equal kept_fields(program, save_memory: false).map(&:name), runtime
  end

  # A game given a screen of its own, whose second scene shows a smaller one: the state is taken in
  # that scene.
  private def scene_sized_game
    VBlank.game("STATESIZE", consoles: [game_console]) do
      screen :bitmap, size: [320, 200]
      mode = :still
      passes = 0
      scene(:still) { screen :bitmap }
      scene(:play) do
        screen :bitmap, size: [240, 160]
        draw_rect_at passes % 200, 10, 4, 4, :white
      end
      game_loop do
        passes += 1
        mode = :play if passes == 2
        call mode
      end
    end.program(console: game_console, for_computer: true)
  end

  # ...keeps the size of screen it shows, in a version of the format of its own, so every other game's
  # states read as they did; and a state of it plays on, showing the scene's size, in every build.
  def test_a_game_given_a_screen_of_its_own_keeps_the_size_shown
    program = scene_sized_game
    unbroken, state = unbroken_with_state(program)

    assert_equal "vblank-state #{VBlank::IR::Backends::Computer::StateFile.version_of(program)}", state.lines[0].chomp
    assert_runtime_fields(state, kept_fields(program, save_memory: false, screen_of_its_own: true))
    assert_includes state, "screen.shown_size\t2 240 160"
    other_runs.each { |other| assert_plays_on_from(state, program, unbroken, reader: other) }
  end

  # The names of the fields the runtime visits by hand, leaving out the ones the build writes and
  # the file's own first lines, which are not fields.
  private def runtime_field_names(state)
    state.lines.select { |line| line.include?("\t") }.map { |line| line.split("\t").first }
         .reject { |name| name.start_with?("game.", "list.", "patch.") }
  end

  def test_a_state_of_another_build_is_refused_naming_both_builds
    _, state = unbroken_with_state(state_game)
    saved_by = VBlank::Network::Fingerprint.of(state_game, title: "").short
    counting_build = VBlank::Network::Fingerprint.of(counting_game, title: "").short

    error = assert_raises(VBlank::IR::ProgramError) { state_run.starting_from_state(state).run(counting_game, frames: 3) }
    assert_match(/another build/, error.message)
    assert_includes error.message, saved_by
    assert_includes error.message, counting_build
  end

  # The file says first which version of the format it is, then which game and build wrote it, as
  # the console and the build's fingerprint (Network::Fingerprint), and then holds the image.
  def test_a_state_starts_with_its_version_and_build
    program = state_game
    _, state = unbroken_with_state(program)
    fingerprint = VBlank::Network::Fingerprint.of(program, title: "")

    assert_equal "vblank-state #{VBlank::IR::Backends::Computer::StateFile.version_of(program)}", state.lines[0].chomp
    assert_equal "build #{fingerprint.console} #{fingerprint.digest}", state.lines[1].chomp
  end

  def test_a_state_of_another_version_is_refused_naming_it
    program = state_game
    _, state = unbroken_with_state(program)
    newer = state.sub(/\Avblank-state \d+/, "vblank-state 999")

    error = assert_raises(VBlank::IR::ProgramError) { state_run.starting_from_state(newer).run(program, frames: 3) }
    assert_match(/version 999/, error.message)
  end
end
