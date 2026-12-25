#!/usr/bin/env ruby
# frozen_string_literal: true

# Piano — two hands playing a tune, animated.
#
# A right hand plays the melody of "Mary Had a Little Lamb" while a left hand vamps
# a block chord underneath. On each note the melody hand's right finger stabs the
# right key; on each downbeat the left hand presses TWO keys at once and, together
# with the melody note, three notes sound at the same time — a real two-hand chord
# with no voice cutting out. One short piano-like sound (examples/assets/piano.wav)
# is re-pitched across the keys by `instrument`, and a software mixer sums the
# sounding voices, so a whole two-handed arrangement comes from a single sample.
#
# Tiled mode: the two hands, their fingers, and the key-lights are hardware sprites
# the console composites over the keyboard background.
#
# It is laid out on the Advance's 240×160 screen. On a bigger screen the keyboard stays at its
# foot and takes more keys to run the whole width, the two hands stay together over the middle of
# it, and the title stays at the top.
#
# A Genesis plays one recording at a time, so from the recording alone it would have neither the
# chord nor half the melody. Its own games made their music on its FM chip, so there the tune is
# a `song` instead: three FM voices, all playing one electric piano instrument. The song starts
# with the first note and comes round with the hands.
#
# The art and sound are files imported next to this script, drawn and synthesized
# by tools/make_piano_assets.rb (re-run it to change them):
#   - assets/piano_right_rest.png + piano_right_f0..f3.png — the melody hand
#   - assets/piano_left_rest.png  + piano_left_chord.png   — the chord hand
#   - assets/piano.wav                                     — the one note, a sound the tool computes
#
# Run it to build a cartridge for each console the game names, in examples/build/:
#   ruby examples/piano.rb

require_relative "../lib/vblank"

module Piano
  # --- Layout (pixels, origin top-left), on the Advance's 240x160 screen ---
  KEY_W        = 16            # each white key is 16px wide (two 8px tiles)
  KEYS_ACROSS  = 15            # the keys that screen holds
  SCREEN_H     = 160           # and how tall it is
  HAND_Y       = 90            # both hands hover here, fingers reaching to the keys
  HILITE_Y     = 138           # the "this key is lit" patch, on the key face
  RIGHT_HAND_X = 8 * KEY_W     # the melody hand sits over keys 8..11
  LEFT_HAND_X  = 1 * KEY_W     # the chord hand sits over keys 1..4

  # Right-hand melody: each note names the key it lights, the finger that presses it
  # (f0 leftmost … f3 rightmost), and the pitch it sounds. The keyboard is
  # unlabeled, so we just declare the pitch each finger plays.
  MEL_KEY   = { C: 8, D: 9, E: 10, G: 11 }.freeze
  MEL_FACE  = { C: :f0, D: :f1, E: :f2, G: :f3 }.freeze
  MEL_PITCH = { C: :C4, D: :D4, E: :E4, G: :G4 }.freeze

  # "Mary Had a Little Lamb" as [note, frames-to-hold]. 24 frames ~= a quarter note
  # at 60fps; 48 a half, 96 the final long note.
  MELODY = [
    [:E, 24], [:D, 24], [:C, 24], [:D, 24], [:E, 24], [:E, 24], [:E, 48],
    [:D, 24], [:D, 24], [:D, 48], [:E, 24], [:G, 24], [:G, 48],
    [:E, 24], [:D, 24], [:C, 24], [:D, 24], [:E, 24], [:E, 24], [:E, 24], [:E, 24],
    [:D, 24], [:D, 24], [:E, 24], [:D, 24], [:C, 96]
  ]

  # Left hand: a two-note block chord (root + fifth), its outer two fingers pressing
  # keys 1 and 4 together, struck on each measure's downbeat.
  CHORD_KEYS  = [1, 4].freeze
  CHORD_PITCH = %i[C3 G3].freeze
  MEASURE     = 96             # frames per measure — a chord on each downbeat
  CHORD_HOLD  = 60             # frames the chord stays down before lifting
  RELEASE     = 4             # lift a melody finger this many frames before its note ends

  # The Genesis's piano, for its FM chip: two pairs of operators (algorithm 4). In each pair the
  # first bends the pitch of the second, and the second is heard. One pair is the body of the
  # note. The other bends fourteen times higher, which is the chime of an electric piano's
  # strike, and that bending is gone almost at once. Every operator rises at once and then
  # falls, so a note is struck and dies away. The numbers are the chip's own
  # (plutiedev.com/ym2612-registers).
  ELECTRIC_PIANO = VBlank::Audio::FMInstrument.new(algorithm: 4, feedback: 3, operators: [
    { multiple: 1, total_level: 36, attack: 31, decay: 10, sustain_level: 4, sustain_rate: 6, release: 7 },
    { multiple: 1, total_level: 8, attack: 31, decay: 10, sustain_level: 3, sustain_rate: 10, release: 7 },
    { multiple: 14, total_level: 46, attack: 31, decay: 18, sustain_level: 15, release: 7 },
    { multiple: 1, detune: 3, total_level: 14, attack: 31, decay: 10, sustain_level: 3, sustain_rate: 10, release: 7 }
  ])

  # How a note's frames are written in that song, at 24 frames a quarter note.
  NOTE_LENGTHS = { 24 => :quarter, 48 => :half, 96 => :whole }.freeze

  # The melody as two tables the piece reads by frame: the note that starts on a frame, and
  # the frames a finger lifts on. A frame with no entry reads nil, so most frames cost a
  # lookup and nothing else. TOTAL is the length of the piece in frames.
  NOTE_STARTING = {}
  FINGER_LIFTING = {}
  starts_at = 0
  MELODY.each do |letter, dur|
    NOTE_STARTING[starts_at] = letter
    FINGER_LIFTING[starts_at + dur - RELEASE] = true
    starts_at += dur
  end
  TOTAL = starts_at
  NOTE_STARTING.freeze
  FINGER_LIFTING.freeze

  GAME = VBlank.game("PIANO", consoles: %i[gba snes genesis ps1 dos]) do
    # Tiled mode: the console composites the hands and the key-lights as hardware
    # sprites over the keyboard background — no framebuffer, no redraw by hand.
    screen :tiled

    # What is in front of what, back to front, said once instead of left to the order
    # the declarations happen to run in.
    layers :keyboard, :hands, :lights, :ui

    # --- The keyboard, drawn once as a static background ---
    # Two 8x8 tiles: a key's left edge (a black separator line, then white) and a
    # key's body (all white). "LR" is one 16px white key; a row of them is a keyboard.
    image :key_left, "|" => :black, "." => :white do
      <<~ART
        |.......
        |.......
        |.......
        |.......
        |.......
        |.......
        |.......
        |.......
      ART
    end
    image :key_body, "." => :white do
      <<~ART
        ........
        ........
        ........
        ........
        ........
        ........
        ........
        ........
      ART
    end
    tiles :keys, "L" => :key_left, "R" => :key_body

    # A bigger screen holds more keys across, and has more room above them. +left+ moves the hands
    # by whole keys, so that they stay over the middle of the keyboard, and +down+ moves them with
    # the keyboard to the foot of the screen.
    keys = screen_width / KEY_W
    left = (keys - KEYS_ACROSS) / 2 * KEY_W
    down = screen_height - SCREEN_H

    # The bottom five rows of the screen are the keyboard, the rest empty (dark backdrop).
    rows = Array.new((screen_height / 8) - 5, " " * (screen_width / 8)) + Array.new(5, "LR" * keys)
    layer(:keyboard) { background :keyboard, tiles: :keys, map: rows }

    # --- The hands' poses and the key-light, imported from files ---
    image :rh_rest, from: "assets/piano_right_rest.png", width: 64, height: 32, transparent: true
    4.times { |k| image :"rh_f#{k}", from: "assets/piano_right_f#{k}.png", width: 64, height: 32, transparent: true }
    image :lh_rest, from: "assets/piano_left_rest.png", width: 64, height: 32, transparent: true
    image :lh_chord, from: "assets/piano_left_chord.png", width: 64, height: 32, transparent: true
    image :key_light, "#" => :yellow do
      <<~ART
        ################
        ################
        ################
        ################
        ################
        ################
        ################
        ################
      ART
    end

    # One note, pitched across the keys by `instrument`; the mixer lets the two hands' notes
    # sound at once. On a Genesis it is a song instead: the melody and the two notes of the chord,
    # a voice each, for as many measures as the hands take to come round. There is no
    # `sound_driver` there: the song then moves on once a frame, as the hands do, where on the
    # sound timer it would creep ahead of them by a frame each time round.
    fm_chip = built_for?(:genesis)
    if fm_chip
      song :mary do
        tempo 150 # 24 frames a quarter note, as MELODY counts
        voice :melody, plays: ELECTRIC_PIANO do
          MELODY.each { |letter, frames| note MEL_PITCH[letter], NOTE_LENGTHS.fetch(frames) }
        end
        CHORD_PITCH.each do |pitch|
          voice pitch, plays: ELECTRIC_PIANO do
            (TOTAL / MEASURE).times do
              note pitch, :half
              rest :half
            end
          end
        end
      end
    else
      sound_driver
      piano = instrument :piano, from: "assets/piano.wav", note: :C4
    end

    layer(:ui) { draw_text "PIANO", :center, 8, :white } # a title (tiled text: declared above the loop)

    # Each hand starts resting; the melody hand swaps to a finger pose per note, the
    # chord hand to its two-finger pose.
    rhand, lhand = layer :hands do
      [sprite(:rhand, at: [left + RIGHT_HAND_X, down + HAND_Y],
                      facing: { rest: :rh_rest, f0: :rh_f0, f1: :rh_f1, f2: :rh_f2, f3: :rh_f3 }),
       sprite(:lhand, at: [left + LEFT_HAND_X, down + HAND_Y], facing: { rest: :lh_rest, chord: :lh_chord })]
    end

    # Key-lights: one for the melody (it hops from key to key), two fixed on the
    # chord's keys. They share one picture; each `sprite` call is its own object.
    melody_light, chord_lights = layer :lights do
      [sprite(:key_light, at: [0, down + HILITE_Y], shown: false),
       CHORD_KEYS.map { |k| sprite :key_light, at: [left + (k * KEY_W), down + HILITE_Y], shown: false }]
    end

    seq = 0

    game_loop do
      # The Genesis's song starts with the first note, and then comes round by itself: naming the
      # song that is playing changes nothing.
      play_song :mary if fm_chip && seq == 0

      # --- Right hand: the melody. At each note's start, sound it, press the right
      # finger, light the right key; lift shortly before the note ends so the next
      # (or a repeated) note re-strikes. ---
      note = NOTE_STARTING.fetch(seq, nil)
      MEL_KEY.each_key do |letter|
        if note == letter
          piano.play(MEL_PITCH[letter]) unless fm_chip
          rhand.face(MEL_FACE[letter])
          melody_light.move_to(left + (MEL_KEY[letter] * KEY_W), down + HILITE_Y)
          melody_light.show
        end
      end
      if FINGER_LIFTING.fetch(seq, false)
        rhand.face(:rest)
        melody_light.hide
      end

      # --- Left hand: a block chord on each downbeat. Its two notes sound in the
      # same frame as the melody note, so a downbeat is three voices at once — the
      # two-hand chord — which the mixer holds without any of them cutting out. ---
      beat = seq % MEASURE
      if beat == 0
        piano.play(*CHORD_PITCH) unless fm_chip
        lhand.face(:chord)
        chord_lights.each(&:show)
      end
      if beat == CHORD_HOLD
        lhand.face(:rest)
        chord_lights.each(&:hide)
      end

      seq += 1
      seq = 0 if seq >= TOTAL # loop the piece
    end
  end

  def self.program = GAME.program
  def self.build_rom(**kwargs) = GAME.build_rom(**kwargs)
end

Piano::GAME.write_if_main
