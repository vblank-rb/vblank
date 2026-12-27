# frozen_string_literal: true

# A game played live, in Ruby: the game built as Ruby (IR::Backends::Ruby) runs in this process a
# pass at a time while a person watches and plays, its picture put on a screen, its buttons read
# from a keyboard or a pad.
#
# The playing is the session's; what it is shown on is a device, which shows a picture, reports
# which buttons are held and whether to stop, and keeps the time. The headless device is the
# one with no screen, for a test or a measurement.
#
# It is not part of `require "vblank"`, the way vblank/testing is not: the window (SDL) is reached
# through Fiddle, which a game that only builds cartridges never needs, and Fiddle is loaded only
# when a window is asked for.
require_relative "../vblank"
require_relative "live/yjit"           # Ruby's compiler of hot methods, turned on for a game played here
require_relative "live/lateness"       # Which passes ran longer than a frame, and how much was garbage collection
require_relative "live/rate"           # How fast play went: passes and frames a second
require_relative "live/write_failure"  # Why a file could not be written, in words for the player
require_relative "live/input_recording" # A play kept as its buttons and clock, after the state it began from
require_relative "live/input_recorder"  # What the window and session record a play with
require_relative "live/input_replay"    # A recording played again with no window
require_relative "live/video_work_folder" # The folder a video is made in, removed after
require_relative "live/recording_video" # A recording made into an MP4 with its sound
require_relative "live/video_job"      # A video made by a process of its own, one at a time
require_relative "live/video_worker"   # What that process does
require_relative "live/session"        # The game played a pass at a time through a device
require_relative "live/headless"       # A device with no screen, whose clock a test moves
require_relative "live/bot_device"     # A device with no person, whose buttons a bot chooses
require_relative "live/recording"      # Any device, keeping the sound handed to its speaker
require_relative "live/menu_painting"  # What the menu and the recordings screen draw with
require_relative "live/recording_list" # The recordings in a folder, read as they are asked for
require_relative "live/kept_games"     # The games recordings were made on, kept as Ruby
require_relative "live/video_maker"    # The video a window is making, and why those it could not were not
require_relative "live/recordings_screen" # The screen that lists recordings and makes videos
require_relative "live/sdl_painter"    # Boxes and words drawn on an SDL renderer
require_relative "live/recordings_window" # That screen in a window of its own
require_relative "live/window_menu"    # The window's menu written once: lines, keys and look
require_relative "live/menu"           # How the menu behaves and draws, with no window of its own
require_relative "live/settings"       # What the window keeps for a player
require_relative "live/seats"          # Which player each gamepad and key is
require_relative "live/state_slots"    # The places a game's save states are kept in, a file each
require_relative "live/save_file"      # The file a game's save memory is kept in between runs
require_relative "live/settings_file"  # Where those settings are kept, the same file as the desktop build's
require_relative "live/console_bios"   # The player's Game Boy Advance BIOS, found as the desktop build finds it
require_relative "live/background_unpacking" # A shell's unpacking played in a Ractor, away from the window
require_relative "live/worker_unpacking" # The same split in pieces, on a Ractor for each worker
require_relative "live/shell"          # A port with no data: its menu, its unpacking and its kept pack
require_relative "live/shell_check"    # A port's shell played against its all-in-one build
require_relative "live/sdl"            # A window for a person: SDL3 through Fiddle, loaded when asked for
require_relative "live/build_watch"    # A window waiting while a helper process builds its game
require_relative "live/match_play"     # Hosting or joining a match, from the facts of the game alone
require_relative "live/build_inputs"   # What a build read, recorded as it read it
require_relative "live/written_games"  # Games written out by earlier launches, kept while current
require_relative "live/build_helper"   # That helper: started, and what it runs
require_relative "live/window_process" # The process vblank run becomes to play what the helper wrote
