# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Watches a call of an unpacking routine that the build works out by running it in Ruby
    # (Methods#kept_answer, Methods#worked_out_on_made). Where that run reads an environment
    # variable or what a Ractor keeps, or asks whether the build is a shell's, its answer is this
    # machine's or this build's, so it must not become part of the game: the run is stopped before
    # the read, and the walk then meets the line and refuses it.
    module MachineReads
      # Stops the run. An Exception, so a `rescue` in the game's method does not take it.
      class Read < Exception # rubocop:disable Lint/InheritException
      end

      RACTOR_STORE = %i[[] []= store_if_absent].freeze

      # What the block gives, or +otherwise+ where it came to a read of the machine.
      def self.answer_unless_read(otherwise, &)
        watch = TracePoint.new(:call, :c_call) { |point| raise Read if read?(point) }
        watch.enable(target_thread: Thread.current, &)
      rescue Read
        otherwise
      end

      def self.read?(point)
        receiver = point.self
        return true if ENV.equal?(receiver)
        return RACTOR_STORE.include?(point.method_id) if Ractor.equal?(receiver)

        point.method_id == :copies_hidden? && Original.equal?(receiver)
      end
    end
  end
end
