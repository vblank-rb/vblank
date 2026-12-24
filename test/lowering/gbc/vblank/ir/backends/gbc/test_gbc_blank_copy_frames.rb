# frozen_string_literal: true

require "test_helper"

# Tiles are copied as each pass ends and looked at after (Runtime::TileCopies), which must cost a
# game whose tiles just fit its blank nothing: a copy a few instructions later would miss, and its
# pass would take a second frame. Each game here loads a set of sprite tiles every few passes beside
# groups of `tile_pictures`, with a song on the sound driver, so its blank is nearly full, and no
# pass of any may take a second frame.
class TestGBCBlankCopyFrames < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  EVERY = [4, 6, 8].freeze
  PASSES = 600
  SETTLING_PASSES = 5

  def test_a_load_beside_two_groups = assert_no_late_pass(load: 32, groups: [12, 12])

  def test_a_load_beside_a_group = assert_no_late_pass(load: 32, groups: [12])

  def test_a_load_beside_a_larger_group = assert_no_late_pass(load: 32, groups: [20])

  def test_a_load_beside_a_group_with_every_palette_changing
    assert_no_late_pass(load: 16, groups: [30], tinted: true)
  end

  def test_a_load_after_a_group_beside_a_recording
    assert_no_late_pass(load: 16, groups: [6], recording: true)
  end

  def test_a_long_load_beside_a_recording
    assert_no_late_pass(load: 32, recording: true)
  end

  def test_a_load_beside_many_sprites_and_a_recording
    assert_no_late_pass(load: 16, sprites: 20, recording: true)
  end

  private

  def assert_no_late_pass(**game)
    late = EVERY.to_h do |every|
      run = GBC::HeadlessRun.new.run(walking_game(every: every, **game), frames: PASSES)

      assert_equal PASSES, run[:pass]
      [every, (SETTLING_PASSES...run[:pass]).count { |pass| run.frames_took(pass) > 1 }]
    end

    assert_empty late.reject { |_, count| count.zero? }
  end

  # A sprite of `load` tiles and `sprites` small ones walking, its tiles loaded from another of four
  # sets every `every` passes, when each group of `groups` shows its next picture too.
  def walking_game(every:, load:, groups: [], sprites: 4, tinted: false, recording: false)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      colors :ball, [:transparent, rgb(31, 0, 0), rgb(0, 31, 0), rgb(0, 0, 31)]
      colors :bg, [:transparent, rgb(31, 31, 0), rgb(0, 31, 31), rgb(31, 0, 31)]
      4.times do |p|
        image :"art#{p}", width: 8, height: 8 * load, colors: :ball, places: Array.new(64 * load) { |i| (((i / 64) + p) % 3) + 1 }
      end
      set = sprite_tiles :ball_tiles, count: load, colors: :ball
      wide = [load, 4].min
      pieces = (0...load).to_a.first(32).map { |t| [(t % wide) * 8, (t / wide) * 8, t] }
      image :face, tiles_from: :ball_tiles, pieces: pieces
      ball = sprite :face, at: [10, 20]
      image :dot, width: 8, height: 8, colors: :ball, places: Array.new(64, 1)
      dots = Array.new(sprites) { |i| sprite :dot, at: [i * 14, 120] }
      3.times { |p| image :"g#{p}", width: 8, height: 8, colors: :bg, places: Array.new(64, p + 1) }
      image :still, width: 8, height: 8, colors: :bg, places: Array.new(64) { |i| (i % 3) + 1 }
      shown = groups.each_with_index.map do |size, g|
        tile_pictures :"b#{g}", tiles: Array.new(size) { |t| [:"t#{t}", %i[g0 g1 g2]] }.to_h, colors: :bg
      end
      drawn = shown.zip(groups).flat_map { |group, size| Array.new(size) { |t| group[:"t#{t}"] } }
      keys = Array.new(drawn.size) { |i| (0x100 + i).chr(Encoding::UTF_8) }
      tiles :field, { "." => :still }.merge(keys.zip(drawn).to_h)
      rows = keys.each_slice(20).map { |row| row.join.ljust(20, ".") }
      rows << ("." * 20) while rows.size < 18
      background :ground, tiles: :field, map: rows
      enable_sound
      sound_driver
      hum = sample :hum, pcm: Array.new(2048) { |i| (i / 16).even? ? 60 : -60 } if recording
      song :tune do
        tempo 150
        voice(:a) { 16.times { note :C4, :eighth; note :G4, :eighth } }
        voice(:b) { 16.times { note :E4, :eighth; note :C5, :eighth } }
      end
      pass = 0
      x = 10
      game_loop do
        pass += 1
        if pass == 3
          play_song :tune
          hum.play(loop: true) if recording
        end
        x += 1
        x = 10 if x > 100
        ball.x = x
        if pass % every == 0
          k = (pass / every) & 3
          4.times { |p| set.copy_from(:"art#{p}", at: 0, count: load, to: 0) if k == p }
        end
        dots.each { |dot| dot.x = x }
        tint :red, 20 + ((pass & 1) * 10) if tinted
        shown.each { |group| group.show((pass / every) % 3) } if pass % every == 0
      end
    end
    b.finalize_program
    b.program
  end
end
