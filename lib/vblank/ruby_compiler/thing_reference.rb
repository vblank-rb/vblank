# frozen_string_literal: true

module VBlank
  module RubyCompiler
    module Kinds
      # A local of the pass that holds a thing of a pool (DSL::Pool::Instance), or nil: the number
      # of the thing's slot, in a variable of its own, as Ruby keeps a reference to an object. A
      # block given to `each` can keep the thing it was handed (`best = thing if thing.x < best.x`),
      # and
      # the line after the walk reads the thing it kept.
      #
      # It lasts as long as the pass. A slot is free again once its thing is removed, and another
      # thing takes it, so a number kept past the pass could name a different thing; a place that
      # lasts longer is refused (NilVariable#learn_thing).
      class ThingReference < Variable
        # Is +value+ a thing of a pool, or a value that may be one or nil?
        def self.holds?(value) = value.is_a?(DSL::Pool::Instance) || (value.is_a?(OrNil) && value.kind == :thing)

        # A new local named +name+ holding +value+, written where it is made.
        def self.made(builder, name, value, place, site)
          new(builder, name, nil, site: site, or_nil: value.is_a?(OrNil) || builder.or_nil?(site)).tap do |reference|
            reference.note_set_each_pass
            reference.write(value, place)
          end
        end

        def initialize(builder, name, pool, site:, or_nil:)
          start = or_nil ? OrNil::NIL_SLOT : 0
          super(builder, builder.var(builder.reserve_free_variable_name(name), start), :thing, site: site, or_nil: or_nil)
          builder.note_pass_local(@handle.name)
          @pool = pool
        end

        # The thing the place holds, or the thing or nil where it may be either.
        def read
          return OrNil.new(:thing, @handle, source: @site, pool: @pool) if or_nil?

          DSL::Pool::Instance.new(@pool, @handle)
        end

        # What is known of the place once +given+, which is not nil, is written into it: nothing but
        # the place.
        def read_after(_given) = or_nil? ? read : nil

        # +value+, a thing of a pool, an OrNil of one, or nil, written: the number of its slot.
        def write(value, place)
          return write_nil(place) if value.nil?

          pool, slot = value.is_a?(OrNil) ? [value.pool, value.handle] : thing_slot(value)
          refuse_other_pool!(pool, place)
          @pool = pool
          become_or_nil!(place) if value.is_a?(OrNil)
          @handle.write_value(slot)
          self
        end

        def write_increase(_amount) = raise(IR::InvariantError, "a thing has no number to increase")
        def write_decrease(_amount) = raise(IR::InvariantError, "a thing has no number to decrease")

        private

        # The pool of +thing+ and the variable holding its slot, as the walk of the pool made it.
        def thing_slot(thing)
          unless thing.is_a?(DSL::Pool::Instance)
            raise Refused.not_built_yet(nil, "A place that holds a thing drawn as a sprite, then is given #{Variable.class_words(thing)},")
          end

          [Places.field_start(thing, :@pool), Places.field_start(thing, :@index)]
        end

        def refuse_other_pool!(pool, place)
          return if pool.nil? || @pool.nil? || @pool.equal?(pool)

          raise Refused.not_built_yet(place, "A place that holds a thing drawn as one kind of sprite, then is given a thing of another kind,")
        end

        def write_nil(place)
          become_or_nil!(place)
          @handle.write_value(OrNil::NIL_SLOT)
          self
        end
      end
    end
  end
end
