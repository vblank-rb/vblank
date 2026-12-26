# frozen_string_literal: true

# Games where a read past an Array's end is tried as nil before the build has settled, and then has
# to stop the game after all. Ruby raises on the refused line, or has nil where the console cannot
# keep it, so each stops with the words of the read. They are played (test_nil_answers.rb), and
# their cartridges are held to those of a build that tries no read early.
module EarlyTryGames
  # The end of a Range takes no nil. The read is kept in a local first, so what the build learns
  # while the read is tried (that the local can hold nil) must go with the try.
  def self.kept_in_a_local
    proc do
      items = [1, 2, 3]
      at = sum = last = 0
      game_loop do
        at += 1
        last = items[at]
        (0..last).each { |n| sum += n } if at < 3
      end
    end
  end

  # The same, kept in a Struct's member.
  def self.kept_in_a_member
    box = Struct.new(:last)
    proc do
      items = [1, 2, 3]
      held = box.new(0)
      at = sum = 0
      game_loop do
        at += 1
        held.last = items[at]
        (0..held.last).each { |n| sum += n } if at < 3
      end
    end
  end

  # The refused line is left out of the first build, whose `ready` is not yet seen to change, so a
  # later build than the one that first tries the read is the one that refuses it.
  def self.refused_on_a_line_walked_later
    proc do
      items = [1, 2, 3]
      at = sum = last = ready = 0
      game_loop do
        at += 1
        last = items[at]
        (0..last).each { |n| sum += n } if ready == 1 && at < 3
        ready = 1
      end
    end
  end

  # No read whose answer only goes into an Array is tried, and here the line that puts it there is
  # left out of the first build.
  def self.put_in_an_array_on_a_line_walked_later
    proc do
      items = [1, 2, 3]
      held = [0]
      at = ready = 0
      game_loop do
        at += 1
        value = items[at]
        held[0] = value if ready == 1
        ready = 1
      end
    end
  end
end
