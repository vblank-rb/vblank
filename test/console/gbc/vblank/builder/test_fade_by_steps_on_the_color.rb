# frozen_string_literal: true

require "test_helper"
require "differential"

# `fade :white, by: n` and `back_by: n`: each of red, green and blue moves the same number of its
# 31 and stops at the end. Checked against the rule worked out here from the colours, and by each
# run's checked player against the interpreter on every frame.
class TestFadeByStepsOnTheColor < Minitest::Test
  include Differential

  TOP = 31
  # Colours whose channels sit at different heights, so each arrives on a frame of its own.
  FIELD_LISTS = {
    c0: [[0, 0, 0], [3, 17, 29], [31, 0, 9], [12, 26, 1]],
    c1: [[0, 0, 0], [28, 5, 14], [2, 30, 22], [19, 8, 31]],
    c2: [[0, 0, 0], [7, 7, 7], [24, 13, 0], [1, 21, 16]]
  }.freeze
  SPRITE_LISTS = {
    plain: [[0, 0, 0], [30, 2, 11], [4, 4, 4], [4, 4, 4]],
    other: [[0, 0, 0], [6, 27, 3], [4, 4, 4], [4, 4, 4]]
  }.freeze
  # The kinds a pass can ask for, by their number in the script.
  KINDS = { white_by: 1, white_back: 2, black_by: 3, black_back: 4, percent_white: 5, percent_black: 6, tint_red: 7 }.freeze
  SPRITE_AT = [64, 40].freeze
  # Where to look, and whose colour in which place is there: the field's three places, the bar
  # that shares the field's colours, the sprite, and the backdrop.
  POINTS = { field1: [1, 1], field2: [3, 1], field3: [5, 1], bar1: [1, 137], bar3: [5, 137],
             sprite: [65, 41], backdrop: [1, 9] }.freeze

  # One pass of the script: the fade said (KINDS, or nil for none said), how far, the field's
  # colouring and the sprite's.
  Pass = Data.define(:kind, :amount, :colouring, :sprite)

  private def step(kind, amount, colouring: 0, sprite: 0) = Pass.new(kind, amount, colouring, sprite)

  private def game(script, &each_pass)
    kinds = script.map { |p| p.kind ? KINDS.fetch(p.kind) : 0 }
    amounts = script.map(&:amount)
    colourings = script.map(&:colouring)
    sprites = script.map(&:sprite)
    last = script.length - 1
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      screen :tiled
      FIELD_LISTS.merge(SPRITE_LISTS).each do |name, list|
        colors name, list.map.with_index { |c, at| at.zero? ? :transparent : rgb(*c) }
      end
      image :stripes, width: 8, height: 8, colors: :c0, places: Array.new(64) { |i| [1, 1, 2, 2, 3, 3, 1, 1][i % 8] }
      image :blob, width: 8, height: 8, colors: :plain, places: [1] * 64
      tiles :ground, "#" => :stripes
      field = background :field, tiles: :ground, map: ["#" * 32, " " * 32] + Array.new(30) { "#" * 32 }
      status_bar :score, tiles: :ground, map: ["#" * 32] * 1, top: 136, shares_colors_with: field
      guy = sprite :blob, at: SPRITE_AT
      kind_of = table :kinds, kinds
      amount_of = table :amounts, amounts
      colouring_of = table :colourings, colourings
      sprite_of = table :sprite_colourings, sprites
      pass = var :pass, 0
      shown = var :shown, 0
      game_loop do
        at = pass.clamp(0, last)
        shown = at
        field.draw_with %i[c0 c1 c2], showing: colouring_of[at]
        guy.draw_with %i[plain other], showing: sprite_of[at]
        kind = kind_of[at]
        amount = amount_of[at]
        fade :white, by: amount if kind == KINDS[:white_by]
        fade :white, back_by: amount if kind == KINDS[:white_back]
        fade :black, by: amount if kind == KINDS[:black_by]
        fade :black, back_by: amount if kind == KINDS[:black_back]
        fade :white, amount if kind == KINDS[:percent_white]
        fade :black, amount if kind == KINDS[:percent_black]
        tint :red, amount if kind == KINDS[:tint_red]
        pass += 1
      end
    end
    builder.finalize_program
    builder.program
  end

  # The rule, for one channel +c+: `by:` walks c toward the far end, `back_by:` walks the far end
  # back toward c. Each stops where it was going.
  private def ruled(channel, kind, n)
    n = n.clamp(0, TOP)
    case kind
    when :white_by then [channel + n, TOP].min
    when :white_back then [TOP - n, channel].max
    when :black_by then [channel - n, 0].max
    when :black_back then [n, channel].min
    end
  end

  private def color_of(rgb, kind, n)
    r, g, b = rgb.map { |c| kind ? ruled(c, kind, n) : c }
    r | (g << 5) | (b << 10)
  end

  private def expected(pass, kind, amount)
    field = FIELD_LISTS.values[pass.colouring]
    sprite = SPRITE_LISTS.values[pass.sprite]
    { field1: field[1], field2: field[2], field3: field[3], bar1: field[1], bar3: field[3],
      sprite: sprite[1], backdrop: [0, 0, 0] }.transform_values { |rgb| color_of(rgb, kind, amount) }
  end

  # The points read at each frame of a run of +script+, by the pass the frame shows.
  private def pictures(script)
    player = game_player
    seen = {}
    player.each_vblank do |_frame|
      seen[player[:shown]] = POINTS.transform_values { |(x, y)| player.screen.pixel(x, y) }
    end
    player.run(game(script), frames: script.length + 3)
    seen
  end

  private def assert_passes_show(script, seen, over: script.each_index)
    over.each do |at|
      pass = script[at]
      next unless %i[white_by white_back black_by black_back].include?(pass.kind)

      assert_equal expected(pass, pass.kind, pass.amount), seen.fetch(at),
                   "pass #{at}: #{pass.kind} #{pass.amount}, colouring #{pass.colouring}"
    end
  end

  private def every_amount
    %i[white_by white_back black_by black_back].flat_map do |kind|
      (0..TOP).map { |n| step(kind, n, colouring: n % 3, sprite: n % 2) }
    end
  end

  def test_every_amount_both_ways_toward_white_and_black
    script = every_amount
    assert_passes_show(script, pictures(script))
  end

  # Out by 2, 4 ... 30, 31, the colouring changed while it is white, then back by the same.
  def test_out_to_white_and_back_to_another_colouring
    amounts = (1..15).map { |i| i * 2 } + [TOP]
    script = amounts.map { |n| step(:white_by, n) } +
             [step(:white_by, TOP, colouring: 0)] * 4 +
             [step(:white_by, TOP, colouring: 1)] * 4 +
             [step(:white_by, TOP, colouring: 2, sprite: 1)] * 4 +
             amounts.map { |n| step(:white_back, n, colouring: 2, sprite: 1) }
    seen = pictures(script)
    assert_passes_show(script, seen)
    (amounts.length...(amounts.length + 12)).each do |at|
      assert_equal [0x7FFF], seen.fetch(at).values.uniq, "pass #{at} is all white"
    end
  end

  def test_all_white_to_no_fade_shows_the_new_colours_at_once
    script = [step(:white_by, TOP)] * 3 + [step(:white_by, TOP, colouring: 1)] * 2 +
             [step(:white_by, 0, colouring: 2, sprite: 1)] * 3
    seen = pictures(script)
    assert_passes_show(script, seen)
    assert_equal color_of(FIELD_LISTS[:c2][1], nil, 0), seen.fetch(5)[:field1]
  end

  # 10 of the new kinds and 10 of the percentage form are three different pictures, and the last
  # said is the one in force, a tint included.
  def test_each_kind_of_fade_and_the_tint_are_told_apart_and_the_last_said_wins
    script = [
      step(:white_by, 10), step(:white_back, 10), step(:percent_white, 10), step(:white_by, 10),
      step(:percent_white, 10), step(:white_back, 10), step(:black_by, 10), step(:black_back, 10),
      step(:percent_black, 10), step(:tint_red, 10), step(:white_by, 10), step(:tint_red, 10),
      step(:white_back, 21), step(:white_by, 21), step(:percent_white, 0), step(:white_by, 0)
    ]
    seen = pictures(script)
    assert_passes_show(script, seen)
    # A percentage is a share of the way to white: 10 of 100 is a sixteenth, rounded down, so a
    # channel of 3 gains 1 and one of 29 gains nothing.
    r, g, b = FIELD_LISTS[:c0][1]
    share = [r, g, b].map { |c| c + ((TOP - c) / 16) }
    assert_equal share[0] | (share[1] << 5) | (share[2] << 10), seen.fetch(2)[:field1], "the percentage form"
  end

  def test_an_amount_worked_out_as_the_game_runs_is_held_to_its_ends
    script = [-40, -1, 0, 31, 32, 90].flat_map do |n|
      %i[white_by white_back black_by black_back].map { |kind| step(kind, n) }
    end
    assert_passes_show(script, pictures(script))
  end

  # A scene that brings its own colours in with its tiles, under a screen that is all white.
  def test_a_scene_arriving_stays_white
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      screen :tiled
      image :first_tile, width: 8, height: 8, data: Array.new(64, :red), colors: %i[transparent red]
      image :second_tile, width: 8, height: 8, data: Array.new(64, :blue), colors: %i[transparent blue]
      tiles :first_ground, "#" => :first_tile
      tiles :second_ground, "#" => :second_tile
      mode = var :mode, 0
      pass = var :pass, 0
      scene(:dawn) do
        background :one, tiles: :first_ground, map: ["#" * 32] * 32
        fade :white, by: 31
      end
      scene(:dusk) do
        background :two, tiles: :second_ground, map: ["#" * 32] * 32
        fade :white, by: 31 if pass < 8
        fade :white, back_by: 31 if pass >= 8
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        case mode
        when 0 then call :dawn
        when 1 then call :dusk
        end
      end
    end
    builder.finalize_program
    player = game_player
    seen = []
    player.each_vblank { |_frame| seen << player.screen.pixel(20, 20) }
    player.run(builder.program, frames: 14)

    assert_equal [0x7FFF], seen[1..6].uniq, "white through the change of scene: #{seen.inspect}"
    assert_equal Color.resolve(:blue), seen.last
  end

  # A list the game recolors under a screen that is all white, and the sprite drawn with it.
  def test_a_recolor_stays_white_and_shows_whole_when_the_fade_goes
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      screen :tiled
      colors :shirt, %i[transparent red]
      colors :green_shirt, %i[transparent green]
      colors :blue_shirt, %i[transparent blue]
      image :solid, width: 8, height: 8, colors: :shirt, places: [1] * 64
      tiles :ground, "#" => :solid
      field = background :field, tiles: :ground, map: ["#" * 32] * 32
      field.draw_with({ shirt: :shirt })
      sprite :guy, at: [64, 40], image: :solid, draw_with: :shirt
      pass = var :pass, 0
      game_loop do
        pass += 1
        recolor :shirt, %i[green_shirt blue_shirt], showing: pass.clamp(0, 5) / 5
        fade :white, by: 31 if pass < 9
        fade :white, by: 0 if pass >= 9
      end
    end
    builder.finalize_program
    player = game_player
    seen = []
    player.each_vblank { |_frame| seen << [player.screen.pixel(20, 20), player.screen.pixel(68, 44)] }
    player.run(builder.program, frames: 14)

    assert_equal [[0x7FFF, 0x7FFF]], seen[1..7].uniq, seen.inspect
    assert_equal [Color.resolve(:blue)] * 2, seen.last, seen.inspect
  end

  def test_a_fade_written_once_is_replaced_by_a_running_fade_out_on_the_next_frame
    brick = [3, 17, 29]
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      screen :tiled
      image :brick, width: 8, height: 8, data: Array.new(64, rgb(3, 17, 29))
      tiles :ground, "#" => :brick
      background :field, tiles: :ground, map: ["#" * 32] * 32
      pass = var :pass, 0
      game_loop do
        pass += 1
        fade_out :black, frames: 8 if pass == 2
        fade :white, by: 9 if pass == 4
      end
    end
    builder.finalize_program

    assert_equal color_of(brick, :white_by, 9), game_player.run(builder.program, frames: 4).screen.pixel(20, 20)
    assert_equal 0, game_player.run(builder.program, frames: 14).screen.pixel(20, 20)
  end

  # More lists of sprite colours than the console numbers in a byte, in one scene, so it keeps them
  # in pages: each sprite changes its list under a screen that is all white, and the last ones are
  # shown whole when the fade goes.
  def test_more_than_254_sprite_lists_change_under_a_white_screen
    sprites = 8
    each = 33
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      screen :tiled
      image :ship, width: 8, height: 8, data: Array.new(64, :red), colors: %i[transparent red]
      scene :field do
        ships = Array.new(sprites) do |i|
          lists = Array.new(each) do |step|
            colors :"list#{i}_#{step}", [:transparent, rgb(step % 32, i * 3, 7)]
            :"list#{i}_#{step}"
          end
          ship = sprite :"ship#{i}", at: [8 + (i * 16), 40], facing: { ship: :ship }
          [ship, lists]
        end
        tick = var :tick, 0
        ships.each { |ship, lists| ship.draw_with lists, showing: tick.clamp(0, each - 1) }
        fade :white, by: 31 if tick < each
        fade :white, by: 0 if tick >= each
        tick += 1
      end
      mode = var :mode, 0
      game_loop { call({ 0 => :field }, number: mode) }
    end
    builder.finalize_program
    player = game_player
    seen = []
    player.each_vblank { |_frame| seen << player.screen.pixel(12, 44) }
    player.run(builder.program, frames: each + 8)

    assert_equal [0x7FFF], seen[3...each].uniq, "white while the lists change"
    last = (each - 1) % 32
    assert_equal last | (7 << 10), seen.last
    assert_equal last | (21 << 5) | (7 << 10), player.screen.pixel(124, 44)
  end

  # Pictures that show their list's first colour, on a field and on a bar that shares its colours.
  def test_a_bar_sharing_the_colors_of_pictures_that_show_place_0_fades_with_its_field
    lists = { c0: [[3, 17, 29], [31, 0, 9]], c1: [[28, 5, 14], [2, 30, 22]] }
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      screen :tiled
      lists.each { |name, list| colors name, list.map { |c| rgb(*c) } }
      image :split, width: 8, height: 8, colors: :c0, places: Array.new(64) { |i| (i % 8) / 4 },
                    first_color_solid: true
      tiles :ground, "#" => :split
      field = background :field, tiles: :ground, map: ["#" * 32] * 32
      status_bar :score, tiles: :ground, map: ["#" * 32], top: 136, shares_colors_with: field
      pass = var :pass, 0
      game_loop do
        field.draw_with %i[c0 c1], showing: pass.clamp(0, 9) / 4
        fade :white, by: 10 if pass < 4
        fade :white, back_by: 12 if pass >= 4 && pass < 8
        fade :black, by: 7 if pass >= 8
        pass += 1
      end
    end
    builder.finalize_program
    seen = { 2 => [:c0, :white_by, 10], 6 => [:c1, :white_back, 12], 12 => [:c2, :black_by, 7] }
    seen.each do |frames, (name, kind, n)|
      screen = game_player.run(builder.program, frames: frames).screen
      # Past the second list the pictures are in their own colours.
      list = lists.fetch(name, lists[:c0])
      [1, 137].each do |y|
        at = "row #{y}, frame #{frames}"
        assert_equal color_of(list[0], kind, n), screen.pixel(1, y), "place 0, #{at}"
        assert_equal color_of(list[1], kind, n), screen.pixel(5, y), "place 1, #{at}"
      end
    end
  end

  # A painted screen on the Color, which keeps its picture in tiles.
  def test_a_painted_screen_fades_by_steps
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      screen :bitmap
      clear_screen rgb(3, 17, 29)
      pass = var :pass, 0
      game_loop do
        fade :white, by: pass
        pass += 1
      end
    end
    builder.finalize_program
    [1, 5, 16, 34].each do |frames|
      assert_backends_agree(builder.program, frames: frames)
    end
    screen = game_player.run(builder.program, frames: 40).screen
    assert_equal 0x7FFF, screen.pixel(30, 30)
  end

  # What each said of a fade in the same pass leaves, against a running `fade_out` too: the runs
  # hold each to the interpreter on every frame.
  def test_a_new_fade_beside_a_tint_a_percentage_and_a_fade_out_agrees_in_either_order
    brick = [3, 17, 29]
    stepped = color_of(brick, :white_by, 9)
    # A tint of red by 40 is 96 of 256 toward (31, 0, 0); a percentage fade toward black by 40 takes
    # 96 of 256 of each channel away, the share rounded down. A running fade_out writes its fade at
    # the start of a frame, so a fade written on every pass wins over it in either order.
    red = ((3 * 160) + (31 * 96)) / 256
    tinted = red | (((17 * 160) / 256) << 5) | (((29 * 160) / 256) << 10)
    darkened = (3 - 1) | ((17 - 6) << 5) | ((29 - 10) << 10)
    winners = {
      fade_then_tint: tinted, tint_then_fade: stepped,
      fade_then_percent: darkened, percent_then_fade: stepped,
      fade_out_then_fade: stepped, fade_then_fade_out: stepped
    }
    orders = {
      fade_then_tint: proc { fade :white, by: 9; tint :red, 40 },
      tint_then_fade: proc { tint :red, 40; fade :white, by: 9 },
      fade_then_percent: proc { fade :white, by: 9; fade :black, 40 },
      percent_then_fade: proc { fade :black, 40; fade :white, by: 9 },
      fade_out_then_fade: proc { fade_out :black, frames: 8; fade :white, by: 9 },
      fade_then_fade_out: proc { fade :white, by: 9; fade_out :black, frames: 8 }
    }
    orders.each do |name, said|
      builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
      builder.instance_eval do
        screen :tiled
        image :brick, width: 8, height: 8, data: Array.new(64, rgb(3, 17, 29))
        tiles :ground, "#" => :brick
        background :field, tiles: :ground, map: ["#" * 32] * 32
        pass = var :pass, 0
        game_loop do
          pass += 1
          instance_exec(&said) if pass >= 2
        end
      end
      builder.finalize_program
      [3, 5, 8, 14].each { |frames| assert_backends_agree(builder.program, frames: frames, name: "#{name} #{frames}") }
      screen = game_player.run(builder.program, frames: 14).screen
      assert_equal winners.fetch(name), screen.pixel(20, 20), "which fade wins: #{name}"
    end
  end
end
