#!/usr/bin/env ruby
# frozen_string_literal: true

# Shmup — a whole game split across files, with real scenes.
#
# A game outgrows a single `VBlank.game` block. The way out is plain Ruby: each part of
# the game is an ordinary object in its own file that takes the build (the object
# `VBlank.game` hands your block as `self`) and calls the DSL verbs on it — build.sprite and
# build.held, the same verbs you'd write inline. Its numbers are plain Ruby ones. There's no
# base class and no magic: pass the build in, call verbs on it.
#
#   examples/shmup/player.rb   — the ship and its shot (move, fire, a moment it cannot be hit)
#   examples/shmup/enemies.rb  — a fixed few enemies that dive and respawn
#   examples/shmup/boss.rb     — a 96x48 cruiser: one sprite, bigger than the console draws
#   examples/shmup/hud.rb      — the score / ships display
#   examples/shmup/blasts.rb   — verbs of the game's own for things blowing up, brought in by `uses`
#   examples/shmup/play_scene.rb and game_over_scene.rb — the two screens, each a scene class
#     that holds its own parts
#   examples/shmup/flow.rb     — which of those screens is on
#
# The game is two scenes: PLAYING and a GAME OVER screen. Each is a class, and a scene owns what it
# draws — the ship, enemies, boss and HUD are made in the playing scene's `initialize`, so they're on screen
# while you play and gone on the game-over screen, with nothing to hide by hand. Losing the
# last ship switches scenes; START on the game-over screen starts a fresh game.
#
# A wave of enemies in, the boss turns up: a cruiser wider than any picture the console can
# draw in one go, written as one `sprite` at the size it was drawn. Run it to build
# examples/build/shmup.gba:
#   ruby examples/shmup.rb

require_relative "../lib/vblank"
require_relative "shmup/player"
require_relative "shmup/enemies"
require_relative "shmup/boss"
require_relative "shmup/hud"
require_relative "shmup/blasts"
require_relative "shmup/flow"
require_relative "shmup/play_scene"
require_relative "shmup/game_over_scene"

module Shmup
  PLAYING = 0
  GAME_OVER = 1

  # A warm pulse, four steps long, for anything that has just been hit: the ship while it
  # cannot be hit again, the boss for a moment after each shot lands. Each is a list of
  # colours laid out like a picture's own `colors:` list, and a sprite drawn with one keeps
  # its shape and shading while its colours step through these. The fourth is the second
  # again, so the pulse rises and falls; the two share their colours on the console too.
  WARM = %i[warm_yellow warm_orange warm_red warm_orange_again].freeze

  GAME = VBlank.game("SHMUP", consoles: %i[gba]) do
    screen :tiled
    # The stack, back to front — one line saying what is in front of what, for a picture
    # whose parts are declared in three different files. The fade below then sits UNDER
    # :ui, so it reaches the field and everything moving in it and leaves the score alone.
    layers :enemies, :ship, :ui
    random = Random.new(0xC0DE) # a fixed stream once at boot, so enemy respawns are reproducible
    enable_sound
    sound_driver
    uses Blasts # play_enemy_blast and play_ship_blast, from examples/shmup/blasts.rb
    # Place for place: see-through, the hull, then the bright part (the cockpit, the core).
    colors :warm_yellow,       [:transparent, :yellow, :white]
    colors :warm_orange,       [:transparent, :orange, :yellow]
    colors :warm_red,          [:transparent, :red, :orange]
    colors :warm_orange_again, [:transparent, :orange, :yellow]
    # A scene is a class (examples/shmup/play_scene.rb is one). It makes its parts once, in
    # `initialize`: what a part declares belongs to the scene it is made in, and the scene's
    # `update` only uses it. The scenes share a Flow, which says which screen is on.
    flow = Flow.new
    play = scene PlayScene, flow, random
    over = scene GameOverScene, flow, play

    game_loop do
      case flow.state
      when PLAYING then play.update
      when GAME_OVER then over.update
      end
    end
  end

  def self.program = GAME.program
  def self.build_rom(**kwargs) = GAME.build_rom(**kwargs)
end

Shmup::GAME.write_if_main
