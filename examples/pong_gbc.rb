#!/usr/bin/env ruby
# frozen_string_literal: true

# Pong for the Game Boy Color — examples/pong.rb changed for a smaller machine.
#
# The Advance's Pong zooms its title backdrop in when START is chosen, on a screen that turns
# and resizes (`screen :rotozoom`). A Game Boy Color cannot turn or resize a background, so the
# Color build refuses that game rather than show it differently. This is the same game written
# for the Color: the title is a plain tiled screen, START goes straight to the game, and
# everything that depends on how big the screen is comes from `screen_width` and
# `screen_height`. The rest is Pong as the Advance plays it.
#
# Rules:
#   - Player (left paddle) vs CPU (right paddle)
#   - First to 5 wins
#   - D-pad up/down moves player paddle
#   - The title screen is a menu: up/down to move, A to choose
#   - Two difficulties, on a screen of their own, opening on the one the game recommends
#   - Background music during gameplay, unless you turn it off on the title
#   - Sound effects on paddle hits, wall bounces, and scoring
#   - The screen stings red when the CPU scores on you, and stays a little red on GAME OVER
#   - A cartridge with a rumble motor buzzes when your paddle hits the ball
#
# The red sting is one word — `flash_screen :red` — written where the point is lost, and
# it is the cheapest thing in this file. A flash goes full on the frame it happens and
# falls back over the next few, and the framework walks that for you: no variable to
# hold how red the screen is, and no way to leave it on.
#
# Underneath it is `tint`, which moves the whole picture toward a color the way `fade`
# moves it toward black or white. Nothing is redrawn — the display mixes the color in as
# it draws — so a picture full of paddles, ball, score and center line costs exactly what
# an empty screen would, and the picture is all still there underneath the moment the
# sting lifts.
#
# The title is a `menu`: three rows, a cursor, and a block under each saying what picking
# it does. It is the same verb the jukebox uses on a plain bitmap screen, written the same
# way — but this title runs on `screen :tiled`, where there is no framebuffer and the
# console composites every character as a little sprite of its own. Nothing in the menu
# below says which of the two it got, and the difficulty screen it opens is a menu written
# exactly the same way on a screen that IS a framebuffer.
#
# The MUSIC row is the interesting one, because what it says depends on the setting. Give
# a row the list of things it can say and the variable that decides, and the words become
# part of the row: they light up with it, the cursor points at them, and the block under
# them is what changes the value they show.

require_relative "../lib/vblank"

# The game lives in a module so its block belongs to that module rather than to the file's
# top level. A block written at the top level belongs to Ruby's own main object, which two
# cores may never share — and that would stop this game being built anywhere but where it
# was declared. Its constants live in the module too, so this file and examples/pong.rb can be
# loaded side by side.
module PongGBC
  # --- Build-time constants (plain Ruby, resolved before any SM83 is emitted) ---
  # Everything that depends on how big the screen is — where the cpu's paddle stands, the net,
  # where the ball starts — is worked out inside the game from `screen_width` and
  # `screen_height`.
  PADDLE_W     = 4
  PADDLE_H     = 24
  BALL_SIZE    = 4
  PADDLE_SPEED = 2
  BALL_SPEED   = 2
  # How far the cpu paddle slides toward the ball each frame, on each setting of the title's
  # difficulty screen. Both are UNDER the ball's own vertical speed, which is what keeps the
  # game winnable: a paddle that moved as fast as the ball would line up once and never miss
  # again. Hard just leaves less room. They are fractions, because there is no whole number
  # between 1 and 2 — write a Float and the framework keeps the fraction for you.
  CPU_NORMAL   = 1.0
  CPU_HARD     = 1.6
  WIN_SCORE    = 5
  STING_FRAMES = 18       # how long the red sting takes to fall away when the cpu scores
  LEFT_X       = 8        # player paddle x
  RIGHT_GAP    = 12       # how far in from the right edge the cpu's paddle stands
  SCORE_GAP    = 15       # how far from the net each score is pushed
  # The two things the title's music row can say. The longer of them is what the menu
  # column is centred on, so the row never shifts sideways as it is toggled.
  MUSIC_OFF    = "MUSIC: OFF"
  MUSIC_ON     = "MUSIC: ON"
  # The title row that opens the screen below. The title's letters are sprites, and a Game Boy
  # Color shows ten sprites on any one row of the screen: "DIFFICULTY" and the cursor beside it
  # would be eleven, so the row says LEVEL. The screen it opens is painted, and says DIFFICULTY.
  LEVEL        = "LEVEL"
  DIFFICULTY   = "DIFFICULTY"
  NORMAL       = "NORMAL" # ...and its two rows
  HARD         = "HARD"

  # The game is the Color's, laid out for its 160×144 screen. Naming the Advance too, with the
  # Color's screen (`color_screen`), builds the same game for an Advance as well: it shows the
  # Color's picture at its own size in the middle of the Advance's screen, with a border round it,
  # the way an Advance plays a Color cartridge. Nothing below changes for it.
  GAME = VBlank.game("PONG", consoles: %i[gbc gba], variants: { gba: :color_screen }) do
    screen :bitmap
    enable_sound
    sound_driver interrupts_per_second: 8000 / 96r

    # The border round the Color's picture when an Advance plays this game. It is a picture
    # like any other, here in text art: eight pixels square, so it repeats across the whole
    # 240×160 screen, and the game's own screen covers its middle. The Color's own build shows
    # its screen whole and keeps none of it.
    border "#" => rgb(2, 2, 8), "+" => rgb(5, 5, 14), "o" => :gray do
      <<~ART
        ########
        #++++++#
        #+####+#
        #+#oo#+#
        #+#oo#+#
        #+####+#
        #++++++#
        ########
      ART
    end

    # --- The screen this build is for ---
    width  = screen_width
    height = screen_height
    right_x = width - RIGHT_GAP # cpu paddle x
    net_x   = width / 2         # the center line the two scores sit either side of
    ball_start = [(width / 2) - (BALL_SIZE / 2), (height / 2) - (BALL_SIZE / 2)]
    paddle_start = (height / 2) - (PADDLE_H / 2)
    difficulty_row = LEVEL

    # --- Sound presets ---
    define_sound :paddle_hit, frequency: 880, duty: :quarter, decay: :fast
    define_sound :wall_bounce, frequency: 440, duty: :quarter, decay: :fast
    define_sound :point, frequency: 220, duty: :half, decay: :medium

    # --- Music ---
    song :gameplay do
      tempo 140
      duty :quarter

      # Ascending arpeggio
      note :C4, :eighth
      note :E4, :eighth
      note :G4, :eighth
      note :C5, :quarter
      rest :eighth

      # Descending
      note :G4, :eighth
      note :E4, :eighth
      note :C4, :quarter
      rest :eighth

      # Variation
      note :D4, :eighth
      note :F4, :eighth
      note :A4, :quarter
      rest :eighth

      # Resolve
      note :F4, :eighth
      note :D4, :eighth
      note :C4, :quarter
      rest :quarter
    end

    # --- Variables: plain numbers the game changes ---
    ball_x       = ball_start[0]
    ball_y       = ball_start[1]
    ball_dx      = BALL_SPEED
    ball_dy      = BALL_SPEED
    player_y     = paddle_start
    # The cpu paddle holds a fraction, so its two speeds can differ by less than a pixel a
    # frame. Everything that reads it as a place on screen asks for the whole number.
    cpu_y        = paddle_start.to_f
    player_score = 0
    cpu_score    = 0
    state        = :title # :title, :playing, :player_wins, :cpu_wins or :difficulty
    music_on     = 1 # 1=play the gameplay music, 0=don't (set from the title menu)
    # How hard the game is, which is the cpu paddle's speed and nothing else. It starts on
    # the harder of the two, which is the row the difficulty screen's cursor opens on.
    cpu_speed    = CPU_HARD

    # --- Subroutines ---

    func :reset_ball do
      ball_x = ball_start[0]
      ball_y = ball_start[1]
      ball_dx = -ball_dx # reverse horizontal direction
    end

    func :reset_game do
      player_score = 0
      cpu_score = 0
      player_y = paddle_start
      cpu_y = paddle_start.to_f
      ball_dx = BALL_SPEED
      ball_dy = BALL_SPEED
      ball_x = ball_start[0]
      ball_y = ball_start[1]
      fade_music_in     # the last game faded its music out; this one brings it up again
      state = :playing
    end

    func :update_cpu do
      # Simple AI: slide the paddle's center toward the ball at up to the difficulty's
      # speed per frame, then keep it on-screen. approach moves cpu_y toward the target
      # without overshooting, so the paddle settles when it lines up instead of
      # jittering. The target is the ball's y minus half a paddle, so the paddle's
      # center — not its top — is what tracks the ball. The step is a variable rather
      # than a number, which is the whole of the difficulty setting.
      cpu_y += ((ball_y - PADDLE_H / 2).to_f - cpu_y).clamp(-cpu_speed, cpu_speed)
      cpu_y = cpu_y.clamp(0, height - PADDLE_H)
    end

    func :update_ball do
      # Move ball
      ball_x += ball_dx
      ball_y += ball_dy

      # Bounce off the top and bottom walls: at the top the ball is sent down, at the bottom
      # up, with a beep each time.
      if ball_y <= 0
        ball_dy = ball_dy.abs
        beep :wall_bounce
      elsif ball_y >= height - BALL_SIZE
        ball_dy = -ball_dy.abs
        beep :wall_bounce
      end

      # Paddle collisions. The ball bounces only when its rectangle truly overlaps a
      # paddle's — the horizontal band AND the vertical span. The vertical test is
      # what makes the game winnable: without it a paddle behaves like a full-height
      # wall, so the ball could never slip past it to score. The ball and paddles are
      # plain rectangles here (not sprites), so describe each as a `box` — a corner and
      # a size — and ask whether they touch with `overlaps?`.
      ball       = box(ball_x, ball_y, BALL_SIZE, BALL_SIZE)
      player_pad = box(LEFT_X, player_y, PADDLE_W, PADDLE_H)
      cpu_pad    = box(right_x, cpu_y.to_i, PADDLE_W, PADDLE_H)

      # A Color cartridge can carry a little motor, and `rumble` runs it: the player feels
      # the ball meet their paddle. On a console with no motor it does nothing, and the game
      # plays the same.
      if ball.overlaps?(player_pad)
        ball_dx = ball_dx.abs # bounce right
        beep :paddle_hit
        rumble frames: 4
      end

      # The CPU tops out at CPU_SPEED, slower than the ball, so a fast diagonal can
      # leave it behind and let the player score.
      if ball.overlaps?(cpu_pad)
        ball_dx = -ball_dx.abs # bounce left
        beep :paddle_hit
      end

      # Score: ball went off left edge — you just let one past, so the screen stings red.
      if ball_x <= 0
        cpu_score += 1
        if cpu_score >= WIN_SCORE
          state = :cpu_wins
          fade_music_out
        end
        beep :point
        flash_screen :red, frames: STING_FRAMES
        # ...and a stutter in the hands to go with it: the pattern is eight frames, `#` on
        # and `.` off, round and round until the frames run out.
        rumble frames: STING_FRAMES, pattern: "##..##.."
        call :reset_ball
      end

      # Score: ball went off right edge
      if ball_x >= width
        player_score += 1
        if player_score >= WIN_SCORE
          state = :player_wins
          fade_music_out
        end
        beep :point
        call :reset_ball
      end
    end

    func :draw_field do
      # Dashed center line, a dash every 20 pixels down the screen
      (height / 20.0).ceil.times do |i|
        fill_rect net_x - 1, i * 20 + 2, 2, 12, :gray
      end
    end

    # --- Scenes ---

    scene :title do
      # The title is its own display mode: a screen drawn from tiles, not the plain
      # framebuffer `:playing` draws into below. Crossing back and forth is what per-scene
      # display mode is for — the framework reconfigures the hardware on the transition, so
      # nothing here has to know `:playing` exists.
      screen :tiled

      image :dark, "#" => :black do "########\n" * 8 end
      image :light, "#" => rgb(2, 2, 2) do "########\n" * 8 end
      tiles :backdrop, "#" => :dark, "$" => :light
      checker = (0...32).map { |r| (0...32).map { |c| (r + c).even? ? "#" : "$" }.join }
      background :title_board, tiles: :backdrop, map: checker

      draw_text "PONG", :center, 40, :white

      # The menu. Ask the font how wide its longest row comes out and centre the column on
      # that, so the rows share a left edge for the cursor to line up under and nothing
      # here is a number counted by eye.
      menu_x = (width - [MUSIC_OFF, difficulty_row].map { |row| text_width(row) }.max) / 2
      menu :title, at: [menu_x, 90], spacing: 16, color: :gray, picked: :white do |m|
        m.item("START") { call :reset_game }
        # A row whose words follow the setting. `1 - music_on` is the toggle: 1 becomes 0
        # and 0 becomes 1.
        m.item([MUSIC_OFF, MUSIC_ON], showing: music_on) { music_on = 1 - music_on }
        # ...and a row that opens a screen of its own, below.
        m.item(difficulty_row) { state = :difficulty }
      end
    end

    scene :playing do
      clear_screen :black

      # Input
      player_y -= PADDLE_SPEED if held(:up)
      player_y += PADDLE_SPEED if held(:down)
      player_y = player_y.clamp(0, height - PADDLE_H)

      # Update
      call :update_cpu
      call :update_ball

      # Draw
      call :draw_field
      draw_rect_at LEFT_X, :player_y, PADDLE_W, PADDLE_H, :white
      draw_rect_at right_x, cpu_y.to_i, PADDLE_W, PADDLE_H, :white
      draw_rect_at :ball_x, :ball_y, BALL_SIZE, BALL_SIZE, :white

      # Live score, one digit each side of the center line (first to WIN_SCORE). Each is
      # pushed up against the net from its own half, so the two sit symmetrically whatever
      # the font is — no pair of numbers to keep in step by hand.
      draw_number player_score, :right, 8, :white, digits: 1, within: 0..(net_x - SCORE_GAP)
      draw_number cpu_score, :left, 8, :white, digits: 1, within: (net_x + SCORE_GAP)...width

      # Background music, unless it was turned off on the title screen.
      if music_on == 1
        play_song :gameplay
      else
        stop_music
      end
    end

    # How hard the game is, on a screen of its own. Two rows and a cursor that opens on the
    # SECOND of them, which is the point of `starts_on:`: a difficulty screen recommends a
    # setting, and a player who presses the button straight through should get the game the
    # author meant rather than the gentlest one. Writing the rows the other way round would
    # say it too, and would then lie about which is harder — so the recommendation is a
    # number the menu is given instead of an order the rows are forced into.
    #
    # It inherits the top-level `screen :bitmap`, so its rows are painted into the picture;
    # the title's are composited by the console. Nothing here says which, and the verb is
    # written the same way on both.
    scene :difficulty do
      clear_screen :black
      draw_text DIFFICULTY, :center, 40, :white

      diff_x = (width - text_width(NORMAL)) / 2
      menu :difficulty, at: [diff_x, 80], spacing: 16, color: :gray, picked: :white,
                        starts_on: 1 do |m|
        m.item(NORMAL) { cpu_speed = CPU_NORMAL; state = :title }
        m.item(HARD)   { cpu_speed = CPU_HARD;   state = :title }
      end
    end

    # The two end screens. The music started fading the moment the last point was scored, and
    # each screen stops the song once nobody can hear it, because a song plays until something
    # says otherwise: the tune belongs to the rally, and left alone it carries straight on
    # through GAME OVER and back onto the title, which sounds like the game never finished.
    # Said every frame the screen is up, which costs reading the volume and a comparison —
    # `stop_music` with nothing playing does nothing at all.
    scene :player_wins do
      clear_screen :black
      stop_music if music_volume == 0
      draw_text "YOU WIN!", :center, 60, :white
      draw_text "PRESS START", :center, 100, :gray

      # Leaving before the fade is over stops the song there, so the next game starts it again.
      if pressed(:start)
        stop_music
        state = :title
      end
    end

    # Losing leaves the screen a little red for as long as it says so. `tint` holds the whole
    # picture toward a colour, 0 (as drawn) to 100 (nothing but that colour), until something
    # sets it again: a tint is the game's and outlasts a scene, so leaving puts it back to 0.
    scene :cpu_wins do
      clear_screen :black
      tint :red, 25
      stop_music if music_volume == 0
      draw_text "GAME OVER", :center, 60, :white
      draw_text "PRESS START", :center, 100, :gray

      if pressed(:start)
        stop_music
        tint :red, 0
        state = :title
      end
    end

    # --- Main loop ---
    game_loop do
      case state
      when :title then call :title
      when :playing then call :playing
      when :player_wins then call :player_wins
      when :cpu_wins then call :cpu_wins
      when :difficulty then call :difficulty
      end
    end
  end
end

PongGBC::GAME.write_if_main
