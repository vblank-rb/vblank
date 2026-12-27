# frozen_string_literal: true

require "test_helper"
require "stringio"

# A thing drawn as a sprite, counted by walks.
JumpBox = Struct.new(:x, :y) { drawn_as :box }

# A `next` that is a statement of a walk's body is the test it stands for, so the cartridge holds
# what the same walk written with `unless` holds, and the walk is stepped the same way.
class TestGuardNextCartridge < Minitest::Test
  def test_a_guard_next_builds_the_bytes_of_unless
    %i[drawn numbers].each do |walked|
      { next_if: :unless, if_then_next: :unless, next_unless: :if }.each do |with_next, without|
        assert bytes_of(walked, with_next) == bytes_of(walked, without), "#{with_next} in a walk of #{walked} things"
      end
    end
  end

  private

  def bytes_of(walked, shape)
    VBlank.build("GUARDNEXT", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      image :box, "#" => :red do
        (["#" * 8] * 8).join("\n")
      end
      boxes = Array.new(capacity: 4)
      list = [1, 2]
      sum = 0
      game_loop do
        boxes << JumpBox.new(boxes.size + 1, 20) if boxes.size < 4
        list << sum if list.size < 4
        if walked == :drawn
          case shape
          when :unless
            boxes.each do |box|
              unless box.x == 2
                sum += box.x
                box.y += 1
              end
            end
          when :next_if
            boxes.each do |box|
              next if box.x == 2

              sum += box.x
              box.y += 1
            end
          when :if
            boxes.each do |box|
              if box.x != 2
                sum += box.x
                box.y += 1
              end
            end
          when :next_unless
            boxes.each do |box|
              next unless box.x != 2

              sum += box.x
              box.y += 1
            end
          else
            boxes.each do |box|
              if box.x == 2
                next
              end

              sum += box.x
              box.y += 1
            end
          end
        else
          case shape
          when :unless
            list.each do |x|
              unless x == 2
                sum += x
                sum += 1
              end
            end
          when :next_if
            list.each do |x|
              next if x == 2

              sum += x
              sum += 1
            end
          when :if
            list.each do |x|
              if x != 2
                sum += x
                sum += 1
              end
            end
          when :next_unless
            list.each do |x|
              next unless x != 2

              sum += x
              sum += 1
            end
          else
            list.each do |x|
              if x == 2
                next
              end

              sum += x
              sum += 1
            end
          end
        end
      end
    end.buffer
  end
end
