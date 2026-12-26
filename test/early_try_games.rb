# frozen_string_literal: true

# Games where a read past an Array's end is tried as nil before the build has settled, and then has
# to stop the game after all. Ruby raises on the refused line, or has nil where the console cannot
# keep it, so each stops with the words of the read. They are played (test_nil_answers.rb), and
# their cartridges are held to those of a build that tries no read early.
module EarlyTryGames
  # A read in each stage is tried and then refused at the end of a Range, and each stage runs only
  # once the one before has, so the build sees one more of them a reading.
  def self.refused_a_stage_at_a_time
    proc do
      items = [1, 2, 3]
      at = sum = 0
      r0 = r1 = r2 = r3 = r4 = r5 = r6 = r7 = r8 = 0
      v0 = v1 = v2 = v3 = v4 = v5 = v6 = v7 = v8 = 0
      game_loop do
        at += 1
        if r8 == 1
          (0..v7).each { |n| sum += n } if at < 0
          v8 = items[(at + 8) % 5]
        end
        if r7 == 1
          (0..v6).each { |n| sum += n } if at < 0
          v7 = items[(at + 7) % 5]
          r8 = 1
        end
        if r6 == 1
          (0..v5).each { |n| sum += n } if at < 0
          v6 = items[(at + 6) % 5]
          r7 = 1
        end
        if r5 == 1
          (0..v4).each { |n| sum += n } if at < 0
          v5 = items[(at + 5) % 5]
          r6 = 1
        end
        if r4 == 1
          (0..v3).each { |n| sum += n } if at < 0
          v4 = items[(at + 4) % 5]
          r5 = 1
        end
        if r3 == 1
          (0..v2).each { |n| sum += n } if at < 0
          v3 = items[(at + 3) % 5]
          r4 = 1
        end
        if r2 == 1
          (0..v1).each { |n| sum += n } if at < 0
          v2 = items[(at + 2) % 5]
          r3 = 1
        end
        if r1 == 1
          (0..v0).each { |n| sum += n } if at < 0
          v1 = items[(at + 1) % 5]
          r2 = 1
        end
        if r0 == 1
          v0 = items[at % 5]
          r1 = 1
        end
        r0 = 1
      end
    end
  end

  # A read tried early, and one the game asks about only as it settles: `w.nil?` of what the read
  # of `xs` past its end gave the pass before. +s+ is 18 after eight passes.
  def self.asked_about_late
    proc do
      ys = [4, 5]
      xs = [1, 2, 3]
      k = s = v = w = ready = 0
      game_loop do
        k += 1
        s += 9 if ready == 1 && w.nil?
        w = xs[k % 4]
        v = ys[k % 3] if k < 0
        ready = 1
      end
    end
  end

  # What one stage's refused read did to another: a read no refused line was given stops the game.
  def self.refused_read_beside_one_that_is_popped
    box = Struct.new(:first, :second)
    proc do
      held = box.new(0, 0)
      at = sum = last = tried = 0
      stack = [7]
      queue = [3, 1]
      game_loop do
        at += 1
        sum += last || 8
        queue << 2 if queue.size < 4
        held.second = queue[0]
        tried = queue[0]
        held.first = stack.pop
        held.second = tried
        (0..tried).each { |n| sum += n } if at < 0
        last = queue[1]
      end
    end
  end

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
