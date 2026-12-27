# frozen_string_literal: true

require "test_helper"
require "place_games"
require "stringio"

# A place's face drawing runs once a face, so the turns and counts of its loops are read about a
# thousand times a pass, and belong in the scratchpad: main RAM has no data cache (psx-spx, "Memory
# Map"). The build holds that room back from everything else that would take it, the game's
# variables, and the numbers the timers, the scenes and other routines keep, whichever of them it
# places first.
class TestPS1FaceNumbers < Minitest::Test
  # More variables than the scratchpad has words, a timer and a scene, which keep numbers of their
  # own, and routines with loops, run before the place is drawn and after.
  CROWD = 300

  # The wall has a face far off to the side, which makes its shape too big for the maths chip
  # (PS1::PlaceFaces.slow_reasons), so the face drawing whose numbers these are draws it, not the
  # chip's loop.

  def self.game
    turns = PlaceGames.spins(false)
    VBlank.game("FACE NUMBERS", consoles: [:ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: PlaceGames::TILE
      # `var`: a crowd of numbers of their own, by made-up names; an Array would be one list.
      many = Array.new(CROWD) { |i| var :"n#{i}", i }
      total = 0
      mode = :play
      clock = timer :clock, per_second: 10
      place :wall do
        face point(-1.0, 1.0, 2.0), point(1.0, 1.0, 2.0), point(1.0, -1.0, 2.0), point(-1.0, -1.0, 2.0),
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
        face point(-1.0, -1.0, 2.0), point(1.0, -1.0, 2.0), point(1.0, -1.0, 4.0), point(-1.0, -1.0, 4.0),
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
        face point(1000.0, 1.0, 2.0), point(1001.0, 1.0, 2.0), point(1001.0, 0.0, 2.0),
             point(1000.0, 0.0, 2.0), picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
      end
      spins = table :spins, turns, width: :word
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      frame = 0
      spin = 0.0
      k = 3
      func(:a) { repeat(k) { |i| total += i } }
      func(:b) { repeat(k) { |i| repeat(k) { |j| total += i * j } } }
      scene(:play) do
        repeat(k) { |i| total -= i; draw_place :wall, seen_by: eye }
        mode = :play
      end
      clock.on_tick { total += 1 }
      game_loop do
        spin = spins[frame % turns.length]
        eye.turn :left, by: spin
        clear_screen :black
        call :a
        draw_place :wall, seen_by: eye
        call :b
        call mode
        many.each { |n| total += n }
        k = (frame % 4) + 1
        frame += 1
      end
    end
  end

  def test_the_face_drawings_loop_numbers_are_in_the_scratchpad_in_a_crowded_game
    rom = self.class.game.build_rom(console: :ps1, out: StringIO.new, err: StringIO.new, profile: false)
    main, quick = rom.built.memory_areas
    numbers = face_drawing_number_names(rom.built.source_program)

    refute_empty numbers & quick.claims.map(&:name), "the face drawing keeps no number of a loop, so this shows nothing"
    assert_empty numbers & main.claims.map(&:name), "face drawing numbers left to main RAM"
  end

  def test_the_crowded_game_is_the_interpreters_on_every_pass
    game_player.run(self.class.game.program(console: :ps1), frames: 8)
  end

  # What a listing calls the turn and the count of each loop in a place's face drawing.
  private def face_drawing_number_names(program)
    places = VBlank::IR::ScratchSlots.loop_places(program)
    routines = program.walk.select { |node| node.kind == :func && face_drawing?(node.name) }
    numbers = routines.flat_map { |routine| routine.walk.select { |node| node.kind == :repeat } }.filter_map { |loop| places[loop] }
    numbers.uniq.product(%w[index count]).map { |place, what| "the game's number of a loop's #{what} #{place}" }
  end

  private def face_drawing?(name)
    kind, parts = VBlank::Messages::MadeNames.read(name)
    kind == :place_part && parts[:part].to_s == "face_drawing"
  end
end
