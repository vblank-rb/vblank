# frozen_string_literal: true

module VBlank
  module IR
    # What a pool is, for a lowering that keeps one its own way. A pool reaches the tree as plain
    # lists, variables and loops (DSL::Pool): one list for each field and for its own bookkeeping,
    # variables for its chain's two ends and its count, and a repeat for each walk. The interpreter
    # and every lowering that keeps a pool as those lists run that tree and never read this. A
    # lowering that lays a pool out another way (Backends::PoolLayout) reads it to know which lists
    # and variables are one pool's, and what each holds.
    #
    # +fields+ are the game's fields, each with its list and the width the game declared (:byte,
    # :half or :word; never narrower than declared). +slot_lists+ are every list of the pool indexed
    # by a slot, the fields' first, then its own: whether a thing is live, its links to the things
    # spawned after and before it, and its pose lists. +stack_lists+ are its lists of slots that grow
    # and shrink (the free slots, the things removed during a walk). +vars+ names its variables by
    # what they hold. +layout+ is the layout the game asked for (`pool :enemy, ..., layout: :tables`),
    # or nil where the lowering chooses. +link_lists+ are the slot lists that hold a slot or NONE:
    # the links to the thing spawned after and the one before, which a layout may keep as the slot
    # times its stride (Backends::PoolLayout::SlotPlace#scale).
    PoolShape = Data.define(:name, :capacity, :fields, :slot_lists, :stack_lists, :vars, :layout, :link_lists) do
      # The width of +list+, one of the pool's slot lists, or nil for a list that is not one.
      def width_of(list) = slot_lists[list]
    end

    # One field of a pool: its name, the list it is kept in, and the width the game declared.
    PoolField = Data.define(:name, :list, :width)

    # What a walk of a pool is, on the repeat the walk makes (Nodes::Repeat#pool_walk). The walk's
    # first +step_statements+ statements step it: the thing it is on (+at+) is the one it was going
    # to next (+ahead+), and +ahead+ becomes the thing after it along +links+, or NONE once +at+ is
    # +last+. The repeat's index counts its turns. Each names a variable or list of today's tree,
    # which keeps its meaning. No checked run compares the walk's own variables or its count
    # (#own_variables, Backends::RunComparison.uncompared_variables), so a lowering stepping the
    # walk its own way keeps them where it likes and need not write them back. It still leaves +at+
    # holding the thing it was on wherever the game reads it after the walk: a handle to a thing
    # kept past its turn reads it there.
    #
    # A walk that reaches what its body adds (Pool#each, `reach_pushed:`) ends its body with +added_steps+
    # statements that make +last+ the newest thing and move +ahead+ on to the one the body added. A lowering
    # stepping the walk its own way leaves them out (LoweringPlan#walk_body), and the walk goes on to the end of the
    # chain, not to the thing that was last when it began (LoweringPlan#walk_stops_at_last?).
    WalkShape = Data.define(:pool, :at, :ahead, :last, :links, :step_statements, :added_steps) do
      def initialize(added_steps: 0, **others) = super

      # Does the walk reach what its body adds?
      def reaches_added? = added_steps.positive?

      # The variables of the walk's own: the thing it is on, the one it goes to next and the last
      # it visits. Every walk writes each of them before it reads it, and no game names them, so
      # they are no part of what the game does. A handle kept past its turn reads +at+ after the
      # walk, but only to reach the thing's fields, and what it reads there is the game's.
      def own_variables = [at, ahead, last]
    end
  end
end
