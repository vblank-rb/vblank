# frozen_string_literal: true

require "differential"

# Which of two backgrounds is in front, on every console that shows two at one time: the Advance,
# the Super Nintendo, the Genesis, the PlayStation and the PC (the Color shows one). Each console's
# folder has a test file that includes these, so they are written once and played on every run that
# plays games as any of them.
module BackgroundOrderTests
  include SharedConstants
  include Differential

  # Which background is in front is the order they are written in, whenever each is put up: the
  # console gives every layer its place as the game is built.
  def test_a_background_written_before_another_stays_behind_it_when_put_up_after
    [false, true].each do |sprite|
      prog = ordered_game do
        func(:put_late) { background :late, tiles: :greens, map: FULL_MAP }
        func(:put_front) { background :front, tiles: :reds, map: CHECKED_MAP }
        self.sprite :ball, at: [100, 100] if sprite
        call :put_front
        step = 0
        game_loop do
          step += 1
          call :put_late if step == 3
        end
      end

      assert_front_and_behind prog, front: :red, behind: :green
    end
  end

  # ...one every screen shows, put up over a scene's own,
  def test_a_shared_background_put_up_over_a_scenes_own_stays_behind_it
    prog = ordered_game do
      func(:put_late) { background :late, tiles: :greens, map: FULL_MAP }
      state = 0
      step = 0
      scene(:one) { background :one, tiles: :reds, map: CHECKED_MAP }
      scene(:two) { background :two, tiles: :blues, map: CHECKED_MAP }
      game_loop do
        step += 1
        state = 1 if step == 2
        call({ 0 => :one, 1 => :two }, number: :state)
        call :put_late if step == 4
      end
    end

    assert_front_and_behind prog, front: :blue, behind: :green
  end

  # ...and after a painted screen has handed over to a screen of tiles.
  def test_a_shared_background_stays_behind_a_scenes_own_after_a_painted_screen
    prog = ordered_game do
      func(:put_late) { background :late, tiles: :greens, map: FULL_MAP }
      state = 0
      step = 0
      scene(:title) do
        screen :bitmap
        fill_rect 10, 10, 30, 30, :white
      end
      scene(:play) do
        screen :tiled
        background :play, tiles: :blues, map: CHECKED_MAP
      end
      game_loop do
        step += 1
        state = 1 if step == 2
        call({ 0 => :title, 1 => :play }, number: :state)
        call :put_late if step == 4
      end
    end

    # The console spends frames on the change from a painted screen, so it is read later.
    assert_front_and_behind prog, front: :blue, behind: :green, console_frames_later: 4
  end

  # ...and naming a layer moves only what named one. A background in a layer, written before one
  # that names none, stays behind it: nothing else is in the stack to change places with.
  def test_a_background_with_no_layer_stays_in_front_of_a_layered_one_written_before_it
    [false, true].each do |in_a_scene|
      prog = ordered_game do
        layers :ground, :sky
        layer(:sky) { background :sky, tiles: :blues, map: FULL_MAP }
        if in_a_scene
          scene(:play) { background :front, tiles: :reds, map: CHECKED_MAP }
          # `var`: never written, and picked by its name; a plain number would be fixed at build.
          state = var :state, 0
          game_loop { call({ 0 => :play }, number: :state) }
        else
          background :front, tiles: :reds, map: CHECKED_MAP
          game_loop { nil }
        end
      end

      assert_front_and_behind prog, front: :red, behind: :blue
    end
  end

  CHECKED_MAP = Array.new(32) { |row| (0...32).map { |col| (row + col).even? ? "#" : " " }.join }.freeze
  FULL_MAP = Array.new(32) { "#" * 32 }.freeze

  # A game with a solid 8x8 picture and a tileset of each of three colours, red, green and blue,
  # and +shape+ to write the rest.
  private def ordered_game(&shape)
    b = Builder.new
    b.instance_eval do
      screen :tiled
      %i[red green blue].each do |color|
        image(:"#{color}_art", "#" => color) { Array.new(8, "#" * 8).join("\n") }
        tiles :"#{color}s", "#" => :"#{color}_art"
      end
      image(:ball, "#" => :white) { Array.new(8, "#" * 8).join("\n") }
      instance_exec(&shape)
    end
    b.finalize_program
    b.program
  end

  # A cell the front background draws shows it, a cell it leaves empty shows the one behind, and the
  # console's picture is the interpreter's. The console is read +console_frames_later+ frames after
  # the interpreter's count, for a game whose first passes take it longer.
  private def assert_front_and_behind(program, front:, behind:, console_frames_later: nil)
    [6, 9].each do |frames|
      screen = game_player.run(program, frames: frames).screen

      assert_equal Color.resolve(front), screen.pixel(4, 4), "a drawn cell at frame #{frames}"
      assert_equal Color.resolve(behind), screen.pixel(12, 4), "an empty cell at frame #{frames}"
      assert_backends_agree(program, frames: frames, name: "BGORDER",
                                     console_frames: console_frames_later && (frames + console_frames_later))
    end
  end
end
