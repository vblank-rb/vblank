# frozen_string_literal: true

require "test_helper"

# Sprite tiles loaded and a group of `tile_pictures` shown on the pass that a tint changes the
# palettes, which is as much as a blank is asked to hold. The sprite table and the colours go before
# the tiles, so a game whose blank just holds them all takes no second frame, and one whose blank
# does not has every colour and every tile in by the next (Runtime::TileCopies).
class TestGBCTilesBesideColors < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  SETTLING_PASSES = 5
  EVERY = 8

  # A tint walks eight palettes on every pass, and a load that waited for it would be late.
  def test_a_load_beside_a_tint_on_every_pass_takes_no_second_frame
    [4, 8].each { |every| assert_empty late_passes(busy_game(load: 32, every: every, tinted: :each_pass), 600), "every #{every}" }
  end

  # Each of these fills its blank and no more.
  def test_a_game_whose_blank_just_holds_its_tiles_and_colors_takes_no_second_frame
    [{ load: 17, group: 24, lists: 3 }, { load: 24, group: 24, lists: 7, rate: 60 }, { load: 32, group: 8, lists: 3 },
     { load: 24, group: 16, lists: 3, recording: true, driver: false }, { load: 21, group: 16, lists: 7 },
     { load: 32, group: 28, lists: 7, driver: false }].each do |game|
      GBC::CheckedRun.new.run(busy_game(**game), frames: 60)

      assert_empty late_passes(busy_game(**game), 200), game.inspect
    end
  end

  # Too much for one blank: the pass that asks for it waits, once, so the one after it starts a
  # frame late, and no other does.
  def test_a_game_whose_blank_cannot_hold_its_tiles_and_colors_shows_them_all_a_frame_later
    [{ load: 32, group: 24, lists: 3 }, { load: 26, group: 16, lists: 7 },
     { load: 32, group: 32, lists: 7, driver: false }].each do |game|
      GBC::CheckedRun.new.run(busy_game(**game), frames: 60)
      late = late_passes(busy_game(**game), 200)

      assert_operator late.size, :>=, 20, game.inspect
      assert_empty late.reject { |pass, frames| pass % EVERY == 1 && frames == 2 }, game.inspect
    end
  end

  # All sixteen palettes, a long load and a large group on one pass, and nothing after it for a
  # while, so a colour or a tile lost there stays wrong.
  def test_every_palette_shows_beside_tiles_that_go_on_into_the_next_blank
    [{ load: 32, group: 40, lists: 7 }, { load: 32, group: 24, lists: 7 }, { load: 32, group: 40, lists: 3 },
     { load: 32, lists: 7, recording: true }].each do |game|
      GBC::CheckedRun.new.run(busy_game(every: 40, **game), frames: 130)
    end
    pass
  end

  # The passes that took more than one frame, each with how many.
  private def late_passes(program, frames)
    run = GBC::HeadlessRun.new.run(program, frames: frames)

    assert_equal frames, run[:pass]
    (SETTLING_PASSES...run[:pass]).map { |pass| [pass, run.frames_took(pass)] }.reject { |_, took| took == 1 }
  end

  # Every +every+ passes a set of +load+ sprite tiles is loaded and +group+ tiles of the background
  # show another picture. +lists+ lists of colours for the sprites and as many for the background
  # are tinted then, or on each pass. A song plays, on the sound driver at +rate+ or without it.
  private def busy_game(load:, group: 0, lists: 7, every: EVERY, tinted: :on_load, rate: nil, driver: true, recording: false)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      colors :ball, [:transparent, rgb(31, 0, 0), rgb(0, 31, 0), rgb(0, 0, 31)]
      colors :lamp, [:transparent, rgb(31, 31, 0), rgb(0, 31, 31), rgb(31, 0, 31)]
      lists.times do |i|
        colors :"front#{i}", [:transparent, rgb(31, i * 4, 9), rgb(0, 31, i), rgb(i * 4, 9, 31)]
        image :"dot#{i}", width: 8, height: 8, colors: :"front#{i}", places: Array.new(64, 1)
        sprite :"dot#{i}", at: [i * 16, 130]
        colors :"back#{i}", [:transparent, rgb(30, i * 4, 9), rgb(0, 30, i), rgb(i * 4, 9, 30)]
        image :"flat#{i}", width: 8, height: 8, colors: :"back#{i}", places: Array.new(64) { |a| 1 + ((a + i) % 3) }
      end
      3.times { |p| image :"art#{p}", width: 8, height: 8 * load, colors: :ball, places: Array.new(64 * load, p + 1) }
      set = sprite_tiles :ball_tiles, count: load, colors: :ball
      shown = (0...load).to_a.last(24)
      image :face, tiles_from: :ball_tiles, pieces: shown.each_with_index.map { |t, i| [(i % 4) * 8, (i / 4) * 8, t] }
      sprite :face, at: [0, 70]
      3.times { |p| image :"lit#{p}", width: 8, height: 8, colors: :lamp, places: Array.new(64, p + 1) }
      keys = {}
      lamps = tile_pictures(:lamps, tiles: Array.new(group) { |t| [:"t#{t}", %i[lit0 lit1 lit2]] }.to_h, colors: :lamp) if group > 0
      group.times { |t| keys[(0x100 + t).chr(Encoding::UTF_8)] = lamps[:"t#{t}"] }
      lists.times { |i| keys[(0x400 + i).chr(Encoding::UTF_8)] = :"flat#{i}" }
      tiles :field, keys
      last = keys.keys.last
      rows = keys.keys.each_slice(20).map { |row| row.join.ljust(20, last) }
      rows << (last * 20) while rows.size < 18
      background :ground, tiles: :field, map: rows
      enable_sound
      sound_driver(**(rate ? { interrupts_per_second: rate } : {})) if driver
      hum = sample :hum, pcm: Array.new(2048) { |i| (i / 16).even? ? 60 : -60 } if recording
      song :tune do
        tempo 150
        voice(:a) { 16.times { note :C4, :eighth; note :G4, :eighth } }
        voice(:b) { 16.times { note :E4, :eighth; note :C5, :eighth } }
      end
      pass = 0
      game_loop do
        pass += 1
        if pass == 3
          play_song :tune
          hum.play(loop: true) if recording
        end
        tint :red, 20 + ((pass & 1) * 10) if tinted == :each_pass
        if pass % every == 0
          kind = (pass / every) % 3
          tint :red, 6 + (kind * 10) if tinted == :on_load
          3.times { |p| set.copy_from(:"art#{p}", at: 0, count: load, to: 0) if kind == p }
          lamps.show kind if group > 0
        end
      end
    end
    b.finalize_program
    b.program
  end
end
