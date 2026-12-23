# frozen_string_literal: true

# A game written with Arrays of each sort, and what every report of its build must say of them: its
# Arrays by their names and their things, never the `pool` or `list` it never wrote. Shared by the
# tests of each console's reports.
module ArrayReportGames
  # A thing shown as a sprite, kept in an Array as a pool's thing.
  ReportShot = Struct.new(:x, :y, :speed) do
    drawn_as :shot
  end

  # A thing the game draws none of, kept in a room of its class's.
  ReportSpark = Struct.new(:x, :y)

  # Words of VBlank's own for what an Array builds as.
  UNWRITTEN_WORDS = /\bpools?\b|\blist :|\binstances?\b|_room_/

  private def array_game(console, sparks: 16, scores: 64)
    VBlank.game("ARRAYS", consoles: [console]) do
      screen :tiled
      image(:shot, "#" => :yellow) { "########\n" * 8 }
      shots = Array.new(capacity: 16)
      sparks_kept = Array.new(capacity: sparks)
      scores_kept = Array.new(capacity: scores)
      tick = 0
      game_loop do
        tick += 1
        shots << ReportShot.new(100, 140, 2) if tick % 8 == 0 && shots.size < 16
        shots.each { |shot| shot.y -= shot.speed }
        shots.delete_if { |shot| shot.y < 0 }
        sparks_kept << ReportSpark.new(tick, 3) if sparks_kept.size < sparks
        sparks_kept.each { |spark| spark.y += 1 }
        sparks_kept.delete_if { |spark| spark.y > 20 }
        scores_kept << tick if scores_kept.size < scores
      end
    end
  end
end
