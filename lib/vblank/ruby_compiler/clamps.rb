# frozen_string_literal: true

require "prism"

module VBlank
  module RubyCompiler
    # `clamp(min, max)` of a thing that orders itself with Comparable, written out as the lines a
    # person would write in its place, so the walk builds them as it builds any other lines (as
    # ArrayWalks does for `find`):
    #
    #     answer = thing
    #     if !min.nil? && !max.nil? && (min <=> max) > 0
    #       raise ArgumentError, "min argument must be less than or equal to max argument"
    #     end
    #     below = !min.nil? && (thing <=> min) < 0
    #     above = !max.nil? && (thing <=> max) > 0
    #     answer = min if below
    #     answer = max if !below && above
    #     answer
    #
    # That is `rb_cmp_clamp`: the thing itself unless it is beyond an end, in which case that
    # end, and an end that is nil is no end. A thing level with `min` is the thing itself, not
    # `min`. The three things are handed to the lines as locals of the walk's own, named with
    # `__walk_`, which no game writes, and every line stands where the call stands, so an error
    # names that line.
    #
    # An end the build knows to be an object is not asked `nil?`: a test of a read for nil makes
    # the read give nil past the end of its Array, and that is a test of the game's to write.
    module Clamps
      # The lines of a clamp: the ones run before the answer, and the read of the answer. +thing+,
      # +min+ and +max+ name the locals the three things are handed to.
      Written = Data.define(:starts, :answer, :thing, :min, :max)

      module_function

      # The clamp +node+ calls, written out, kept per Ractor by +node+. +asks_min+ and +asks_max+
      # tell whether that end can be nil, so that the lines ask it.
      def written(node, asks_min:, asks_max:)
        kept = Ractor.current[:vblank_ruby_compiler_clamps] ||= ObjectSpace::WeakMap.new
        (kept[node] ||= {})[[asks_min, asks_max]] ||= write(node, asks_min: asks_min, asks_max: asks_max)
      end

      def write(node, asks_min:, asks_max:)
        suffix = "#{node.location.start_offset}_#{node.location.end_offset}"
        local = ->(role) { "__walk_clamp_#{role}_#{suffix}" }
        thing = local.call(:thing)
        min = local.call(:min)
        max = local.call(:max)
        answer = local.call(:answer)
        below = local.call(:below)
        above = local.call(:above)
        min_given = asks_min ? "!#{min}.nil? && " : ""
        max_given = asks_max ? "!#{max}.nil? && " : ""
        text = <<~RUBY
          #{thing} = #{thing}
          #{min} = #{min}
          #{max} = #{max}
          #{answer} = #{thing}
          if #{min_given}#{max_given}(#{min} <=> #{max}) > 0
            raise ArgumentError, "min argument must be less than or equal to max argument"
          end
          #{below} = #{min_given}(#{thing} <=> #{min}) < 0
          #{above} = #{max_given}(#{thing} <=> #{max}) > 0
          #{answer} = #{min} if #{below}
          #{answer} = #{max} if !#{below} && #{above}
          #{answer}
        RUBY
        parsed = Prism.parse(text).value.statements.body
        lines = parsed.map { |line| HandedBlocks.relocated(line, node.location) }
        # The first three lines only make Prism read the names as locals; the walk writes them
        # itself.
        *starts, answer_read = lines.drop(3)
        Written.new(starts: starts.freeze, answer: answer_read, thing: thing, min: min, max: max)
      end
    end
  end
end
