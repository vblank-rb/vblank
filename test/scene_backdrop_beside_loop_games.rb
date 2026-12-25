# frozen_string_literal: true

# A sprite in a scene, and a `screen` line in the game loop that names another backdrop than the
# scene's. Played by test/console/gba/vblank/builder/test_screen_line_beside_scene_backdrop.rb and,
# as the Advance's cartridge, by test/lowering/gba/vblank/builder/.
module SceneBackdropBesideLoopGames
  # +in_scene+ and +in_loop+ are the backdrops the two lines name, nil for none. The loop's line
  # runs on every pass, or on every +timer+th one. The game halts on pass +last+, where given.
  private def scene_backdrop_game(in_scene:, in_loop:, timer: nil, last: nil)
    VBlank.game("SCENEBD", consoles: [game_console]) do
      image(:hero, "#" => :red) { (["########"] * 8).join("\n") }
      pass = 0
      # `var`: never written, so a plain number would pick the scene at build.
      mode = var :mode, 0
      scene(:play) do
        in_scene ? screen(:tiled, backdrop: in_scene) : screen(:tiled)
        sprite :hero, at: [20, 10]
      end
      game_loop do
        pass += 1
        if timer
          every(timer) { in_loop ? screen(:tiled, backdrop: in_loop) : screen(:tiled) }
        else
          in_loop ? screen(:tiled, backdrop: in_loop) : screen(:tiled)
        end
        case mode
        when 0 then call :play
        end
        halt if last && pass >= last
      end
    end.program(console: game_console)
  end

  # A scene's `screen` line, the first the game runs, naming a backdrop, with +draws+ after it: a
  # sprite or words.
  private def first_scene_screen_game(draws:)
    VBlank.game("FIRSTBD", consoles: [game_console]) do
      image(:hero, "#" => :red) { (["########"] * 8).join("\n") }
      # `var`: never written, so a plain number would pick the scene at build.
      mode = var :mode, 0
      scene(:play) do
        screen :tiled, backdrop: :blue
        draws == :sprite ? sprite(:hero, at: [20, 10]) : draw_text("HI", 20, 10, :red)
      end
      game_loop do
        case mode
        when 0 then call :play
        end
      end
    end.program(console: game_console)
  end
end
