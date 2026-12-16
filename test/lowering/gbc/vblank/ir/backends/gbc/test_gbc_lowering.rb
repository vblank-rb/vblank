# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# The color's lowering, the IR straight to SM83 (GBC::Lowering). Each game here is built by it and
# played as a Color cartridge against the interpreter after every pass (GBC::CheckedRun), so a
# variable or a pixel that differs anywhere fails the test besides what it asserts.
class TestGBCLowering < Minitest::Test
  include CompiledProgram

  GBC = VBlank::IR::Backends::GBC

  def test_what_the_hardware_lacks_is_refused_naming_it
    error = assert_raises(GBC::LoweringError) { GBC.new.build(program { pixelate 4 }) }

    assert_match(/a Game Boy Color cannot: a Game Boy Color cannot show the screen in blocks: it has no mosaic/,
                 error.message)
  end

  # A tiled screen: a background, a sprite moved by a held button and drawn from another colour
  # list once it is held, a second sprite it collides with, and a fade coming in.
  def test_tiled_game_plays_as_the_interpreter_plays_it
    game = compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc)) do
      screen :tiled
      image(:grass, "g" => :green) { "#{'g' * 8}\n" * 8 }
      image(:mud, "m" => :orange) { "#{'m' * 8}\n" * 8 }
      tiles :ground, "#" => :grass, "." => :mud
      background :field, tiles: :ground, map: ["#.#.", ".#.#"]
      image :dot, "." => :transparent, "r" => :red, colors: %i[transparent red] do
        "rr\nrr\n"
      end
      colors :warm, %i[transparent yellow]
      hero = sprite :dot, at: [10, 10]
      rock = sprite :dot, at: [40, 10]
      hits = 0
      fading = 100
      game_loop do
        hero.x += 3 if held(:right)
        hero.draw_with :warm if held(:right)
        hits += 1 if hero.overlaps?(rock)
        fade :black, fading
        fading = fading.approach(0, 10)
      end
    end

    GBC::CheckedRun.new.hold(:right).run(game, frames: 12)
  end

  # A sprite that starts behind the one background, where its see-through cells show it, and is
  # put in front of it, and then given a number naming no layer, which puts it back where it was
  # declared; a second sprite stays in front all along, the two crossing.
  def test_a_sprite_that_changes_layer_plays_as_the_interpreter_plays_it
    game = compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc)) do
      screen :tiled
      layers :back, :world, :front
      image(:grass, "g" => :green, "." => :transparent) { "#{'g.' * 4}\n" * 8 }
      tiles :ground, "#" => :grass
      layer(:world) { background :field, tiles: :ground, map: ["####"] * 4 }
      image :dot, "." => :transparent, "r" => :red, colors: %i[transparent red] do
        "rrrr\nrrrr\nrrrr\nrrrr\n"
      end
      image :ring, "." => :transparent, "y" => :yellow, colors: %i[transparent yellow] do
        "yyyy\ny..y\ny..y\nyyyy\n"
      end
      hero = layer(:back) { sprite :dot, at: [6, 6] }
      layer(:front) { sprite :ring, at: [8, 8] }
      pass = 0
      floor = -1
      game_loop do
        pass += 1
        floor = 0 if pass == 4
        floor = 5 if pass == 8
        hero.put_in_layer [:front], showing: floor
      end
    end

    green = VBlank::Graphics::Color.resolve(:green)
    red = VBlank::Graphics::Color.resolve(:red)
    shown = [3, 6, 11].map { |frames| GBC::CheckedRun.new.run(game, frames: frames).screen.pixel(6, 6) }
    assert_equal [green, red, green], shown, "behind the grass, in front of it, and back where it was declared"
  end

  # Every statement of the first slice, in one game: a scene picked by a `case` that changes the
  # scene it reads, a counted loop that stops early, beats, a call picked by a number past the end
  # of its list, a button held, and the sums and tests between them.
  def test_game_plays_as_the_interpreter_plays_it
    game = program do
      state = var :state, 0
      total = 0
      which = 0
      beats = 0
      func(:one) { total += 100 }
      func(:two) { total += 1000 }
      scene(:title) { state = 1 }
      scene(:play) do
        repeat(5, stop_when: total > 40) { |i| total += i * 3 }
        call %i[one two], number: which
        which += 1
      end
      game_loop do
        call({ 0 => :title, 1 => :play }, number: :state)
        every(3) { beats += 1 }
        if held(:a)
          total -= 7
        else
          total = total.clamp(-5, 5000)
        end
      end
    end

    run = GBC::CheckedRun.new.hold(:a).run(game, frames: 12)
    assert_equal 4, run[:beats]
    assert_operator run[:which], :>, 2, "the call picked past the end of its list called nothing and went on"
  end

  # Lists of bytes and of words, grown, shrunk from both ends, written into, filled and copied from
  # a table; a table of halves whose length is a power of two, read past its end (it wraps), and one
  # of bytes read past its end (it is held to its last entry). 300 in a byte reads back as 44.
  def test_lists_and_tables_play_as_the_interpreter_plays_them
    game = program do
      steps = table :steps, [3, -2, 300, 7], width: :half, signed: true
      odd = table :odd, [5, 6, 7], width: :byte
      trail = list :trail, capacity: 8, width: :byte
      words = list :words, capacity: 4
      bytes = list :bytes, capacity: 4, width: :byte
      i = 0
      sum = 0
      game_loop do
        trail.push steps[i]
        trail.shift if trail.length > 5
        bytes.copy_from(odd, at: i % 2, count: 2)
        words.push bytes[1]
        words.push odd[i + 10]
        words.push i
        words.fill 9, from: 2, count: 1
        words[0] = trail.last
        sum = sum + words[0] + words[1] + words[2] + trail.first
        3.times { words.pop }
        i += 1
      end
    end

    run = GBC::CheckedRun.new.run(game, frames: 10)
    assert_equal 5, run.list(:trail).length
  end

  # A number kept over the power going off, and a record saved, loaded back and checked by the game
  # itself: the cartridge's save memory ends as the interpreter's, byte for byte.
  def test_saves_play_as_the_interpreter_plays_them
    game = program do
      best = save_var :best, 5
      score = 0
      loaded = 0
      files = save_data(:files) { keep score }
      game_loop do
        best += 2
        score += 3
        files[0].save if score == 9
        if score == 15
          score = 0
          files[0].load
          loaded = score
        end
      end
    end

    store = SaveImage.new
    run = GBC::CheckedRun.new(save: store).run(game, frames: 40)
    assert_equal 9, run[:loaded]
  end

  # Two timers: a slow one read by its ticks, and a fast one whose ticks call a routine and stop it
  # once enough have gone by — a pass crossing two of its ticks runs its handler twice.
  def test_timers_play_as_the_interpreter_plays_them
    game = program do
      fast_count = 0
      func(:count_tick) { fast_count += 1 }
      slow = timer :slow, per_second: 7
      fast = timer :fast, per_second: 90
      fast.on_tick do
        call :count_tick
        fast.stop if fast_count >= 20
      end
      seen = 0
      game_loop { seen = slow.ticks }
    end

    run = GBC::CheckedRun.new.run(game, frames: 30)
    assert_equal 21, run[:fast_count], "stopped on the 20th tick, the first of a frame's two, and the second still ran"
  end

  # A song with its volume faded, a defined beep, a hit on the noise voice and a tone on the wave
  # voice: built by the lowering, and the game around them plays as the interpreter plays it. What
  # the speaker makes is not compared on the Color's run yet.
  def test_game_with_sound_plays_as_the_interpreter_plays_it
    game = compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc)) do
      enable_sound
      define_sound :ping, frequency: 880, duty: :quarter, decay: :fast, volume: 12
      song(:tune) { note :C4, :quarter }
      pass = 0
      game_loop do
        pass += 1
        play_song :tune if pass == 1
        beep :ping if pass == 2
        noise :explosion if pass == 3
        wave :triangle, :C4 if pass == 4
        stop_wave if pass == 6
        fade_music_out if pass == 7
        stop_music if pass == 9
      end
    end

    GBC::CheckedRun.new.run(game, frames: 12)
  end

  # A chance taken on the game's random numbers, and a byte read out of a block of data the
  # program declares, built as IR since no verb says either alone.
  def test_chance_and_data_byte_play_as_the_interpreter_plays_them
    build = VBlank::IR::Build
    game = build.program(
      build.data(:bytes, "\x05\xFA\x07".b),
      build.set(:roll, 30),
      build.loop_(build.wait_vblank,
                  build.set(:third, build.data_byte(:bytes, 1)),
                  build.if_(build.chance(build.var_ref(:roll), 40), build.add(:lucky, 1)),
                  build.add(:roll, 7)),
      console: :gbc
    )

    run = GBC::CheckedRun.new.run(game, frames: 6)
    assert_equal 250, run[:third]
  end

  # A game loop far bigger than a bank of the cartridge holds is cut into parts, each a routine of
  # its own called where its statements stood, and still plays as the interpreter plays it.
  def test_routine_bigger_than_bank_is_cut_into_parts
    # Built as IR: a game's `3000.times` is one counted loop, and this wants 3000 statements.
    build = VBlank::IR::Build
    game = build.program(
      build.set(:total, 0),
      build.loop_(build.wait_vblank,
                  *Array.new(3000) { |n| build.add(:total, n % 7) },
                  build.if_(build.binop(:>, build.var_ref(:total), build.int(1_000_000)), build.set(:total, 0))),
      console: :gbc
    )

    built = GBC.new.build(game).built
    assert built.code.key?("main_part1"), "the game loop was cut"
    run = GBC::CheckedRun.new.run(game, frames: 3)
    assert_operator run[:total], :>, 0
  end

  private

  def program(&game)
    builder = Builder.new
    builder.instance_eval(&game)
    builder.finalize_program
    builder.program.tap { |built| built.console = :gbc }
  end
end
