# frozen_string_literal: true

# An Array of a game's Structs that per-frame code changes, read back from a played game by the
# Array's name. The compiler keeps such an Array as a list of the slots of its things in their
# class's room (RubyCompiler::ObjectArrayRoom), and the room keeps a list for each field, so a
# thing's fields are those lists at its slot. An Array of Structs drawn as sprites is a pool,
# read with `player.pool`.
module ObjectArrayReading
  # The things of +array+ now, in the Array's order, each as the values of +fields+ (all of
  # +kind+'s by default).
  private def things_in(player, array, kind, *fields)
    fields = kind.members if fields.empty?
    base = VBlank::RubyCompiler::ObjectRoom.list_base(kind)
    columns = fields.map { |field| player.list(:"#{base}_#{field}") }
    player.list(array).map { |slot| columns.map { |column| column.fetch(slot) } }
  end
end
