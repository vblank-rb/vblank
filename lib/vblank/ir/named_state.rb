# frozen_string_literal: true

module VBlank
  module IR
    # Where a running game keeps the value of each of its author's names, for a test that plays it
    # and reads `game[:score]` (Playthroughs::KeptReader). It is made from a build from plain Ruby
    # (RubyCompiler::KeptNames), when a play first reads a name, and it is no part of the program.
    #
    # ### How it is laid out
    #
    # The game's parts are the game block itself, first, and the objects, Structs and Hashes setup
    # made that the game still holds. Each names its fields, and each field says where its value
    # is: a variable, an item of a list, an object of a room, an Array, or another part. Parts are
    # named by number, so two names of one object lead to one part, and objects that hold each
    # other need no end.
    module NamedState
      # +parts+ (Part), +rooms+ (Room), and the Symbols and the Strings by the number the game
      # gives each. +tag_kinds+ is the kind each value of a byte beside a number stands for, and
      # +nil_flag+ the number a room keeps for true, false or nil where it is nil.
      Table = Data.define(:parts, :rooms, :symbols, :words, :tag_kinds, :nil_flag)

      # +shape+ is how it reads back: :game (the game block), :object, :struct or :hash. +fields+ is
      # each field's place by name, a Hash's by key. +class_name+ is that of an object's class, or
      # nil where it has no name.
      Part = Data.define(:shape, :class_name, :fields)

      # The item +at+ of the list named +list+.
      Item = Data.define(:list, :at)

      # One number, +kind+ :number, :fraction, :flag, :state (a Symbol), :words (a String) or
      # :mixed. It is kept +at+ a variable, by name, or an Item. +absent+ is one that is not 0
      # where the value is nil, +nil_number+ a number that means nil, and +tag+, beside a :mixed
      # number, says its kind.
      Number = Data.define(:kind, :at, :absent, :nil_number, :tag) do
        def initialize(kind:, at:, absent: nil, nil_number: nil, tag: nil) = super
      end

      # A value that never changes: what setup left.
      Constant = Data.define(:value)

      # The part numbered +part+ of Table#parts.
      SetupPart = Data.define(:part)

      # An object the game keeps by value: a variable for each of its +fields+. It is nil where the
      # variable +absent+ is not 0.
      ByValue = Data.define(:shape, :class_name, :fields, :absent)

      # An object of the room numbered +room+ of Table#rooms, in the slot +slot+: a number, or a
      # variable or Item that holds it. A slot below 0 is nil. +stamp+ is for an object setup made
      # that the game can let go of: the list that says, above 0, that the slot was let go of or
      # taken since, so it may hold another object.
      InRoom = Data.define(:room, :slot, :stamp) do
        def initialize(room:, slot:, stamp: nil) = super
      end

      # One of several things, by the number the variable or Item +at+ holds: +members+ (Member).
      # A number below 0 is nil.
      OneOf = Data.define(:at, :members)

      # The numbers from +first+, +count+ of them, stand for +holds+: the number of a room, whose
      # slot is the number less +first+, or a field's place.
      Member = Data.define(:first, :count, :holds)

      # An Array kept in lists of its own: +items+, with a list beside it where an item may be nil
      # (+absent+) and one where each says its kind (+tags+). +kind+ is that of its items, :object
      # for objects of the room +room+, and nil for an Array that holds nothing for good.
      ListArray = Data.define(:items, :kind, :absent, :tags, :room) do
        def initialize(items:, kind:, absent: nil, tags: nil, room: nil) = super
      end

      # An Array in a row of the list +rows+. +base+ is where its row starts, or the variable that
      # holds it, below 0 for nil. With +one_row+ the variable only says nil or not. The size, the
      # first item and the first of what says which are nil are +size_at+, +items_at+ and
      # +absent_at+ places after the start. Where every Array of the place has one size, it is
      # +size+ and no row keeps it.
      RowArray = Data.define(:base, :one_row, :rows, :kind, :size, :size_at, :items_at, :absent_at)

      # An Array of things drawn as sprites, the room +room+: the things from the slot in the
      # variable +head+, each followed by the one +next_list+ gives, those +active+ marks.
      DrawnArray = Data.define(:room, :head, :next_list, :active)

      # An Array setup made that the game never changes, whose items hold what does: each item's
      # place.
      SetupArray = Data.define(:items)

      # The objects of one class, each a slot of the lists of its +fields+ (RoomField). +shape+ is
      # :struct or :object, +capacity+ the number of slots.
      Room = Data.define(:shape, :class_name, :capacity, :fields)

      # One field of a room. +kind+ is that of a Number, or :object (of the room +held+), :choice
      # (one of +members+), :mixed_place (a fraction's list, with a whole number where the byte
      # says so), :nil or :unread. +removed+ and +removed_tags+ keep the field of a thing taken out
      # of its Array, at the slots past +capacity+.
      RoomField = Data.define(:kind, :values, :absent, :tags, :held, :members, :removed, :removed_tags, :why) do
        def initialize(kind:, values: nil, absent: nil, tags: nil, held: nil, members: nil, removed: nil,
                       removed_tags: nil, why: nil)
          super
        end
      end

      # A Hash's entry that is there only where +flag+, a place of true or false, is true.
      Present = Data.define(:flag, :holds)

      # What cannot be read by name, and +why+: :two_places, :local_and_field, :let_go, :handle,
      # :words_with_numbers, :other_keys, :made_by_or_write, :made_entry (a Hash with an entry
      # `||=` makes) or :other. +asks+ is how a test can ask for each thing the name could mean,
      # and +unkept+ whether one of them never changes.
      Unread = Data.define(:why, :asks, :unkept) do
        def initialize(why:, asks: [], unkept: false) = super
      end
    end
  end
end
