# frozen_string_literal: true

require "test_helper"

# Loads of sprite tiles on the color (GBC::Lowering::SpriteTiles, Runtime::SpriteTileLoads): a load
# is noted in the pass and copied from the cartridge in the blank after it (Runtime::TileCopies),
# and a blank holds the copies of a few loads.
class TestGBCSpriteTileLoads < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  MOST = GBC::Runtime::SpriteTileLoads::MOST_LOADS

  def test_a_pass_loading_more_than_the_blank_holds_stops_the_game_and_says_so
    error = assert_raises(VBlank::IR::ProgramError) do
      GBC::HeadlessRun.new.run(loading_game(MOST + 1), frames: 3)
    end

    assert_includes error.message, "more than #{MOST} times in one pass"
  end

  def test_a_pass_loading_as_many_as_the_blank_holds_agrees_with_the_interpreter
    GBC::CheckedRun.new.run(loading_game(MOST), frames: 3)
    pass
  end

  # A copy into picture memory is lost while the display draws it (Pan Docs, "VRAM DMA
  # Transfers"), so a load that ends past the blank stays owed and is made again in the next one.
  def test_a_load_that_ends_past_the_blank_is_made_again_in_the_next_one
    GBC::CheckedRun.new.run(crowded_game(tiles: 96), frames: 30)
    pass
  end

  # The set's last tile is loaded once, and the loads of all before it leave it as it is.
  def test_a_load_longer_than_a_blank_goes_in_over_several_and_no_further
    GBC::CheckedRun.new.run(crowded_game(tiles: 128, kept: 1), frames: 30)
    pass
  end

  # A table's lower field: groups of lamps that owe nothing, a status bar the sprites go behind,
  # pictures grouped by room, a tune on the sound driver woken once a frame, and a ball of 32 sprite
  # tiles loaded every few passes. Each load lands in the blank after its pass, whatever the number
  # of groups, so no pass takes a second frame.
  def test_a_load_that_fits_the_blank_lands_after_its_own_pass_however_many_groups_the_game_has
    [6, 8, 12].each do |groups|
      program = table_game(groups: groups, recording: false)

      GBC::CheckedRun.new.run(program, frames: 60)
      run = GBC::HeadlessRun.new.run(program, frames: 120)

      assert_empty (5..90).reject { |pass| run.frames_took(pass) == 1 }, "#{groups} groups"
    end
  end

  # With a recording too, the pass comes to the load late in its blank, and too late to copy it. In
  # the next blank it is copied first of all, so it takes one frame more and the game goes on.
  def test_a_load_beside_a_recording_waits_no_more_than_one_blank_and_the_game_goes_on
    program = table_game(groups: 6, recording: true)

    GBC::CheckedRun.new.run(program, frames: 90)
    run = GBC::HeadlessRun.new.run(program, frames: 120)

    assert_operator (5..60).map { |pass| run.frames_took(pass) }.max, :<=, 2
  end

  # A load of the whole set takes several blanks. A wake that comes due once it is in is not held
  # for the copies.
  def test_a_wake_after_the_last_of_a_long_load_plays_as_it_comes_due
    GBC::CheckedRun.new.run(table_game(groups: 0, recording: true, loaded: 128, plain: true), frames: 60)
    pass
  end

  # Long loads and nothing else, beside a driver whose wakes come at any point of the blank: each
  # wake is heard on the frame the interpreter hears it.
  def test_the_wakes_beside_a_load_of_several_blanks_play_on_their_own_frames
    [64, 96].each do |tiles|
      GBC::CheckedRun.new.run(still_game(tiles: tiles, rate: Rational(8000, 28)), frames: 90)
    end
    pass
  end

  # The first load of the pass goes in, and the second misses the blank. The next blank goes on from
  # the second, and the first is not done again in its place.
  def test_the_load_that_missed_is_the_one_copied_in_the_next_blank
    GBC::CheckedRun.new.run(two_loads_game, frames: 30)
    pass
  end

  # The sprite table goes ahead of the tiles, so where a load misses its blank the sprite is at its
  # new place in its old tiles, or some of them, until the next one: one frame, and not two.
  def test_a_sprite_shows_its_old_tiles_at_its_new_place_for_one_frame_at_most
    [[16, 6, true], [32, 1, true], [32, 20, false]].each do |load, group, recording|
      seen = places_and_tiles(moving_load_game(load: load, group: group, recording: recording))

      assert_empty seen.each_cons(2).select { |pair| pair.none? { |place, tiles| place == tiles } }, "#{load} tiles beside #{group}"
      assert_operator seen.map(&:first).tally.values.min.to_i, :>=, 50, "#{load} tiles beside #{group}"
    end
  end

  def test_a_game_that_loads_no_tiles_carries_no_routine_for_them
    code = GBC.new.build(loading_game(0)).built.code

    refute code.key?("rt_sprite_tile_loads_full")
    refute code.key?("rt_tiles_copy")
  end

  private

  # On each frame the sprite is at one of its three places, and shows tiles there, as
  # [the place's number, the tiles' number]. A set's tiles are all red, green or blue.
  def places_and_tiles(program)
    reader = VBlank::Diagnostics::Verifier.new(GBC.new.build(program), frames: 0)
    Array.new(300) do
      reader.step
      backdrop = reader.pixel_gba(156, 4)
      place = (0...3).find { |p| reader.pixel_gba((p * 48) + 4, 64) != backdrop }
      next unless place

      [place, [reader.red?((place * 48) + 4, 64), reader.green?((place * 48) + 4, 64),
               reader.blue?((place * 48) + 4, 64)].index(true)]
    end.compact
  ensure
    reader&.close
  end

  # A sprite of +load+ tiles moved to another place each time another of three sets of its tiles is
  # loaded, every fourth pass, beside a group of +group+ tiles that changes then too.
  def moving_load_game(load:, group:, recording:)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      colors :ball, [:transparent, rgb(31, 0, 0), rgb(0, 31, 0), rgb(0, 0, 31)]
      colors :felt, [:transparent, rgb(3, 3, 3), rgb(5, 5, 5), rgb(7, 7, 7)]
      3.times { |p| image :"art#{p}", width: 8, height: 8 * load, colors: :ball, places: Array.new(64 * load, p + 1) }
      set = sprite_tiles :ball_tiles, count: load, colors: :ball
      image :face, tiles_from: :ball_tiles, pieces: Array.new(load) { |t| [(t % 4) * 8, (t / 4) * 8, t] }
      ball = sprite :face, at: [0, 60]
      3.times { |p| image :"lit#{p}", width: 8, height: 8, colors: :felt, places: Array.new(64, p + 1) }
      lamps = tile_pictures :lamps, tiles: Array.new(group) { |t| [:"t#{t}", %i[lit0 lit1 lit2]] }.to_h, colors: :felt
      keys = Array.new(group) { |i| (0x100 + i).chr(Encoding::UTF_8) }
      tiles :field, keys.each_with_index.to_h { |key, t| [key, lamps[:"t#{t}"]] }
      background :ground, tiles: :field, map: Array.new(17, keys.first * 20) + [keys.join.ljust(20, keys.first)]
      enable_sound
      sound_driver
      hum = sample :hum, pcm: Array.new(2048) { |i| (i / 16).even? ? 60 : -60 } if recording
      song(:tune) do
        tempo 150
        8.times { note :C4, :eighth; note :G4, :eighth }
      end
      pass = 0
      game_loop do
        pass += 1
        if pass == 3
          play_song :tune
          hum.play(loop: true) if recording
        end
        if pass % 4 == 0
          kind = (pass / 4) % 3
          3.times { |p| set.copy_from(:"art#{p}", at: 0, count: load, to: 0) if kind == p }
          ball.x = kind * 48
          lamps.show kind
        end
      end
    end
    b.finalize_program
    b.program
  end

  # Two loads in one pass, of tiles that change with the pass: one of 4, then one of 100 that no
  # blank has room for beside it and the sprite table and the palettes.
  def two_loads_game
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      8.times do |i|
        colors :"c#{i}", [:transparent, rgb(31, i * 4, 0), rgb(0, 31, i * 4), rgb(i * 4, 0, 31)]
        image :"dot#{i}", width: 8, height: 8, colors: :"c#{i}", places: Array.new(64, 1)
        sprite :"dot#{i}", at: [i * 16, 100]
      end
      image :red, width: 8, height: 8 * 104, colors: :c0, places: Array.new(64 * 104, 1)
      image :green, width: 8, height: 8 * 104, colors: :c0, places: Array.new(64 * 104, 2)
      set = sprite_tiles :ball_tiles, count: 104, colors: :c0
      image :face, tiles_from: :ball_tiles, pieces: [[0, 0, 0], [8, 0, 3], [16, 0, 4], [24, 0, 50], [32, 0, 103]]
      sprite :face, at: [40, 20]
      pass = 0
      game_loop do
        pass += 1
        tint :red, 20 + ((pass & 1) * 10)
        if (pass & 1) == 0
          set.copy_from :red, at: 0, count: 4, to: 0
          set.copy_from :green, at: 4, count: 100, to: 4
        else
          set.copy_from :green, at: 0, count: 4, to: 0
          set.copy_from :red, at: 4, count: 100, to: 4
        end
      end
    end
    b.finalize_program
    b.program
  end

  # A table's lower field, as the tests that call it say, with a recording or without. +loaded+
  # tiles are loaded each time, of which the ball's pose shows 32. +plain+ leaves out the status
  # bar and the pictures grouped by room.
  def table_game(groups:, recording:, loaded: 32, plain: false)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      colors :felt, [:transparent, rgb(0, 8, 31), rgb(0, 20, 31), rgb(10, 28, 31)]
      colors :lamp, [:transparent, rgb(31, 20, 0), rgb(4, 28, 4), rgb(20, 31, 10)]
      colors :ball, [:transparent, rgb(31, 31, 31), rgb(20, 20, 20), rgb(31, 0, 0)]
      3.times { |p| image :"lit#{p}", width: 8, height: 8, colors: :lamp, places: Array.new(64, p + 1) }
      image :cloth, width: 8, height: 8, colors: :felt, places: Array.new(64, 1)
      lamps = Array.new(groups) do |g|
        tile_pictures :"lamp#{g}", colors: :lamp, tiles: Array.new(2) { |t| [:"t#{t}", %i[lit0 lit1 lit2]] }.to_h
      end
      cells = lamps.flat_map { |lamp| [lamp[:t0], lamp[:t1]] }
      keys = [*"a".."z"].first(cells.size)
      tiles :field, { "." => :cloth }.merge(keys.zip(cells).to_h)
      rows = keys.each_slice(20).map { |row| row.join.ljust(32, ".") }
      background :ground, tiles: :field, map: rows + Array.new(32 - rows.size) { "." * 32 }
      unless plain
        tiles :bar_tiles, "#" => :lit2
        bar = status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: screen_height - 16
        bar.covers_sprites = true
      end
      3.times { |p| image :"art#{p}", width: 8, height: 8 * loaded, colors: :ball, places: Array.new(64 * loaded, p + 1) }
      set = sprite_tiles :ball_tiles, count: loaded, colors: :ball
      image :face, tiles_from: :ball_tiles, pieces: Array.new(32) { |i| [(i % 8) * 8, (i / 8) * 8, i] }
      ball = sprite :face, at: [40, 60]
      image :dot, width: 8, height: 8, colors: :ball, places: Array.new(64, 1)
      dots = Array.new(4) { |i| sprite :dot, at: [i * 16, 20 + (i * 8)] }
      unless plain
        8.times { |r| image :"thing#{r}", width: 16, height: 16, colors: :ball, places: Array.new(256, (r % 3) + 1) }
        rooms = picture_groups :rooms, 4.times.to_h { |r| [r, [:"thing#{r * 2}", :"thing#{(r * 2) + 1}"]] }
        rooms.show 0
        sprite :thing0, at: [100, 20]
      end
      enable_sound
      # Without a recording the driver is woken once a frame. With one it keeps its own rate, which
      # takes more of each blank.
      sound_driver(**(recording ? {} : { interrupts_per_second: 4_194_304 / 70_224r }))
      hum = sample :hum, pcm: Array.new(4096) { |i| (i / 16).even? ? 60 : -60 } if recording
      song(:tune) do
        tempo 150
        8.times { note :C4, :eighth; note :G4, :eighth }
      end
      pass = 0
      kind = 0
      game_loop do
        pass += 1
        ball.move_to (pass & 63) + 20, 60
        dots.each { |d| d.x = (pass & 63) + 10 }
        if pass == 3
          play_song :tune
          hum.play(loop: true) if recording
        end
        if pass % 6 == 0
          kind = (kind + 1) % 3
          if kind == 0
            set.copy_from :art0, at: 0, count: loaded, to: 0
          elsif kind == 1
            set.copy_from :art1, at: 0, count: loaded, to: 0
          else
            set.copy_from :art2, at: 0, count: loaded, to: 0
          end
        end
      end
    end
    b.finalize_program
    b.program
  end

  # A face of 16 sprite tiles of a set of +tiles+, the whole set loaded on every pass, red and green
  # in turn, on passes that also send every sprite and every palette.
  # The last +kept+ tiles of the set are loaded on the first pass alone, from the red art.
  def crowded_game(tiles:, kept: 0)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      8.times do |i|
        colors :"c#{i}", [:transparent, rgb(31, i * 4, 0), rgb(0, 31, i * 4), rgb(i * 4, 0, 31)]
        image :"dot#{i}", width: 8, height: 8, colors: :"c#{i}", places: Array.new(64, 1)
        sprite :"dot#{i}", at: [i * 16, 100]
      end
      image :red, width: 8, height: 8 * 128, colors: :c0, places: Array.new(64 * 128, 1)
      image :green, width: 8, height: 8 * 128, colors: :c0, places: Array.new(64 * 128, 2)
      set = sprite_tiles :ball_tiles, count: tiles, colors: :c0
      pieces = Array.new(16) { |i| [(i % 8) * 8, (i / 8) * 8, tiles - 1 - (i * 3)] }
      image :face, tiles_from: :ball_tiles, pieces: pieces
      sprite :face, at: [40, 20]
      pass = 0
      game_loop do
        pass += 1
        tint :red, 20 + ((pass & 1) * 10)
        if (pass & 1) == 0
          set.copy_from :red, at: 0, count: tiles - kept, to: 0
        else
          set.copy_from :green, at: 0, count: tiles - kept, to: 0
        end
        set.copy_from :red, at: tiles - kept, count: kept, to: tiles - kept if kept > 0 && pass == 1
      end
    end
    b.finalize_program
    b.program
  end

  # Nothing but a load of +tiles+ each pass, the same art each time and no sprite moved, so a share
  # that puts the load off sends nothing. A tune plays on a driver woken +rate+ times a second.
  def still_game(tiles:, rate:)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      colors :ball, %i[transparent red green white]
      image :art, width: 8, height: 8 * tiles, colors: :ball, places: Array.new(64 * tiles, 2)
      set = sprite_tiles :ball_tiles, count: tiles, colors: :ball
      image :face, tiles_from: :ball_tiles, pieces: [[0, 0, 0]]
      sprite :face, at: [40, 20]
      enable_sound
      sound_driver interrupts_per_second: rate
      song(:tune) do
        tempo 150
        8.times { note :C4, :eighth; note :G4, :eighth }
      end
      pass = 0
      game_loop do
        pass += 1
        play_song :tune if pass == 3
        set.copy_from :art, at: 0, count: tiles, to: 0
      end
    end
    b.finalize_program
    b.program
  end

  # A pose of one tile, and +loads+ loads of it each pass, each from the next tile of the art.
  def loading_game(loads)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      colors :ball, %i[transparent red green white]
      image :art, width: 8, height: 32, colors: :ball, places: (0...4).flat_map { |tile| [tile % 3 + 1] * 64 }
      set = sprite_tiles :ball_tiles, count: 1, colors: :ball
      image :ball, tiles_from: :ball_tiles, pieces: [[0, 0, 0]]
      sprite :ball, at: [40, 40]
      game_loop do
        loads.times { |k| set.copy_from :art, at: k % 4, count: 1, to: 0 }
      end
    end
    b.finalize_program
    b.program
  end
end
