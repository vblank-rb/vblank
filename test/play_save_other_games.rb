# frozen_string_literal: true

require "vblank"

require_relative "play_save_game"

# Games beside PlaySaveGame::GAME for the tests of saves in a play.
module PlaySaveGame
  # An older build of GAME: its record keeps the board alone, and so has another layout.
  OLDER = VBlank.game("PLAYSAVE", consoles: %i[gba]) do
    best = save_var :best, 0
    board = [0, 0, 0, 0]
    files = save_data :file, copies: 2 do
      keep board
    end

    game_loop do
      best += 10 if pressed(:up)
      board[0] += 1 if pressed(:a)
      files[0].save if pressed(:start)

      clear_screen :black
    end
  end

  # A newer build of OLDER, with one more number that it keeps.
  NEWER = VBlank.game("PLAYSAVE", consoles: %i[gba]) do
    best = save_var :best, 0
    coins = save_var :coins, 3
    board = [0, 0, 0, 0]
    files = save_data :file, copies: 2 do
      keep board
    end

    game_loop do
      best += 10 if pressed(:up)
      coins += 1 if pressed(:a)
      files[0].load if pressed(:b)

      clear_screen :black
    end
  end

  # A record too big to write in one pass, on battery memory and on flash: START saves it, B loads
  # it, and SAVED on the screen says that it is in save memory.
  BIG, BIG_FLASH = [32, 64].map do |kilobytes|
    VBlank.game("PLAYBIGSAVE", consoles: %i[gba], save_memory: kilobytes) do
      cells = Array.new(300, 1)
      asked = false
      files = save_data :file do
        keep cells
      end

      game_loop do
        cells[0] += 1 if pressed(:a)
        cells[299] += 1 if pressed(:a)
        if pressed(:start)
          files[0].save
          asked = true
        end
        files[0].load if pressed(:b)

        clear_screen :black
        draw_text "SAVED", 40, 8, :white if asked && !files.saving?
      end
    end
  end

  # A game for a console whose emulator keeps a save file of another shape than its save memory.
  GENESIS = VBlank.game("PLAYSAVEMD", consoles: %i[genesis]) do
    best = save_var :best, 0

    game_loop do
      best += 10 if pressed(:up)
      clear_screen :black
    end
  end

  # A best score on each kind of save memory where a `save_var` is written some time after it
  # changes, by the kilobytes the game asks for: the two EEPROMs and the two flash chips.
  LATE_SCORES = [0.5, 8, 64, 128].to_h do |kilobytes|
    [kilobytes, VBlank.game("PLAYLATE", consoles: %i[gba], save_memory: kilobytes) do
      best = save_var :best, 0

      game_loop do
        best += 10 if pressed(:up)
        clear_screen :black
      end
    end]
  end.freeze

  # A game with a play clock, a `save_var` that changes on every pass, beside a record the player
  # saves. On flash a change of the clock is always waiting to be written.
  CLOCKED = VBlank.game("PLAYCLOCK", consoles: %i[gba], save_memory: 64) do
    clock = save_var :clock, 0
    lives = 5
    files = save_data :file, copies: 2 do
      keep lives
    end

    game_loop do
      clock += 1
      lives -= 1 if pressed(:down)
      files[0].save if pressed(:start)
      clear_screen :black
    end
  end

  # A game for a console whose kind of save file depends on the board of its cartridge.
  SNES = VBlank.game("PLAYSAVESNES", consoles: %i[snes]) do
    best = save_var :best, 0

    game_loop do
      best += 10 if pressed(:up)
      clear_screen :black
    end
  end

  # A game with nothing to keep.
  FORGETFUL = VBlank.game("PLAYNOSAVE", consoles: %i[gba]) do
    score = 0
    game_loop do
      score += 1 if pressed(:a)
      clear_screen :black
      draw_number score, 8, 8, :white
    end
  end
end
