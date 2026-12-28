# frozen_string_literal: true

require "test_helper"

# Every frame of a game that switches scenes shows what the interpreter's shows. Scenes take turns
# in the console's memory for sprite pictures, and the list of sprites on the screen is written in
# the gap between frames, so a scene's pictures must come in with its list and not before it.
class TestGBASceneSwitchPicture < Minitest::Test
  include EmulatorSupport

  GBA = VBlank::IR::Backends::GBA
  Reference = VBlank::IR::Backends::Reference
  FRAMES = 14

  def setup
    require_emulator!
  end

  # A scene's sprite colors go across as the pass starts, after its page is up. In a game whose
  # colors change they wait in a copy first, and must not wait for the next gap there.
  def test_a_scene_sprite_shows_with_its_first_page_in_a_game_that_tints
    program = VBlank.game("FIRSTSPR", consoles: [:gba]) do
      image(:ship, "#" => :cyan) { (["#" * 16] * 16).join("\n") }
      mode = 0
      pass = 0
      scene :title do
        screen :bitmap, tear_free: true
        sprite :one, at: [30, 60], facing: { still: :ship }, over_picture: true
        clear_screen :green
        fill_rect 40, 30, 70, 60, :red
      end
      game_loop do
        pass += 1
        tint :blue, 50 if pass == 100
        case mode
        when 0 then call :title
        end
      end
    end.program(console: :gba)
    model, console = [Reference.new, GBA::HeadlessRun.new].map do |run|
      seen = []
      run.each_vblank { |_| seen << run.screen.pixel(42, 69) }
      run.run(program, frames: 4)
      seen
    end

    assert_equal model.drop(1), console.drop(1)
  end

  def test_a_scenes_words_come_on_screen_at_its_own_places
    assert_same_frames(game do
      scene(:play) { draw_text "PLAY", 0, 0, :white }
      scene(:over) { draw_text "OVER", 0, 16, :white }
    end)
  end

  def test_a_scenes_sprites_come_on_screen_at_its_own_places
    assert_same_frames(game do
      image(:red_box, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:green_bars, "#" => :green, "." => :white) { (["##..##.."] * 8).join("\n") }
      scene(:play) { sprite(:one, at: [40, 40], facing: { right: :red_box }) }
      scene(:over) { sprite(:two, at: [80, 80], facing: { right: :green_bars }) }
    end)
  end

  # Two scenes picked by two variables are both up in one pass, so each scene's pictures and
  # colors must be in the console's memory together.
  def test_two_scenes_up_at_once_show_their_own_pictures_and_colors
    two = VBlank.game("BOTH", consoles: [:gba]) do
      screen :tiled
      image(:red_box, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:green_bars, "#" => :green, "." => :white) { (["##..##.."] * 8).join("\n") }
      mode = :play
      hud = :clock
      scene(:play) { sprite(:one, at: [40, 40], facing: { right: :red_box }) }
      scene(:clock) { sprite(:two, at: [80, 80], facing: { right: :green_bars }) }
      scene(:blank) {}
      t = 0
      game_loop do
        t += 1
        mode = :play if t == 99
        hud = :blank if t == 99
        call mode
        call hud
      end
    end

    assert_same_frames(two.program(console: :gba))
  end

  # Two scenes up at once share one table of colors where a third scene's colors leave no room
  # for all. A list of colors one of the two changes keeps its colors though the other's table
  # goes in after its own.
  def test_a_changed_list_keeps_its_colors_beside_another_scene_of_its_table
    inks = Array.new(18) { |n| VBlank::Graphics::Color.rgb(n + 8, 31 - n, (n * 3) % 32) }
    program = VBlank.game("GROUP", consoles: [:gba]) do
      screen :tiled
      image :slot_box, width: 16, height: 16, data: Array.new(256, :red), colors: %i[transparent red]
      colors :slot, %i[transparent red]
      colors :sea, %i[transparent blue]
      inks.each_with_index do |ink, n|
        image :"dot_#{n}", width: 8, height: 8, data: Array.new(64, ink), colors: [:transparent, ink]
      end
      mode = :both
      scene(:left) { sprite(:one, at: [40, 40], facing: { right: :slot_box }).draw_with :slot }
      scene(:right) { sprite(:two, at: [80, 80], facing: { right: :dot_0 }) }
      scene(:many) do
        (1...18).each { |n| sprite :"many_#{n}", at: [n * 12, 120], facing: { right: :"dot_#{n}" } }
      end
      t = 0
      game_loop do
        t += 1
        recolor :slot, :sea if t == 3
        mode = :away if t == 99
        case mode
        when :both then call :left
        when :away then call :many
        end
        case mode
        when :both then call :right
        end
      end
    end.program(console: :gba)

    shown, model = frames_of(program)

    assert_equal model.last, shown.last
  end

  # Scenes that take turns send a table of colors each where they do not fit in one. A list of
  # colors the scene that is away draws with must not be written into the table of the scene that
  # is up, which holds that group for colors of its own.
  def test_a_list_changed_while_its_scene_is_away_leaves_the_scene_up_its_colors
    shown, model = frames_of(recolored_while_away_game)

    # The frame of the change shows the old scene's sprites, as scenes that take turns do.
    assert_equal [], (1...model.size).reject { |i| shown[i] == model[i] }.map { |i| i + 1 } - [5]
  end

  # Coming back sends the scene's table, with the colors the list was declared with in it, so the
  # set the list holds now is written again.
  def test_a_list_changed_while_its_scene_is_away_is_in_place_when_the_scene_comes_back
    shown, model = frames_of(recolored_while_away_game(back_at: 10))

    assert_equal [], (1...model.size).reject { |i| shown[i] == model[i] }.map { |i| i + 1 } - [5, 11]
  end

  # :a has a sprite drawn with a list of colors, up until the fourth pass. The list changes while
  # :b is up, and +back_at+ is the pass that picks :a again, or none.
  private def recolored_while_away_game(back_at: nil)
    inks = Array.new(24) { |n| VBlank::Graphics::Color.rgb(n + 6, 31 - n, (n * 5) % 32) }
    VBlank.game("AWAY", consoles: [:gba]) do
      screen :tiled
      image :ship, width: 16, height: 16, data: Array.new(256, :red), colors: %i[transparent red]
      colors :slot, %i[transparent red]
      colors :warm, %i[transparent white]
      inks.each_with_index do |ink, n|
        dots = Array.new(64) { |at| VBlank::Graphics::Color.rgb(((at % 15) + n) % 32, (at % 15) * 2, n) }
        image :"dot_#{n}", width: 8, height: 8, data: dots, colors: [:transparent, *dots.uniq]
      end
      mode = :a
      scene(:a) do
        sprite(:ship_one, at: [8, 8], facing: { right: :ship }).draw_with :slot
        9.times { |n| sprite :"a_#{n}", at: [n * 20, 40], facing: { right: :"dot_#{n}" } }
      end
      scene(:b) do
        15.times { |n| sprite :"b_#{n}", at: [n * 15, 100], facing: { right: :"dot_#{n + 9}" } }
      end
      t = 0
      game_loop do
        t += 1
        mode = :b if t == 4
        recolor :slot, :warm if t == 7
        mode = :a if t == back_at
        call mode
      end
    end.program(console: :gba)
  end

  # Two scenes can keep places apart in sprite memory and still take turns at the table of
  # colors, where their colors do not fit in one. Coming back, a scene must send its colors again
  # though its pictures are where it left them.
  def test_a_scene_that_comes_back_after_another_sent_its_colors_sends_its_own_again
    program = many_colored_scenes

    shown, model = frames_of(program)

    assert_equal [], (1...model.size).reject { |i| shown[i] == model[i] }.map { |i| i + 1 } - [5, 9]
  end

  # The game writes a picture's bytes while its scene is away and never says `changed`: the
  # scene puts the picture up from the bytes as they are when it comes back.
  def test_a_scene_with_a_painted_picture_is_copied_in_each_time_it_comes_back
    program = VBlank.game("PAINTED", consoles: [:gba]) do
      screen :tiled
      pixels = Array.new(32, 0x11, width: :byte)
      colors :ink, %i[transparent red green]
      image :tag, from: pixels, width: 8, height: 8, colors: :ink
      image(:box, "#" => :red) { (["#" * 8] * 8).join("\n") }
      mode = :a
      scene(:a) { sprite(:one, at: [40, 40], facing: { right: :tag }) }
      scene(:b) { sprite(:two, at: [80, 80], facing: { right: :box }) }
      t = 0
      game_loop do
        t += 1
        mode = :b if t == 4
        32.times { |i| pixels[i] = 0x22 } if t == 6
        mode = :a if t == 8
        call mode
      end
    end.program(console: :gba)

    shown, model = frames_of(program)

    assert_equal model.last, shown.last
  end

  # A painted screen paints over the sprite memory, so a tiled scene that comes back after one
  # must copy its pictures in again.
  def test_a_scene_that_comes_back_after_a_painted_screen_is_copied_in_again
    program = VBlank.game("REPAINT", consoles: [:gba]) do
      screen :tiled
      image(:red_box, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:green_bars, "#" => :green, "." => :white) { (["##..##.."] * 8).join("\n") }
      mode = :a
      scene(:a) { sprite(:one, at: [40, 40], facing: { right: :red_box }) }
      scene(:b) { sprite(:two, at: [80, 80], facing: { right: :green_bars }) }
      scene(:paint) do
        screen :bitmap
        clear_screen :blue
      end
      t = 0
      game_loop do
        t += 1
        mode = :b if t == 3
        mode = :paint if t == 5
        mode = :a if t == 8
        call mode
      end
    end.program(console: :gba)

    shown, model = frames_of(program)

    assert_equal model.last, shown.last
  end

  # Where not every scene fits beside every other, the order the scenes are placed in decides
  # whether the ones up together fit apart. Each scene here is up with its neighbours, so the two
  # biggest, which are never up together, placed first leave the last one no room.
  def test_scenes_up_together_are_placed_in_an_order_that_fits_them
    # Scenes up together stand on rows of their own, so neither hides the other.
    program = big_scenes_game({ w: 8, x: 7, y: 7, z: 8 }, rows: { w: 0, x: 80, y: 0, z: 80 }) do
      mode = 1
      t = 0
      game_loop do
        t += 1
        mode = 2 if t == 5
        mode = 3 if t == 10
        case mode
        when 1 then call :w
        when 2 then call :x
        when 3 then call :y
        end
        case mode
        when 1 then call :x
        when 2 then call :y
        when 3 then call :z
        end
      end
    end

    shown, model = frames_of(program)

    assert_equal model.last, shown.last
  end

  # Two scenes up in one pass keep places of their own, and each is copied in once: copied on
  # every pass, a big one holds the sprites off the screen for good.
  def test_two_big_scenes_up_at_once_are_each_copied_in_once
    program = big_scenes_game({ play: 2, clock: 11 }) do
      mode = :play
      hud = :clock
      t = 0
      game_loop do
        t += 1
        mode = :blank if t == 99
        hud = :blank if t == 99
        call mode
        call hud
      end
    end

    shown, model = frames_of(program)

    # The first picture is held for the frame after, as for any scene with this much to send
    # (Drawing#first_picture_held?), so frame 2 is left out with frame 1.
    assert_equal [], (2...model.size).reject { |i| shown[i] == model[i] }.map { |i| i + 1 }
  end

  # :play and :over take turns in one place beside :clock, so each must be copied in again as it
  # comes back. The frame of each change shows the old frame's sprites, as scenes that take turns
  # do, and is left out.
  def test_a_scene_that_comes_back_after_another_took_its_place_is_copied_in_again
    program = big_scenes_game({ play: 8, clock: 4, over: 8 }) do
      mode = :play
      hud = :clock
      t = 0
      game_loop do
        t += 1
        mode = :over if t == 4
        mode = :play if t == 8
        call mode
        call hud
        hud = :blank if t == 99
      end
    end

    shown, model = frames_of(program)
    differing = (1...model.size).reject { |i| shown[i] == model[i] }.map { |i| i + 1 }

    assert_empty differing - [4, 5, 8, 9]
  end

  # Two scenes of sprites with more colors between them than one table holds, :a up, then :b,
  # then :a again. Each is picked by a variable of its own, so the scenes keep places apart and
  # each sends its colors as it takes over.
  private def many_colored_scenes
    VBlank.game("COLORS", consoles: [:gba]) do
      screen :tiled
      24.times do |n|
        dots = Array.new(64) { |at| VBlank::Graphics::Color.rgb(((at % 15) + n) % 32, (at % 15) * 2, n) }
        image :"dot_#{n}", width: 8, height: 8, data: dots, colors: [:transparent, *dots.uniq]
      end
      scene(:a) do
        9.times { |n| sprite :"a_#{n}", at: [n * 20, 40], facing: { right: :"dot_#{n}" } }
      end
      scene(:b) do
        15.times { |n| sprite :"b_#{n}", at: [n * 15, 100], facing: { right: :"dot_#{n + 9}" } }
      end
      scene(:blank) {}
      mode = :a
      hud = :blank
      t = 0
      game_loop do
        t += 1
        if t == 4
          mode = :blank
          hud = :b
        end
        if t == 8
          mode = :a
          hud = :blank
        end
        call mode
        call hud
      end
    end.program(console: :gba)
  end

  # Scenes of sprites of 64x64 pictures, each picture of its own, picked as the block says. A
  # scene's sprites stand on the row +rows+ gives it, else the first scene's at the top and the
  # others' below.
  private def big_scenes_game(counts, rows: {}, &loop_of)
    VBlank.game("BIG", consoles: [:gba]) do
      screen :tiled
      pictures = counts.values.sum
      pictures.times do |n|
        # The top row says which picture it is, so no two are alike and each takes its own tiles.
        data = Array.new(4096) do |at|
          next [:red, :white][(n >> (at % 8)) & 1] if at < 64

          [:red, :green, :blue, :white][((at % 64) / 8 + n + (at / 512)) % 4]
        end
        image :"big_#{n}", width: 64, height: 64, data: data
      end
      drawn = 0
      counts.each do |name, count|
        first = drawn
        drawn += count
        row = rows.fetch(name) { first.zero? ? 0 : 80 }
        scene(name) do
          count.times { |n| sprite :"#{name}_#{n}", facing: { still: :"big_#{first + n}" }, at: [n * 20, row] }
        end
      end
      scene(:blank) {}
      instance_exec(&loop_of)
    end.program(console: :gba)
  end

  # A game that shows :play, then :over from its fourth pass, then :play again from its eighth.
  private def game(&scenes)
    VBlank.game("SWITCH", consoles: [:gba]) do
      screen :tiled
      t = 0
      mode = :play
      instance_exec(&scenes)
      game_loop do
        t += 1
        mode = :over if t == 4
        mode = :play if t == 8
        call mode
      end
    end.program(console: :gba)
  end

  # A painted picture is not in the memory sprite pictures go to, so it stays up while a scene
  # taking over sends its own, however late its colors go across.
  def test_a_painted_screen_stays_up_while_a_scene_sends_its_sprites
    program = VBlank.game("PAINTSEND", consoles: [:gba]) do
      screen :bitmap, tear_free: true
      image(:ship, "#" => :cyan) { (["#" * 16] * 16).join("\n") }
      image(:rock, "#" => :yellow) { (["#" * 16] * 16).join("\n") }
      showing = 0
      pass = 0
      scene(:title) do
        sprite :one, at: [20, 60], facing: { still: :ship }, over_picture: true
        clear_screen :green
      end
      scene(:field) do
        sprite :two, at: [100, 60], facing: { still: :rock }, over_picture: true
        clear_screen :white
      end
      game_loop do
        pass += 1
        case showing
        when 0 then call :title
        when 1 then call :field
        end
        tint :red, (pass * 7) % 60
        showing = (pass / 8) % 2
      end
    end.program(console: :gba)

    model = []
    interpreter = Reference.new
    interpreter.each_vblank { |_| model << interpreter.screen.pixel(200, 20) }
    interpreter.run(program, frames: 30)

    # Every frame the console shows is looked at, the ones in the middle of a sending too.
    played = VBlank::Diagnostics::Verifier.new(assemble_rom(program, name: "PAINTSEND"), frames: 4)
    shown = Array.new(20) do
      played.step(1)
      played.pixel_gba(200, 20)
    end

    assert_equal [], shown.uniq - model, "frames that show no picture the game drew"
    assert_operator shown.uniq.size, :>, 4, "the painted pictures are not seen changing"
  end

  private def assert_same_frames(program)
    shown, model = frames_of(program)
    # The screen is held off, white, until the first wait ends, so frame 1 is left out.
    differing = (1...model.size).reject { |i| shown[i] == model[i] }.map { |i| i + 1 }

    assert_equal [], differing, "frames whose picture differs from the interpreter's"
  end

  # Every pixel of every frame, on the cartridge and in the interpreter.
  private def frames_of(program)
    [GBA::CheckedRun.new, Reference.new].map do |run|
      pictures = []
      run.each_vblank { |_frame| pictures << every_pixel(run.screen) }
      run.run(program, frames: FRAMES)
      pictures
    end
  end

  private def every_pixel(screen) = (0...160).flat_map { |y| (0...240).map { |x| screen.pixel(x, y) } }
end
