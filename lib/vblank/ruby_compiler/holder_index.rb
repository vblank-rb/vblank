# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Who holds what setup made: how many places hold each Struct, and which fields hold each
    # Array. An Array given a room asks which fields hold it, unless the field at the end of its
    # path already has a name or a mark of its own, and an Array of things drawn as sprites asks
    # how often each of its things is held. Each of the two is worked out in one walk of setup's
    # objects, when first asked, and answers every Array after that. A walk for each Array would
    # cost the Arrays times the objects.
    #
    # ### When an answer goes stale
    #
    # It answers for the objects as they were at its walk, so Places drops it where a place comes
    # to hold something else, and the next question makes a new one (Places#forget_holders):
    #
    # - A walk of game code makes an object, or a Hash again, or meets a block whose locals or
    #   `self` lead to more.
    # - A once that ran as setup code may have given setup's locals other objects, or is undone
    #   and setup's parts are put back.
    # - The build writes a Hash a walk made, or keeps in a field the answer of a method call or of
    #   the library's own `||=`.
    #
    # Making an Array's room drops nothing: the room is VBlank's own object, which Places keeps,
    # and setup's Array and its things stay as they were. Undoing statements the build recorded
    # changes no object either.
    #
    # Nothing is kept between walks while setup still runs, since setup's own lines change the
    # objects there (Places#holder_index).
    class HolderIndex
      def initialize(places) = @places = places

      # How many places hold the Struct +thing+: once for each Array slot, field or local that
      # reaches it, however many paths lead to that place.
      def times_held(thing) = counts.fetch(thing, 0)

      # Each field that holds +array+ (Places::FieldHolding), of a part or of an object a part
      # holds, the nearest object first.
      def fields_holding(array) = fields.fetch(array, [])

      private

      def counts
        @counts ||= begin
          counts = {}.compare_by_identity
          @places.each_object_held_by_setup do |object|
            counts[object] = counts.fetch(object, 0) + 1 if Struct === object # rubocop:disable Style/CaseEquality -- any value
          end
          counts
        end
      end

      def fields
        @fields ||= begin
          fields = {}.compare_by_identity
          @places.each_field_reached do |owner, field, held|
            next unless Array === held # rubocop:disable Style/CaseEquality -- any value

            (fields[held] ||= []) << Places::FieldHolding.new(owner: owner, field: field)
          end
          fields
        end
      end
    end
  end
end
