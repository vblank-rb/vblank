# frozen_string_literal: true

# The sound and music model behind the verbs: what a beep or a note is, what a tune is made of,
# how a note starts and ends, and how a recording is read. Every backend reads this, which is
# what keeps the console and the headless interpreter agreeing about what a game sounds like.

require_relative "audio/sound"        # Beeps and notes, and each voice's limits
require_relative "audio/note_fade"    # A voice's note fading or swelling by itself
require_relative "audio/note_fall"    # A note falling by a set number of steps every tick
require_relative "audio/pitch_slide"  # The first square voice's pitch sliding by itself
require_relative "audio/vibrato"      # The music player's pitch wobble
require_relative "audio/pan"          # Which speaker a note plays from
require_relative "audio/duty"         # A square note's tone shape, or the shapes it steps through
require_relative "audio/pitch_shift"  # A part played higher or lower than written
require_relative "audio/fm_instrument" # An FM chip's instrument: four operators, an algorithm, a feedback
require_relative "audio/ym2612_envelope"      # The times of the Genesis FM chip's rates
# Must load before ir/: the backends size their music player from Music.
require_relative "audio/music"        # Music written as a block
require_relative "audio/score"        # Music handed over as data
require_relative "audio/sound_driver" # How the original's sound driver keeps time
require_relative "audio/shape_clock"  # The frames of a note's shapes due on each wake
require_relative "audio/envelope"     # How a note starts and ends, so an edge is not a click
require_relative "audio/snes_envelope" # The Super Nintendo sound chip's own envelope bytes
require_relative "audio/snes_recording" # A recording in the Super Nintendo sound chip's own format, BRR
require_relative "audio/wav"         # A recording read from a file
require_relative "audio/opl2"         # The AdLib chip's operators and pitch maths
require_relative "audio/opl2_track"   # The whole chip, played from a log of register writes
require_relative "audio/opl2_log"     # A log of register writes with waits, as a game keeps it
require_relative "audio/two_operator_sound" # A sound of two waves, one bending the other (fm:)
