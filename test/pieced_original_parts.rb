# frozen_string_literal: true

# A part a pieced unpacking block makes (test/all/vblank/builder/test_data_pack_pieces.rb),
# brought in by `VBlank.require_game_file` so its methods are read as game code, as a port's
# part is. Its numbers change as it works, which is what a part made on every pass would refuse.

# Works out a song's samples, keeping a running total of what it has written.
class PiecedSongMaker
  def initialize(copy, samples, song)
    @copy = copy
    @samples = samples
    @song = song
    @written = 0
    @trail = Array.new(5, 0)
  end

  def fill(room)
    room.times do |i|
      @samples[i] = @copy.byte(i) + @song
      @trail[i] = @samples[i]
      @written += 1
    end
  end

  attr_reader :written
end
